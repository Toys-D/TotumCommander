import Foundation

/// Serializes app-modal conflict dialogs. With parallel remote transfers two of them can hit a
/// file conflict at the same moment, and two app-modal sessions at once do not nest cleanly — the
/// second transfer waits here until the first dialog has been answered.
@MainActor
enum ConflictDialogGate {
    private static var busy = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    static func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiters.append(c)
        }
    }

    static func release() {
        if waiters.isEmpty {
            busy = false          // nobody waiting — gate is free
        } else {
            waiters.removeFirst().resume()   // hand the gate straight to the next waiter
        }
    }
}

/// Handles file transfers between local and remote filesystems with progress reporting
/// and conflict resolution dialogs.
@MainActor
final class RemoteTransferService {

    private let dialogService = DialogService.shared
    /// Вопрос «такое имя уже занято». Второе — можно ли предложить замену: файл папку не заменяет.
    private let askConflict: @MainActor (_ fileName: String, _ canReplace: Bool) -> DialogService.FileConflictResult
    /// Сказать человеку то, что ошибкой не назовёшь.
    private let tell: @MainActor (_ title: String, _ message: String) -> Void
    private let drafts: TransferDrafts

    init(askConflict: @escaping @MainActor (String, Bool) -> DialogService.FileConflictResult = {
        DialogService.shared.showFileConflictDialog(fileName: $0, allowReplace: $1, showApplyToAll: true)
    }, tell: @escaping @MainActor (String, String) -> Void = {
        DialogService.shared.showWarning(title: $0, message: $1)
    }, drafts: TransferDrafts = .shared) {
        self.askConflict = askConflict
        self.tell = tell
        self.drafts = drafts
    }

    /// Conflict resolution for the entire batch (when user checks "Apply to all").
    private enum BatchConflictPolicy {
        case askEach
        case replaceAll
        case skipAll
    }

    /// Tracks errors during batch operations.
    private struct TransferStats {
        var filesTransferred = 0
        var errors: [(name: String, message: String)] = []
        /// Files the user chose to SKIP on a conflict. A skipped file was NOT transferred,
        /// so on a MOVE its source must NOT be deleted — see the onSuccess gates. Skips are
        /// silent (no error), so without counting them a skipped file would be deleted from
        /// the source while never arriving at the destination: data loss.
        var filesSkipped = 0
    }

    // MARK: - Download (remote → local)

    /// What the QUEUE has to be told, as opposed to what the person is told.
    ///
    /// A transfer that lost some files still walks through the rest and shows one summary at
    /// the end — that is right for the person watching. But the operation behind it must not
    /// then report itself finished: it ends as failed, keeps its place in the queue, and
    /// offers to be continued. Without this the row wore a green tick over a file that never
    /// arrived, and there was nothing to press.
    struct TransferIncomplete: LocalizedError {
        let issues: [(name: String, message: String)]

        var errorDescription: String? {
            let shown = issues.prefix(3).map { "\($0.name): \($0.message)" }.joined(separator: "\n")
            return String(format: L("network.error.transferErrors", issues.count)) + "\n" + shown
                + (issues.count > 3 ? "\n…" : "")
        }
    }

    func downloadItems(_ items: [FileItem], from session: RemoteSession,
                       to localDestination: String,
                       reporter: OperationProgressReporter? = nil,
                       memory: TransferMemory? = nil,
                       onCompletion: (() -> Void)? = nil,
                       onSuccess: (() -> Void)? = nil,
                       onFailure: ((Error) -> Void)? = nil) {
        let totalFiles = items.count
        let title = totalFiles == 1
            ? L("queue.downloadSingle", items[0].name)
            : L("queue.downloadMultiple", totalFiles)

        let progress: OperationProgressReporter = reporter
            ?? dialogService.showProgress(title: title, message: "", cancelHandler: nil)

        Task {
            var totalBytes: Int64 = items.reduce(0) { $0 + Int64($1.size) }
            if totalBytes == 0 { totalBytes = 1 }
            var bytesDone: Int64 = 0
            var filesDone = 0
            var batchPolicy: BatchConflictPolicy = .askEach
            var stats = TransferStats()
            let memory = memory ?? TransferMemory()
            let claimed = ClaimedNames(inFolder: localDestination, names: items.map(\.name))
            claimed.isBusyElsewhere = { PlacesInUse.isTaken($0, byOtherThan: memory) }
            // Что решено в прошлый заход, в этом никому другому не достаётся.
            memory.settledPaths.forEach(claimed.claim)

            for item in items {
                if progress.isCancelled { break }

                let localPath = (localDestination as NSString).appendingPathComponent(item.name)

                if item.isDirectory {
                    guard let folder = await folderOfItsOwn(localPath, source: item.path, batchPolicy: &batchPolicy,
                                                            claimed: claimed, memory: memory) else {
                        stats.filesSkipped += 1; filesDone += 1; continue
                    }
                    await downloadDirectoryRecursive(
                        remotePath: item.path,
                        localPath: folder,
                        session: session, progress: progress,
                        bytesDone: &bytesDone, totalBytes: &totalBytes,
                        filesDone: &filesDone, totalFiles: totalFiles,
                        batchPolicy: &batchPolicy, stats: &stats, claimed: claimed, memory: memory)
                } else {
                    await downloadFile(
                        item, wanting: localPath, directory: localDestination,
                        session: session, progress: progress,
                        bytesDone: &bytesDone, totalBytes: totalBytes,
                        filesDone: filesDone, totalFiles: totalFiles,
                        batchPolicy: &batchPolicy, stats: &stats, claimed: claimed, memory: memory)
                }
                filesDone += 1
            }
            progress.close()
            // Whoever gave us onFailure OWNS the reporting: the queue paints its row red
            // with the reason and a continue button, and a modal on top of that is the
            // program shouting over its own answer. The summary here is only for callers
            // with nobody else to tell.
            if onFailure == nil { showTransferSummaryIfNeeded(stats: stats, operation: "download") }
            // Only signal success (→ source deletion for a move) when nothing was cancelled
            // and no file errored. Otherwise the source must stay put.
            if !progress.isCancelled && stats.errors.isEmpty && stats.filesSkipped == 0 { onSuccess?() }
            // …and the operation behind this transfer must not wear a green tick over a file
            // that never arrived: it ends as failed, so it can be continued.
            if !stats.errors.isEmpty { onFailure?(TransferIncomplete(issues: stats.errors)) }
            onCompletion?()
        }
    }

    /// Recursively download a remote directory to local filesystem.
    private func downloadDirectoryRecursive(
        remotePath: String, localPath: String,
        session: RemoteSession, progress: OperationProgressReporter,
        bytesDone: inout Int64, totalBytes: inout Int64,
        filesDone: inout Int, totalFiles: Int,
        batchPolicy: inout BatchConflictPolicy, stats: inout TransferStats,
        claimed: ClaimedNames, memory: TransferMemory
    ) async {
        // Create local directory
        do {
            try FileManager.default.createDirectory(
                atPath: localPath, withIntermediateDirectories: true)
        } catch {
            stats.errors.append((name: (remotePath as NSString).lastPathComponent,
                                 message: error.localizedDescription))
            return
        }

        // List remote directory contents
        guard let children = try? await Self.list(remotePath, on: session) else {
            stats.errors.append((name: (remotePath as NSString).lastPathComponent,
                                 message: "Failed to list directory"))
            return
        }

        // Что ляжет в эту папку — чтобы черновик одного не назвался именем другого.
        claimed.expect(children.map { (localPath as NSString).appendingPathComponent($0.name) })
        for child in children {
            if progress.isCancelled { break }

            let childLocalPath = (localPath as NSString).appendingPathComponent(child.name)

            if child.isDirectory {
                // Recurse into subdirectory
                guard let folder = await folderOfItsOwn(childLocalPath, source: child.path, batchPolicy: &batchPolicy,
                                                        claimed: claimed, memory: memory) else {
                    stats.filesSkipped += 1; continue
                }
                await downloadDirectoryRecursive(
                    remotePath: child.path,
                    localPath: folder,
                    session: session, progress: progress,
                    bytesDone: &bytesDone, totalBytes: &totalBytes,
                    filesDone: &filesDone, totalFiles: totalFiles,
                    batchPolicy: &batchPolicy, stats: &stats, claimed: claimed, memory: memory)
            } else {
                await downloadFile(
                    child, wanting: childLocalPath, directory: localPath,
                    session: session, progress: progress,
                    bytesDone: &bytesDone, totalBytes: totalBytes,
                    filesDone: filesDone, totalFiles: totalFiles,
                    batchPolicy: &batchPolicy, stats: &stats, claimed: claimed, memory: memory)
            }
        }
    }

    /// Один файл: куда ему лечь, решено в прошлый заход или решается сейчас.
    private func downloadFile(
        _ item: FileItem, wanting localPath: String, directory: String,
        session: RemoteSession, progress: OperationProgressReporter,
        bytesDone: inout Int64, totalBytes: Int64,
        filesDone: Int, totalFiles: Int,
        batchPolicy: inout BatchConflictPolicy, stats: inout TransferStats,
        claimed: ClaimedNames, memory: TransferMemory
    ) async {
        let source = Self.address(item.path, on: session)
        var place: (path: String, replaces: Bool)?
        if let earlier = memory.place(of: item.path, wanting: localPath) {
            let isThere = DarwinFileOperations.rawStat(earlier.path).exists
            if earlier.isDone, isThere {
                // Скачан в прошлый заход и лежит на месте: о своём же файле не спрашивают.
                claimed.claim(earlier.path)
                bytesDone += Int64(item.size)
                stats.filesTransferred += 1
                return
            }
            if !isThere || earlier.replaces, !claimed.isBusyElsewhere(earlier.path) {
                claimed.claim(earlier.path)
                place = (earlier.path, earlier.replaces)
            } else {
                // Имя заняли, пока передача стояла, — о такой замене не спрашивали. Спросить; а
                // свой черновик под прежним именем больше ничей.
                let draft = localDraft(for: earlier.path, claimed: claimed, memory: memory)
                if drafts.belongs(draft, to: source) {
                    try? FileManager.default.removeItem(atPath: draft)
                    drafts.forget(draft)
                }
                memory.forget(item.path, wanting: localPath)
                claimed.release(earlier.path)
            }
        }
        if place == nil {
            place = await resolveDownloadConflict(
                localPath: localPath, fileName: item.name,
                directory: directory, batchPolicy: &batchPolicy, claimed: claimed)
            if let place {
                memory.settle(item.path, wanting: localPath, at: place.path, replaces: place.replaces)
            }
        }
        guard let place else {
            stats.filesSkipped += 1   // conflict → user skipped; source must stay
            return
        }
        // Пока файл едет, ни имя, ни черновик другой передаче не достанутся.
        let draft = localDraft(for: place.path, claimed: claimed, memory: memory)
        PlacesInUse.take([place.path, draft], for: memory)
        defer { PlacesInUse.release([place.path, draft], by: memory) }
        do {
            let landed = try await downloadSingleFile(
                item, to: place.path, draft: draft, replaces: place.replaces, claimed: claimed,
                session: session, progress: progress,
                bytesDone: &bytesDone, totalBytes: totalBytes,
                filesDone: filesDone, totalFiles: totalFiles)
            if landed.path != place.path {
                claimed.claim(landed.path)
                memory.settle(item.path, wanting: localPath, at: landed.path, replaces: false)
            }
            memory.finish(item.path, wanting: localPath, mark: landed.mark)
            stats.filesTransferred += 1
        } catch {
            note(error, for: item.name, in: &stats)
        }
    }

    private func downloadSingleFile(
        _ item: FileItem, to localPath: String, draft: String, replaces: Bool, claimed: ClaimedNames,
        session: RemoteSession, progress: OperationProgressReporter,
        bytesDone: inout Int64, totalBytes: Int64,
        filesDone: Int, totalFiles: Int
    ) async throws -> (path: String, mark: SourceMark) {
        let itemSize = Int64(item.size)
        let captured = bytesDone
        progress.update(
            currentFile: item.name,
            progress: Double(captured) / Double(totalBytes),
            bytesDone: captured, bytesTotal: totalBytes,
            filesDone: filesDone, filesTotal: totalFiles
        )
        let landed = try await downloadResumably(
            item, to: localPath, draft: draft, replaces: replaces, claimed: claimed,
            session: session, progress: progress
        ) { done in
            Task { @MainActor in
                progress.update(
                    currentFile: item.name,
                    progress: Double(captured + done) / Double(totalBytes),
                    bytesDone: captured + done, bytesTotal: totalBytes,
                    filesDone: filesDone, filesTotal: totalFiles
                )
            }
        }
        bytesDone += itemSize
        return landed
    }

    // MARK: - Чей это файл и чей кусок

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Место на сервере одной строкой: путь вместе с тем, какой это сервер.
    private static func address(_ path: String, on session: RemoteSession) -> String {
        let to = session.connection
        return "\(to.proto.rawValue)://\(to.username)@\(to.host):\(to.effectivePort)/\(to.s3Bucket)|\(path)"
    }

    /// Содержимое папки сервера без «..», которую некоторые из них кладут в список.
    private static func list(_ path: String, on session: RemoteSession) async throws -> [FileItem] {
        try await session.fileSystem.listDirectory(at: path).filter { $0.name != ".." && $0.name != "." }
    }

    /// Каким файл на сервере лежит сейчас. Ничего — его там нет или спросить не удалось.
    private func freshItem(at path: String, on session: RemoteSession) async -> FileItem? {
        let items = try? await Self.list(session.fileSystem.parentPath(for: path), on: session)
        let name = (path as NSString).lastPathComponent
        return items?.first { $0.name == name && !$0.isDirectory }
    }

    /// Черновик для скачивания. Файл «имя.part», который программа не заводила, — чужой.
    private func localDraft(for path: String, claimed: ClaimedNames, memory: TransferMemory) -> String {
        claimed.draft(for: path) { draft in
            PlacesInUse.isTaken(draft, byOtherThan: memory)
                || (DarwinFileOperations.rawStat(draft).exists && !drafts.isOurs(draft))
        }
    }

    /// Черновик для отправки — имя в папке сервера.
    private func remoteDraft(for name: String, in folder: String, session: RemoteSession,
                             claimed: ClaimedNames, memory: TransferMemory) -> String {
        claimed.draft(for: name) { draft in
            let place = Self.address(Self.joined(folder, draft), on: session)
            return PlacesInUse.isTaken(place, byOtherThan: memory)
                || (claimed.isPresent(draft) && !drafts.isOurs(place))
        }
    }

    // MARK: - One file, survivably

    /// Download into a `.part` twin and give it the real name only when it is whole.
    ///
    /// Two things follow from that. A break leaves an obvious leftover instead of a file that
    /// LOOKS finished, and the next attempt continues from it rather than from zero. The
    /// `report` closure is each caller's own progress arithmetic — the batch bar counts
    /// differently for a plain download and for a remote-to-remote copy.
    /// - Parameter replaces: то, что лежит под этим именем, человек согласился заменить.
    /// - Returns: где файл лёг на самом деле и каким он был на сервере.
    @discardableResult
    private func downloadResumably(_ item: FileItem, to localPath: String, draft: String? = nil,
                                   replaces: Bool = false, claimed: ClaimedNames? = nil,
                                   session: RemoteSession,
                                   progress: OperationProgressReporter,
                                   report: @escaping (Int64) -> Void) async throws -> (path: String, mark: SourceMark) {
        let remotePath = item.path
        let part = draft ?? ResumableTransfer.partPath(for: localPath)
        let source = Self.address(remotePath, on: session)
        var mark = SourceMark(item)
        if ResumableTransfer.sizeOnDisk(part) > 0 {
            // Кусок с прошлого раза. Список в панели мог устареть — каким файл стал, скажет сервер.
            if let fresh = await freshItem(at: remotePath, on: session) { mark = SourceMark(fresh) }
            if !drafts.fits(part, source: source, mark: mark) { try? FileManager.default.removeItem(atPath: part) }
        }
        drafts.note(part, source: source, mark: mark)
        var attempt = 0, resumed = false
        let stall = ResumableTransfer.StallWatch()
        // Plain values for the knock: it runs in a child task, which must not drag the whole
        // session across threads just to learn an address.
        let host = session.connection.host
        let port = session.connection.effectivePort
        try await ResumableTransfer.run(
            totalSize: mark.size,
            canResume: session.fileSystem.supportsResume,
            sizeSoFar: {
                let size = ResumableTransfer.sizeOnDisk(part)
                attempt += 1
                // Связь рвалась — за это время файл на сервере могли заменить.
                if size > 0, attempt > 1, let fresh = await self.freshItem(at: remotePath, on: session),
                   SourceMark(fresh) != mark {
                    mark = SourceMark(fresh)
                    self.drafts.note(part, source: source, mark: mark)
                    try? FileManager.default.removeItem(atPath: part)
                    resumed = false
                    return 0
                }
                if size > 0 { resumed = true }
                return size
            },
            discard: { resumed = false; try? FileManager.default.removeItem(atPath: part) },
            isCancelled: { progress.isCancelled },
            announce: { progress.setTrouble($0) },
            linkIsBack: { await ResumableTransfer.serverAnswers(host: host, port: port) },
            revive: { await Self.rebuildLink(session) }
        ) { offset in
            try await session.fileSystem.download(remotePath: remotePath, to: part,
                                                  resumeFrom: offset) { done, _ in
                Self.speak(stall.note(bytes: done), to: progress)
                report(done)
                // Block this transfer thread while the operation is paused (queue Pause or the
                // cancel-confirmation freeze), then report the real cancel state. Just returning
                // isCancelled would ignore Pause entirely.
                _ = progress.waitWhilePaused()
                return progress.isCancelled
            }
        }

        try await checkWhole(part, of: item, resumed: resumed, mark: mark, session: session)

        // Заменить разрешали файл, который там лежал. Папка и то, что появилось, пока этот ехал, —
        // другое дело: скачанное встаёт рядом. Прежний файл заранее не убирают: не удастся занять
        // его место — он останется как был.
        var target = localPath
        while true {
            let there = DarwinFileOperations.rawStat(target)
            if there.exists, replaces, !there.isDir, target == localPath {
                try DarwinFileOperations.replace(from: part, to: target, move: true)
                break
            }
            if !there.exists {
                let refusal = DarwinFileOperations.renameExclusive(from: part, to: target)
                if refusal == 0 { break }
                if refusal != EEXIST {
                    try DarwinFileOperations.move(from: part, to: target)
                    break
                }
            }
            let folder = (localPath as NSString).deletingLastPathComponent
            target = (folder as NSString).appendingPathComponent(DialogService.generateCopyName(
                for: (localPath as NSString).lastPathComponent, in: folder, avoiding: claimed))
        }
        drafts.forget(part)
        return (target, mark)
    }

    /// Целый ли файл пришёл — и один ли он: не склеен ли из двух версий.
    private func checkWhole(_ part: String, of item: FileItem, resumed: Bool, mark: SourceMark,
                            session: RemoteSession) async throws {
        let got = ResumableTransfer.sizeOnDisk(part)
        // Размер ссылки — это длина её пути, а скачивается то, на что она указывает.
        let isShort = !item.isSymlink && got < mark.size
        guard resumed || isShort else { return }
        let fresh = await freshItem(at: item.path, on: session)
        if resumed, let fresh, SourceMark(fresh) != mark {
            try? FileManager.default.removeItem(atPath: part)
            drafts.forget(part)
            throw RemoteFileSystemError.transferFailed(L("network.error.sourceChanged"))
        }
        // Файл на сервере стал короче, чем помнит панель, — пришёл он весь.
        if isShort, fresh.map({ Int64(clamping: $0.size) }) != got {
            func size(_ bytes: Int64) -> String { ByteText.file(bytes) }
            throw RemoteFileSystemError.localDisk(L("network.error.truncated", size(got), size(mark.size)))
        }
    }

    /// The same idea pointing the other way: the half-sent twin lives on the SERVER and is
    /// renamed there once the last byte is across.
    /// - Parameter replaces: файл под этим именем человек согласился заменить.
    /// - Returns: под каким именем файл лёг на самом деле.
    private func uploadResumably(localPath: String, to name: String, in folder: String, draft draftName: String,
                                 size: Int64, replaces: Bool, claimed: ClaimedNames,
                                 session: RemoteSession,
                                 progress: OperationProgressReporter,
                                 attempts: Int = ResumableTransfer.attempts,
                                 report: @escaping (Int64) -> Void) async throws -> String {
        // S3 и подобные ему продолжают отправку сами: у них незавершённая заливка лежит
        // на сервере. Черновик под чужим именем им не нужен, а переименование в конце
        // обернулось бы копированием всего объекта в хранилище.
        let direct = session.fileSystem.uploadResumesItself
        let part = Self.joined(folder, direct ? name : draftName)
        let partPlace = Self.address(part, on: session)
        var mark = SourceMark(path: localPath) ?? SourceMark(size: size, date: .distantPast)
        var attempt = 0, resumed = false
        let stall = ResumableTransfer.StallWatch()
        // Plain values for the knock: it runs in a child task, which must not drag the whole
        // session across threads just to learn an address.
        let host = session.connection.host
        let port = session.connection.effectivePort
        try await ResumableTransfer.run(
            totalSize: size,
            canResume: session.fileSystem.supportsResume,
            attempts: attempts,
            sizeSoFar: {
                guard !direct else { return 0 }
                attempt += 1
                // Продолжают только начало этого же файла, и только если он с тех пор не менялся.
                let fits = self.drafts.fits(partPlace, source: localPath, mark: mark)
                    && (attempt == 1 || SourceMark(path: localPath) == mark)
                mark = SourceMark(path: localPath) ?? mark
                self.drafts.note(partPlace, source: localPath, mark: mark)
                let there = await self.remoteSize(of: part, session: session) ?? 0
                if there > 0, !fits {
                    try? await session.fileSystem.deleteItem(at: part, isDirectory: false)
                    resumed = false
                    return 0
                }
                if there > 0 { resumed = true }
                return there
            },
            discard: {
                guard !direct else { return }
                resumed = false
                try? await session.fileSystem.deleteItem(at: part, isDirectory: false)
            },
            isCancelled: { progress.isCancelled },
            announce: { progress.setTrouble($0) },
            linkIsBack: { await ResumableTransfer.serverAnswers(host: host, port: port) },
            revive: { await Self.rebuildLink(session) }
        ) { offset in
            try await session.fileSystem.upload(localPath: localPath, to: part,
                                                resumeFrom: offset) { done, _ in
                Self.speak(stall.note(bytes: done), to: progress)
                report(done)
                _ = progress.waitWhilePaused()
                return progress.isCancelled
            }
        }

        guard !direct else { return name }
        if resumed, SourceMark(path: localPath) != mark {
            try? await session.fileSystem.deleteItem(at: part, isDirectory: false)
            drafts.forget(partPlace)
            throw RemoteFileSystemError.transferFailed(L("network.error.sourceChanged"))
        }

        // FTP will not rename onto an occupied name, so a file the user chose to replace goes
        // first. Its removal is deliberate and already answered for. An EMPTY file occupies
        // the name just the same — what matters is that it is there, not how big it is.
        // A folder is never replaced by a file, and neither is a file that appeared while this
        // one was on its way: nobody was asked about those, so ours lands beside them. Not
        // knowing what is there is no permission either — a failed listing stops here, and the
        // whole draft waits for "Continue".
        let there = try await Self.list(folder, on: session).filter { $0.name != draftName }
        remember(there, in: claimed)
        var finalName = name
        if let twin = twin(of: name, among: there, on: session) {
            if replaces, !twin.isDirectory {
                try? await session.fileSystem.deleteItem(at: Self.joined(folder, twin.name), isDirectory: false)
            } else {
                finalName = generateRemoteCopyName(for: name, claimed: claimed)
            }
        }
        try await session.fileSystem.rename(at: part, to: finalName)
        drafts.forget(partPlace)
        return finalName
    }

    /// Вернуть на сервер файл, правленый в местной копии, — той же дорогой, что и всякая отправка:
    /// черновиком рядом, и только целым он встаёт на место прежнего.
    func replaceFile(at remotePath: String, with localPath: String, on session: RemoteSession,
                     progress: OperationProgressReporter, attempts: Int = ResumableTransfer.attempts) async throws {
        let folder = session.fileSystem.parentPath(for: remotePath)
        let name = (remotePath as NSString).lastPathComponent
        let size = SourceMark(path: localPath)?.size ?? 0
        let claimed = ClaimedNames(caseSensitive: session.connection.proto == .s3), memory = TransferMemory()
        // Файл правили долго, и связь могла уснуть: тогда её поднимают заново.
        let there: [FileItem]
        do { there = try await Self.list(folder, on: session) } catch {
            await Self.rebuildLink(session)
            there = try await Self.list(folder, on: session)
        }
        remember(there, in: claimed)
        let draft = remoteDraft(for: name, in: folder, session: session, claimed: claimed, memory: memory)
        let places = [name, draft].map { Self.address(Self.joined(folder, $0), on: session) }
        PlacesInUse.take(places, for: memory)
        defer { PlacesInUse.release(places, by: memory) }
        _ = try await uploadResumably(
            localPath: localPath, to: name, in: folder, draft: draft, size: size, replaces: true,
            claimed: claimed, session: session, progress: progress, attempts: attempts
        ) { done in
            Task { @MainActor in
                progress.update(currentFile: name, progress: size > 0 ? Double(done) / Double(size) : 0,
                                bytesDone: done, bytesTotal: size, filesDone: 0, filesTotal: 1)
            }
        }
    }

    /// The item holding this name on the server: under the very name, or — where the server may
    /// not tell letter case apart — under one that differs in case only.
    private func twin(of name: String, among items: [FileItem], on session: RemoteSession) -> FileItem? {
        if let exact = items.first(where: { $0.name == name }) { return exact }
        guard session.connection.proto != .s3 else { return nil }
        let folded = name.folding(options: .caseInsensitive, locale: nil)
        return items.first { $0.name.folding(options: .caseInsensitive, locale: nil) == folded }
    }

    /// A link that dropped leaves the session dead, and NOTHING else revives it: the connect
    /// happens once, when the operation starts. Without this a retry talks to a dead handle,
    /// gets "not connected" instantly, and burns every attempt in a blink.
    ///
    /// Torn down and rebuilt UNCONDITIONALLY between attempts. Asking "am I connected?"
    /// first does not work: after a break the C++ core knows the socket is dead while the
    /// Swift wrapper still says connected, and a revive that trusted the wrapper did
    /// nothing — which is exactly how a restored network changed nothing.
    private static func rebuildLink(_ session: RemoteSession) async {
        session.fileSystem.disconnect()
        try? await session.fileSystem.connect()
        // A connect that failed (the network is still down) is not reported from here: the
        // next transfer attempt will meet the dead session, fail, and take the next wait.
    }


    /// Raise or lower the stall line. Called from the transfer thread, so the words cross to
    /// the main actor here — and only on a CHANGE, not once a second.
    private static func speak(_ word: ResumableTransfer.StallWatch.Word,
                              to progress: OperationProgressReporter) {
        switch word {
        case .nothing:
            break
        case .say(let text):
            Task { @MainActor in progress.setTrouble(text) }
        case .quiet:
            Task { @MainActor in progress.setTrouble(nil) }
        }
    }

    /// How much of a file is already on the server; nil when there is no such file — which
    /// is not the same as an empty one. The protocol has no stat of its own, so the parent
    /// listing answers it — once per attempt, never per byte.
    private func remoteSize(of path: String, session: RemoteSession) async -> Int64? {
        let parent = session.fileSystem.parentPath(for: path)
        let name = (path as NSString).lastPathComponent
        let items = try? await session.fileSystem.listDirectory(at: parent)
        guard let match = items?.first(where: { $0.name == name }) else { return nil }
        return Int64(match.size)
    }

    /// Check if local file exists; show conflict dialog if needed.
    /// Returns resolved path (may be renamed), or nil to skip.
    private func resolveDownloadConflict(
        localPath: String, fileName: String, directory: String,
        batchPolicy: inout BatchConflictPolicy, claimed: ClaimedNames
    ) async -> (path: String, replaces: Bool)? {
        // Имя уже отдано другому файлу этой же операции: заменять его нельзя и спрашивать не о чем.
        if claimed.isClaimed(localPath) { return (nameOfItsOwn(localPath, claimed: claimed), false) }
        let there = DarwinFileOperations.rawStat(localPath)
        guard there.exists else {
            claimed.claim(localPath)
            return (localPath, false)
        }
        switch await answer(about: fileName, canReplace: !there.isDir, batchPolicy: &batchPolicy) {
        case .skip:
            return nil
        // Пока человек думал, имя могла занять другая передача.
        case .replace where !claimed.isClaimed(localPath):
            // Старый файл остаётся, пока новый не скачан целиком (см. downloadResumably).
            claimed.claim(localPath)
            return (localPath, true)
        case .replace, .keepBoth:
            let path = copyPath(for: localPath, claimed: claimed)
            claimed.claim(path)
            return (path, false)
        }
    }

    private enum ConflictAnswer { case replace, keepBoth, skip }

    /// Спросить о занятом имени — или ответить, как велено «для всех». «Заменить все» сказано о
    /// файлах: папку файлом не заменяют, и наоборот, поэтому такие остаются оба.
    private func answer(about fileName: String, canReplace: Bool,
                        batchPolicy: inout BatchConflictPolicy) async -> ConflictAnswer {
        switch batchPolicy {
        case .replaceAll: return canReplace ? .replace : .keepBoth
        case .skipAll: return .skip
        case .askEach: break
        }
        // One conflict dialog at a time — parallel transfers must not stack modals.
        await ConflictDialogGate.acquire()
        defer { ConflictDialogGate.release() }
        let result = await fcxlPresentModalAsync { self.askConflict(fileName, canReplace) }
        switch result.choice {
        case .replace:
            if result.applyToAll { batchPolicy = .replaceAll }
            return canReplace ? .replace : .keepBoth
        case .makeCopy:
            return .keepBoth   // each copy gets a unique name, so "all" adds nothing here
        case .cancel:
            if result.applyToAll { batchPolicy = .skipAll }
            return .skip
        }
    }

    private func copyPath(for localPath: String, claimed: ClaimedNames) -> String {
        let folder = (localPath as NSString).deletingLastPathComponent
        return (folder as NSString).appendingPathComponent(DialogService.generateCopyName(
            for: (localPath as NSString).lastPathComponent, in: folder, avoiding: claimed))
    }

    /// Имя для папки (или файла), которое в этой операции не занято: совпавшему — с пометкой
    /// «копия». Папка, лежавшая там раньше, по-прежнему объединяется со скачанной.
    private func nameOfItsOwn(_ localPath: String, claimed: ClaimedNames) -> String {
        let path = claimed.isClaimed(localPath) ? copyPath(for: localPath, claimed: claimed) : localPath
        claimed.claim(path)
        return path
    }

    /// То же для папки, с памятью о прошлом заходе: недокачанное в ней ждёт под её именем.
    /// Ничего — под этим именем лежит файл, и человек решил папку пропустить.
    private func folderOfItsOwn(_ localPath: String, source: String, batchPolicy: inout BatchConflictPolicy,
                                claimed: ClaimedNames, memory: TransferMemory) async -> String? {
        if let earlier = memory.place(of: source, wanting: localPath) {
            claimed.claim(earlier.path)
            return earlier.path
        }
        var path = localPath
        let isFileThere = !claimed.isClaimed(localPath) && DarwinFileOperations.rawStat(localPath).exists
            && !Self.isFolder(localPath)
        if isFileThere {
            guard await answer(about: (localPath as NSString).lastPathComponent, canReplace: false,
                               batchPolicy: &batchPolicy) != .skip else { return nil }
            path = copyPath(for: localPath, claimed: claimed)
            claimed.claim(path)
        } else {
            path = nameOfItsOwn(localPath, claimed: claimed)
        }
        memory.settle(source, wanting: localPath, at: path, replaces: false)
        return path
    }

    // MARK: - Upload (local → remote)

    func uploadItems(_ items: [FileItem], to session: RemoteSession,
                     remoteDestination: String,
                     reporter: OperationProgressReporter? = nil,
                     memory: TransferMemory? = nil,
                     onCompletion: (() -> Void)? = nil,
                     onSuccess: (() -> Void)? = nil,
                     onFailure: ((Error) -> Void)? = nil) {
        let totalFiles = items.count
        let title = totalFiles == 1
            ? L("queue.uploadSingle", items[0].name)
            : L("queue.uploadMultiple", totalFiles)

        let progress: OperationProgressReporter = reporter
            ?? dialogService.showProgress(title: title, message: "", cancelHandler: nil)

        Task {
            var filesDone = 0
            var totalBytes: Int64 = 0
            // Calculate total size including subdirectories
            for item in items {
                totalBytes += calculateLocalSize(at: item.path)
            }
            if totalBytes == 0 { totalBytes = 1 }
            var bytesDone: Int64 = 0
            var batchPolicy: BatchConflictPolicy = .askEach
            var stats = TransferStats()
            let memory = memory ?? TransferMemory()
            // Pre-fetch remote listing for conflict detection. Not knowing what is there is no
            // permission to write over it: without the list nothing is sent.
            var existing: [FileItem]?
            do { existing = try await Self.list(remoteDestination, on: session) } catch {
                note(error, for: remoteDestination, in: &stats)
            }
            let claimed = claimedNames(on: session, for: items.map(\.name), in: remoteDestination,
                                       existing: existing ?? [], memory: memory)

            for item in existing == nil ? [] : items {
                if progress.isCancelled { break }

                switch await uploadName(for: item.name, source: item.path, isDirectory: item.isDirectory,
                                        in: remoteDestination, session: session,
                                        batchPolicy: &batchPolicy, claimed: claimed, memory: memory) {
                case .skip:
                    stats.filesSkipped += 1
                case .alreadySent:
                    bytesDone += Int64(item.size); stats.filesTransferred += 1
                case .send(let name, _) where item.isDirectory:
                    await uploadDirectoryRecursive(
                        localPath: item.path, remotePath: Self.joined(remoteDestination, name),
                        session: session, progress: progress,
                        bytesDone: &bytesDone, totalBytes: totalBytes,
                        filesDone: filesDone, totalFiles: totalFiles,
                        batchPolicy: &batchPolicy, stats: &stats, memory: memory)
                case .send(let name, let replaces):
                    await uploadFile(
                        item.path, size: Int64(item.size), as: name, in: remoteDestination, replaces: replaces,
                        session: session, progress: progress,
                        bytesDone: &bytesDone, totalBytes: totalBytes,
                        filesDone: filesDone, totalFiles: totalFiles,
                        stats: &stats, claimed: claimed, memory: memory)
                }
                filesDone += 1
            }
            progress.close()
            // Whoever gave us onFailure OWNS the reporting: the queue paints its row red
            // with the reason and a continue button, and a modal on top of that is the
            // program shouting over its own answer. The summary here is only for callers
            // with nobody else to tell.
            if onFailure == nil { showTransferSummaryIfNeeded(stats: stats, operation: "upload") }
            // Only signal success (→ source deletion for a move) when nothing was cancelled
            // and no file errored.
            if !progress.isCancelled && stats.errors.isEmpty && stats.filesSkipped == 0 { onSuccess?() }
            if !stats.errors.isEmpty { onFailure?(TransferIncomplete(issues: stats.errors)) }
            onCompletion?()
        }
    }

    /// Один файл — под именем, о котором уже договорились.
    private func uploadFile(
        _ localPath: String, size: Int64, as name: String, in remoteFolder: String, replaces: Bool,
        session: RemoteSession, progress: OperationProgressReporter,
        bytesDone: inout Int64, totalBytes: Int64,
        filesDone: Int, totalFiles: Int,
        stats: inout TransferStats, claimed: ClaimedNames, memory: TransferMemory
    ) async {
        let ownName = (localPath as NSString).lastPathComponent
        let wanted = Self.joined(remoteFolder, ownName)
        let captured = bytesDone
        progress.update(
            currentFile: ownName,
            progress: Double(captured) / Double(totalBytes),
            bytesDone: captured, bytesTotal: totalBytes,
            filesDone: filesDone, filesTotal: totalFiles
        )
        // Пока файл едет, ни имя, ни черновик другой передаче не достанутся.
        let draft = remoteDraft(for: name, in: remoteFolder, session: session, claimed: claimed, memory: memory)
        let places = [name, draft].map { Self.address(Self.joined(remoteFolder, $0), on: session) }
        PlacesInUse.take(places, for: memory)
        defer { PlacesInUse.release(places, by: memory) }
        do {
            let landed = try await uploadResumably(
                localPath: localPath, to: name, in: remoteFolder, draft: draft, size: size,
                replaces: replaces, claimed: claimed, session: session, progress: progress
            ) { done in
                Task { @MainActor in
                    progress.update(
                        currentFile: ownName,
                        progress: Double(captured + done) / Double(totalBytes),
                        bytesDone: captured + done, bytesTotal: totalBytes,
                        filesDone: filesDone, filesTotal: totalFiles
                    )
                }
            }
            if landed != name {
                claimed.claim(landed)
                memory.settle(localPath, wanting: wanted, at: Self.joined(remoteFolder, landed), replaces: false)
            }
            bytesDone += size
            memory.finish(localPath, wanting: wanted)
            stats.filesTransferred += 1
        } catch {
            note(error, for: ownName, in: &stats)
        }
    }

    /// Recursively upload a local directory to remote server.
    private func uploadDirectoryRecursive(
        localPath: String, remotePath: String,
        session: RemoteSession, progress: OperationProgressReporter,
        bytesDone: inout Int64, totalBytes: Int64,
        filesDone: Int, totalFiles: Int,
        batchPolicy: inout BatchConflictPolicy, stats: inout TransferStats, memory: TransferMemory
    ) async {
        let dirName = (remotePath as NSString).lastPathComponent
        let parentPath = (remotePath as NSString).deletingLastPathComponent
        var isNew = true
        do {
            try await session.fileSystem.createDirectory(at: parentPath, name: dirName)
        } catch {
            isNew = false   // Directory might already exist — continue
        }

        // Pre-fetch remote listing for conflict detection. A folder just created is empty even
        // if the server will not list it; any other must say what it holds.
        let existing: [FileItem]
        do { existing = try await Self.list(remotePath, on: session) } catch {
            guard isNew else {
                note(error, for: dirName, in: &stats)
                return
            }
            existing = []
        }

        // List local directory
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: localPath) else {
            stats.errors.append((name: dirName, message: "Cannot read local directory"))
            return
        }

        let claimed = claimedNames(on: session, for: contents, in: remotePath,
                                   existing: existing, memory: memory)
        for childName in contents {
            if progress.isCancelled { break }

            let childLocalPath = (localPath as NSString).appendingPathComponent(childName)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: childLocalPath, isDirectory: &isDir) else {
                continue
            }

            switch await uploadName(for: childName, source: childLocalPath, isDirectory: isDir.boolValue,
                                    in: remotePath, session: session,
                                    batchPolicy: &batchPolicy, claimed: claimed, memory: memory) {
            case .skip:
                stats.filesSkipped += 1
            case .alreadySent:
                bytesDone += calculateLocalSize(at: childLocalPath); stats.filesTransferred += 1
            case .send(let name, _) where isDir.boolValue:
                await uploadDirectoryRecursive(
                    localPath: childLocalPath, remotePath: Self.joined(remotePath, name),
                    session: session, progress: progress,
                    bytesDone: &bytesDone, totalBytes: totalBytes,
                    filesDone: filesDone, totalFiles: totalFiles,
                    batchPolicy: &batchPolicy, stats: &stats, memory: memory)
            case .send(let name, let replaces):
                await uploadFile(
                    childLocalPath, size: calculateLocalSize(at: childLocalPath), as: name, in: remotePath,
                    replaces: replaces, session: session, progress: progress,
                    bytesDone: &bytesDone, totalBytes: totalBytes,
                    filesDone: filesDone, totalFiles: totalFiles,
                    stats: &stats, claimed: claimed, memory: memory)
            }
        }
    }

    /// Calculate total size of a local path (file or directory, recursively).
    private func calculateLocalSize(at path: String) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }

        if !isDir.boolValue {
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            return (attrs?[.size] as? Int64) ?? 0
        }

        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(atPath: path) else { return 0 }
        while let child = enumerator.nextObject() as? String {
            let fullPath = (path as NSString).appendingPathComponent(child)
            let attrs = try? FileManager.default.attributesOfItem(atPath: fullPath)
            total += (attrs?[.size] as? Int64) ?? 0
        }
        return total
    }

    private static func joined(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    private enum UploadName {
        /// Отправлять под этим именем; заменять ли то, что под ним лежит, — уже спрошено.
        case send(String, replaces: Bool)
        /// Отправлен в прошлый заход и лежит на сервере.
        case alreadySent
        case skip
    }

    /// Имя на сервере для файла или папки: решённое в прошлый заход или решаемое сейчас.
    private func uploadName(for name: String, source: String, isDirectory: Bool, in remoteFolder: String,
                            session: RemoteSession, batchPolicy: inout BatchConflictPolicy,
                            claimed: ClaimedNames, memory: TransferMemory) async -> UploadName {
        let wanted = Self.joined(remoteFolder, name)
        if let earlier = memory.place(of: source, wanting: wanted) {
            let settled = (earlier.path as NSString).lastPathComponent
            let isThere = claimed.isPresent(settled)
            if !isDirectory, earlier.isDone, isThere {
                claimed.claim(settled)
                return .alreadySent
            }
            if isDirectory || ((!isThere || earlier.replaces) && !claimed.isBusyElsewhere(settled)) {
                claimed.claim(settled)
                return .send(settled, replaces: earlier.replaces)
            }
            // Имя заняли, пока передача стояла, — о такой замене не спрашивали. Спросить; а свой
            // черновик под прежним именем больше ничей.
            let draft = Self.joined(remoteFolder, remoteDraft(for: settled, in: remoteFolder, session: session,
                                                              claimed: claimed, memory: memory))
            let place = Self.address(draft, on: session)
            if drafts.belongs(place, to: source) {
                try? await session.fileSystem.deleteItem(at: draft, isDirectory: false)
                drafts.forget(place)
            }
            memory.forget(source, wanting: wanted)
            claimed.release(settled)
        }

        var remoteName = name
        var replaces = false
        if claimed.isClaimed(remoteName) {
            // Имя уже отдано другому файлу этой же операции: заменять его нельзя.
            remoteName = generateRemoteCopyName(for: remoteName, claimed: claimed)
        } else if claimed.isPresent(remoteName), !(isDirectory && claimed.isFolder(remoteName)) {
            // Папка с папкой сливается, о ней не спрашивают. Файл и папка друг друга не заменяют.
            switch await answer(about: remoteName, canReplace: !isDirectory && !claimed.isFolder(remoteName),
                                batchPolicy: &batchPolicy) {
            case .skip: return .skip
            case .replace where !claimed.isClaimed(remoteName): replaces = true
            case .replace, .keepBoth: remoteName = generateRemoteCopyName(for: remoteName, claimed: claimed)
            }
        }
        claimed.claim(remoteName)
        memory.settle(source, wanting: wanted, at: Self.joined(remoteFolder, remoteName), replaces: replaces)
        return .send(remoteName, replaces: replaces)
    }

    /// Generate unique copy name checking against existing remote files. Чужой недосланный
    /// черновик «имя.part» держит и само имя: иначе к его началу дописали бы свой файл.
    private func generateRemoteCopyName(for originalName: String, claimed: ClaimedNames) -> String {
        claimed.numbered(originalName, isTaken: {
            claimed.isPresent($0) || claimed.isPresent(ResumableTransfer.partPath(for: $0))
        }, candidate: { DialogService.copyName(for: originalName, number: $0) })
    }

    /// Имена, занятые в папке сервера: что там лежало и что решено в прошлый заход. Регистр букв
    /// наверняка различает только S3. FTP и SFTP бывают и на Mac, и на Windows, облака за rclone
    /// и часть WebDAV его не различают — а когда неизвестно, лишний вопрос лучше потерянного файла.
    private func claimedNames(on session: RemoteSession, for names: [String], in folder: String,
                              existing: [FileItem], memory: TransferMemory) -> ClaimedNames {
        let claimed = ClaimedNames(caseSensitive: session.connection.proto == .s3, wanted: names)
        claimed.isBusyElsewhere = {
            PlacesInUse.isTaken(Self.address(Self.joined(folder, $0), on: session), byOtherThan: memory)
        }
        remember(existing, in: claimed)
        for path in memory.settledPaths where Self.joined(folder, (path as NSString).lastPathComponent) == path {
            claimed.claim((path as NSString).lastPathComponent)
        }
        return claimed
    }

    private func remember(_ existing: [FileItem], in claimed: ClaimedNames) {
        claimed.notePresent(existing.filter { !$0.isDirectory }.map(\.name))
        claimed.notePresentFolders(existing.filter(\.isDirectory).map(\.name))
    }

    // MARK: - Delete on remote server

    /// - Parameter arrived: перенос: убрать только скачанное, и только если оно с тех пор не менялось.
    ///   Появившееся на сервере, пока шло скачивание, остаётся там. Ничего — удалить всё выбранное.
    func deleteRemoteItems(_ items: [FileItem], from session: RemoteSession,
                           only arrived: [String: SourceMark]? = nil,
                           onCompletion: (() -> Void)? = nil) {
        let totalFiles = items.count
        let title = totalFiles == 1
            ? L("queue.remoteDeleteSingle", items[0].name)
            : L("queue.remoteDeleteMultiple", totalFiles)

        let progress = dialogService.showProgress(title: title, message: "", cancelHandler: nil)
        // Server-side deletion has no byte-level progress, and files/totalFiles stalls at 0%
        // for a single file — show a live spinner instead of a bar frozen at ~1%.
        progress.setIndeterminate(true)

        Task {
            var filesDone = 0
            var stats = TransferStats()
            var left: [String] = []
            var listings: [String: [FileItem]] = [:]
            for item in items {
                if progress.isCancelled { break }
                progress.update(
                    currentFile: item.name,
                    progress: Double(filesDone) / Double(totalFiles),
                    bytesDone: 0, bytesTotal: 0,
                    filesDone: filesDone, filesTotal: totalFiles
                )
                do {
                    if let arrived {
                        let parent = session.fileSystem.parentPath(for: item.path)
                        if listings[parent] == nil { listings[parent] = try await Self.list(parent, on: session) }
                        // Каким он лежит сейчас. Уже нет — и убирать нечего.
                        if let now = listings[parent]?.first(where: { $0.path == item.path || $0.name == item.name }) {
                            try await deleteArrived(now, only: arrived, from: session, progress: progress, left: &left)
                        }
                        stats.filesTransferred += 1
                        filesDone += 1
                        continue
                    }
                    // Хранилище, умеющее снести папку целиком, делает это одним обращением.
                    // Наш обход дерева слал запрос на каждый файл: на папке в двести файлов
                    // это были минуты, и по окну нельзя было понять, идёт ли дело вообще.
                    if item.isDirectory, session.fileSystem.deletesTreesItself {
                        try await session.fileSystem.deleteItem(at: item.path, isDirectory: true)
                    } else if item.isDirectory {
                        try await deleteDirectoryRecursively(at: item.path, session: session)
                    } else {
                        try await session.fileSystem.deleteItem(at: item.path, isDirectory: false)
                    }
                    stats.filesTransferred += 1
                } catch {
                    note(error, for: item.name, in: &stats)
                }
                filesDone += 1
            }
            progress.close()
            showTransferSummaryIfNeeded(stats: stats, operation: "delete")
            if !left.isEmpty {
                let names = left.prefix(10).map { "• " + $0 }.joined(separator: "\n") + (left.count > 10 ? "\n…" : "")
                tell(L("button.move"), L("network.move.leftOnServer", names))
            }
            onCompletion?()
        }
    }

    /// Убрать с сервера то, что скачано; папку — только опустевшую.
    private func deleteArrived(_ item: FileItem, only arrived: [String: SourceMark], from session: RemoteSession,
                               progress: OperationProgressReporter, left: inout [String]) async throws {
        if progress.isCancelled { throw RemoteFileSystemError.transferCancelled }
        guard item.isDirectory else {
            if arrived[item.path] == SourceMark(item) {
                try await session.fileSystem.deleteItem(at: item.path, isDirectory: false)
            } else {
                left.append(item.name)
            }
            return
        }
        for child in try await Self.list(item.path, on: session) {
            try await deleteArrived(child, only: arrived, from: session, progress: progress, left: &left)
        }
        if try await Self.list(item.path, on: session).isEmpty {
            try await session.fileSystem.deleteItem(at: item.path, isDirectory: true)
        }
    }

    /// Recursively delete a remote directory: first delete all contents, then the empty directory.
    private func deleteDirectoryRecursively(at path: String, session: RemoteSession) async throws {
        let contents = try await session.fileSystem.listDirectory(at: path)
        for item in contents {
            if item.name == ".." { continue }
            if item.isDirectory {
                try await deleteDirectoryRecursively(at: item.path, session: session)
            } else {
                try await session.fileSystem.deleteItem(at: item.path, isDirectory: false)
            }
        }
        try await session.fileSystem.deleteItem(at: path, isDirectory: true)
    }

    // MARK: - Mkdir on remote server

    func createRemoteDirectory(name: String, at path: String, session: RemoteSession) async throws {
        try await session.fileSystem.createDirectory(at: path, name: name)
    }

    // MARK: - Remote → Remote move (server-side RNFR/RNTO, instant)

    func moveRemoteItems(_ items: [FileItem], on session: RemoteSession,
                         to remoteDest: String,
                         reporter: OperationProgressReporter? = nil,
                         onCompletion: (() -> Void)? = nil) {
        let totalFiles = items.count
        let title = totalFiles == 1
            ? L("button.move") + ": " + items[0].name
            : L("button.move") + ": \(totalFiles)"

        let progress: OperationProgressReporter = reporter
            ?? dialogService.showProgress(title: title, message: "", cancelHandler: nil)

        Task {
            var filesDone = 0
            var stats = TransferStats()
            var batchPolicy: BatchConflictPolicy = .askEach
            do {
                // Не узнав, что там лежит, переносить нельзя: занятое имя было бы затёрто молча.
                let existing = try await Self.list(remoteDest, on: session)
                let claimed = claimedNames(on: session, for: items.map(\.name), in: remoteDest,
                                           existing: existing, memory: TransferMemory())
                // Файл, который уже лежит в этой папке, своё имя сохраняет: тёзке из другой папки
                // заменять его нельзя, кто бы из них ни шёл первым.
                for item in items where Self.joined(remoteDest, item.name) == item.path { claimed.claim(item.name) }

                for item in items {
                    if progress.isCancelled { break }
                    progress.update(
                        currentFile: item.name,
                        progress: Double(filesDone) / Double(totalFiles),
                        bytesDone: 0, bytesTotal: 0,
                        filesDone: filesDone, filesTotal: totalFiles
                    )
                    await moveOnServer(item, to: remoteDest, session: session, progress: progress,
                                       batchPolicy: &batchPolicy, stats: &stats, claimed: claimed)
                    filesDone += 1
                }
            } catch {
                note(error, for: remoteDest, in: &stats)
            }
            progress.close()
            showTransferSummaryIfNeeded(stats: stats, operation: "move")
            onCompletion?()
        }
    }

    private func moveOnServer(_ item: FileItem, to folder: String, session: RemoteSession,
                              progress: OperationProgressReporter,
                              batchPolicy: inout BatchConflictPolicy, stats: inout TransferStats,
                              claimed: ClaimedNames) async {
        var name = item.name
        let wanted = Self.joined(folder, name)
        // Moving a file onto ITSELF (same directory) is a no-op — and must be caught
        // here, because otherwise the Replace branch below would delete the existing
        // file (which IS the source), then the move would fail with the source already
        // gone: data loss. This guards F6 same-folder moves and paste-into-own-folder.
        if wanted == item.path { return }
        do {
            if claimed.isClaimed(name) {
                // Имя уже отдано другому файлу этой же операции.
                name = generateRemoteCopyName(for: name, claimed: claimed)
            } else if let there = claimed.presentForm(of: name) {
                if item.isDirectory, there == name, claimed.isFolder(name) {
                    claimed.claim(name)
                    try await mergeOnServer(item, into: wanted, session: session, progress: progress,
                                            batchPolicy: &batchPolicy, stats: &stats)
                    return
                }
                switch await answer(about: name, canReplace: !item.isDirectory && !claimed.isFolder(name),
                                    batchPolicy: &batchPolicy) {
                case .skip:
                    stats.filesSkipped += 1
                    return
                case .replace:
                    try await session.fileSystem.deleteItem(at: Self.joined(folder, there), isDirectory: false)
                case .keepBoth:
                    name = generateRemoteCopyName(for: name, claimed: claimed)
                }
            }
            claimed.claim(name)
            try await session.fileSystem.moveItem(from: item.path, to: Self.joined(folder, name))
            stats.filesTransferred += 1
        } catch {
            note(error, for: item.name, in: &stats)
        }
    }

    /// Папка на папку с тем же именем: содержимое переезжает к тому, что там уже лежит, о
    /// совпавших файлах спрашивают, пропущенное остаётся на месте. Опустевшая папка убирается.
    private func mergeOnServer(_ source: FileItem, into target: String, session: RemoteSession,
                               progress: OperationProgressReporter,
                               batchPolicy: inout BatchConflictPolicy, stats: inout TransferStats) async throws {
        let children = try await Self.list(source.path, on: session)
        let claimed = claimedNames(on: session, for: children.map(\.name), in: target,
                                   existing: try await Self.list(target, on: session), memory: TransferMemory())
        for child in children {
            if progress.isCancelled { return }
            await moveOnServer(child, to: target, session: session, progress: progress,
                               batchPolicy: &batchPolicy, stats: &stats, claimed: claimed)
        }
        if try await Self.list(source.path, on: session).isEmpty {
            try await session.fileSystem.deleteItem(at: source.path, isDirectory: true)
        }
    }

    // MARK: - Remote → Remote copy (via temp file: download + upload)

    func copyRemoteItems(_ items: [FileItem], from sourceSession: RemoteSession,
                         to destSession: RemoteSession, remoteDest: String,
                         reporter: OperationProgressReporter? = nil,
                         onCompletion: (() -> Void)? = nil) {
        let totalFiles = items.count
        let title = totalFiles == 1
            ? L("button.copy") + ": " + items[0].name
            : L("button.copy") + ": \(totalFiles)"

        let progress: OperationProgressReporter = reporter
            ?? dialogService.showProgress(title: title, message: "", cancelHandler: nil)

        Task {
            let tempDir = (NSTemporaryDirectory() as NSString)
                .appendingPathComponent("fcxl-remote-copy-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(
                atPath: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: tempDir) }

            var filesDone = 0
            var totalBytes: Int64 = items.reduce(0) { $0 + Int64($1.size) }
            if totalBytes == 0 { totalBytes = 1 }
            var bytesDone: Int64 = 0
            var stats = TransferStats()
            var batchPolicy: BatchConflictPolicy = .askEach
            let memory = TransferMemory()
            // Pre-fetch destination listing for conflict detection: without it nothing is sent.
            var existing: [FileItem]?
            do { existing = try await Self.list(remoteDest, on: destSession) } catch {
                note(error, for: remoteDest, in: &stats)
            }
            let claimed = claimedNames(on: destSession, for: items.map(\.name), in: remoteDest,
                                       existing: existing ?? [], memory: memory)

            for item in existing == nil ? [] : items {
                if progress.isCancelled { break }

                // Check for conflicts on destination
                var remoteName = item.name, replaces = false
                if claimed.isClaimed(remoteName) {
                    // Имя уже отдано другому файлу этой же операции.
                    remoteName = generateRemoteCopyName(for: remoteName, claimed: claimed)
                } else if claimed.isPresent(remoteName) {
                    let answer = await answer(
                        about: remoteName, canReplace: !item.isDirectory && !claimed.isFolder(remoteName),
                        batchPolicy: &batchPolicy)
                    if answer == .skip { filesDone += 1; continue }
                    replaces = answer == .replace && !claimed.isClaimed(remoteName)
                    if !replaces { remoteName = generateRemoteCopyName(for: remoteName, claimed: claimed) }
                }
                claimed.claim(remoteName)
                let draft = remoteDraft(for: remoteName, in: remoteDest, session: destSession,
                                        claimed: claimed, memory: memory)
                let places = [remoteName, draft].map { Self.address(Self.joined(remoteDest, $0), on: destSession) }
                PlacesInUse.take(places, for: memory)
                defer { PlacesInUse.release(places, by: memory) }

                // У каждого файла своя папка: оборвись первый — его начало под общим именем
                // досталось бы второму, и тот дописался бы к чужому.
                let itemDir = (tempDir as NSString).appendingPathComponent("\(filesDone)")
                try? FileManager.default.createDirectory(atPath: itemDir, withIntermediateDirectories: true)
                let tempPath = (itemDir as NSString).appendingPathComponent(item.name)
                let itemSize = Int64(item.size)
                let captured = bytesDone

                // Phase 1: Download from source
                progress.update(
                    currentFile: "↓ " + item.name,
                    progress: Double(captured) / Double(totalBytes),
                    bytesDone: captured, bytesTotal: totalBytes,
                    filesDone: filesDone, filesTotal: totalFiles
                )

                do {
                    try await downloadResumably(
                        item, to: tempPath, session: sourceSession, progress: progress
                    ) { done in
                        Task { @MainActor in
                            progress.update(
                                currentFile: "↓ " + item.name,
                                progress: Double(captured + done / 2) / Double(totalBytes),
                                bytesDone: captured + done / 2, bytesTotal: totalBytes,
                                filesDone: filesDone, filesTotal: totalFiles
                            )
                        }
                    }

                    // Phase 2: Upload to destination (use remoteName which may be renamed for conflict)
                    progress.update(
                        currentFile: "↑ " + item.name,
                        progress: Double(captured + itemSize / 2) / Double(totalBytes),
                        bytesDone: captured + itemSize / 2, bytesTotal: totalBytes,
                        filesDone: filesDone, filesTotal: totalFiles
                    )

                    _ = try await uploadResumably(
                        localPath: tempPath, to: remoteName, in: remoteDest, draft: draft, size: itemSize,
                        replaces: replaces, claimed: claimed, session: destSession, progress: progress
                    ) { done in
                        Task { @MainActor in
                            progress.update(
                                currentFile: "↑ " + item.name,
                                progress: Double(captured + itemSize / 2 + done / 2) / Double(totalBytes),
                                bytesDone: captured + itemSize / 2 + done / 2, bytesTotal: totalBytes,
                                filesDone: filesDone, filesTotal: totalFiles
                            )
                        }
                    }

                    bytesDone += itemSize
                    stats.filesTransferred += 1
                } catch {
                    note(error, for: item.name, in: &stats)
                }

                // Cleanup temp file — вместе с недокачанным черновиком рядом с ним
                try? FileManager.default.removeItem(atPath: itemDir)
                drafts.forget(ResumableTransfer.partPath(for: tempPath))
                drafts.forget(Self.address(Self.joined(remoteDest, draft), on: destSession))
                filesDone += 1
            }
            progress.close()
            showTransferSummaryIfNeeded(stats: stats, operation: "copy")
            onCompletion?()
        }
    }

    // MARK: - Error summary

    /// A cancel is NOT an error. The person stopped the transfer on purpose; telling them
    /// afterwards that "the transfer finished with 1 error" is both wrong and rude, and it
    /// makes a deliberate stop look like a failure of the program. Everything else is kept.
    private func note(_ error: Error, for name: String, in stats: inout TransferStats) {
        guard !Self.isCancellation(error) else { return }
        stats.errors.append((name: name, message: error.localizedDescription))
    }

    static func isCancellation(_ error: Error) -> Bool {
        if let remote = error as? RemoteFileSystemError, case .transferCancelled = remote {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain
            && nsError.code == CocoaError.userCancelled.rawValue
    }

    private func showTransferSummaryIfNeeded(stats: TransferStats, operation: String) {
        guard !stats.errors.isEmpty else { return }
        let errorList = stats.errors.prefix(5).map { "• \($0.name): \($0.message)" }.joined(separator: "\n")
        let suffix = stats.errors.count > 5
            ? "\n... \(L("network.error.andMore", stats.errors.count - 5))"
            : ""
        DialogService.shared.showWarning(
            title: L("network.error.transferErrors", stats.errors.count),
            message: "\(L("network.error.filesTransferred", stats.filesTransferred))\n\n\(errorList)\(suffix)"
        )
    }
}

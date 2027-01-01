import AppKit
import Foundation
import SwiftUI

/// Следит за копиями файлов из облака и из архива, открытыми во внешних программах.
///
/// Enter на файле из облака открывает не сам файл, а его временную копию на диске —
/// иначе никак: Word не умеет читать из Google Drive. Человек правит и сохраняет, Word
/// честно пишет — в копию. Облако об этом не знает, и правки молча пропадали при
/// отключении. Теперь за копией следят: сохранил — спросим, отправить ли обратно. С документом,
/// открытым прямо из архива, то же самое.
///
/// Правило одно: сохранённое человеком не стирается без его согласия. Не вышло вернуть правки на
/// место — они ложатся в папку на Mac, и человеку говорят куда.
///
/// Слежение — это один взгляд на время правки файла раз в две секунды, не дороже.
/// Сохранение замечается по изменившемуся времени, но спрашиваем не сразу, а когда оно
/// устоялось: программы сохраняют не в один приём, и спросить на середине значило бы
/// отправить полфайла.
@MainActor
final class RemoteEditWatcher {

    static let shared = RemoteEditWatcher()

    /// Как часто заглядывать. Две секунды: незаметно для машины, быстро для человека.
    var interval: TimeInterval = 2
    /// Сколько раз пробовать отправить, если связь рвётся. В тестах — один.
    var attempts = ResumableTransfer.attempts

    // MARK: - Разговор с человеком (подменяется в тестах: модальному окну там взяться неоткуда)

    /// Отправлять ли правки в хранилище.
    var askToSend: (_ fileName: String, _ storageName: String) async -> Bool = { file, storage in
        await RemoteEditWatcher.ask(L("remoteEdit.changed.title"), L("remoteEdit.changed.message", file, storage),
                                    icon: "icloud.and.arrow.up",
                                    [L("remoteEdit.keepLocal"), L("remoteEdit.send")]) == 1
    }

    /// Записывать ли правки в архив.
    var askToRepack: (_ fileName: String, _ archiveName: String) async -> Bool = { file, archive in
        await RemoteEditWatcher.ask(L("editor.archiveUpdate.title"), L("remoteEdit.archive.message", file, archive),
                                    icon: "doc.zipper",
                                    [L("remoteEdit.archive.keep"), L("remoteEdit.archive.send")]) == 1
    }

    enum QuitAnswer { case send, discard, cancel }

    /// Что делать с правками, не вернувшимися на место, когда выходят из программы.
    var askBeforeQuit: (_ names: [String]) async -> QuitAnswer = { names in
        switch await RemoteEditWatcher.ask(L("remoteEdit.exit.title"),
                                           L("remoteEdit.quit.message", names.joined(separator: "\n")),
                                           icon: "exclamationmark.icloud",
                                           [L("button.cancel"), L("remoteEdit.quit.discard"), L("remoteEdit.quit.send")]) {
        case 2: return .send
        case 1: return .discard
        default: return .cancel
        }
    }

    /// Полоса отправки. В тестах подменяется на «без полосы».
    var makeProgress: (_ name: String) -> OperationProgressReporter? = { name in
        DialogService.shared.showProgress(title: L("remoteEdit.uploading", name), message: name, cancelHandler: nil)
    }

    /// Жалоба на неудавшуюся отправку. В тестах — молчит.
    var complain: (_ fileName: String, _ why: String) async -> Void = { file, why in
        await fcxlPresentModalAsync {
            DialogService.shared.showError(title: L("remoteEdit.uploadFailed.title"), message: "\(file): \(why)")
        }
    }

    /// Правки, которые не удалось вернуть, лежат теперь в папке на Mac.
    var reportRescued: (_ rescued: [Unsent], _ folder: String) async -> Void = { rescued, folder in
        let lines = rescued.map { edit in edit.reason.map { "\(edit.name) — \($0)" } ?? edit.name }
        await fcxlPresentModalAsync {
            DialogService.shared.showWarning(title: L("remoteEdit.rescued.title"),
                                             message: L("remoteEdit.rescued.message", lines.joined(separator: "\n"), folder))
        }
    }

    /// Куда их складывать.
    var rescueFolder: () -> String = {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
        return ((downloads ?? NSHomeDirectory()) as NSString).appendingPathComponent(L("remoteEdit.rescued.folder"))
    }

    private static func ask(_ title: String, _ message: String, icon: String, _ buttons: [String]) async -> Int? {
        await fcxlPresentModalAsync {
            FCXLMessageDialog.run(FCXLMessageConfig(
                title: title, message: message, icon: icon, iconColor: PanelAppearanceSettings.accentColor,
                buttons: buttons.enumerated().map {
                    FCXLMessageButton(title: $0.element, kind: $0.offset == buttons.count - 1 ? .primary : .normal)
                })).buttonIndex
        }
    }

    // MARK: - Кого сторожить

    /// Правки, которые на своё место так и не вернулись.
    struct Unsent: Equatable {
        /// Копия, в которой они лежат.
        let path: String
        let name: String
        /// Почему; ничего — человек сам не велел отправлять.
        var reason: String?
    }

    /// Откуда копия и куда возвращать правки.
    private enum Home {
        case server(item: FileItem, session: RemoteSession)
        case archive(path: String, entry: String, seen: SourceMark?, update: (_ edited: String) async throws -> Void)

        /// Имя файла там, откуда он взят.
        var name: String {
            switch self {
            case .server(let item, _): return item.name
            case .archive(_, let entry, _, _): return RemoteEditWatcher.name(entry)
            }
        }
    }

    private struct Watch {
        var home: Home
        /// Последнее замеченное состояние копии — чтобы дождаться, пока сохранение утихнет.
        var seen: SourceMark?
        /// Сохранение, про которое человек уже ответил (или отправка не удалась):
        /// то же самое не переспрашиваем — иначе вопрос долбил бы каждые две секунды.
        var answered: SourceMark?
        /// «Не отправлять»: о следующих сохранениях не спрашиваем до самого отключения.
        var declined = false
        var busy = false
    }

    /// Какой копия была, когда совпадала с оригиналом, помнит кэш: он же её и скачивал.
    private let cache = RemoteFileCache.shared
    private var watches: [String: Watch] = [:]
    private var timer: Timer?

    /// Копия открыта во внешней программе — с этого мгновения она под присмотром.
    func watch(localPath: String, item: FileItem, session: RemoteSession) {
        watch(localPath, home: .server(item: item, session: session))
    }

    /// Документ из архива открыт во внешней программе.
    /// - Parameter update: записать правленый файл обратно в архив.
    func watch(localPath: String, archive: String, entry: String,
               update: @escaping (_ edited: String) async throws -> Void) {
        watch(localPath, home: .archive(path: archive, entry: entry, seen: SourceMark(path: archive), update: update))
    }

    private func watch(_ path: String, home: Home) {
        cache.noteIfNew(path)
        // Открыли ту же копию снова: о прежнем ответе забываем, правки остаются правками.
        watches[path] = Watch(home: home, busy: watches[path]?.busy ?? false)
        startTimerIfNeeded()
    }

    /// Уже открытая копия этого документа: с правками — или пока архив не изменился.
    func copy(ofEntry entry: String, in archive: String) -> String? {
        watches.first { path, watch in
            guard case .archive(archive, entry, let seen, _) = watch.home, SourceMark(path: path) != nil else { return false }
            return cache.isEdited(path) || SourceMark(path: archive) == seen
        }?.key
    }

    /// Подключение закрыто — его копии уже не наши.
    func forget(connectionID: UUID) {
        watches = watches.filter { !Self.belongs($0.value, to: connectionID) }
        stopTimerIfIdle()
    }

    /// Эта связь закрывается, но хранилище открыто и в другой панели: копии остаются, и правки
    /// пойдут через её связь.
    func handOver(from session: RemoteSession, to heir: RemoteSession) {
        for (path, watch) in watches {
            guard case .server(let item, let current) = watch.home, current === session else { continue }
            watches[path]?.home = .server(item: item, session: heir)
        }
    }

    /// Имена файлов с правками, ещё не отправленными в это хранилище.
    func dirtyNames(for connectionID: UUID) -> [String] {
        names { Self.belongs($0, to: connectionID) }
    }

    /// Есть ли правки, не вернувшиеся на место, — хоть в хранилище, хоть в архив.
    var hasUnsent: Bool { watches.keys.contains(where: cache.isEdited) }

    private func names(where belongs: (Watch) -> Bool) -> [String] {
        watches.filter { belongs($0.value) && cache.isEdited($0.key) }.map(\.value.home.name).sorted()
    }

    private static func belongs(_ watch: Watch, to connectionID: UUID) -> Bool {
        if case .server(_, let session) = watch.home { return session.connection.id == connectionID }
        return false
    }

    nonisolated private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }

    // MARK: - Присмотр

    /// Один обход. Таймер зовёт его сам; тесты — руками, без ожидания.
    func checkNow() async {
        for key in Array(watches.keys) {
            guard let watch = watches[key], !watch.busy else { continue }
            guard let current = SourceMark(path: key) else {
                // Копии нет вместе с папкой — кэш прибрали, сторожить нечего. Папка на месте —
                // файл как раз пересохраняют: прежний уже убран, новый ещё не встал.
                if !FileManager.default.fileExists(atPath: (key as NSString).deletingLastPathComponent) {
                    watches.removeValue(forKey: key)
                }
                continue
            }
            guard cache.isEdited(key), !watch.declined, watch.answered != current else { continue }
            guard watch.seen == current else {
                // Первое известие об изменении: запомним и дадим сохранению дописаться.
                watches[key]?.seen = current
                continue
            }

            watches[key]?.busy = true
            guard await askAbout(key, watch.home) else {
                // Человек решил оставить правки при себе: больше не донимаем, но перед
                // отключением спросим ещё раз — копия уйдёт вместе с ним.
                watches[key]?.declined = true
                watches[key]?.busy = false
                continue
            }
            await sendAnswering(key)
        }
        stopTimerIfIdle()
    }

    private func askAbout(_ key: String, _ home: Home) async -> Bool {
        switch home {
        case .server(let item, let session):
            return await askToSend(item.name, session.connection.label.isEmpty ? session.connection.kindTitle
                                                                               : session.connection.label)
        case .archive(let path, _, _, _):
            return await askToRepack(home.name, Self.name(path))
        }
    }

    /// Отправка по ответу «да» на вопрос о сохранении: о неудаче говорят сразу.
    private func sendAnswering(_ key: String) async {
        guard let unsent = await send(key) else { return }
        // Неудача не снимает присмотра: правки всё ещё не в облаке, и при отключении об этом
        // спросят. Но то же сохранение не переспрашиваем.
        watches[key]?.answered = SourceMark(path: key)
        guard let reason = unsent.reason else { return }
        if case .archive? = watches[key]?.home {
            // Связь вернётся, а архив, который не принял правок сейчас, не примет их и потом.
            await rescue([unsent])
        } else {
            await complain(unsent.name, reason)
        }
    }

    // MARK: - Уход

    /// Отправить всё несданное этого подключения — перед его закрытием. То, что уже едет,
    /// дожидается своего конца.
    /// - Returns: что так и не ушло.
    @discardableResult
    func uploadDirty(for session: RemoteSession) async -> [Unsent] {
        await sendAll(evenDeclined: true) { Self.belongs($0, to: session.connection.id) }
    }

    /// Хранилище закрывают, и копии сейчас сотрут: правки отправить, а что не ушло — сложить на Mac.
    /// - Parameter evenDeclined: человек согласился отправить и то, о чём прежде сказал «не отправлять».
    /// - Returns: false — правки не удалось и сложить, стирать копии нельзя.
    func settle(_ session: RemoteSession, evenDeclined: Bool) async -> Bool {
        await rescue(await sendAll(evenDeclined: evenDeclined) { Self.belongs($0, to: session.connection.id) })
    }

    /// Из программы выходят при невозвращённых правках.
    /// - Returns: false — человек передумал выходить или правки деть некуда.
    func settleBeforeQuit() async -> Bool {
        let names = names { _ in true }
        guard !names.isEmpty else { return true }
        switch await askBeforeQuit(names) {
        case .cancel: return false
        case .discard: watches.removeAll(); return true
        case .send: return await rescue(await sendAll(evenDeclined: true) { _ in true })
        }
    }

    /// Программа уходит немедленно, спрашивать некогда: правки — в папку на Mac.
    func rescueUnsent() {
        _ = store(watches.filter { cache.isEdited($0.key) }.map { Unsent(path: $0.key, name: $0.value.home.name) })
    }

    private func sendAll(evenDeclined: Bool, where belongs: (Watch) -> Bool) async -> [Unsent] {
        var left: [Unsent] = []
        for key in watches.filter({ belongs($0.value) }).keys.sorted() {
            while watches[key]?.busy == true { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard let watch = watches[key], cache.isEdited(key) else { continue }
            if watch.declined, !evenDeclined {
                left.append(Unsent(path: key, name: watch.home.name))
                continue
            }
            watches[key]?.busy = true
            if let unsent = await send(key) { left.append(unsent) }
        }
        return left
    }

    /// Сложить правки в папку на Mac и сказать человеку где.
    /// - Returns: false — не удалось: копии должны остаться.
    @discardableResult
    private func rescue(_ unsent: [Unsent]) async -> Bool {
        guard !unsent.isEmpty else { return true }
        let (stored, folder) = store(unsent)
        if !stored.isEmpty { await reportRescued(stored, folder) }
        let lost = unsent.filter { edit in !stored.contains(edit) }
        for edit in lost { await complain(edit.name, L("remoteEdit.rescued.failed", edit.path)) }
        return lost.isEmpty
    }

    private func store(_ unsent: [Unsent]) -> (stored: [Unsent], folder: String) {
        let folder = rescueFolder()
        guard !unsent.isEmpty else { return ([], folder) }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let stored = unsent.filter { edit in
            guard let mark = SourceMark(path: edit.path) else { return false }
            let place = (folder as NSString).appendingPathComponent(edit.name)
            let name = DarwinFileOperations.rawStat(place).exists
                ? DialogService.generateCopyName(for: edit.name, in: folder) : edit.name
            do {
                try FileManager.default.copyItem(
                    atPath: edit.path, toPath: (folder as NSString).appendingPathComponent(name))
            } catch { return false }
            // Эти правки уже в надёжном месте: второй раз о них не спрашивают.
            cache.noteInSync(edit.path, as: mark)
            return true
        }
        return (stored, folder)
    }

    // MARK: - Отправка

    /// - Returns: ничего — правки на месте.
    private func send(_ key: String) async -> Unsent? {
        guard let home = watches[key]?.home else { return nil }
        defer { watches[key]?.busy = false }
        let name = home.name
        do {
            // Каким файл был ДО отправки: сохранят ещё раз, пока он едет, — это уже новые правки.
            // Едет снимок, иначе на сервер ушла бы смесь двух версий.
            guard let mark = SourceMark(path: key) else { return nil }
            let snapshot = try cache.snapshot(of: key)
            defer { cache.removeSnapshot(snapshot) }
            switch home {
            case .server(let item, let session):
                let progress = makeProgress(name)
                defer { progress?.close() }
                try await RemoteTransferService().replaceFile(
                    at: item.path, with: snapshot, on: session,
                    progress: progress ?? SilentProgressReporter(), attempts: attempts)
                // Панель, показывающая эту папку, перечитает её и увидит свежую дату.
                NotificationCenter.default.post(
                    name: .fcxlRemoteFileUploaded, object: nil,
                    userInfo: ["connectionID": session.connection.id, "folder": Self.parentFolder(of: item.path)])
            case .archive(let archive, let entry, _, let update):
                try await update(snapshot)
                watches[key]?.home = .archive(path: archive, entry: entry, seen: SourceMark(path: archive), update: update)
                NotificationCenter.default.post(name: .fcxlArchiveEntryUpdated, object: nil, userInfo: ["archive": archive])
            }
            cache.noteInSync(key, as: mark)
            watches[key]?.seen = nil
            watches[key]?.answered = nil
            return nil
        } catch {
            if case RemoteFileSystemError.transferCancelled = error { return Unsent(path: key, name: name) }
            if DialogService.isCancellation(error) { return Unsent(path: key, name: name) }
            return Unsent(path: key, name: name,
                          reason: (error as? RemoteFileSystemError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: - Мелочи

    static func parentFolder(of path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    private func startTimerIfNeeded() {
        guard timer == nil, self === Self.shared else { return }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            Task { @MainActor in await RemoteEditWatcher.shared.checkNow() }
        }
    }

    private func stopTimerIfIdle() {
        guard watches.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }
}

extension Notification.Name {
    /// Правки из местной копии отправлены обратно в хранилище.
    static let fcxlRemoteFileUploaded = Notification.Name("fcxlRemoteFileUploaded")
    /// Правки записаны обратно в архив.
    static let fcxlArchiveEntryUpdated = Notification.Name("fcxlArchiveEntryUpdated")
}

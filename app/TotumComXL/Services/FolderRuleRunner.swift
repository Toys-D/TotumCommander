import Foundation

/// Как выполнять шаги правил.
enum FolderRuleRunMode {
    /// По команде человека: окна хода работы, вопросы при совпадении имён — как у любой операции.
    case interactive
    /// В фоне, когда никого нет: ни одного окна, совпало имя — оба файла остаются (второй с
    /// номером), удаление только в Корзину, ошибка — строкой в журнал.
    case quiet
}

/// Что случилось с одним файлом. Это и строка журнала, и то, по чему «Вернуть» знает, что
/// возвращать.
struct FolderRuleOutcome: Codable, Equatable {
    var source: String
    /// Где файл оказался на самом деле (с номером, если имя было занято). Пусто — остался.
    var result: String
    var kind: RuleAction.Kind
    /// Куда macOS положила файл в Корзине — чтобы вернуть его оттуда.
    var trashPath: String?
    var error: String?
    var ruleName: String
}

/// Ход работы, который никуда не рисуется: фону показывать его некому.
final class SilentProgressReporter: OperationProgressReporter {
    nonisolated var isCancelled: Bool { false }
    nonisolated var isPaused: Bool { false }
    nonisolated var isSentToQueue: Bool { false }
    /// Фон никогда не впереди: объявляй — каждое срабатывание правила было бы баннером.
    nonisolated var announcesCompletion: Bool { false }
    @MainActor func update(currentFile: String, progress: Double, bytesDone: Int64, bytesTotal: Int64,
                           filesDone: Int, filesTotal: Int) {}
    @MainActor func close() {}
}

/// Выполнение плана правил. Каждый шаг идёт той дорогой, что у этого действия уже есть в
/// программе — тот же копировщик, та же Корзина, та же распаковка, — так что правило не может
/// сделать ничего, чего человек не сделал бы руками.
@MainActor
enum FolderRuleRunner {

    /// `stillWanted` — для фона: спрашивается прямо перед каждым шагом. Пачка может идти минуты,
    /// и за это время правило выключают, а файл переименовывают или подменяют.
    static func run(_ steps: [RuleStep], ops: FileOperationsService, mode: FolderRuleRunMode,
                    stillWanted: @MainActor (RuleStep) -> Bool = { _ in true }
    ) async -> (outcomes: [FolderRuleOutcome], firstError: Error?) {
        switch mode {
        case .interactive: return await runInteractive(steps, ops: ops)
        case .quiet:       return await runQuietly(steps, ops: ops, stillWanted: stillWanted)
        }
    }

    // MARK: - По команде

    private static func runInteractive(_ steps: [RuleStep],
                                       ops: FileOperationsService) async -> ([FolderRuleOutcome], Error?) {
        func items(_ steps: [RuleStep]) -> [FileItem] {
            steps.compactMap { FileItem.fromPath($0.source) }
        }
        do {
            // Moves and copies are grouped by destination: one operation with its progress and
            // its conflict dialog, rather than one per file.
            for kind in [RuleAction.Kind.move, .copy] {
                let group = steps.filter { $0.action.kind == kind }
                let byFolder = Dictionary(grouping: group) {
                    ($0.target as NSString).deletingLastPathComponent
                }
                for (folder, group) in byFolder where !folder.isEmpty {
                    // A date-stamped subfolder ("2024/09") usually does not exist yet.
                    try FileManager.default.createDirectory(atPath: folder,
                                                            withIntermediateDirectories: true)
                    if kind == .move {
                        try await ops.moveItems(items(group), to: folder)
                    } else {
                        try await ops.copyItems(items(group), to: folder)
                    }
                }
            }

            for step in steps where step.action.kind == .rename {
                guard let item = FileItem.fromPath(step.source), !step.target.isEmpty else { continue }
                try ops.renameItem(item, to: (step.target as NSString).lastPathComponent)
            }

            let toTrash = items(steps.filter { $0.action.kind == .trash })
            if !toTrash.isEmpty { try await ops.trashItems(toTrash) }

            for step in steps where step.action.kind == .tag {
                _ = FinderTagService.setTags([step.action.tag], at: step.source)
            }

            let toShelf = steps.filter { $0.action.kind == .shelf }.map(\.source)
            if !toShelf.isEmpty { _ = DropStackStore.add(toShelf) }

            for step in steps where step.action.kind == .unpack {
                // The program's own unpacker, with its own "into a folder named after the
                // archive" rule — the same road as the panel's own unpack.
                let archive = step.source
                let folder = (archive as NSString).deletingLastPathComponent
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    ops.unpackArchive(at: archive, to: folder, createSubfolder: true,
                                      overwriteExisting: false) { error in
                        if let error { continuation.resume(throwing: error) }
                        else { continuation.resume() }
                    }
                }
            }
            return ([], nil)
        } catch {
            return ([], error)
        }
    }

    // MARK: - В фоне

    private static func runQuietly(_ steps: [RuleStep], ops: FileOperationsService,
                                   stillWanted: @MainActor (RuleStep) -> Bool
    ) async -> ([FolderRuleOutcome], Error?) {
        var outcomes: [FolderRuleOutcome] = []
        var firstError: Error?
        for step in steps {
            // Уже не в силе — не исполняется и строки не получает: по этому автоматика знает,
            // что к файлу надо вернуться и разобрать его заново.
            guard stillWanted(step) else { continue }
            var outcome = FolderRuleOutcome(source: step.source, result: "", kind: step.action.kind,
                                            trashPath: nil, error: nil, ruleName: step.ruleName)
            do {
                try await runOne(step, ops: ops, outcome: &outcome)
            } catch where DarwinFileOperations.isSourceChanged(error) {
                // В файл писали, пока он переносился: он на месте, и это не сбой, а «рано».
                // Строки о нём нет — по этому автоматика и знает, что вернуться к нему позже.
                if firstError == nil { firstError = error }
                continue
            } catch {
                outcome.error = error.localizedDescription
                if firstError == nil { firstError = error }
            }
            outcomes.append(outcome)
        }
        return (outcomes, firstError)
    }

    private static func runOne(_ step: RuleStep, ops: FileOperationsService,
                               outcome: inout FolderRuleOutcome) async throws {
        guard let item = FileItem.fromPath(step.source) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError,
                          userInfo: [NSLocalizedDescriptionKey: L("rules.error.gone")])
        }
        switch step.action.kind {
        case .move, .copy:
            guard !step.target.isEmpty else { return }
            let folder = (step.target as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            // Всё, о чём перенос спросил бы окном, — заранее и молча; помеха — строкой в журнал.
            try await ops.checkBeforeQuietTransfer([item], to: folder,
                                                   requireWriteAccess: step.action.kind == .move)
            // Имя, которое файл получит: занято — то же «(1)», что даёт «сохранить оба».
            let landing = FileManager.default.fileExists(atPath: step.target)
                ? ops.uniqueCopyPathForDestination(step.target) : step.target
            if step.action.kind == .move {
                try await ops.moveItems([item], to: folder, reporter: SilentProgressReporter(),
                                        onConflict: { _ in .copy })
            } else {
                try await ops.copyItems([item], to: folder, reporter: SilentProgressReporter(),
                                        onConflict: { _ in .copy })
            }
            outcome.result = landing

        case .rename:
            guard !step.target.isEmpty else { return }
            let wanted = (step.target as NSString).lastPathComponent
            guard let given = try ops.renameItem(item, to: wanted, ask: { _, _, _ in .copy }) else { return }
            outcome.result = ((step.source as NSString).deletingLastPathComponent as NSString)
                .appendingPathComponent(given)

        case .trash:
            let moved = try await ops.trashItemsQuietly([item])
            outcome.trashPath = moved[step.source]

        case .tag:
            _ = FinderTagService.setTags([step.action.tag], at: step.source)
            outcome.result = step.source

        case .unpack:
            let folder = (step.source as NSString).deletingLastPathComponent
            try ops.unpackArchiveBackground(at: step.source, to: folder, createSubfolder: true,
                                            overwriteExisting: false, reporter: SilentProgressReporter())
            outcome.result = step.target

        case .shelf:
            // Полка — для человека за экраном. В автоматическом правиле её не бывает (редактор не
            // даёт), а если такое правило всё же пришло — ничего не делать.
            throw NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError,
                          userInfo: [NSLocalizedDescriptionKey: L("rules.auto.noShelf")])
        }
    }
}

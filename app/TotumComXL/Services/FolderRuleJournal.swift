import Foundation

/// Журнал того, что правила сделали сами, без человека. Пишет программа выдвижной панели,
/// читает и «Возвращает» Totum — поэтому это файл, общий для обеих, а не память одной из них.
/// Каждый раз читается с диска заново: другая программа могла дописать его минуту назад.
final class FolderRuleJournal {
    struct Entry: Codable, Equatable, Identifiable {
        var id = UUID()
        var date: Date
        var outcome: FolderRuleOutcome
        var reverted = false
    }

    static let maxAge: TimeInterval = 30 * 86_400
    static let maxCount = 500

    /// Папка Totum в Application Support — та же у обеих программ.
    static var folderURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TotumCommander", isDirectory: true)
    }

    static let shared = FolderRuleJournal()

    let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.folderURL.appendingPathComponent("folder-rules-journal.json")
    }

    func append(_ outcomes: [FolderRuleOutcome], now: Date = Date()) {
        guard !outcomes.isEmpty else { return }
        let fresh = outcomes.reversed().map { Entry(date: now, outcome: $0) }
        write(pruned(fresh + read(), now: now))
    }

    /// Новые сверху.
    func entries(now: Date = Date()) -> [Entry] { pruned(read(), now: now) }

    /// Как вернуть сделанное — той же отменой, что у ⌘Z. Метку и распаковку не возвращаем:
    /// снять метку можно одним щелчком, а распакованное — просто удалить.
    static func undoRecord(for entry: Entry) -> UndoJournal.Record? {
        let outcome = entry.outcome
        guard outcome.error == nil else { return nil }
        switch outcome.kind {
        case .move where !outcome.result.isEmpty:
            return .moved(pairs: [(from: outcome.source, to: outcome.result)])
        case .rename where !outcome.result.isEmpty:
            return .renamed(from: outcome.source, to: outcome.result)
        case .copy where !outcome.result.isEmpty:
            return .copied(sources: [outcome.source],
                           destinationDir: (outcome.result as NSString).deletingLastPathComponent,
                           created: [outcome.result])
        case .trash:
            guard let trash = outcome.trashPath else { return nil }
            return .trashed(pairs: [(original: outcome.source, trashURL: URL(fileURLWithPath: trash))])
        default:
            return nil
        }
    }

    /// «Вернуть». Возвращает на прежнее место, только если оно свободно: файл, который человек
    /// положил туда после, не затирается.
    @MainActor
    func revert(_ id: UUID, ops: FileOperationsService) async throws {
        guard let entry = read().first(where: { $0.id == id }), !entry.reverted,
              let record = Self.undoRecord(for: entry) else { return }
        if entry.outcome.kind != .copy, FileManager.default.fileExists(atPath: entry.outcome.source) {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteFileExistsError,
                          userInfo: [NSLocalizedDescriptionKey: L("rules.journal.occupied",
                                    (entry.outcome.source as NSString).lastPathComponent)])
        }
        try await ops.performUndo(of: record)
        var list = read()
        if let index = list.firstIndex(where: { $0.id == id }) {
            list[index].reverted = true
            write(list)
        }
    }

    // MARK: - Файл

    private func pruned(_ list: [Entry], now: Date) -> [Entry] {
        Array(list.filter { now.timeIntervalSince($0.date) <= Self.maxAge }.prefix(Self.maxCount))
    }

    private func read() -> [Entry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private func write(_ list: [Entry]) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

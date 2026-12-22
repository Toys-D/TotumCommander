import AppKit
import Foundation
import XCTest

@testable import TotumComXLApp

/// Журнал того, что правила сделали сами, и «Вернуть».
@MainActor
final class FolderRuleJournalTests: XCTestCase {
    private var root: String!
    private var journal: FolderRuleJournal!
    private let ops = FileOperationsService(bridgeService: CoreBridgeService())
    private let now = Date(timeIntervalSince1970: 1_766_000_000)

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        root = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-journal-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        journal = FolderRuleJournal(fileURL: URL(fileURLWithPath: (root as NSString)
            .appendingPathComponent("journal.json")))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: root)
        super.tearDown()
    }

    private func outcome(_ kind: RuleAction.Kind, _ source: String = "/а", _ result: String = "/б") -> FolderRuleOutcome {
        FolderRuleOutcome(source: source, result: result, kind: kind, trashPath: nil, error: nil, ruleName: "проба")
    }

    func test_записиСтаршеМесяцаИСверх500Выбрасываются() {
        journal.append([outcome(.move)], now: now.addingTimeInterval(-31 * 86_400))
        journal.append(Array(repeating: outcome(.tag), count: 505), now: now)
        let entries = journal.entries(now: now)
        XCTAssertEqual(entries.count, 500)
        XCTAssertFalse(entries.contains { $0.outcome.kind == .move }, "старше 30 дней не держим")
    }

    func test_журналПереживаетПерезапуск() {
        journal.append([outcome(.move)], now: now)
        let again = FolderRuleJournal(fileURL: URL(fileURLWithPath: (root as NSString)
            .appendingPathComponent("journal.json")))
        XCTAssertEqual(again.entries(now: now).map(\.outcome), [outcome(.move)])
    }

    func test_меткаИРаспаковкаБезВернуть() {
        journal.append([outcome(.tag), outcome(.unpack)], now: now)
        for entry in journal.entries(now: now) {
            XCTAssertNil(FolderRuleJournal.undoRecord(for: entry), "\(entry.outcome.kind)")
        }
        var failed = outcome(.move); failed.error = "нет места"
        journal.append([failed], now: now)
        XCTAssertNil(FolderRuleJournal.undoRecord(for: journal.entries(now: now)[0]), "неудавшееся не возвращают")
    }

    private func make(_ relative: String, _ text: String) -> String {
        let path = (root as NSString).appendingPathComponent(relative)
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
        return path
    }

    private func movedByRule() async -> (source: String, entry: FolderRuleJournal.Entry) {
        let source = make("Загрузки/снимок.jpg", "мой")
        var action = RuleAction(); action.kind = .move
        action.destination = (root as NSString).appendingPathComponent("Картинки")
        let step = RuleStep(source: source, ruleName: "проба", action: action,
                            target: FolderRules.target(for: FileItem.fromPath(source)!, action: action))
        let done = await FolderRuleRunner.run([step], ops: ops, mode: .quiet)
        journal.append(done.outcomes, now: now)
        return (source, journal.entries(now: now)[0])
    }

    func test_вернутьПеремещениеНаМесто() async throws {
        let (source, entry) = await movedByRule()
        try await journal.revert(entry.id, ops: ops)
        XCTAssertEqual(try? String(contentsOfFile: source, encoding: .utf8), "мой")
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry.outcome.result))
        XCTAssertTrue(journal.entries(now: now)[0].reverted)
    }

    /// Правило в фоне удаляет только в Корзину и помнит, куда положило, — «Вернуть» достаёт
    /// файл оттуда на прежнее место.
    func test_тихоеУдалениеВКорзинуИВернуть() async throws {
        let source = make("Загрузки/лишнее-\(UUID().uuidString).tmp.txt", "мусор")
        var trash = RuleAction(); trash.kind = .trash
        let done = await FolderRuleRunner.run([RuleStep(source: source, ruleName: "проба", action: trash, target: "")],
                                              ops: ops, mode: .quiet)
        XCTAssertNil(done.firstError)
        let trashPath = try XCTUnwrap(done.outcomes.first?.trashPath, "путь в Корзине запомнен")
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source))
        journal.append(done.outcomes, now: now)
        try await journal.revert(journal.entries(now: now)[0].id, ops: ops)
        XCTAssertEqual(try? String(contentsOfFile: source, encoding: .utf8), "мусор")
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashPath), "в Корзине не осталось")
    }

    func test_вернутьНеЗатираетЗанятоеИмя() async {
        let (source, entry) = await movedByRule()
        make("Загрузки/снимок.jpg", "другой")
        do {
            try await journal.revert(entry.id, ops: ops)
            XCTFail("занятое имя не затирается")
        } catch {}
        XCTAssertEqual(try? String(contentsOfFile: source, encoding: .utf8), "другой")
        XCTAssertEqual(try? String(contentsOfFile: entry.outcome.result, encoding: .utf8), "мой")
        XCTAssertFalse(journal.entries(now: now)[0].reverted)
    }
}

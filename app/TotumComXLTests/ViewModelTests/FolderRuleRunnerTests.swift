import AppKit
import Foundation
import XCTest

@testable import TotumComXLApp

/// Тихий исполнитель правил — тот, что работает в фоне, когда Totum закрыт: ни одного окна,
/// ничего не перезаписывается, ошибка одного файла не мешает остальным.
@MainActor
final class FolderRuleRunnerTests: XCTestCase {
    private var root: String!
    private let ops = FileOperationsService(bridgeService: CoreBridgeService())

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared      // перенос рисует ход на значке в Dock — ему нужен NSApp
        root = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-rules-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: root)
        super.tearDown()
    }

    @discardableResult
    private func make(_ relative: String, _ text: String = "x") -> String {
        let path = (root as NSString).appendingPathComponent(relative)
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
        return path
    }

    private func read(_ relative: String) -> String? {
        let path = (root as NSString).appendingPathComponent(relative)
        return (try? Data(contentsOf: URL(fileURLWithPath: path))).map { String(decoding: $0, as: UTF8.self) }
    }

    private func step(_ source: String, _ action: RuleAction) -> RuleStep {
        let item = FileItem.fromPath(source)!
        return RuleStep(source: source, ruleName: "проба", action: action,
                        target: FolderRules.target(for: item, action: action))
    }

    private func move(to folder: String) -> RuleAction {
        var action = RuleAction(); action.kind = .move
        action.destination = (root as NSString).appendingPathComponent(folder)
        return action
    }

    private func lockedFolder(_ name: String) throws -> String {
        let path = (root as NSString).appendingPathComponent(name)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
        return path
    }

    /// Та же проверка, что перед обычным переносом, — но помеху она называет словами, а не окном:
    /// окно из фоновой программы увидеть некому, и оно висело бы до утра.
    func test_тихаяПроверкаНазываетПомехуСловами() throws {
        let item = FileItem.fromPath(make("Загрузки/снимок.jpg"))!
        let locked = try lockedFolder("Закрытая")
        XCTAssertEqual(ops.quietTransferProblem([item], to: locked, requireWriteAccess: true),
                       L("preflight.destNotWritable", "Закрытая"))
        let missing = (root as NSString).appendingPathComponent("Нет такой")
        XCTAssertEqual(ops.quietTransferProblem([item], to: missing, requireWriteAccess: false),
                       L("preflight.destNotFound", missing))
        XCTAssertNil(ops.quietTransferProblem([item], to: (root as NSString).appendingPathComponent("Загрузки"),
                                              requireWriteAccess: true))
    }

    /// В закрытую папку правило в фоне ничего не переносит и окна не открывает: помеха — в журнал.
    func test_вЗакрытуюПапкуТихоОшибкаБезОкна() async throws {
        let source = make("Загрузки/снимок.jpg", "мой")
        _ = try lockedFolder("Закрытая")
        let result = await FolderRuleRunner.run([step(source, move(to: "Закрытая"))], ops: ops, mode: .quiet)
        XCTAssertEqual(result.outcomes.first?.error, L("preflight.destNotWritable", "Закрытая"))
        XCTAssertEqual(read("Загрузки/снимок.jpg"), "мой", "файл остался на месте")
    }

    /// Фоновая программа никогда не на переднем плане — объявляй перенос об окончании, каждое
    /// срабатывание правила было бы системным баннером «Операция завершена».
    func test_тихийХодНеОбъявляетОкончание() {
        XCTAssertFalse(SilentProgressReporter().announcesCompletion)
        XCTAssertTrue(FileOperationsService.announcesCompletion(reporter: nil), "обычный перенос — как прежде")
        XCTAssertFalse(FileOperationsService.announcesCompletion(reporter: SilentProgressReporter()))
    }

    func test_тихоеПеремещениеПриСовпаденииСохраняетОба() async {
        let source = make("Загрузки/снимок.jpg", "новый")
        make("Картинки/снимок.jpg", "старый")
        let result = await FolderRuleRunner.run([step(source, move(to: "Картинки"))], ops: ops, mode: .quiet)
        XCTAssertNil(result.firstError)
        XCTAssertEqual(read("Картинки/снимок.jpg"), "старый", "то, что было, не перезаписано")
        XCTAssertEqual(read("Картинки/снимок (1).jpg"), "новый", "пришедший файл лёг рядом с номером")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source))
        XCTAssertEqual(result.outcomes.first?.result, (root as NSString).appendingPathComponent("Картинки/снимок (1).jpg"))
        XCTAssertEqual(result.outcomes.first?.kind, .move)
        XCTAssertNil(result.outcomes.first?.error)
    }

    func test_тихоеПереименованиеПриЗанятомИмени() async {
        let source = make("Загрузки/2026.pdf", "новый")
        make("Загрузки/счёт-2026.pdf", "старый")
        var rename = RuleAction(); rename.kind = .rename; rename.nameMask = "счёт-[N]"
        let result = await FolderRuleRunner.run([step(source, rename)], ops: ops, mode: .quiet)
        XCTAssertEqual(read("Загрузки/счёт-2026.pdf"), "старый")
        XCTAssertEqual(read("Загрузки/счёт-2026 (1).pdf"), "новый")
        XCTAssertEqual(result.outcomes.first?.result, (root as NSString).appendingPathComponent("Загрузки/счёт-2026 (1).pdf"))
    }

    func test_ошибкаОдногоНеОстанавливаетДругие() async {
        let gone = (root as NSString).appendingPathComponent("Загрузки/пропал.jpg")
        let good = make("Загрузки/есть.jpg")
        let missing = RuleStep(source: gone, ruleName: "проба", action: move(to: "Картинки"),
                               target: (root as NSString).appendingPathComponent("Картинки/пропал.jpg"))
        let result = await FolderRuleRunner.run([missing, step(good, move(to: "Картинки"))], ops: ops, mode: .quiet)
        XCTAssertEqual(result.outcomes.count, 2)
        XCTAssertNotNil(result.outcomes.first?.error)
        XCTAssertNil(result.outcomes.last?.error)
        XCTAssertEqual(read("Картинки/есть.jpg"), "x")
    }

    /// Пачка идёт долго: правило могли выключить посреди неё. Перед каждым шагом спрашивается,
    /// в силе ли он ещё; отменённый не исполняется и строки в журнале не получает.
    func test_шагПерепроверяетсяПрямоПередИсполнением() async {
        let first = make("Загрузки/первый.jpg"), second = make("Загрузки/второй.jpg")
        var asked: [String] = []
        let result = await FolderRuleRunner.run(
            [step(first, move(to: "Картинки")), step(second, move(to: "Картинки"))], ops: ops, mode: .quiet,
            stillWanted: { step in
                asked.append((step.source as NSString).lastPathComponent)
                return asked.count == 1     // после первого шага правило выключили
            })
        XCTAssertEqual(asked, ["первый.jpg", "второй.jpg"])
        XCTAssertEqual(result.outcomes.map { ($0.source as NSString).lastPathComponent }, ["первый.jpg"])
        XCTAssertEqual(read("Картинки/первый.jpg"), "x")
        XCTAssertEqual(read("Загрузки/второй.jpg"), "x", "второй остался на месте")
    }

    func test_полкаВТихомРежимеНеВыполняется() async {
        let source = make("Загрузки/на полку.txt")
        var shelf = RuleAction(); shelf.kind = .shelf
        let before = DropStackStore.paths.count
        let result = await FolderRuleRunner.run([step(source, shelf)], ops: ops, mode: .quiet)
        XCTAssertNotNil(result.outcomes.first?.error)
        XCTAssertEqual(DropStackStore.paths.count, before, "полку из фона не трогают")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
    }

    func test_тихоеКопированиеЗаписываетКопию() async {
        let source = make("Загрузки/договор.pdf", "текст")
        var copy = move(to: "Архив"); copy.kind = .copy
        let result = await FolderRuleRunner.run([step(source, copy)], ops: ops, mode: .quiet)
        XCTAssertEqual(read("Архив/договор.pdf"), "текст")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source), "копия, исходник на месте")
        XCTAssertEqual(result.outcomes.first?.result, (root as NSString).appendingPathComponent("Архив/договор.pdf"))
    }
}

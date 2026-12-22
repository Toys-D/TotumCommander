import Foundation
import XCTest

@testable import TotumComXLApp

/// Что автоматика считает новым и готовым. Всё здесь — чистые решения: файлы и время подаются
/// в тест, ничего не ждётся.
final class FolderRuleWatchTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 1_766_000_000)
    private let folder = "/дом/Загрузки"

    private func file(_ name: String, added: Date?, hidden: Bool = false,
                      isDirectory: Bool = false) -> FileItem {
        FileItem(path: "\(folder)/\(name)", name: name,
                 fileExtension: isDirectory ? "" : (name as NSString).pathExtension, size: 10,
                 isDirectory: isDirectory, isHidden: hidden, isSymlink: false,
                 permissions: "-rw-r--r--", dateModified: since, dateAdded: added)
    }

    private func autoRule(_ action: RuleAction, folder: String? = nil) -> FolderRule {
        FolderRule(name: "авто", folder: folder ?? self.folder, isAutomatic: true, automaticSince: since,
                   branches: [RuleBranch(conditions: [RuleCondition(field: .name, test: .matches,
                                                                    text: "*")], action: action)])
    }

    private func move(to path: String) -> RuleAction {
        var action = RuleAction(); action.kind = .move; action.destination = path; return action
    }

    // MARK: - Новое

    func test_недокачанноеИСкрытоеНеНовое() {
        let later = since.addingTimeInterval(10)
        for name in ["фильм.mp4.crdownload", "архив.zip.download", "a.part", "b.partial",
                     "c.tmp", "d.opdownload"] {
            XCTAssertFalse(FolderRuleWatch.isNew(file(name, added: later), since: since), name)
        }
        XCTAssertFalse(FolderRuleWatch.isNew(file(".DS_Store", added: later, hidden: true), since: since))
        XCTAssertTrue(FolderRuleWatch.isNew(file("готово.mp4", added: later), since: since))
    }

    /// Том, который не помнит дату добавления, не даёт отличить новое от старого — значит, не новое.
    func test_безДатыДобавленияНеНовое() {
        XCTAssertFalse(FolderRuleWatch.isNew(file("снимок.jpg", added: nil), since: since))
    }

    func test_пришедшееДоВключенияНеНовое() {
        XCTAssertFalse(FolderRuleWatch.isNew(file("старое.jpg", added: since.addingTimeInterval(-1)), since: since))
        XCTAssertTrue(FolderRuleWatch.isNew(file("ровно.jpg", added: since), since: since))
    }

    // MARK: - Устоялся ли файл

    func test_устойчивостьТолькоЧерезТриСекунды() {
        var tracker = FolderRuleWatch.StabilityTracker()
        let t0 = since
        XCTAssertFalse(tracker.isSettled(path: "/a", size: 1, modified: t0, now: t0))
        XCTAssertFalse(tracker.isSettled(path: "/a", size: 1, modified: t0, now: t0.addingTimeInterval(2)))
        XCTAssertTrue(tracker.isSettled(path: "/a", size: 1, modified: t0, now: t0.addingTimeInterval(3)))
        XCTAssertFalse(tracker.isSettled(path: "/a", size: 2, modified: t0, now: t0.addingTimeInterval(4)),
                       "размер сменился — отсчёт сначала")
        XCTAssertTrue(tracker.isSettled(path: "/a", size: 2, modified: t0, now: t0.addingTimeInterval(7)))
    }

    // MARK: - Один раз

    func test_уженОбработанныйНеБерётся() {
        var seen = FolderRuleWatch.SeenFiles()
        let item = file("снимок.jpg", added: since.addingTimeInterval(5))
        let rule = autoRule(move(to: "/дом/Картинки"))
        XCTAssertEqual(FolderRuleWatch.automaticPlan(items: [item], rules: [rule], folder: folder,
                                                     seen: seen, fileIDs: [item.path: "1:42"], now: since).count, 1)
        seen.insert(folder: folder, fileID: "1:42")
        XCTAssertTrue(FolderRuleWatch.automaticPlan(items: [item], rules: [rule], folder: folder,
                                                    seen: seen, fileIDs: [item.path: "1:42"], now: since).isEmpty)
    }

    /// Копия в ту же папку пришла бы как новый файл — и правило копировало бы её вечно.
    func test_копияВТуЖеПапкуНеПланируется() {
        var copy = move(to: folder); copy.kind = .copy
        let item = file("отчёт.pdf", added: since.addingTimeInterval(5))
        let plan = FolderRuleWatch.automaticPlan(items: [item], rules: [autoRule(copy)], folder: folder,
                                                 seen: .init(), fileIDs: [item.path: "1:7"], now: since)
        XCTAssertTrue(plan.isEmpty)
        var dated = copy
        dated.subfolder = "yyyy"
        XCTAssertEqual(FolderRuleWatch.automaticPlan(items: [item], rules: [autoRule(dated)], folder: folder,
                                                     seen: .init(), fileIDs: [item.path: "1:7"], now: since).count,
                       1, "в подпапку — уже не верхний уровень, слежка туда не смотрит")
    }

    /// A перекладывает в B, B — обратно в A. Файл, уже побывавший в A, второй раз там не берётся.
    func test_пингПонгОстанавливается() {
        var seen = FolderRuleWatch.SeenFiles()
        seen.insert(folder: folder, fileID: "1:9")
        let back = file("мяч.txt", added: since.addingTimeInterval(60))
        let plan = FolderRuleWatch.automaticPlan(items: [back], rules: [autoRule(move(to: "/дом/Б"))],
                                                 folder: folder, seen: seen,
                                                 fileIDs: [back.path: "1:9"], now: since)
        XCTAssertTrue(plan.isEmpty)
    }

    func test_чужаяПапкаРучноеИВыключенноеНеСледят() {
        let item = file("снимок.jpg", added: since.addingTimeInterval(5))
        var manual = autoRule(move(to: "/дом/К")); manual.isAutomatic = false
        var off = autoRule(move(to: "/дом/К")); off.isEnabled = false
        let other = autoRule(move(to: "/дом/К"), folder: "/дом/Документы")
        XCTAssertTrue(FolderRuleWatch.automaticPlan(items: [item], rules: [manual, off, other], folder: folder,
                                                    seen: .init(), fileIDs: [item.path: "1:1"], now: since).isEmpty)
    }

    func test_seenЗабываетСтарейшие() {
        var seen = FolderRuleWatch.SeenFiles()
        for n in 0...FolderRuleWatch.SeenFiles.limit { seen.insert(folder: folder, fileID: "1:\(n)") }
        XCTAssertFalse(seen.contains(folder: folder, fileID: "1:0"), "самая старая запись забыта")
        XCTAssertTrue(seen.contains(folder: folder, fileID: "1:\(FolderRuleWatch.SeenFiles.limit)"))
    }

    func test_идентификаторФайлаПереживаетПереименование() throws {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-id-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let a = (dir as NSString).appendingPathComponent("а.txt")
        let b = (dir as NSString).appendingPathComponent("б.txt")
        FileManager.default.createFile(atPath: a, contents: Data("x".utf8))
        let before = try XCTUnwrap(FolderRuleWatch.fileID(path: a))
        try FileManager.default.moveItem(atPath: a, toPath: b)
        XCTAssertEqual(FolderRuleWatch.fileID(path: b), before)
    }
}

/// Когда программа выдвижной панели нужна сама по себе — ради правил, а не ради панели.
final class FolderRuleBackgroundTests: XCTestCase {
    private func rule(automatic: Bool = true, enabled: Bool = true, folder: String = "/дом/Загрузки") -> FolderRule {
        FolderRule(name: "п", isEnabled: enabled, folder: folder, isAutomatic: automatic,
                   automaticSince: Date(timeIntervalSince1970: 1),
                   branches: [RuleBranch(conditions: [RuleCondition(field: .ext, test: .isOneOf, text: ".jpg")])])
    }

    func test_программаЖивётПоСочетаниюНастроек() {
        XCTAssertTrue(FolderRuleBackground.needed(rules: [rule()], backgroundOn: true))
        XCTAssertFalse(FolderRuleBackground.needed(rules: [rule(automatic: false)], backgroundOn: true), "ручное")
        XCTAssertFalse(FolderRuleBackground.needed(rules: [rule(enabled: false)], backgroundOn: true), "выключено")
        XCTAssertFalse(FolderRuleBackground.needed(rules: [rule(folder: "")], backgroundOn: true), "без папки")
        XCTAssertFalse(FolderRuleBackground.needed(rules: [], backgroundOn: true))
        XCTAssertTrue(FolderRuleBackground.programShouldRun(drawerEnabled: true, rulesNeeded: false))
        XCTAssertTrue(FolderRuleBackground.programShouldRun(drawerEnabled: false, rulesNeeded: true))
        XCTAssertTrue(FolderRuleBackground.programShouldRun(drawerEnabled: true, rulesNeeded: true))
        XCTAssertFalse(FolderRuleBackground.programShouldRun(drawerEnabled: false, rulesNeeded: false))
    }

    func test_выключательВыключенНикакойАвтоматики() {
        XCTAssertFalse(FolderRuleBackground.needed(rules: [rule()], backgroundOn: false))
        let defaults = UserDefaults(suiteName: "fcxl.bg.\(UUID().uuidString)")!
        XCTAssertTrue(FolderRuleBackground.isOn(defaults), "нет записи — включено")
        defaults.set(false, forKey: FolderRuleStore.backgroundKey)
        XCTAssertFalse(FolderRuleBackground.isOn(defaults))
    }

    /// Выключили фон и включили снова: что пришло за паузу, не трогается — автоматика начинается
    /// с минуты включения, как в первый раз.
    func test_повторноеВключениеНеТрогаетПришедшееЗаВремяПаузы() {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let manual = rule(automatic: false)
        let restarted = FolderRuleBackground.restartedSince([rule(), manual], now: now)
        XCTAssertEqual(restarted[0].automaticSince, now)
        XCTAssertEqual(restarted[1], manual, "ручное правило не трогается")
    }

    /// Выключатель есть и в настройках самой панели: там правила перечитываются на месте —
    /// послать команду себе же было бы некому.
    func test_изменениеПравилИдётТудаГдеСледят() {
        typealias B = FolderRuleBackground
        XCTAssertEqual(B.route(isDrawer: true, installed: true, running: true, needed: false), .reloadHere)
        XCTAssertEqual(B.route(isDrawer: false, installed: true, running: true, needed: false), .tellProgram)
        XCTAssertEqual(B.route(isDrawer: false, installed: true, running: false, needed: true), .launchProgram)
        XCTAssertEqual(B.route(isDrawer: false, installed: true, running: false, needed: false), .nothing)
        XCTAssertEqual(B.route(isDrawer: false, installed: false, running: false, needed: true), .nothing)
    }

    func test_выключениеПанелиНеГаситПрограммуПриПравилах() {
        XCTAssertEqual(DrawerProgram.disableCommand(rulesNeeded: false), .quit)
        XCTAssertEqual(DrawerProgram.disableCommand(rulesNeeded: true), .rulesChanged)
    }
}

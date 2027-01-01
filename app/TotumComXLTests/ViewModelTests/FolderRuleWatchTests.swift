import Foundation
import XCTest

@testable import TotumComXLApp

/// Что автоматика считает новым и готовым. Всё здесь — чистые решения: файлы и время подаются
/// в тест, ничего не ждётся.
final class FolderRuleWatchTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 1_766_000_000)
    private let folder = "/дом/Загрузки"

    private func file(_ name: String, added: Date?, hidden: Bool = false,
                      isDirectory: Bool = false, size: UInt64 = 10, modified: Date? = nil) -> FileItem {
        FileItem(path: "\(folder)/\(name)", name: name,
                 fileExtension: isDirectory ? "" : (name as NSString).pathExtension, size: size,
                 isDirectory: isDirectory, isHidden: hidden, isSymlink: false,
                 permissions: "-rw-r--r--", dateModified: modified ?? since, dateAdded: added)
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
                     "c.tmp", "d.opdownload", "e.mkv.!qB", "f.iso.!ut", "g.iso.aria2", "h.zip.filepart"] {
            XCTAssertFalse(FolderRuleWatch.isNew(file(name, added: later), since: since), name)
        }
        XCTAssertFalse(FolderRuleWatch.isNew(file("архив.zip.download", added: later, isDirectory: true),
                                             since: since), "Safari качает в папку-пакет")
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

    /// Качалка пишет файл сразу под его именем, а рядом держит «фильм.iso.aria2».
    func test_файлСНедокачаннымСоседомЖдёт() {
        let later = since.addingTimeInterval(5)
        let film = file("фильм.iso", added: later), mark = file("фильм.iso.aria2", added: later)
        let rule = autoRule(move(to: "/дом/Видео"))
        func plan(_ items: [FileItem]) -> [RuleStep] {
            FolderRuleWatch.automaticPlan(items: items, rules: [rule], folder: folder, seen: .init(),
                                          fileIDs: [film.path: "1:1", mark.path: "1:2"], now: since)
        }
        XCTAssertTrue(plan([film, mark]).isEmpty)
        XCTAssertEqual(plan([film]).map(\.source), [film.path])
    }

    private func taken(_ items: [FileItem], now: Date? = nil) -> [String] {
        var ids: [String: String] = [:]
        for (index, item) in items.enumerated() { ids[item.path] = "1:\(index)" }
        return FolderRuleWatch.automaticPlan(items: items, rules: [autoRule(move(to: "/дом/Видео"))], folder: folder,
                                             seen: .init(), fileIDs: ids, now: now ?? since).map {
            ($0.source as NSString).lastPathComponent
        }
    }

    /// Firefox держит пустой «фильм.zip», а пишет в соседа со случайной вставкой в имени.
    func test_пустышкаFirefoxЖдётСвоюЗакачку() {
        let later = since.addingTimeInterval(5)
        let empty = file("фильм.zip", added: later, size: 0)
        let part = file("фильм.4EajTYFc.zip.part", added: later)
        XCTAssertEqual(taken([empty, part]), [])
        XCTAssertEqual(taken([file("фильм.zip", added: later), part]), [], "и непустой при живом соседе")
        XCTAssertEqual(taken([file("фильм.zip", added: later)]), ["фильм.zip"])
        XCTAssertEqual(taken([file("другой.zip", added: later), part]), ["другой.zip"], "чужой сосед не мешает")
    }

    /// Вставку Firefox ставит после ПЕРВОЙ точки имени, а не перед расширением; у имени без
    /// точки — в конец.
    func test_пустышкаFirefoxСНесколькимиТочкамиВИмени() {
        let later = since.addingTimeInterval(5)
        let pairs = [("ubuntu-24.04.1-desktop-amd64.iso", "ubuntu-24.4EajTYFc.04.1-desktop-amd64.iso.part"),
                     ("архив.tar.gz", "архив.4EajTYFc.tar.gz.part"),
                     ("Setup-1.3.1.dmg", "Setup-1.4EajTYFc.3.1.dmg.part"),
                     ("LICENSE", "LICENSE.4EajTYFc.part")]
        for (name, part) in pairs {
            XCTAssertEqual(taken([file(name, added: later, size: 0), file(part, added: later)]), [], name)
        }
    }

    /// Сосед с похожим именем — закачка другого файла: готовый файл он не держит.
    func test_чужаяЗакачкаСПохожимИменемНеДержитФайл() {
        let later = since.addingTimeInterval(5)
        XCTAssertEqual(taken([file("отчёт.zip", added: later), file("отчёт.итог.zip.part", added: later)]),
                       ["отчёт.zip"])
        XCTAssertEqual(taken([file("данные.csv", added: later), file("данные.2024.csv.crdownload", added: later)]),
                       ["данные.csv"])
        // А закачку «отчёт.итог.zip» её собственная пустышка ждёт.
        XCTAssertEqual(taken([file("отчёт.zip", added: later), file("отчёт.итог.zip", added: later, size: 0),
                              file("отчёт.4EajTYFc.итог.zip.part", added: later)]), ["отчёт.zip"])
    }

    /// Забытый кем-то .tmp лежит рядом годами — готовый документ он не держит.
    func test_забытыйTmpРядомНеДержитФайл() {
        let later = since.addingTimeInterval(5)
        XCTAssertEqual(taken([file("отчёт.docx", added: later), file("отчёт.docx.tmp", added: later)]),
                       ["отчёт.docx"])
    }

    /// Закачку бросили давно: её обломок не прячет от правил готовый файл рядом. Но пустышку
    /// не берём и тогда — в ней ничего нет.
    func test_давноБрошеннаяЗакачкаНеДержитФайл() {
        let later = since.addingTimeInterval(5), now = since.addingTimeInterval(60)
        let dead = file("серия.mkv.part", added: later, modified: now.addingTimeInterval(-30 * 86_400))
        let fresh = file("серия.mkv.part", added: later, modified: now.addingTimeInterval(-3600))
        XCTAssertEqual(taken([file("серия.mkv", added: later), dead], now: now), ["серия.mkv"])
        XCTAssertEqual(taken([file("серия.mkv", added: later), fresh], now: now), [])
        XCTAssertEqual(taken([file("серия.mkv", added: later, size: 0), dead], now: now), [])
    }

    /// Пока список проверялся, файл переименовали, а на его место лёг другой — или правило
    /// выключили. Намеченное по старому не исполняется.
    func test_намеченноеПерепроверяетсяПередИсполнением() {
        let rule = autoRule(move(to: "/дом/Видео"))
        let a = RuleStep(source: folder + "/а.mp4", ruleName: "авто", action: rule.branches[0].action, target: "")
        let b = RuleStep(source: folder + "/б.mp4", ruleName: "авто", action: rule.branches[0].action, target: "")
        let c = RuleStep(source: folder + "/в.mp4", ruleName: "авто", action: rule.branches[0].action, target: "")
        let listed = [a.source: "1:1", b.source: "1:2", c.source: "1:3"]
        let now = [a.source: "1:1", b.source: "1:9"]          // «б» подменили, «в» унесли
        XCTAssertEqual(FolderRuleWatch.stillWanted([a, b, c], planned: [rule], rules: [rule], listed: listed,
                                                   fileID: { now[$0] }), [a])
        var off = rule
        off.isEnabled = false
        XCTAssertEqual(FolderRuleWatch.stillWanted([a], planned: [rule], rules: [off], listed: listed,
                                                   fileID: { now[$0] }), [])
        XCTAssertEqual(FolderRuleWatch.stillWanted([a], planned: [rule], rules: [], listed: listed,
                                                   fileID: { now[$0] }), [])
    }

    func test_устойчивостьТолькоЧерезТриСекунды() {
        typealias State = DarwinFileOperations.TreeState
        var tracker = FolderRuleWatch.StabilityTracker()
        let one = State(entries: 1, bytes: 1, digest: 7), two = State(entries: 1, bytes: 2, digest: 8)
        let t0 = since
        XCTAssertFalse(tracker.isSettled(path: "/a", state: one, now: t0))
        XCTAssertFalse(tracker.isSettled(path: "/a", state: one, now: t0.addingTimeInterval(2)))
        XCTAssertTrue(tracker.isSettled(path: "/a", state: one, now: t0.addingTimeInterval(3)))
        XCTAssertFalse(tracker.isSettled(path: "/a", state: two, now: t0.addingTimeInterval(4)),
                       "размер сменился — отсчёт сначала")
        XCTAssertTrue(tracker.isSettled(path: "/a", state: two, now: t0.addingTimeInterval(7)))
    }

    private func temporaryFolder() throws -> String {
        let root = NSTemporaryDirectory() + "fcxl-watch-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root + "/Папка/глубже", withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: root) }
        return root
    }

    /// Папка пишется, а её собственные размер и дата стоят на месте: меняется то, что в глубине.
    func test_папкаСчитаетсяПоВсемуЧтоВНей() throws {
        typealias State = DarwinFileOperations.TreeState
        let folder = try temporaryFolder() + "/Папка"
        let inner = folder + "/глубже/фильм.mp4"
        try Data("нача".utf8).write(to: URL(fileURLWithPath: inner))
        let before = try XCTUnwrap(State.of(folder))
        XCTAssertEqual(State.of(folder), before)

        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: inner))
        handle.seekToEndOfFile(); handle.write(Data("ло".utf8)); try handle.close()
        let grown = try XCTUnwrap(State.of(folder))
        XCTAssertNotEqual(grown, before, "файл внутри вырос")

        try Data().write(to: URL(fileURLWithPath: folder + "/глубже/.DS_Store"))
        XCTAssertEqual(State.of(folder), grown, "заметка Finder о виде папки — не содержимое")
        // На флешках признаки файла лежат рядом отдельным файлом — и у этой заметки тоже.
        try Data().write(to: URL(fileURLWithPath: folder + "/глубже/._.DS_Store"))
        XCTAssertEqual(State.of(folder), grown, "и её спутник на флешке")
        try FileManager.default.createDirectory(atPath: folder + "/пустая", withIntermediateDirectories: true)
        XCTAssertNotEqual(State.of(folder), grown, "добавилась папка")
        XCTAssertNil(State.of(folder + "/нет такого"))
    }

    func test_недокачанноеВнутриПапкиВидно() throws {
        let folder = try temporaryFolder() + "/Папка"
        XCTAssertFalse(FolderRuleDisk.holdsPartial(folder))
        try Data().write(to: URL(fileURLWithPath: folder + "/~WRL0001.tmp"))
        XCTAssertFalse(FolderRuleDisk.holdsPartial(folder), "забытый .tmp не держит папку вечно")
        try Data().write(to: URL(fileURLWithPath: folder + "/глубже/серия.mkv.!qB"))
        XCTAssertTrue(FolderRuleDisk.holdsPartial(folder))
        // Обломок закачки, брошенной месяц назад, папку уже не держит.
        XCTAssertFalse(FolderRuleDisk.holdsPartial(folder, now: Date().addingTimeInterval(30 * 86_400)))
    }

    /// Процессы обходятся один раз на весь разбор, а не на каждый файл.
    func test_открытыеНаЗаписьСобираютсяЗаОдинОбход() throws {
        let folder = try temporaryFolder() + "/Папка"
        let path = folder + "/глубже/фильм.mp4", other = folder + "/другой.mp4"
        try Data("начало".utf8).write(to: URL(fileURLWithPath: path))
        try Data("готов".utf8).write(to: URL(fileURLWithPath: other))
        let writing = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        let open = FolderRuleDisk.openForWriting()
        try writing.close()
        XCTAssertTrue(open.holds(path))
        XCTAssertTrue(open.holds(folder), "и вся папка, где он лежит")
        XCTAssertFalse(open.holds(other))
        XCTAssertFalse(open.holds(folder + "/глуб"))
        XCTAssertFalse(open.holds(folder + "/нет такого"))
    }

    /// Связь замерла, размер стоит — но качалка держит файл открытым.
    func test_открытыйНаЗаписьФайлВиден() throws {
        let folder = try temporaryFolder() + "/Папка"
        let path = folder + "/глубже/фильм.mp4"
        try Data("начало".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertFalse(FolderRuleDisk.isBeingWritten(path))

        let reading = try XCTUnwrap(FileHandle(forReadingAtPath: path))
        XCTAssertFalse(FolderRuleDisk.isBeingWritten(path), "читать не мешает")
        try reading.close()

        let writing = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        XCTAssertTrue(FolderRuleDisk.isBeingWritten(path))
        XCTAssertTrue(FolderRuleDisk.isBeingWritten(folder), "и вся папка, где он лежит")
        XCTAssertFalse(FolderRuleDisk.isBeingWritten(folder + "/глуб"), "похожее начало имени — не та папка")
        try writing.close()
        XCTAssertFalse(FolderRuleDisk.isBeingWritten(folder))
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

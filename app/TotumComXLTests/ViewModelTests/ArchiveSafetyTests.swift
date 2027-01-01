import Foundation
import XCTest

@testable import TotumComXLApp

/// Архивы и сохранность: исходные файлы убирают, только когда они и правда легли в архив, папка из
/// архива не стирает папку на диске, а добавленное в архив под паролем закрыто тем же паролем.
@MainActor
final class ArchiveSafetyTests: XCTestCase {

    private var ops: FileOperationsService!
    private var tmp: String!
    /// Что ушло бы в Корзину: настоящая здесь не нужна.
    private var removed: [[String]] = []

    override func setUp() async throws {
        try await super.setUp()
        UndoJournal.shared.reset()
        ops = FileOperationsService(bridgeService: CoreBridgeService())
        tmp = (FileManager.default.temporaryDirectory.path as NSString)
            .appendingPathComponent("fcxl-archive-safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        removed = []
        ops.trashPackedSources = { [unowned self] items in self.removed.append(items.map(\.path).sorted()) }
    }

    override func tearDown() async throws {
        ArchivePasswords.askOverride = nil
        ArchivePasswords.forget(for: path("тайна.zip"))
        UndoJournal.shared.reset()
        try? FileManager.default.removeItem(atPath: tmp)
        ops = nil
        try await super.tearDown()
    }

    // MARK: - Файлы

    private func path(_ relative: String) -> String { (tmp as NSString).appendingPathComponent(relative) }

    @discardableResult
    private func write(_ relative: String, _ text: String = "содержимое") throws -> String {
        let file = path(relative)
        try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try text.write(toFile: file, atomically: true, encoding: .utf8)
        return file
    }

    private func read(_ relative: String) -> String? { try? String(contentsOfFile: path(relative), encoding: .utf8) }

    private func item(_ relative: String) throws -> FileItem { try XCTUnwrap(FileItem.fromPath(path(relative))) }

    private func entry(_ inArchive: String, folder: Bool = false) -> FileItem {
        let name = (inArchive as NSString).lastPathComponent
        return FileItem(path: inArchive, name: name, fileExtension: (name as NSString).pathExtension,
                        size: 0, isDirectory: folder, isHidden: false, isSymlink: false,
                        permissions: "-rw-r--r--", dateModified: Date())
    }

    /// Архив из папки `folder` — записи от неё самой.
    private func zip(_ archive: String, folder: String, _ options: [String] = []) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = URL(fileURLWithPath: path(folder))
        process.arguments = ["-r", "-q"] + options + [path(archive), "."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func entries(_ archive: String) throws -> [String] {
        try CoreBridgeService().listArchiveEntries(archivePath: path(archive))
            .filter { !$0.isDirectory }.map(\.path).sorted()
    }

    private func text(_ entryPath: String, in archive: String) throws -> String {
        let out = path("вынуто-\(UUID().uuidString)")
        try CoreBridgeService().extractArchiveEntry(archivePath: path(archive), entryPath: entryPath, destinationPath: out)
        return try String(contentsOfFile: (out as NSString).appendingPathComponent(entryPath), encoding: .utf8)
    }

    private func error(of body: () async throws -> Void) async -> Error? {
        do { try await body(); return nil } catch { return error }
    }

    // MARK: - Перенос в архив: убирают только то, что легло

    func test_переносВАрхив_ПропущенныйФайлОстаётся() async throws {
        try write("было/а.txt", "прежнее")
        try zip("цель.zip", folder: "было")
        try write("новые/а.txt", "новое")
        let taken = try write("новые/б.txt", "второе")
        ops.askArchiveConflict = { _, _ in .skip }

        try await ops.addItemsToArchive([item("новые/а.txt"), item("новые/б.txt")],
                                        archivePath: path("цель.zip"), destinationRelativePath: "",
                                        removingSources: true)

        XCTAssertEqual(removed, [[taken]], "пропущенный файл в архив не лёг — убирать его нельзя")
        XCTAssertEqual(try entries("цель.zip"), ["а.txt", "б.txt"])
        XCTAssertEqual(try text("а.txt", in: "цель.zip"), "прежнее")
    }

    func test_переносВАрхив_ВсёПропущеноНичегоНеУбирают() async throws {
        try write("было/а.txt", "прежнее")
        try zip("цель.zip", folder: "было")
        try write("новые/а.txt", "новое")
        ops.askArchiveConflict = { _, _ in .skipAll }

        try await ops.addItemsToArchive([item("новые/а.txt")], archivePath: path("цель.zip"),
                                        destinationRelativePath: "", removingSources: true)

        XCTAssertEqual(removed, [])
    }

    func test_копированиеВАрхив_ИсходныеНеТрогает() async throws {
        try write("было/а.txt")
        try zip("цель.zip", folder: "было")
        try write("новые/б.txt")
        try await ops.addItemsToArchive([item("новые/б.txt")], archivePath: path("цель.zip"),
                                        destinationRelativePath: "")
        XCTAssertEqual(removed, [])
    }

    /// Файл на место папки архива не ставят: заменить её — значит стереть всё, что в ней.
    func test_добавлениеВАрхив_ФайлНеЗаменяетПапку() async throws {
        try write("было/docs/а.txt", "в папке")
        try zip("цель.zip", folder: "было")
        try write("новые/docs", "файл с именем папки")
        try write("новые/б.txt")
        var questions: [(String, Bool)] = []
        ops.askArchiveConflict = { name, canReplace in questions.append((name, canReplace)); return .replaceAll }

        try await ops.addItemsToArchive([item("новые/docs"), item("новые/б.txt")], archivePath: path("цель.zip"),
                                        destinationRelativePath: "", removingSources: true)

        XCTAssertEqual(questions.map(\.0), ["docs"])
        XCTAssertEqual(questions.map(\.1), [false])
        XCTAssertEqual(try entries("цель.zip"), ["docs/а.txt", "б.txt"])
        XCTAssertEqual(removed, [[path("новые/б.txt")]])
    }

    // MARK: - Упаковка с удалением исходных

    func test_упаковкаБезПодпапок_НеУбираетТоЧтоНеУпаковала() async throws {
        let packed = try write("отчёты/итог.txt")
        try write("отчёты/2024/январь.txt")
        try write("плоская/а.txt")

        try await ops.packItems([item("отчёты"), item("плоская")], to: path("архив.zip"), format: .zip,
                                includeSubfolders: false, deleteAfterPack: true)

        XCTAssertEqual(try entries("архив.zip"), ["отчёты/итог.txt", "плоская/а.txt"])
        XCTAssertEqual(removed, [[packed, path("плоская")].sorted()],
                       "папку 2024 в архив не клали — она и «отчёты» остаются")
    }

    func test_упаковка_АрхивВнутриУбираемойПапкиНеСоздают() async throws {
        try write("проект/а.txt")
        for separate in [false, true] {
            let error = await error { [self] in
                try await ops.packItems([item("проект")], to: path("проект/проект.zip"), format: .zip,
                                        deleteAfterPack: true, separateArchives: separate)
            }
            XCTAssertNotNil(error, "вместе с папкой пропал бы и архив")
            XCTAssertEqual(removed, [])
            XCTAssertFalse(FileManager.default.fileExists(atPath: path("проект/проект.zip")))
        }
        // Без удаления — можно, только самого себя архив не содержит.
        try await ops.packItems([item("проект")], to: path("проект/проект.zip"), format: .zip)
        XCTAssertEqual(try entries("проект/проект.zip"), ["проект/а.txt"])
    }

    func test_переносВАрхив_ЛежащийВСамойПапкеНеНачинают() async throws {
        try write("было/а.txt")
        try write("проект/б.txt")
        try zip("проект/цель.zip", folder: "было")
        let error = await error { [self] in
            try await ops.addItemsToArchive([item("проект")], archivePath: path("проект/цель.zip"),
                                            destinationRelativePath: "", removingSources: true)
        }
        XCTAssertNotNil(error)
        XCTAssertEqual(removed, [])
        XCTAssertEqual(try entries("проект/цель.zip"), ["а.txt"])
    }

    /// Пока шла упаковка, в папку дописали: в архиве этого нет, и убирать папку нельзя.
    func test_упаковка_ИзменившеесяТемВременемОстаётся() async throws {
        try write("живая/а.txt")
        let quiet = try write("тихая/б.txt")
        let sources = PackedSources([try item("живая"), try item("тихая/б.txt")], includeSubfolders: true)
        try write("живая/новое.txt")

        let error = await error { [self] in try await ops.removePackedSources(sources) }

        XCTAssertEqual(removed, [[quiet]])
        XCTAssertTrue(error.map(DarwinFileOperations.isSourceChanged) == true, "об оставшемся говорят словами")
    }

    // MARK: - Папка из архива поверх папки на диске

    private func makeProject() throws {
        try write("старая/проект/а.txt", "из архива")
        try write("старая/проект/глубже/в.txt", "в глубине")
        try zip("проект.zip", folder: "старая")
        try write("диск/проект/а.txt", "на диске")
        try write("диск/проект/б.txt", "только на диске")
    }

    func test_папкаИзАрхива_СливаетсяСПапкойНаДиске() throws {
        try makeProject()
        var asked: [String] = []
        let out = try ops.copyItemsFromArchive([entry("проект", folder: true)], archivePath: path("проект.zip"),
                                               to: path("диск"), onConflict: { asked.append($0); return .replace })
        XCTAssertEqual(asked, [path("диск/проект/а.txt")], "спрашивают о совпавшем файле, а не о папке")
        XCTAssertEqual(read("диск/проект/а.txt"), "из архива")
        XCTAssertEqual(read("диск/проект/б.txt"), "только на диске")
        XCTAssertEqual(read("диск/проект/глубже/в.txt"), "в глубине")
        XCTAssertEqual(out.map(\.path), ["проект"])
    }

    /// Пропущенный внутри папки файл из архива не вышел: перенос не должен стереть её в архиве.
    func test_папкаИзАрхива_СПропущеннымФайломНеСчитаетсяВынутой() throws {
        try makeProject()
        let out = try ops.copyItemsFromArchive([entry("проект", folder: true)], archivePath: path("проект.zip"),
                                               to: path("диск"), onConflict: { _ in .skip })
        XCTAssertEqual(read("диск/проект/а.txt"), "на диске")
        XCTAssertEqual(read("диск/проект/глубже/в.txt"), "в глубине")
        XCTAssertEqual(out.map(\.path), [])
    }

    func test_файлИзАрхива_НеСтираетОдноимённуюПапку() throws {
        try write("старая/имя", "файл")
        try zip("файл.zip", folder: "старая")
        try write("диск/имя/важное.txt", "важное")
        _ = try ops.copyItemsFromArchive([entry("имя")], archivePath: path("файл.zip"), to: path("диск"),
                                         onConflict: { _ in .replace })
        ops.askFileConflict = { _, _ in (.replace, false) }
        try ops.extractEntries(["имя"], fromArchive: path("файл.zip"), to: path("диск"))
        XCTAssertEqual(read("диск/имя/важное.txt"), "важное")
        XCTAssertEqual(read("диск/имя (1)"), "файл")
        XCTAssertEqual(read("диск/имя (2)"), "файл")
    }

    func test_перетаскиваниеИзАрхива_СливаетПапкиИСпрашиваетОФайлах() throws {
        try makeProject()
        var asked: [String] = []
        ops.askFileConflict = { _, there in asked.append(there); return (.skip, false) }
        try ops.extractEntries(["проект"], fromArchive: path("проект.zip"), to: path("диск"))
        XCTAssertEqual(asked, [path("диск/проект/а.txt")])
        XCTAssertEqual(read("диск/проект/а.txt"), "на диске")
        XCTAssertEqual(read("диск/проект/б.txt"), "только на диске")
        XCTAssertEqual(read("диск/проект/глубже/в.txt"), "в глубине")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: path("диск")), ["проект"])
    }

    /// Два файла с одним именем из разных папок архива: раньше второй стирал первый.
    func test_перетаскиваниеИзАрхива_ТёзкиИзРазныхПапокОстаютсяОба() throws {
        try write("старая/1/ответ.txt", "первый")
        try write("старая/2/ответ.txt", "второй")
        try zip("тёзки.zip", folder: "старая")
        try FileManager.default.createDirectory(atPath: path("диск"), withIntermediateDirectories: true)
        try ops.extractEntries(["1/ответ.txt", "2/ответ.txt"], fromArchive: path("тёзки.zip"), to: path("диск"))
        XCTAssertEqual(read("диск/ответ.txt"), "первый")
        XCTAssertEqual(read("диск/ответ (1).txt"), "второй")
    }

    // MARK: - Архив под паролем

    private func makeSecret() throws {
        try write("тайное/пароли.txt", "прежние")
        try zip("тайна.zip", folder: "тайное", ["-P", "ключ"])
    }

    func test_правкаФайлаВАрхивеПодПаролем_ОстаётсяЗакрытой() async throws {
        try makeSecret()
        ArchivePasswords.remember("ключ", for: path("тайна.zip"))
        let edited = try write("правка/пароли.txt", "новые")

        try await ops.updateArchiveEntry(editedFilePath: edited, archivePath: path("тайна.zip"), entryPath: "пароли.txt")

        XCTAssertEqual(try text("пароли.txt", in: "тайна.zip"), "новые")
        ArchivePasswords.forget(for: path("тайна.zip"))
        XCTAssertThrowsError(try text("пароли.txt", in: "тайна.zip"), "без пароля новое содержимое не читается")
    }

    func test_добавлениеВАрхивПодПаролем_СпрашиваетПока_НеПодойдёт() async throws {
        try makeSecret()
        try write("новые/плюс.txt", "ещё")
        var answers = ["не тот", "ключ"]
        ArchivePasswords.askOverride = { _ in answers.removeFirst() }

        try await ops.addItemsToArchive([item("новые/плюс.txt")], archivePath: path("тайна.zip"),
                                        destinationRelativePath: "")

        XCTAssertEqual(answers, [])
        XCTAssertEqual(try text("плюс.txt", in: "тайна.zip"), "ещё")
        ArchivePasswords.forget(for: path("тайна.zip"))
        XCTAssertThrowsError(try text("плюс.txt", in: "тайна.zip"))
    }

    func test_добавлениеВАрхивПодПаролем_ОтказНазватьПарольНичегоНеМеняет() async throws {
        try makeSecret()
        try write("новые/плюс.txt", "ещё")
        let before = try Data(contentsOf: URL(fileURLWithPath: path("тайна.zip")))
        ArchivePasswords.askOverride = { _ in nil }

        let error = await error { [self] in
            try await ops.addItemsToArchive([item("новые/плюс.txt")], archivePath: path("тайна.zip"),
                                            destinationRelativePath: "", removingSources: true)
        }

        XCTAssertEqual((error as NSError?)?.code, CocoaError.userCancelled.rawValue)
        XCTAssertEqual(removed, [])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path("тайна.zip"))), before)
    }

    // MARK: - Переименование в архиве

    func test_переименованиеВАрхиве_ЗанятоеДругимРегистромНеОтдают() async throws {
        try write("было/а.txt", "первый")
        try write("было/Б.txt", "второй")
        try zip("имена.zip", folder: "было")
        let error = await error { [self] in
            try await ops.renameEntryInArchive(entry("а.txt"), archivePath: path("имена.zip"), to: "б.txt")
        }
        XCTAssertEqual(error?.localizedDescription, L("rename.exists"))
        try await ops.renameEntryInArchive(entry("а.txt"), archivePath: path("имена.zip"), to: "А.txt")
        XCTAssertEqual(try entries("имена.zip"), ["А.txt", "Б.txt"])
    }
}

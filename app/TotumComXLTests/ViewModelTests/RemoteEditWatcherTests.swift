import XCTest
@testable import TotumComXLApp

/// Сервер в памяти: путь → текст. Умеет отказать, оборвать отправку на середине и дать
/// «человеку» время что-нибудь сделать, пока файл едет.
final class EditableServer: RemoteFileSystemProtocol, @unchecked Sendable {
    var isConnected = true
    let protocolDisplayName = "ПРОБА"
    var files: [String: String]
    var changed: [String: Date] = [:]
    var refuseUploads = false
    var breaksHalfway = false
    var duringUpload: (() -> Void)?
    private(set) var uploads = 0
    private(set) var downloads = 0
    private(set) var disconnects = 0

    init(_ files: [String: String] = [:]) { self.files = files }

    func connect() async throws { isConnected = true }
    func disconnect() { disconnects += 1; isConnected = false }
    func item(_ path: String) -> FileItem {
        let name = (path as NSString).lastPathComponent
        return FileItem(path: path, name: name, fileExtension: (name as NSString).pathExtension,
                        size: UInt64(Data((files[path] ?? "").utf8).count), isDirectory: false, isHidden: false,
                        isSymlink: false, permissions: "-rw-r--r--",
                        dateModified: changed[path] ?? Date(timeIntervalSince1970: 1_700_000_000))
    }
    func listDirectory(at path: String) async throws -> [FileItem] {
        files.keys.filter { parentPath(for: $0) == path }.sorted().map(item)
    }
    func createDirectory(at path: String, name: String) async throws {}
    func deleteItem(at path: String, isDirectory: Bool) async throws { files[path] = nil }
    func rename(at path: String, to newName: String) async throws {
        files[(parentPath(for: path) as NSString).appendingPathComponent(newName)] = files.removeValue(forKey: path)
    }
    func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        files[destinationPath] = files.removeValue(forKey: sourcePath)
    }
    func download(remotePath: String, to localPath: String,
                  progress: @escaping (Int64, Int64) -> Bool) async throws {
        downloads += 1
        try (files[remotePath] ?? "").write(toFile: localPath, atomically: false, encoding: .utf8)
    }
    func upload(localPath: String, to remotePath: String,
                progress: @escaping (Int64, Int64) -> Bool) async throws {
        if refuseUploads { throw RemoteFileSystemError.transferFailed("нет связи") }
        files[remotePath] = ""
        duringUpload?()
        let text = try String(contentsOfFile: localPath, encoding: .utf8)
        if breaksHalfway {
            files[remotePath] = String(text.prefix(text.count / 2))
            throw RemoteFileSystemError.transferFailed("обрыв")
        }
        files[remotePath] = text
        changed[remotePath] = Date()
        uploads += 1
        _ = progress(1, 1)
    }
}

/// «Сохранить» в чужой программе — это новое время правки файла.
private func resave(_ text: String, at path: String, secondsLater: TimeInterval) throws {
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(secondsLater)],
                                          ofItemAtPath: path)
}

/// Присмотр за копиями облачных файлов, открытыми во внешних программах.
///
/// Смысл: человек открыл .docx из Google Drive, поправил в Word, нажал Сохранить — Word
/// сохранил временную копию, а облако о правках не знает. Присмотр это замечает и
/// предлагает отправить обратно; без него правки молча пропадали при отключении.
@MainActor
final class RemoteEditWatcherTests: XCTestCase {

    private var watcher: RemoteEditWatcher!
    private var fs: EditableServer!
    private var session: RemoteSession!
    private var copyPath = ""
    private var asked = 0
    private var answer = true

    override func setUp() {
        super.setUp()
        fs = EditableServer(["/папка/отчёт.docx": "исходное"])
        session = RemoteSession(connection: RemoteConnection(label: "Google Drive",
                                                             proto: .rclone,
                                                             rcloneRemote: "гугл"),
                                fileSystem: fs)
        watcher = RemoteEditWatcher()
        watcher.makeProgress = { _ in nil }
        watcher.complain = { _, _ in }
        watcher.attempts = 1
        watcher.askToSend = { [weak self] _, _ in
            self?.asked += 1
            return self?.answer ?? false
        }
        copyPath = NSTemporaryDirectory() + "копия-\(UUID().uuidString).docx"
        try? Data("исходное".utf8).write(to: URL(fileURLWithPath: copyPath))
    }

    private func пересохранить(_ text: String, secondsLater: TimeInterval) throws {
        try resave(text, at: copyPath, secondsLater: secondsLater)
    }

    private func item() -> FileItem {
        FileItem(path: "/папка/отчёт.docx", name: "отчёт.docx", fileExtension: "docx",
                 size: 8, isDirectory: false, isHidden: false, isSymlink: false,
                 permissions: "-rw-r--r--", dateModified: Date())
    }

    // MARK: - Основной путь

    func test_сохранённыеПравкиПредлагаетсяОтправить_иОниУезжают() async throws {
        watcher.watch(localPath: copyPath, item: item(), session: session)
        await watcher.checkNow()
        XCTAssertEqual(asked, 0, "нетронутый файл вопросов не вызывает")

        try пересохранить("правленое", secondsLater: 5)
        await watcher.checkNow()      // первое известие — ждём, пока сохранение утихнет
        XCTAssertEqual(asked, 0, "спрашивать на середине сохранения нельзя")

        await watcher.checkNow()      // время устоялось — вопрос
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(fs.files, ["/папка/отчёт.docx": "правленое"], "правки уехали ровно туда, откуда файл открыт")

        await watcher.checkNow()
        XCTAssertEqual(asked, 1, "после отправки вопрос не повторяется")
        XCTAssertTrue(watcher.dirtyNames(for: session.connection.id).isEmpty)
    }

    func test_отказОставляетПравкиПриСебе() async throws {
        answer = false
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("правленое", secondsLater: 5)
        await watcher.checkNow()
        await watcher.checkNow()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(fs.uploads, 0, "человек сказал «нет» — ничего не уехало")

        // Больше не донимаем: об этом сказано прямо в диалоге. Но правки не забыты — перед
        // отключением о них спросят ещё раз.
        try пересохранить("ещё правка", secondsLater: 10)
        await watcher.checkNow()
        await watcher.checkNow()
        XCTAssertEqual(asked, 1, "переспрашивать после отказа — значит донимать")
        XCTAssertEqual(watcher.dirtyNames(for: session.connection.id), ["отчёт.docx"])
    }

    /// Второе сохранение после отправки — новый вопрос: правки-то новые.
    func test_новоеСохранениеСпрашиваетЗаново() async throws {
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("правка раз", secondsLater: 5)
        await watcher.checkNow(); await watcher.checkNow()
        XCTAssertEqual(fs.uploads, 1)

        try пересохранить("правка два", secondsLater: 15)
        await watcher.checkNow(); await watcher.checkNow()
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(fs.uploads, 2)
    }

    // MARK: - Неудачи и отключение

    func test_неудавшаясяОтправкаНеДолбитВопросом_ноОстаётсяДолгом() async throws {
        fs.refuseUploads = true
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("правленое", secondsLater: 5)
        await watcher.checkNow(); await watcher.checkNow()
        XCTAssertEqual(asked, 1)

        await watcher.checkNow()
        XCTAssertEqual(asked, 1, "то же сохранение не переспрашивается")
        XCTAssertEqual(watcher.dirtyNames(for: session.connection.id), ["отчёт.docx"],
                       "долг числится — при отключении о нём спросят")
    }

    func test_отправкаПередОтключениемУвозитВсёНесданное() async throws {
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("правленое", secondsLater: 5)
        XCTAssertEqual(watcher.dirtyNames(for: session.connection.id), ["отчёт.docx"])

        await watcher.uploadDirty(for: session)
        XCTAssertEqual(fs.uploads, 1)
        XCTAssertTrue(watcher.dirtyNames(for: session.connection.id).isEmpty)
    }

    func test_забытоеПодключениеНичегоНеСпрашивает() async throws {
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("правленое", secondsLater: 5)
        watcher.forget(connectionID: session.connection.id)
        await watcher.checkNow(); await watcher.checkNow()
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(watcher.dirtyNames(for: session.connection.id).isEmpty)
    }

    func test_исчезнувшаяКопияСнимаетПрисмотр() async throws {
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try FileManager.default.removeItem(atPath: copyPath)
        await watcher.checkNow()
        XCTAssertTrue(watcher.dirtyNames(for: session.connection.id).isEmpty)
        XCTAssertEqual(asked, 0)
    }

    /// Сохранили ещё раз, пока прежняя версия едет: на сервер уходит целая первая, вторая — долг.
    func test_сохранениеВоВремяОтправкиНеСчитаетсяОтправленным() async throws {
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("версия 1", secondsLater: 5)
        let copy = copyPath
        fs.duringUpload = { try? resave("версия 2, длиннее", at: copy, secondsLater: 20) }
        await watcher.checkNow(); await watcher.checkNow()

        XCTAssertEqual(fs.files["/папка/отчёт.docx"], "версия 1", "не смесь двух версий")
        XCTAssertEqual(watcher.dirtyNames(for: session.connection.id), ["отчёт.docx"])

        fs.duringUpload = nil
        await watcher.checkNow(); await watcher.checkNow()
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(fs.files["/папка/отчёт.docx"], "версия 2, длиннее")
    }

    /// Связь пропала на середине — на сервере прежний целый файл.
    func test_обрывОтправкиНеПортитФайлНаСервере() async throws {
        fs.breaksHalfway = true
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("правленое и длинное", secondsLater: 5)
        await watcher.checkNow(); await watcher.checkNow()

        XCTAssertEqual(fs.files["/папка/отчёт.docx"], "исходное")
        XCTAssertEqual(watcher.dirtyNames(for: session.connection.id), ["отчёт.docx"])
    }

    func test_отправкаПередОтключениемНазываетНеушедшее() async throws {
        fs.refuseUploads = true
        watcher.watch(localPath: copyPath, item: item(), session: session)
        try пересохранить("правленое", secondsLater: 5)

        let left = await watcher.uploadDirty(for: session)

        XCTAssertEqual(left.map(\.name), ["отчёт.docx"])
        XCTAssertEqual(left.map(\.path), [copyPath])
    }

    func test_папкаДляОбновленияПанели() {
        XCTAssertEqual(RemoteEditWatcher.parentFolder(of: "/папка/файл.txt"), "/папка")
        XCTAssertEqual(RemoteEditWatcher.parentFolder(of: "/файл.txt"), "/")
    }
}

/// Уход с сервера и выход из программы: правки, которые не удалось вернуть, не стираются.
@MainActor
final class RemoteEditLeavingTests: XCTestCase {

    private var watcher: RemoteEditWatcher!
    private var connection: RemoteConnection!
    private var server: EditableServer!
    private var rescue = ""
    private var reported: [String] = []
    private var asked = 0
    private var quitAnswer = RemoteEditWatcher.QuitAnswer.send

    override func setUp() {
        super.setUp()
        connection = RemoteConnection(label: "Сервер", proto: .sftp, host: "s.test")
        server = EditableServer(["/смета.txt": "исходное"])
        rescue = NSTemporaryDirectory() + "спасённое-\(UUID().uuidString)"
        watcher = RemoteEditWatcher()
        watcher.makeProgress = { _ in nil }
        watcher.complain = { _, _ in }
        watcher.attempts = 1
        watcher.askToSend = { [unowned self] _, _ in asked += 1; return true }
        watcher.askBeforeQuit = { [unowned self] _ in quitAnswer }
        watcher.rescueFolder = { [unowned self] in rescue }
        watcher.reportRescued = { [unowned self] left, _ in reported += left.map(\.name) }
    }

    override func tearDown() {
        RemoteFileCache.shared.forget(connectionID: connection.id)
        try? FileManager.default.removeItem(atPath: rescue)
        super.tearDown()
    }

    private func panel(on server: EditableServer) -> (vm: PanelViewModel, session: RemoteSession) {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: NSTemporaryDirectory(),
                                pathDefaultsKey: "panel.path.edit.\(id)", viewModeDefaultsKey: "panel.mode.edit.\(id)",
                                showHiddenFiles: false)
        vm.editWatcher = watcher
        vm.askToSendUnsentEdits = { _ in true }
        let session = RemoteSession(connection: connection, fileSystem: server)
        vm.enterRemote(session: session)
        return (vm, session)
    }

    /// Enter на файле сервера и сохранение в чужой программе.
    private func editedCopy(_ session: RemoteSession, on server: EditableServer, _ text: String = "правленое") async throws -> String {
        let item = server.item("/смета.txt")
        let copy = try await RemoteFileCache.shared.localCopy(of: item, session: session)
        watcher.watch(localPath: copy, item: item, session: session)
        try resave(text, at: copy, secondsLater: 5)
        return copy
    }

    private func rescued() -> [String: String] {
        var found: [String: String] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: rescue)) ?? [] {
            found[name] = try? String(contentsOfFile: rescue + "/" + name, encoding: .utf8)
        }
        return found
    }

    private func wait(until done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    // MARK: - Копия с правками

    func test_повторноеОткрытиеНеСтираетПравок() async throws {
        let (vm, session) = panel(on: server)
        let copy = try await editedCopy(session, on: server)

        let again = try await RemoteFileCache.shared.localCopy(of: server.item("/смета.txt"), session: session)

        XCTAssertEqual(again, copy)
        XCTAssertEqual(try String(contentsOfFile: copy, encoding: .utf8), "правленое")
        XCTAssertEqual(server.downloads, 1)
        XCTAssertEqual(RemoteFileCache.shared.readyCopy(of: server.item("/смета.txt"), connectionID: connection.id), copy)
        _ = vm
    }

    /// Правки ушли — дальше копия снова обычная: изменится файл на сервере, её скачают заново.
    func test_послеОтправкиКопияСноваОбычная() async throws {
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)
        await watcher.checkNow(); await watcher.checkNow()
        XCTAssertEqual(server.files, ["/смета.txt": "правленое"])
        server.files["/смета.txt"] = "поправили на сервере"
        server.changed["/смета.txt"] = Date().addingTimeInterval(500)

        let copy = try await RemoteFileCache.shared.localCopy(of: server.item("/смета.txt"), session: session)
        watcher.watch(localPath: copy, item: server.item("/смета.txt"), session: session)

        XCTAssertEqual(try String(contentsOfFile: copy, encoding: .utf8), "поправили на сервере")
        XCTAssertTrue(watcher.dirtyNames(for: connection.id).isEmpty, "свежескачанное — не правка")
        _ = vm
    }

    // MARK: - Уход с сервера

    func test_неушедшиеПравкиОстаютсяНаMac() async throws {
        let (vm, session) = panel(on: server)
        let copy = try await editedCopy(session, on: server)
        server.refuseUploads = true

        vm.exitRemote()
        try await wait { vm.remoteSession == nil }

        XCTAssertEqual(rescued(), ["смета.txt": "правленое"])
        XCTAssertEqual(reported, ["смета.txt"], "человеку сказано, где правки")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy))
    }

    func test_переходВДругоеХранилищеНеТеряетПравок() async throws {
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)
        server.refuseUploads = true

        let other = RemoteSession(connection: RemoteConnection(label: "Другой", proto: .sftp, host: "o.test"),
                                  fileSystem: EditableServer())
        vm.enterRemote(session: other)
        try await wait { !self.reported.isEmpty }

        XCTAssertEqual(rescued(), ["смета.txt": "правленое"])
        vm.exitRemote()
    }

    /// Файл уже едет, когда панель уходит: отправку дожидаются, а не обрывают.
    func test_уходЖдётОтправкуКотораяУжеИдёт() async throws {
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)
        server.duringUpload = { Thread.sleep(forTimeInterval: 0.3) }
        await watcher.checkNow()
        let sending = Task { await self.watcher.checkNow() }
        try await wait { self.server.files["/смета.txt.part"] != nil || self.server.files["/смета.txt"] == "" }

        vm.exitRemote()
        await sending.value
        try await wait { vm.remoteSession == nil }

        XCTAssertEqual(server.files, ["/смета.txt": "правленое"])
        XCTAssertEqual(server.uploads, 1)
    }

    /// Одно хранилище в обеих панелях: уход одной не снимает присмотра с файла, открытого из другой.
    func test_уходОднойПанелиНеСнимаетПрисмотра() async throws {
        let left = panel(on: server)
        let twin = EditableServer(["/смета.txt": "исходное"])
        let right = panel(on: twin)
        let copy = try await editedCopy(left.session, on: server)
        var questions = 0
        left.vm.askToSendUnsentEdits = { _ in questions += 1; return false }

        left.vm.exitRemote()

        XCTAssertEqual(questions, 0, "копия остаётся у второй панели — терять нечего")
        XCTAssertEqual(try String(contentsOfFile: copy, encoding: .utf8), "правленое")
        await watcher.checkNow(); await watcher.checkNow()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(twin.files, ["/смета.txt": "правленое"], "ушло через живую связь")
        right.vm.exitRemote()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy))
    }

    // MARK: - Выход из программы

    func test_выходЖдётОтправкиПравок() async throws {
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)
        vm.suspendRemote()                       // вкладка сервера не на виду

        XCTAssertTrue(watcher.hasUnsent)
        let agreed = await watcher.settleBeforeQuit()

        XCTAssertTrue(agreed)
        XCTAssertEqual(server.files, ["/смета.txt": "правленое"])
        XCTAssertFalse(watcher.hasUnsent)
    }

    func test_выходПриОборваннойСвязиСохраняетПравкиНаMac() async throws {
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)
        server.refuseUploads = true

        let agreed = await watcher.settleBeforeQuit()

        XCTAssertTrue(agreed)
        XCTAssertEqual(rescued(), ["смета.txt": "правленое"])
        XCTAssertFalse(watcher.hasUnsent, "второй раз об этих правках не спрашивают")
        _ = vm
    }

    func test_отменаВыходаИОтказОтПравок() async throws {
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)

        quitAnswer = .cancel
        var agreed = await watcher.settleBeforeQuit()
        XCTAssertFalse(agreed)
        XCTAssertTrue(watcher.hasUnsent)

        quitAnswer = .discard
        agreed = await watcher.settleBeforeQuit()
        XCTAssertTrue(agreed)
        XCTAssertFalse(watcher.hasUnsent)
        XCTAssertEqual(server.uploads, 0)
        XCTAssertEqual(rescued(), [:])
        _ = vm
    }

    /// Программу просят уйти сигналом: спрашивать некогда, но и стирать нельзя.
    func test_внезапныйУходСкладываетПравкиНаMac() async throws {
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)

        watcher.rescueUnsent()

        XCTAssertEqual(rescued(), ["смета.txt": "правленое"])
        _ = vm
    }

    func test_неотправленныеПравкиЗадерживаютВыход() async throws {
        let guardian = UnsavedOnQuit.remoteCopies(watcher)
        XCTAssertFalse(guardian.hasUnsaved())
        let (vm, session) = panel(on: server)
        _ = try await editedCopy(session, on: server)

        XCTAssertTrue(guardian.hasUnsaved())
        quitAnswer = .cancel
        let agreed = await guardian.close()
        XCTAssertFalse(agreed)
        _ = vm
    }
}

/// Документ из архива, открытый в чужой программе: правки возвращаются в архив, а не пропадают.
@MainActor
final class ArchiveDocumentEditTests: XCTestCase {

    private let bridge = CoreBridgeService()
    private var ops: FileOperationsService!
    private var watcher: RemoteEditWatcher!
    private var tmp = ""
    private var reported: [String] = []
    private var launched: [String] = []
    private var asked = 0

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "архив-правка-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        try "исходное".write(toFile: tmp + "/a.txt", atomically: true, encoding: .utf8)
        try bridge.createArchive(archivePath: tmp + "/docs.zip", format: .zip, sources: [tmp + "/a.txt"],
                                 includeSubfolders: true, preservePaths: false, compressionLevel: 6)
        watcher = RemoteEditWatcher()
        watcher.askToRepack = { [unowned self] _, _ in asked += 1; return true }
        watcher.rescueFolder = { [unowned self] in tmp + "/спасённое" }
        watcher.reportRescued = { [unowned self] left, _ in reported += left.map(\.name) }
        ops = FileOperationsService(bridgeService: bridge)
        ops.editWatcher = watcher
        ops.launchCopy = { [unowned self] in launched.append($0.path) }
    }

    override func tearDown() {
        FileOperationsService.cleanupOpenedCopies()
        try? FileManager.default.removeItem(atPath: tmp)
        super.tearDown()
    }

    private func textInArchive() throws -> String {
        let out = tmp + "/out-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try bridge.extractArchiveEntry(archivePath: tmp + "/docs.zip", entryPath: "a.txt", destinationPath: out)
        return try String(contentsOfFile: out + "/a.txt", encoding: .utf8)
    }

    func test_правкиВозвращаютсяВАрхивИПослеВыходаИзНего() async throws {
        let copy = try ops.openExtractedArchiveEntry(at: tmp + "/docs.zip", entryPath: "a.txt")
        ops.cleanupArchivePreviewTemporaryDirectories()      // человек вышел из архива
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy), "документ открыт — копию не стирают")

        try resave("правленое", at: copy, secondsLater: 5)
        await watcher.checkNow(); await watcher.checkNow()

        XCTAssertEqual(asked, 1)
        XCTAssertEqual(try textInArchive(), "правленое")
        await watcher.checkNow()
        XCTAssertEqual(asked, 1)
    }

    /// Enter на том же документе открывает ту же копию — с правками, если они есть.
    func test_повторноеОткрытиеПоказываетСвоиПравки() throws {
        let copy = try ops.openExtractedArchiveEntry(at: tmp + "/docs.zip", entryPath: "a.txt")
        try resave("правленое", at: copy, secondsLater: 5)

        XCTAssertEqual(try ops.openExtractedArchiveEntry(at: tmp + "/docs.zip", entryPath: "a.txt"), copy)
        XCTAssertEqual(try String(contentsOfFile: copy, encoding: .utf8), "правленое")
        XCTAssertEqual(launched, [copy, copy])
        XCTAssertTrue(watcher.hasUnsent)
    }

    func test_архиваБольшеНет_правкиОстаютсяНаMac() async throws {
        let copy = try ops.openExtractedArchiveEntry(at: tmp + "/docs.zip", entryPath: "a.txt")
        try FileManager.default.removeItem(atPath: tmp + "/docs.zip")
        try resave("правленое", at: copy, secondsLater: 5)
        await watcher.checkNow(); await watcher.checkNow()

        XCTAssertEqual(reported, ["a.txt"])
        XCTAssertEqual(try String(contentsOfFile: tmp + "/спасённое/a.txt", encoding: .utf8), "правленое")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp + "/docs.zip"), "новый архив на его месте не заводят")
    }

    /// Архив внутри архива менять нельзя — чужая программа видит это сразу.
    func test_изВложенногоАрхиваТолькоДляЧтения() throws {
        let copy = try ops.openExtractedArchiveEntry(at: tmp + "/docs.zip", entryPath: "a.txt", readOnly: true)
        XCTAssertFalse(FileManager.default.isWritableFile(atPath: copy))
    }
}

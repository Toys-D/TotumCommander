import XCTest
@testable import TotumComXLApp

/// Несколько выделенных файлов с одним именем — из разных папок («Показать подпапки», найденное
/// поиском, Полка). Приёмник о таком совпадении не знает: первого файла там ещё нет, когда
/// операция составляет план. Второй ложился поверх первого, а при переносе первый пропадал
/// насовсем. Теперь второй получает номер, и вопрос «заменить?» о своих же файлах не задаётся.
@MainActor
final class SameNameTransferTests: XCTestCase {

    private var ops: FileOperationsService!
    private var tmp: String!
    private var drafts: TransferDrafts!
    private static var volume: TestDiskImage?

    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared   // ход операции рисуется на значке в Dock
        volume = try? TestDiskImage(megabytes: 16)
    }

    override class func tearDown() {
        volume?.detach()
        volume = nil
        super.tearDown()
    }

    override func setUpWithError() throws {
        UndoJournal.shared.reset()
        drafts = TransferDrafts(defaults: nil)
        ops = FileOperationsService(bridgeService: CoreBridgeService())
        tmp = NSTemporaryDirectory() + "fcxl-same-name-\(UUID().uuidString)"
        for folder in ["один", "два", "три", "куда"] { try makeFolder(folder) }
    }

    override func tearDownWithError() throws {
        UndoJournal.shared.reset()
        try? FileManager.default.removeItem(atPath: tmp)
        ops = nil
    }

    // MARK: - Помощники

    private final class SilentReporter: OperationProgressReporter, @unchecked Sendable {
        nonisolated var isCancelled: Bool { false }
        nonisolated var isPaused: Bool { false }
        nonisolated var isSentToQueue: Bool { false }
        nonisolated var announcesCompletion: Bool { false }
        func update(currentFile: String, progress: Double, bytesDone: Int64,
                    bytesTotal: Int64, filesDone: Int, filesTotal: Int) {}
        func close() {}
    }

    private func full(_ relative: String) -> String { tmp + "/" + relative }

    private func makeFolder(_ relative: String) throws {
        try FileManager.default.createDirectory(atPath: full(relative), withIntermediateDirectories: true)
    }

    @discardableResult
    private func write(_ relative: String, _ text: String) throws -> FileItem {
        let path = full(relative)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return try XCTUnwrap(FileItem.fromPath(path))
    }

    private func item(_ relative: String) throws -> FileItem {
        try XCTUnwrap(FileItem.fromPath(full(relative)))
    }

    /// Имя → содержимое всех файлов папки, вместе с подпапками.
    private func contents(_ folder: String) -> [String: String] {
        var result: [String: String] = [:]
        let walker = FileManager.default.enumerator(atPath: folder)
        while let name = walker?.nextObject() as? String {
            guard let text = try? String(contentsOfFile: folder + "/" + name, encoding: .utf8) else { continue }
            result[name] = text
        }
        return result
    }

    /// Перенести или скопировать; на каждый вопрос отвечать одинаково, как после «… все».
    private func transfer(_ items: [FileItem], to folder: String, move: Bool,
                          answer: ConflictResolution = .replace) async throws -> [String] {
        var asked: [String] = []
        let onConflict: (String) -> ConflictResolution = { asked.append(($0 as NSString).lastPathComponent); return answer }
        if move {
            try await ops.moveItems(items, to: folder, reporter: SilentReporter(), onConflict: onConflict)
        } else {
            try await ops.copyItems(items, to: folder, reporter: SilentReporter(), onConflict: onConflict)
        }
        return asked
    }

    // MARK: - Свой диск

    func test_копированиеДвухОдноимённых_ОбаНаМесте() async throws {
        let items = [try write("один/счёт.txt", "первый"), try write("два/счёт.txt", "второй")]
        let asked = try await transfer(items, to: full("куда"), move: false)
        XCTAssertEqual(contents(full("куда")), ["счёт.txt": "первый", "счёт (1).txt": "второй"])
        XCTAssertEqual(asked, [], "о своих же файлах не спрашивают")
    }

    func test_переносСЗаменитьВсе_ЗаменяетСтарыйАНеСвой() async throws {
        try write("куда/счёт.txt", "старый")
        let items = [try write("один/счёт.txt", "первый"), try write("два/счёт.txt", "второй"),
                     try write("три/счёт.txt", "третий")]
        let asked = try await transfer(items, to: full("куда"), move: true)
        XCTAssertEqual(contents(full("куда")),
                       ["счёт.txt": "первый", "счёт (1).txt": "второй", "счёт (2).txt": "третий"])
        XCTAssertEqual(asked, ["счёт.txt"], "спрошено один раз — про файл, который там уже был")
        XCTAssertEqual(contents(full("один")), [:])
        XCTAssertEqual(contents(full("два")), [:])
    }

    func test_ответОставитьОба_НомераНеСовпадают() async throws {
        try write("куда/счёт.txt", "старый")
        let items = [try write("один/счёт.txt", "первый"), try write("два/счёт.txt", "второй")]
        _ = try await transfer(items, to: full("куда"), move: true, answer: .copy)
        XCTAssertEqual(contents(full("куда")),
                       ["счёт.txt": "старый", "счёт (1).txt": "первый", "счёт (2).txt": "второй"])
    }

    /// Номер не занимает имя, которое в этой же операции принадлежит другому файлу.
    func test_номерОбходитИменаСоседей() async throws {
        let items = [try write("один/счёт.txt", "первый"), try write("два/счёт.txt", "второй"),
                     try write("три/счёт (1).txt", "свой номер")]
        _ = try await transfer(items, to: full("куда"), move: false)
        XCTAssertEqual(contents(full("куда")),
                       ["счёт.txt": "первый", "счёт (2).txt": "второй", "счёт (1).txt": "свой номер"])
    }

    func test_двеОдноимённыеПапки_ОстаютсяДвумя() async throws {
        try write("один/Фото/а.txt", "первый")
        try write("два/Фото/а.txt", "второй")
        _ = try await transfer([try item("один/Фото"), try item("два/Фото")], to: full("куда"), move: true)
        XCTAssertEqual(contents(full("куда")), ["Фото/а.txt": "первый", "Фото (1)/а.txt": "второй"])
    }

    /// Первая папка объединяется с той, что уже лежит, — как всегда. Вторая к ним не примешивается.
    func test_двеОдноимённыеПапкиВСуществующую_ВтораяОтдельно() async throws {
        try write("куда/Фото/старое.txt", "старое")
        try write("один/Фото/а.txt", "первый")
        try write("два/Фото/а.txt", "второй")
        let asked = try await transfer([try item("один/Фото"), try item("два/Фото")],
                                       to: full("куда"), move: true)
        XCTAssertEqual(contents(full("куда")), ["Фото/старое.txt": "старое", "Фото/а.txt": "первый",
                                                "Фото (1)/а.txt": "второй"])
        XCTAssertEqual(asked, [])
    }

    /// Выделен и файл самой папки назначения, и одноимённый из подпапки: «Заменить» не вправе
    /// стереть то, что сам человек выделил.
    func test_одноимённыйСФайломСамойПапки_НичегоНеСтирается() async throws {
        let nested = try write("куда/вложенная/счёт.txt", "из подпапки")
        let own = try write("куда/счёт.txt", "свой")
        for move in [false, true] {
            _ = try await transfer([nested, own], to: full("куда"), move: move)
            let texts = contents(full("куда")).filter { !$0.key.contains("/") }.values
            XCTAssertTrue(texts.contains("свой"), "перенос: \(move)")
            XCTAssertTrue(texts.contains("из подпапки"), "перенос: \(move)")
        }
    }

    func test_возвратКладётКаждыйНаСвоёМесто() async throws {
        let items = [try write("один/счёт.txt", "первый"), try write("два/счёт.txt", "второй")]
        // Без своего получателя хода: операции очереди возврат не записывает.
        try await ops.moveItems(items, to: full("куда"), onConflict: { _ in .cancel })
        XCTAssertEqual(contents(full("куда")), ["счёт.txt": "первый", "счёт (1).txt": "второй"])

        try await UndoJournal.shared.undo { try await self.ops.performUndo(of: $0) }
        XCTAssertEqual(contents(full("один")), ["счёт.txt": "первый"])
        XCTAssertEqual(contents(full("два")), ["счёт.txt": "второй"])
        XCTAssertEqual(contents(full("куда")), [:])
    }

    // MARK: - Архивы

    /// «Каждый в свой архив»: архив второй папки не ложится поверх архива первой.
    func test_отдельныеАрхивыОдноимённых_ОбаЦелы() async throws {
        try write("один/Фото/а.txt", "первый")
        try write("два/Фото/б.txt", "второй")
        var asked: [String] = []
        try await ops.packItems([try item("один/Фото"), try item("два/Фото")], to: full("куда/Фото.zip"),
                                format: .zip, separateArchives: true,
                                onConflict: { asked.append($0); return .replace })
        XCTAssertEqual(asked, [])
        XCTAssertEqual(try entries("куда/Фото.zip"), ["Фото/а.txt"])
        XCTAssertEqual(try entries("куда/Фото (1).zip"), ["Фото/б.txt"])
    }

    private func entries(_ archive: String) throws -> [String] {
        try CoreBridgeService().listArchiveEntries(archivePath: full(archive))
            .filter { !$0.isDirectory }.map(\.path)
    }

    // MARK: - Другой диск

    func test_наДругойДискСЗаменитьВсе_ВсеЦелы() async throws {
        guard let volume = Self.volume else { throw XCTSkip("образ диска не подключился") }
        let target = volume.mountPoint + "/т-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
        try "старый".write(toFile: target + "/счёт.txt", atomically: true, encoding: .utf8)
        let items = [try write("один/счёт.txt", "первый"), try write("два/счёт.txt", "второй")]
        _ = try await transfer(items, to: target, move: true)
        XCTAssertEqual(contents(target), ["счёт.txt": "первый", "счёт (1).txt": "второй"])
    }

    // MARK: - Сервер

    /// Сервер в памяти: путь → содержимое. Папки — отдельным набором.
    private final class MemoryServer: RemoteFileSystemProtocol, @unchecked Sendable {
        var isConnected = true
        let protocolDisplayName = "ПАМЯТЬ"
        var files: [String: String]
        var folders: Set<String> = ["/"]
        /// Передачи этих файлов оборвутся на половине — по одному разу.
        var breaks: [String: Error] = [:]
        var supportsResume: Bool { true }
        /// Как сервер на Mac или Windows: «Отчёт» и «отчёт» — одно имя, и занятое не отдаётся.
        var ignoresCase = false

        init(_ files: [String: String] = [:]) {
            self.files = files
            for path in files.keys { addParents(of: path) }
        }

        private func addParents(of path: String) {
            var parent = (path as NSString).deletingLastPathComponent
            while parent != "/", !parent.isEmpty {
                folders.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }

        func connect() async throws {}
        func disconnect() {}

        func item(_ path: String) -> FileItem {
            let name = (path as NSString).lastPathComponent
            return FileItem(path: path, name: name, fileExtension: (name as NSString).pathExtension,
                            size: UInt64(files[path]?.utf8.count ?? 0), isDirectory: files[path] == nil,
                            isHidden: false, isSymlink: false, permissions: "-rw-r--r--",
                            dateModified: Date(timeIntervalSince1970: 1_766_000_000))
        }

        func listDirectory(at path: String) async throws -> [FileItem] {
            (Array(files.keys) + Array(folders)).sorted()
                .filter { $0 != "/" && ($0 as NSString).deletingLastPathComponent == path }
                .map(item)
        }
        func createDirectory(at path: String, name: String) async throws {
            folders.insert((path as NSString).appendingPathComponent(name))
        }
        func deleteItem(at path: String, isDirectory: Bool) async throws { files[path] = nil }
        func rename(at path: String, to newName: String) async throws {
            let parent = (path as NSString).deletingLastPathComponent
            try await moveItem(from: path, to: (parent as NSString).appendingPathComponent(newName))
        }
        func moveItem(from sourcePath: String, to destinationPath: String) async throws {
            if ignoresCase, files.keys.contains(where: {
                $0 != sourcePath && $0 != destinationPath && $0.lowercased() == destinationPath.lowercased()
            }) {
                throw NSError(domain: "MemoryServer", code: 17)
            }
            guard let text = files.removeValue(forKey: sourcePath) else {
                throw NSError(domain: "MemoryServer", code: 404)
            }
            files[destinationPath] = text
        }
        func download(remotePath: String, to localPath: String,
                      progress: @escaping (Int64, Int64) -> Bool) async throws {
            try await download(remotePath: remotePath, to: localPath, resumeFrom: 0, progress: progress)
        }
        func upload(localPath: String, to remotePath: String,
                    progress: @escaping (Int64, Int64) -> Bool) async throws {
            try await upload(localPath: localPath, to: remotePath, resumeFrom: 0, progress: progress)
        }

        /// Что лежит после передачи: начало, что уже было там, и остальное от своего файла.
        private func carried(_ whole: Data, onto old: Data, from offset: Int64, breaking path: String) -> (Data, Error?) {
            let failure = breaks.removeValue(forKey: path)
            let end = failure == nil ? whole.count : (whole.count + Int(offset)) / 2
            return (old.prefix(Int(offset)) + whole.prefix(end).dropFirst(Int(offset)), failure)
        }

        func download(remotePath: String, to localPath: String, resumeFrom: Int64,
                      progress: @escaping (Int64, Int64) -> Bool) async throws {
            guard let text = files[remotePath] else { throw NSError(domain: "MemoryServer", code: 404) }
            let url = URL(fileURLWithPath: localPath)
            let old = resumeFrom > 0 ? try Data(contentsOf: url) : Data()
            let (data, failure) = carried(Data(text.utf8), onto: old, from: resumeFrom, breaking: remotePath)
            try data.write(to: url)
            if let failure { throw failure }
        }
        func upload(localPath: String, to remotePath: String, resumeFrom: Int64,
                    progress: @escaping (Int64, Int64) -> Bool) async throws {
            let whole = try Data(contentsOf: URL(fileURLWithPath: localPath))
            let (data, failure) = carried(whole, onto: Data((files[remotePath] ?? "").utf8),
                                          from: resumeFrom, breaking: localPath)
            files[remotePath] = String(decoding: data, as: UTF8.self)
            if let failure { throw failure }
        }
    }

    private func session(_ server: MemoryServer, _ proto: RemoteProtocol = .sftp) -> RemoteSession {
        RemoteSession(connection: RemoteConnection(proto: proto, host: "х"), fileSystem: server)
    }

    /// Служба передачи, которая на вопрос о замене отвечает «Заменить все» и помнит, о чём спросили.
    private func service(asked: @escaping (String) -> Void = { _ in }) -> RemoteTransferService {
        RemoteTransferService(askConflict: { name, _ in
            asked(name)
            return DialogService.FileConflictResult(choice: .replace, applyToAll: true)
        }, drafts: drafts)
    }

    func test_отправкаОдноимённых_ОбаНаСервере() async throws {
        let server = MemoryServer(["/куда/счёт.txt": "старый"])
        let items = [try write("один/счёт.txt", "первый"), try write("два/счёт.txt", "второй")]
        var asked: [String] = []
        let done = expectation(description: "отправлено")
        service { asked.append($0) }.uploadItems(items, to: session(server), remoteDestination: "/куда",
                                                 reporter: SilentReporter(),
                                                 onCompletion: { done.fulfill() }, onFailure: { _ in })
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(server.files["/куда/счёт.txt"], "первый")
        XCTAssertEqual(Set(server.files.values), ["первый", "второй"])
        XCTAssertEqual(asked, ["счёт.txt"])
    }

    func test_отправкаОдноимённыхПапок_НеСмешиваются() async throws {
        let server = MemoryServer()
        try write("один/Фото/а.txt", "первый")
        try write("два/Фото/а.txt", "второй")
        let done = expectation(description: "отправлено")
        service().uploadItems([try item("один/Фото"), try item("два/Фото")], to: session(server),
                              remoteDestination: "/", reporter: SilentReporter(),
                              onCompletion: { done.fulfill() }, onFailure: { _ in })
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(server.files["/Фото/а.txt"], "первый")
        XCTAssertEqual(Set(server.files.values), ["первый", "второй"])
    }

    func test_скачиваниеОдноимённых_ОбаНаДиске() async throws {
        let server = MemoryServer(["/один/счёт.txt": "первый", "/два/счёт.txt": "второй",
                                   "/один/Фото/а.txt": "третий", "/два/Фото/а.txt": "четвёртый"])
        try write("куда/счёт.txt", "старый")
        var asked: [String] = []
        let done = expectation(description: "скачано")
        let items = ["/один/счёт.txt", "/два/счёт.txt", "/один/Фото", "/два/Фото"].map(server.item)
        service { asked.append($0) }.downloadItems(items, from: session(server), to: full("куда"),
                                                   reporter: SilentReporter(),
                                                   onCompletion: { done.fulfill() }, onFailure: { _ in })
        await fulfillment(of: [done], timeout: 10)
        let texts = contents(full("куда"))
        XCTAssertEqual(texts["счёт.txt"], "первый")
        XCTAssertEqual(texts["Фото/а.txt"], "третий")
        XCTAssertEqual(Set(texts.values), ["первый", "второй", "третий", "четвёртый"])
        XCTAssertEqual(asked, ["счёт.txt"])
    }

    func test_переносПоСерверуОдноимённых_ОбаЦелы() async throws {
        let server = MemoryServer(["/один/счёт.txt": "первый", "/два/счёт.txt": "второй",
                                   "/куда/счёт.txt": "старый"])
        let done = expectation(description: "перенесено")
        service().moveRemoteItems(["/один/счёт.txt", "/два/счёт.txt"].map(server.item),
                                  on: session(server), to: "/куда", reporter: SilentReporter()) {
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(server.files["/куда/счёт.txt"], "первый")
        XCTAssertEqual(Set(server.files.values), ["первый", "второй"])
    }

    func test_копияСОдногоСервераНаДругой_ОбаЦелы() async throws {
        let source = MemoryServer(["/один/счёт.txt": "первый", "/два/счёт.txt": "второй"])
        let target = MemoryServer()
        let done = expectation(description: "скопировано")
        service().copyRemoteItems(["/один/счёт.txt", "/два/счёт.txt"].map(source.item),
                                  from: session(source), to: session(target), remoteDest: "/",
                                  reporter: SilentReporter()) {
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(target.files["/счёт.txt"], "первый")
        XCTAssertEqual(Set(target.files.values), ["первый", "второй"])
    }

    // MARK: - «Продолжить» после обрыва

    private let broken = NSError(domain: "MemoryServer", code: 1)
    private let first = "1111111111", second = "22222222222222", third = "333333333333333333"

    /// Одна попытка передачи — как её делает очередь: память у всех попыток общая.
    private func attempt(_ choice: DialogService.FileConflictChoice, all: Bool = false,
                         _ start: (RemoteTransferService, @escaping () -> Void, @escaping (Error) -> Void) -> Void)
        async -> (asked: [String], failed: Bool) {
        var asked: [String] = [], failed = false
        let service = RemoteTransferService(askConflict: { name, _ in
            asked.append(name)
            return DialogService.FileConflictResult(choice: choice, applyToAll: all)
        }, drafts: drafts)
        let done = expectation(description: "попытка закончена")
        start(service, { done.fulfill() }, { _ in failed = true })
        await fulfillment(of: [done], timeout: 10)
        return (asked, failed)
    }

    private func download(_ paths: [String], from server: MemoryServer, memory: TransferMemory,
                          _ choice: DialogService.FileConflictChoice, all: Bool = false) async -> (asked: [String], failed: Bool) {
        await attempt(choice, all: all) { service, done, failed in
            service.downloadItems(paths.map(server.item), from: session(server), to: full("куда"),
                                  reporter: SilentReporter(), memory: memory, onCompletion: done, onFailure: failed)
        }
    }

    private func upload(_ items: [FileItem], to server: MemoryServer, _ proto: RemoteProtocol = .sftp,
                        memory: TransferMemory, _ choice: DialogService.FileConflictChoice,
                        all: Bool = false) async -> (asked: [String], failed: Bool) {
        await attempt(choice, all: all) { service, done, failed in
            service.uploadItems(items, to: session(server, proto), remoteDestination: "/куда",
                                reporter: SilentReporter(), memory: memory, onCompletion: done, onFailure: failed)
        }
    }

    /// Второй из трёх оборвался. Его черновик ждал под «(копия 2)» — а заново розданные имена
    /// отдавали это место первому, и он дописывался к чужому началу.
    func test_продолжениеСкачивания_КаждыйДокачиваетСвоё() async throws {
        let server = MemoryServer(["/один/a.txt": first, "/два/a.txt": second, "/три/a.txt": third])
        try write("куда/a.txt", "old")
        server.breaks["/два/a.txt"] = broken
        let memory = TransferMemory(), paths = ["/один/a.txt", "/два/a.txt", "/три/a.txt"]
        let one = await download(paths, from: server, memory: memory, .makeCopy)
        XCTAssertTrue(one.failed)
        let two = await download(paths, from: server, memory: memory, .makeCopy)
        XCTAssertFalse(two.failed)
        XCTAssertEqual(two.asked, [], "на всё уже ответили")
        XCTAssertEqual(contents(full("куда")), ["a.txt": "old", "a (копия).txt": first,
                                                "a (копия 2).txt": second, "a (копия 3).txt": third])
    }

    func test_продолжениеСкачивания_ПервыйНеСпрашиваетсяСнова() async throws {
        let server = MemoryServer(["/один/a.txt": first, "/два/a.txt": second,
                                   "/один/Фото/b.txt": first, "/два/Фото/b.txt": second])
        try write("куда/a.txt", "old")
        server.breaks = ["/два/a.txt": broken, "/два/Фото/b.txt": broken]
        let memory = TransferMemory(), paths = ["/один/a.txt", "/два/a.txt", "/один/Фото", "/два/Фото"]
        let one = await download(paths, from: server, memory: memory, .replace, all: true)
        XCTAssertEqual(one.asked, ["a.txt"])
        // Ответ «Пропустить»: спроси программа о своих же готовых файлах — перенос остался бы неполным.
        let two = await download(paths, from: server, memory: memory, .cancel)
        XCTAssertFalse(two.failed)
        XCTAssertEqual(two.asked, [])
        XCTAssertEqual(contents(full("куда")), ["a.txt": first, "a (копия).txt": second,
                                                "Фото/b.txt": first, "Фото (копия)/b.txt": second])
    }

    func test_продолжениеСкачивания_ПоявившеесяТамЧужоеНеСтирается() async throws {
        let server = MemoryServer(["/один/a.txt": first])
        server.breaks["/один/a.txt"] = broken
        let memory = TransferMemory()
        _ = await download(["/один/a.txt"], from: server, memory: memory, .replace)
        try write("куда/a.txt", "mine")
        let two = await download(["/один/a.txt"], from: server, memory: memory, .makeCopy)
        XCTAssertEqual(two.asked, ["a.txt"])
        XCTAssertEqual(contents(full("куда"))["a.txt"], "mine")
        XCTAssertEqual(contents(full("куда"))["a (копия).txt"], first)
    }

    /// «Показать подпапки»: выделены и папка, и файл из неё — один источник, два места.
    func test_скачиваниеПапкиИФайлаИзНеё_ОбаНаМесте() async throws {
        let server = MemoryServer(["/один/Фото/a.txt": first])
        let one = await download(["/один/Фото", "/один/Фото/a.txt"], from: server, memory: TransferMemory(), .replace)
        XCTAssertFalse(one.failed)
        XCTAssertEqual(contents(full("куда")), ["Фото/a.txt": first, "a.txt": first])
    }

    func test_продолжениеОтправки_КаждыйДосылаетСвоё() async throws {
        let server = MemoryServer(["/куда/a.txt": "old"])
        let items = [try write("один/a.txt", first), try write("два/a.txt", second), try write("три/a.txt", third)]
        server.breaks[items[1].path] = broken
        let memory = TransferMemory()
        let one = await upload(items, to: server, memory: memory, .makeCopy)
        XCTAssertTrue(one.failed)
        let two = await upload(items, to: server, memory: memory, .makeCopy)
        XCTAssertFalse(two.failed)
        XCTAssertEqual(two.asked, [])
        XCTAssertEqual(server.files, ["/куда/a.txt": "old", "/куда/a (копия).txt": first,
                                      "/куда/a (копия 2).txt": second, "/куда/a (копия 3).txt": third])
    }

    func test_продолжениеОтправки_СогласиеНаЗаменуПомнится() async throws {
        let server = MemoryServer(["/куда/a.txt": "old", "/куда/Фото/b.txt": "old"])
        try write("один/a.txt", first)
        try write("один/Фото/b.txt", second)
        let items = [try item("один/a.txt"), try item("один/Фото")]
        server.breaks = [full("один/a.txt"): broken, full("один/Фото/b.txt"): broken]
        let memory = TransferMemory()
        let one = await upload(items, to: server, memory: memory, .replace, all: true)
        XCTAssertTrue(one.failed)
        XCTAssertEqual(server.files["/куда/a.txt"], "old")
        let two = await upload(items, to: server, memory: memory, .cancel)
        XCTAssertEqual(two.asked, [])
        XCTAssertEqual(server.files, ["/куда/a.txt": first, "/куда/Фото/b.txt": second])
    }

    /// Первый оборвался, и его начало осталось во временной папке под общим именем.
    func test_копияМеждуСерверами_НачалоПервогоНеДостаётсяВторому() async throws {
        let source = MemoryServer(["/один/a.txt": first, "/два/a.txt": second])
        source.breaks["/один/a.txt"] = RemoteFileSystemError.transferCancelled
        let target = MemoryServer()
        let done = expectation(description: "скопировано")
        service().copyRemoteItems(["/один/a.txt", "/два/a.txt"].map(source.item),
                                  from: session(source), to: session(target), remoteDest: "/",
                                  reporter: SilentReporter()) { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(Array(target.files.values), [second])
    }

    // MARK: - Черновик и настоящий файл с его именем

    /// В папке лежит недокачанное браузером: «видео.mp4» и «видео.mp4.part». Черновик передачи
    /// первого назывался так же, как второй, — и один принимался за начало другого.
    func test_отправкаФайлаИЕгоТёзкиЧерновика_ОбаЦелы() async throws {
        let whole = "настоящее видео, оно длиннее обломка", stump = "обломок"
        for (number, order) in [["видео.mp4.part", "видео.mp4"], ["видео.mp4", "видео.mp4.part"]].enumerated() {
            let server = MemoryServer()
            let items = try order.map { try write("раз\(number)/\($0)", $0.hasSuffix(".part") ? stump : whole) }
            let result = await upload(items, to: server, memory: TransferMemory(), .replace)
            XCTAssertFalse(result.failed)
            XCTAssertEqual(server.files, ["/куда/видео.mp4": whole, "/куда/видео.mp4.part": stump], "\(order)")
        }
        // И папкой: порядок в ней выбирает диск.
        let server = MemoryServer()
        try write("папка/видео.mp4", stump)
        try write("папка/видео.mp4.part", whole)
        let result = await upload([try item("папка")], to: server, memory: TransferMemory(), .replace)
        XCTAssertFalse(result.failed)
        XCTAssertEqual(server.files, ["/куда/папка/видео.mp4": stump, "/куда/папка/видео.mp4.part": whole])
    }

    func test_скачиваниеФайлаИЕгоТёзкиЧерновика_ОбаЦелы() async throws {
        let whole = "настоящее видео, оно длиннее обломка", stump = "обломок"
        for order in [["/откуда/видео.mp4.part", "/откуда/видео.mp4"], ["/откуда/видео.mp4", "/откуда/видео.mp4.part"]] {
            let server = MemoryServer(["/откуда/видео.mp4": whole, "/откуда/видео.mp4.part": stump])
            try? FileManager.default.removeItem(atPath: full("куда"))
            try makeFolder("куда")
            let result = await download(order, from: server, memory: TransferMemory(), .replace)
            XCTAssertFalse(result.failed)
            XCTAssertEqual(contents(full("куда")), ["видео.mp4": whole, "видео.mp4.part": stump], "\(order)")
        }
        // И папкой.
        let server = MemoryServer(["/откуда/видео.mp4": stump, "/откуда/видео.mp4.part": whole])
        try? FileManager.default.removeItem(atPath: full("куда"))
        try makeFolder("куда")
        let result = await download(["/откуда"], from: server, memory: TransferMemory(), .replace)
        XCTAssertFalse(result.failed)
        XCTAssertEqual(contents(full("куда")), ["откуда/видео.mp4": stump, "откуда/видео.mp4.part": whole])
    }

    /// Оборвалось и продолжено: черновик выбирается по составу передачи, поэтому тот же.
    func test_продолжениеРядомСТёзкойЧерновика_ДосылаетСвоё() async throws {
        let server = MemoryServer()
        let items = [try write("один/видео.mp4.part", second), try write("один/видео.mp4", first)]
        server.breaks[items[1].path] = broken
        let memory = TransferMemory()
        let one = await upload(items, to: server, memory: memory, .replace)
        XCTAssertTrue(one.failed)
        XCTAssertEqual(server.files["/куда/видео.mp4.part"], second, "настоящий файл на месте и цел")
        let two = await upload(items, to: server, memory: memory, .replace)
        XCTAssertFalse(two.failed)
        XCTAssertEqual(server.files, ["/куда/видео.mp4": first, "/куда/видео.mp4.part": second])
    }

    /// О замене спросили по имени без различия регистра — и заменить надо то, что там лежит:
    /// сервер на Mac или Windows занятое имя не отдаёт, и «Заменить» не кончалось никогда.
    func test_заменаПриДругомРегистреБуквНаСервере() async throws {
        let server = MemoryServer(["/куда/Отчёт.TXT": "старый"])
        server.ignoresCase = true
        let result = await upload([try write("один/отчёт.txt", "новый")], to: server, memory: TransferMemory(), .replace)
        XCTAssertEqual(result.asked, ["отчёт.txt"])
        XCTAssertFalse(result.failed)
        XCTAssertEqual(server.files, ["/куда/отчёт.txt": "новый"])
    }

    // MARK: - Какое имя считается занятым

    func test_номерОбходитЧужойЧерновик() async throws {
        let server = MemoryServer(["/один/a.txt": second, "/куда/a.txt": "old", "/куда/a (копия).txt.part": "alien"])
        try write("куда/a.txt", "old")
        try write("куда/a (копия).txt.part", "alien")
        _ = await download(["/один/a.txt"], from: server, memory: TransferMemory(), .makeCopy)
        XCTAssertEqual(contents(full("куда")), ["a.txt": "old", "a (копия).txt.part": "alien", "a (копия 2).txt": second])
        _ = await upload([try write("один/a.txt", first)], to: server, memory: TransferMemory(), .makeCopy)
        XCTAssertEqual(server.files["/куда/a (копия).txt.part"], "alien")
        XCTAssertEqual(server.files["/куда/a (копия 2).txt"], first)
    }

    /// SFTP бывает и на Mac, и на Windows: там «A» и «a» — один файл. Точно различает только S3.
    func test_регистрБуквНаСервере() async throws {
        let mine = try write("один/a.txt", first)
        let server = MemoryServer(["/куда/A.txt": "old", "/куда/A (копия).txt": "old too"])
        let one = await upload([mine], to: server, memory: TransferMemory(), .makeCopy)
        XCTAssertEqual(one.asked, ["a.txt"])
        XCTAssertEqual(server.files["/куда/a (копия 2).txt"], first)

        let bucket = MemoryServer(["/куда/A.txt": "old"])
        let two = await upload([mine], to: bucket, .s3, memory: TransferMemory(), .makeCopy)
        XCTAssertEqual(two.asked, [])
        XCTAssertEqual(bucket.files["/куда/a.txt"], first)
    }

    func test_сравнениеИмёнКакУДиска() {
        let names = ClaimedNames(caseSensitive: false)
        names.claim("/куда/Straße.txt")
        XCTAssertTrue(names.isClaimed("/куда/STRASSE.txt"))
        names.claim("/куда/сч\u{0451}т.txt")
        XCTAssertTrue(names.isClaimed("/куда/СЧ\u{0415}\u{0308}Т.txt"))
    }

    /// Тысяча «index.html» из разных папок: номера не перебираются каждый раз с единицы.
    func test_номераРаздаютсяБезПеребора() {
        let names = ClaimedNames(caseSensitive: false)
        var onDisk = 0
        for _ in 0..<1000 {
            names.claim(names.numbered("/куда/index.html", isTaken: { _ in onDisk += 1; return false },
                                       candidate: { "/куда/index (\($0)).html" }))
        }
        XCTAssertEqual(onDisk, 1000)
        XCTAssertTrue(names.isClaimed("/куда/index (1000).html"))
    }

    /// У папки «расширение» — часть имени. Кроме пакетов: «Заметки.rtfd» остаётся заметками.
    func test_номерУПапкиВКонцеИмени() async throws {
        for folder in ["lib-3.6.0", "Заметки.rtfd"] {
            try write("один/\(folder)/a.txt", "первый")
            try write("два/\(folder)/a.txt", "второй")
        }
        let items = try ["один/lib-3.6.0", "два/lib-3.6.0", "один/Заметки.rtfd", "два/Заметки.rtfd"].map(item)
        _ = try await transfer(items, to: full("куда"), move: false)
        XCTAssertEqual(contents(full("куда")), ["lib-3.6.0/a.txt": "первый", "lib-3.6.0 (1)/a.txt": "второй",
                                                "Заметки.rtfd/a.txt": "первый", "Заметки (1).rtfd/a.txt": "второй"])
    }

    func test_номерПередДвойнымРасширением() throws {
        try write("куда/Фото.tar.gz", "архив")
        XCTAssertEqual(ops.uniqueCopyPathForDestination(full("куда/Фото.tar.gz")), full("куда/Фото (1).tar.gz"))
        XCTAssertEqual(DialogService.generateCopyName(for: "Фото.tar.gz", in: full("куда")), "Фото (копия).tar.gz")
        XCTAssertEqual(ops.uniqueCopyPathForDestination(full("куда/.tar.gz")), full("куда/.tar (1).gz"))
    }

    /// Ссылка в никуда тоже держит имя: записать под ним нельзя.
    func test_имяДляКопии_ОбходитСсылкуВНикуда() throws {
        try FileManager.default.createSymbolicLink(atPath: tmp + "/" + DialogService.copyName(for: "a.txt", number: 1),
                                                   withDestinationPath: "/нет такого")
        XCTAssertEqual(DialogService.generateCopyName(for: "a.txt", in: tmp), DialogService.copyName(for: "a.txt", number: 2))
    }
}

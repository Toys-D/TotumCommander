import XCTest
@testable import TotumComXLApp

/// Передачи с сервера и на сервер, в которых файл мог пропасть: «Заменить» на занятом имени,
/// обрезанный или склеенный из двух кусков файл, перенос, стирающий на сервере лишнее.
@MainActor
final class RemoteTransferSafetyTests: XCTestCase {

    private var tmp: String!
    private var drafts: TransferDrafts!
    private var asked: [(name: String, canReplace: Bool)] = []
    private var told: [String] = []

    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "fcxl-remote-safety-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: full("куда"), withIntermediateDirectories: true)
        drafts = TransferDrafts(defaults: nil)
        asked = []
        told = []
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: tmp)
    }

    // MARK: - Сервер

    /// Сервер в памяти. Удаляет, как WebDAV и SMB: попросили убрать «файл», а под именем папка —
    /// сносит её целиком. Переименовывает, как они же: занятое имя не отдаёт.
    /// Работает на главном потоке: две передачи сразу правили бы один словарь.
    private final class Server: RemoteFileSystemProtocol, @unchecked Sendable {
        struct File { var text: String; var date = Date(timeIntervalSince1970: 1_766_000_000) }

        var isConnected = true
        let protocolDisplayName = "ПАМЯТЬ"
        var files: [String: File]
        var folders: Set<String> = ["/"]
        var supportsResume = true
        var deletesTreesItself = false
        /// Передать не больше стольких байт и сказать «готово»: на диске кончилось место.
        var cutsAt: Int?
        /// Оборвать передачу этих файлов на стольких байтах — по разу.
        var breaks: [String: Int] = [:]
        /// Вызывается посреди скачивания: что успело случиться на сервере и вокруг.
        var meanwhile: (@MainActor (String) async -> Void)?
        private(set) var deleted: [String] = []

        init(_ texts: [String: String] = [:]) {
            files = texts.mapValues { File(text: $0) }
            for path in texts.keys { addParents(of: path) }
        }

        var texts: [String: String] { files.mapValues(\.text) }

        func put(_ path: String, _ text: String, age: TimeInterval = 0) {
            files[path] = File(text: text, date: Date(timeIntervalSince1970: 1_766_000_000 + age))
            addParents(of: path)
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
            let name = (path as NSString).lastPathComponent, file = files[path]
            return FileItem(path: path, name: name, fileExtension: (name as NSString).pathExtension,
                            size: UInt64(file?.text.utf8.count ?? 0), isDirectory: file == nil,
                            isHidden: false, isSymlink: false, permissions: "-rw-r--r--",
                            dateModified: file?.date ?? .distantPast)
        }

        @MainActor func listDirectory(at path: String) async throws -> [FileItem] {
            guard folders.contains(path) else { throw RemoteFileSystemError.pathNotFound(path) }
            return (Array(files.keys) + Array(folders)).sorted()
                .filter { $0 != "/" && ($0 as NSString).deletingLastPathComponent == path }
                .map(item)
        }
        @MainActor func createDirectory(at path: String, name: String) async throws {
            let folder = (path as NSString).appendingPathComponent(name)
            guard !isTaken(folder) else { throw NSError(domain: "Server", code: 405) }
            folders.insert(folder)
        }
        @MainActor func deleteItem(at path: String, isDirectory: Bool) async throws {
            guard isTaken(path) else { throw RemoteFileSystemError.pathNotFound(path) }
            deleted.append(path)
            files = files.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
            folders = folders.filter { $0 != path && !$0.hasPrefix(path + "/") }
        }
        @MainActor func rename(at path: String, to newName: String) async throws {
            let parent = (path as NSString).deletingLastPathComponent
            try await moveItem(from: path, to: (parent as NSString).appendingPathComponent(newName))
        }
        @MainActor func moveItem(from source: String, to target: String) async throws {
            guard isTaken(source) else { throw RemoteFileSystemError.pathNotFound(source) }
            guard !isTaken(target) else { throw NSError(domain: "Server", code: 412) }
            func moved(_ path: String) -> String {
                path == source || path.hasPrefix(source + "/") ? target + path.dropFirst(source.count) : path
            }
            files = Dictionary(uniqueKeysWithValues: files.map { (moved($0.key), $0.value) })
            folders = Set(folders.map(moved))
        }
        private func isTaken(_ path: String) -> Bool { files[path] != nil || folders.contains(path) }

        @MainActor func download(remotePath: String, to localPath: String,
                      progress: @escaping (Int64, Int64) -> Bool) async throws {
            try await download(remotePath: remotePath, to: localPath, resumeFrom: 0, progress: progress)
        }
        @MainActor func upload(localPath: String, to remotePath: String,
                    progress: @escaping (Int64, Int64) -> Bool) async throws {
            try await upload(localPath: localPath, to: remotePath, resumeFrom: 0, progress: progress)
        }

        @MainActor func download(remotePath: String, to localPath: String, resumeFrom: Int64,
                      progress: @escaping (Int64, Int64) -> Bool) async throws {
            guard let text = files[remotePath]?.text else { throw RemoteFileSystemError.pathNotFound(remotePath) }
            let whole = Data(text.utf8), url = URL(fileURLWithPath: localPath)
            if resumeFrom == 0 { FileManager.default.createFile(atPath: localPath, contents: nil) }
            let end = min(breaks[remotePath] ?? whole.count, cutsAt ?? whole.count)
            let half = max(Int(resumeFrom), (Int(resumeFrom) + end) / 2)
            // Двумя порциями, с остановкой между ними: вторая передача успевает вклиниться.
            for range in [Int(resumeFrom)..<half, half..<max(half, end)] {
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                try handle.write(contentsOf: whole.subdata(in: range))
                try handle.close()
                if range.lowerBound != half || range.upperBound == half { await meanwhile?(remotePath) }
            }
            if breaks.removeValue(forKey: remotePath) != nil { throw NSError(domain: "Server", code: 1) }
        }
        @MainActor func upload(localPath: String, to remotePath: String, resumeFrom: Int64,
                    progress: @escaping (Int64, Int64) -> Bool) async throws {
            let whole = try Data(contentsOf: URL(fileURLWithPath: localPath))
            let old = Data((files[remotePath]?.text ?? "").utf8).prefix(Int(resumeFrom))
            let end = breaks[localPath] ?? whole.count
            files[remotePath] = File(text: String(decoding: old + whole.prefix(end).dropFirst(Int(resumeFrom)), as: UTF8.self))
            await meanwhile?(remotePath)
            if breaks.removeValue(forKey: localPath) != nil { throw NSError(domain: "Server", code: 1) }
        }
    }

    private final class SilentReporter: OperationProgressReporter, @unchecked Sendable {
        nonisolated var isCancelled: Bool { false }
        nonisolated var isPaused: Bool { false }
        nonisolated var isSentToQueue: Bool { false }
        nonisolated var announcesCompletion: Bool { false }
        func update(currentFile: String, progress: Double, bytesDone: Int64,
                    bytesTotal: Int64, filesDone: Int, filesTotal: Int) {}
        func close() {}
    }

    // MARK: - Помощники

    private func full(_ relative: String) -> String { tmp + "/" + relative }

    @discardableResult
    private func write(_ relative: String, _ text: String) throws -> FileItem {
        let path = full(relative)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return try XCTUnwrap(FileItem.fromPath(path))
    }

    private func contents(_ folder: String) -> [String: String] {
        var result: [String: String] = [:]
        let walker = FileManager.default.enumerator(atPath: folder)
        while let name = walker?.nextObject() as? String {
            guard let text = try? String(contentsOfFile: folder + "/" + name, encoding: .utf8) else { continue }
            result[name] = text
        }
        return result
    }

    private func session(_ server: Server, _ proto: RemoteProtocol = .sftp) -> RemoteSession {
        RemoteSession(connection: RemoteConnection(proto: proto, host: "х"), fileSystem: server)
    }

    /// «Заменить», где это предложено; где нельзя — «Оставить оба».
    private func service(_ choice: DialogService.FileConflictChoice = .replace, all: Bool = false) -> RemoteTransferService {
        RemoteTransferService(askConflict: { [unowned self] name, canReplace in
            asked.append((name, canReplace))
            return DialogService.FileConflictResult(
                choice: choice == .replace && !canReplace ? .makeCopy : choice, applyToAll: all)
        }, tell: { [unowned self] _, message in told.append(message) }, drafts: drafts)
    }

    private struct Outcome { var succeeded = false, failure: Error? }

    private func download(_ paths: [String], from server: Server, with service: RemoteTransferService? = nil,
                          memory: TransferMemory? = nil) async -> Outcome {
        await download(paths.map(server.item), from: server, with: service, memory: memory)
    }

    private func download(_ items: [FileItem], from server: Server, with service: RemoteTransferService? = nil,
                          memory: TransferMemory? = nil) async -> Outcome {
        var outcome = Outcome()
        let done = expectation(description: "скачано")
        (service ?? self.service()).downloadItems(
            items, from: session(server), to: full("куда"), reporter: SilentReporter(), memory: memory,
            onCompletion: { done.fulfill() }, onSuccess: { outcome.succeeded = true }, onFailure: { outcome.failure = $0 })
        await fulfillment(of: [done], timeout: 10)
        return outcome
    }

    private func upload(_ items: [FileItem], to server: Server, with service: RemoteTransferService? = nil,
                        memory: TransferMemory? = nil) async -> Outcome {
        var outcome = Outcome()
        let done = expectation(description: "отправлено")
        (service ?? self.service()).uploadItems(
            items, to: session(server), remoteDestination: "/куда", reporter: SilentReporter(), memory: memory,
            onCompletion: { done.fulfill() }, onSuccess: { outcome.succeeded = true }, onFailure: { outcome.failure = $0 })
        await fulfillment(of: [done], timeout: 10)
        return outcome
    }

    private func move(_ paths: [String], on server: Server, with service: RemoteTransferService? = nil) async {
        let done = expectation(description: "перенесено")
        (service ?? self.service()).moveRemoteItems(paths.map(server.item), on: session(server), to: "/куда",
                                                    reporter: SilentReporter()) { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
    }

    // MARK: - Под именем файла лежит папка, и наоборот

    /// Скачивают файл «план», а на диске папка «план» с содержимым: заменить её файлом нельзя.
    func test_скачивание_ФайлНеЗаменяетПапку() async throws {
        let server = Server(["/откуда/план": "файл"])
        try write("куда/план/важное.txt", "годы работы")
        let outcome = await download(["/откуда/план"], from: server)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(asked.map(\.canReplace), [false])
        XCTAssertEqual(contents(full("куда")), ["план/важное.txt": "годы работы", "план (копия)": "файл"])
    }

    /// «Заменить все», сказанное о файлах, папок не касается.
    func test_скачивание_ЗаменитьВсеНеТрогаетПапку() async throws {
        let server = Server(["/откуда/а.txt": "новый", "/откуда/план": "файл"])
        try write("куда/а.txt", "старый")
        try write("куда/план/важное.txt", "годы работы")
        _ = await download(["/откуда/а.txt", "/откуда/план"], from: server, with: service(all: true))
        XCTAssertEqual(contents(full("куда")),
                       ["а.txt": "новый", "план/важное.txt": "годы работы", "план (копия)": "файл"])
    }

    func test_скачивание_ПапкаНеЛомаетсяОФайл() async throws {
        let server = Server(["/откуда/план/а.txt": "из папки"])
        try write("куда/план", "файл")
        let outcome = await download(["/откуда/план"], from: server)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(asked.map(\.canReplace), [false])
        XCTAssertEqual(contents(full("куда")), ["план": "файл", "план (копия)/а.txt": "из папки"])
    }

    func test_отправка_ФайлНеЗаменяетПапку() async throws {
        let server = Server(["/куда/план/важное.txt": "годы работы"])
        let outcome = await upload([try write("один/план", "файл")], to: server)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(asked.map(\.canReplace), [false])
        XCTAssertEqual(server.texts, ["/куда/план/важное.txt": "годы работы", "/куда/план (копия)": "файл"])
    }

    func test_отправка_ПапкаНеЗаменяетФайл() async throws {
        let server = Server(["/куда/план": "файл"])
        try write("один/план/а.txt", "из папки")
        let outcome = await upload([try XCTUnwrap(FileItem.fromPath(full("один/план")))], to: server)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(asked.map(\.canReplace), [false])
        XCTAssertEqual(server.texts, ["/куда/план": "файл", "/куда/план (копия)/а.txt": "из папки"])
    }

    /// «Фото» на «Фото» по серверу: «Заменить» стирало всю прежнюю папку.
    func test_переносПоСерверу_ПапкиСливаются() async {
        let server = Server(["/откуда/Фото/новое.jpg": "1", "/откуда/Фото/общее.jpg": "2", "/откуда/Фото/лето/а.jpg": "3",
                             "/куда/Фото/старое.jpg": "4", "/куда/Фото/общее.jpg": "5", "/куда/Фото/лето/б.jpg": "6"])
        await move(["/откуда/Фото"], on: server)
        XCTAssertEqual(server.texts, ["/куда/Фото/новое.jpg": "1", "/куда/Фото/общее.jpg": "2", "/куда/Фото/лето/а.jpg": "3",
                                      "/куда/Фото/старое.jpg": "4", "/куда/Фото/лето/б.jpg": "6"])
        XCTAssertEqual(asked.map(\.name), ["общее.jpg"], "о папке не спрашивают, о совпавшем файле — да")
        XCTAssertFalse(server.folders.contains("/откуда/Фото"), "опустевшая папка убрана")
    }

    func test_переносПоСерверу_ПропущенноеОстаётсяНаМесте() async {
        let server = Server(["/откуда/Фото/новое.jpg": "1", "/откуда/Фото/общее.jpg": "2", "/куда/Фото/общее.jpg": "5"])
        await move(["/откуда/Фото"], on: server, with: service(.cancel))
        XCTAssertEqual(server.texts, ["/куда/Фото/новое.jpg": "1", "/откуда/Фото/общее.jpg": "2", "/куда/Фото/общее.jpg": "5"])
    }

    func test_переносПоСерверу_ФайлНеЗаменяетПапку() async {
        let server = Server(["/откуда/план": "файл", "/куда/план/важное.txt": "годы работы"])
        await move(["/откуда/план"], on: server)
        XCTAssertEqual(asked.map(\.canReplace), [false])
        XCTAssertEqual(server.texts, ["/куда/план (копия)": "файл", "/куда/план/важное.txt": "годы работы"])
    }

    // MARK: - Файл пришёл не целиком

    /// Диск полон: пришло меньше, чем обещано, а передача сказала «готово».
    func test_обрезанныйФайл_НеВыдаётсяЗаЦелый() async {
        let server = Server(["/откуда/видео.mp4": "0123456789"])
        server.cutsAt = 6
        let outcome = await download(["/откуда/видео.mp4"], from: server)
        XCTAssertNotNil(outcome.failure)
        XCTAssertFalse(outcome.succeeded, "иначе перенос удалит оригинал")
        XCTAssertNil(contents(full("куда"))["видео.mp4"])
    }

    /// Панель помнит прежний размер, файл на сервере с тех пор стал короче, — это не обрыв.
    func test_файлСталКорочеНаСервере_Скачивается() async {
        let server = Server(["/откуда/а.txt": "0123456789"])
        let stale = server.item("/откуда/а.txt")
        server.put("/откуда/а.txt", "01234", age: 60)
        let outcome = await download([stale], from: server)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(contents(full("куда")), ["а.txt": "01234"])
    }

    // MARK: - Чужой недокачанный кусок

    /// Собственный файл человека «имя.part»: его не дописывают и не стирают.
    func test_скачивание_ЧужойКусокНеТрогают() async throws {
        let server = Server(["/откуда/а.bin": String(repeating: "н", count: 50)])
        for alien in [String(repeating: "x", count: 40), String(repeating: "x", count: 100)] {
            try? FileManager.default.removeItem(atPath: full("куда/а.bin"))
            try write("куда/а.bin.part", alien)
            let outcome = await download(["/откуда/а.bin"], from: server)
            XCTAssertNil(outcome.failure)
            XCTAssertEqual(contents(full("куда")), ["а.bin": String(repeating: "н", count: 50), "а.bin.part": alien])
        }
    }

    /// Отменили на середине, файл на сервере заменили, скачивают снова — со старым списком в панели.
    func test_скачивание_КусокПрежнейВерсииНеПродолжают() async {
        let server = Server(["/откуда/а.bin": "1111111111"])
        let stale = server.item("/откуда/а.bin")
        server.breaks["/откуда/а.bin"] = 4
        let one = await download([stale], from: server)
        XCTAssertNotNil(one.failure)
        XCTAssertEqual(contents(full("куда")), ["а.bin.part": "1111"])
        server.put("/откуда/а.bin", "222222222222", age: 60)
        let two = await download([stale], from: server)
        XCTAssertNil(two.failure)
        XCTAssertEqual(contents(full("куда")), ["а.bin": "222222222222"])
    }

    /// Тот же файл, та же версия — кусок продолжают, а не качают заново.
    func test_скачивание_СвойКусокПродолжают() async throws {
        let server = Server(["/откуда/а.bin": "1234567890"])
        server.breaks["/откуда/а.bin"] = 4
        _ = await download(["/откуда/а.bin"], from: server)
        try "abcd".write(toFile: full("куда/а.bin.part"), atomically: false, encoding: .utf8)   // видно, что начало прежнее
        let two = await download(["/откуда/а.bin"], from: server)
        XCTAssertNil(two.failure)
        XCTAssertEqual(contents(full("куда")), ["а.bin": "abcd567890"])
    }

    /// Кусок остался от одноимённого файла из другой папки сервера.
    func test_скачивание_КусокДругогоФайлаНеПродолжают() async {
        let server = Server(["/2023/а.bin": "1111111111", "/2024/а.bin": "2222222222"])
        server.breaks["/2023/а.bin"] = 4
        _ = await download(["/2023/а.bin"], from: server)
        let two = await download(["/2024/а.bin"], from: server)
        XCTAssertNil(two.failure)
        XCTAssertEqual(contents(full("куда"))["а.bin"], "2222222222")
    }

    func test_отправка_КусокПрежнейВерсииНеПродолжают() async throws {
        let server = Server(["/куда/прочее": "-"])
        let old = try write("один/а.bin", "1111111111")
        server.breaks[old.path] = 4
        let one = await upload([old], to: server)
        XCTAssertNotNil(one.failure)
        XCTAssertEqual(server.texts["/куда/а.bin.part"], "1111")
        try write("один/а.bin", "222222222222")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: old.path)
        let two = await upload([try XCTUnwrap(FileItem.fromPath(old.path))], to: server)
        XCTAssertNil(two.failure)
        XCTAssertEqual(server.texts, ["/куда/прочее": "-", "/куда/а.bin": "222222222222"])
    }

    func test_отправка_ЧужойКусокНеТрогают() async throws {
        let server = Server(["/куда/а.bin.part": "xxxx"])
        let outcome = await upload([try write("один/а.bin", "1111111111")], to: server)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(server.texts, ["/куда/а.bin.part": "xxxx", "/куда/а.bin": "1111111111"])
    }

    // MARK: - Две передачи сразу

    /// Из «2023» и «2024» одновременно едет по «IMG.MOV» в одну папку.
    func test_двеПередачиСразу_КаждыйФайлЦел() async {
        let first = String(repeating: "1", count: 64), second = String(repeating: "2", count: 80)
        let server = Server(["/2023/IMG.MOV": first, "/2024/IMG.MOV": second])
        server.meanwhile = { _ in try? await Task.sleep(nanoseconds: 30_000_000) }
        async let one = download(["/2023/IMG.MOV"], from: server)
        async let two = download(["/2024/IMG.MOV"], from: server)
        let outcomes = await [one, two]
        XCTAssertTrue(outcomes.allSatisfy { $0.failure == nil && $0.succeeded })
        XCTAssertEqual(contents(full("куда")).values.sorted(), [first, second])
    }

    func test_двеОтправкиСразу_КаждыйФайлЦел() async throws {
        let server = Server(["/куда/прочее": "-"])
        server.meanwhile = { _ in try? await Task.sleep(nanoseconds: 30_000_000) }
        let items = [try write("2023/IMG.MOV", "1111111111"), try write("2024/IMG.MOV", "22222222222222")]
        async let one = upload([items[0]], to: server)
        async let two = upload([items[1]], to: server)
        let outcomes = await [one, two]
        XCTAssertTrue(outcomes.allSatisfy { $0.failure == nil && $0.succeeded })
        XCTAssertEqual(server.texts.values.sorted(), ["-", "1111111111", "22222222222222"])
    }

    /// Имя было свободно, а пока файл ехал, под ним появился чужой: о замене не спрашивали.
    func test_имяЗанялиЗаВремяПередачи_ЧужойЦел() async throws {
        let server = Server(["/откуда/а.txt": "с сервера"])
        server.meanwhile = { [unowned self] _ in _ = try? write("куда/а.txt", "только что сохранён") }
        let outcome = await download(["/откуда/а.txt"], from: server)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(contents(full("куда")), ["а.txt": "только что сохранён", "а (копия).txt": "с сервера"])

        let target = Server(["/куда/прочее": "-"])
        target.meanwhile = { _ in target.put("/куда/б.txt", "положил коллега") }
        let sent = await upload([try write("один/б.txt", "мой")], to: target)
        XCTAssertNil(sent.failure)
        XCTAssertEqual(target.texts, ["/куда/прочее": "-", "/куда/б.txt": "положил коллега", "/куда/б (копия).txt": "мой"])
    }

    // MARK: - Перенос с сервера удаляет только скачанное

    private func deleteArrived(_ items: [FileItem], from server: Server, memory: TransferMemory) async {
        let done = expectation(description: "удалено")
        service().deleteRemoteItems(items, from: session(server), only: memory.arrived) { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
    }

    func test_перенос_ПоявившеесяЗаЭтоВремяОстаётся() async {
        for wholeTrees in [false, true] {
            let server = Server(["/Сканы/1.pdf": "1", "/Сканы/2.pdf": "2", "/Сканы/май/3.pdf": "3"])
            server.deletesTreesItself = wholeTrees
            server.meanwhile = { _ in
                server.put("/Сканы/новый.pdf", "4")
                server.put("/Сканы/2.pdf", "2, дописан", age: 60)
            }
            let memory = TransferMemory(), folder = server.item("/Сканы")
            let outcome = await download([folder], from: server, memory: memory)
            XCTAssertTrue(outcome.succeeded)
            await deleteArrived([folder], from: server, memory: memory)
            XCTAssertEqual(server.texts, ["/Сканы/новый.pdf": "4", "/Сканы/2.pdf": "2, дописан"], "целиком: \(wholeTrees)")
            XCTAssertFalse(server.folders.contains("/Сканы/май"), "пустая папка убрана")
            XCTAssertEqual(told.count, 1, "сказано, что осталось")
            told = []
            try? FileManager.default.removeItem(atPath: full("куда/Сканы"))
        }
    }

    func test_перенос_СкачанноеУбираетсяВместеСПапкой() async {
        let server = Server(["/Сканы/1.pdf": "1", "/Сканы/май/3.pdf": "3", "/один.txt": "5"])
        let memory = TransferMemory(), items = [server.item("/Сканы"), server.item("/один.txt")]
        _ = await download(items, from: server, memory: memory)
        await deleteArrived(items, from: server, memory: memory)
        XCTAssertEqual(server.texts, [:])
        XCTAssertEqual(server.folders, ["/"])
        XCTAssertEqual(told, [])
    }
}

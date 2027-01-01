import XCTest
@testable import TotumComXLApp

/// Что панель делает, когда связь с хранилищем оборвалась.
///
/// Настоящий случай: программа перезапустилась, помощник ушёл вместе с ней, а вкладка с
/// облаком осталась. Список не загрузился — и человек увидел пустую панель без единого
/// слова о том, куда делись его файлы.
@MainActor
final class RemoteReconnectTests: XCTestCase {

    /// Хранилище, которое сперва «не подключено», а после подключения показывает файлы.
    private final class FlakyFileSystem: RemoteFileSystemProtocol, @unchecked Sendable {
        var isConnected = false
        let protocolDisplayName = "ПРОБА"
        var connectCount = 0
        var listCount = 0
        /// Сколько раз подключение обязано провалиться, прежде чем начнёт удаваться.
        var refuseConnects = 0
        /// Чем подключение отвечает всегда, если задано: не «сервер молчит», а отказ по делу.
        var connectError: Error?

        func connect() async throws {
            connectCount += 1
            if let connectError { throw connectError }
            if refuseConnects > 0 {
                refuseConnects -= 1
                throw RemoteFileSystemError.connectionFailed("сервер молчит")
            }
            isConnected = true
        }
        func disconnect() { isConnected = false }
        func listDirectory(at path: String) async throws -> [FileItem] {
            listCount += 1
            guard isConnected else { throw RemoteFileSystemError.notConnected }
            return [FileItem(path: "/письмо.txt", name: "письмо.txt", fileExtension: "txt",
                             size: 10, isDirectory: false, isHidden: false, isSymlink: false,
                             permissions: "-rw-r--r--", dateModified: Date())]
        }
        func createDirectory(at path: String, name: String) async throws {}
        func deleteItem(at path: String, isDirectory: Bool) async throws {}
        func rename(at path: String, to newName: String) async throws {}
        func moveItem(from sourcePath: String, to destinationPath: String) async throws {}
        func download(remotePath: String, to localPath: String,
                      progress: @escaping (Int64, Int64) -> Bool) async throws {}
        func upload(localPath: String, to remotePath: String,
                    progress: @escaping (Int64, Int64) -> Bool) async throws {}
    }

    private func panel() -> PanelViewModel {
        let id = UUID().uuidString
        return PanelViewModel(service: CoreBridgeService(),
                              initialPath: NSHomeDirectory(),
                              pathDefaultsKey: "panel.path.reconnect.\(id)",
                              viewModeDefaultsKey: "panel.mode.reconnect.\(id)",
                              showHiddenFiles: false)
    }

    // MARK: - Восстановление связи

    /// Хранилище, чья отправка ждёт, пока её не отпустят.
    private final class SlowUploadFileSystem: RemoteFileSystemProtocol, @unchecked Sendable {
        var isConnected = true
        let protocolDisplayName = "МЕДЛЕННО"
        var release: CheckedContinuation<Void, Never>?
        var uploads = 0
        var disconnects = 0
        func connect() async throws { isConnected = true }
        func disconnect() { disconnects += 1; isConnected = false }
        func listDirectory(at path: String) async throws -> [FileItem] { [] }
        func createDirectory(at path: String, name: String) async throws {}
        func deleteItem(at path: String, isDirectory: Bool) async throws {}
        func rename(at path: String, to newName: String) async throws {}
        func moveItem(from sourcePath: String, to destinationPath: String) async throws {}
        func download(remotePath: String, to localPath: String,
                      progress: @escaping (Int64, Int64) -> Bool) async throws {}
        func upload(localPath: String, to remotePath: String,
                    progress: @escaping (Int64, Int64) -> Bool) async throws {
            await withCheckedContinuation { release = $0 }
            uploads += 1
        }
    }

    /// Закрыли вкладку сервера, ответили «Отправить» на вопрос о правках. Панель уходит с
    /// сервера сразу, второй раз не спрашивает (там «Выбросить» оборвало бы отправку), а
    /// отключается, только когда правки ушли.
    func test_отправкаПравокПриОтключении_одинВопрос_отключениеПослеОтправки() async throws {
        let fs = SlowUploadFileSystem()
        let session = RemoteSession(connection: RemoteConnection(label: "Сервер", proto: .sftp, host: "s.test"),
                                    fileSystem: fs)
        let vm = panel()
        let watcher = RemoteEditWatcher()
        watcher.makeProgress = { _ in nil }
        watcher.complain = { _, _ in }
        watcher.attempts = 1
        vm.editWatcher = watcher
        var asked = 0
        vm.askToSendUnsentEdits = { _ in asked += 1; return true }
        vm.enterRemote(session: session)

        let copy = NSTemporaryDirectory() + "правка-\(UUID().uuidString).txt"
        FileManager.default.createFile(atPath: copy, contents: Data("было".utf8))
        defer { try? FileManager.default.removeItem(atPath: copy) }
        watcher.watch(localPath: copy, item: FileItem(path: "/письмо.txt", name: "письмо.txt", fileExtension: "txt",
                                                      size: 4, isDirectory: false, isHidden: false, isSymlink: false,
                                                      permissions: "-rw-r--r--", dateModified: Date()),
                      session: session)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: copy)

        vm.exitRemote()
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(vm.insideRemote, "панель ушла с сервера сразу")
        vm.exitRemote()
        XCTAssertEqual(asked, 1, "второй раз не спрашивают")
        XCTAssertEqual(fs.disconnects, 0, "пока правки не ушли — связь жива")

        let deadline = Date().addingTimeInterval(5)
        while fs.release == nil, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        fs.release?.resume()
        while vm.remoteSession != nil, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fs.uploads, 1, "правки ушли")
        XCTAssertNil(vm.remoteSession)
        XCTAssertEqual(fs.disconnects, 1, "и только потом — отключение")
    }

    /// Две вкладки разных серверов в одной панели. Панель держит один сеанс — сервера A; на
    /// вкладке сервера B его нельзя продолжать: вкладка подписана B, а F8 удалил бы файл на A.
    func test_чужойСеансНеПродолжаетсяВоВкладкеДругогоСервера() {
        let serverA = RemoteConnection(label: "Сервер A", proto: .sftp, host: "a.test")
        let serverB = RemoteConnection(label: "Сервер B", proto: .sftp, host: "b.test")
        let vm = panel()
        vm.enterRemote(session: RemoteSession(connection: serverA, fileSystem: FlakyFileSystem()))
        vm.suspendRemote()

        XCTAssertFalse(vm.resumeRemote(connectionID: serverB.id), "сеанс A во вкладке B не продолжается")
        XCTAssertFalse(vm.insideRemote)
        XCTAssertFalse(vm.resumeRemote(connectionID: nil))
        XCTAssertTrue(vm.resumeRemote(connectionID: serverA.id), "своя вкладка — свой сеанс")
        XCTAssertTrue(vm.insideRemote)
    }

    /// Оборванная связь чинится сама: панель подключается заново и показывает файлы.
    func test_оборваннаяСвязьВосстанавливаетсяСама() async {
        let fs = FlakyFileSystem()
        let session = RemoteSession(connection: RemoteConnection(proto: .rclone, host: "х"),
                                    fileSystem: fs)
        let vm = panel()
        // Вход в хранилище без связи ничего не читает — подключает тот, кто входит
        // (контроллер), как и в программе.
        vm.enterRemote(session: session)
        try? await session.connect()
        fs.connectCount = 0
        // Связь оборвалась: помощник ушёл, а сессия об этом ещё не знает.
        fs.disconnect()

        await vm.loadRemoteDirectory(at: "/")

        XCTAssertEqual(fs.connectCount, 1, "подключились заново — один раз")
        XCTAssertEqual(vm.items.map(\.name), ["письмо.txt"], "файлы на месте")
        XCTAssertNil(vm.errorMessage, "жаловаться не на что")
        XCTAssertTrue(session.isReady, "сессия снова живая")
    }

    /// Если связь не вернулась — человек обязан прочитать, почему панель пуста.
    /// Пустая папка и оборванная связь выглядели одинаково, и в этом была вся беда.
    func test_еслиСвязьНеВернуласьПричинаНаписана() async {
        let fs = FlakyFileSystem()
        fs.refuseConnects = 5
        let session = RemoteSession(connection: RemoteConnection(proto: .rclone, host: "х"),
                                    fileSystem: fs)
        let vm = panel()
        vm.enterRemote(session: session)

        await vm.loadRemoteDirectory(at: "/")

        XCTAssertTrue(vm.items.isEmpty)
        XCTAssertNotNil(vm.errorMessage, "причина названа, а не спрятана в журнал")
    }

    /// Пробуем связаться заново один раз, а не по кругу: сервер, который лежит, от
    /// настойчивости не поднимется, а панель зависнет на попытках.
    func test_попыткаТолькоОдна() async {
        let fs = FlakyFileSystem()
        fs.refuseConnects = 99
        let session = RemoteSession(connection: RemoteConnection(proto: .rclone, host: "х"),
                                    fileSystem: fs)
        let vm = panel()
        vm.enterRemote(session: session)
        try? await Task.sleep(nanoseconds: 200_000_000)
        fs.connectCount = 0

        await vm.loadRemoteDirectory(at: "/")
        XCTAssertEqual(fs.connectCount, 1, "одна попытка на одно чтение папки, а не круг")
    }

    /// Сервер, чей ключ человек ещё не подтвердил, переподключением не открыть. Связь не
    /// вернулась по этой причине — и назвать надо её, с отпечатком, который можно сверить,
    /// а не общее «нет подключения».
    func test_еслиСерверНеПодтверждёнНазванаЭтаПричина() async {
        let fs = FlakyFileSystem()
        let untrusted = RemoteFileSystemError.serverKeyUntrusted(
            ServerKeyChallenge(status: .unknown, fingerprint: "SHA256:проба", keyType: "ED25519"))
        fs.connectError = untrusted
        let session = RemoteSession(connection: RemoteConnection(proto: .sftp, host: "х"),
                                    fileSystem: fs)
        let vm = panel()
        vm.enterRemote(session: session)

        await vm.loadRemoteDirectory(at: "/")

        XCTAssertTrue(vm.items.isEmpty)
        XCTAssertEqual(vm.errorMessage, untrusted.localizedDescription)
        XCTAssertEqual(vm.errorMessage?.contains("SHA256:проба"), true,
                       "отпечаток виден прямо в панели: \(vm.errorMessage ?? "пусто")")
    }

    // MARK: - Когда пробовать не надо

    func test_обрывСвязиСтоитПовтора_аОтказДоступаНет() {
        XCTAssertTrue(PanelViewModel.worthReconnecting(RemoteFileSystemError.notConnected))
        XCTAssertTrue(PanelViewModel.worthReconnecting(
            RemoteFileSystemError.connectionFailed("порвалось")))
        XCTAssertTrue(PanelViewModel.worthReconnecting(RemoteFileSystemError.timeout))

        // Эти доказывают, что сервер жив и уже ответил, — повтор ничего не изменит.
        XCTAssertFalse(PanelViewModel.worthReconnecting(
            RemoteFileSystemError.pathNotFound("/нет")))
        XCTAssertFalse(PanelViewModel.worthReconnecting(
            RemoteFileSystemError.permissionDenied("нельзя")))
    }
}

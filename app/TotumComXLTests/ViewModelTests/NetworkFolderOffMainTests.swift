import XCTest
@testable import TotumComXLApp

/// Сетевая папка в главном потоке не спрашивается. Каждый такой вопрос — к серверу: на
/// переходе на сетевую вкладку главный поток ждал ответа «папка на месте?» до 0,7 с, и
/// переключение вкладок стояло. Есть ли папка и её дата узнаются в фоне, перед чтением;
/// запомненный список встаёт сразу, а сверяет его перечитка следом.
@MainActor
final class NetworkFolderOffMainTests: XCTestCase {

    private var folder = ""

    override func setUp() async throws {
        try await super.setUp()
        folder = NSTemporaryDirectory() + "сеть-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder + "/альфа", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder + "/альфа/один.txt", contents: Data("x".utf8))
        let base = folder
        VolumeInterfaceDetector.override = { path in
            guard path.hasPrefix(base) || path.hasPrefix("/private" + base) else { return nil }
            return VolumeInterfaceInfo(busType: .network, isFast: false, displayName: "Network",
                                       modeDescription: "", filesystem: "Network", isReadOnlyNTFS: false)
        }
    }

    override func tearDown() async throws {
        VolumeInterfaceDetector.override = nil
        try? FileManager.default.removeItem(atPath: folder)
        try await super.tearDown()
    }

    private func panel() -> PanelViewModel {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: NSHomeDirectory(),
                                pathDefaultsKey: "panel.path.сеть.\(id)",
                                viewModeDefaultsKey: "panel.mode.сеть.\(id)",
                                showHiddenFiles: false)
        addTeardownBlock { [weak vm] in MainActor.assumeIsolated { vm?.stopWatching() } }
        return vm
    }

    private func names(_ vm: PanelViewModel) -> [String] { vm.items.map(\.name) }

    private func wait(_ vm: PanelViewModel, _ condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !condition() {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertTrue(condition(), "не дождались: \(vm.currentPath) — \(names(vm))")
    }

    private func enter(_ vm: PanelViewModel, _ path: String, expecting name: String) async throws {
        vm.loadDirectory(at: path)
        try await wait(vm) { vm.currentPath == path && self.names(vm).contains(name) }
    }

    /// Вернулись в сетевую папку, а в ней за это время прибавилось: запомненный список встаёт
    /// сразу (с местной папкой его бы сначала сверили по дате), новое приносит перечитка.
    func test_возвратВСетевуюПапку_запомненноеСразу_новоеСледом() async throws {
        let vm = panel()
        let alpha = folder + "/альфа"
        try await enter(vm, alpha, expecting: "один.txt")
        try await enter(vm, folder, expecting: "альфа")
        FileManager.default.createFile(atPath: alpha + "/два.txt", contents: Data("y".utf8))

        vm.loadDirectory(at: alpha)
        XCTAssertEqual(vm.currentPath, alpha, "запомненное — сразу, без вопроса к серверу")
        XCTAssertTrue(names(vm).contains("один.txt"))
        try await wait(vm) { self.names(vm).contains("два.txt") }
    }

    /// Папки на сервере больше нет — панель уходит к ближайшей живой, как и с местной.
    func test_пропавшаяСетеваяПапка_уходКБлижайшейЖивой() async throws {
        let vm = panel()
        vm.loadDirectory(at: folder + "/нет-такой")
        try await wait(vm) { vm.currentPath == self.folder && self.names(vm).contains("альфа") }
    }

    /// Пропала папка, список которой запомнен: запомненное встало, перечитка увела к живой.
    func test_пропалаЗапомненнаяСетеваяПапка_уходКБлижайшейЖивой() async throws {
        let vm = panel()
        let alpha = folder + "/альфа"
        try await enter(vm, alpha, expecting: "один.txt")
        try await enter(vm, folder, expecting: "альфа")
        try FileManager.default.removeItem(atPath: alpha)

        vm.loadDirectory(at: alpha)
        try await wait(vm) { vm.currentPath == self.folder && !self.names(vm).contains("альфа") }
    }
}

/// Сетевой ли том — по таблице томов ядра, без вопроса к серверу. Раньше определение тома
/// начиналось с `URL(fileURLWithPath:)`, а он спрашивает том, папка ли это: на переходе на
/// сетевую вкладку главный поток ждал сервер 0,6–0,8 с.
final class NetworkVolumeByMountTableTests: XCTestCase {

    private let entries = [
        MountTable.Entry(source: "/dev/disk3s1s1", path: "/", type: "apfs"),
        MountTable.Entry(source: "//test@Mac%20Test._smb._tcp.local/Docs", path: "/Volumes/Docs",
                         type: "smbfs", isLocal: false),
        MountTable.Entry(source: "/dev/disk5s1", path: "/Volumes/Docs 2", type: "exfat"),
    ]

    func test_сетевойТомПоТаблице() {
        XCTAssertTrue(VolumeInterfaceDetector.isNetwork("/Volumes/Docs/Папка", among: entries))
        XCTAssertTrue(VolumeInterfaceDetector.isNetwork("/Volumes/Docs", among: entries))
        XCTAssertFalse(VolumeInterfaceDetector.isNetwork("/Volumes/Docs 2/x", among: entries),
                       "похожее начало имени — другой том")
        XCTAssertFalse(VolumeInterfaceDetector.isNetwork("/Users/test", among: entries))
    }

    /// Чьи папки подключены — по таблице ядра: ни один том не спрашивается, и пропавший
    /// сервер не держит главный поток после обзора сети.
    func test_подключённыеСерверыПоТаблице() {
        let table = [
            MountTable.Entry(source: "//GUEST:@NAS-Office.local/Общая", path: "/Volumes/Общая",
                             type: "smbfs", isLocal: false),
            MountTable.Entry(source: "//user@192.0.2.20/D", path: "/Volumes/192.0.2.20",
                             type: "smbfs", isLocal: false),
            MountTable.Entry(source: "/dev/disk3s1", path: "/", type: "apfs"),
        ]
        XCTAssertEqual(NetworkMountInfo.mountedHosts(among: table), ["nas-office.local", "192.0.2.20"])
    }

    /// Система подключила папку и не сказала куда: точка — по таблице подключений, а не
    /// «/Volumes/имя папки», где может стоять свой диск с тем же именем.
    func test_точкаПодключенияПоТаблице_аНеПоИмениПапки() {
        let table = [
            MountTable.Entry(source: "/dev/disk5s1", path: "/Volumes/Общая", type: "exfat"),
            MountTable.Entry(source: "//user@192.0.2.20/Общая", path: "/Volumes/Общая-1",
                             type: "smbfs", isLocal: false),
        ]
        XCTAssertEqual(NetworkBrowserService.mountPoint(of: "Общая", hosts: ["NAS-Office.local", "192.0.2.20"],
                                                        among: table), "/Volumes/Общая-1")
        XCTAssertNil(NetworkBrowserService.mountPoint(of: "Другая", hosts: ["192.0.2.20"], among: table))
    }

    /// Адрес перешёл к другому компьютеру (DHCP): запомненное «идти по имени NAS-1» к новому
    /// хозяину адреса не относится.
    func test_запомненныйПутьКАдресу_сИменемКомпьютера() {
        XCTAssertNotEqual(NetworkBrowserService.connectCacheKey(address: "192.0.2.5", netbiosName: "NAS-1"),
                          NetworkBrowserService.connectCacheKey(address: "192.0.2.5", netbiosName: "PC-2"))
        XCTAssertEqual(NetworkBrowserService.connectCacheKey(address: "192.0.2.5", netbiosName: "NAS-1"),
                       NetworkBrowserService.connectCacheKey(address: "192.0.2.5", netbiosName: "NAS-1"))
    }
}

/// «Корень тома?» и «домашняя папка?» — строкой и по таблице томов. Раньше обе начинались с
/// `URL(fileURLWithPath:)`, а он спрашивает том: на сетевом пути — сервер, в главном потоке.
@MainActor
final class VolumeRootWithoutDiskTests: XCTestCase {

    func test_кореньТома() {
        XCTAssertTrue(PanelViewModel.isVolumeRoot("/"))
        XCTAssertTrue(PanelViewModel.isVolumeRoot("/Volumes/TEST"))
        XCTAssertTrue(PanelViewModel.isVolumeRoot("/Volumes/TEST/"))
        XCTAssertFalse(PanelViewModel.isVolumeRoot("/Volumes/TEST/Папка"))
        XCTAssertFalse(PanelViewModel.isVolumeRoot(NSTemporaryDirectory()))
        XCTAssertFalse(PanelViewModel.isVolumeRoot("/dev"), "служебный том — не диск: у него есть «..»")
    }

    func test_домашняяПапка() {
        XCTAssertTrue(PanelViewModel.isHomeDirectory(NSHomeDirectory() + "/"))
        XCTAssertTrue(PanelViewModel.isHomeDirectory(NSHomeDirectory() + "/Documents/.."))
        XCTAssertFalse(PanelViewModel.isHomeDirectory(NSHomeDirectory() + "/Documents"))
    }
}

/// Сервер и папка сетевого тома — по таблице томов: путь панели («Mac Test ▸ Общие ▸ …»)
/// строится на каждой отрисовке, и вопрос к самому тому ждал бы сервер.
final class NetworkMountInfoByTableTests: XCTestCase {

    private let entries = [
        MountTable.Entry(source: "/dev/disk3s1s1", path: "/", type: "apfs"),
        MountTable.Entry(source: "//test@Mac%20Test._smb._tcp.local/%D0%9E%D0%B1%D1%89%D0%B8%D0%B5",
                         path: "/Volumes/Общие", type: "smbfs", isLocal: false),
        MountTable.Entry(source: "//GUEST:@192.168.1.20/D", path: "/Volumes/192.168.1.20",
                         type: "smbfs", isLocal: false),
        MountTable.Entry(source: "/dev/disk5s1", path: "/Volumes/USB", type: "exfat"),
    ]

    func test_серверИПапкаПоТаблице() throws {
        let inside = try XCTUnwrap(NetworkMountInfo.mount(forPath: "/Volumes/Общие/Папка", among: entries))
        XCTAssertEqual(inside.host, "Mac Test._smb._tcp.local")
        XCTAssertEqual(inside.share, "Общие")
        XCTAssertEqual(inside.mountRoot, "/Volumes/Общие")
        let byAddress = try XCTUnwrap(NetworkMountInfo.mount(forPath: "/Volumes/192.168.1.20", among: entries))
        XCTAssertEqual(byAddress.host, "192.168.1.20")
        XCTAssertEqual(byAddress.share, "D")
        XCTAssertNil(NetworkMountInfo.mount(forPath: "/Volumes/USB/x", among: entries))
        XCTAssertNil(NetworkMountInfo.mount(forPath: "/Users/test", among: entries))
    }
}

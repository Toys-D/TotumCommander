import XCTest

@testable import TotumComXLApp

/// Which disk the volume bar lights up while the panel is browsing the network.
///
/// It lit up "System:". The bar picks the entry whose path is the longest one the current path
/// sits under, and every path sits under "/" — so a panel standing in the computer list on the
/// LAN was shown as standing on the boot disk. Now the place the panel is actually in gets an
/// entry of its own, named after the computer.
@MainActor
final class VolumeBarNetworkTests: XCTestCase {

    private let root = NetworkBrowserService.networkRoot

    // MARK: - The network location is recognised at all

    func testAComputerAndTheComputerListAreBothNetworkPlaces() {
        XCTAssertTrue(NetworkBrowserService.isNetworkPath(root))
        XCTAssertTrue(NetworkBrowserService.isNetworkPath("\(root)/SERVER_FS"))
        XCTAssertTrue(NetworkBrowserService.isNetworkPath("\(root)/SERVER_FS/E"))
    }

    /// The check must not fire on a real folder — a local path with an unlucky name would
    /// otherwise get a phantom network entry in the bar.
    func testARealFolderIsNotANetworkPlace() {
        XCTAssertFalse(NetworkBrowserService.isNetworkPath("/"))
        XCTAssertFalse(NetworkBrowserService.isNetworkPath(NSHomeDirectory()))
        XCTAssertFalse(NetworkBrowserService.isNetworkPath("/Volumes/SERVER_FS"))
        XCTAssertFalse(NetworkBrowserService.isNetworkPath("/NETWORKING/x"),
                       "a prefix match is not a path match")
    }

    // MARK: - What the entry is called

    func testInsideAComputerTheEntryIsNamedAfterIt() {
        XCTAssertEqual(NetworkBrowserService.computerName(from: "\(root)/SERVER_FS"), "SERVER_FS")
        XCTAssertEqual(NetworkBrowserService.computerName(from: "\(root)/SERVER_FS/E"), "SERVER_FS")
    }

    /// At the top there is no computer yet — the entry falls back to the network's own name.
    func testTheComputerListHasNoComputerName() {
        XCTAssertNil(NetworkBrowserService.computerName(from: root))
        XCTAssertNotEqual(L("network.localNetwork"), "network.localNetwork",
                          "the fallback label must be translated, not shown as its key")
    }

    // MARK: - Once a share is really mounted

    /// A mounted share is a real volume and keeps its own entry, which already carries the
    /// letter the user asked about: "COMPUTER:share".
    func testAMountedShareIsNamedComputerAndShare() {
        NetworkMountInfo.record(host: "192.168.77.169", name: "SERVER_FS")
        XCTAssertEqual(NetworkMountInfo.computerName(forHost: "192.168.77.169"), "SERVER_FS")
    }

    /// The rule that caused it: "/" swallows everything, so the fallback has to lose to a
    /// longer match rather than being reached at all.
    func testEverythingLivesUnderTheRootWhichIsWhyTheFallbackLied() {
        let deeper = "\(root)/SERVER_FS"
        XCTAssertTrue(deeper.hasPrefix("/"), "this is why System: won before the entry existed")
        XCTAssertGreaterThan(deeper.count, "/".count,
                             "the network entry's path is longer, so it wins the match")
    }
}

/// Полоса дисков обходила все подключённые тома при КАЖДОМ переходе в любую папку — в главном
/// потоке. Пока сетевой том занят (по нему идёт чтение), каждый такой обход ждал сеть, и
/// переключение вкладки замирало почти на секунду. Тома меняются, когда их подключают или
/// извлекают, — тогда и перечитываются.
@MainActor
final class VolumeBarDiskCacheTests: XCTestCase {

    func test_переходВДругуюПапку_томаНеПеречитываются() {
        let cache = VolumeBarDiskCache()
        var reads = 0
        let read = { () -> [VolumeButtonModel] in
            reads += 1
            return [VolumeButtonModel(label: "D: TEST", path: "/Volumes/TEST", icon: "externaldrive", isEjectable: true)]
        }
        XCTAssertEqual(cache.buttons(revision: 1, icloudAvailable: false, read: read).map(\.label), ["D: TEST"])
        _ = cache.buttons(revision: 1, icloudAvailable: false, read: read)
        XCTAssertEqual(reads, 1)
        _ = cache.buttons(revision: 2, icloudAvailable: false, read: read)
        XCTAssertEqual(reads, 2, "том подключили или извлекли — перечитать")
        _ = cache.buttons(revision: 2, icloudAvailable: true, read: read)
        XCTAssertEqual(reads, 3, "iCloud включили — перечитать")
    }

    /// Место в сети, где стоит панель, — своя кнопка; считается по пути, без обхода томов.
    func test_кнопкаМестаВСети_поПути() {
        let root = NetworkBrowserService.networkRoot
        XCTAssertEqual(PanelVolumeBar.networkPlaceButton(currentPath: "\(root)/SERVER_TEST/E")?.label, "SERVER_TEST")
        XCTAssertEqual(PanelVolumeBar.networkPlaceButton(currentPath: "\(root)/SERVER_TEST")?.path, "\(root)/SERVER_TEST")
        XCTAssertEqual(PanelVolumeBar.networkPlaceButton(currentPath: root)?.label, L("network.localNetwork"))
        XCTAssertNil(PanelVolumeBar.networkPlaceButton(currentPath: NSHomeDirectory()))
    }

    /// Путь сравнивается как строка, без вопросов к диску. Раньше каждый путь кнопки шёл через
    /// `URL(fileURLWithPath:)`, а он спрашивает том, папка ли это, — и на переключении вкладки
    /// главный поток больше секунды ждал ответа сетевого тома.
    func test_путьПриводитсяБезДиска() {
        XCTAssertEqual(PlainPath.of("/"), "/")
        XCTAssertEqual(PlainPath.of("/Volumes/TEST/"), "/Volumes/TEST")
        XCTAssertEqual(PlainPath.of("//Volumes//TEST/./a/"), "/Volumes/TEST/a")
        XCTAssertEqual(PlainPath.of("/Volumes/TEST/a/../b"), "/Volumes/TEST/b")
        XCTAssertEqual(PlainPath.of("/.."), "/")
        XCTAssertEqual(PlainPath.of("/Volumes/Папка «Общие» (Test)"), "/Volumes/Папка «Общие» (Test)")
    }

    /// Горит самый длинный путь кнопки, внутри которого стоит панель; похожее начало имени —
    /// не «внутри».
    func test_активныйДиск_самыйДлинныйПуть() {
        let buttons = [
            VolumeButtonModel(label: "System:", path: "/", icon: "internaldrive", isEjectable: false),
            VolumeButtonModel(label: "C: test", path: "/Users/test", icon: "internaldrive", isEjectable: false),
            VolumeButtonModel(label: "D: TEST", path: "/Volumes/TEST", icon: "externaldrive", isEjectable: true),
            VolumeButtonModel(label: "MAC-TEST:Общие", path: "/Volumes/Папка «Общие» (Test)/",
                              icon: "externaldrive.connected.to.line.below", isEjectable: true),
        ]
        func active(_ path: String) -> String { PanelVolumeBar.activeLabel(currentPath: path, buttons: buttons) }
        XCTAssertEqual(active("/Volumes/TEST/Docs"), "D: TEST")
        XCTAssertEqual(active("/Volumes/TEST"), "D: TEST")
        XCTAssertEqual(active("/Volumes/TESTING"), "System:")
        XCTAssertEqual(active("/Users/test/Documents/"), "C: test")
        XCTAssertEqual(active("/Volumes/Папка «Общие» (Test)/Загрузки"), "MAC-TEST:Общие")
        XCTAssertEqual(active("/Applications"), "System:")
    }
}

import AppKit
import XCTest

@testable import TotumComXLApp

/// Application icons in the list. Asking the system for one costs about a hundred times what
/// an icon by file type costs, and every row of /Applications is a program — which is why that
/// folder felt heavy while ordinary folders flew.
@MainActor
final class AppIconCacheTests: XCTestCase {

    override func setUp() {
        super.setUp()
        AppIconCache.forget()
    }

    func test_theSameProgramIsAskedAboutOnce() throws {
        let path = "/System/Applications/Calculator.app"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path))

        let first = AppIconCache.icon(path: path, size: 16)
        let second = AppIconCache.icon(path: path, size: 16)
        XCTAssertTrue(first === second, "the second look must come from memory, not LaunchServices")
    }

    /// Sizes are separate images: the list draws 16pt while a zoomed cursor row draws bigger,
    /// and one must not resize the other.
    func test_differentSizesAreDifferentImages() throws {
        let path = "/System/Applications/Calculator.app"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path))

        let small = AppIconCache.icon(path: path, size: 16)
        let large = AppIconCache.icon(path: path, size: 32)
        XCTAssertFalse(small === large)
        XCTAssertEqual(small.size.width, 16)
        XCTAssertEqual(large.size.width, 32)
    }

    /// The image the system hands back is shared. Resizing it in place would change the icon
    /// everyone else is holding, so ours is a copy.
    func test_theSystemsOwnImageIsNotResizedInPlace() throws {
        let path = "/System/Applications/Calculator.app"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path))

        let systemIcon = NSWorkspace.shared.icon(forFile: path)
        let systemSize = systemIcon.size
        _ = AppIconCache.icon(path: path, size: 16)
        XCTAssertEqual(NSWorkspace.shared.icon(forFile: path).size, systemSize,
                       "the shared image must come back the size it was")
    }

    /// A program replaced by an update must not keep its old icon: the bundle's modification
    /// time is part of what is remembered.
    func test_aChangedBundleGetsANewIcon() throws {
        let bundle = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("fcxl-icon-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundle) }

        let before = AppIconCache.icon(path: bundle.path, size: 16)
        // Move the bundle's clock on, as an update would.
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: bundle.path)
        let after = AppIconCache.icon(path: bundle.path, size: 16)
        XCTAssertFalse(before === after, "a newer bundle must be asked about again")
    }
}

/// Программа на сетевом диске. За её значком система читает по сети сам пакет — у программы
/// в «Загрузках» чужого компьютера это секунды на каждую, — и всё это время окно стояло:
/// список папки с программами не отвечал вовсе. Теперь строка сразу получает общий значок
/// программы, а настоящий приходит из фона.
@MainActor
final class AppIconCacheNetworkTests: XCTestCase {

    /// Ответ системы, узнаваемый по ширине в точках.
    private let real: NSImage = {
        let image = NSImage(size: NSSize(width: 7, height: 7))
        image.addRepresentation(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 7, pixelsHigh: 7, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!)
        return image
    }()

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    private var folder = ""
    private var bundle = ""
    private let gate = DispatchSemaphore(value: 0)
    private let asked = Asked()

    override func setUpWithError() throws {
        AppIconCache.forget()
        folder = NSTemporaryDirectory() + "сеть-\(UUID().uuidString)"
        bundle = folder + "/Программа.app"
        try FileManager.default.createDirectory(atPath: bundle, withIntermediateDirectories: true)
        let base = folder
        VolumeInterfaceDetector.override = { path in
            guard path.hasPrefix(base) || path.hasPrefix("/private" + base) else { return nil }
            return VolumeInterfaceInfo(busType: .network, isFast: false, displayName: "Network",
                                       modeDescription: "", filesystem: "smbfs", isReadOnlyNTFS: false)
        }
        let real = real, gate = gate, asked = asked
        AppIconCache.fetch = { _ in
            asked.add()
            gate.wait()
            return real
        }
    }

    override func tearDown() {
        gate.signal()
        AppIconCache.fetch = AppIconCache.systemFetch
        VolumeInterfaceDetector.override = nil
        AppIconCache.forget()
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    private func isReal(_ image: NSImage) -> Bool {
        image.representations.first?.pixelsWide == 7
    }

    private func loaded() -> XCTestExpectation {
        let path = bundle
        return expectation(forNotification: AppIconCache.didLoad, object: nil) {
            ($0.userInfo?["path"] as? String) == path
        }
    }

    func test_программаНаСетевомДиске_окноНеЖдёт() {
        let started = Date()
        let first = AppIconCache.icon(path: bundle, size: 16)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "система ещё отвечает — окно не ждёт")
        XCTAssertFalse(isReal(first), "пока — общий значок программы")
        XCTAssertEqual(first.size.width, 16)
        XCTAssertTrue(AppIconCache.isLoading(bundle))

        let done = loaded()
        gate.signal()
        wait(for: [done], timeout: 2)
        XCTAssertFalse(AppIconCache.isLoading(bundle))
        let after = AppIconCache.icon(path: bundle, size: 16)
        XCTAssertTrue(isReal(after), "пришёл настоящий значок")
        XCTAssertEqual(after.size.width, 16)
    }

    /// Три вида списка просят разные размеры — по сети за пакетом ходят один раз.
    func test_заОднойПрограммойХодятОдинРаз() {
        _ = AppIconCache.icon(path: bundle, size: 16)
        _ = AppIconCache.icon(path: bundle, size: 64)
        _ = AppIconCache.icon(path: bundle, size: 16)
        let done = loaded()
        gate.signal()
        wait(for: [done], timeout: 2)
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(isReal(AppIconCache.icon(path: bundle, size: 64)))
        XCTAssertEqual(asked.count, 1)
    }

    /// Подробный список: строка программы стоит с общим значком, пока система отвечает, и
    /// получает настоящий сама — без щелчка и прокрутки.
    func test_подробныйСписок_настоящийЗначокПриходитВСтроку() async throws {
        let id = UUID().uuidString
        let keys = ["panel.path.значок-сети.\(id)", "panel.mode.значок-сети.\(id)",
                    "panelTabs_значок-сети.\(id)", "panelTabs_значок-сети.\(id)_activeTabID"]
        addTeardownBlock { for key in keys { UserDefaults.standard.removeObject(forKey: key) } }
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: NSHomeDirectory(),
                                pathDefaultsKey: keys[0], viewModeDefaultsKey: keys[1],
                                showHiddenFiles: false)
        addTeardownBlock { [weak vm] in MainActor.assumeIsolated { vm?.stopWatching() } }
        let tabs = PanelTabsViewModel(panelKey: "значок-сети.\(id)", initialPath: NSHomeDirectory())
        let vc = PanelViewController(viewModel: vm, tabsVM: tabs, side: .left)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = vc.view
        addTeardownBlock { window.orderOut(nil) }

        vm.loadDirectory(at: folder)
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !vm.items.contains(where: { $0.name == "Программа.app" }) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)

        let table = try XCTUnwrap(vc.tableView)
        let column = try XCTUnwrap(table.tableColumns.firstIndex { $0.identifier.rawValue == "icon" })
        let row = try XCTUnwrap(vm.items.firstIndex { $0.name == "Программа.app" })
        func shown() -> NSImage? {
            (table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView)?.imageView?.image
        }
        XCTAssertFalse(isReal(try XCTUnwrap(shown())), "пока система отвечает — общий значок")

        let done = loaded()
        gate.signal()
        await fulfillment(of: [done], timeout: 2)
        XCTAssertTrue(isReal(try XCTUnwrap(shown())), "настоящий значок встал в строку")
    }

    /// Свой диск отвечает сразу — там значок, как и раньше, берётся на месте.
    func test_программаНаСвоёмДиске_значокСразу() {
        VolumeInterfaceDetector.override = nil
        gate.signal()
        let icon = AppIconCache.icon(path: bundle, size: 16)
        XCTAssertTrue(isReal(icon))
        XCTAssertFalse(AppIconCache.isLoading(bundle))
        XCTAssertEqual(asked.count, 1)
    }
}

/// Быстрый ответ «сетевой ли том» — без обращения к серверу.
@MainActor
final class VolumeNetworkCheckTests: XCTestCase {
    func test_свойДиск_неСетевой() {
        XCTAssertFalse(VolumeInterfaceDetector.isOnNetworkVolume(NSHomeDirectory()))
        XCTAssertFalse(VolumeInterfaceDetector.isOnNetworkVolume("/"))
    }
}

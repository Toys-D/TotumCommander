import XCTest
@testable import TotumComXLApp

/// Размеры папок в панели: запись в глубине не обрывает идущий подсчёт, не убирает числа с
/// экрана и не перечитывает список — но новое число в конце концов приходит.
@MainActor
final class FolderSizePanelTests: XCTestCase {

    private final class CountingWalk: @unchecked Sendable {
        private let lock = NSLock()
        private var _started = 0
        private var _held: Bool
        init(held: Bool) { _held = held }
        var started: Int { lock.withLock { _started } }
        func release() { lock.withLock { _held = false } }
        func run(_ path: String, _ isCancelled: () -> Bool) -> UInt64 {
            lock.withLock { _started += 1 }
            while lock.withLock({ _held }), !isCancelled() { usleep(2_000) }
            return UInt64(FileOperationsService.directoryStats(path: path).totalBytes)
        }
    }

    private var folder = ""

    override func setUp() async throws {
        try await super.setUp()
        folder = NSTemporaryDirectory() + "размеры-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder + "/альфа/б/в", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder + "/альфа/б/в/файл", contents: Data(count: 1000))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(atPath: folder)
        try await super.tearDown()
    }

    private func panel(_ walk: CountingWalk) -> PanelViewModel {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: NSHomeDirectory(),
                                pathDefaultsKey: "panel.path.размеры.\(id)",
                                viewModeDefaultsKey: "panel.mode.размеры.\(id)", showHiddenFiles: false)
        vm.folderSizesAutomatic = { true }
        vm.folderSizeWalks = FolderSizeWalks { path, _, cancelled in walk.run(path, cancelled) }
        vm.folderSizeCache = FolderSizeCache(
            fileURL: URL(fileURLWithPath: folder + ".размеры.json"), minimumRest: 0.2)
        addTeardownBlock { [weak vm, folder] in
            MainActor.assumeIsolated { vm?.stopWatching() }
            try? FileManager.default.removeItem(atPath: folder + ".размеры.json")
        }
        vm.loadDirectory(at: folder)
        return vm
    }

    private func size(_ vm: PanelViewModel) -> UInt64? { vm.items.first { $0.name == "альфа" }?.size }

    private func wait(_ title: String, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), title)
    }

    /// Главная трата: каждая запись в глубине обрывала обход и начинала его с начала.
    func test_записьВГлубине_обходНеНачинаетсяЗаново() async throws {
        let walk = CountingWalk(held: true)
        let vm = panel(walk)
        try await wait("обход не начался") { walk.started == 1 }
        for i in 0..<6 {
            FileManager.default.createFile(atPath: folder + "/альфа/б/в/ещё\(i)", contents: Data(count: 1))
            vm.reloadKeepingCursor()
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        XCTAssertEqual(walk.started, 1)
        walk.release()
        try await wait("размер не появился") { (size(vm) ?? 0) >= 1000 }
    }

    /// Файл в глубине: список не перечитывается, прежнее число стоит, новое приходит само.
    func test_записьВГлубине_новоеЧислоПриходит() async throws {
        let walk = CountingWalk(held: false)
        let vm = panel(walk)
        try await wait("первый размер") { size(vm) == 1000 }
        try await Task.sleep(nanoseconds: 500_000_000)
        FileManager.default.createFile(atPath: folder + "/альфа/б/в/второй", contents: Data(count: 500))
        var blank = false
        try await wait("новый размер не пришёл") {
            if size(vm) == 0 { blank = true }
            return size(vm) == 1500
        }
        XCTAssertFalse(blank, "число пропадало с экрана")
    }

    /// Выключено в настройках — сама программа ничего не считает.
    func test_выключено_неСчитает() async throws {
        let walk = CountingWalk(held: false)
        let vm = panel(walk)
        vm.folderSizesAutomatic = { false }
        try await Task.sleep(nanoseconds: 600_000_000)
        let before = walk.started
        FileManager.default.createFile(atPath: folder + "/альфа/б/в/второй", contents: Data(count: 500))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(walk.started, before)
    }
}

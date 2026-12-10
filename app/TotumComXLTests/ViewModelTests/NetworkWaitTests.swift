import AppKit
import XCTest
@testable import TotumComXLApp

/// Ожидание списка папки: короткое не показывается, длинное — кружком, и кружок гаснет, как
/// только список пришёл или человек ушёл в другое место.
@MainActor
final class ListingWaitIndicatorTests: XCTestCase {

    private var shown: [Bool] = []

    private func indicator(delay: TimeInterval) -> ListingWaitIndicator {
        let wait = ListingWaitIndicator(delay: delay)
        wait.onChange = { [weak self] in self?.shown.append($0) }
        return wait
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    func test_быстрыйСписок_кружкаНет() {
        let wait = indicator(delay: 0.1)
        let id = UUID()
        wait.begin(id)
        wait.end(id)
        spin(0.2)
        XCTAssertFalse(wait.isShowing)
        XCTAssertFalse(shown.contains(true), "список пришёл раньше, чем стоило показывать")
    }

    func test_долгийСписок_кружокДоКонца() {
        let wait = indicator(delay: 0.05)
        let id = UUID()
        wait.begin(id)
        XCTAssertFalse(wait.isShowing, "сразу — нет: быстрые папки не мигают")
        spin(0.15)
        XCTAssertTrue(wait.isShowing)
        wait.end(id)
        XCTAssertFalse(wait.isShowing)
        XCTAssertEqual(shown, [true, false])
    }

    /// Человек не дождался и щёлкнул следующую папку: конец первого чтения второй не гасит.
    func test_конецСтарогоЧтения_новогоНеГасит() {
        let wait = indicator(delay: 0)
        let first = UUID(), second = UUID()
        wait.begin(first)
        wait.begin(second)
        wait.end(first)
        XCTAssertTrue(wait.isShowing)
        wait.end(second)
        XCTAssertFalse(wait.isShowing)
    }

    func test_уходВДругоеМесто_гасит() {
        let wait = indicator(delay: 0.05)
        wait.begin(UUID())
        wait.cancel()
        spin(0.15)
        XCTAssertFalse(wait.isShowing, "отложенный показ после ухода не срабатывает")
    }
}

/// Кружок у указателя: показ «на время» гаснет сам, показ «пока ждём» — только по команде;
/// пока открыто модальное окно (вход на сервер), кружок спрятан.
@MainActor
final class CursorSpinnerTests: XCTestCase {

    private var modal = false
    private var spinner: CursorSpinner!

    override func setUp() {
        super.setUp()
        spinner = CursorSpinner(modalIsUp: { [unowned self] in self.modal })
    }

    override func tearDown() {
        spinner.hide(.launch)
        spinner.hide(.network)
        spinner = nil
        super.tearDown()
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// Список сетевой папки может идти дольше пяти секунд страховки запуска программы.
    func test_ожиданиеСетиНеГаснетПоСрокуЗапуска() {
        spinner.show(.network)
        spinner.show(.launch, hidingAfter: 0.05)
        spin(0.15)
        XCTAssertTrue(spinner.isShown, "сеть ещё ждём")
        spinner.hide(.network)
        XCTAssertFalse(spinner.isShown)
    }

    func test_старыйСрокНеГаситНовыйПоказ() {
        spinner.show(.launch, hidingAfter: 0.05)
        spinner.hide(.launch)
        spinner.show(.launch, hidingAfter: 0.4)
        spin(0.15)
        XCTAssertTrue(spinner.isShown, "срок прежнего показа к новому не относится")
        spin(0.4)
        XCTAssertFalse(spinner.isShown)
    }

    func test_запускПрограммыНеГаситОжиданиеСети() {
        spinner.show(.network)
        spinner.show(.launch, hidingAfter: 5)
        spinner.hide(.launch)
        XCTAssertTrue(spinner.isShown)
    }

    func test_приМодальномОкнеСпрятан() {
        spinner.show(.network)
        XCTAssertTrue(spinner.isVisible)
        modal = true
        spin(0.25)
        XCTAssertTrue(spinner.isShown, "ожидание продолжается")
        XCTAssertFalse(spinner.isVisible, "но кружок не висит над окном входа")
        modal = false
        spin(0.25)
        XCTAssertTrue(spinner.isVisible)
    }
}

/// Панель входит в папку сетевого тома: пока список идёт, панель говорит «жду»; пришёл
/// список или человек ушёл — перестаёт.
@MainActor
final class NetworkFolderWaitTests: XCTestCase {

    private var folder = ""
    private var keys: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        folder = NSTemporaryDirectory() + "сетевой-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder + "/папка", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder + "/папка/файл.txt", contents: Data("x".utf8))
        let base = folder
        VolumeInterfaceDetector.override = { path in
            guard path.hasPrefix(base) || path.hasPrefix("/private" + base) else { return nil }
            return VolumeInterfaceInfo(busType: .network, isFast: false, displayName: "Network",
                                       modeDescription: "", filesystem: "smbfs", isReadOnlyNTFS: false)
        }
    }

    override func tearDown() async throws {
        VolumeInterfaceDetector.override = nil
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(atPath: folder)
        try await super.tearDown()
    }

    private func panel() async throws -> PanelViewModel {
        let id = UUID().uuidString
        keys += ["panel.path.сеть.\(id)", "panel.mode.сеть.\(id)"]
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: NSHomeDirectory(),
                                pathDefaultsKey: keys[keys.count - 2],
                                viewModeDefaultsKey: keys[keys.count - 1],
                                showHiddenFiles: false)
        addTeardownBlock { [weak vm] in MainActor.assumeIsolated { vm?.stopWatching() } }
        vm.listingWait.delay = 0
        vm.loadDirectory(at: folder)
        try await wait { vm.items.contains { $0.name == "папка" } }
        try await wait { !vm.state.isWaitingForListing }
        return vm
    }

    private func wait(_ condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !condition() {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition(), "не дождались")
    }

    func test_входВСетевуюПапку_ждёмДоСписка() async throws {
        let vm = try await panel()
        vm.loadDirectory(at: folder + "/папка")
        XCTAssertTrue(vm.state.isWaitingForListing, "щелчок виден сразу, пока сервер отвечает")
        try await wait { vm.items.contains { $0.name == "файл.txt" } }
        try await wait { !vm.state.isWaitingForListing }
    }

    func test_уходВКорзину_ожиданиеСнято() async throws {
        let vm = try await panel()
        vm.loadDirectory(at: folder + "/папка")
        XCTAssertTrue(vm.state.isWaitingForListing)
        vm.loadTrashDirectory()
        XCTAssertFalse(vm.state.isWaitingForListing)
    }

    /// Папка уже читалась — показывается сразу из памяти, ждать нечего.
    func test_знакомаяПапка_безОжидания() async throws {
        let vm = try await panel()
        vm.loadDirectory(at: folder + "/папка")
        try await wait { vm.items.contains { $0.name == "файл.txt" } }
        try await wait { !vm.state.isWaitingForListing }
        vm.loadDirectory(at: folder)
        XCTAssertFalse(vm.state.isWaitingForListing)
    }

    /// Обычный диск: список приходит мгновенно, кружок не нужен.
    func test_местнаяПапка_безОжидания() async throws {
        let vm = try await panel()
        VolumeInterfaceDetector.override = nil
        let local = NSTemporaryDirectory() + "местная-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: local, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: local) }
        vm.loadDirectory(at: local)
        XCTAssertFalse(vm.state.isWaitingForListing)
    }
}

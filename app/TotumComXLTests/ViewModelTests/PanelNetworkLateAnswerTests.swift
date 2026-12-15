import Foundation
import XCTest
@testable import TotumComXLApp

/// Ответ сетевого компьютера приходит через секунды (спящий — через десятки). Человек тем
/// временем ушёл в другую папку — поздний ответ не должен возвращать панель к серверу.
@MainActor
final class PanelNetworkLateAnswerTests: XCTestCase {
    private var folder = ""
    private var vm: PanelViewModel!
    private var release: CheckedContinuation<Void, Never>?

    override func setUp() async throws {
        folder = NSTemporaryDirectory() + "сеть-поздно-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder + "/здесь.txt", contents: Data("x".utf8))
        let id = UUID().uuidString
        vm = PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                            pathDefaultsKey: "panel.path.netlate.\(id)",
                            viewModeDefaultsKey: "panel.mode.netlate.\(id)", showHiddenFiles: false)
    }

    override func tearDown() async throws {
        release?.resume()
        vm.stopWatching()
        vm = nil
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func wait(_ what: String, until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !condition() {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition(), "не дождались: \(what)")
    }

    private var shownNames: [String] { vm.items.map(\.name) }

    func test_позднийСписокПапок_неУводитПанель() async {
        let computer = NetworkBrowserService.networkRoot + "/Спящий-NAS"
        vm.networkCalls.listShares = { [weak self] _ in
            await withCheckedContinuation { self?.release = $0 }
            let share = FileItem(path: computer + "/Общая", name: "Общая", fileExtension: "", size: 0,
                                 isDirectory: true, isHidden: false, isSymlink: false, symlinkTarget: nil,
                                 hardlinkCount: 1, permissions: "", dateModified: Date(timeIntervalSince1970: 0),
                                 dateCreated: nil, dateAdded: nil, owner: "SMB")
            return .init(shares: [share], cancelled: false)
        }
        vm.loadDirectory(at: computer)
        await wait("спросили папки сервера") { release != nil }
        XCTAssertTrue(vm.state.isWaitingForNetwork)

        vm.loadDirectory(at: folder)
        await wait("панель в своей папке") { shownNames.contains("здесь.txt") }

        release?.resume()
        release = nil
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(vm.currentPath, folder, "поздний ответ не вернул панель к серверу")
        XCTAssertTrue(shownNames.contains("здесь.txt"))
        XCTAssertFalse(shownNames.contains("Общая"))
        XCTAssertFalse(vm.state.isWaitingForNetwork, "кружок погас")
    }

    func test_позднееПодключениеПапки_неУводитПанель() async throws {
        let mounted = folder + "/подключено"
        try FileManager.default.createDirectory(atPath: mounted, withIntermediateDirectories: true)
        vm.networkCalls.mountShare = { [weak self] _, _ in
            await withCheckedContinuation { self?.release = $0 }
            return mounted
        }
        vm.loadDirectory(at: NetworkBrowserService.networkRoot + "/Спящий-NAS/Общая")
        await wait("подключают папку") { release != nil }

        vm.loadDirectory(at: folder)
        await wait("панель в своей папке") { shownNames.contains("здесь.txt") }

        release?.resume()
        release = nil
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(vm.currentPath, folder, "панель не ушла в подключённую папку")
        XCTAssertFalse(vm.state.isWaitingForNetwork)
    }
}

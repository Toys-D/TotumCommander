import AppKit
import XCTest
@testable import TotumComXLApp

/// «Закрыть остальные», «Закрыть незакреплённые», закрытие вкладок серверов разом.
@MainActor
final class TabsBulkCloseTests: XCTestCase {
    private var folder = ""
    private var tabs: PanelTabsViewModel!

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "разом-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        setenv("ZDOTDIR", folder, 1)
        tabs = PanelTabsViewModel(panelKey: "tabs.bulk.\(UUID().uuidString)", initialPath: folder)
    }

    override func tearDown() {
        unsetenv("ZDOTDIR")
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    /// Закреплённых нет — остаётся активная вкладка. Если это терминал, его оболочка жива:
    /// вкладка на экране, а набирать в ней было бы некуда.
    func test_закрытьНезакреплённые_остающийсяТерминалЖив() throws {
        tabs.newTab(path: folder)
        tabs.newTerminalTab(directory: folder)
        let terminalTab = tabs.activeTab
        let split = TerminalSplitView(directory: folder)
        split.start()
        defer { split.terminateAll() }
        TerminalProcessRegistry.shared.register(split, for: terminalTab.id)
        let shell = try XCTUnwrap(split.pane(split.activePane)).shellProcessID
        XCTAssertGreaterThan(shell, 0)

        tabs.closeAllUnpinned()

        XCTAssertEqual(tabs.tabs.map(\.id), [terminalTab.id])
        // Убитую оболочку подбирают за доли секунды — после этого её номера нет.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertEqual(kill(shell, 0), 0, "оболочка остающейся вкладки жива")
        var status: Int32 = 0
        XCTAssertEqual(waitpid(shell, &status, WNOHANG), 0, "и не завершилась")
        TerminalProcessRegistry.shared.terminate(tabID: terminalTab.id)
    }

    /// Вкладки серверов закрылись (связь пропала) — выбранной остаётся та же вкладка, а не
    /// та, что встала на её номер.
    func test_закрытиеВкладокСерверов_выбранаТаЖеВкладка() {
        tabs.newRemoteTab(title: "Сервер", connectionID: UUID())
        tabs.newTab(path: folder + "/выбранная")
        tabs.newTab(path: folder + "/соседняя")
        tabs.selectTab(at: 2)
        let chosen = tabs.activeTab.id
        tabs.closeRemoteTabs()
        XCTAssertEqual(tabs.activeTab.id, chosen)
    }

    // MARK: - Панель после закрытия разом

    private func panel() -> (PanelViewController, PanelViewModel, NSWindow) {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                                pathDefaultsKey: "panel.path.bulk.\(id)",
                                viewModeDefaultsKey: "panel.mode.bulk.\(id)", showHiddenFiles: false)
        let vc = PanelViewController(viewModel: vm, tabsVM: tabs, side: .left)
        vc.loadViewIfNeeded()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = vc.view
        return (vc, vm, window)
    }

    private func terminals(in view: NSView) -> [TerminalSplitView] {
        (view as? TerminalSplitView).map { [$0] } ?? view.subviews.flatMap(terminals)
    }

    /// Закрыли незакреплённые, стоя на незакреплённой вкладке: показывается закреплённая —
    /// с ЕЁ видом. Вид закрытой вкладки в неё не записывается.
    func test_закрытьНезакреплённые_видЗакрытойНеДостаётсяЗакреплённой() {
        tabs.togglePin(at: 0)
        tabs.pinViewMode(at: 0, mode: ViewMode.brief.rawValue)
        let (vc, vm, window) = panel()
        _ = window
        tabs.newTab(path: folder)
        vm.viewMode = .thumbnails

        vc.handleCloseUnpinnedTabs()

        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertEqual(tabs.tabs[0].savedViewMode, ViewMode.brief.rawValue, "вид закреплённой вкладки — её")
    }

    /// Терминалы закрытых вкладок уходят из окна, а не висят спрятанными до выхода.
    func test_закрытьОстальные_терминалыЗакрытыхУходятИзОкна() {
        let (vc, _, window) = panel()
        _ = window
        vc.openNewTerminalTab(directory: folder)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertEqual(terminals(in: vc.view).count, 1)
        vc.handleSelectTab(0)

        vc.handleCloseOtherTabs(keeping: 0)

        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertTrue(terminals(in: vc.view).isEmpty, "терминал закрытой вкладки убран")
    }
}

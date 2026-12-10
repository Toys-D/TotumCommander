import AppKit
import XCTest
@testable import TotumComXLApp

/// ⌘] и ⌘[ из терминала — по кругу через все терминалы окна и все части разделённых; монитор,
/// открытый поверх терминала, не пропускает его текст сквозь себя.
@MainActor
final class TerminalWindowCycleTests: XCTestCase {

    private var folder = ""
    private var split: MainSplitViewController!
    private var window: NSWindow!

    private var models: [PanelViewModel] = []

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "терминалы-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // Оболочки тестов — с настройками и историей во временной папке, не в настоящих.
        setenv("ZDOTDIR", folder, 1)
        func vm(_ side: String) -> PanelViewModel {
            PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                           pathDefaultsKey: "test.cycle.\(side).\(UUID().uuidString)",
                           viewModeDefaultsKey: "test.cycle.\(side).mode.\(UUID().uuidString)",
                           showHiddenFiles: false)
        }
        models = [vm("left"), vm("right")]
        split = MainSplitViewController(
            leftPanel: models[0], rightPanel: models[1],
            leftTabs: PanelTabsViewModel(panelKey: "test.cycle.l.\(UUID().uuidString)", initialPath: folder),
            rightTabs: PanelTabsViewModel(panelKey: "test.cycle.r.\(UUID().uuidString)", initialPath: folder))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = split
        split.loadViewIfNeeded()
    }

    override func tearDown() {
        for panel in [split.leftPanelVC, split.rightPanelVC] {
            if panel?.isMonitorMode == true { panel?.toggleMonitor() }
            for id in panel?.terminalTabIDs ?? [] { TerminalProcessRegistry.shared.terminate(tabID: id) }
        }
        // Слежку снять и окно закрыть ДО удаления папки: иначе живая модель панели уйдёт в
        // общий $TMPDIR и будет перечитывать его до конца прогона.
        for model in models { model.stopWatching() }
        window.contentViewController = nil
        window.close()
        unsetenv("ZDOTDIR")
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    private func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func terminal(in panel: PanelViewController) -> TerminalSplitView? {
        TerminalSplitView.visible(in: window.contentView!).first { $0.isDescendant(of: panel.view) }
    }

    /// Где клавиатура: (панель, номер части в её терминале).
    private func keyboard() -> (side: String, pane: Int)? {
        for (side, panel) in [("left", split.leftPanelVC!), ("right", split.rightPanelVC!)] {
            guard let term = terminal(in: panel) else { continue }
            if let index = term.paneIDs.firstIndex(where: { term.holdsKeyboard($0) }) { return (side, index) }
        }
        return nil
    }

    private func pressCommand(keyCode: UInt16, _ character: String) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode))
        NSApplication.shared.sendEvent(event)
    }

    func test_шаг_поКругу() {
        XCTAssertEqual(TerminalCycle.step(from: 0, count: 3, backward: false), 1)
        XCTAssertEqual(TerminalCycle.step(from: 2, count: 3, backward: false), 0)
        XCTAssertEqual(TerminalCycle.step(from: 0, count: 3, backward: true), 2)
        XCTAssertEqual(TerminalCycle.step(from: nil, count: 3, backward: false), 0)
        XCTAssertEqual(TerminalCycle.step(from: nil, count: 3, backward: true), 2)
        XCTAssertNil(TerminalCycle.step(from: nil, count: 0, backward: false))
    }

    /// Терминал слева, справа — разделённый на две части: ⌘] обходит все три по кругу, ⌘[ — назад,
    /// и панель, куда перешли, становится активной.
    func test_cmdСкобка_обходитВсеТерминалыИЧасти() throws {
        split.leftPanelVC.openNewTerminalTab(directory: folder)
        split.rightPanelVC.openNewTerminalTab(directory: folder)
        settle()
        let right = try XCTUnwrap(terminal(in: split.rightPanelVC))
        XCTAssertNotNil(right.split(.sideBySide))
        settle()
        let left = try XCTUnwrap(terminal(in: split.leftPanelVC))
        left.focusPane(left.paneIDs[0])
        split.setActivePanel(.left)
        XCTAssertEqual(keyboard()?.side, "left")

        try pressCommand(keyCode: 30, "]")
        XCTAssertEqual(keyboard()?.side, "right")
        XCTAssertEqual(keyboard()?.pane, 0)
        XCTAssertTrue(split.rightPanelVC.isActivePanel, "панель, куда перешли, — активная")

        try pressCommand(keyCode: 30, "]")
        XCTAssertEqual(keyboard()?.side, "right")
        XCTAssertEqual(keyboard()?.pane, 1, "вторая часть разделения")

        try pressCommand(keyCode: 30, "]")
        XCTAssertEqual(keyboard()?.side, "left", "по кругу — снова первый")
        XCTAssertTrue(split.leftPanelVC.isActivePanel)

        try pressCommand(keyCode: 33, "[")
        XCTAssertEqual(keyboard()?.side, "right")
        XCTAssertEqual(keyboard()?.pane, 1, "назад — последняя часть")
    }

    /// Клавиатура в списке файлов — ⌘[ и ⌘] не трогают терминалы: это «Назад» и «Вперёд».
    func test_изСпискаФайлов_терминалыНеТрогаются() {
        split.rightPanelVC.openNewTerminalTab(directory: folder)
        settle()
        window.makeFirstResponder(nil)
        XCTAssertFalse(split.cycleTerminalKeyboard(backward: false, onlyFromTerminal: true))
        XCTAssertNil(keyboard())
    }

    /// Монитор открыли на вкладке терминала: терминал прячется под ним (фон монитора прозрачный),
    /// закрыли — терминал снова на месте, список так и не показывался.
    func test_мониторПоверхТерминала_терминалНеПроступает() {
        let panel = split.leftPanelVC!
        panel.openNewTerminalTab(directory: folder)
        settle()
        XCTAssertTrue(panel.showsTerminal)

        panel.toggleMonitor()
        XCTAssertTrue(panel.isMonitorMode)
        XCTAssertFalse(panel.showsTerminal, "терминал не проступает сквозь монитор")
        XCTAssertFalse(panel.showsFileList)

        panel.toggleMonitor()
        XCTAssertTrue(panel.showsTerminal, "монитор закрыли — терминал на месте")
        XCTAssertFalse(panel.showsFileList)
    }

    /// Монитор открыт на папке, переключились на другую вкладку с папкой: список под монитором
    /// не появляется.
    func test_мониторНаПапке_другаяВкладка_списокНеПроступает() {
        let panel = split.rightPanelVC!
        panel.toggleMonitor()
        panel.tabsVM.newTab(path: folder)
        panel.handleSelectTab(panel.tabsVM.activeIndex)
        if panel.isMonitorMode {
            XCTAssertFalse(panel.showsFileList, "монитор открыт — списка под ним не видно")
        } else {
            XCTAssertTrue(panel.showsFileList)
        }
    }

    /// Щелчок мышью в терминал правой панели делает её активной — монитор (и всё, что идёт в
    /// активную панель) открывается там, куда щёлкнули. Раньше щелчок считался щелчком по
    /// спрятанному под терминалом списку, и активной оставалась другая панель.
    func test_щелчокВТерминал_панельСтановитсяАктивной() throws {
        split.rightPanelVC.openNewTerminalTab(directory: folder)
        settle()
        split.setActivePanel(.left)
        let term = try XCTUnwrap(terminal(in: split.rightPanelVC))
        let inWindow = term.convert(NSPoint(x: term.bounds.midX, y: term.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let click = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: inWindow, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
            NSApplication.shared.sendEvent(click)
        }
        XCTAssertTrue(split.rightPanelVC.isActivePanel, "щёлкнули в терминал справа — правая активна")
        XCTAssertEqual(keyboard()?.side, "right", "и клавиатура в этом терминале")

        split.toggleMonitorInActivePanel()
        XCTAssertTrue(split.rightPanelVC.isMonitorMode, "монитор — в панели, где щёлкнули")
    }

    /// Вид списка сменили, пока открыт терминал: список не встаёт ни под терминал, ни поверх.
    func test_сменаВидаПриТерминале_списокНеПоказывается() {
        let panel = split.leftPanelVC!
        panel.openNewTerminalTab(directory: folder)
        settle()
        XCTAssertFalse(panel.showsFileList, "первый вид пришёл следующим тактом — список спрятан")
        for mode in [ViewMode.brief, .thumbnails, .detailed] {
            panel.viewModel.state.viewMode = mode
            settle()
            XCTAssertTrue(panel.showsTerminal)
            XCTAssertFalse(panel.showsFileList, "вид \(mode) — список под терминалом не показан")
        }
    }
}

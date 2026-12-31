import AppKit
import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Кнопка «Fn» одна на две программы — Totum и выдвижную панель. Клавиатура у Mac тоже одна,
/// поэтому программы не должны спорить: включает клавиши та, что впереди, и она же возвращает.
@MainActor
final class FKeyModeTwoProgramsTests: XCTestCase {

    /// Одна программа: своя активность, свой центр уведомлений, запись того, что она сделала.
    private final class Program {
        var active = false
        var applied: [Bool] = []
        let center = NotificationCenter()
        private(set) var mode: FKeyModeManager!

        @MainActor
        init(store: UserDefaults, isDrawer: Bool, systemState: Bool = false) {
            mode = FKeyModeManager(store: store, isDrawer: isDrawer, center: center,
                                   isActive: { [unowned self] in self.active },
                                   systemState: { systemState },
                                   apply: { [unowned self] in self.applied.append($0) })
        }

        @MainActor
        func come() { active = true; center.post(name: NSApplication.didBecomeActiveNotification, object: nil) }
        @MainActor
        func leave() { active = false; center.post(name: NSApplication.didResignActiveNotification, object: nil) }
    }

    private var suite = ""
    private var store: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "test.fn.two.\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func test_включилиВПанели_включеноИВTotum() {
        let totum = Program(store: store, isDrawer: false), drawer = Program(store: store, isDrawer: true)
        totum.mode.syncOnLaunch(); drawer.mode.syncOnLaunch()
        drawer.come()
        drawer.mode.toggle()
        XCTAssertTrue(drawer.mode.isEnabled)
        XCTAssertEqual(drawer.applied.last, true, "панель впереди — клавиши сразу её")

        drawer.leave()
        XCTAssertEqual(drawer.applied.last, false, "ушли — клавиши снова системные")
        totum.come()
        XCTAssertTrue(totum.mode.isEnabled, "кнопка одна на обе программы")
        XCTAssertEqual(totum.applied.last, true)
    }

    func test_выключилиВTotum_выключеноИВПанели() {
        let totum = Program(store: store, isDrawer: false), drawer = Program(store: store, isDrawer: true)
        store.set(true, forKey: "fKeyMode")
        totum.mode.reload(); drawer.mode.reload()
        totum.mode.syncOnLaunch(); drawer.mode.syncOnLaunch()
        totum.come()
        totum.mode.toggle()
        totum.leave()
        drawer.come()
        XCTAssertFalse(drawer.mode.isEnabled)
        XCTAssertFalse(drawer.applied.contains(true), "выключенный режим клавиш не берёт")
    }

    /// Панель живёт в фоне всегда. Её запуск и выход не должны трогать клавиатуру, пока впереди
    /// Totum с включённым Fn, — иначе F5 вдруг снова стала бы яркостью.
    func test_панельВФоне_клавиатуруНеТрогает() {
        for enabled in [true, false] {
            store.set(enabled, forKey: "fKeyMode")
            let drawer = Program(store: store, isDrawer: true)
            drawer.mode.syncOnLaunch()
            drawer.mode.restoreSystemStateOnExit()
            XCTAssertEqual(drawer.applied, [], "Fn \(enabled)")
        }
    }

    func test_панельВыходитВпереди_возвращаетКакБыло() {
        let drawer = Program(store: store, isDrawer: true)
        drawer.mode.syncOnLaunch()
        drawer.come()
        drawer.mode.toggle()
        drawer.mode.restoreSystemStateOnExit()
        XCTAssertEqual(drawer.applied.last, false)
    }

    /// Человек, у которого F-клавиши обычные и без Totum, их и получает обратно.
    func test_возвращаетсяНастройкаЧеловека() {
        let drawer = Program(store: store, isDrawer: true, systemState: true)
        drawer.mode.syncOnLaunch()
        drawer.come()
        drawer.mode.toggle()
        drawer.leave()
        XCTAssertEqual(drawer.applied.last, true)
        // Запомнено один раз на обе программы: вторая не примет чужое включение за настройку.
        let totum = Program(store: store, isDrawer: false, systemState: false)
        totum.mode.syncOnLaunch()
        totum.come(); totum.leave()
        XCTAssertEqual(totum.applied.last, true)
    }

    /// Панель выехала поверх Totum: Totum отдаёт клавиши чуть позже, чем панель их взяла, и
    /// затирает её включение. Поэтому панель повторяет — но только если всё ещё впереди.
    func test_взялаКлавиши_повторяетЧерезМгновение() {
        store.set(true, forKey: "fKeyMode")
        let drawer = Program(store: store, isDrawer: true)
        drawer.mode.syncOnLaunch()
        drawer.come()
        XCTAssertEqual(drawer.applied, [true])
        wait(0.6)
        XCTAssertEqual(drawer.applied, [true, true])

        drawer.leave(); drawer.come(); drawer.leave()
        wait(0.6)
        XCTAssertEqual(drawer.applied.last, false, "ушли раньше — не повторять")
    }

    /// Панель спряталась, а программа осталась впереди (сменили рабочий стол): клавиши отдать,
    /// вернулась — взять снова.
    func test_панельСпряталасьИВернулась() {
        store.set(true, forKey: "fKeyMode")
        let drawer = Program(store: store, isDrawer: true)
        drawer.mode.syncOnLaunch()
        drawer.come()
        drawer.mode.focusLost()
        XCTAssertEqual(drawer.applied.last, false)
        drawer.mode.focusGained()
        XCTAssertEqual(drawer.applied.last, true)
    }

    func test_режимОбщийИНеКопируетсяПриПервомЗапуске() {
        XCTAssertTrue(SharedDefaults.keys.isSuperset(of: FKeyModeManager.sharedKeys))
        let copied = DrawerFirstRun.settingsToImport(host: ["fKeyMode": true, "showHiddenFiles": true], own: [:])
        XCTAssertNil(copied["fKeyMode"])
        XCTAssertNotNil(copied["showHiddenFiles"])
    }
}

/// Куда открыть терминал, когда панель одна.
@MainActor
final class TerminalPlacementTests: XCTestCase {

    func test_уОднойПанелиНетЛевойИПравой() {
        XCTAssertEqual(TerminalPlacement.offered(singlePanel: true), [.bottom, .activePanel])
        XCTAssertEqual(TerminalPlacement.offered(singlePanel: false),
                       [.bottom, .activePanel, .leftPanel, .rightPanel])
    }

    /// В настройках стоит «Правая панель», а панель одна — терминал не должен открыться в
    /// спрятанной.
    func test_правойПанелиНет_терминалВЕдинственной() {
        XCTAssertEqual(TerminalPlacement.rightPanel.side(active: .left, singlePanel: true), .left)
        XCTAssertEqual(TerminalPlacement.rightPanel.side(active: .left, singlePanel: false), .right)
        XCTAssertEqual(TerminalPlacement.leftPanel.side(active: .right, singlePanel: false), .left)
        XCTAssertEqual(TerminalPlacement.activePanel.side(active: .right, singlePanel: false), .right)
        XCTAssertNil(TerminalPlacement.bottom.side(active: .left, singlePanel: true))
    }

    func test_менюЗоветВыбранноеМесто() throws {
        var picked: [TerminalPlacement] = []
        let menu = TerminalPlacement.menu(singlePanel: true) { picked.append($0) }
        XCTAssertEqual(menu.items.map(\.title), [L("settings.terminalPlacement.bottom"),
                                                 L("settings.terminalPlacement.activePanel")])
        for item in menu.items {
            _ = try XCTUnwrap(item.target as? NSObject).perform(try XCTUnwrap(item.action), with: item)
        }
        XCTAssertEqual(picked, [.bottom, .activePanel])
    }
}

/// «Fn» и «Терминал» внизу туннеля выдвижной панели.
@MainActor
final class TunnelBottomButtonsTests: XCTestCase {

    private static let keys = ["dividerOffsetY", "dividerIconSpacing", "quickLinksGap", "terminalPlacement",
                               "centerDividerWidth", "dividerShowLabels", "dividerShowQuickLinks"]
    private var saved: [String: Any?] = [:]

    override func setUp() {
        super.setUp()
        let d = UserDefaults.standard
        for key in Self.keys { saved[key] = d.object(forKey: key) }
        d.set(0.0, forKey: "dividerOffsetY"); d.set(4.0, forKey: "dividerIconSpacing")
        d.set(6.0, forKey: "quickLinksGap"); d.set(150.0, forKey: "centerDividerWidth")
        d.set(true, forKey: "dividerShowLabels"); d.set(true, forKey: "dividerShowQuickLinks")
    }

    override func tearDown() {
        let d = UserDefaults.standard
        for key in Self.keys {
            if let value = saved[key] ?? nil { d.set(value, forKey: key) } else { d.removeObject(forKey: key) }
        }
        super.tearDown()
    }

    private func tunnel(bottom: Bool, drop: TunnelDropState) -> CenterDividerView {
        CenterDividerView(activePanelPath: NSHomeDirectory(), isLeftPanelActive: true, splitRatio: 0.5,
                          onSwap: {}, onCopy: {}, onMove: {}, onDelete: {},
                          onMkdir: {}, onView: {}, onEdit: {}, onQuickLink: { _ in },
                          singlePanel: true, bottomButtons: bottom, drop: drop)
    }

    /// Рамки кнопок операций в туннеле этой высоты.
    private func actions(height: CGFloat, bottom: Bool) -> [CGRect] {
        let drop = TunnelDropState()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 150, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = TunnelDropHostingView(rootView: tunnel(bottom: bottom, drop: drop))
        hosting.frame = window.contentView!.bounds
        window.contentView!.addSubview(hosting)
        for _ in 0..<4 {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        defer { window.close() }
        return drop.actionSlots
    }

    /// Место под две кнопки отнимается у остальных: что не влезло, уходит в «Ещё», а не
    /// прячется под нижними кнопками.
    func test_нижниеКнопкиНеПерекрываютОстальные() throws {
        let height: CGFloat = 330
        let without = actions(height: height, bottom: false), with = actions(height: height, bottom: true)
        XCTAssertFalse(with.isEmpty)
        XCTAssertLessThan(with.count, without.count, "часть операций ушла в «Ещё»")
        XCTAssertLessThan(try XCTUnwrap(with.last).maxY, height - 44, "ниже — место Fn и терминала")
    }

    func test_вВысокомТуннелеВсёНаМесте() {
        XCTAssertEqual(actions(height: 900, bottom: true).count, actions(height: 900, bottom: false).count)
    }

    func test_толькоУВыдвижнойПанели() {
        XCTAssertTrue(MainWindowRole.drawer.tunnelHasBottomButtons)
        XCTAssertFalse(MainWindowRole.main.tunnelHasBottomButtons, "у главного окна они в нижней полосе")
    }

    /// Картинки — в FCXL_LOOK_DIR, посмотреть глазами: обе темы, широкий и узкий, Fn включён и нет.
    func test_картинкиНижнихКнопок() throws {
        guard let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] else { return }
        for (theme, scheme, look) in [("тёмный", ColorScheme.dark, NSAppearance.Name.darkAqua), ("светлый", .light, .aqua)] {
            for (width, height) in [(20.0, 560.0), (36.0, 560.0), (42.0, 560.0), (60.0, 560.0), (105.0, 560.0),
                                    (125.0, 560.0), (150.0, 560.0), (150.0, 330.0), (240.0, 560.0)] {
                for on in [true, false] {
                    UserDefaults.standard.set(width, forKey: "centerDividerWidth")
                    let store = UserDefaults(suiteName: "test.fn.look")!
                    defer { store.removePersistentDomain(forName: "test.fn.look") }
                    store.set(on, forKey: "fKeyMode")
                    var view = tunnel(bottom: true, drop: TunnelDropState())
                    view.keyMode = FKeyModeManager(store: store, isDrawer: true, center: NotificationCenter(),
                                                   isActive: { false }, systemState: { false }, apply: { _ in })
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                          styleMask: [.borderless], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.appearance = NSAppearance(named: look)
                    window.backgroundColor = scheme == .dark ? NSColor(white: 0.15, alpha: 1) : NSColor(white: 0.93, alpha: 1)
                    let hosting = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
                    hosting.frame = window.contentView!.bounds
                    window.contentView!.addSubview(hosting)
                    for _ in 0..<3 {
                        hosting.layoutSubtreeIfNeeded()
                        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
                    }
                    let content = window.contentView!
                    let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                    content.cacheDisplay(in: content.bounds, to: rep)
                    let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath:
                        "\(dir)/низ-туннеля-\(theme)-\(Int(width))x\(Int(height))-\(on ? "вкл" : "выкл").png"))
                    window.close()
                }
            }
        }
    }
}

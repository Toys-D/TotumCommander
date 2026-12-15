import AppKit
import XCTest
@testable import TotumComXLApp

/// Щипок на настоящей панели: событие идёт от того, что под пальцами, вверх по цепочке, как
/// от трекпада, — в каждом из трёх видов.
@MainActor
final class ListPinchLiveTests: XCTestCase {

    private var folder = ""
    private var split: MainSplitViewController!
    private var window: NSWindow!
    private var models: [PanelViewModel] = []
    private let keys = [PanelAppearanceSettings.listFontSizeKey, PanelAppearanceSettings.iconScaleKey,
                        PanelAppearanceSettings.listRowHeightKey, PanelAppearanceSettings.thumbnailSizeKey,
                        ThumbnailGrid.columnsKey, ThumbnailGrid.rowsKey]
    private var saved: [String: Any] = [:]

    override func setUpWithError() throws {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.removeObject(forKey: key) }
        folder = NSTemporaryDirectory() + "щипок-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for index in 0..<30 {
            FileManager.default.createFile(atPath: folder + "/файл-\(index).txt", contents: Data("x".utf8))
        }
        func vm(_ side: String) -> PanelViewModel {
            PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                           pathDefaultsKey: "test.pinch.\(side).\(UUID().uuidString)",
                           viewModeDefaultsKey: "test.pinch.\(side).mode.\(UUID().uuidString)",
                           showHiddenFiles: false)
        }
        models = [vm("left"), vm("right")]
        split = MainSplitViewController(
            leftPanel: models[0], rightPanel: models[1],
            leftTabs: PanelTabsViewModel(panelKey: "test.pinch.l.\(UUID().uuidString)", initialPath: folder),
            rightTabs: PanelTabsViewModel(panelKey: "test.pinch.r.\(UUID().uuidString)", initialPath: folder))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = split
        split.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 800, height: 600))
        settle()
    }

    override func tearDown() {
        // Щипок не должен остаться текущим событием программы для следующих тестов.
        if let neutral = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                            timestamp: 0, windowNumber: 0, context: nil,
                                            subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(neutral, atStart: true)
            _ = NSApp.nextEvent(matching: .applicationDefined, until: Date(), inMode: .default, dequeue: true)
        }
        for model in models { model.stopWatching() }
        window.contentViewController = nil
        window.close()
        try? FileManager.default.removeItem(atPath: folder)
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        super.tearDown()
    }

    private func settle(_ seconds: TimeInterval = 0.15) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func magnify(_ value: Double, phase: Int64) -> NSEvent {
        let cg = CGEvent(source: nil)!
        cg.type = CGEventType(rawValue: 29)!
        cg.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)
        cg.setDoubleValueField(CGEventField(rawValue: 113)!, value: value)
        cg.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)
        return NSEvent(cgEvent: cg)!
    }

    /// Щипок над серединой списка левой панели. Как у трекпада: кому отдать жест, окно решает
    /// один раз, в начале, по тому, что под пальцами, и всё продолжение шлёт туда же.
    private func pinch(_ total: Double, steps: Int = 10) throws {
        let list = try XCTUnwrap(listView(in: split.leftPanelVC.view), "список не найден")
        let middle = list.convert(NSPoint(x: list.visibleRect.midX, y: list.visibleRect.midY), to: nil)
        let began = magnify(0, phase: 1)
        // Окно ищет цель, пока щипок — текущее событие программы.
        NSApp.postEvent(began, atStart: true)
        let current = NSApp.nextEvent(matching: .magnify, until: Date(), inMode: .default, dequeue: true)
        XCTAssertEqual(NSApp.currentEvent?.type, .magnify, "щипок — текущее событие")
        let content = try XCTUnwrap(window.contentView)
        let target = try XCTUnwrap(content.hitTest(content.convert(middle, from: nil)))
        target.magnify(with: current ?? began)
        for _ in 0..<steps {
            target.magnify(with: magnify(total / Double(steps), phase: 2))
            settle(0.02)
        }
        target.magnify(with: magnify(0, phase: 4))
        settle()
    }

    private func listView(in view: NSView) -> NSView? {
        if view is PanelNSTableView || view is BriefCollectionView || view is ThumbnailsCollectionView,
           !view.isHiddenOrHasHiddenAncestor, view.visibleRect.height > 0 { return view }
        for sub in view.subviews { if let found = listView(in: sub) { return found } }
        return nil
    }

    private func number(_ key: String) -> Double? { UserDefaults.standard.object(forKey: key) as? Double }

    func test_подробный_развестиПальцы_крупнее() throws {
        models[0].viewMode = .detailed
        settle()
        try pinch(0.5)
        XCTAssertEqual(number(PanelAppearanceSettings.listFontSizeKey), 18)
        XCTAssertGreaterThan(number(PanelAppearanceSettings.listRowHeightKey) ?? 0, 26)
        // И второй щипок после перестройки списка — тоже работает.
        try pinch(-0.3)
        XCTAssertLessThan(number(PanelAppearanceSettings.listFontSizeKey) ?? 99, 18)
    }

    func test_краткий_развестиПальцы_крупнее() throws {
        models[0].viewMode = .brief
        settle()
        try pinch(0.5)
        XCTAssertEqual(number(PanelAppearanceSettings.listFontSizeKey), 18)
        try pinch(-0.3)
        XCTAssertLessThan(number(PanelAppearanceSettings.listFontSizeKey) ?? 99, 18)
    }

    func test_значки_развестиПальцы_крупнее() throws {
        models[0].viewMode = .thumbnails
        settle()
        try pinch(0.5)
        XCTAssertEqual(number(PanelAppearanceSettings.thumbnailSizeKey), 150)
        try pinch(-0.3)
        XCTAssertLessThan(number(PanelAppearanceSettings.thumbnailSizeKey) ?? 999, 150)
    }
}

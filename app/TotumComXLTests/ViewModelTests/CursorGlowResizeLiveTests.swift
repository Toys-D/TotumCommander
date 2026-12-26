import AppKit
import XCTest
@testable import TotumComXLApp

/// Мягкий курсор (свечение под значком) на настоящей панели: окно растянули, значки
/// перестроились — свечение должно остаться под своим значком, а не там, где он стоял раньше.
@MainActor
final class CursorGlowResizeLiveTests: XCTestCase {

    private var folder = ""
    private var split: MainSplitViewController!
    private var window: NSWindow!
    private var models: [PanelViewModel] = []
    private let keys = [PanelAppearanceSettings.beautyModeEnabledKey,
                        PanelAppearanceSettings.beautyModeEnabledLightKey,
                        PanelAppearanceSettings.beautyModeEnabledDarkKey,
                        PanelAppearanceSettings.thumbnailSizeKey,
                        ThumbnailGrid.columnsKey, ThumbnailGrid.rowsKey]
    private var saved: [String: Any] = [:]

    override func setUpWithError() throws {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.removeObject(forKey: key) }
        for key in [PanelAppearanceSettings.beautyModeEnabledKey, PanelAppearanceSettings.beautyModeEnabledLightKey,
                    PanelAppearanceSettings.beautyModeEnabledDarkKey] {
            UserDefaults.standard.set(true, forKey: key)
        }
        folder = NSTemporaryDirectory() + "свечение-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for index in 0..<60 {
            FileManager.default.createFile(atPath: folder + "/файл-\(index).txt", contents: Data("x".utf8))
        }
        func vm(_ side: String) -> PanelViewModel {
            PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                           pathDefaultsKey: "test.glow.\(side).\(UUID().uuidString)",
                           viewModeDefaultsKey: "test.glow.\(side).mode.\(UUID().uuidString)",
                           showHiddenFiles: false)
        }
        models = [vm("left"), vm("right")]
        split = MainSplitViewController(
            leftPanel: models[0], rightPanel: models[1],
            leftTabs: PanelTabsViewModel(panelKey: "test.glow.l.\(UUID().uuidString)", initialPath: folder),
            rightTabs: PanelTabsViewModel(panelKey: "test.glow.r.\(UUID().uuidString)", initialPath: folder))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = split
        split.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 800, height: 600))
        // Курсор ставят на строку прочитанной папки: пока её нет, он остаётся на «..».
        let limit = Date().addingTimeInterval(10)
        while Date() < limit, models.contains(where: { $0.items.count <= 60 }) { settle(0.05) }
        settle()
    }

    override func tearDown() {
        for model in models { model.stopWatching() }
        window.contentViewController = nil
        window.close()
        try? FileManager.default.removeItem(atPath: folder)
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        super.tearDown()
    }

    private func settle(_ seconds: TimeInterval = 0.2) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T, !view.isHiddenOrHasHiddenAncestor, view.visibleRect.height > 0 { return match }
        for sub in view.subviews { if let found = find(type, in: sub) { return found } }
        return nil
    }

    /// Курсор на `index`, окно `from` → `to`: свечение под клеткой курсора до и после.
    /// `underName` — в «Эскизах» свечение, как в Finder, лежит не на всю клетку, а под строками
    /// имени: внутри клетки курсора, в её нижней половине.
    private func glowFollows<T: NSCollectionView>(_ type: T.Type, mode: ViewMode, index: Int,
                                                  from: NSSize, to: NSSize, underName: Bool = false,
                                                  glow: (T) -> NSRect?) throws {
        func check(_ shown: NSRect?, cell: NSRect, flipped: Bool, _ message: String) {
            guard underName else { XCTAssertEqual(shown, cell, message); return }
            guard let shown else { XCTFail(message + ": свечения нет"); return }
            XCTAssertTrue(cell.contains(shown), message + ": \(shown) не внутри клетки \(cell)")
            XCTAssertLessThan(shown.height, cell.height / 2, message + ": свечение — только под именем")
            let lower = flipped ? shown.midY > cell.midY : shown.midY < cell.midY
            XCTAssertTrue(lower, message + ": свечение в нижней половине клетки, под именем")
        }
        window.setContentSize(from)
        models[0].viewMode = mode
        settle()
        models[0].setCursor(index: index)
        settle()
        XCTAssertEqual(models[0].cursorIndex, index, "курсор не встал — дальше проверять нечего")
        let list = try XCTUnwrap(find(type, in: split.leftPanelVC.view), "список не найден")
        let before = list.frameForItem(at: index)
        check(glow(list), cell: before, flipped: list.isFlipped, "до растягивания свечение под курсором")

        window.setContentSize(to)
        settle()
        // Окно проверки не показано на экране, и краткий вид в нём сам клетки не
        // перекладывает — просим переложить, как это происходит в показанном окне.
        list.collectionViewLayout?.invalidateLayout()
        list.layoutSubtreeIfNeeded()
        let after = list.frameForItem(at: index)
        XCTAssertNotEqual(after, before, "клетка курсора должна переехать — иначе проверка ничего не проверяет")
        check(glow(list), cell: after, flipped: list.isFlipped, "после растягивания свечение там же, где клетка курсора")
    }

    func test_значки_растянулиВширь_свечениеНаКлеткеКурсора() throws {
        try glowFollows(ThumbnailsCollectionView.self, mode: .thumbnails, index: 9,
                        from: NSSize(width: 800, height: 600), to: NSSize(width: 1500, height: 600),
                        underName: true) {
            $0.cursorGlowFrame
        }
    }

    func test_краткий_растянулиВвысь_свечениеНаКлеткеКурсора() throws {
        try glowFollows(BriefCollectionView.self, mode: .brief, index: 25,
                        from: NSSize(width: 800, height: 400), to: NSSize(width: 800, height: 900)) {
            $0.cursorGlowFrame
        }
    }
}

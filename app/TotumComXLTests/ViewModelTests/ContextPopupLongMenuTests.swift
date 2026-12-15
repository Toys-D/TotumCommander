import AppKit
import XCTest

@testable import TotumComXLApp

/// Длинное меню программы (сотни шрифтов): окно не выше экрана, строки прокручиваются, и
/// появляются они разом, а не по одной несколько секунд.
@MainActor
final class ContextPopupLongMenuTests: XCTestCase {

    private var window: NSWindow!

    override func tearDown() {
        ContextPopupMenuController.shared.dismiss()
        window?.orderOut(nil)
        window = nil
        super.tearDown()
    }

    private func anchor() -> NSView {
        window = NSWindow(contentRect: NSRect(x: 200, y: 400, width: 300, height: 200),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let button = NSView(frame: NSRect(x: 20, y: 80, width: 120, height: 24))
        window.contentView?.addSubview(button)
        return button
    }

    private func longMenu(count: Int, current: Int? = nil) -> NSMenu {
        let menu = NSMenu()
        for i in 0..<count {
            menu.addStyledItem(title: "Шрифт \(i)", symbolName: i == current ? "checkmark" : "") {}
            if i == current { menu.items.last?.identifier = ContextPopupMenuController.currentItemID }
        }
        return menu
    }

    func test_окноНеВышеЭкрана() throws {
        let button = anchor()
        ContextPopupMenuController.shared.show(longMenu(count: 600), below: button)
        let panel = try XCTUnwrap(ContextPopupMenuController.shared.openMenuWindow)
        // И не вырастает обратно, когда строки разложатся и проявятся.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        let screen = try XCTUnwrap(panel.screen ?? NSScreen.main)
        XCTAssertLessThanOrEqual(panel.frame.height, screen.visibleFrame.height, "меню умещается в экран")
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame), "и целиком на экране")
        XCTAssertTrue(ContextPopupMenuController.shared.openMenuScrolls, "строки прокручиваются")
        XCTAssertEqual(ContextPopupMenuController.shared.openMenuRows.count, 600, "все строки на месте")
    }

    func test_короткоеМенюКакБыло() throws {
        let button = anchor()
        ContextPopupMenuController.shared.show(longMenu(count: 5), below: button)
        XCTAssertFalse(ContextPopupMenuController.shared.openMenuScrolls)
        let panel = try XCTUnwrap(ContextPopupMenuController.shared.openMenuWindow)
        XCTAssertLessThan(panel.frame.height, 300)
    }

    /// Строки проявляются сверху вниз, но последняя — не позже трети секунды: на шестистах
    /// строках прежний шаг растягивал появление на десять секунд, и меню мигало.
    func test_появлениеНеДольшеТретиСекунды() {
        XCTAssertEqual(ContextPopupMenuController.revealDelay(forIndex: 0), 0)
        XCTAssertEqual(ContextPopupMenuController.revealDelay(forIndex: 1), 0.016, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(ContextPopupMenuController.revealDelay(forIndex: 599), 0.33)
    }

    /// Выбранный пункт глубоко в списке — меню открывается с ним на виду.
    func test_выбранныйПунктНаВиду() throws {
        let button = anchor()
        ContextPopupMenuController.shared.show(longMenu(count: 600, current: 420), below: button)
        XCTAssertEqual(ContextPopupMenuController.shared.openMenuScrollTarget, 420)
    }

    /// Как выглядит прокручиваемое меню с выбранным пунктом в середине — в обеих темах.
    func test_видДлинногоМеню() throws {
        let folder = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] ?? NSTemporaryDirectory()
        for (theme, name) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            let button = anchor()
            NSApp.appearance = NSAppearance(named: name)
            defer { NSApp.appearance = nil }
            ContextPopupMenuController.shared.show(longMenu(count: 300, current: 150), below: button)
            let panel = try XCTUnwrap(ContextPopupMenuController.shared.openMenuWindow)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
            let view = try XCTUnwrap(panel.contentView)
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder + "/длинное-меню-\(theme).png"))
            ContextPopupMenuController.shared.dismiss()
            window.orderOut(nil)
        }
    }
}

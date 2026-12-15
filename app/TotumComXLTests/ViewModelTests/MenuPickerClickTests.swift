import AppKit
import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Выпадающий список программы открывается щелчком в любом месте кнопки, а не только по
/// стрелкам.
///
/// Окна настроек и диалогов таскаются за фон (`isMovableByWindowBackground`). Вид, который
/// отвечает «за меня можно тащить окно», щелчка не получает вовсе: система начинает тащить
/// окно. Кнопка списка так и отвечала — и щелчок по её названию уходил в перетаскивание.
/// Сами щелчки мышью здесь не послать: тесты идут в фоне, а в неглавной программе первый
/// щелчок система тратит на то, чтобы сделать её главной.
@MainActor
final class MenuPickerClickTests: XCTestCase {

    private var window: NSWindow!

    override func tearDown() {
        ContextPopupMenuController.shared.dismiss()
        window?.orderOut(nil)
        window = nil
        super.tearDown()
    }

    private struct Page: View {
        @State var choice = "один"
        var body: some View {
            Form {
                Section("Раздел") {
                    LabeledContent("Подпись") {
                        FCXLDialogMenuPicker(items: ["один", "два", Self.long], selection: $choice, title: { $0 })
                    }
                }
            }
            .formStyle(.grouped)
        }
        static let long = "очень длинное название пункта"
    }

    private func chip() throws -> NSView {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 240),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Как у окна настроек и у всех диалогов программы.
        window.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: Page())
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        func find(_ view: NSView) -> NSView? {
            if String(describing: type(of: view)).contains("ClickThroughHost") { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(host), "кнопка списка на месте")
    }

    func test_заКнопкуСпискаОкноНеТаскается() throws {
        let button = try chip()
        XCTAssertFalse(button.mouseDownCanMoveWindow,
                       "щелчок по названию должен открывать список, а не тащить окно")
        let box = button.convert(button.bounds, to: nil)
        for (place, x) in [("отступ", box.minX + 3), ("название", box.minX + 22), ("стрелки", box.maxX - 8)] {
            let hit = window.contentView?.superview?.hitTest(NSPoint(x: x, y: box.midY))
            XCTAssertTrue(hit === button, "щелчок «\(place)» достаётся кнопке")
        }
    }

    func test_щелчокОткрываетСписок() throws {
        let button = try chip()
        let box = button.convert(button.bounds, to: nil)
        let down = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: box.minX + 22, y: box.midY), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        button.mouseDown(with: down)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertNotNil(ContextPopupMenuController.shared.openMenuWindow)
        XCTAssertEqual(ContextPopupMenuController.shared.openMenuRows.map(\.title), ["один", "два", Page.long])
    }

    /// Выбрали пункт с названием длиннее — кнопка растёт вместе с ним, и стрелки остаются
    /// в той части, что ловит щелчок.
    func test_послеДлинногоВыбораСтрелкиЛовятЩелчок() throws {
        let button = try chip()
        let narrow = button.frame.width
        let menuItems = { ContextPopupMenuController.shared.openMenuRows }
        button.mouseDown(with: try click(on: button, atX: 22))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertEqual(menuItems().count, 3)
        let last = try XCTUnwrap(menuItems().last)
        NSApp.sendAction(try XCTUnwrap(last.action), to: last.target, from: last)
        ContextPopupMenuController.shared.dismiss()
        for _ in 0..<4 {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        XCTAssertGreaterThan(button.fittingSize.width, narrow + 50, "выбран длинный пункт")
        XCTAssertGreaterThanOrEqual(button.frame.width + 0.5, button.fittingSize.width,
                                    "рамка кнопки вмещает всё её содержимое")
        let box = button.convert(button.bounds, to: nil)
        let hit = window.contentView?.superview?.hitTest(NSPoint(x: box.maxX - 8, y: box.midY))
        XCTAssertTrue(hit === button, "щелчок по стрелкам достаётся кнопке")
    }

    /// Окно настроек не главное — первый же щелчок по списку открывает его, а не уходит
    /// на то, чтобы сделать окно главным.
    func test_первыйЩелчокНеТеряется() throws {
        let button = try chip()
        XCTAssertTrue(button.acceptsFirstMouse(for: nil))
    }

    /// Щелчок идёт через окно, как настоящий: по всей ширине кнопки, название включая.
    /// Поверх названия система кладёт свой слой работы с текстом, и раньше щелчок по
    /// названию доставался ему — список открывался только по краям и по стрелкам.
    /// (Прочие проверки зовут `mouseDown` кнопки напрямую и этого не видели.)
    func test_щелчокЧерезОкноПоВсейШирине() throws {
        let button = try chip()
        // Окну вне экрана система щелчков не раздаёт вовсе.
        window.orderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        let box = button.convert(button.bounds, to: nil)
        var missed: [Int] = []
        for dx in stride(from: 2.0, through: box.width - 2, by: 6) {
            ContextPopupMenuController.shared.dismiss()
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: box.minX + dx, y: box.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            if ContextPopupMenuController.shared.openMenuWindow == nil { missed.append(Int(dx)) }
        }
        XCTAssertEqual(missed, [], "щелчок в этих точках кнопки не открыл список")
    }

    private func click(on button: NSView, atX dx: CGFloat) throws -> NSEvent {
        let box = button.convert(button.bounds, to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: box.minX + dx, y: box.midY), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
}

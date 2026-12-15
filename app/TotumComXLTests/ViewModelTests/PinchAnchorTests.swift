import AppKit
import XCTest
@testable import TotumComXLApp

/// Пока щипок меняет размер, строка под пальцами остаётся на месте.
@MainActor
final class PinchAnchorTests: XCTestCase {

    private final class Rows: NSView {
        var height: CGFloat = 20
        override var isFlipped: Bool { true }
        func frame(of row: Int) -> NSRect { NSRect(x: 0, y: CGFloat(row) * height, width: 100, height: height) }
    }

    private func settle() {
        let done = expectation(description: "очередь")
        DispatchQueue.main.async { DispatchQueue.main.async { done.fulfill() } }
        wait(for: [done], timeout: 1)
    }

    func test_строкаПодПальцамиОстаётсяНаМесте() {
        let rows = Rows(frame: NSRect(x: 0, y: 0, width: 100, height: 2000))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 200))
        scroll.documentView = rows
        rows.scroll(NSPoint(x: 0, y: 400))
        var anchor = PinchAnchor(axis: .vertical)
        anchor.note(at: NSPoint(x: 10, y: 505), began: true, in: rows,
                    itemAt: { Int($0.y / rows.height) }, frameOf: rows.frame(of:))
        // Строки стали вдвое выше.
        rows.height = 40
        rows.setFrameSize(NSSize(width: 100, height: 4000))
        anchor.restore(in: rows, count: { 100 }, frameOf: rows.frame(of:))
        settle()
        XCTAssertEqual(scroll.contentView.bounds.origin.y, 1020 - 110, "середина строки 25 — там же, где была")
    }

    func test_послеЩипкаСписокНеДёргает() {
        let rows = Rows(frame: NSRect(x: 0, y: 0, width: 100, height: 2000))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 200))
        scroll.documentView = rows
        rows.scroll(NSPoint(x: 0, y: 400))
        let anchor = PinchAnchor(axis: .vertical)
        anchor.restore(in: rows, count: { 100 }, frameOf: rows.frame(of:))
        settle()
        XCTAssertEqual(scroll.contentView.bounds.origin.y, 400, "без щипка перестройка списка не двигает его")
    }
}

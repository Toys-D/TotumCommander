import AppKit
import XCTest
@testable import TotumComXLApp

/// Поиск в терминале: строки буфера → совпадения с колонками в клетках, с какого начать, куда
/// прокрутить. Строки — как их отдаёт SwiftTerm: клетка — один знак, пустая клетка — `\0`.
final class TerminalTextSearchTests: XCTestCase {

    func test_rowsFromBuffer_oneStringPerRowKeepingEmptyOnes() {
        let data = Data("first\n\nthird\n".utf8)
        XCTAssertEqual(TerminalTextSearch.rows(fromBuffer: data), ["first", "", "third"])
    }

    func test_matches_rowColumnAndWidthInCells() {
        let found = TerminalTextSearch.matches(of: "log", in: ["cat log.txt", "", "blog"])
        XCTAssertEqual(found, [TerminalMatch(row: 0, column: 4, width: 3),
                               TerminalMatch(row: 2, column: 1, width: 3)])
    }

    func test_matches_ignoreCaseInCyrillicToo() {
        let found = TerminalTextSearch.matches(of: "папка", in: ["Папка и ПАПКА"])
        XCTAssertEqual(found.map(\.column), [0, 8])
    }

    func test_matches_severalInOneRowWithoutOverlap() {
        XCTAssertEqual(TerminalTextSearch.matches(of: "aa", in: ["aaaaa"]).map(\.column), [0, 2])
    }

    /// Пустые клетки посреди строки (табуляция, сдвиг курсора) на экране — пробелы.
    func test_matches_emptyCellsAreSpaces() {
        let found = TerminalTextSearch.matches(of: "a  b", in: ["a\0\0b"])
        XCTAssertEqual(found, [TerminalMatch(row: 0, column: 0, width: 4)])
    }

    /// Широкий знак занимает две клетки, вторая — пустая: её нет в тексте, но колонки считаются.
    func test_matches_wideCharactersTakeTwoCells() {
        let found = TerminalTextSearch.matches(of: "界x", in: ["世\0界\0x"])
        XCTAssertEqual(found, [TerminalMatch(row: 0, column: 2, width: 3)])
    }

    func test_matches_emojiTakesTwoCells() {
        let found = TerminalTextSearch.matches(of: "ok", in: ["😀\0ok"])
        XCTAssertEqual(found, [TerminalMatch(row: 0, column: 2, width: 2)])
    }

    func test_matches_emptyQueryFindsNothing() {
        XCTAssertEqual(TerminalTextSearch.matches(of: "", in: ["что-то"]), [])
    }

    func test_matches_stopAtLimit() {
        let rows = Array(repeating: "x x x", count: 10)
        XCTAssertEqual(TerminalTextSearch.matches(of: "x", in: rows, limit: 7).count, 7)
    }

    /// Начинаем с ближайшего к низу экрана совпадения, что не ниже него: свежий вывод — внизу.
    func test_startIndex_lastMatchNotBelowTheScreen() {
        let found = [TerminalMatch(row: 2, column: 0, width: 1),
                     TerminalMatch(row: 10, column: 0, width: 1),
                     TerminalMatch(row: 40, column: 0, width: 1)]
        XCTAssertEqual(TerminalTextSearch.startIndex(in: found, visibleBottom: 30), 1)
        XCTAssertEqual(TerminalTextSearch.startIndex(in: found, visibleBottom: 40), 2)
        XCTAssertEqual(TerminalTextSearch.startIndex(in: found, visibleBottom: 1), 0, "всё ниже — первое")
        XCTAssertNil(TerminalTextSearch.startIndex(in: [], visibleBottom: 5))
    }

    func test_scrollTarget_onlyWhenRowIsOffScreenAndCentred() {
        XCTAssertNil(TerminalTextSearch.scrollTarget(toShow: 15, top: 10, rows: 20, total: 100))
        XCTAssertEqual(TerminalTextSearch.scrollTarget(toShow: 50, top: 10, rows: 20, total: 100), 40)
        XCTAssertEqual(TerminalTextSearch.scrollTarget(toShow: 3, top: 60, rows: 20, total: 100), 0)
        XCTAssertEqual(TerminalTextSearch.scrollTarget(toShow: 95, top: 10, rows: 20, total: 100), 80)
    }

    func test_rects_onlyVisibleRowsMarkingTheCurrentOne() {
        let found = [TerminalMatch(row: 5, column: 2, width: 3),
                     TerminalMatch(row: 12, column: 0, width: 1),
                     TerminalMatch(row: 40, column: 0, width: 1)]
        let rects = TerminalTextSearch.rects(for: found, current: 1, top: 4, rows: 10,
                                             cell: CGSize(width: 7, height: 15))
        XCTAssertEqual(rects.map(\.rect), [CGRect(x: 14, y: 15, width: 21, height: 15),
                                           CGRect(x: 0, y: 120, width: 7, height: 15)])
        XCTAssertEqual(rects.map(\.isCurrent), [false, true])
    }
}

/// Поиск в живом виде терминала: текст подан прямо в эмулятор, без оболочки.
@MainActor
final class TerminalSearchControllerTests: XCTestCase {

    private var window: NSWindow!
    private var terminal: SearchableTerminalView!
    private var search: TerminalSearchController!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        terminal = SearchableTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        window.contentView?.addSubview(terminal)
        search = TerminalSearchController(terminalView: terminal)
    }

    override func tearDown() {
        search = nil
        terminal?.removeFromSuperview()
        window?.close()
        super.tearDown()
    }

    private func show(_ lines: [String]) {
        terminal.feed(text: lines.joined(separator: "\r\n") + "\r\n")
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    func test_typing_highlightsEveryMatchAndCountsFromTheBottom() {
        show(["alpha one", "beta", "alpha two"])
        search.search("ALPHA")
        XCTAssertEqual(search.result, ViewerFindResult(count: 2, position: 2))
        XCTAssertEqual(search.overlay.marks.count, 2)
        XCTAssertEqual(search.overlay.marks.filter(\.isCurrent).count, 1)
    }

    func test_nextAndPrevious_goRoundTheMatches() {
        show(["alpha", "alpha", "alpha"])
        search.search("alpha")
        XCTAssertEqual(search.result.position, 3)
        search.next()
        XCTAssertEqual(search.result.position, 1, "после последнего — снова первое")
        search.previous()
        XCTAssertEqual(search.result.position, 3)
        search.previous()
        XCTAssertEqual(search.result.position, 2)
    }

    func test_nothingFound_countsZero() {
        show(["alpha"])
        search.search("omega")
        XCTAssertEqual(search.result, ViewerFindResult(count: 0, position: 0))
        XCTAssertTrue(search.overlay.marks.isEmpty)
    }

    func test_matchInHistory_scrollsTerminalToIt() throws {
        show(["needle"] + (1...200).map { "line \($0)" })
        let rows = terminal.getTerminal().rows
        XCTAssertGreaterThan(terminal.getTerminal().buffer.yDisp, 0, "вывод уехал вверх")

        search.search("needle")

        let top = terminal.getTerminal().buffer.yDisp
        let row = try XCTUnwrap(search.currentMatch).row
        XCTAssertTrue((top..<top + rows).contains(row), "найденное видно на экране")
        XCTAssertEqual(search.overlay.marks.filter(\.isCurrent).count, 1)
    }

    func test_newOutput_isSearchedToo() {
        show(["alpha"])
        search.search("alpha")
        XCTAssertEqual(search.result.count, 1)
        show(["alpha again"])
        search.contentChanged()
        spin(0.4)
        XCTAssertEqual(search.result.count, 2)
        XCTAssertEqual(search.result.position, 1, "показанное совпадение не прыгает")
    }

    func test_clear_removesHighlights() {
        show(["alpha"])
        search.search("alpha")
        search.clear()
        XCTAssertEqual(search.result, ViewerFindResult())
        XCTAssertTrue(search.overlay.marks.isEmpty)
        XCTAssertEqual(search.query, "")
    }

    func test_overlayDoesNotCatchTheMouse() {
        XCTAssertTrue(search.overlay.superview === terminal)
        XCTAssertNil(search.overlay.hitTest(NSPoint(x: 10, y: 10)))
    }

    /// Рамка совпадения ложится на сами буквы: колонка × ширина клетки, строка × высота.
    func test_marksSitOnTheLetters() throws {
        show(["xx needle"])
        search.search("needle")
        let mark = try XCTUnwrap(search.overlay.marks.first)
        let cell = search.cellSize
        XCTAssertGreaterThan(cell.width, 3)
        XCTAssertGreaterThan(cell.height, 8)
        let top = terminal.getTerminal().buffer.yDisp
        let row = try XCTUnwrap(search.currentMatch).row
        XCTAssertEqual(mark.rect.minX, 3 * cell.width, accuracy: 0.01)
        XCTAssertEqual(mark.rect.width, 6 * cell.width, accuracy: 0.01)
        XCTAssertEqual(mark.rect.minY, CGFloat(row - top) * cell.height, accuracy: 0.01)
    }
}

/// Поле поиска на полоске над частью терминала.
@MainActor
final class TerminalSearchFieldTests: XCTestCase {

    private var field: TerminalSearchField!
    private var typed: [String] = []
    private var steps: [String] = []

    override func setUp() {
        super.setUp()
        field = TerminalSearchField()
        field.onChange = { [unowned self] in typed.append($0) }
        field.onNext = { [unowned self] in steps.append("next") }
        field.onPrevious = { [unowned self] in steps.append("previous") }
        field.onCancel = { [unowned self] in steps.append("cancel") }
    }

    private func type(_ text: String) {
        field.textField.stringValue = text
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification,
                                                object: field.textField))
    }

    private func command(_ selector: Selector) -> Bool {
        field.control(field.textField, textView: NSTextView(), doCommandBy: selector)
    }

    func test_typing_searchesAsYouGo() {
        type("al")
        type("alp")
        XCTAssertEqual(typed, ["al", "alp"])
    }

    func test_keys_returnAndArrowsStepEscapeCancels() {
        XCTAssertTrue(command(#selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(command(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(command(#selector(NSResponder.moveUp(_:))))
        XCTAssertTrue(command(#selector(NSResponder.insertBacktab(_:))) == false)
        XCTAssertEqual(steps, ["next", "next", "previous"])
        type("alpha")
        XCTAssertTrue(command(#selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(steps.last, "cancel")
        XCTAssertEqual(field.textField.stringValue, "", "Esc стирает запрос")
    }

    func test_counter_showsPositionAndMissInRed() {
        XCTAssertEqual(field.counter.stringValue, "", "пока не ищем — пусто")
        type("alpha")
        field.show(ViewerFindResult(count: 5, position: 2))
        XCTAssertEqual(field.counter.stringValue, String(format: L("viewer.find.counter"), 2, "5"))
        XCTAssertNotEqual(field.counter.textColor, NSColor.systemRed)
        field.show(ViewerFindResult(count: 0, position: 0))
        XCTAssertEqual(field.counter.stringValue, L("editor.find.none"))
        XCTAssertEqual(field.counter.textColor, NSColor.systemRed)
        type("")
        field.show(ViewerFindResult())
        XCTAssertEqual(field.counter.stringValue, "")
    }

    /// Терминал тёмный в обеих темах — поле тоже всегда тёмное.
    func test_fieldIsAlwaysDark() {
        XCTAssertEqual(field.appearance?.name, .darkAqua)
    }

    func test_header_fieldOnTheLeftButtonsOnTheRightHiddenWhenNarrow() {
        let header = TerminalPaneHeader()
        header.frame = NSRect(x: 0, y: 0, width: 500, height: TerminalSplitView.headerHeight)
        header.layoutSubtreeIfNeeded()
        XCTAssertFalse(header.search.isHidden)
        XCTAssertLessThan(header.search.frame.maxX, header.controls.frame.minX)
        XCTAssertLessThan(header.search.frame.minX, 10)
        XCTAssertLessThanOrEqual(header.search.frame.height, TerminalSplitView.headerHeight)

        header.frame.size.width = 120
        header.layoutSubtreeIfNeeded()
        XCTAssertTrue(header.search.isHidden, "узкой части — только кнопки")
    }
}

/// Как выглядит поиск: полоска с полем и подсветка в терминале — в обеих темах программы
/// (терминал тёмный в обеих). Картинки — в FCXL_LOOK_DIR, чтобы посмотреть глазами.
@MainActor
final class TerminalSearchLookTests: XCTestCase {

    func test_highlightIsDrawnOverTheTextInBothThemes() throws {
        for (name, appearanceName) in [("поиск-терминал-светлая", NSAppearance.Name.aqua),
                                         ("поиск-терминал-тёмная", .darkAqua)] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 222),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearanceName)
            defer { window.close() }
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 222))
            window.contentView = root
            let terminal = SearchableTerminalView(frame: NSRect(x: 0, y: 0, width: 560, height: 200))
            terminal.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            terminal.nativeBackgroundColor = TerminalPalette.background
            terminal.nativeForegroundColor = NSColor(red: 0.8, green: 0.9, blue: 0.8, alpha: 1)
            root.addSubview(terminal)
            let header = TerminalPaneHeader()
            header.frame = NSRect(x: 0, y: 200, width: 560, height: TerminalSplitView.headerHeight)
            root.addSubview(header)
            let search = TerminalSearchController(terminalView: terminal)
            search.onResult = { header.search.show($0) }
            terminal.feed(text: "$ ls ~/Projects\r\nnotes.txt  report.pdf  notes-old.txt\r\n"
                + "$ grep -n todo notes.txt\r\n12: todo: позвонить\r\n")

            header.search.textField.stringValue = "notes"
            header.search.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification,
                                                            object: header.search.textField))
            search.search("notes")
            root.layoutSubtreeIfNeeded()
            header.layoutSubtreeIfNeeded()

            let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: rep)
            if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
            }

            // Середина показанного совпадения на снимке — оранжевая, а не цвет фона.
            let mark = try XCTUnwrap(search.overlay.marks.first(where: \.isCurrent))
            let center = terminal.convert(NSPoint(x: mark.rect.midX, y: mark.rect.midY), from: search.overlay)
            let inRoot = root.convert(center, from: terminal)
            let scale = CGFloat(rep.pixelsWide) / root.bounds.width
            let pixel = try XCTUnwrap(rep.colorAt(x: Int(inRoot.x * scale),
                                                  y: Int((root.bounds.height - inRoot.y) * scale)))
                .usingColorSpace(.sRGB)
            let red = try XCTUnwrap(pixel).redComponent, blue = try XCTUnwrap(pixel).blueComponent
            XCTAssertGreaterThan(red - blue, 0.25, "показанное совпадение подсвечено (\(name))")
        }
    }
}

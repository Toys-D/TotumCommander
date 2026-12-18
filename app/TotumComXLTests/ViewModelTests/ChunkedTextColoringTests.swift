import AppKit
import XCTest

@testable import TotumComXLApp

/// Раскраска большого файла, показанного порциями: первая порция и каждая следующая
/// раскрашиваются в фоне, язык один на файл.
@MainActor
final class ChunkedTextColoringTests: XCTestCase {

    private struct Rig {
        let feeder: ChunkedTextFeeder
        let coloring: ChunkedTextColoring
        let tv: NSTextView
    }

    private func makeRig(limit: Int, path: String, choice: ViewerSyntax.Choice = .auto) -> Rig {
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        tv.isEditable = false
        let feeder = ChunkedTextFeeder()
        feeder.totalLimit = limit
        feeder.textView = tv
        tv.delegate = feeder
        let coloring = ChunkedTextColoring()
        coloring.textView = tv
        coloring.prepare(path: path, choice: choice)
        feeder.coloring = coloring
        return Rig(feeder: feeder, coloring: coloring, tv: tv)
    }

    private func swiftLines(_ count: Int) -> NSString {
        (0..<count).map { "let value\($0) = \($0) // строка" }.joined(separator: "\n") + "\n" as NSString
    }

    private func waitIdle(_ coloring: ChunkedTextColoring) async {
        let deadline = Date().addingTimeInterval(10)
        while !coloring.isIdle, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(coloring.isIdle, "раскраска закончилась")
    }

    private func clickMore(_ rig: Rig) async {
        let before = rig.feeder.shownEnd
        XCTAssertTrue(rig.feeder.textView(rig.tv, clickedOnLink: ChunkedTextFeeder.moreLink, at: 0))
        let deadline = Date().addingTimeInterval(3)
        while rig.feeder.shownEnd == before, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Цвет первого `let` после `from`.
    private func colorOfLet(_ tv: NSTextView, after from: Int = 0) -> NSColor? {
        let storage = tv.textStorage!
        let text = storage.string as NSString
        let found = text.range(of: "let", options: [], range: NSRange(location: from, length: text.length - from))
        guard found.location != NSNotFound else { return nil }
        return storage.attribute(.foregroundColor, at: found.location, effectiveRange: nil) as? NSColor
    }

    private var keyword: NSColor? { SyntaxPalette.color(for: "keyword", theme: .system) }

    func test_перваяПорцияРаскрашена() async {
        let source = swiftLines(400)
        let rig = makeRig(limit: 2_000, path: "/x/Big.swift")
        var reported: (String, String?)?
        rig.coloring.onLanguage = { reported = ($0, $1) }
        rig.feeder.show(LongLineClip.chunk(of: source, from: 0, totalLimit: 2_000), of: source)
        await waitIdle(rig.coloring)
        XCTAssertEqual(rig.coloring.language, "swift")
        XCTAssertEqual(reported?.0, "/x/Big.swift")
        XCTAssertEqual(reported?.1, "swift")
        XCTAssertEqual(colorOfLet(rig.tv), keyword)
    }

    /// «Показать дальше» дописывает порцию — она раскрашивается тем же языком.
    func test_следующаяПорцияТожеРаскрашена() async {
        let source = swiftLines(400)
        let rig = makeRig(limit: 2_000, path: "/x/Big.swift")
        rig.feeder.show(LongLineClip.chunk(of: source, from: 0, totalLimit: 2_000), of: source)
        await waitIdle(rig.coloring)
        let secondStart = rig.feeder.moreRange!.location
        await clickMore(rig)
        await waitIdle(rig.coloring)
        XCTAssertEqual(colorOfLet(rig.tv, after: secondStart), keyword)
        // Ссылка «Показать дальше» — не код: её цвет раскраска не трогает.
        if let more = rig.feeder.moreRange {
            let linkColor = rig.tv.textStorage!.attribute(.foregroundColor, at: NSMaxRange(more) - 2,
                                                          effectiveRange: nil) as? NSColor
            XCTAssertNotEqual(linkColor, keyword)
        }
    }

    func test_простойТекст_безРаскраски() async {
        let source = (0..<400).map { "Строка журнала номер \($0)" }.joined(separator: "\n") + "\n" as NSString
        let rig = makeRig(limit: 2_000, path: "/x/notes.txt")
        rig.feeder.show(LongLineClip.chunk(of: source, from: 0, totalLimit: 2_000), of: source)
        await waitIdle(rig.coloring)
        XCTAssertNil(rig.coloring.language)
        let color = rig.tv.textStorage!.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, .textColor)
    }

    /// Выбор на кнопке языка: «Без раскраски» снимает цвета, другой язык — красит заново.
    func test_выборЯзыка() async {
        let source = swiftLines(400)
        let rig = makeRig(limit: 2_000, path: "/x/Big.swift")
        rig.feeder.show(LongLineClip.chunk(of: source, from: 0, totalLimit: 2_000), of: source)
        await waitIdle(rig.coloring)
        XCTAssertEqual(colorOfLet(rig.tv), keyword)

        rig.coloring.setChoice(.off)
        await waitIdle(rig.coloring)
        XCTAssertNil(rig.coloring.language)
        XCTAssertEqual(colorOfLet(rig.tv), .textColor)

        rig.coloring.setChoice(.language("swift"))
        await waitIdle(rig.coloring)
        XCTAssertEqual(rig.coloring.language, "swift")
        XCTAssertEqual(colorOfLet(rig.tv), keyword)
    }

    /// Тема текста сменилась — показанные цвета перекладываются цветами новой темы.
    func test_сменаТемы() async {
        let source = swiftLines(400)
        let rig = makeRig(limit: 2_000, path: "/x/Big.swift")
        rig.feeder.show(LongLineClip.chunk(of: source, from: 0, totalLimit: 2_000), of: source)
        await waitIdle(rig.coloring)
        rig.coloring.setTheme(.dark)
        XCTAssertEqual(colorOfLet(rig.tv), SyntaxPalette.color(for: "keyword", theme: .dark))
        rig.coloring.setTheme(.light)
        XCTAssertEqual(colorOfLet(rig.tv), SyntaxPalette.color(for: "keyword", theme: .light))
    }

    /// Открыли другой файл, пока прежний раскрашивался, — цвета прежнего на новый не ложатся.
    func test_опоздавшаяРаскраскаНеЛожитсяНаДругойФайл() async {
        let big = swiftLines(20_000)
        let rig = makeRig(limit: 400_000, path: "/x/Big.swift")
        rig.feeder.show(LongLineClip.chunk(of: big, from: 0, totalLimit: 400_000), of: big)
        let other = (0..<400).map { "let слово\($0) простой текст" }.joined(separator: "\n") + "\n" as NSString
        rig.coloring.prepare(path: "/x/other.txt", choice: .auto)
        rig.feeder.show(LongLineClip.chunk(of: other, from: 0, totalLimit: 400_000), of: other)
        await waitIdle(rig.coloring)
        XCTAssertNil(rig.coloring.language)
        XCTAssertEqual(colorOfLet(rig.tv), .textColor)
    }
}

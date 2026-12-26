import AppKit
import XCTest
@testable import TotumComXLApp

/// Имя под значком — как в Finder: до двух строк по словам, а не влезло и в две —
/// многоточие посередине второй строки.
final class ThumbnailNameLinesTests: XCTestCase {

    private let font = NSFont.systemFont(ofSize: 13)

    private func name(_ text: String, kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor,
                                                      .kern: kern])
    }

    private func width(_ text: String) -> CGFloat { name(text).size().width.rounded(.up) }

    private func lines(_ result: ThumbnailNameLines.Result) -> [String] {
        result.text.string.components(separatedBy: "\n")
    }

    private func breakMode(_ result: ThumbnailNameLines.Result, line: Int) -> NSLineBreakMode? {
        let text = result.text.string as NSString
        var start = 0
        for _ in 0..<line { start = text.range(of: "\n", range: NSRange(location: start, length: text.length - start)).location + 1 }
        let style = result.text.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle
        return style?.lineBreakMode
    }

    func test_короткоеИмя_однаСтрока() {
        let result = ThumbnailNameLines.layout(name("Codex"), width: 120)
        XCTAssertEqual(lines(result), ["Codex"])
        XCTAssertEqual(result.lineWidths.count, 1)
        XCTAssertEqual(result.lineWidths[0], name("Codex").size().width, accuracy: 1)
        XCTAssertFalse(result.truncated)
    }

    /// Не влезло в одну — перенос по словам на вторую строку.
    func test_переносПоСловам() {
        let room = width("NEWs LINUX") + 6
        let result = ThumbnailNameLines.layout(name("NEWs LINUX HACKERS"), width: room)
        XCTAssertEqual(lines(result), ["NEWs LINUX", "HACKERS"])
        XCTAssertFalse(result.truncated)
        XCTAssertEqual(result.lineWidths.count, 2)
        XCTAssertLessThanOrEqual(result.lineWidths.max() ?? 0, room)
    }

    /// Не влезло и в две — вторая строка держит конец имени, многоточие посередине неё.
    func test_длинноеИмя_многоточиеПосерединеВторой() {
        let full = "8_Химия_grigorovich_vse_uchebniki_dlya_shkoly_ros.pdf"
        let result = ThumbnailNameLines.layout(name(full), width: 100)
        let shown = lines(result)
        XCTAssertEqual(shown.count, 2)
        XCTAssertTrue(result.truncated)
        XCTAssertTrue(full.hasPrefix(shown[0]), "первая строка — начало имени")
        XCTAssertTrue(shown[1].hasSuffix("_ros.pdf"), "конец имени с расширением — во второй строке")
        XCTAssertEqual(breakMode(result, line: 1), .byTruncatingMiddle)
        XCTAssertEqual(result.lineWidths[1], 100, accuracy: 0.5, "обрезанная строка — во всю ширину")
    }

    /// Одно длинное слово без пробелов рвётся по буквам, как в Finder (flexnetserver_key / shot).
    func test_длинноеСловоРвётсяПоБуквам() {
        let result = ThumbnailNameLines.layout(name("flexnetserver_keyshot"), width: width("flexnetserver_key") + 2)
        XCTAssertEqual(lines(result).count, 2)
        XCTAssertEqual(lines(result).joined(), "flexnetserver_keyshot")
    }

    func test_однаСтрока_многоточиеПосередине() {
        let result = ThumbnailNameLines.layout(name("NEWs LINUX HACKERS"), width: 60, maxLines: 1)
        XCTAssertEqual(lines(result).count, 1)
        XCTAssertTrue(result.truncated)
        XCTAssertEqual(breakMode(result, line: 0), .byTruncatingMiddle)
    }

    /// Шрифт, цвет и межбуквенный интервал имени — на обеих строках.
    func test_оформлениеСохраняется() {
        let result = ThumbnailNameLines.layout(name("NEWs LINUX HACKERS", kern: 2), width: width("NEWs LINUX") + 30)
        let text = result.text
        XCTAssertEqual(lines(result).count, 2)
        let second = (text.string as NSString).range(of: "HACKERS").location
        XCTAssertEqual(text.attribute(.font, at: second, effectiveRange: nil) as? NSFont, font)
        XCTAssertEqual(text.attribute(.kern, at: second, effectiveRange: nil) as? CGFloat, 2)
        let style = text.attribute(.paragraphStyle, at: second, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.alignment, .center)
    }

    /// Высота текста — по числу показанных строк.
    func test_высотаПоСтрокам() {
        let one = ThumbnailNameLines.layout(name("Codex"), width: 120)
        let two = ThumbnailNameLines.layout(name("NEWs LINUX HACKERS"), width: width("NEWs LINUX") + 6)
        XCTAssertGreaterThan(one.height, 0)
        XCTAssertEqual(two.height, one.height * 2, accuracy: 1)
    }

    func test_пустоеИмя() {
        let result = ThumbnailNameLines.layout(name(""), width: 120)
        XCTAssertEqual(result.text.length, 0)
        XCTAssertTrue(result.lineWidths.isEmpty)
    }

    // MARK: - Подпапка (⌃B, находки в панели)

    /// Имя — первой строкой, подпапка — под ним; высота прежняя, две строки.
    func test_подпапка_второйСтрокой() {
        let result = ThumbnailNameLines.layout(name("отчёт.txt"), folder: name("договоры/2026"), width: 160)
        XCTAssertEqual(lines(result), ["отчёт.txt", "договоры/2026"])
        XCTAssertEqual(result.lineWidths.count, 2, "плашка курсора охватывает обе строки")
        XCTAssertEqual(result.height, ThumbnailNameLines.layout(name("NEWs LINUX HACKERS"), width: width("NEWs LINUX") + 6).height)
        XCTAssertEqual(breakMode(result, line: 1), .byTruncatingHead, "у длинного пути важнее конец")
    }

    /// Длинное имя при подпапке — одной строкой, с многоточием посередине: расширение видно.
    func test_подпапка_длинноеИмяОднойСтрокой() {
        let result = ThumbnailNameLines.layout(name("очень длинное имя файла.txt"), folder: name("письма"), width: 90)
        XCTAssertEqual(lines(result), ["очень длинное имя файла.txt", "письма"])
        XCTAssertEqual(breakMode(result, line: 0), .byTruncatingMiddle)
    }

    /// В мелкой клетке строка одна — путь перед именем, укорочен с начала.
    func test_подпапка_вОднуСтроку() {
        let result = ThumbnailNameLines.layout(name("отчёт.txt"), folder: name("договоры/2026"),
                                               width: width("…2026/отчёт.txt") + 2, maxLines: 1)
        XCTAssertEqual(lines(result).count, 1)
        XCTAssertTrue(result.text.string.hasPrefix("…"), result.text.string)
        XCTAssertTrue(result.text.string.hasSuffix("/отчёт.txt"), result.text.string)
    }
}

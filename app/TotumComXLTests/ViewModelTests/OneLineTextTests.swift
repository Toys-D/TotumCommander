import AppKit
import XCTest

@testable import TotumComXLApp

/// Имя, вставленное из многострочного текста (заголовок статьи из PDF), — в одну строку:
/// переносы уходили в имя файла, и строка списка расползалась на три.
final class OneLineTextTests: XCTestCase {

    func test_переносСтроки_становитсяПробелом() {
        XCTAssertEqual(OneLineText.of("using an odorant diffuser\nimproves memory\r\nand modifies"),
                       "using an odorant diffuser improves memory and modifies")
    }

    func test_пробелыВокругПереноса_одинПробел() {
        XCTAssertEqual(OneLineText.of("diffuser \n  improves"), "diffuser improves")
    }

    func test_переносыПоКраям_убираются() {
        XCTAssertEqual(OneLineText.of("\nОтчёт.pdf\n"), "Отчёт.pdf")
    }

    func test_прочиеРазделителиСтрок() {
        XCTAssertEqual(OneLineText.of("а\u{2028}б\u{2029}в\u{85}г"), "а б в г")
    }

    /// Без переносов — как есть, пробелы на концах тоже: человек может как раз набирать пробел.
    func test_безПереносов_неТрогается() {
        XCTAssertEqual(OneLineText.of("  два  пробела "), "  два  пробела ")
    }

    /// Вставка в поле правки: текст в одну строку, каретка после вставленного.
    @MainActor
    func test_полеПравки_вставкаВОднуСтроку() {
        let field = OneLineTextField(string: "")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60),
                              styleMask: [.titled], backing: .buffered, defer: true)
        field.frame = NSRect(x: 10, y: 10, width: 280, height: 22)
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        guard let editor = field.currentEditor() as? NSTextView else { return XCTFail("нет редактора") }

        editor.insertText("Начало.pdf", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        editor.insertText("строка один\nстрока два ", replacementRange: editor.selectedRange())

        XCTAssertEqual(field.stringValue, "Началострока один строка два .pdf")
        XCTAssertEqual(editor.selectedRange().location, ("Началострока один строка два " as NSString).length)
    }
}

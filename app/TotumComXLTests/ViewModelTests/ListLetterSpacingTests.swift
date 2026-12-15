import AppKit
import XCTest
@testable import TotumComXLApp

/// Межбуквенный интервал из настроек шрифта — у имён во всех видах: подробном, кратком, значках.
@MainActor
final class ListLetterSpacingTests: XCTestCase {
    private let key = PanelAppearanceSettings.listLetterSpacingKey
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(2.0, forKey: key)
    }

    override func tearDown() {
        if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        super.tearDown()
    }

    private func kern(_ text: NSAttributedString, at index: Int = 0) -> CGFloat? {
        (text.attribute(.kern, at: index, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) }
    }

    func test_интервалНаВсёИмя() {
        let name = NSAttributedString(string: "Отчёт", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let spaced = PanelAppearanceSettings.withLetterSpacing(name, spacing: 1.5)
        XCTAssertEqual(kern(spaced), 1.5)
        XCTAssertEqual(kern(spaced, at: spaced.length - 1), 1.5)
    }

    func test_безИнтервала_имяКакБыло() {
        let name = NSAttributedString(string: "Отчёт")
        XCTAssertNil(kern(PanelAppearanceSettings.withLetterSpacing(name, spacing: 0)))
    }

    func test_заданныйИнтервалНеТрогает() {
        let name = NSMutableAttributedString(string: "ab")
        name.addAttribute(.kern, value: 5, range: NSRange(location: 0, length: 1))
        let spaced = PanelAppearanceSettings.withLetterSpacing(name, spacing: 1)
        XCTAssertEqual(kern(spaced), 5)
        XCTAssertEqual(kern(spaced, at: 1), 1)
    }

    /// Подробный вид и ссылки краткого — имя приходит готовой строкой.
    func test_подробныйИКраткий_готоваяСтрокаСИнтервалом() {
        let field = MarqueeTextField(labelWithString: "")
        field.attributedStringValue = NSAttributedString(string: "Отчёт.txt",
                                                         attributes: [.font: NSFont.systemFont(ofSize: 12)])
        XCTAssertEqual(kern(field.attributedStringValue), 2)
    }

    func test_значки_имяСИнтервалом() throws {
        let cell = ThumbnailItemView(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        let item = FileItem(path: "/tmp/Отчёт.txt", name: "Отчёт.txt", fileExtension: "txt", size: 1,
                            isDirectory: false, isHidden: false, isSymlink: false,
                            permissions: "-rw-r--r--", dateModified: Date())
        cell.configure(item: item, git: nil, tags: [], image: NSImage(size: NSSize(width: 64, height: 64)),
                       previewSize: 64, iconTint: nil, folderNameColor: .labelColor,
                       fileNameColor: .labelColor, cursorNameColor: .systemBlue,
                       cursorBackgroundColor: nil, isCursor: false, cursorDistance: .max,
                       isSelected: false, isRenaming: false, renameText: "",
                       onRenameTextChanged: { _ in }, onCommitRename: {}, onCancelRename: {})
        let label = try XCTUnwrap(Self.labels(in: cell).first { $0.stringValue.hasPrefix("Отчёт") })
        XCTAssertEqual(kern(label.attributedStringValue), 2)
        XCTAssertEqual(label.font, PanelAppearanceSettings.resolvedListFont(atDistance: .max),
                       "шрифт имени — из настроек: по нему же строится поле переименования")
    }

    private static func labels(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { sub -> [NSTextField] in
            ((sub as? NSTextField).map { [$0] } ?? []) + labels(in: sub)
        }
    }
}

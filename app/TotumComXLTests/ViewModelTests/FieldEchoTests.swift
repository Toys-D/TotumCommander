import AppKit
import SwiftUI
import XCTest

@testable import TotumComXLApp

/// Набранный знак не должен пропадать из поля, пока SwiftUI возвращает привязку обратно.
final class FieldEchoTests: XCTestCase {

    func testOwnTypingComesBackAsEcho() {
        var echo = FCXLFieldEcho()
        echo.pushed("п")
        XCTAssertTrue(echo.isEcho(of: "п"))
    }

    func testAValueNobodyTypedIsAnOutsideChange() {
        var echo = FCXLFieldEcho()
        echo.pushed("п")
        XCTAssertFalse(echo.isEcho(of: "вставленный тег"))
    }

    func testEchoLaggingTwoKeystrokesBehindIsStillEcho() {
        // Человек успел нажать «а», «б» и «в», пока шло эхо первого знака: переписать поле
        // значением «а» значило бы стереть «бв».
        var echo = FCXLFieldEcho()
        echo.pushed("а"); echo.pushed("аб"); echo.pushed("абв")
        XCTAssertTrue(echo.isEcho(of: "а"))
    }

    func testOlderEchoesAreForgottenOnceALaterOneArrives() {
        var echo = FCXLFieldEcho()
        echo.pushed("а"); echo.pushed("аб")
        XCTAssertTrue(echo.isEcho(of: "аб"))
        // «а» осталось позади: если привязка снова станет «а», это уже чужая правка.
        XCTAssertFalse(echo.isEcho(of: "а"))
    }

    func testTheSameEchoIsNotAcceptedTwice() {
        var echo = FCXLFieldEcho()
        echo.pushed("пароль")
        XCTAssertTrue(echo.isEcho(of: "пароль"))
        XCTAssertFalse(echo.isEcho(of: "пароль"))
    }

    func testALongTypingSessionDoesNotGrowForever() {
        var echo = FCXLFieldEcho()
        var text = ""
        for ch in "очень длинный пароль, набранный по одному знаку" {
            text.append(ch)
            echo.pushed(text)
        }
        // Самое старое забыто, последнее — узнаётся.
        XCTAssertFalse(echo.isEcho(of: "о"))
        XCTAssertTrue(echo.isEcho(of: text))
    }
}

/// Поле целиком: набор, а потом то же самое значение, выбранное из меню.
@MainActor
final class DialogTextFieldTests: XCTestCase {

    private final class Form: ObservableObject { @Published var text = "" }

    private struct Row: View {
        @ObservedObject var form: Form
        var body: some View { FCXLDialogTextField(text: $form.text).frame(width: 300) }
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    /// Набрали «аренда», потом «договор» и выбрали «аренда» в прошлых запросах. Поле принимало
    /// выбор за эхо первого набора и показывало «договор», а искалась «аренда».
    func test_набранноеРаньшеМожноВыбратьСнова() throws {
        let form = Form()
        let host = NSHostingView(rootView: Row(form: form))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 60), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        settle()
        func field(in view: NSView) -> NSTextField? {
            (view as? NSTextField) ?? view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        let box = try XCTUnwrap(field(in: host))
        for typed in ["аренда", "договор"] {
            window.makeFirstResponder(box)
            let editor = try XCTUnwrap(box.currentEditor() as? NSTextView)
            editor.insertText(typed, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            settle()
            XCTAssertEqual(form.text, typed)
        }
        form.text = "аренда"
        settle()
        XCTAssertEqual(box.stringValue, "аренда")
    }
}

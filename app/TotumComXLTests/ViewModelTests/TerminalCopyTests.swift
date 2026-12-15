import AppKit
import SwiftTerm
import XCTest

@testable import TotumComXLApp

/// Копирование из терминала, где работает программа, забравшая мышь (tmux, htop, mc).
final class TerminalCopyTests: XCTestCase {

    private func osc(_ text: String) -> ArraySlice<UInt8> { ArraySlice(Array(text.utf8)) }

    /// tmux копирует выделенное кодом OSC 52 без буфера: «52;;…». SwiftTerm такой отбрасывал —
    /// выделил в tmux, а на Mac ничего.
    func test_OSC52_безБуфера_какУtmux() {
        let base64 = Data("строка из tmux".utf8).base64EncodedString()
        XCTAssertEqual(TerminalClipboard.text(fromOSC52: osc(";" + base64)), "строка из tmux")
    }

    func test_OSC52_сБуферомC() {
        let base64 = Data("hello".utf8).base64EncodedString()
        XCTAssertEqual(TerminalClipboard.text(fromOSC52: osc("c;" + base64)), "hello")
    }

    func test_OSC52_прочиеБуферы() {
        let base64 = Data("x".utf8).base64EncodedString()
        XCTAssertEqual(TerminalClipboard.text(fromOSC52: osc("ps0;" + base64)), "x")
    }

    /// «?» — программа просит прочитать буфер обмена Mac. Не отвечаем и ничего не пишем.
    func test_OSC52_запросЧтения_неИсполняется() {
        XCTAssertNil(TerminalClipboard.text(fromOSC52: osc("c;?")))
    }

    func test_OSC52_пустоеИлиБитое_ничего() {
        XCTAssertNil(TerminalClipboard.text(fromOSC52: osc("c;")))
        XCTAssertNil(TerminalClipboard.text(fromOSC52: osc("c;не base64!")))
        XCTAssertNil(TerminalClipboard.text(fromOSC52: osc("без точки с запятой")))
    }

    /// С ⌥ мышь не уходит программе — выделяет сам терминал, как в iTerm2.
    func test_сOption_выделяемСами() {
        XCTAssertFalse(TerminalClipboard.mouseGoesToProgram(modifiers: [.option]))
        XCTAssertFalse(TerminalClipboard.mouseGoesToProgram(modifiers: [.option, .shift]))
        XCTAssertTrue(TerminalClipboard.mouseGoesToProgram(modifiers: []))
        XCTAssertTrue(TerminalClipboard.mouseGoesToProgram(modifiers: [.shift]))
    }

    /// Сам терминал: tmux прислал OSC 52 без буфера — текст дошёл до записи в буфер обмена
    /// (запись подменена, настоящий буфер обмена не трогается).
    @MainActor
    func test_терминалПередаётOSC52_безБуфера() {
        let view = TerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let copied = expectation(description: "скопировано")
        var got: String?
        TerminalClipboard.install(on: view) { got = $0; copied.fulfill() }
        let base64 = Data("из tmux".utf8).base64EncodedString()
        view.feed(text: "\u{1b}]52;;\(base64)\u{07}")
        wait(for: [copied], timeout: 2)
        XCTAssertEqual(got, "из tmux")
    }

    /// Огромный OSC 52 (поток с сервера) не пишется в буфер обмена: предел — мегабайт текста.
    func test_OSC52_большеПредела_неПишется() {
        let big = String(repeating: "я", count: TerminalClipboard.maxCopiedBytes / 2 + 1)
        let base64 = Data(big.utf8).base64EncodedString()
        XCTAssertNil(TerminalClipboard.text(fromOSC52: osc(";" + base64)))
        let fits = String(repeating: "я", count: 1000)
        XCTAssertEqual(TerminalClipboard.text(fromOSC52: osc(";" + Data(fits.utf8).base64EncodedString())), fits)
    }

    /// Настройка выключена — программа в терминале буфер обмена не трогает.
    @MainActor
    func test_OSC52_приВыключеннойНастройке_неПишется() {
        let view = TerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        var got: String?
        TerminalClipboard.install(on: view, allowed: { false }) { got = $0 }
        view.feed(text: "\u{1b}]52;;\(Data("чужое".utf8).base64EncodedString())\u{07}")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertNil(got)
    }

    /// ssh-агент доходит до оболочки: без SSH_AUTH_SOCK `ssh-add -l` в нашем терминале не видел
    /// ключей, которые видит Терминал.
    func test_окружениеОболочки_несётSshАгента() {
        let env = SwiftTermContainerView.shellEnvironment(from: [
            "SSH_AUTH_SOCK": "/private/tmp/агент.sock", "PATH": "/usr/bin", "SECRET_TOKEN": "x"])
        XCTAssertTrue(env.contains("SSH_AUTH_SOCK=/private/tmp/агент.sock"))
        XCTAssertTrue(env.contains("PATH=/usr/bin"))
        XCTAssertFalse(env.contains { $0.hasPrefix("SECRET_TOKEN=") }, "лишнее окружение программы не уходит")
    }
}

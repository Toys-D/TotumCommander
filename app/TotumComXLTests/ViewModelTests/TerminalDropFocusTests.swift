import AppKit
import XCTest
@testable import TotumComXLApp

/// Бросил папку в терминал — дальше печатаешь там же: путь вставлен, и клавиатура у терминала,
/// а не у списка, откуда тащили.
@MainActor
final class TerminalDropFocusTests: XCTestCase {

    private var folder = ""
    private var container: SwiftTermContainerView!
    private var window: NSWindow!

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "бросок-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // Оболочка тестов — со своими настройками и историей во временной папке: настоящий
        // ~/.zsh_history не трогаем (zsh переписывает его при выходе).
        setenv("ZDOTDIR", folder, 1)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: .borderless, backing: .buffered, defer: false)
        container = SwiftTermContainerView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView?.addSubview(container)
        container.startTerminal(directory: folder)
        // Терминал при старте сам берёт фокус — следующим тактом; пусть возьмёт, потом отнимем.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    override func tearDown() {
        container?.terminateProcess()
        unsetenv("ZDOTDIR")
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    private var terminal: NSView? {
        container.subviews.first { $0.className.contains("TerminalView") }
    }

    func test_whenFolderDroppedFromPanel_shouldGiveKeyboardToTerminal() throws {
        let list = NSTextView(frame: NSRect(x: 400, y: 0, width: 200, height: 300))
        window.contentView?.addSubview(list)
        window.makeFirstResponder(list)
        XCTAssertTrue(window.firstResponder === list, "клавиатура у списка, откуда тащат")

        XCTAssertTrue(container.insertDroppedPaths([URL(fileURLWithPath: folder)], fromAnotherApp: false))

        let terminal = try XCTUnwrap(terminal)
        XCTAssertTrue(window.firstResponder === terminal, "после броска печатают в терминале")
    }

    func test_whenNothingDropped_shouldLeaveFocusAlone() {
        let list = NSTextView(frame: NSRect(x: 400, y: 0, width: 200, height: 300))
        window.contentView?.addSubview(list)
        window.makeFirstResponder(list)
        XCTAssertFalse(container.insertDroppedPaths([], fromAnotherApp: false))
        XCTAssertTrue(window.firstResponder === list)
    }

    // MARK: - Имя файла не становится командой

    /// Что оболочка получит из строки — без запуска чего-либо, кроме самого `print`.
    /// Process передаёт аргументы в разложенной форме Unicode («й» = «и» + знак), поэтому
    /// сравнивается текст в составной форме.
    private func shellReads(_ line: String, shell: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = shell.hasSuffix("zsh") ? ["-f", "-c", "print -rn -- " + line]
                                                   : ["--norc", "--noprofile", "-c", "printf %s " + line]
        let out = Pipe()
        process.standardOutput = out
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).precomposedStringWithCanonicalMapping
    }

    /// Имя файла может содержать любые байты, кроме «/» и NUL. Брошенное в терминал, оно
    /// уходит в оболочку как нажатия клавиш: ^U стёр бы начатое, ^M нажал бы Enter — и
    /// чужая команда из имени выполнилась бы. Управляющих знаков в строке быть не должно,
    /// а оболочка должна прочесть ровно исходный путь.
    func test_управляющиеЗнакиВИмени_неУходятВОболочку() throws {
        let path = "/tmp/a\u{15}rm -rf ~\r\u{1B}[201~\u{7F}'b\\c\u{85}"
        let escaped = SwiftTermContainerView.shellEscapePath(path)
        XCTAssertFalse(escaped.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) },
                       "управляющие знаки уходят в оболочку как есть: \(escaped.debugDescription)")
        for shell in ["/bin/zsh", "/bin/bash"] {
            XCTAssertEqual(try shellReads(escaped, shell: shell), path, shell)
        }
    }

    /// Обычные имена — как прежде: простые без кавычек, с пробелами и кавычкой — в кавычках.
    func test_обычныеИмена_читаютсяОболочкойКакЕсть() throws {
        for path in ["/tmp/plain_name-1.txt", "/tmp/с пробелом и 'кавычкой'.txt", "/tmp/$HOME;`id`"] {
            let escaped = SwiftTermContainerView.shellEscapePath(path)
            for shell in ["/bin/zsh", "/bin/bash"] {
                XCTAssertEqual(try shellReads(escaped, shell: shell), path, "\(shell): \(path)")
            }
        }
        XCTAssertEqual(SwiftTermContainerView.shellEscapePath("/tmp/plain_name-1.txt"), "/tmp/plain_name-1.txt")
    }

    // MARK: - Закрытый терминал не оставляет процесс

    /// SwiftTerm перестаёт следить за оболочкой раньше, чем та умирает, и `waitpid` не звал
    /// никто: каждый закрытый терминал оставлял процесс-зомби до выхода из программы
    /// (у живой программы их находилось по одному на закрытый терминал).
    func test_закрытыйТерминал_неОставляетЗомби() throws {
        let pid = container.shellProcessID
        XCTAssertGreaterThan(pid, 0, "оболочка запущена")
        container.terminateProcess()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, kill(pid, 0) == 0 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        XCTAssertEqual(kill(pid, 0), -1, "процесс оболочки \(pid) остался (зомби)")
        XCTAssertEqual(errno, ESRCH)
    }

    /// Спрятанный терминал (вкладка панели с файлами поверх, нижний терминал в режиме
    /// «Прятать») клавиатуру не берёт: набранное ушло бы в невидимую оболочку, а Enter
    /// выполнил бы там команду.
    func test_спрятанныйТерминал_клавиатуруНеБерёт() throws {
        let cover = NSView(frame: container.frame)
        window.contentView?.addSubview(cover)
        cover.addSubview(container)
        cover.isHidden = true
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let list = NSTextView(frame: NSRect(x: 400, y: 0, width: 200, height: 300))
        window.contentView?.addSubview(list)
        window.makeFirstResponder(list)
        XCTAssertFalse(container.takeKeyboard())
        XCTAssertTrue(window.firstResponder === list, "клавиатура осталась у списка")
    }
}

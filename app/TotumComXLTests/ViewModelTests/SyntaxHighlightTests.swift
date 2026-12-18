import AppKit
import XCTest
@testable import TotumComXLApp

/// Раскраска кода в просмотре (F3), в блоках кода Markdown и выбор языка редактора (F4).
final class SyntaxHighlightTests: XCTestCase {

    // MARK: - Язык по имени, расширению и первой строке

    func test_языкПоИмениФайла() {
        XCTAssertEqual(CodeLanguage.fromName("Dockerfile"), "dockerfile")
        XCTAssertEqual(CodeLanguage.fromName("Makefile"), "makefile")
        XCTAssertEqual(CodeLanguage.fromName("GNUmakefile"), "makefile")
        XCTAssertEqual(CodeLanguage.fromName("CMakeLists.txt"), "cmake")
        XCTAssertEqual(CodeLanguage.fromName(".zshrc"), "bash")
        XCTAssertEqual(CodeLanguage.fromName(".bash_profile"), "bash")
        XCTAssertEqual(CodeLanguage.fromName("Gemfile"), "ruby")
        XCTAssertEqual(CodeLanguage.fromName("Podfile"), "ruby")
        XCTAssertEqual(CodeLanguage.fromName(".gitconfig"), "ini")
        XCTAssertEqual(CodeLanguage.fromName("nginx.conf"), "nginx")
        XCTAssertNil(CodeLanguage.fromName("notes.txt"))
    }

    func test_языкПоРасширению() {
        XCTAssertEqual(CodeLanguage.fromExtension("swift"), "swift")
        XCTAssertEqual(CodeLanguage.fromExtension("PY"), "python")
        XCTAssertEqual(CodeLanguage.fromExtension("tsx"), "typescript")
        XCTAssertEqual(CodeLanguage.fromExtension("jsx"), "javascript")
        XCTAssertEqual(CodeLanguage.fromExtension("h"), "c")
        XCTAssertEqual(CodeLanguage.fromExtension("hpp"), "cpp")
        XCTAssertEqual(CodeLanguage.fromExtension("m"), "objectivec")
        XCTAssertEqual(CodeLanguage.fromExtension("html"), "xml")
        XCTAssertEqual(CodeLanguage.fromExtension("plist"), "xml")
        XCTAssertEqual(CodeLanguage.fromExtension("yml"), "yaml")
        XCTAssertEqual(CodeLanguage.fromExtension("toml"), "ini")
        XCTAssertEqual(CodeLanguage.fromExtension("zsh"), "bash")
        XCTAssertEqual(CodeLanguage.fromExtension("ps1"), "powershell")
        XCTAssertEqual(CodeLanguage.fromExtension("patch"), "diff")
        XCTAssertEqual(CodeLanguage.fromExtension("md"), "markdown")
        // Текст и журналы не раскрашиваются и не угадываются: в журнале всегда найдётся
        // «похожее на код», и он пестрил бы.
        XCTAssertNil(CodeLanguage.fromExtension("txt"))
        XCTAssertNil(CodeLanguage.fromExtension("log"))
        XCTAssertFalse(CodeLanguage.mayGuess(path: "/tmp/server.log"))
        XCTAssertFalse(CodeLanguage.mayGuess(path: "/tmp/table.csv"))
        XCTAssertTrue(CodeLanguage.mayGuess(path: "/tmp/run"))
        XCTAssertTrue(CodeLanguage.mayGuess(path: "/tmp/settings.weird"))
        XCTAssertFalse(CodeLanguage.mayGuess(path: "/tmp/main.swift"), "известное расширение не угадывается")
    }

    func test_языкПоПервойСтроке() {
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/usr/bin/env python3\nprint(1)"), "python")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/bin/bash\necho"), "bash")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/bin/zsh -f"), "bash")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/usr/bin/env node"), "javascript")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/usr/bin/perl -w"), "perl")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/usr/bin/env ruby"), "ruby")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/usr/bin/osascript"), "applescript")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/usr/bin/env lua5.4"), "lua")
        XCTAssertEqual(CodeLanguage.fromFirstLines("#!/usr/bin/env -S swift"), "swift")
        XCTAssertEqual(CodeLanguage.fromFirstLines("<?php\necho 1;"), "php")
        XCTAssertEqual(CodeLanguage.fromFirstLines("<?xml version=\"1.0\"?>"), "xml")
        XCTAssertEqual(CodeLanguage.fromFirstLines("<!DOCTYPE html>\n<html>"), "xml")
        XCTAssertEqual(CodeLanguage.fromFirstLines("# -*- mode: python -*-\nx = 1"), "python")
        XCTAssertEqual(CodeLanguage.fromFirstLines("// vim: set ft=javascript:\nvar a"), "javascript")
        XCTAssertNil(CodeLanguage.fromFirstLines("Привет, это просто текст"))
        XCTAssertNil(CodeLanguage.fromFirstLines("#!/usr/bin/env неизвестное"))
    }

    func test_порядок_имя_расширение_перваяСтрока() {
        // Имя важнее расширения: CMakeLists.txt — не текст.
        XCTAssertEqual(CodeLanguage.detect(path: "/p/CMakeLists.txt", text: "project(x)"), "cmake")
        // Расширение важнее первой строки.
        XCTAssertEqual(CodeLanguage.detect(path: "/p/tool.rb", text: "#!/usr/bin/env python3"), "ruby")
        // Без расширения — по первой строке.
        XCTAssertEqual(CodeLanguage.detect(path: "/p/deploy", text: "#!/bin/sh\nset -e"), "bash")
        // У текста первая строка не спрашивается.
        XCTAssertNil(CodeLanguage.detect(path: "/p/notes.txt", text: "#!/bin/sh"))
    }

    @MainActor
    func test_редакторF4_узнаётЯзыкБезРасширения() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fcxl-syntax-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("build")
        try "#!/usr/bin/env python3\nprint('ok')\n".write(to: script, atomically: true, encoding: .utf8)
        XCTAssertEqual(MonacoEditorController.detectLanguage(for: script.path), "python")
        let rc = dir.appendingPathComponent(".zshrc")
        try "export A=1\n".write(to: rc, atomically: true, encoding: .utf8)
        XCTAssertEqual(MonacoEditorController.detectLanguage(for: rc.path), "shell")
        // Прежнее не сломано.
        XCTAssertEqual(MonacoEditorController.detectLanguage(for: "/x/main.swift"), "swift")
        XCTAssertEqual(MonacoEditorController.detectLanguage(for: "/x/Dockerfile"), "dockerfile")
        XCTAssertEqual(MonacoEditorController.detectLanguage(for: "/x/notes.txt"), "plaintext")
    }

    // MARK: - Движок

    private func pieces(_ text: String, _ language: String) throws -> [(String, String)] {
        let result = try XCTUnwrap(SyntaxHighlighter.shared.highlight(text, language: language))
        let ns = text as NSString
        return result.spans.map { (ns.substring(with: $0.range), $0.scope) }
    }

    func test_движокЗагружаетсяИЗнаетЯзыки() {
        let languages = SyntaxHighlighter.shared.languages
        XCTAssertGreaterThan(languages.count, 150, "все языки highlight.js на месте")
        XCTAssertEqual(SyntaxHighlighter.shared.name(of: "swift"), "Swift")
        XCTAssertEqual(SyntaxHighlighter.shared.canonical("py"), "python")
        XCTAssertEqual(SyntaxHighlighter.shared.canonical("sh"), "bash")
        XCTAssertNil(SyntaxHighlighter.shared.canonical("нет-такого"))
    }

    func test_раскраскаSwift() throws {
        let p = try pieces("let x = 42 // note", "swift")
        XCTAssertTrue(p.contains { $0 == ("let", "keyword") }, "\(p)")
        XCTAssertTrue(p.contains { $0 == ("42", "number") }, "\(p)")
        XCTAssertTrue(p.contains { $0 == ("// note", "comment") }, "\(p)")
    }

    func test_смещенияВерныСКириллицейИЭмодзи() throws {
        let text = "let имя = \"😀 привет\" // коммент"
        let p = try pieces(text, "swift")
        XCTAssertTrue(p.contains { $0 == ("\"😀 привет\"", "string") }, "\(p)")
        XCTAssertTrue(p.contains { $0 == ("// коммент", "comment") }, "\(p)")
    }

    func test_вложенныйЯзык_скриптВнутриHTML() throws {
        let p = try pieces("<div class=\"a\"><script>const n = 1;</script></div>", "xml")
        XCTAssertTrue(p.contains { $0 == ("const", "keyword") }, "JavaScript внутри HTML раскрашен: \(p)")
        XCTAssertTrue(p.contains { $0.1 == "name" && $0.0 == "div" }, "\(p)")
    }

    func test_неизвестныйЯзык_безРаскраски() {
        XCTAssertNil(SyntaxHighlighter.shared.highlight("x", language: "нет-такого"))
    }

    func test_угадываниеПоСодержимому() {
        let python = "import os\n\ndef main(argv):\n    for name in os.listdir('.'):\n        print(name)\n\nif __name__ == '__main__':\n    main(None)\n"
        XCTAssertEqual(SyntaxHighlighter.shared.guess(python), "python")
        let json = "{\n  \"name\": \"demo\",\n  \"version\": \"1.0.0\",\n  \"private\": true,\n  \"items\": [1, 2, 3]\n}\n"
        XCTAssertEqual(SyntaxHighlighter.shared.guess(json), "json")
        let prose = "Это обычное письмо. Мы встретимся завтра в десять утра у входа в парк, а потом пойдём обедать.\nДо встречи!\n"
        XCTAssertNil(SyntaxHighlighter.shared.guess(prose), "простой текст не выдаётся за код")
        // Журнал угадыватель принимал за CSS с высокими очками — журналы не угадываются.
        let log = "2026-12-17 10:00:01 INFO Server started on port 8080\n2026-12-17 10:00:02 WARN cache miss key=abc\n2026-12-17 10:00:03 ERROR failed to connect: timeout\n"
        XCTAssertNil(SyntaxHighlighter.shared.guess(log))
        let tree = "app/\n├── src/\n│   ├── main.swift\n│   └── util.swift\n└── README.md\n"
        XCTAssertNil(SyntaxHighlighter.shared.guess(tree), "дерево папок — не код")
        let readme = "# Demo\n\nSome *text* and a [link](http://example.com).\n\n- item one\n- item two\n"
        XCTAssertEqual(SyntaxHighlighter.shared.guess(readme), "markdown")
        let shell = "set -e\ncd \"$(dirname \"$0\")\"\nfor f in *.txt; do\n  echo \"$f\"\ndone\nexport PATH=/usr/local/bin:$PATH\n"
        XCTAssertEqual(SyntaxHighlighter.shared.guess(shell), "bash")
        XCTAssertEqual(SyntaxHighlighter.shared.guess("<root>\n  <item id=\"1\"/>\n</root>\n"), "xml")
    }

    func test_параллельныеВызовыНеМешаютДругДругу() {
        let group = DispatchGroup()
        var counts = [Int](repeating: 0, count: 8)
        let lock = NSLock()
        for i in 0..<8 {
            group.enter()
            DispatchQueue.global().async {
                let n = SyntaxHighlighter.shared.highlight("let a\(i) = \(i)", language: "swift")?.spans.count ?? 0
                lock.lock(); counts[i] = n; lock.unlock()
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 20), .success)
        XCTAssertTrue(counts.allSatisfy { $0 >= 2 }, "\(counts)")
    }

    // MARK: - Цвета

    func test_цветаЕстьУОсновныхВидов_иРазныеВСветлойИТёмной() {
        for scope in ["keyword", "string", "comment", "number", "title.function", "built_in", "type",
                      "attr", "tag", "name", "meta", "addition", "deletion"] {
            let light = SyntaxPalette.color(for: scope, theme: .light)
            let dark = SyntaxPalette.color(for: scope, theme: .dark)
            XCTAssertNotNil(light, scope)
            XCTAssertNotNil(dark, scope)
            XCTAssertNotEqual(light, dark, "\(scope): в тёмной теме свой цвет")
        }
        XCTAssertNil(SyntaxPalette.color(for: "punctuation", theme: .dark), "знаки — цветом текста")
        XCTAssertNil(SyntaxPalette.color(for: "params", theme: .dark))
        XCTAssertNotNil(SyntaxPalette.color(for: "keyword", theme: .contrast))
    }

    func test_раскраскаЛожитсяНаТекст() throws {
        let text = "let x = 1 // c"
        let result = try XCTUnwrap(SyntaxHighlighter.shared.highlight(text, language: "swift"))
        let storage = NSMutableAttributedString(string: text, attributes: [.foregroundColor: NSColor.textColor])
        SyntaxPalette.apply(result.spans, to: storage, theme: .light, base: .textColor)
        let keyword = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(keyword, SyntaxPalette.color(for: "keyword", theme: .light))
        let plain = storage.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor
        XCTAssertEqual(plain, NSColor.textColor, "имя переменной — цветом текста")
        // Смена темы перекрашивает, а не накладывает поверх.
        SyntaxPalette.apply(result.spans, to: storage, theme: .dark, base: .textColor)
        let again = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(again, SyntaxPalette.color(for: "keyword", theme: .dark))
    }

    // MARK: - Просмотр: какой язык и что на кнопке

    func test_просмотр_выборЯзыка() {
        let swift = ViewerSyntax.color(text: "let a = 1", path: "/x/a.swift", choice: .auto)
        XCTAssertEqual(swift?.language, "swift")
        XCTAssertNil(ViewerSyntax.color(text: "let a = 1", path: "/x/a.swift", choice: .off))
        let forced = ViewerSyntax.color(text: "x = 1", path: "/x/a.txt", choice: .language("python"))
        XCTAssertEqual(forced?.language, "python")
        XCTAssertNil(ViewerSyntax.color(text: "просто текст", path: "/x/a.txt", choice: .auto))
        let script = ViewerSyntax.color(text: "#!/bin/sh\necho hi\n", path: "/x/run", choice: .auto)
        XCTAssertEqual(script?.language, "bash")
        // Раскраска помнит, к какому тексту она относится.
        XCTAssertEqual(swift?.textHash, "let a = 1".hashValue)
    }

    func test_просмотр_подписьКнопки() {
        XCTAssertEqual(ViewerSyntax.label(choice: .auto, detected: "swift"), "Swift")
        XCTAssertEqual(ViewerSyntax.label(choice: .auto, detected: nil), L("viewer.syntax.plain"))
        XCTAssertEqual(ViewerSyntax.label(choice: .off, detected: nil), L("viewer.syntax.off"))
        XCTAssertEqual(ViewerSyntax.label(choice: .language("python"), detected: "python"), "Python")
    }

    // MARK: - Markdown

    func test_блокКодаВMarkdown_раскрашенПоЯзыку() throws {
        let md = "Текст\n\n```swift\nlet a = 1\n```\n"
        let out = try XCTUnwrap(MarkdownStyler.render(md))
        let range = (out.string as NSString).range(of: "let")
        XCTAssertNotEqual(range.location, NSNotFound)
        let colour = out.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(colour, SyntaxPalette.color(for: "keyword", theme: .system))
        // Обычный текст документа не трогается.
        let prose = (out.string as NSString).range(of: "Текст")
        let ink = out.attribute(.foregroundColor, at: prose.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(ink, NSColor.textColor)
    }

    func test_блокКодаБезЯзыка_иПростойТекстВНём_неРаскрашен() throws {
        let md = "```\nЗдесь просто заметка, а не код.\n```\n"
        let out = try XCTUnwrap(MarkdownStyler.render(md))
        let at = (out.string as NSString).range(of: "просто").location
        let colour = out.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor
        XCTAssertEqual(colour, NSColor.textColor)
    }

    // MARK: - Ресурсы

    func test_движокЛежитВНабореРесурсов() {
        let root = AppResources.bundle.bundleURL
        for name in ["highlight/highlight.min.js", "highlight/languages/swift.min.js", "highlight/LICENSE"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path), name)
        }
    }
}

import AppKit
import OSLog
import WebKit

/// Breaks the WKUserContentController → handler retain cycle. The content controller is
/// owned by the webView, the webView by the controller, so a direct `add(self,…)` keeps the
/// controller alive forever (every editor open leaked a full Monaco WebView — tens of MB).
/// This proxy holds the real handler weakly.
private final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: MonacoEditorController?
    init(_ target: MonacoEditorController) { self.target = target }
    func userContentController(_ ucc: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        target?.userContentController(ucc, didReceive: message)
    }
}

/// Monaco Editor wrapper using WKWebView.
/// Provides VS Code-level editing with syntax highlighting, minimap, indent guides, etc.
@MainActor
final class MonacoEditorController: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let webView: WKWebView
    var onDirtyChanged: ((Bool) -> Void)?
    var onCursorChanged: ((Int, Int, Int, Int) -> Void)?  // line, col, totalLines, selLen
    var onReady: (() -> Void)?
    var onSaveRequested: (() -> Void)?  // Cmd+S from inside the editor (used by the embedded panel)

    private var pendingContent: (String, String)?  // (text, language)
    private var isReady = false
    /// Поиск и замена — своей полосой с подписанными кнопками (EditorFindBar). У каждой
    /// страницы редактора свой; встроенная панель заводит его заранее, чтобы показать полосу.
    let findModel: EditorFindModel

    init(findModel: EditorFindModel? = nil) {
        self.findModel = findModel ?? EditorFindModel()
        let config = WKWebViewConfiguration()
        #if DEBUG
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        #endif
        let userController = WKUserContentController()
        // Язык подписей Monaco — язык программы из её настройки, не системный: страница читает
        // его до загрузки редактора (monaco-editor.html, initLoader).
        userController.addUserScript(WKUserScript(
            source: "window.fcxlLanguage = '\(Self.monacoLanguage(for: AppLanguage.current.resolvedCode))';",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = userController

        webView = WKWebView(frame: .zero, configuration: config)
        webView.fcxlMakeBackgroundTransparent()

        super.init()

        // Weak proxy — see WeakScriptMessageProxy. A direct add(self) leaks the controller.
        userController.add(WeakScriptMessageProxy(self), name: "editorEvent")
        webView.navigationDelegate = self

        self.findModel.run = { [weak self] script in self?.webView.evaluateJavaScript(script) }
        self.findModel.window = { [weak self] in self?.webView.window }
        self.findModel.onClose = { [weak self] in
            guard let self else { return }
            self.webView.window?.makeFirstResponder(self.webView)
            self.focusEditor()
        }

        // Load Monaco HTML with file:// access to local Monaco bundle
        let bundle = AppResources.bundle
        if let htmlURL = bundle.url(forResource: "monaco-editor", withExtension: "html") {
            webView.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        } else if let htmlPath = Bundle.main.path(forResource: "monaco-editor", ofType: "html") {
            let htmlURL = URL(fileURLWithPath: htmlPath)
            webView.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        }
    }

    /// Язык подписей Monaco для языка программы. Перевод в бандле только русский (из пакета
    /// monaco-editor той же версии); всё остальное — встроенный английский.
    nonisolated static func monacoLanguage(for code: String) -> String {
        code == "ru" ? "ru" : "en"
    }

    // MARK: - JS Escape Utility

    /// Escape a string for safe insertion into a JS template literal (`...`)
    /// The trailing `\r` step is essential: inside a template literal ECMAScript
    /// normalizes a raw CR / CRLF to LF, so a Windows file would silently lose its
    /// line endings on the round-trip. Emitting the `\r` escape preserves them.
    nonisolated static func escapeForJSTemplate(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "`", with: "\\`")
         .replacingOccurrences(of: "$", with: "\\$")
         .replacingOccurrences(of: "\r", with: "\\r")
    }

    /// Escape a string for safe insertion into a JS single-quoted string ('...')
    nonisolated static func escapeForJSString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "'", with: "\\'")
         .replacingOccurrences(of: "\n", with: "\\n")
    }

    // MARK: - Shared Constants

    static let editorFonts = ["SF Mono", "Menlo", "Monaco", "Courier New", "Fira Code", "JetBrains Mono", "Consolas", "Source Code Pro"]

    static let editorLanguages: [(name: String, id: String)] = [
        (L("editor.language.plainText"), "plaintext"),
        ("C", "c"), ("C++", "cpp"), ("C#", "csharp"), ("CSS", "css"),
        ("Dart", "dart"), ("Dockerfile", "dockerfile"),
        ("Go", "go"), ("GraphQL", "graphql"),
        ("HTML", "html"), ("INI", "ini"),
        ("Java", "java"), ("JavaScript", "javascript"), ("JSON", "json"),
        ("Kotlin", "kotlin"), ("Lua", "lua"),
        ("Markdown", "markdown"), ("MySQL", "mysql"),
        ("Objective-C", "objective-c"),
        ("PHP", "php"), ("PowerShell", "powershell"),
        ("Python", "python"), ("R", "r"), ("Ruby", "ruby"), ("Rust", "rust"),
        ("SCSS", "scss"), ("Shell", "shell"), ("SQL", "sql"),
        ("Swift", "swift"), ("TypeScript", "typescript"),
        ("XML", "xml"), ("YAML", "yaml"),
    ]

    static func languageName(for id: String) -> String {
        editorLanguages.first(where: { $0.id == id })?.name ?? L("editor.language.plainText")
    }

    static func languageID(for name: String) -> String {
        editorLanguages.first(where: { $0.name == name })?.id ?? "plaintext"
    }

    // MARK: - Public API

    /// Текст — в редактор. Текст идёт аргументом (`callAsyncJavaScript`), а не вставкой в код
    /// страницы: файл в десятки МБ, вставленный в код, WebKit выполнять отказывался («Request
    /// to run JavaScript failed»), и лист оставался пустым; экранировать при этом нечего —
    /// и переводы строк Windows (\r\n) доходят как есть. Пока редактор не показал текст —
    /// `onLoadingChanged(true)`: окно и панель показывают «Загрузка…», а не пустой лист.
    func setContent(_ text: String, language: String) {
        guard isReady else {
            pendingContent = (text, language)
            onLoadingChanged?(true)
            return
        }
        contentGeneration += 1
        let generation = contentGeneration
        onLoadingChanged?(true)
        webView.callAsyncJavaScript("setContent(text, language)",
                                    arguments: ["text": text, "language": language],
                                    in: nil, in: .page) { [weak self] result in
            // Пока текст шёл, могли открыть другой файл — его «готово» важнее.
            guard let self, generation == self.contentGeneration else { return }
            if case .failure(let error) = result {
                Self.diary.error("setContent failed: \(error.localizedDescription, privacy: .public)")
            }
            self.onLoadingChanged?(false)
        }
    }

    private static let diary = Logger(subsystem: "com.fcxl.filecommander", category: "editor")

    /// Редактор занят текстом (true) или уже показал его (false).
    var onLoadingChanged: ((Bool) -> Void)?
    private var contentGeneration = 0

    /// Текст, что сейчас в редакторе. `nil` — редактор его не отдал: страница ещё не готова,
    /// текст ещё не положен в неё или скрипт упал. Раньше на любую такую беду приходила
    /// пустая строка — и сохранение записывало пустой файл.
    func currentText() async -> String? {
        guard isReady, pendingContent == nil else { return nil }
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript("getContent()") { result, error in
                continuation.resume(returning: error == nil ? result as? String : nil)
            }
        }
    }

    /// Для печати: нет текста — печатать нечего.
    func getContentAsync() async -> String {
        await currentText() ?? ""
    }

    func markSaved() {
        webView.evaluateJavaScript("markSaved()")
    }

    /// Move keyboard focus into the Monaco editor so the user can type immediately after the
    /// editor opens (F4), instead of the focus staying on the file panel.
    func focusEditor() {
        webView.evaluateJavaScript("focusEditor()")
    }

    func setLanguage(_ lang: String) {
        let escaped = Self.escapeForJSString(lang)
        webView.evaluateJavaScript("setLanguage('\(escaped)')")
    }

    func setFontFamily(_ name: String) {
        let escaped = Self.escapeForJSString(name)
        webView.evaluateJavaScript("editor.updateOptions({ fontFamily: '\(escaped)' })")
    }

    func setLineHighlight(_ mode: String) {
        let escaped = Self.escapeForJSString(mode)
        webView.evaluateJavaScript("toggleLineHighlight('\(escaped)')")
    }

    func setFontSize(_ size: Int) {
        webView.evaluateJavaScript("setFontSize(\(size))")
    }

    func setTheme(_ theme: String) {
        let escaped = Self.escapeForJSString(theme)
        webView.evaluateJavaScript("setTheme('\(escaped)')")
    }

    func toggleMinimap(_ show: Bool) {
        webView.evaluateJavaScript("toggleMinimap(\(show))")
    }

    func toggleWordWrap(_ wrap: Bool) {
        webView.evaluateJavaScript("toggleWordWrap(\(wrap))")
    }

    func toggleWhitespace(_ mode: String) {
        let escaped = Self.escapeForJSString(mode)
        webView.evaluateJavaScript("toggleWhitespace('\(escaped)')")
    }

    func toggleIndentGuides(_ show: Bool) {
        webView.evaluateJavaScript("toggleIndentGuides(\(show))")
    }

    func goToLine(_ line: Int) {
        webView.evaluateJavaScript("goToLine(\(line))")
    }

    /// ⌘F, ⌘R, кнопки «Найти» и «Заменить» — одна дорога: страница отдаёт выделенное, и
    /// полоса поиска открывается в `findModel.opened`.
    func showFind() {
        findModel.requestOpen(replace: false)
    }

    func showReplace() {
        findModel.requestOpen(replace: true)
    }

    func isDirty(completion: @escaping (Bool) -> Void) {
        webView.evaluateJavaScript("getIsDirty()") { result, _ in
            completion(result as? Bool ?? false)
        }
    }

    // MARK: - WKScriptMessageHandler

    nonisolated func userContentController(_ userContentController: WKUserContentController,
                                           didReceive message: WKScriptMessage) {
        Task { @MainActor in
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }

            switch type {
            case "ready":
                isReady = true
                if let (text, lang) = pendingContent {
                    setContent(text, language: lang)
                    pendingContent = nil
                }
                onReady?()

            case "contentChanged":
                let dirty = body["isDirty"] as? Bool ?? false
                onDirtyChanged?(dirty)

            case "cursorChanged":
                let line = body["line"] as? Int ?? 1
                let col = body["column"] as? Int ?? 1
                let total = body["totalLines"] as? Int ?? 0
                let selLen = body["selectionLength"] as? Int ?? 0
                onCursorChanged?(line, col, total, selLen)

            case "save":
                onSaveRequested?()

            case "findOpen":
                findModel.opened(replace: body["replace"] as? Bool ?? false,
                                 seed: body["seed"] as? String ?? "")

            case "findState":
                findModel.pageState(revealed: body["revealed"] as? Bool ?? false,
                                    count: body["count"] as? Int ?? 0,
                                    position: body["position"] as? Int ?? 0)

            default:
                break
            }
        }
    }

    // MARK: - Language Detection

    static let extensionToMonacoLanguage: [String: String] = [
        // Web
        "html": "html", "htm": "html", "xhtml": "html", "vue": "html", "svelte": "html",
        "css": "css", "scss": "scss", "less": "less", "sass": "scss",
        "js": "javascript", "jsx": "javascript", "mjs": "javascript", "cjs": "javascript",
        "ts": "typescript", "tsx": "typescript", "mts": "typescript",
        "json": "json", "jsonc": "json",
        "xml": "xml", "svg": "xml", "xsl": "xml", "xslt": "xml", "plist": "xml",
        "graphql": "graphql", "gql": "graphql",
        // Systems
        "c": "c", "h": "c",
        "cpp": "cpp", "cxx": "cpp", "cc": "cpp", "hpp": "cpp", "hxx": "cpp",
        "m": "objective-c", "mm": "objective-c",
        "swift": "swift",
        "rs": "rust",
        "go": "go",
        "java": "java", "jar": "java",
        "kt": "kotlin", "kts": "kotlin",
        "cs": "csharp",
        "fs": "fsharp", "fsx": "fsharp",
        "scala": "scala", "sc": "scala",
        "dart": "dart",
        // Scripting
        "py": "python", "pyw": "python", "pyi": "python",
        "rb": "ruby", "erb": "ruby", "gemspec": "ruby",
        "pl": "perl", "pm": "perl",
        "php": "php", "phtml": "php",
        "lua": "lua",
        "r": "r", "rmd": "r",
        "jl": "julia",
        "ex": "elixir", "exs": "elixir",
        "clj": "clojure", "cljs": "clojure", "cljc": "clojure",
        "coffee": "coffeescript",
        "tcl": "tcl",
        // Shell & config
        "sh": "shell", "bash": "shell", "zsh": "shell", "fish": "shell", "ksh": "shell",
        "bat": "bat", "cmd": "bat",
        "ps1": "powershell", "psm1": "powershell", "psd1": "powershell",
        "yaml": "yaml", "yml": "yaml",
        "toml": "ini", "ini": "ini", "conf": "ini", "cfg": "ini", "env": "ini",
        "properties": "ini",
        // Data & docs
        "sql": "sql", "mysql": "mysql", "pgsql": "pgsql",
        "md": "markdown", "markdown": "markdown", "mdx": "markdown",
        "rst": "restructuredtext",
        "tex": "latex", "latex": "latex",
        "csv": "plaintext", "tsv": "plaintext",
        // DevOps
        "dockerfile": "dockerfile",
        "makefile": "makefile",
        "tf": "hcl", "hcl": "hcl",
        "proto": "protobuf",
        "sol": "sol",
        // Misc
        "vb": "vb", "bas": "vb", "vbs": "vb",
        "pas": "pascal", "dpr": "pascal",
        "asm": "mips", "s": "mips",
        "v": "verilog", "sv": "systemverilog",
        "txt": "plaintext", "log": "plaintext",
        "gitignore": "ini", "editorconfig": "ini",
        "razor": "razor", "cshtml": "razor",
        "hbs": "handlebars", "handlebars": "handlebars",
        "twig": "twig",
        "liquid": "liquid",
    ]

    /// Decode file bytes to text, remembering how they were written — encoding and byte-order
    /// mark — so a later save writes the file back the same way. The rules are the app's one
    /// text decoder (TextFileCodec), shared with the viewer. When the bytes can't be read so
    /// that a save would return them unchanged, the text is still shown, flagged non-decodable:
    /// the caller opens the document read-only. Shared by both the standalone editor window
    /// and the embedded editor panel.
    nonisolated static func decodeText(_ data: Data) -> (text: String, encoding: TextFileEncoding, decodable: Bool) {
        if let exact = TextFileCodec.decodeForEditing(data) { return (exact.text, exact.encoding, true) }
        let shown = TextFileCodec.decodeForDisplay(data)
        return (shown.text, shown.encoding, false)
    }

    static func detectLanguage(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        let name = (path as NSString).lastPathComponent.lowercased()

        // Check filename first
        if name == "dockerfile" { return "dockerfile" }
        if name == "makefile" || name == "gnumakefile" { return "makefile" }
        if name.hasSuffix(".d.ts") { return "typescript" }

        if let known = extensionToMonacoLanguage[ext] { return known }
        // Без расширения или с незнакомым — то же, что у раскраски в просмотре: имя файла
        // (.zshrc, Gemfile) и первая строка (#!/usr/bin/env python3, <?php).
        if let id = CodeLanguage.fromName(name), let monaco = CodeLanguage.monacoID(for: id) {
            return monaco
        }
        if CodeLanguage.mayGuess(path: path), let head = firstLines(of: path),
           let id = CodeLanguage.fromFirstLines(head), let monaco = CodeLanguage.monacoID(for: id) {
            return monaco
        }
        return "plaintext"
    }

    /// Начало файла — только если он здесь, на диске: заглушку облака чтение заставило бы
    /// качаться, а редактор ждал бы её на главном потоке.
    private static func firstLines(of path: String) -> String? {
        guard !CloudAppStatus.isDataless(path), let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1024), !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

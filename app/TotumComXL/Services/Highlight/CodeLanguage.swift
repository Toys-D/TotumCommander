import Foundation

/// На каком языке написан файл — для раскраски кода в просмотре и выбора языка в редакторе.
///
/// Спрашивается по порядку: имя файла (Dockerfile, .zshrc), расширение, первая строка
/// (`#!/usr/bin/env python3`, `<?php`, строка режима Emacs или Vim). Если и так не ясно, а
/// расширения нет или оно незнакомое, язык угадывает движок по содержимому
/// (`SyntaxHighlighter.guess`). Имена языков — имена highlight.js.
enum CodeLanguage {

    // MARK: - По имени

    private static let byName: [String: String] = [
        "dockerfile": "dockerfile", "containerfile": "dockerfile",
        "makefile": "makefile", "gnumakefile": "makefile", "bsdmakefile": "makefile",
        "cmakelists.txt": "cmake",
        "gemfile": "ruby", "rakefile": "ruby", "podfile": "ruby", "vagrantfile": "ruby",
        "brewfile": "ruby", "fastfile": "ruby", "appfile": "ruby", "guardfile": "ruby",
        "jenkinsfile": "groovy",
        ".bashrc": "bash", ".bash_profile": "bash", ".bash_login": "bash", ".bash_logout": "bash",
        ".bash_aliases": "bash", ".zshrc": "bash", ".zshenv": "bash", ".zprofile": "bash",
        ".zlogin": "bash", ".zlogout": "bash", ".profile": "bash", ".kshrc": "bash",
        ".envrc": "bash",
        ".gitconfig": "ini", ".gitmodules": "ini", ".editorconfig": "ini", ".npmrc": "ini",
        ".env": "ini",
        "nginx.conf": "nginx", "httpd.conf": "apache", ".htaccess": "apache",
        "package.resolved": "json", ".babelrc": "json", ".eslintrc": "json", ".prettierrc": "json",
        "pipfile": "ini", "cargo.lock": "ini", "go.mod": "go",
    ]

    static func fromName(_ name: String) -> String? {
        byName[name.lowercased()]
    }

    // MARK: - По расширению

    /// Расширения, которые и так ясны. Остальные движок узнаёт по псевдонимам своих языков.
    private static let byExtension: [String: String] = [
        "swift": "swift",
        "c": "c", "h": "c",
        "cpp": "cpp", "cxx": "cpp", "cc": "cpp", "c++": "cpp", "hpp": "cpp", "hxx": "cpp", "hh": "cpp",
        "ino": "cpp", "cu": "cpp",
        "m": "objectivec", "mm": "objectivec",
        "cs": "csharp", "csx": "csharp",
        "java": "java", "kt": "kotlin", "kts": "kotlin", "scala": "scala", "sc": "scala",
        "groovy": "groovy", "gradle": "gradle",
        "go": "go", "rs": "rust", "dart": "dart", "zig": "zig",
        "py": "python", "pyw": "python", "pyi": "python", "pyx": "python",
        "rb": "ruby", "erb": "erb", "gemspec": "ruby", "rake": "ruby",
        "pl": "perl", "pm": "perl", "t": "perl",
        "php": "php", "phtml": "php",
        "lua": "lua", "r": "r", "jl": "julia",
        "ex": "elixir", "exs": "elixir", "erl": "erlang", "hrl": "erlang",
        "hs": "haskell", "lhs": "haskell", "ml": "ocaml", "mli": "ocaml",
        "fs": "fsharp", "fsx": "fsharp", "fsi": "fsharp",
        "clj": "clojure", "cljs": "clojure", "cljc": "clojure", "edn": "clojure",
        "lisp": "lisp", "el": "lisp", "scm": "scheme", "rkt": "scheme",
        "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "javascript",
        "ts": "typescript", "tsx": "typescript", "mts": "typescript", "cts": "typescript",
        "coffee": "coffeescript", "litcoffee": "coffeescript",
        "html": "xml", "htm": "xml", "xhtml": "xml", "xml": "xml", "xsl": "xml", "xslt": "xml",
        "svg": "xml", "plist": "xml", "storyboard": "xml", "xib": "xml", "csproj": "xml",
        "vue": "xml", "svelte": "xml", "rss": "xml", "atom": "xml", "xaml": "xml",
        "css": "css", "scss": "scss", "sass": "scss", "less": "less", "styl": "stylus",
        "json": "json", "jsonc": "json", "json5": "json", "geojson": "json", "webmanifest": "json",
        "ipynb": "json",
        "yaml": "yaml", "yml": "yaml",
        "toml": "ini", "ini": "ini", "cfg": "ini", "conf": "ini", "properties": "properties",
        "sh": "bash", "bash": "bash", "zsh": "bash", "ksh": "bash", "command": "bash", "tool": "bash",
        "fish": "bash",
        "ps1": "powershell", "psm1": "powershell", "psd1": "powershell",
        "bat": "dos", "cmd": "dos",
        "sql": "sql", "mysql": "sql", "pgsql": "pgsql", "psql": "pgsql",
        "md": "markdown", "markdown": "markdown", "mdx": "markdown",
        "tex": "latex", "latex": "latex", "sty": "latex", "cls": "latex", "bib": "latex",
        "diff": "diff", "patch": "diff",
        "dockerfile": "dockerfile", "mk": "makefile", "mak": "makefile", "cmake": "cmake",
        "proto": "protobuf", "graphql": "graphql", "gql": "graphql",
        "vb": "vbnet", "vbs": "vbscript", "bas": "basic",
        "pas": "delphi", "dpr": "delphi", "pp": "delphi",
        "asm": "x86asm", "nasm": "x86asm",
        "v": "verilog", "sv": "verilog", "vhd": "vhdl", "vhdl": "vhdl",
        "glsl": "glsl", "vert": "glsl", "frag": "glsl", "hlsl": "cpp", "metal": "cpp",
        "applescript": "applescript", "scpt": "applescript",
        "awk": "awk", "tcl": "tcl", "nim": "nim", "cr": "crystal", "d": "d",
        "f": "fortran", "f90": "fortran", "f95": "fortran", "for": "fortran",
        "pro": "prolog", "elm": "elm", "purs": "haskell", "nix": "nix",
        "tf": "ini", "hcl": "ini",
        "twig": "twig", "hbs": "handlebars", "handlebars": "handlebars", "mustache": "handlebars",
        "http": "http", "nginx": "nginx", "vim": "vim", "reg": "ini",
        "csv": "", "tsv": "",
    ]

    /// Обычный текст: не раскрашивается и не угадывается. В журнале или таблице всегда
    /// найдётся «похожее на код», и текст пестрил бы без толку.
    private static let plainExtensions: Set<String> = [
        "txt", "text", "log", "out", "err", "csv", "tsv", "nfo", "lst", "srt", "vtt", "sub",
    ]

    static func fromExtension(_ ext: String) -> String? {
        let ext = ext.lowercased()
        guard !plainExtensions.contains(ext), let id = byExtension[ext], !id.isEmpty else { return nil }
        return id
    }

    /// Можно ли угадывать язык по содержимому: только когда расширения нет или оно незнакомое.
    /// Известное расширение уже сказало своё, а текст и журналы не угадываются вовсе.
    static func mayGuess(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        if fromName(name) != nil { return false }
        if ext.isEmpty { return true }
        return !plainExtensions.contains(ext) && byExtension[ext] == nil
    }

    // MARK: - По первой строке

    /// Программа в строке `#!` → язык.
    private static let interpreters: [(prefix: String, language: String)] = [
        ("python", "python"), ("pypy", "python"),
        ("bash", "bash"), ("zsh", "bash"), ("sh", "bash"), ("ksh", "bash"), ("dash", "bash"), ("fish", "bash"),
        ("node", "javascript"), ("nodejs", "javascript"), ("deno", "typescript"), ("bun", "javascript"),
        ("ts-node", "typescript"),
        ("ruby", "ruby"), ("perl", "perl"), ("php", "php"), ("lua", "lua"), ("swift", "swift"),
        ("osascript", "applescript"), ("tclsh", "tcl"), ("wish", "tcl"), ("rscript", "r"),
        ("awk", "awk"), ("gawk", "awk"), ("make", "makefile"), ("pwsh", "powershell"),
        ("elixir", "elixir"), ("escript", "erlang"), ("runhaskell", "haskell"), ("julia", "julia"),
        ("groovy", "groovy"), ("kotlin", "kotlin"), ("scala", "scala"), ("dart", "dart"),
    ]

    /// Строка режима: `-*- mode: python -*-`, `vim: set ft=python:`, `vim: syntax=sh`.
    private static let modeline = try! NSRegularExpression(
        pattern: #"(?:-\*-.*?mode:\s*([A-Za-z0-9+#-]+)|vim?:.*?\b(?:ft|filetype|syntax)=([A-Za-z0-9+#-]+))"#,
        options: [.caseInsensitive])

    /// Как называют язык в строках режима — имя языка highlight.js.
    private static let modeNames: [String: String] = [
        "python": "python", "py": "python", "sh": "bash", "bash": "bash", "zsh": "bash",
        "shell-script": "bash", "javascript": "javascript", "js": "javascript", "typescript": "typescript",
        "ts": "typescript", "ruby": "ruby", "perl": "perl", "php": "php", "lua": "lua", "swift": "swift",
        "c": "c", "cpp": "cpp", "c++": "cpp", "objc": "objectivec", "java": "java", "go": "go",
        "rust": "rust", "yaml": "yaml", "json": "json", "xml": "xml", "html": "xml", "css": "css",
        "markdown": "markdown", "make": "makefile", "makefile": "makefile", "sql": "sql",
        "conf": "ini", "dosini": "ini", "ini": "ini", "lisp": "lisp", "emacs-lisp": "lisp",
        "tcl": "tcl", "dockerfile": "dockerfile", "nginx": "nginx", "vim": "vim",
    ]

    static func fromFirstLines(_ text: String) -> String? {
        let lines = text.prefix(2000).split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        guard let first = lines.first.map({ $0.trimmingCharacters(in: .whitespaces) }) else { return nil }
        if first.hasPrefix("#!") { return interpreter(in: String(first.dropFirst(2))) }
        let lower = first.lowercased()
        if lower.hasPrefix("<?php") { return "php" }
        if lower.hasPrefix("<?xml") || lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            return "xml"
        }
        for line in lines.prefix(2) {
            let s = String(line)
            guard let match = modeline.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { continue }
            for group in 1...2 {
                if let r = Range(match.range(at: group), in: s), let id = modeNames[s[r].lowercased()] {
                    return id
                }
            }
        }
        return nil
    }

    /// `/usr/bin/env -S python3 -u` → python.
    private static func interpreter(in line: String) -> String? {
        var words = line.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }
        var program = (words.removeFirst() as NSString).lastPathComponent
        if program == "env" {
            // env пропускает свои ключи (-S, -i, A=B) — программа идёт после них.
            guard let next = words.first(where: { !$0.hasPrefix("-") && !$0.contains("=") }) else { return nil }
            program = (next as NSString).lastPathComponent
        }
        let lower = program.lowercased()
        // python3.12, lua5.4, ruby2.7 — без номера версии.
        let bare = String(lower.prefix { !$0.isNumber && $0 != "." })
        return interpreters.first { $0.prefix == bare || $0.prefix == lower }?.language
    }

    // MARK: - Всё вместе

    /// Язык по имени, расширению и первой строке. nil — так не узнать: можно угадывать
    /// (`mayGuess`) или показать текстом.
    static func detect(path: String, text: String) -> String? {
        let name = (path as NSString).lastPathComponent
        if let id = fromName(name) { return id }
        let ext = (name as NSString).pathExtension.lowercased()
        if plainExtensions.contains(ext) { return nil }
        if let id = fromExtension(ext) { return id }
        return fromFirstLines(text)
    }

    // MARK: - По устройству текста

    /// JSON, XML и Markdown видны по устройству, без очков движка: тот путает JSON с Kotlin.
    static func fromStructure(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return nil }
        if first == "{" || first == "[", trimmed.utf8.count <= 2_000_000,
           let data = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil {
            return "json"
        }
        if first == "<", trimmed.contains("</") || trimmed.contains("/>") { return "xml" }
        let lines = trimmed.prefix(4000).split(separator: "\n", omittingEmptySubsequences: true)
        if let head = lines.first, head.range(of: #"^#{1,6} \S"#, options: .regularExpression) != nil,
           trimmed.contains("](") || trimmed.contains("\n- ") || trimmed.contains("\n* ")
            || trimmed.contains("\n```") || lines.dropFirst().contains(where: { $0.hasPrefix("## ") }) {
            return "markdown"
        }
        return nil
    }

    /// Журнал: строки начинаются со времени. Угадыватель находит в них «селекторы» CSS с
    /// высокими очками — поэтому журналы не угадываются вовсе.
    static func looksLikeLog(_ text: String) -> Bool {
        let lines = text.prefix(8000).split(separator: "\n", omittingEmptySubsequences: true).prefix(30)
        guard lines.count >= 2 else { return false }
        let stamped = lines.filter { line in
            line.range(of: #"^\[?(\d{4}[-./]\d{2}[-./]\d{2}|\d{2}:\d{2}:\d{2}|[A-Z][a-z]{2} +\d{1,2} \d{2}:\d{2})"#,
                       options: .regularExpression) != nil
        }
        return stamped.count * 2 >= lines.count
    }

    /// Близкие языки: угадыватель путает их между собой, и отрыв считается от других семей.
    static func family(of id: String) -> [String] {
        let families: [[String]] = [
            ["css", "scss"], ["c", "cpp", "objectivec"], ["javascript", "typescript"],
            ["java", "kotlin", "csharp"], ["bash", "powershell", "makefile", "dockerfile"], ["ini", "yaml"],
        ]
        return families.first { $0.contains(id) } ?? [id]
    }

    /// Что угадывает движок, когда расширение молчит: частые языки. Среди всех 194 он путается
    /// (Swift признал за GML) и думает в десять раз дольше.
    static let guessable = [
        "bash", "c", "cpp", "csharp", "css", "diff", "dockerfile", "go", "ini", "java", "javascript",
        "json", "kotlin", "lua", "makefile", "markdown", "objectivec", "perl", "php", "powershell",
        "python", "ruby", "rust", "scss", "sql", "swift", "typescript", "xml", "yaml",
    ]

    // MARK: - Редактор F4

    /// Имя языка Monaco для имени языка highlight.js — когда редактор узнал язык не по
    /// расширению, а по имени файла или первой строке.
    static func monacoID(for id: String) -> String? {
        let map: [String: String] = [
            "bash": "shell", "objectivec": "objective-c", "dos": "bat", "makefile": "plaintext",
            "nginx": "plaintext", "apache": "plaintext", "cmake": "plaintext", "applescript": "plaintext",
            "awk": "plaintext", "vbnet": "vb", "delphi": "pascal", "x86asm": "mips", "erb": "ruby",
            "latex": "plaintext", "properties": "ini", "pgsql": "pgsql", "gradle": "java",
            "groovy": "java",
        ]
        let mapped = map[id] ?? id
        return monacoLanguages.contains(mapped) ? mapped : nil
    }

    /// Языки, модули которых лежат в monaco/vs/basic-languages, и JSON со своим модулем.
    private static let monacoLanguages: Set<String> = [
        "bat", "c", "clojure", "coffee", "cpp", "csharp", "css", "dart", "dockerfile", "elixir", "fsharp",
        "go", "graphql", "html", "ini", "java", "javascript", "json", "julia", "kotlin", "less", "lua",
        "markdown", "mips", "mysql", "objective-c", "pascal", "perl", "pgsql", "php", "powershell",
        "protobuf", "python", "r", "ruby", "rust", "scala", "scheme", "scss", "shell", "sql", "swift",
        "tcl", "twig", "typescript", "vb", "xml", "yaml",
    ]
}

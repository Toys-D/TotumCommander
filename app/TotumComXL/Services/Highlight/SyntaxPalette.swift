import AppKit

/// Цвета раскраски кода по теме текста — в тон редактору F4 (Monaco «vs», «vs-dark»,
/// «hc-black»), чтобы файл в просмотре и в редакторе читался одинаково.
///
/// «Системная» тема — цвета, которые сами меняются со светлого на тёмный вместе с видом
/// (программы или прокрутки с текстом). Остальные темы держат свои цвета.
enum SyntaxPalette {

    /// Роль куска кода — одна на несколько видов highlight.js.
    enum Role: CaseIterable {
        case keyword, type, function, string, number, comment, meta, variable, attribute, tag, tagName
        case selector, escape, regexp, section, link, addition, deletion
    }

    static func role(for scope: String) -> Role? {
        // «title.function.invoke» → «title.function»; «meta keyword» (два вида) → последний.
        let last = scope.split(separator: " ").last.map(String.init) ?? scope
        let parts = last.split(separator: ".").map(String.init)
        guard let head = parts.first else { return nil }
        switch head {
        case "keyword", "literal", "template-tag", "template-variable", "doctag":
            return .keyword
        case "built_in", "type":
            return .type
        case "title":
            if parts.count > 1, parts[1] == "class" { return .type }
            return .function
        case "string", "char": return parts.count > 1 && parts[1] == "escape" ? .escape : .string
        case "subst": return nil
        case "number": return .number
        case "comment", "quote": return .comment
        case "meta":
            if parts.count > 1 && parts[1] == "string" { return .string }
            if parts.count > 1 && parts[1] == "keyword" { return .keyword }
            return .meta
        case "variable":
            if parts.count > 1 && parts[1] == "language" { return .keyword }
            return .variable
        case "attr", "attribute": return .attribute
        // Свойство через точку (`.isEmpty`) — цветом имени, а не красным атрибута HTML.
        case "property": return .variable
        case "tag": return .tag
        case "name": return .tagName
        case "selector-tag", "selector-id", "selector-class", "selector-attr", "selector-pseudo":
            return .selector
        case "regexp": return .regexp
        case "symbol", "bullet": return .number
        case "section", "strong", "emphasis": return .section
        case "link": return .link
        case "addition": return .addition
        case "deletion": return .deletion
        default: return nil
        }
    }

    // MARK: - Цвета

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }

    private static let light: [Role: NSColor] = [
        .keyword: rgb(0x0000FF), .type: rgb(0x267F99), .function: rgb(0x795E26), .string: rgb(0xA31515),
        .number: rgb(0x098658), .comment: rgb(0x008000), .meta: rgb(0x8B5CF6), .variable: rgb(0x001080),
        .attribute: rgb(0xE50000), .tag: rgb(0x800000), .tagName: rgb(0x800000), .selector: rgb(0x800000),
        .escape: rgb(0xEE0000), .regexp: rgb(0x811F3F), .section: rgb(0x0451A5), .link: rgb(0x0070C1),
        .addition: rgb(0x098658), .deletion: rgb(0xA31515),
    ]

    private static let dark: [Role: NSColor] = [
        .keyword: rgb(0x569CD6), .type: rgb(0x4EC9B0), .function: rgb(0xDCDCAA), .string: rgb(0xCE9178),
        .number: rgb(0xB5CEA8), .comment: rgb(0x6A9955), .meta: rgb(0xC586C0), .variable: rgb(0x9CDCFE),
        .attribute: rgb(0x9CDCFE), .tag: rgb(0x808080), .tagName: rgb(0x569CD6), .selector: rgb(0xD7BA7D),
        .escape: rgb(0xD7BA7D), .regexp: rgb(0xD16969), .section: rgb(0x569CD6), .link: rgb(0x3794FF),
        .addition: rgb(0x89D185), .deletion: rgb(0xF48771),
    ]

    private static let contrast: [Role: NSColor] = [
        .keyword: rgb(0x6FC3FF), .type: rgb(0x4EF0D0), .function: rgb(0xFFFF8F), .string: rgb(0xFFA07A),
        .number: rgb(0xC8F5C0), .comment: rgb(0x7CD67C), .meta: rgb(0xFF9CFF), .variable: rgb(0xB8E8FF),
        .attribute: rgb(0xB8E8FF), .tag: rgb(0xC0C0C0), .tagName: rgb(0x6FC3FF), .selector: rgb(0xFFD780),
        .escape: rgb(0xFFD780), .regexp: rgb(0xFF8080), .section: rgb(0x6FC3FF), .link: rgb(0x52B0FF),
        .addition: rgb(0xA0F0A0), .deletion: rgb(0xFF9C9C),
    ]

    /// Системные — по одному на роль: один и тот же цвет и при повторном вызове, иначе
    /// одинаковые куски текста не склеиваются в один отрезок.
    private static let system: [Role: NSColor] = {
        var out: [Role: NSColor] = [:]
        for role in Role.allCases {
            guard let l = light[role], let d = dark[role] else { continue }
            out[role] = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l
            }
        }
        return out
    }()

    static func color(for scope: String, theme: TextTheme) -> NSColor? {
        guard let role = role(for: scope) else { return nil }
        switch theme {
        case .system: return system[role]
        case .light: return light[role]
        case .dark: return dark[role]
        case .contrast: return contrast[role]
        }
    }

    /// Положить раскраску на текст: сначала всё цветом текста `base` (так смена темы
    /// перекрашивает, а не накладывает поверх), потом каждый кусок своим. Без `base` —
    /// только куски, остальное как было. `offset` — где в тексте начинается раскрашенный код.
    static func apply(_ spans: [SyntaxHighlighter.Span], to text: NSMutableAttributedString,
                      theme: TextTheme, base: NSColor?, offset: Int = 0, within: NSRange? = nil) {
        let whole = within ?? NSRange(location: 0, length: text.length)
        guard whole.length > 0, NSMaxRange(whole) <= text.length else { return }
        text.beginEditing()
        if let base { text.addAttribute(.foregroundColor, value: base, range: whole) }
        for span in spans {
            guard let color = color(for: span.scope, theme: theme) else { continue }
            let range = NSRange(location: span.range.location + offset, length: span.range.length)
            guard range.location >= whole.location, NSMaxRange(range) <= NSMaxRange(whole) else { continue }
            text.addAttribute(.foregroundColor, value: color, range: range)
        }
        text.endEditing()
    }
}

import AppKit

/// Цвет значка в туннеле.
///
/// Серые значки сливались в одну полосу — глаз не цеплялся ни за что. Теперь у каждой папки и
/// операции свой цвет сразу: у известных — подобранный, у остальных — по имени, устойчиво от
/// запуска к запуску. Любой меняется правой кнопкой ▸ «Цвет», а флажок в настройках
/// возвращает серые. Цвета — системные: в светлой и тёмной теме они сами подстраиваются.
enum TunnelIconTint: String, CaseIterable, Codable {
    case blue, indigo, purple, pink, red, orange, brown, green, mint, teal, cyan

    /// Записанный цвет «Без цвета»: значок серый, даже когда цвета включены.
    static let noneValue = "none"

    var color: NSColor {
        switch self {
        case .blue: return .systemBlue
        case .indigo: return .systemIndigo
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .brown: return .systemBrown
        case .green: return .systemGreen
        case .mint: return .systemMint
        case .teal: return .systemTeal
        case .cyan: return .systemCyan
        }
    }

    var titleKey: String { "tunnel.color.\(rawValue)" }

    // MARK: Цвет по умолчанию

    /// Красный — знак удаления: случайной папке или команде он не достаётся.
    private static let forUnknown: [TunnelIconTint] = allCases.filter { $0 != .red }

    static func automatic(folder path: String, home: String = NSHomeDirectory()) -> TunnelIconTint {
        let known: [String: TunnelIconTint] = [
            "/Applications": .blue,
            home + "/Desktop": .indigo,
            home + "/Documents": .orange,
            home + "/Downloads": .green,
            home + "/Movies": .purple,
            home + "/Music": .pink,
            home + "/Pictures": .teal,
        ]
        if let tint = known[(path as NSString).standardizingPath] { return tint }
        return forUnknown[stableIndex(path, count: forUnknown.count)]
    }

    /// Кнопка «Сеть» — у неё записи нет, цвет постоянный.
    static let network: TunnelIconTint = .cyan

    static func automatic(action key: String) -> TunnelIconTint {
        let known: [String: TunnelIconTint] = [
            "builtin:copy": .blue,
            "builtin:move": .indigo,
            "builtin:delete": .red,
            "builtin:mkdir": .orange,
            "builtin:view": .teal,
            "builtin:edit": .purple,
        ]
        if let tint = known[key] { return tint }
        return forUnknown[stableIndex(key, count: forUnknown.count)]
    }

    /// Номер по строке, одинаковый в каждом запуске. `hashValue` Swift перемешивает при
    /// каждом старте — цвет своей папки скакал бы. FNV-1a по байтам UTF-8.
    static func stableIndex(_ text: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Int(hash % UInt64(count))
    }

    /// Итоговый цвет: выключены цвета или «Без цвета» — nil (серый); выбранный рукой —
    /// главнее подобранного.
    static func resolve(stored: String?, automatic: TunnelIconTint, colored: Bool) -> TunnelIconTint? {
        guard colored else { return nil }
        guard let stored else { return automatic }
        if stored == noneValue { return nil }
        return TunnelIconTint(rawValue: stored) ?? automatic
    }

    // MARK: Настройки

    static let coloredKey = "tunnel.icons.colored"

    static func isColored(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: coloredKey) as? Bool ?? true
    }

    // MARK: Кружок для меню

    /// Кружок цвета для пункта меню; у выбранного — белая галочка внутри. Рисуется в момент
    /// показа, поэтому системный цвет берётся для той темы, в которой меню открыто.
    static func swatch(_ color: NSColor?, checked: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            if let color {
                color.setFill()
                circle.fill()
            } else {
                // «Без цвета» — пустой кружок цветом подписей.
                NSColor.secondaryLabelColor.setStroke()
                circle.lineWidth = 1.2
                circle.stroke()
            }
            if checked {
                let mark = NSBezierPath()
                mark.move(to: NSPoint(x: rect.minX + 4, y: rect.midY))
                mark.line(to: NSPoint(x: rect.minX + 6.2, y: rect.minY + 4.4))
                mark.line(to: NSPoint(x: rect.maxX - 3.8, y: rect.maxY - 4.4))
                mark.lineWidth = 1.6
                mark.lineCapStyle = .round
                mark.lineJoinStyle = .round
                (color == nil ? NSColor.labelColor : NSColor.white).setStroke()
                mark.stroke()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Размер и вид значков туннеля: цветной рисунок или цветная плитка с белым значком.
struct TunnelIconLook: Equatable {
    enum Style: String, CaseIterable {
        /// Красится сам значок, фон прозрачный — как в боковой панели Finder.
        case glyph
        /// Скруглённый цветной квадрат с белым значком — как в Системных настройках.
        case tile

        var titleKey: String { "design.tunnelIcons.style.\(rawValue)" }
    }

    static let styleKey = "tunnel.icons.style"
    static let sizeKey = "tunnel.icons.size"
    static let defaultSize: Double = 11
    static let sizeRange: ClosedRange<Double> = 9...22

    /// Размер значка, pt.
    var size: CGFloat
    var style: Style
    /// Сколько места есть по ширине: плитка шире туннеля не бывает.
    var maxBox: CGFloat

    static let standard = TunnelIconLook(size: CGFloat(defaultSize), style: .glyph, maxBox: 28)

    static func clampedSize(_ value: Double) -> Double {
        min(max(value, sizeRange.lowerBound), sizeRange.upperBound)
    }

    /// Сторона места под значок: у плитки — сама плитка, у рисунка — рамка чуть шире значка.
    var boxSide: CGFloat {
        switch style {
        case .glyph: return (size * 1.65).rounded()
        case .tile: return min((size * 1.75).rounded(), max(maxBox, 12))
        }
    }

    /// Размер рисунка: в плитке он меньше самой плитки, чтобы вокруг оставалось поле.
    var glyphSize: CGFloat {
        switch style {
        case .glyph: return size
        case .tile: return (boxSide * 0.56).rounded()
        }
    }

    static func current(maxBox: CGFloat, defaults: UserDefaults = .standard) -> TunnelIconLook {
        let stored = defaults.object(forKey: sizeKey) as? Double ?? defaultSize
        let style = Style(rawValue: defaults.string(forKey: styleKey) ?? "") ?? .glyph
        return TunnelIconLook(size: CGFloat(clampedSize(stored)), style: style, maxBox: maxBox)
    }
}

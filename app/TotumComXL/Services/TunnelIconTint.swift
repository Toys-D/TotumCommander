import AppKit

/// Цвет значка в туннеле.
///
/// По умолчанию значки без цвета — серые, как подписи. Цвет даёт сам человек: правой кнопкой
/// по значку ▸ «Цвет». Флажок в настройках гасит и выбранные цвета разом. Цвета — системные:
/// в светлой и тёмной теме они сами подстраиваются.
enum TunnelIconTint: String, CaseIterable, Codable {
    case blue, indigo, purple, pink, red, orange, brown, green, mint, teal, cyan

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

    // MARK: Итоговый цвет

    /// Что рисовать: записанный цвет, пока цвета включены; иначе nil — серый. Без записи —
    /// серый: цвет по умолчанию никому не назначается. Запись «none» прежних сборок («Без
    /// цвета» поверх подобранного) именем цвета не является и тоже даёт серый.
    static func resolve(stored: String?, colored: Bool) -> TunnelIconTint? {
        guard colored, let stored else { return nil }
        return TunnelIconTint(rawValue: stored)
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

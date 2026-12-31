import AppKit
import Combine

/// Ширина туннеля: пределы и расчёт, когда его тянут мышью за край. Без экрана — чтобы проверять.
enum TunnelWidth {
    static let defaultsKey = "centerDividerWidth"
    static let standard: CGFloat = 36
    /// Одни пределы и у мыши, и у ползунка в настройках.
    static let range: ClosedRange<CGFloat> = 20...240
    /// Уже этого панель со списком не бывает; сколько ей нужно на деле, говорит она сама.
    static let panelMinimum: CGFloat = 200

    /// Край туннеля, за который тянут.
    enum Edge: CaseIterable { case left, right }

    /// Ширина из настроек; не задана — обычная.
    static func stored(_ defaults: UserDefaults = .standard) -> CGFloat {
        let raw = CGFloat(defaults.double(forKey: defaultsKey))
        guard raw.isFinite, raw > 0 else { return standard }
        return min(max(raw, range.lowerBound), range.upperBound)
    }

    /// Край провели на `dx` вправо. `room` — сколько панель за этим краем может отдать.
    static func dragged(from start: CGFloat, by dx: CGFloat, edge: Edge, room: CGFloat) -> CGFloat {
        let wanted = (start + (edge == .right ? dx : -dx)).rounded()
        let most = min(range.upperBound, start + max(0, room))
        return min(max(wanted, range.lowerBound), max(most, range.lowerBound))
    }

    /// С какой ширины кнопки встают строками «значок — имя». Раньше порог был один, 100, и
    /// чуть шире него имена обрезались, хотя в туннеле поуже, под значками, были видны целиком.
    /// Теперь — когда влезает самое длинное имя, но не позже 150: одна папка с именем в
    /// полэкрана не должна держать столбиком весь широкий туннель.
    static func rowThreshold(labels: [String], fontSize: CGFloat, iconBox: CGFloat) -> CGFloat {
        min(max(rowWidth(labels: labels, fontSize: fontSize, iconBox: iconBox), 100), 150)
    }

    /// Сколько нужно строке с самым длинным из имён.
    static func rowWidth(labels: [String], fontSize: CGFloat, iconBox: CGFloat) -> CGFloat {
        let longest = longestLabel(labels, fontSize: fontSize)
        // Зазоров два: после значка и после имени — там пружина, прижимающая строку влево.
        return (rowPadding * 2 + iconBox + rowSpacing * 2 + longest).rounded(.up) + 1
    }

    /// Доли панелей над кнопками. Не помещаются и сжатыми до предела — целыми, без пробелов.
    static func ratioText(_ ratio: CGFloat, width: CGFloat, fontSize: CGFloat) -> String {
        let full = String(format: "%.1f / %.1f", ratio * 100, (1 - ratio) * 100)
        let smallest = NSFont.systemFont(ofSize: fontSize * TunnelLabelFont.readoutMinimumScale(fontSize))
        if (full as NSString).size(withAttributes: [.font: smallest]).width + 1 <= width { return full }
        let left = Int((ratio * 100).rounded())
        return "\(left)/\(100 - left)"
    }

    private static func longestLabel(_ labels: [String], fontSize: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize)
        return labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
    }

    /// Отступ строк слева — такой, чтобы столбик «значок и имя» стоял по середине туннеля.
    /// Один на все строки, по самому длинному имени: значки остаются друг под другом.
    static func rowInset(labels: [String], width: CGFloat, fontSize: CGFloat, iconBox: CGFloat) -> CGFloat {
        let column = iconBox + rowSpacing + longestLabel(labels, fontSize: fontSize)
        return max(rowPadding, ((width - column) / 2).rounded(.down))
    }

    /// Поля строки и зазор между значком и именем — их же ставит кнопка туннеля.
    static let rowPadding: CGFloat = 12
    static let rowSpacing: CGFloat = 6
}

/// Ширина туннеля на экране — своя у каждого окна. Пока край тянут или окно узкое, она не та,
/// что в настройках, и кнопки должны рисоваться по ней. nil — окно ещё не сказало: берётся настройка.
@MainActor
final class TunnelWidthState: ObservableObject {
    @Published var shown: CGFloat?
}

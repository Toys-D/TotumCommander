import AppKit

/// Щипок двумя пальцами над списком файлов: разводят — крупнее, сводят — мельче, как
/// увеличение в браузере. Работает во всех видах.
///
/// Меняет те же настройки, что ползунки, и в тех же пределах:
/// - значки — размер клетки, пока столбцы «Авто» (при заданных столбцах ползунок размера не
///   работает), иначе число столбцов; число строк — если оно задано;
/// - подробный и краткий виды — размер шрифта, масштаб значков и высоту строки вместе. Строка
///   всегда вмещает значок и текст с запасом: крупные значки соседних строк не наезжают друг на
///   друга, а при сильном уменьшении строка не сжимается в нитку.
///
/// Пишет в настройки своей программы: у выдвижной панели они свои, у Totum свои.
struct ListPinch {
    enum Kind { case thumbnails, rows }
    let kind: Kind

    init(kind: Kind) { self.kind = kind }

    private enum Start {
        case thumbnails(size: Double, columns: Int, rows: Int)
        case rows(font: Double, iconScale: Double, row: Double)
    }

    /// Что было в начале щипка: весь щипок считается от него, как один жест.
    private var start: Start?
    /// Сколько набрал щипок с начала.
    private var total: CGFloat = 0
    /// Сводить дальше некуда: множитель остаётся больше нуля.
    private static let minimumFactor: Double = 0.05
    /// Шаг размера клетки — тот же, что у ползунка.
    private static let sizeStep: Double = 10
    /// Пределы ползунка размера шрифта.
    private static let fontRange: ClosedRange<Double> = 8...28
    /// Пределы ползунка высоты строки.
    private static let rowRange: ClosedRange<Double> = 18...60

    /// Кому отдать щипок: самому списку, а не строке под пальцами.
    ///
    /// Окно выбирает цель один раз, в начале жеста, и всё продолжение шлёт ей. Строки при
    /// перерисовке списка выбрасываются, и после первого же шага щипок уходил в строку, которой
    /// уже нет: в подробном виде список менялся на одну ступень и замирал. Список остаётся.
    ///
    /// Только начало щипка: после жеста он ещё числится текущим событием, и щелчки, которые
    /// проверяют, что под мышью, не должны уйти списку.
    @MainActor
    static func hitTarget(_ hit: NSView?, list: NSView, event: NSEvent? = NSApp.currentEvent) -> NSView? {
        guard hit != nil, let event, event.type == .magnify,
              event.phase.contains(.began) || event.phase.isEmpty else { return hit }
        return list
    }

    mutating func feed(magnification: CGFloat, phase: NSEvent.Phase, defaults: UserDefaults) {
        if phase.contains(.began) || start == nil {
            start = read(defaults)
            total = 0
        }
        guard let begun = start else { return }
        total += magnification
        Self.apply(begun, factor: max(Self.minimumFactor, 1 + Double(total)), to: defaults)
        if phase.contains(.ended) || phase.contains(.cancelled) { start = nil }
    }

    private func read(_ defaults: UserDefaults) -> Start {
        switch kind {
        case .thumbnails:
            let saved = defaults.object(forKey: PanelAppearanceSettings.thumbnailSizeKey) as? Double
                ?? PanelAppearanceSettings.defaultThumbnailSize
            return .thumbnails(size: Self.clamp(saved, PanelAppearanceSettings.minimumThumbnailSize...PanelAppearanceSettings.maximumThumbnailSize),
                               columns: ThumbnailGrid.count(from: defaults.integer(forKey: ThumbnailGrid.columnsKey)),
                               rows: ThumbnailGrid.count(from: defaults.integer(forKey: ThumbnailGrid.rowsKey)))
        case .rows:
            let font = defaults.object(forKey: PanelAppearanceSettings.listFontSizeKey) as? Double
                ?? PanelAppearanceSettings.defaultListFontSize
            // Масштаб 0 — «не задан», как его читает панель.
            let scale = (defaults.object(forKey: PanelAppearanceSettings.iconScaleKey) as? Double).flatMap { $0 > 0 ? $0 : nil }
                ?? PanelAppearanceSettings.defaultIconScale
            let row = (defaults.object(forKey: PanelAppearanceSettings.listRowHeightKey) as? Double).flatMap { $0 > 0 ? $0 : nil }
                ?? 26
            return .rows(font: Self.clamp(font, Self.fontRange), iconScale: Self.clamp(scale, Self.iconScaleRange),
                         row: Self.clamp(row, Self.rowRange))
        }
    }

    private static var iconScaleRange: ClosedRange<Double> {
        PanelAppearanceSettings.minimumIconScale...PanelAppearanceSettings.maximumIconScale
    }

    private static func apply(_ start: Start, factor: Double, to defaults: UserDefaults) {
        switch start {
        case let .thumbnails(size, columns, rows):
            if columns == 0 {
                let newSize = clamp((size * factor / sizeStep).rounded() * sizeStep,
                                    PanelAppearanceSettings.minimumThumbnailSize...PanelAppearanceSettings.maximumThumbnailSize)
                write(newSize, key: PanelAppearanceSettings.thumbnailSizeKey, to: defaults)
            } else {
                write(count(columns, factor: factor), key: ThumbnailGrid.columnsKey, to: defaults)
            }
            if rows > 0 {
                write(count(rows, factor: factor), key: ThumbnailGrid.rowsKey, to: defaults)
            }
        case let .rows(font, iconScale, row):
            let newFont = clamp((font * factor).rounded(), fontRange)
            let newScale = clamp((iconScale * factor * 100).rounded() / 100, iconScaleRange)
            // Значок списка — 16 точек на масштаб (как его рисует панель). Строка растёт вместе
            // со всем, но не ниже того, что вмещает значок с зазором и текст с полями.
            let needed = max(newFont + 12, max(10, 16 * newScale) + 8)
            let newRow = clamp((max(row * factor, needed) * 2).rounded() / 2, rowRange)
            write(newFont, key: PanelAppearanceSettings.listFontSizeKey, to: defaults)
            write(newScale, key: PanelAppearanceSettings.iconScaleKey, to: defaults)
            write(newRow, key: PanelAppearanceSettings.listRowHeightKey, to: defaults)
        }
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// Крупнее вдвое — клеток в ряд вдвое меньше.
    private static func count(_ start: Int, factor: Double) -> Int {
        let range = ThumbnailGrid.countRange
        return min(max(Int((Double(start) / factor).rounded()), range.lowerBound), range.upperBound)
    }

    /// Только когда значение правда меняется: каждая запись перестраивает список.
    private static func write<Value: Equatable>(_ value: Value, key: String, to defaults: UserDefaults) {
        guard defaults.object(forKey: key) as? Value != value else { return }
        defaults.set(value, forKey: key)
    }
}

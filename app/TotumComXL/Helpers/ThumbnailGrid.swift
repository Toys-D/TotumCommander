import AppKit

/// Сетка вида «Значки»: сколько клеток в ряд и сколько на высоту видимой части.
///
/// «Авто» (0) — как было всегда: клетка квадратная, по ползунку размера. Число столбцов
/// делит ширину между клетками, число строк — высоту. Промежуток — общий с кратким видом
/// (PanelAppearanceSettings.columnGapKey), по слову пользователя.
struct ThumbnailGrid: Equatable {
    /// Столбцов; 0 — по ползунку размера.
    var columns: Int
    /// Строк на высоту видимой части; 0 — клетка квадратная.
    var rows: Int
    /// Ползунок размера клетки.
    var size: CGFloat
    /// Промежуток между клетками, по горизонтали и по вертикали.
    var gap: CGFloat
    /// Сколько нужно под картинкой для двух строк имени (ThumbnailCellLayout.nameRoom). Когда
    /// высоту не задают строки, клетка не ниже картинки с этим местом — выше ширины, как в Finder.
    var nameRoom: CGFloat = 0

    /// Без точек в именах: за ключами с точкой наблюдение настроек не следит.
    static let columnsKey = "thumbnailColumns"
    static let rowsKey = "thumbnailRows"
    static let countRange = 1...12
    /// Поля списка по краям — те же, что у раскладки.
    static let inset: CGFloat = 4
    /// Мельче клетка не бывает: в ней должны поместиться картинка и имя.
    static let minimumCell: CGFloat = 48

    var isCounted: Bool { columns > 0 || rows > 0 }

    /// Число из настроек: 1…12, всё прочее — «Авто».
    static func count(from stored: Int) -> Int {
        stored <= 0 ? 0 : min(stored, countRange.upperBound)
    }

    /// Размер клетки при этой видимой части списка.
    func cell(visible: NSSize) -> NSSize {
        let width = Self.share(of: visible.width, count: columns, gap: gap) ?? size
        let height = Self.share(of: visible.height, count: rows, gap: gap)
            ?? (nameRoom > 0 ? max(width, (width * 0.64).rounded() + nameRoom) : width)
        return NSSize(width: width, height: height)
    }

    /// Сколько клеток этой ширины встаёт в ряд — по нему ходят стрелки вверх и вниз.
    func columnsPerRow(visibleWidth: CGFloat, cellWidth: CGFloat) -> Int {
        let usable = max(1, visibleWidth - 2 * Self.inset + gap)
        return max(1, Int(floor(usable / max(cellWidth + gap, 1))))
    }

    /// Сторона картинки в клетке. В «Авто» — прежние 64 сотых стороны. Когда клетку задают
    /// числа, она меняется вместе с окном, и картинка идёт шагом в 4 точки: иначе эскизы
    /// пересоздавались бы на каждой точке, пока тянут окно.
    func previewSide(cell: NSSize) -> CGFloat {
        let side = min(cell.width, cell.height) * 0.64
        guard isCounted else { return side.rounded() }
        return max(16, floor(side / 4) * 4)
    }

    /// Доля длины на одну клетку из `count`; nil — «Авто» или длина ещё не известна.
    private static func share(of length: CGFloat, count: Int, gap: CGFloat) -> CGFloat? {
        guard count > 0, length > 0 else { return nil }
        let usable = length - 2 * inset - CGFloat(count - 1) * gap
        return max(minimumCell, floor(usable / CGFloat(count)))
    }
}

import AppKit
import SwiftTerm

// MARK: - Совпадения

/// Совпадение в терминале: строка буфера (счёт от начала истории — как `yDisp`), колонка и
/// ширина в клетках экрана.
struct TerminalMatch: Equatable {
    var row: Int
    var column: Int
    var width: Int
}

/// Поиск по тексту терминала — без вида, на строках буфера.
///
/// Строки берутся у SwiftTerm (`getBufferAsData`): клетка — один знак, пустая клетка — `\0`.
/// Пустая клетка посреди строки на экране — пробел (табуляция, сдвиг курсора); после широкого
/// знака (иероглиф, эмодзи) — его вторая половина, её в тексте нет, но в колонках она есть.
/// Сравнение — общее с просмотром (`ViewerTextSearch`): регистр не различается одинаково.
enum TerminalTextSearch {
    static let matchLimit = ViewerTextSearch.matchLimit

    /// Строки буфера по порядку, пустые тоже.
    static func rows(fromBuffer data: Data) -> [String] {
        var rows = String(decoding: data, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        if rows.last == "" { rows.removeLast() }
        return rows
    }

    /// Все совпадения, сверху вниз и слева направо, без наложений.
    static func matches(of text: String, in rows: [String], limit: Int = matchLimit) -> [TerminalMatch] {
        guard !text.isEmpty, limit > 0 else { return [] }
        let query = ViewerFindQuery(text: text)
        var found: [TerminalMatch] = []
        for (index, row) in rows.enumerated() where !row.isEmpty {
            let line = SearchLine(row)
            for range in ViewerTextSearch.ranges(of: query, in: line.text, limit: limit - found.count) {
                let start = line.columns[range.location]
                let end = line.ends[NSMaxRange(range) - 1]
                found.append(TerminalMatch(row: index, column: start, width: end - start))
            }
            if found.count >= limit { break }
        }
        return found
    }

    /// С какого совпадения начать: последнее, что не ниже нижней строки экрана, — свежий вывод
    /// внизу, искать от него вверх. Если всё ниже — первое.
    static func startIndex(in matches: [TerminalMatch], visibleBottom: Int) -> Int? {
        guard !matches.isEmpty else { return nil }
        return matches.lastIndex { $0.row <= visibleBottom } ?? 0
    }

    /// Куда прокрутить, чтобы строка оказалась посередине экрана; nil — она и так видна.
    static func scrollTarget(toShow row: Int, top: Int, rows: Int, total: Int) -> Int? {
        guard rows > 0, row < top || row >= top + rows else { return nil }
        return min(max(row - rows / 2, 0), max(total - rows, 0))
    }

    /// Рамки совпадений, видимых на экране, в точках вида (начало — левый верхний угол).
    static func rects(for matches: [TerminalMatch], current: Int?, top: Int, rows: Int,
                      cell: CGSize) -> [TerminalSearchMark] {
        matches.enumerated().compactMap { index, match in
            guard match.row >= top, match.row < top + rows else { return nil }
            let rect = CGRect(x: CGFloat(match.column) * cell.width,
                              y: CGFloat(match.row - top) * cell.height,
                              width: CGFloat(match.width) * cell.width, height: cell.height)
            return TerminalSearchMark(rect: rect, isCurrent: index == current)
        }
    }

    /// Строка, в которой ищут: текст и для каждой его единицы UTF-16 — колонка начала знака и
    /// колонка сразу за ним.
    private struct SearchLine {
        let text: NSString
        let columns: [Int]
        let ends: [Int]

        init(_ row: String) {
            var text = String.UnicodeScalarView()
            var columns: [Int] = []
            var ends: [Int] = []
            var previousWasWide = false
            var previousUnits = 0
            for (column, scalar) in row.unicodeScalars.enumerated() {
                if scalar.value == 0, previousWasWide {
                    // Вторая половина широкого знака: в тексте её нет, знак кончается за ней.
                    for unit in (ends.count - previousUnits)..<ends.count { ends[unit] = column + 1 }
                    previousWasWide = false
                    continue
                }
                let shown: Unicode.Scalar = scalar.value == 0 ? " " : scalar
                text.append(shown)
                previousUnits = UTF16.width(shown)
                for _ in 0..<previousUnits {
                    columns.append(column)
                    ends.append(column + 1)
                }
                previousWasWide = scalar.value != 0 && Self.isWide(scalar)
            }
            self.text = String(text) as NSString
            self.columns = columns
            self.ends = ends
        }

        /// Знак в две клетки: восточноазиатское письмо и эмодзи.
        private static func isWide(_ scalar: Unicode.Scalar) -> Bool {
            if scalar.properties.isEmojiPresentation { return true }
            switch scalar.value {
            case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF,
                 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF,
                 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD:
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - Подсветка

/// Рамка совпадения на экране терминала.
struct TerminalSearchMark: Equatable {
    var rect: CGRect
    var isCurrent: Bool
}

/// Подсветка найденного поверх текста терминала. Мышь не ловит: выделение и щелчки — терминалу.
final class TerminalSearchOverlay: NSView {
    /// Цвета — как у поиска в просмотре: все совпадения жёлтым, показанное — оранжевым. Поверх
    /// текста, а не под ним, поэтому прозрачнее: буквы должны читаться.
    static let matchColor = NSColor.systemYellow.withAlphaComponent(0.35)
    static let currentColor = NSColor.systemOrange.withAlphaComponent(0.45)
    static let currentBorder = NSColor.systemOrange

    var marks: [TerminalSearchMark] = [] {
        didSet { if marks != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for mark in marks where mark.rect.intersects(dirtyRect) {
            (mark.isCurrent ? Self.currentColor : Self.matchColor).setFill()
            mark.rect.fill()
            if mark.isCurrent {
                Self.currentBorder.setStroke()
                let border = NSBezierPath(rect: mark.rect.insetBy(dx: 0.75, dy: 0.75))
                border.lineWidth = 1.5
                border.stroke()
            }
        }
    }
}

// MARK: - Поиск в виде терминала

/// Поиск в одной части терминала: что ищем, что нашлось, какое показано, подсветка поверх.
///
/// Новый вывод ищется тоже — с задержкой, пачкой: поток вывода не должен пересчитывать поиск
/// на каждой строке. Показанное совпадение при этом остаётся тем же.
@MainActor
final class TerminalSearchController {
    let overlay = TerminalSearchOverlay()
    private weak var terminalView: SwiftTerm.TerminalView?
    private(set) var query = ""
    private(set) var matches: [TerminalMatch] = []
    private var current: Int?
    private var refreshScheduled = false
    /// Найденное поменялось — для счётчика в поле.
    var onResult: ((ViewerFindResult) -> Void)?

    /// Сколько ждать после вывода, прежде чем искать в нём.
    static let refreshDelay: TimeInterval = 0.15

    init(terminalView: SwiftTerm.TerminalView) {
        self.terminalView = terminalView
        overlay.frame = terminalView.bounds
        overlay.autoresizingMask = [.width, .height]
        terminalView.addSubview(overlay)
    }

    var result: ViewerFindResult {
        ViewerFindResult(count: matches.count, position: current.map { $0 + 1 } ?? 0)
    }

    var currentMatch: TerminalMatch? {
        current.flatMap { matches.indices.contains($0) ? matches[$0] : nil }
    }

    /// Клетка экрана в точках. SwiftTerm свою не открывает, но её даёт размер под колонки и
    /// строки: высота — ровно строки, ширина — колонки плюс полоса прокрутки (всегда «legacy»).
    var cellSize: CGSize {
        guard let view = terminalView else { return .zero }
        let terminal = view.getTerminal()
        guard terminal.rows > 0, terminal.cols > 0 else { return .zero }
        let optimal = view.getOptimalFrameSize()
        let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        return CGSize(width: (optimal.width - scroller) / CGFloat(terminal.cols),
                      height: optimal.height / CGFloat(terminal.rows))
    }

    /// Новый запрос: найти всё и показать ближайшее к низу экрана.
    func search(_ text: String) {
        query = text
        let rows = bufferRows()
        matches = TerminalTextSearch.matches(of: text, in: rows)
        current = TerminalTextSearch.startIndex(in: matches, visibleBottom: visibleBottom)
        reveal(total: rows.count)
        publish()
    }

    /// Следующее совпадение — ниже; после последнего — снова первое.
    func next() { step(1) }

    /// Предыдущее — выше; перед первым — последнее.
    func previous() { step(-1) }

    func clear() {
        query = ""
        matches = []
        current = nil
        publish()
    }

    /// В терминал пришёл вывод: найти и в нём — чуть погодя, одной пачкой.
    func contentChanged() {
        guard !query.isEmpty, !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.refreshDelay) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
        }
    }

    /// Найти заново, оставив показанным то же совпадение (или ближайшее выше него).
    func refresh() {
        guard !query.isEmpty else { return }
        let shown = currentMatch
        matches = TerminalTextSearch.matches(of: query, in: bufferRows())
        if let shown {
            current = matches.firstIndex(of: shown)
                ?? matches.lastIndex { $0.row <= shown.row }
                ?? (matches.isEmpty ? nil : 0)
        } else {
            current = TerminalTextSearch.startIndex(in: matches, visibleBottom: visibleBottom)
        }
        publish()
    }

    /// Терминал прокрутили или поменяли размер: рамки — на новые места.
    func redraw() {
        guard let view = terminalView else { return }
        let terminal = view.getTerminal()
        overlay.marks = TerminalTextSearch.rects(for: matches, current: current,
                                                 top: terminal.buffer.yDisp, rows: terminal.rows,
                                                 cell: cellSize)
    }

    private func step(_ direction: Int) {
        guard !matches.isEmpty else { return }
        let from = current ?? (direction > 0 ? -1 : matches.count)
        current = (from + direction + matches.count) % matches.count
        reveal(total: bufferRows().count)
        publish()
    }

    private func reveal(total: Int) {
        guard let view = terminalView, let match = currentMatch else { return }
        let terminal = view.getTerminal()
        if let target = TerminalTextSearch.scrollTarget(toShow: match.row, top: terminal.buffer.yDisp,
                                                        rows: terminal.rows, total: total) {
            view.scrollTo(row: target)
        }
    }

    private func publish() {
        redraw()
        onResult?(result)
    }

    private var visibleBottom: Int {
        guard let terminal = terminalView?.getTerminal() else { return 0 }
        return terminal.buffer.yDisp + terminal.rows - 1
    }

    private func bufferRows() -> [String] {
        guard let terminal = terminalView?.getTerminal() else { return [] }
        return TerminalTextSearch.rows(fromBuffer: terminal.getBufferAsData(kind: .active))
    }
}

// MARK: - Терминал с поиском

/// Терминал части: обычный SwiftTerm, только сообщает поиску о выводе и прокрутке.
final class SearchableTerminalView: LocalProcessTerminalView {
    /// Пришёл вывод оболочки.
    var onOutput: (() -> Void)?
    /// Текст на экране сдвинулся.
    var onScroll: (() -> Void)?

    override func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)
        onOutput?()
    }

    override func scrolled(source: SwiftTerm.TerminalView, position: Double) {
        super.scrolled(source: source, position: position)
        onScroll?()
    }
}

// MARK: - Поле поиска

/// Поле поиска на полоске над частью терминала: лупа, строка, счётчик. Вид — как у поля поиска
/// просмотра (скруглённая подложка, лупа слева, счётчик «2 из 15»), только всегда тёмное:
/// терминал тёмный в обеих темах.
///
/// Ищет по мере набора. ↩ и ↓ — следующее, ⇧↩ и ↑ — предыдущее, ⎋ — стереть запрос и
/// вернуться в терминал.
final class TerminalSearchField: NSView, NSTextFieldDelegate {
    let textField = NSTextField(string: "")
    let counter = NSTextField(labelWithString: "")
    private let icon = NSImageView()

    var onChange: ((String) -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Поле взяло клавиатуру — его часть становится активной.
    var onFocus: (() -> Void)?

    static let height: CGFloat = 22
    static let preferredWidth: CGFloat = 240
    /// Уже этого поле не ставится: в нём не поместится и слово.
    static let minimumWidth: CGFloat = 90

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        layer?.borderWidth = 0.5

        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)

        textField.placeholderString = L("terminal.search.placeholder")
        textField.font = .systemFont(ofSize: 12)
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.usesSingleLineMode = true
        textField.cell?.isScrollable = true
        textField.cell?.wraps = false
        textField.delegate = self
        addSubview(textField)

        counter.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        counter.textColor = .secondaryLabelColor
        counter.alignment = .right
        addSubview(counter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Клавиатура в поле.
    var holdsKeyboard: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: self)
    }

    /// Взять клавиатуру и выделить запрос — набор сразу заменит его.
    func focus() {
        guard let window else { return }
        if !holdsKeyboard { window.makeFirstResponder(textField) }
        textField.currentEditor()?.selectAll(nil)
    }

    /// Счётчик: «2 из 15», красное «Не найдено», пусто — пока не ищем.
    func show(_ result: ViewerFindResult) {
        let query = textField.stringValue
        counter.stringValue = ViewerFindModel.counterText(result: result, query: query, isSearching: false)
        counter.textColor = !query.isEmpty && result.count == 0 ? .systemRed : .secondaryLabelColor
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        icon.frame = NSRect(x: 7, y: (height - 12) / 2, width: 12, height: 12)
        let counterWidth = counter.stringValue.isEmpty ? 0 : ceil(counter.intrinsicContentSize.width) + 2
        counter.frame = NSRect(x: bounds.width - counterWidth - 6, y: (height - 14) / 2,
                               width: counterWidth, height: 14)
        let left: CGFloat = 23
        let fieldHeight: CGFloat = 16
        textField.frame = NSRect(x: left, y: (height - fieldHeight) / 2,
                                 width: max(0, counter.frame.minX - left - 4), height: fieldHeight)
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) { onFocus?() }

    func controlTextDidChange(_ obj: Notification) { onChange?(textField.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { onPrevious?() } else { onNext?() }
        case #selector(NSResponder.moveDown(_:)):
            onNext?()
        case #selector(NSResponder.moveUp(_:)):
            onPrevious?()
        case #selector(NSResponder.cancelOperation(_:)):
            textField.stringValue = ""
            onCancel?()
        default:
            return false
        }
        return true
    }
}

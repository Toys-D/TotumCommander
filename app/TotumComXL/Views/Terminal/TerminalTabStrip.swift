import AppKit

/// Полоса вкладок над частью терминала — как в Терминале и iTerm: у каждой вкладки своя
/// оболочка, показана одна. Видна, когда вкладок в части больше одной.
///
/// Вкладки — как на полосе вкладок панели: скруглённый верх, прямой низ, заливка цветом
/// вкладок (по умолчанию — акцента), у выбранной гуще; имя посередине, крестик справа.
/// Высота и наибольшая ширина — ползунками в Настройках ▸ Терминал.
///
/// Вкладки сжимаются вместе с окном, но не уже первого слова своего имени. Не влезают — на
/// полосе столько, сколько влезает (выбранная всегда среди них), а справа кнопка со списком
/// всех вкладок.
@MainActor
final class TerminalTabStrip: NSView {
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    /// Своё имя вкладке; nil — снова имя по папке.
    var onRename: ((Int, String?) -> Void)?
    /// Переименование кончилось (или отменено) — клавиатуру вернуть оболочке.
    var onRenameEnded: (() -> Void)?
    /// «Новая вкладка» в списке вкладок.
    var onNewTab: (() -> Void)?

    private(set) var chips: [TerminalTabChip] = []
    /// Кнопка со списком всех вкладок — когда все на полосе не влезают.
    private let overflowButton = TerminalPaneButton(symbol: "chevron.down", pointSize: 10)
    var isOverflowing: Bool { !overflowButton.isHidden }
    private(set) var selected = 0
    private var look = TerminalLook.current

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        overflowButton.target = self
        overflowButton.action = #selector(showOverflowMenu)
        overflowButton.toolTip = L("terminal.allTabs")
        overflowButton.isHidden = true
        addSubview(overflowButton)
        applyLook(look)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Цвета и размер вкладок — из настроек.
    func applyLook(_ look: TerminalLook) {
        self.look = look
        layer?.backgroundColor = look.tabStrip.cgColor
        for chip in chips { chip.applyLook(look, onLight: !ContrastAppearance.isDark(look.tabStrip)) }
        overflowButton.onLight = !ContrastAppearance.isDark(look.tabStrip)
        needsLayout = true
    }

    /// Показать вкладки с этими именами, выбрана `selected`. `custom` — у каких имя своё, а
    /// не по папке.
    func show(titles: [String], custom: [Bool] = [], selected: Int) {
        // Плашки привязаны к номерам: закрылась вкладка — номера сдвинулись, и введённое в
        // поле имя досталось бы соседке. Начатое переименование отменяется.
        if titles.count != chips.count {
            for chip in chips where chip.editor != nil { chip.cancelRename() }
        }
        while chips.count > titles.count { chips.removeLast().removeFromSuperview() }
        while chips.count < titles.count {
            let chip = TerminalTabChip()
            chip.applyLook(look, onLight: !ContrastAppearance.isDark(look.tabStrip))
            chip.onSelect = { [weak self, weak chip] in
                guard let self, let chip, let index = self.chips.firstIndex(where: { $0 === chip }) else { return }
                self.onSelect?(index)
            }
            chip.onClose = { [weak self, weak chip] in
                guard let self, let chip, let index = self.chips.firstIndex(where: { $0 === chip }) else { return }
                self.onClose?(index)
            }
            chip.onRename = { [weak self, weak chip] name in
                guard let self, let chip, let index = self.chips.firstIndex(where: { $0 === chip }) else { return }
                self.onRename?(index, name)
            }
            chip.onRenameEnded = { [weak self] in self?.onRenameEnded?() }
            addSubview(chip)
            chips.append(chip)
        }
        self.selected = selected
        for (index, chip) in chips.enumerated() {
            chip.hasCustomTitle = custom.indices.contains(index) && custom[index]
            chip.title = titles[index]
            chip.number = index + 1
            chip.isSelected = index == selected
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let plan = Self.plan(minWidths: chips.map(\.minimumWidth), selected: selected, in: bounds,
                             height: look.tabHeight, maxWidth: look.tabWidth)
        for (index, chip) in chips.enumerated() {
            let shown = plan.visible.contains(index)
            chip.isHidden = !shown
            if shown { chip.frame = plan.frames[index - plan.visible.lowerBound] }
        }
        overflowButton.isHidden = plan.overflowButton == nil
        if let rect = plan.overflowButton { overflowButton.frame = rect }
    }

    /// Какие вкладки на полосе и где, и есть ли кнопка со списком.
    struct Plan: Equatable {
        var visible: Range<Int>
        var frames: [CGRect]
        var overflowButton: CGRect?
    }

    /// Все влезают, если каждой хватает места на первое слово имени (`minWidths`). Нет —
    /// столько подряд, сколько влезает рядом с кнопкой, и выбранная среди них.
    nonisolated static func plan(minWidths: [CGFloat], selected: Int, in bounds: CGRect,
                                 height: CGFloat, maxWidth: CGFloat) -> Plan {
        let count = minWidths.count
        let minWidths = minWidths.map { needed($0, maxWidth: maxWidth) }
        let all = chipFrames(count: count, in: bounds, height: height, maxWidth: maxWidth)
        guard count > 1, let width = all.first?.width, width < (minWidths.max() ?? 0) else {
            return Plan(visible: 0..<count, frames: all, overflowButton: nil)
        }
        let button: CGFloat = 22, chipHeight = min(height, bounds.height)
        let buttonRect = CGRect(x: bounds.maxX - button - 2, y: bounds.maxY - chipHeight,
                                width: button, height: chipHeight)
        var area = bounds
        area.size.width = max(0, bounds.width - button - 4)
        let chosen = min(max(selected, 0), count - 1)
        for shown in stride(from: count - 1, through: 1, by: -1) {
            let start = chosen < shown ? 0 : chosen - shown + 1
            let range = start..<(start + shown)
            let frames = chipFrames(count: shown, in: area, height: height, maxWidth: maxWidth)
            // Одна — так одна, даже если и слово не влезло: на полосе всегда видна выбранная.
            if shown == 1 || (frames.first?.width ?? 0) >= (minWidths[range].max() ?? 0) {
                return Plan(visible: range, frames: frames, overflowButton: buttonRect)
            }
        }
        return Plan(visible: 0..<count, frames: all, overflowButton: nil)
    }

    /// Сколько вкладке нужно на полосе: первое слово целиком, но не больше её наибольшей ширины
    /// (и не больше 160): слово длиннее всё равно не влезет — его хватит начала.
    nonisolated static func needed(_ minimum: CGFloat, maxWidth: CGFloat) -> CGFloat {
        min(minimum, maxWidth, 160)
    }

    /// Наибольшая ширина вкладки — из настроек.
    var maxChipWidth: CGFloat { look.tabWidth }

    /// Список всех вкладок: выбранная отмечена, справа — ⌥ с номером; внизу «Новая вкладка».
    func makeOverflowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, chip) in chips.enumerated() {
            let item = ShortcutMenuItem(title: chip.title, symbolName: "terminal",
                                        shortcutHint: index < 9 ? "⌥\(index + 1)" : "") { [weak self] in
                self?.onSelect?(index)
            }
            item.state = index == selected ? .on : .off
            menu.addItem(item)
        }
        if onNewTab != nil {
            menu.addItem(.separator())
            menu.addItem(ShortcutMenuItem(title: L("terminal.newTab"), symbolName: "plus",
                                          shortcutHint: "⌘T") { [weak self] in self?.onNewTab?() })
        }
        return menu
    }

    /// Меню — в окне меню программы, как у вкладок панели, не системное.
    @objc private func showOverflowMenu() {
        ContextPopupMenuController.shared.show(makeOverflowMenu(), below: overflowButton)
    }

    /// Вкладки делят ширину поровну, но не шире `maxWidth`; высотой `height`, прижаты к низу.
    nonisolated static func chipFrames(count: Int, in bounds: CGRect, height: CGFloat,
                                       maxWidth: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let side: CGFloat = 4, gap: CGFloat = 2
        let free = bounds.width - side * 2 - gap * CGFloat(count - 1)
        let width = max(0, min(maxWidth, free / CGFloat(count)))
        let chipHeight = min(height, bounds.height)
        return (0..<count).map { i in
            CGRect(x: bounds.minX + side + CGFloat(i) * (width + gap), y: bounds.maxY - chipHeight,
                   width: width, height: chipHeight)
        }
    }

    /// Имя вкладки — папка, где стоит её оболочка; домашняя — «~».
    nonisolated static func title(forDirectory path: String, home: String = NSHomeDirectory()) -> String {
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        if trimmed == home { return "~" }
        if trimmed == "/" || trimmed.isEmpty { return "/" }
        return (trimmed as NSString).lastPathComponent
    }
}

/// Одна вкладка полосы. Щелчок выбирает, крестик закрывает, двойной щелчок — переименовать
/// (и правый щелчок ▸ «Переименовать вкладку», как у вкладок панели). В подсказке — ⌥ с номером.
@MainActor
final class TerminalTabChip: NSView, NSTextFieldDelegate {
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    /// Новое имя; nil — вернуть имя по папке.
    var onRename: ((String?) -> Void)?
    var onRenameEnded: (() -> Void)?
    var hasCustomTitle = false
    /// Поле, пока вкладку переименовывают.
    private(set) var editor: OneLineTextField?
    var title = "" { didSet { label.stringValue = title; updateTip() } }
    var number = 0 { didSet { updateTip() } }

    /// Уже этого вкладка не сжимается: видно хотя бы первое слово имени и место под крестик.
    var minimumWidth: CGFloat {
        let word = title.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? title
        let font = label.font ?? .systemFont(ofSize: 12, weight: .semibold)
        let wordWidth = ceil((word as NSString).size(withAttributes: [.font: font]).width)
        return wordWidth + (Self.buttonSize + 5) * 2 + 4
    }

    static let buttonSize: CGFloat = 16
    var isSelected = false { didSet { updateLook() } }
    private var hovering = false { didSet { updateLook() } }
    private var hoverArea: NSTrackingArea?
    private var fill = TerminalPalette.paneHeader
    private var onLight = false

    private let label = NSTextField(labelWithString: "")
    let closeButton = TerminalPaneButton(symbol: "xmark", pointSize: 8)

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        addSubview(label)
        closeButton.target = self
        closeButton.action = #selector(close)
        closeButton.toolTip = L("terminal.closeTab")
        addSubview(closeButton)
        updateLook()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func applyLook(_ look: TerminalLook, onLight: Bool) {
        fill = look.tabFill
        self.onLight = onLight
        closeButton.onLight = onLight
        // Шрифт — по высоте вкладки: на низких вкладках крупное имя не влезает.
        label.font = .systemFont(ofSize: max(10, min(13, look.tabHeight * 0.55)), weight: .semibold)
        editor?.font = label.font
        updateLook()
        needsLayout = true
    }

    private func updateTip() {
        toolTip = number <= 9 && number > 0 ? "\(title)  ⌥\(number)" : title
    }

    override func layout() {
        super.layout()
        let button = min(Self.buttonSize, bounds.height)
        closeButton.frame = NSRect(x: bounds.maxX - button - 3, y: (bounds.height - button) / 2,
                                   width: button, height: button)
        let side = button + 5
        let height = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: side, y: (bounds.height - height) / 2,
                             width: max(0, bounds.width - side * 2), height: height)
        // Поле — почти во всю вкладку: имя пишут, а не целятся в него.
        editor?.frame = NSRect(x: 6, y: (bounds.height - height) / 2,
                               width: max(0, bounds.width - 12), height: height)
    }

    /// Скруглён только верх — низ сливается с полосой над частью, как у вкладок панели.
    override func draw(_ dirtyRect: NSRect) {
        let radius = min(5, bounds.height / 2, bounds.width / 2)
        let r = bounds
        let path = NSBezierPath()
        path.move(to: NSPoint(x: r.minX, y: r.maxY))
        path.line(to: NSPoint(x: r.minX, y: r.minY + radius))
        path.appendArc(withCenter: NSPoint(x: r.minX + radius, y: r.minY + radius), radius: radius,
                       startAngle: 180, endAngle: 270)
        path.line(to: NSPoint(x: r.maxX - radius, y: r.minY))
        path.appendArc(withCenter: NSPoint(x: r.maxX - radius, y: r.minY + radius), radius: radius,
                       startAngle: 270, endAngle: 360)
        path.line(to: NSPoint(x: r.maxX, y: r.maxY))
        path.close()
        fill.withAlphaComponent(isSelected ? 0.6 : (hovering ? 0.32 : 0.18)).setFill()
        path.fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        guard editor == nil else { return }
        onSelect?()
        if event.clickCount == 2 { beginRename() }
    }

    /// Правый щелчок — меню в окне меню программы, не системное.
    override func rightMouseDown(with event: NSEvent) {
        guard editor == nil else { return }
        ContextPopupMenuController.shared.show(makeMenu(), for: event, in: self)
    }

    /// Меню правого щелчка: переименовать, вернуть имя по папке (если своё), закрыть.
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ShortcutMenuItem(title: L("tabs.rename"), symbolName: "pencil", shortcutHint: "") { [weak self] in
            self?.beginRename()
        })
        if hasCustomTitle {
            menu.addItem(ShortcutMenuItem(title: L("terminal.tabFolderName"), symbolName: "folder",
                                          shortcutHint: "") { [weak self] in self?.onRename?(nil) })
        }
        menu.addItem(.separator())
        menu.addItem(ShortcutMenuItem(title: L("terminal.closeTab"), symbolName: "xmark",
                                      shortcutHint: "⌘W") { [weak self] in self?.onClose?() })
        return menu
    }

    @objc private func close() { onClose?() }

    // MARK: Rename

    /// Поле с нынешним именем вместо надписи; Enter — сохранить, Esc — отменить, щелчок мимо —
    /// сохранить, как у вкладок панели.
    func beginRename() {
        guard editor == nil else { return }
        let field = OneLineTextField(string: title)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .center
        field.font = label.font
        field.textColor = label.textColor?.withAlphaComponent(1)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        editor = field
        addSubview(field)
        label.isHidden = true
        closeButton.isHidden = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// Бросить переименование без сохранения.
    func cancelRename() { finishRename(save: false) }

    private func finishRename(save: Bool) {
        guard let field = editor else { return }
        editor = nil
        let text = OneLineText.of(field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        field.delegate = nil
        field.removeFromSuperview()
        label.isHidden = false
        updateLook()
        if save { onRename?(text.isEmpty ? nil : text) }
        onRenameEnded?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            finishRename(save: true)
        case #selector(NSResponder.cancelOperation(_:)):
            finishRename(save: false)
        default:
            return false
        }
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) { finishRename(save: true) }

    private func updateLook() {
        needsDisplay = true
        let ink = onLight ? NSColor.black : NSColor.white
        label.textColor = ink.withAlphaComponent(isSelected ? 0.95 : 0.62)
        // Крестик — у выбранной и под мышью: на узких вкладках он не теснит имя без нужды.
        closeButton.isHidden = editor != nil || !(isSelected || hovering)
    }
}

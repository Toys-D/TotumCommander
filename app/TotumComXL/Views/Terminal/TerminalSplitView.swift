import AppKit

/// Терминал вкладки или нижней полосы: одна или несколько частей, как в iTerm.
///
/// Каждая часть — обычный `SwiftTermContainerView` со своей оболочкой, поэтому бросок файла,
/// фокус щелчком и возвращение фокуса работают в каждой. Раскладку считает `TerminalLayout`,
/// здесь только расставляются готовые прямоугольники и тянутся разделители.
///
/// У каждой части свои вкладки, как в Терминале: несколько оболочек, показана одна; полоса
/// вкладок над частью видна, когда их в ней больше одной.
///
/// Клавиши — когда клавиатура в одной из частей: ⌘D рядом, ⌘⇧D друг под другом, ⌘W закрыть
/// вкладку (последнюю — вместе с частью), ⌘⌥стрелки к соседу, ⌘T новая вкладка, ⌥1…⌥9 —
/// вкладка по номеру, ⇧⌘] и ⇧⌘[ — соседняя вкладка.
@MainActor
final class TerminalSplitView: NSView {
    static let dividerThickness: CGFloat = 1
    static let minimumPaneSize: CGFloat = 60

    private(set) var arrangement: TerminalLayout
    private(set) var activePane: UUID
    /// Вкладки части: оболочки по порядку, показана выбранная.
    private struct PaneTabs {
        var sessions: [SwiftTermContainerView]
        var selected: Int
        var shown: SwiftTermContainerView { sessions[selected] }
    }
    private var tabs: [UUID: PaneTabs] = [:]
    /// Полоса вкладок над частью — видна, когда вкладок в части больше одной.
    private var strips: [UUID: TerminalTabStrip] = [:]
    private var tabTitleTimer: Timer?
    private var dividerViews: [TerminalPaneDivider] = []
    private let activeFrame = TerminalActiveFrame()
    /// Полоска над каждой частью с кнопками «рядом», «под низ», «закрыть» — чтобы не держать в
    /// голове клавиши. Своё место, а не поверх терминала: кнопки поверх закрывали текст.
    private var headers: [UUID: TerminalPaneHeader] = [:]
    /// С запасом над полем поиска и кнопками: при 22 точках поле занимало полосу почти целиком,
    /// и полоса с текстом терминала под ней сливались в одно.
    static let headerHeight: CGFloat = 30
    private var keyMonitor: Any?
    private var lookObserver: NSObjectProtocol?
    private var look = TerminalLook.current
    private let startDirectory: String
    private var isStarted = false

    /// Закрыта последняя часть: вкладка панели закрывается, нижняя полоса убирается.
    var onEmpty: (() -> Void)?

    override var isFlipped: Bool { true }

    init(directory: String) {
        startDirectory = directory
        let first = UUID()
        arrangement = .pane(first)
        activePane = first
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = look.background.cgColor
        addSubview(activeFrame)
        makePane(id: first)
        // Цвета и размер вкладок — из настроек терминала; поменяли — видно сразу.
        lookObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyLook() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let lookObserver { NotificationCenter.default.removeObserver(lookObserver) }
        tabTitleTimer?.invalidate()
    }

    /// Запустить оболочку первой части. Отдельно от создания: вид сначала встаёт на место.
    func start() {
        guard !isStarted, let first = pane(activePane) else { return }
        isStarted = true
        first.startTerminal(directory: startDirectory)
    }

    var paneCount: Int { tabs.count }
    var paneIDs: [UUID] { arrangement.panes.filter { tabs[$0] != nil } }

    /// Показанная оболочка части — для владельца и проверок.
    func pane(_ id: UUID) -> SwiftTermContainerView? { tabs[id]?.shown }

    /// Полоска с кнопками над частью.
    func header(_ id: UUID) -> TerminalPaneHeader? { headers[id] }

    /// Полоса вкладок части.
    func tabStrip(_ id: UUID) -> TerminalTabStrip? { strips[id] }

    /// Вкладок в части.
    func tabCount(_ id: UUID) -> Int { tabs[id]?.sessions.count ?? 0 }

    /// Какая вкладка части показана.
    func selectedTab(_ id: UUID) -> Int? { tabs[id]?.selected }

    // MARK: - Parts

    /// Новая часть: полоска с поиском и кнопками, полоса вкладок и первая оболочка.
    @discardableResult
    private func makePane(id: UUID) -> SwiftTermContainerView {
        let header = TerminalPaneHeader()
        header.controls.onSplitSideBySide = { [weak self] in self?.act(on: id) { $0.split(.sideBySide) } }
        header.controls.onSplitStacked = { [weak self] in self?.act(on: id) { $0.split(.stacked) } }
        // «×» — то же, что ⌘W: закрыть показанную вкладку, последнюю — вместе с частью.
        header.controls.onClose = { [weak self] in self?.closeShownTab(of: id) }
        // «+» — то же, что ⌘T: новая вкладка этой части, в её папке.
        header.controls.onNewTab = { [weak self] in self?.newTab(in: id) }
        header.onActivate = { [weak self] in self?.focus(id) }
        header.search.onChange = { [weak self] in self?.pane(id)?.search?.search($0) }
        header.search.onNext = { [weak self] in self?.pane(id)?.search?.next() }
        header.search.onPrevious = { [weak self] in self?.pane(id)?.search?.previous() }
        header.search.onCancel = { [weak self] in
            self?.pane(id)?.search?.clear()
            self?.focus(id)
        }
        header.search.onFocus = { [weak self] in self?.markActive(id) }
        header.applyLook(look)
        addSubview(header, positioned: .below, relativeTo: activeFrame)
        headers[id] = header

        let strip = TerminalTabStrip()
        strip.isHidden = true
        strip.onSelect = { [weak self] in self?.selectTab($0, in: id) }
        strip.onClose = { [weak self] in self?.closeTab($0, in: id) }
        strip.onRename = { [weak self] index, name in self?.renameTab(index, in: id, to: name) }
        strip.onRenameEnded = { [weak self] in self?.focus(id) }
        strip.onNewTab = { [weak self] in self?.newTab(in: id) }
        strip.applyLook(look)
        addSubview(strip, positioned: .below, relativeTo: activeFrame)
        strips[id] = strip

        let session = makeSession(in: id)
        tabs[id] = PaneTabs(sessions: [session], selected: 0)
        return session
    }

    /// Ещё одна оболочка для части `id` — вкладка.
    private func makeSession(in id: UUID) -> SwiftTermContainerView {
        let session = SwiftTermContainerView(frame: .zero)
        session.onProcessExit = { [weak self, weak session] in
            guard let self, let session else { return }
            self.closeSession(session, in: id)
        }
        session.onActivated = { [weak self] in self?.markActive(id) }
        session.makeContextMenu = { [weak self] in self?.contextMenu(for: id) }
        // Находки показывает полоска части — только показанной вкладки.
        session.onSearchResult = { [weak self, weak session] result in
            guard let self, let session, self.pane(id) === session else { return }
            self.headers[id]?.search.show(result)
        }
        addSubview(session, positioned: .below, relativeTo: activeFrame)
        return session
    }

    /// Разделить активную часть; новая открывается в папке, где оболочка активной стоит сейчас.
    @discardableResult
    func split(_ axis: TerminalSplitAxis) -> UUID? {
        guard let current = pane(activePane) else { return nil }
        let directory = current.workingDirectory
        let id = UUID()
        let session = makePane(id: id)
        arrangement = arrangement.splitting(activePane, axis: axis, newPane: id)
        relayout()
        session.startTerminal(directory: directory)
        focus(id)
        return id
    }

    /// Закрыть часть со всеми её вкладками. Последняя — `onEmpty`.
    func closePane(_ id: UUID) {
        guard let slot = tabs.removeValue(forKey: id) else { return }
        let hadKeyboard = slot.shown.holdsKeyboard || headers[id]?.search.holdsKeyboard == true || id == activePane
        let order = arrangement.panes
        for session in slot.sessions {
            session.terminateProcess()
            session.removeFromSuperview()
        }
        headers.removeValue(forKey: id)?.removeFromSuperview()
        strips.removeValue(forKey: id)?.removeFromSuperview()
        guard let rest = arrangement.removing(id) else {
            onEmpty?()
            return
        }
        arrangement = rest
        if id == activePane {
            let index = order.firstIndex(of: id) ?? 0
            let remaining = rest.panes
            activePane = remaining[min(max(index - 1, 0), remaining.count - 1)]
        }
        relayout()
        if hadKeyboard { focusActivePane() }
    }

    /// Остановить все оболочки всех частей — вкладку панели закрывают.
    func terminateAll() {
        for slot in tabs.values {
            for session in slot.sessions { session.terminateProcess() }
        }
    }

    // MARK: - Tabs of a part

    /// Новая вкладка в части `id` (по умолчанию — в активной), в папке `directory` (по
    /// умолчанию — где стоит её показанная оболочка), и сразу с клавиатурой.
    @discardableResult
    func newTab(in id: UUID? = nil, directory: String? = nil) -> SwiftTermContainerView? {
        let slotID = id ?? activePane
        guard var slot = tabs[slotID] else { return nil }
        let folder = directory ?? slot.shown.workingDirectory
        let session = makeSession(in: slotID)
        slot.sessions.append(session)
        slot.selected = slot.sessions.count - 1
        tabs[slotID] = slot
        relayout()
        session.startTerminal(directory: folder.isEmpty ? startDirectory : folder)
        focus(slotID)
        return session
    }

    /// Показать вкладку `index` части `id` (по умолчанию — активной) и отдать ей клавиатуру.
    func selectTab(_ index: Int, in id: UUID? = nil) {
        let slotID = id ?? activePane
        guard var slot = tabs[slotID], slot.sessions.indices.contains(index) else { return }
        if slot.selected != index {
            slot.selected = index
            tabs[slotID] = slot
            relayout()
            repeatSearch(in: slotID)
        }
        focus(slotID)
    }

    /// Соседняя вкладка активной части по кругу: ⇧⌘] — вперёд, ⇧⌘[ — назад.
    func selectNeighbourTab(backward: Bool) {
        guard let slot = tabs[activePane], slot.sessions.count > 1,
              let next = TerminalCycle.step(from: slot.selected, count: slot.sessions.count, backward: backward)
        else { return }
        selectTab(next)
    }

    /// Закрыть вкладку `index` части `id`. Последняя вкладка закрывает часть.
    func closeTab(_ index: Int, in id: UUID? = nil) {
        let slotID = id ?? activePane
        guard var slot = tabs[slotID], slot.sessions.indices.contains(index) else { return }
        guard slot.sessions.count > 1 else { return closePane(slotID) }
        let closingShown = index == slot.selected
        let refocus = closingShown && (holdsKeyboard(slotID) || slotID == activePane)
        let session = slot.sessions.remove(at: index)
        session.terminateProcess()
        session.removeFromSuperview()
        // Закрыли показанную — показывается та, что встала на её место справа, а нет её —
        // последняя.
        if index < slot.selected {
            slot.selected -= 1
        } else if closingShown {
            slot.selected = min(index, slot.sessions.count - 1)
        }
        tabs[slotID] = slot
        relayout()
        if closingShown { repeatSearch(in: slotID) }
        if refocus { focus(slotID) }
    }

    /// ⌘W и «×» на полоске: закрыть показанную вкладку части.
    func closeShownTab(of id: UUID) {
        guard let slot = tabs[id] else { return }
        closeTab(slot.selected, in: id)
    }

    /// Оболочка вышла (`exit`) — закрывается её вкладка.
    private func closeSession(_ session: SwiftTermContainerView, in id: UUID) {
        guard let index = tabs[id]?.sessions.firstIndex(where: { $0 === session }) else { return }
        closeTab(index, in: id)
    }

    /// Запрос в поле поиска части относится к показанной вкладке: сменили вкладку — ищем в ней.
    private func repeatSearch(in id: UUID) {
        guard let text = headers[id]?.search.textField.stringValue, !text.isEmpty else { return }
        pane(id)?.search?.search(text)
    }

    /// Имена вкладок части: своё, если дали, иначе — папка, где стоит оболочка.
    func tabTitles(_ id: UUID) -> [String] {
        (tabs[id]?.sessions ?? []).map { session in
            if let name = session.tabName { return name }
            let folder = session.workingDirectory
            return TerminalTabStrip.title(forDirectory: folder.isEmpty ? startDirectory : folder)
        }
    }

    /// Дать вкладке `index` части `id` своё имя; пустое или nil — снова имя по папке.
    func renameTab(_ index: Int, in id: UUID, to name: String?) {
        guard let slot = tabs[id], slot.sessions.indices.contains(index) else { return }
        let clean = name.map { OneLineText.of($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        slot.sessions[index].tabName = (clean?.isEmpty ?? true) ? nil : clean
        refreshTabStrip(id)
    }

    private func refreshTabStrip(_ id: UUID) {
        guard let strip = strips[id], let slot = tabs[id], slot.sessions.count > 1 else { return }
        strip.show(titles: tabTitles(id), custom: slot.sessions.map { $0.tabName != nil }, selected: slot.selected)
    }

    private func updateTabStrips() {
        var anyShown = false
        for (id, strip) in strips {
            let count = tabs[id]?.sessions.count ?? 0
            strip.isHidden = count < 2
            guard count > 1 else { continue }
            anyShown = true
            refreshTabStrip(id)
        }
        // Пока у какой-то части несколько вкладок, имена следят за `cd`: оболочка о смене папки
        // сообщать не обязана, поэтому изредка спрашиваем систему.
        if anyShown, window != nil {
            guard tabTitleTimer == nil else { return }
            tabTitleTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshTabTitles() }
            }
        } else {
            tabTitleTimer?.invalidate()
            tabTitleTimer = nil
        }
    }

    private func refreshTabTitles() {
        guard !isHiddenOrHasHiddenAncestor else { return }
        for (id, strip) in strips where !strip.isHidden {
            refreshTabStrip(id)
        }
    }

    // MARK: - Look

    /// Настройки вида поменялись — перекрасить фон, текст, курсор, полоски и вкладки.
    private func applyLook() {
        let fresh = TerminalLook.current
        guard fresh != look else { return }
        look = fresh
        layer?.backgroundColor = look.background.cgColor
        for slot in tabs.values {
            for session in slot.sessions { session.applyLook(look) }
        }
        for header in headers.values { header.applyLook(look) }
        for strip in strips.values { strip.applyLook(look) }
        relayout()
    }

    // MARK: - Focus

    func focusActivePane() {
        focus(activePane)
    }

    private func focus(_ id: UUID) {
        markActive(id)
        pane(id)?.takeKeyboard()
    }

    private func markActive(_ id: UUID) {
        guard tabs[id] != nil else { return }
        activePane = id
        updateActiveFrame()
    }

    /// Часть, в которой сейчас клавиатура, — в самом терминале или в поле поиска над ним.
    private var focusedPane: UUID? {
        tabs.keys.first { holdsKeyboard($0) }
    }

    /// Клавиатура в части `id` — в показанной оболочке или в поле поиска над ней.
    func holdsKeyboard(_ id: UUID) -> Bool {
        pane(id)?.holdsKeyboard == true || headers[id]?.search.holdsKeyboard == true
    }

    /// Отдать клавиатуру части `id` — переход по терминалам окна (⌘] и ⌘[).
    func focusPane(_ id: UUID) { focus(id) }

    /// Видимые терминалы под `root`, в порядке обхода. Спрятанные (вкладка не показана, нижний
    /// в режиме «прятать») не в счёт.
    static func visible(in root: NSView) -> [TerminalSplitView] {
        if let split = root as? TerminalSplitView {
            let shown = !split.isHiddenOrHasHiddenAncestor && split.bounds.width > 0 && split.bounds.height > 0
            return shown ? [split] : []
        }
        return root.subviews.flatMap { visible(in: $0) }
    }

    // MARK: - Search

    /// Поиск в части, где клавиатура (или в активной): клавиатуру — в её поле, запрос выделен.
    /// Узкой части поле не досталось — только звук: искать файлы вместо этого было бы странно.
    func openSearch() {
        let id = focusedPane ?? activePane
        guard let header = headers[id] else { return }
        markActive(id)
        guard !header.search.isHidden else { return NSSound.beep() }
        header.search.focus()
    }

    /// Команда «Поиск» (⌘F или своё сочетание), пока клавиатура в терминале этого окна, ищет в
    /// нём, как в открытом просмотре — в просмотре. false — терминал ни при чём.
    @discardableResult
    static func openSearch(forKeyboardIn window: NSWindow?) -> Bool {
        var view = window?.firstResponder as? NSView
        while let current = view {
            if let split = current as? TerminalSplitView {
                guard !split.isHiddenOrHasHiddenAncestor else { return false }
                split.openSearch()
                return true
            }
            view = current.superview
        }
        return false
    }

    /// Перейти к соседней части в направлении стрелки.
    @discardableResult
    func moveFocus(_ direction: TerminalDirection) -> Bool {
        let frames = arrangement.frames(in: bounds, divider: Self.dividerThickness).panes
        guard let next = TerminalLayout.neighbour(of: activePane, direction: direction, frames: frames)
        else { return false }
        focus(next)
        return true
    }

    // MARK: - Mouse

    /// Сделать часть активной и выполнить над разделением действие — для меню и кнопок.
    private func act(on id: UUID?, _ action: (TerminalSplitView) -> Void) {
        guard let id, tabs[id] != nil else { return }
        focus(id)
        action(self)
    }

    /// Меню правого щелчка по части: то же, что клавиши, с клавишами справа.
    func contextMenu(for id: UUID) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let session = self.pane(id)
        menu.addItem(ShortcutMenuItem(title: L("terminal.copy"), symbolName: "doc.on.doc", shortcutHint: "⌘C",
                                      enabled: session?.hasSelection ?? false) { session?.copySelection() })
        menu.addItem(ShortcutMenuItem(title: L("terminal.paste"), symbolName: "doc.on.clipboard",
                                      shortcutHint: "⌘V") { session?.pasteClipboard() })
        menu.addItem(.separator())
        menu.addItem(ShortcutMenuItem(title: L("terminal.splitSideBySide"), symbolName: "rectangle.split.2x1",
                                      shortcutHint: "⌘D") { [weak self] in self?.act(on: id) { $0.split(.sideBySide) } })
        menu.addItem(ShortcutMenuItem(title: L("terminal.splitStacked"), symbolName: "rectangle.split.1x2",
                                      shortcutHint: "⇧⌘D") { [weak self] in self?.act(on: id) { $0.split(.stacked) } })
        menu.addItem(ShortcutMenuItem(title: L("terminal.newTab"), symbolName: "plus",
                                      shortcutHint: "⌘T") { [weak self] in self?.newTab(in: id) })
        menu.addItem(.separator())
        menu.addItem(ShortcutMenuItem(title: L("terminal.closePane"), symbolName: "xmark",
                                      shortcutHint: "⌘W") { [weak self] in self?.closeShownTab(of: id) })
        return menu
    }

    // MARK: - Keys

    /// Клавиша, пока клавиатура в одной из частей. `true` — съедена.
    func perform(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let flags = modifiers.intersection([.command, .shift, .option, .control])
        switch (keyCode, flags) {
        case (2, [.command]):            // ⌘D
            split(.sideBySide)
        case (2, [.command, .shift]):    // ⌘⇧D
            split(.stacked)
        case (13, [.command]):           // ⌘W
            closeShownTab(of: activePane)
        case (17, [.command]):           // ⌘T
            newTab()
        case (30, [.command, .shift]):   // ⇧⌘] — следующая вкладка
            selectNeighbourTab(backward: false)
        case (33, [.command, .shift]):   // ⇧⌘[ — предыдущая
            selectNeighbourTab(backward: true)
        case (_, [.option]) where TerminalKeys.tabNumber(keyCode: keyCode) != nil:   // ⌥1…⌥9
            // Одна вкладка — переключать нечего: ⌥ с цифрой уходит оболочке, как раньше.
            guard tabCount(activePane) > 1, let number = TerminalKeys.tabNumber(keyCode: keyCode)
            else { return false }
            selectTab(number - 1)
        case (123, [.command, .option]): moveFocus(.left)
        case (124, [.command, .option]): moveFocus(.right)
        case (125, [.command, .option]): moveFocus(.down)
        case (126, [.command, .option]): moveFocus(.up)
        default:
            return false
        }
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            tabTitleTimer?.invalidate()
            tabTitleTimer = nil
            return
        }
        guard keyMonitor == nil else { return }
        // По коду клавиши, не по букве: в русской раскладке ⌘D приходит как «в».
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window, !self.isHidden,
                  let focused = self.focusedPane else { return event }
            self.markActive(focused)
            return self.perform(keyCode: event.keyCode, modifiers: event.modifierFlags) ? nil : event
        }
    }

    // MARK: - Layout

    private func relayout() {
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        updateTabStrips()
        let geometry = arrangement.frames(in: bounds, divider: Self.dividerThickness)
        for (id, rect) in geometry.panes {
            guard let slot = tabs[id] else { continue }
            let stripHeight = strips[id]?.isHidden == false ? look.tabStripHeight : 0
            let strip = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(stripHeight, rect.height))
            let rest = CGRect(x: rect.minX, y: strip.maxY, width: rect.width, height: max(0, rect.height - strip.height))
            let (header, body) = Self.headerAndBody(of: rest)
            strips[id]?.frame = strip
            headers[id]?.frame = header
            // Оболочки других вкладок спрятаны, но размер у них тот же: вернулись — строки на
            // местах.
            for (index, session) in slot.sessions.enumerated() {
                session.isHidden = index != slot.selected
                session.frame = body
            }
        }
        syncDividers(geometry.dividers)
        updateActiveFrame(geometry)
    }

    private func syncDividers(_ dividers: [TerminalDivider]) {
        while dividerViews.count > dividers.count {
            dividerViews.removeLast().removeFromSuperview()
        }
        while dividerViews.count < dividers.count {
            let view = TerminalPaneDivider()
            view.onDrag = { [weak self, weak view] point in
                guard let self, let spot = view?.spot else { return }
                self.moveDivider(spot, to: point)
            }
            addSubview(view, positioned: .below, relativeTo: activeFrame)
            dividerViews.append(view)
        }
        for (view, spot) in zip(dividerViews, dividers) {
            view.spot = spot
            // Тонкая линия, но хватать её можно с запасом по обе стороны.
            view.frame = spot.axis == .sideBySide
                ? spot.rect.insetBy(dx: -3, dy: 0)
                : spot.rect.insetBy(dx: 0, dy: -3)
            view.window?.invalidateCursorRects(for: view)
        }
    }

    private func moveDivider(_ spot: TerminalDivider, to point: NSPoint) {
        let position = (spot.axis == .sideBySide ? point.x : point.y) - Self.dividerThickness / 2
        arrangement = arrangement.movingDivider(at: spot.path, index: spot.index, to: position,
                                                in: bounds, divider: Self.dividerThickness,
                                                minimum: Self.minimumPaneSize)
        relayout()
    }

    /// Полоска сверху, терминал под ней.
    static func headerAndBody(of rect: CGRect) -> (header: CGRect, body: CGRect) {
        let height = min(headerHeight, rect.height)
        return (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height),
                CGRect(x: rect.minX, y: rect.minY + height, width: rect.width, height: rect.height - height))
    }

    /// Рамка цвета акцента вокруг активной части — когда частей больше одной.
    private func updateActiveFrame(_ geometry: TerminalLayoutGeometry? = nil) {
        let frames = geometry?.panes ?? arrangement.frames(in: bounds, divider: Self.dividerThickness).panes
        let several = paneCount > 1
        for (id, header) in headers {
            header.isActive = several && id == activePane
        }
        guard several, let rect = frames[activePane] else {
            activeFrame.isHidden = true
            return
        }
        activeFrame.isHidden = false
        activeFrame.frame = rect
        activeFrame.color = PanelAppearanceSettings.accentNSColor
    }
}

// MARK: - Divider

/// Полоска между частями: рисует линию посередине, тянется мышью.
private final class TerminalPaneDivider: NSView {
    var spot: TerminalDivider?
    var onDrag: ((NSPoint) -> Void)?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let spot else { return }
        NSColor.separatorColor.setFill()
        let line = spot.axis == .sideBySide
            ? NSRect(x: (bounds.width - TerminalSplitView.dividerThickness) / 2, y: 0,
                     width: TerminalSplitView.dividerThickness, height: bounds.height)
            : NSRect(x: 0, y: (bounds.height - TerminalSplitView.dividerThickness) / 2,
                     width: bounds.width, height: TerminalSplitView.dividerThickness)
        line.fill()
    }

    override func resetCursorRects() {
        guard let spot else { return }
        addCursorRect(bounds, cursor: spot.axis == .sideBySide ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let parent = superview else { return }
        onDrag?(parent.convert(event.locationInWindow, from: nil))
    }
}

// MARK: - Active frame

/// Рамка активной части. Не ловит мышь: щелчок проходит в терминал под ней.
private final class TerminalActiveFrame: NSView {
    var color: NSColor = .controlAccentColor {
        didSet { layer?.borderColor = color.withAlphaComponent(0.8).cgColor }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.borderWidth = 1.5
        layer?.borderColor = color.withAlphaComponent(0.8).cgColor
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Pane controls

/// Три кнопки в углу части: разделить рядом, разделить под низ, закрыть. Подсказка у каждой —
/// с клавишей, чтобы со временем мышь стала не нужна.
final class TerminalPaneControls: NSView {
    var paneID: UUID?
    var onSplitSideBySide: (() -> Void)?
    var onSplitStacked: (() -> Void)?
    var onClose: (() -> Void)?
    var onNewTab: (() -> Void)?
    /// «Новая вкладка», «рядом», «под низ», «закрыть» — по порядку.
    private(set) var buttons: [TerminalPaneButton] = []

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        let specs: [(String, String, String, Selector)] = [
            ("plus", "terminal.newTab", "⌘T", #selector(newTab)),
            ("rectangle.split.2x1", "terminal.splitSideBySide", "⌘D", #selector(splitSideBySide)),
            ("rectangle.split.1x2", "terminal.splitStacked", "⇧⌘D", #selector(splitStacked)),
            ("xmark", "terminal.closePane", "⌘W", #selector(close)),
        ]
        for (symbol, title, keys, action) in specs {
            let button = TerminalPaneButton(symbol: symbol)
            button.target = self
            button.action = action
            button.toolTip = "\(L(title))  \(keys)"
            addSubview(button)
            buttons.append(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private static let buttonSize: CGFloat = 22
    private static let inset: CGFloat = 0

    override var fittingSize: NSSize {
        NSSize(width: Self.inset * 2 + Self.buttonSize * CGFloat(buttons.count),
               height: Self.inset * 2 + Self.buttonSize)
    }

    override func layout() {
        super.layout()
        for (i, button) in buttons.enumerated() {
            button.frame = NSRect(x: Self.inset + Self.buttonSize * CGFloat(i), y: Self.inset,
                                  width: Self.buttonSize, height: Self.buttonSize)
        }
    }

    @objc private func splitSideBySide() { onSplitSideBySide?() }
    @objc private func splitStacked() { onSplitStacked?() }
    @objc private func close() { onClose?() }
    @objc private func newTab() { onNewTab?() }
}

/// Кнопка-значок: светлая на тёмной подложке, под мышью — цвет акцента, как плюс и звезда
/// на полосе вкладок.
final class TerminalPaneButton: NSButton {
    private var hoverArea: NSTrackingArea?
    private var hovering = false { didSet { updateTint() } }
    /// Стоит на светлом (свой светлый цвет полоски в настройках) — значок тёмный.
    var onLight = false { didSet { if onLight != oldValue { updateTint() } } }

    init(symbol: String, pointSize: CGFloat = 12) {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func updateTint() {
        contentTintColor = hovering ? PanelAppearanceSettings.accentNSColor
            : NSColor(white: onLight ? 0 : 1, alpha: onLight ? 0.65 : 0.75)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
}

// MARK: - Pane header

/// Полоска над частью: поиск слева, кнопки справа, щелчок по ней делает часть активной. У
/// активной части (когда их несколько) полоска подкрашена цветом акцента.
final class TerminalPaneHeader: NSView {
    let controls = TerminalPaneControls()
    let search = TerminalSearchField()
    var onActivate: (() -> Void)?
    var isActive = false { didSet { if isActive != oldValue { updateColors() } } }
    /// Цвет полоски — из настроек терминала; один для светлой и тёмной темы, как и сам терминал.
    private var color = TerminalPalette.paneHeader

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(search)
        addSubview(controls)
        updateColors()
        updateSearchTip()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Цвета из настроек. На светлой полоске поле и значки — тёмные, иначе их не прочесть.
    func applyLook(_ look: TerminalLook) {
        color = look.header
        let light = !ContrastAppearance.isDark(look.header)
        search.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        for button in controls.buttons { button.onLight = light }
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = isActive
            ? PanelAppearanceSettings.accentNSColor.withAlphaComponent(0.28).cgColor
            : color.cgColor
    }

    override func layout() {
        super.layout()
        let size = controls.fittingSize
        controls.frame = NSRect(x: bounds.maxX - size.width - 4, y: (bounds.height - size.height) / 2,
                                width: size.width, height: size.height)
        controls.isHidden = bounds.width < size.width + 8
        // Поле — слева, до кнопок; в узкой части его нет, кнопки важнее.
        let left: CGFloat = 8
        let width = min(TerminalSearchField.preferredWidth, controls.frame.minX - 8 - left)
        search.isHidden = width < TerminalSearchField.minimumWidth
        search.frame = NSRect(x: left, y: (bounds.height - TerminalSearchField.height) / 2,
                              width: max(width, 0), height: TerminalSearchField.height)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateSearchTip()
    }

    /// Подсказка с клавишей команды «Поиск» — той, что стоит сейчас: её можно переназначить.
    private func updateSearchTip() {
        search.toolTip = String(format: L("terminal.search.tip"), ViewerFindModel.searchShortcut.text)
    }

    override func mouseDown(with event: NSEvent) { onActivate?() }
}

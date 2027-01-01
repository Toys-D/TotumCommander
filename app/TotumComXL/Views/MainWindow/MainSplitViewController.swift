import AppKit
import Combine
import SwiftUI

/// Manages left panel, center divider, and right panel in a manual horizontal layout.
/// Supports drag-to-resize, double-click-to-center, context menu, and dynamic width from Settings.
final class MainSplitViewController: NSViewController {

    let leftPanelVM: PanelViewModel
    let rightPanelVM: PanelViewModel
    let leftTabsVM: PanelTabsViewModel
    let rightTabsVM: PanelTabsViewModel

    private(set) var leftPanelVC: PanelViewController!
    private(set) var rightPanelVC: PanelViewController!
    private var dividerHosting: NSHostingView<CenterDividerView>!

    /// Подсветка «вы здесь» в тоннеле идёт за панелью, а не только за переключением
    /// сторон: в другую папку можно уйти, не меняя активную панель.
    private var dividerPathObservers: [AnyCancellable] = []

    private(set) var activePanel: PanelSide = .left

    /// The proportion of available width given to left panel (0.0–1.0)
    private var splitRatio: CGFloat = 0.5

    // Drag state
    private var escMonitor: Any?
    private var dragMonitor: Any?
    private var dragStartX: CGFloat?
    private var dragBaseRatio: CGFloat = 0.5
    private var lastClickTime: Date = .distantPast

    // Constraints managed dynamically
    private var leftWidthConstraint: NSLayoutConstraint!
    private var dividerWidthConstraint: NSLayoutConstraint!
    private var dividerMinimumWidth: NSLayoutConstraint!

    weak var panelActionDelegate: PanelActionDelegate? {
        didSet {
            leftPanelVC?.actionDelegate = panelActionDelegate
            rightPanelVC?.actionDelegate = panelActionDelegate
        }
    }

    /// Callbacks for divider actions (set by MainWindowController)
    var onDividerCopy: (() -> Void)?
    var onDividerMove: (() -> Void)?
    var onDividerDelete: (() -> Void)?
    var onDividerMkdir: (() -> Void)?
    var onDividerView: (() -> Void)?
    var onDividerEdit: (() -> Void)?
    var onDividerNetwork: (() -> Void)?
    /// Терминал из туннеля: кнопка сама — или место, выбранное в её меню.
    var onDividerTerminal: (() -> Void)?
    var onDividerTerminalPlacement: ((TerminalPlacement) -> Void)?
    /// «Править» во встроенном просмотре: файл под курсором его панели — в редактор (F4).
    var onViewerEdit: ((PanelViewModel) -> Void)?
    var queueVM: OperationQueueViewModel?
    var onShowQueuePanel: (() -> Void)?

    enum PanelSide {
        case left, right
    }

    // MARK: - Init

    /// Папки и операции туннеля этого окна (у выдвижной панели — свои).
    let tunnelStore: TunnelStore
    /// «Fn» и «Терминал» внизу туннеля — у выдвижной панели.
    let tunnelHasBottomButtons: Bool
    /// Рамки кнопок туннеля и черта броска — свои у каждого окна.
    let tunnelDrop = TunnelDropState()
    /// Ширина туннеля на экране: её рисует содержимое.
    let tunnelWidth = TunnelWidthState()
    /// Ручки на краях туннеля: за край — ширина, за середину — пропорции панелей.
    private(set) var tunnelEdgeHandles: [TunnelEdgeHandle] = []
    /// Каким всё было, когда край туннеля взяли мышью.
    private var tunnelDragStart: (width: CGFloat, left: CGFloat, right: CGFloat)?
    /// Ширина, пока край тянут. В настройки — когда отпустят: каждую запись там замечает вся
    /// программа, а мышь шлёт их десятками в секунду.
    private var draggedTunnelWidth: CGFloat?
    /// Уже этого панели не сжимаются: полосы вокруг списка держат окно. Меряется, когда ширина
    /// решается заново, а не на каждой раскладке.
    private var panelMinimums: (left: CGFloat, right: CGFloat) = (TunnelWidth.panelMinimum, TunnelWidth.panelMinimum)

    init(leftPanel: PanelViewModel, rightPanel: PanelViewModel,
         leftTabs: PanelTabsViewModel, rightTabs: PanelTabsViewModel,
         tunnelStore: TunnelStore = .shared, tunnelHasBottomButtons: Bool = false) {
        self.tunnelStore = tunnelStore
        self.tunnelHasBottomButtons = tunnelHasBottomButtons
        self.leftPanelVM = leftPanel
        self.rightPanelVM = rightPanel
        self.leftTabsVM = leftTabs
        self.rightTabsVM = rightTabs
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Lifecycle

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))

        // Left panel
        leftPanelVC = PanelViewController(viewModel: leftPanelVM, tabsVM: leftTabsVM, side: .left)
        addChild(leftPanelVC)
        leftPanelVC.view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(leftPanelVC.view)

        // Center divider
        dividerHosting = TunnelDropHostingView(rootView: makeDividerRootView())
        dividerHosting.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(dividerHosting)

        // Right panel
        rightPanelVC = PanelViewController(viewModel: rightPanelVM, tabsVM: rightTabsVM, side: .right)
        addChild(rightPanelVC)
        rightPanelVC.view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(rightPanelVC.view)

        let dividerWidth = TunnelWidth.stored()

        // Prevent hosting view from collapsing
        dividerHosting.setContentHuggingPriority(.required, for: .horizontal)
        dividerHosting.setContentCompressionResistancePriority(.required, for: .horizontal)

        // Panels should compress before divider
        leftPanelVC.view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        leftPanelVC.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rightPanelVC.view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        rightPanelVC.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Сильнее доли панелей, но слабее размера окна (500): когда панелям тесно — окно сузили,
        // в шапке прибавилась кнопка диска или сервера, — место отдаёт туннель. Обязательной эта
        // ширина растягивала окно: с одним подключённым сервером 980 превращались в 1044.
        dividerWidthConstraint = dividerHosting.widthAnchor.constraint(equalToConstant: dividerWidth)
        dividerWidthConstraint.priority = NSLayoutConstraint.Priority(495)
        dividerMinimumWidth = dividerHosting.widthAnchor
            .constraint(greaterThanOrEqualToConstant: TunnelWidth.range.lowerBound)

        // Left panel width — managed by splitRatio
        // We'll compute actual width in viewDidLayout
        // От края окна, а не шириной самой панели: своя ширина входила бы в её fittingSize, и
        // наименьшей ширины у неё было бы не узнать (measurePanels).
        leftWidthConstraint = leftPanelVC.view.trailingAnchor.constraint(equalTo: container.leadingAnchor, constant: 500)
        // Слабее размера окна: доля панели уступает окну, а не растягивает его. С прежним .defaultHigh
        // «70/30» в небольшом окне делало его шире, а при сужении оно изредка застревало.
        leftWidthConstraint.priority = .dragThatCannotResizeWindow

        leftLeading = leftPanelVC.view.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        dividerAfterLeft = dividerHosting.leadingAnchor.constraint(equalTo: leftPanelVC.view.trailingAnchor)
        // Туннель у одной панели: слева от неё или справа.
        dividerAtLeading = dividerHosting.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        leftAfterDivider = leftPanelVC.view.leadingAnchor.constraint(equalTo: dividerHosting.trailingAnchor)
        dividerToTrailing = dividerHosting.trailingAnchor.constraint(equalTo: container.trailingAnchor)

        NSLayoutConstraint.activate([
            // Left panel
            leftPanelVC.view.topAnchor.constraint(equalTo: container.topAnchor),
            leftLeading,
            leftPanelVC.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            leftWidthConstraint,

            // Center divider — fixed width
            dividerHosting.topAnchor.constraint(equalTo: container.topAnchor),
            dividerAfterLeft,
            dividerHosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            dividerWidthConstraint,
            dividerMinimumWidth,

            // Right panel
            rightPanelVC.view.topAnchor.constraint(equalTo: container.topAnchor),
            rightPanelVC.view.leadingAnchor.constraint(equalTo: dividerHosting.trailingAnchor),
            rightPanelVC.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            rightPanelVC.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        // Minimum widths
        leftPanelVC.view.widthAnchor
            .constraint(greaterThanOrEqualToConstant: TunnelWidth.panelMinimum).isActive = true
        rightMinimumWidth = rightPanelVC.view.widthAnchor
            .constraint(greaterThanOrEqualToConstant: TunnelWidth.panelMinimum)
        rightMinimumWidth.isActive = true
        // Одна панель: левая до правого края, правая и разделитель сжимаются в ноль.
        singlePanelTrailing = leftPanelVC.view.trailingAnchor.constraint(equalTo: container.trailingAnchor)

        addTunnelEdgeHandles(to: container)

        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        observePanelPaths()

        // Propagate action delegate
        leftPanelVC.actionDelegate = panelActionDelegate
        rightPanelVC.actionDelegate = panelActionDelegate

        // Set initial active panel
        leftPanelVC.isActivePanel = true
        rightPanelVC.isActivePanel = false

        // Esc «в покое» — у выдвижной панели он её уводит (DrawerController).
        leftPanelVC.onEscapeAtRest = { [weak self] in self?.onEscapeAtRest?() ?? false }
        rightPanelVC.onEscapeAtRest = { [weak self] in self?.onEscapeAtRest?() ?? false }

        // Listen for panel focus changes
        leftPanelVC.onBecameActive = { [weak self] in
            self?.setActivePanel(.left)
        }
        rightPanelVC.onBecameActive = { [weak self] in
            self?.setActivePanel(.right)
        }

        // Observe divider width setting changes (from Settings slider)
        UserDefaults.standard.addObserver(self, forKeyPath: "centerDividerWidth", options: .new, context: nil)

        // Install drag monitor for divider resizing and double-click
        installDragMonitor()

        // ESC monitor — close embedded viewer/editor
        installEscMonitor()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        applyTunnelWidth()
        // Сколько туннелю досталось на деле, по той ширине он и рисует свои кнопки.
        if tunnelPlace != .hidden { showTunnelContent(width: dividerHosting.frame.width) }
        applySplitRatio()
    }

    deinit {
        UserDefaults.standard.removeObserver(self, forKeyPath: "centerDividerWidth")
        if let monitor = escMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = dragMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    // MARK: - KVO for Settings

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == "centerDividerWidth" {
            applyTunnelWidth()
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    // MARK: - Split Ratio

    /// Сколько достаётся обеим панелям. `tunnel` — ширина туннеля, если она сейчас станет
    /// другой, чем на экране.
    private func availableWidth(tunnel: CGFloat? = nil) -> CGFloat {
        max(1, view.bounds.width - (tunnel ?? dividerHosting.frame.width))
    }

    private func applySplitRatio(tunnel: CGFloat? = nil) {
        let available = availableWidth(tunnel: tunnel)
        let leftWidth = max(200, min(available - 200, available * splitRatio))
        leftWidthConstraint?.constant = leftWidth
    }

    func setSplitRatio(_ ratio: CGFloat, animated: Bool = false) {
        splitRatio = max(0.15, min(0.85, ratio))
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.allowsImplicitAnimation = true
                applySplitRatio()
                view.layoutSubtreeIfNeeded()
            }
        } else {
            applySplitRatio()
        }
        updateDividerActivePath()
    }

    // MARK: - ESC Monitor (close embedded panels)

    /// Esc этого окна: нажат в нём самом или в его окошке рядом (выдвижная панель держит
    /// просмотр и правку в отдельном окне — без этого Esc в правке там никто не ловил).
    static func escIsOurs(from eventWindow: NSWindow?, window: NSWindow?, popup: NSWindow?) -> Bool {
        guard let eventWindow else { return false }
        return eventWindow === window || eventWindow === popup
    }

    private func installEscMonitor() {
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            // ⌘] и ⌘[ из терминала — к следующему и предыдущему терминалу окна. По коду
            // клавиши: в русской раскладке это «ъ» и «х». Вне терминала они — «Вперёд» и «Назад».
            if let self, event.window === self.view.window,
               event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command],
               event.keyCode == 30 || event.keyCode == 33,
               self.cycleTerminalKeyboard(backward: event.keyCode == 33, onlyFromTerminal: true) {
                return nil
            }
            guard let self, event.keyCode == 53 else { return event }
            guard let window = self.view.window,
                  Self.escIsOurs(from: event.window, window: window, popup: self.slotPopupWindow)
            else { return event }

            // В редакторе открыт поиск — Esc закрывает его, а не редактор.
            if EditorFindModel.closeVisible(in: event.window) { return nil }

            // Close embedded editor first (has save dialog)
            if self.isEditorEmbedded {
                NotificationCenter.default.post(name: .fcxlRequestEditorClose, object: nil)
                return nil
            }

            // Close embedded viewer
            if self.isViewerEmbedded {
                self.closeEmbeddedViewer()
                return nil
            }

            // The system monitor goes away on Esc even when the other panel has the cursor.
            if let monitorPanel = self.monitorPanelVC,
               Self.escClosesMonitor(firstResponder: window.firstResponder,
                                     monitorView: monitorPanel.monitorView) {
                monitorPanel.toggleMonitor()
                return nil
            }

            // Not consumed — let PanelViewController handle it (clear selection, etc.)
            return event
        }
    }

    // MARK: - Drag Monitor (resize by dragging divider)

    private func installDragMonitor() {
        // Правый клик монитор больше не трогает: он съедал его на подлёте и показывал
        // меню пропорций ПОВЕРХ всего — меню папок и операций туннеля не открывались
        // никогда. Теперь правые клики разбирает сам SwiftUI: у кнопок свои меню, у
        // остального — общее меню туннеля с теми же пропорциями.
        dragMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .leftMouseDown:
                // Одна панель — делить нечего: туннель не тянется и пропорций не сбрасывает.
                guard event.window === self.view.window,
                      self.startsRatioDrag(at: event.locationInWindow) else { break }
                let now = Date()
                // Double-click detection (uses user-configured interval)
                if now.timeIntervalSince(self.lastClickTime) < DoubleClickSettings.currentInterval {
                    self.setSplitRatio(0.5, animated: true)
                    self.lastClickTime = .distantPast
                    self.dragStartX = nil
                    break
                }
                self.lastClickTime = now
                self.dragStartX = event.locationInWindow.x
                self.dragBaseRatio = self.splitRatio
            case .leftMouseDragged:
                guard let startX = self.dragStartX else { break }
                let dx = event.locationInWindow.x - startX
                let available = self.availableWidth()
                let newRatio = self.dragBaseRatio + dx / available
                self.setSplitRatio(newRatio)
            case .leftMouseUp:
                self.dragStartX = nil
            default:
                break
            }
            return event
        }
    }

    /// Нажатие в этой точке окна тянет пропорции панелей: на туннеле, но не на его крае —
    /// там ручка ширины.
    func startsRatioDrag(at point: NSPoint) -> Bool {
        func hit(_ target: NSView) -> Bool {
            !target.isHidden && target.bounds.contains(target.convert(point, from: nil))
        }
        return !isSinglePanel && hit(dividerHosting) && !tunnelEdgeHandles.contains(where: hit)
    }

    // MARK: - Ширина туннеля

    private func measurePanels() {
        // Спрятанная под просмотром или правкой панель место держит, как видимая: они стоят
        // ровно в её границах. Нуль — только у второй панели, когда панель одна.
        func minimum(_ panel: NSView) -> CGFloat {
            max(TunnelWidth.panelMinimum, panel.fittingSize.width.rounded(.up))
        }
        panelMinimums = (minimum(leftPanelVC.view), isSinglePanel ? 0 : minimum(rightPanelVC.view))
    }

    /// Ширина туннеля: заданная или та, до которой тянут. Если панелям не остаётся их минимума,
    /// раскладка ужимает его сама.
    private func applyTunnelWidth() {
        guard tunnelPlace != .hidden, let constraint = dividerWidthConstraint else { return }
        let width = draggedTunnelWidth ?? TunnelWidth.stored()
        if constraint.constant != width { constraint.constant = width }
    }

    private func showTunnelContent(width: CGFloat) {
        if width > 0, tunnelWidth.shown != width { tunnelWidth.shown = width }
    }

    private func addTunnelEdgeHandles(to container: NSView) {
        tunnelEdgeHandles = TunnelWidth.Edge.allCases.map { edge in
            let handle = TunnelEdgeHandle(edge: edge)
            handle.onBegin = { [weak self] in self?.tunnelEdgeTaken() }
            handle.onDrag = { [weak self] dx in self?.tunnelEdge(edge, draggedBy: dx) }
            handle.onEnd = { [weak self] in self?.tunnelEdgeReleased() }
            container.addSubview(handle)
            NSLayoutConstraint.activate([
                handle.topAnchor.constraint(equalTo: container.topAnchor),
                handle.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                handle.widthAnchor.constraint(equalToConstant: TunnelEdgeHandle.inside + TunnelEdgeHandle.outside),
                edge == .left
                    ? handle.leadingAnchor.constraint(equalTo: dividerHosting.leadingAnchor,
                                                      constant: -TunnelEdgeHandle.outside)
                    : handle.trailingAnchor.constraint(equalTo: dividerHosting.trailingAnchor,
                                                       constant: TunnelEdgeHandle.outside),
            ])
            return handle
        }
        showTunnelEdgeHandles()
    }

    /// Ручка — там, где за краем туннеля панель. У края окна тянут само окно.
    private func showTunnelEdgeHandles() {
        for handle in tunnelEdgeHandles {
            switch tunnelPlace {
            case .between: handle.isHidden = false
            case .leading: handle.isHidden = handle.edge == .left
            case .trailing: handle.isHidden = handle.edge == .right
            case .hidden: handle.isHidden = true
            }
        }
    }

    private func tunnelEdgeTaken() {
        measurePanels()
        tunnelDragStart = (dividerHosting.frame.width, leftPanelVC.view.frame.width,
                           rightPanelVC.view.frame.width)
    }

    private func tunnelEdge(_ edge: TunnelWidth.Edge, draggedBy dx: CGFloat) {
        guard let start = tunnelDragStart else { return }
        // Место отдаёт панель за этим краем; у одной панели она всегда левая, с какой бы стороны ни стояла.
        let room = tunnelPlace == .between && edge == .right ? start.right - panelMinimums.right
                                                             : start.left - panelMinimums.left
        let width = TunnelWidth.dragged(from: start.width, by: dx, edge: edge, room: room)
        guard width != (draggedTunnelWidth ?? start.width) else { return }
        draggedTunnelWidth = width
        let total = view.bounds.width
        applyTunnelWidth()
        showTunnelContent(width: width)
        guard tunnelPlace == .between, total > width else { return }
        // Другая граница стоит: меняется только та панель, в чью сторону тянут. Пределы пропорций
        // (15–85 %) тут ни при чём — в широком окне из-за них поехал бы и соседний край.
        let left = edge == .right ? start.left : total - start.right - width
        splitRatio = left / (total - width)
        applySplitRatio(tunnel: width)
        updateDividerActivePath()
    }

    private func tunnelEdgeReleased() {
        tunnelDragStart = nil
        guard let width = draggedTunnelWidth else { return }
        UserDefaults.standard.set(Double(width), forKey: TunnelWidth.defaultsKey)
        draggedTunnelWidth = nil
    }

    // MARK: - Center Divider

    private func makeDividerRootView() -> CenterDividerView {
        CenterDividerView(
            activePanelPath: activePanelViewModel.currentPath,
            isLeftPanelActive: activePanel == .left,
            splitRatio: splitRatio,
            onSwap: { [weak self] in self?.swapPanels() },
            onCopy: { [weak self] in self?.onDividerCopy?() },
            onMove: { [weak self] in self?.onDividerMove?() },
            onDelete: { [weak self] in self?.onDividerDelete?() },
            onMkdir: { [weak self] in self?.onDividerMkdir?() },
            onView: { [weak self] in self?.onDividerView?() },
            onEdit: { [weak self] in self?.onDividerEdit?() },
            onQuickLink: { [weak self] path in self?.openQuickLink(path) },
            onNetwork: { [weak self] in self?.onDividerNetwork?() },
            onLocalNetwork: { [weak self] in
                // A popover action runs INSIDE SwiftUI's update pass. Swapping the panel's
                // tab and reloading it right there left NSCollectionView asking for layout
                // attributes of items that were already gone — an AppKit assertion, i.e. a
                // hard crash. Let the popover finish closing first (same runloop-callout
                // pattern the drag-drop dialog uses).
                RunLoop.main.perform(inModes: [.common]) {
                    self?.activePanelVC.openLocalNetwork()
                }
            },
            onConnectNetworkDriveAction: { [weak self] in
                // Same runloop-callout reason as above: this opens a modal from inside
                // SwiftUI's update pass, which parks the queue and kills the dialog's buttons.
                RunLoop.main.perform(inModes: [.common]) {
                    self?.activePanelVC.connectNetworkDrive()
                }
            },
            queueVM: queueVM,
            onShowQueuePanel: { [weak self] in self?.onShowQueuePanel?() },
            onSetRatio: { [weak self] ratio in self?.setSplitRatio(ratio, animated: true) },
            onSyncLeftToRight: { [weak self] in self?.syncLeftToRight() },
            onSyncRightToLeft: { [weak self] in self?.syncRightToLeft() },
            onPopUpMenu: { [weak self] menu in
                guard let self, let event = NSApp.currentEvent else { return }
                ContextPopupMenuController.shared.show(menu, for: event, in: self.dividerHosting)
            },
            singlePanel: isSinglePanel,
            bottomButtons: tunnelHasBottomButtons,
            onTerminal: { [weak self] in self?.onDividerTerminal?() },
            onTerminalPlacement: { [weak self] in self?.onDividerTerminalPlacement?($0) },
            tunnel: tunnelStore,
            drop: tunnelDrop,
            width: tunnelWidth
        )
    }

    private func updateDividerActivePath() {
        guard let hosting = dividerHosting else { return }
        // Модель панели объявляет о себе на каждый чих — курсор, выделение, значки git.
        // Пересобирать дерево SwiftUI на каждое объявление дорого и без нужды, поэтому
        // только когда меняется то, что туннель правда показывает.
        guard hosting.rootView.activePanelPath != activePanelViewModel.currentPath
                || hosting.rootView.isLeftPanelActive != (activePanel == .left)
                || hosting.rootView.splitRatio != splitRatio else { return }
        hosting.rootView = makeDividerRootView()
    }

    private func observePanelPaths() {
        dividerPathObservers = [leftPanelVM, rightPanelVM].map { vm in
            vm.objectWillChange
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.updateDividerActivePath() }
        }
    }

    /// Быстрая ссылка туннеля и папки меню «Переход»: открыть в активной панели.
    func openQuickLink(_ path: String) {
        activePanelViewModel.loadDirectory(at: path)
    }

    /// Открыть в правой панели папку левой — и наоборот.
    func syncLeftToRight() {
        rightPanelVM.loadDirectory(at: leftPanelVM.currentPath)
    }

    func syncRightToLeft() {
        leftPanelVM.loadDirectory(at: rightPanelVM.currentPath)
    }

    /// Доля левой панели — для галочки в меню пропорций.
    var currentSplitRatio: CGFloat { splitRatio }

    func swapPanels() {
        let leftPath = leftPanelVM.currentPath
        let rightPath = rightPanelVM.currentPath
        leftPanelVM.loadDirectory(at: rightPath)
        rightPanelVM.loadDirectory(at: leftPath)
    }

    // MARK: - Терминалы окна

    /// Клавиатуру — в следующую часть терминала этого окна (`backward` — в предыдущую), по
    /// кругу: терминал левой панели, правой, нижний, и в каждом все части разделения по
    /// порядку. Панель, куда перешли, становится активной, как от щелчка по терминалу.
    /// `onlyFromTerminal` — только если клавиатура уже в терминале. false — переходить некуда.
    @discardableResult
    func cycleTerminalKeyboard(backward: Bool, onlyFromTerminal: Bool = false) -> Bool {
        guard let content = view.window?.contentView else { return false }
        let left: NSView = leftPanelVC.view, right: NSView = rightPanelVC.view
        func group(_ split: TerminalSplitView) -> Int {
            split.isDescendant(of: left) ? 0 : split.isDescendant(of: right) ? 1 : 2
        }
        let splits = TerminalSplitView.visible(in: content).enumerated()
            .sorted { (group($0.element), $0.offset) < (group($1.element), $1.offset) }
            .map(\.element)
        let stops = splits.flatMap { split in split.paneIDs.map { (split: split, pane: $0) } }
        let current = stops.firstIndex { $0.split.holdsKeyboard($0.pane) }
        if onlyFromTerminal, current == nil { return false }
        guard let next = TerminalCycle.step(from: current, count: stops.count, backward: backward)
        else { return false }
        let stop = stops[next]
        // Сначала панель: ставши активной, она отдаёт клавиатуру своему терминалу — потом
        // нужная часть берёт её себе.
        switch group(stop.split) {
        case 0: setActivePanel(.left)
        case 1: setActivePanel(.right)
        default: break
        }
        stop.split.focusPane(stop.pane)
        return true
    }

    // MARK: - Single Panel

    /// Одна панель вместо двух — у выдвижной панели. Правая при этом жива, только спрятана.
    private(set) var isSinglePanel = false

    private var rightMinimumWidth: NSLayoutConstraint!
    private var singlePanelTrailing: NSLayoutConstraint!
    private var leftLeading: NSLayoutConstraint!
    private var dividerAfterLeft: NSLayoutConstraint!
    private var dividerAtLeading: NSLayoutConstraint!
    private var leftAfterDivider: NSLayoutConstraint!
    private var dividerToTrailing: NSLayoutConstraint!

    /// Где туннель: между панелями, слева или справа от единственной — или его нет.
    enum TunnelPlace: Equatable { case between, leading, trailing, hidden }
    private(set) var tunnelPlace: TunnelPlace = .between

    /// Вид туннеля — для проверок раскладки.
    var tunnelHostView: NSView { dividerHosting }

    /// Одна панель или две — без туннеля (так было до туннеля у выдвижной панели).
    func setSinglePanel(_ single: Bool) {
        setLayout(singlePanel: single, tunnel: single ? .hidden : .between)
    }

    /// Раскладка окна. У двух панелей туннель между ними или нет его; у одной — слева, справа
    /// или нет.
    func setLayout(singlePanel single: Bool, tunnel: TunnelPlace) {
        loadViewIfNeeded()
        var place = tunnel
        if single && place == .between { place = .leading }
        if !single && (place == .leading || place == .trailing) { place = .between }
        guard single != isSinglePanel || place != tunnelPlace else { return }
        isSinglePanel = single
        tunnelPlace = place
        if single { setActivePanel(.left) }
        rightPanelVC.view.isHidden = single
        dividerHosting.isHidden = place == .hidden
        dividerMinimumWidth.isActive = place != .hidden
        if place == .hidden { dividerWidthConstraint.constant = 0 } else { applyTunnelWidth() }
        showTunnelEdgeHandles()

        // Сначала снять всё, что меняется, и только потом поставить нужное — иначе на миг два
        // набора правил спорят, и система пишет в журнал «не могу выполнить».
        NSLayoutConstraint.deactivate([leftWidthConstraint, rightMinimumWidth, singlePanelTrailing,
                                       leftLeading, dividerAfterLeft, dividerAtLeading,
                                       leftAfterDivider, dividerToTrailing])
        var active: [NSLayoutConstraint]
        switch (single, place) {
        case (false, _):
            active = [leftLeading, dividerAfterLeft, leftWidthConstraint, rightMinimumWidth]
        case (true, .leading):
            active = [dividerAtLeading, leftAfterDivider, singlePanelTrailing]
        case (true, .trailing):
            active = [leftLeading, dividerAfterLeft, dividerToTrailing]
        default:
            active = [leftLeading, dividerAfterLeft, singlePanelTrailing]
        }
        NSLayoutConstraint.activate(active)
        if !single { applySplitRatio() }
        // Туннель одной панели — без обмена и пропорций: менять не с кем.
        dividerHosting.rootView = makeDividerRootView()
        view.needsLayout = true
    }

    // MARK: - Active Panel

    func setActivePanel(_ side: PanelSide) {
        // Спрятанную панель не выбрать — ни Tab, ни щелчком: клавиши ушли бы в невидимое.
        if isSinglePanel && side == .right { return }
        guard activePanel != side else { return }
        activePanel = side
        leftPanelVC.isActivePanel = (side == .left)
        rightPanelVC.isActivePanel = (side == .right)
        updateDividerActivePath()
    }

    var activePanelViewModel: PanelViewModel {
        activePanel == .left ? leftPanelVM : rightPanelVM
    }

    var inactivePanelViewModel: PanelViewModel {
        activePanel == .left ? rightPanelVM : leftPanelVM
    }

    var activePanelVC: PanelViewController {
        activePanel == .left ? leftPanelVC : rightPanelVC
    }

    var inactivePanelVC: PanelViewController {
        activePanel == .left ? rightPanelVC : leftPanelVC
    }

    /// The system monitor is one per window. The button, the menu item and the shortcut all come
    /// here: when a monitor is showing — in either panel — they close it; only when none is
    /// showing do they open one, in the ACTIVE panel. Closing it in the other panel and opening a
    /// second one in this panel looked like a monitor that cannot be switched off.
    func toggleMonitorInActivePanel() {
        if let showing = monitorPanelVC {
            showing.toggleMonitor()
        } else {
            activePanelVC.toggleMonitor()
        }
    }

    /// The panel that shows the system monitor, if any.
    var monitorPanelVC: PanelViewController? {
        [leftPanelVC, rightPanelVC].compactMap { $0 }.first { $0.isMonitorMode }
    }

    /// Esc closes the monitor whichever panel has the keyboard — except while the user is typing
    /// somewhere outside it (renaming a file, the quick filter, the path bar): there Esc belongs
    /// to that field.
    static func escClosesMonitor(firstResponder: NSResponder?, monitorView: NSView?) -> Bool {
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor || editor.isEditable else {
            return true
        }
        // The field editor sits in the window, not in the field; its delegate is the field.
        let owner = (editor.delegate as? NSView) ?? editor
        guard let monitorView else { return false }
        return owner.isDescendant(of: monitorView)
    }

    // MARK: - Embedded Viewer

    private(set) var isViewerEmbedded = false
    private var embeddedViewerHosting: NSView?

    /// Где встать окошку просмотра. Задано — просмотр и правка открываются окошком рядом с
    /// окном (выдвижная панель), а не на месте второй панели.
    var viewerPopupFrame: (() -> NSRect?)?
    /// Esc, который ничто в окне не взяло. Задаёт выдвижная панель: ей он — «уехать».
    var onEscapeAtRest: (() -> Bool)?
    /// Окошко рядом с окном, пока в нём что-то есть: просмотр или правка. Оно одно — «Править»
    /// в просмотре меняет в нём содержимое, а не открывает второе.
    private(set) var slotPopupWindow: DrawerPreviewPopup?
    /// Окошко, пока в нём просмотр.
    var viewerPopupWindow: DrawerPreviewPopup? { isViewerEmbedded ? slotPopupWindow : nil }
    private var viewerPopupClickMonitor: Any?
    /// Место освобождают, чтобы тут же занять снова: окошко при этом не закрывается.
    private var handingOverSlot = false

    /// Щелчок, который закрывает окошко просмотра: нажатие в самом окне (по списку,
    /// туннелю, заголовку). Щелчки в самом окошке его не закрывают. Правку щелчок по списку
    /// не закрывает: в ней может быть несохранённое.
    func closesViewerPopup(for event: NSEvent) -> Bool {
        guard viewerPopupWindow != nil, let window = view.window else { return false }
        return event.window === window
    }

    /// Положить содержимое в окошко рядом с окном. false — окошка у этого окна нет (главное
    /// окно): место содержимого — вторая панель.
    private func placeInSlotPopup(_ hosting: NSView, takesKeyboard: Bool) -> Bool {
        guard let frame = viewerPopupFrame?(), let window = view.window else { return false }
        if let popup = slotPopupWindow {
            let hadKeyboard = popup.isKeyWindow
            popup.setContent(hosting, takesKeyboard: takesKeyboard)
            // Просмотр вернулся на место правки: клавиатура — обратно списку.
            if hadKeyboard, !takesKeyboard { window.makeKey() }
        } else {
            let popup = DrawerPreviewPopup(content: hosting, frame: frame, takesKeyboard: takesKeyboard)
            window.addChildWindow(popup, ordered: .above)
            slotPopupWindow = popup
        }
        if takesKeyboard { slotPopupWindow?.makeKey() }
        return true
    }

    /// Убрать окошко, когда в нём ничего не осталось.
    private func closeSlotPopupIfEmpty() {
        guard let popup = slotPopupWindow, !handingOverSlot,
              !isViewerEmbedded, !isEditorEmbedded else { return }
        let hadKeyboard = popup.isKeyWindow
        popup.parent?.removeChildWindow(popup)
        popup.orderOut(nil)
        slotPopupWindow = nil
        if hadKeyboard { view.window?.makeKey() }
    }

    /// Освободить место под новое содержимое, не закрывая окошко.
    private func handOverSlot(_ body: () -> Void) {
        let before = handingOverSlot
        handingOverSlot = true
        body()
        handingOverSlot = before
    }

    /// Окно спрятали или показали (выдвижная панель): окошко с правкой уходит и возвращается
    /// вместе с ним. Сама правка остаётся открытой — несохранённое не теряется.
    func setSlotPopupShown(_ shown: Bool) {
        guard let popup = slotPopupWindow, let window = view.window else { return }
        if shown {
            if let frame = viewerPopupFrame?() { popup.setFrame(frame, display: false) }
            if popup.parent == nil { window.addChildWindow(popup, ordered: .above) }
        } else {
            popup.parent?.removeChildWindow(popup)
            popup.orderOut(nil)
        }
    }

    /// Чем открыть просмотр заново — чтобы вернуть его на место после правки.
    private struct ViewerRequest {
        let viewModel: PanelViewModel
        let useNativeQL: Bool
        let operations: FileOperationsService?
    }
    /// Просмотр, открытый сейчас.
    private var currentViewer: ViewerRequest?
    /// Просмотр, отступивший ради правки: вернётся, когда правка закроется.
    private var viewerBehindEditor: ViewerRequest?
    /// Что сделать, когда редактор действительно закроется — он ведь может ещё спросить
    /// про сохранение, и до его ответа место не освободится.
    private var afterEditorCloses: (() -> Void)?

    func showEmbeddedViewer(viewModel: PanelViewModel, useNativeQL: Bool,
                            operations: FileOperationsService? = nil) {
        let request = ViewerRequest(viewModel: viewModel, useNativeQL: useNativeQL,
                                    operations: operations)
        // Место одно. Если там правка — сначала закрыть её, и не напрямую: несохранённое
        // спросят, и просмотр откроется уже после ответа.
        if PanelSlot.step(opening: .viewer, current: slotOccupant) == .closeEditorFirst {
            afterEmbeddedEditorCloses { [weak self] in self?.openViewerNow(request) }
            return
        }
        openViewerNow(request)
    }

    /// Сделать что-то на месте встроенной правки — когда она закроется своим путём: про
    /// несохранённое спросят, и до ответа место не освободится. Правки нет — сразу.
    func afterEmbeddedEditorCloses(_ action: @escaping () -> Void) {
        guard isEditorEmbedded else { action(); return }
        afterEditorCloses = action
        guard embeddedEditorHasUnsaved else { closeEmbeddedEditor(); return }
        Task { @MainActor in
            // Ответили «Отмена» — правка осталась, и ждавшее её закрытия отменяется тоже: иначе
            // оно выскочило бы когда-нибудь потом.
            if !(await closeEmbeddedEditorAsking()) { afterEditorCloses = nil }
        }
    }

    /// Кто сейчас занимает место рядом с панелью.
    private var slotOccupant: PanelSlot.Occupant {
        if isEditorEmbedded { return .editor }
        if isViewerEmbedded { return .viewer }
        return .nobody
    }

    private func openViewerNow(_ request: ViewerRequest) {
        let viewModel = request.viewModel
        let useNativeQL = request.useNativeQL
        let operations = request.operations
        // Окошко (если оно есть) остаётся: в него сейчас же встанет новый просмотр.
        handOverSlot { closeEmbeddedViewer() }
        currentViewer = request

        let onClose: () -> Void = { [weak self] in
            self?.closeEmbeddedViewer()
        }

        let hostingView: NSView
        if useNativeQL {
            let panel = EmbeddedViewerPanel(viewModel: viewModel, onClose: onClose, operations: operations)
            hostingView = NSHostingView(rootView: panel.focusEffectDisabled())
        } else {
            let viewer = UnifiedFileViewer(
                viewModel: viewModel, onClose: onClose, operations: operations,
                onEdit: { [weak self, weak viewModel] in
                    guard let viewModel else { return }
                    self?.onViewerEdit?(viewModel)
                })
            hostingView = NSHostingView(rootView: viewer.focusEffectDisabled())
        }

        hostingView.translatesAutoresizingMaskIntoConstraints = false

        // Окошком рядом с окном: панели и туннель остаются на месте.
        if placeInSlotPopup(hostingView, takesKeyboard: false) {
            viewerPopupClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated {
                    if self?.closesViewerPopup(for: event) == true { self?.closeEmbeddedViewer() }
                }
                return event
            }
            embeddedViewerHosting = hostingView
            isViewerEmbedded = true
            return
        }

        putInPlaceOfInactivePanel(hostingView)
        embeddedViewerHosting = hostingView
        isViewerEmbedded = true
    }

    /// Главное окно: содержимое встаёт на место неактивной панели.
    private func putInPlaceOfInactivePanel(_ hostingView: NSView) {
        let inactiveVC = activePanel == .left ? rightPanelVC! : leftPanelVC!
        inactiveVC.view.isHidden = true

        view.addSubview(hostingView)

        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: inactiveVC.view.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: inactiveVC.view.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: inactiveVC.view.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: inactiveVC.view.trailingAnchor),
        ])
    }

    func closeEmbeddedViewer() {
        currentViewer = nil
        guard isViewerEmbedded else { return }
        if let monitor = viewerPopupClickMonitor {
            NSEvent.removeMonitor(monitor)
            viewerPopupClickMonitor = nil
        }
        embeddedViewerHosting?.removeFromSuperview()
        embeddedViewerHosting = nil
        leftPanelVC.view.isHidden = false
        // Одна панель — вторая остаётся спрятанной.
        rightPanelVC.view.isHidden = isSinglePanel
        isViewerEmbedded = false
        closeSlotPopupIfEmpty()
        // Return focus to the active panel
        activePanelVC.claimFirstResponder()
    }

    // MARK: - Embedded Editor

    private(set) var isEditorEmbedded = false
    private var embeddedEditorHosting: NSView?
    private var embeddedEditorPath: String?
    private var embeddedEditorSource: EditorDocumentSource = .fileSystem
    private var embeddedEditorIsDirty = false
    /// Печать встроенного редактора — её кладёт сам редактор (Monaco или RTF).
    private let embeddedEditorPrint = PrintHandle()
    /// Закрытие встроенного редактора с вопросом — тоже от него самого, своё у каждой правки.
    private var embeddedEditorCloser: EditorCloseHandle?

    /// Клавиатура сейчас у встроенного редактора.
    var embeddedEditorHasKeyboard: Bool {
        guard isEditorEmbedded, let hosting = embeddedEditorHosting, let window = hosting.window,
              let responder = window.firstResponder as? NSView else { return false }
        // Правка в окошке рядом (выдвижная панель): клавиатура у неё, только пока окошко
        // ключевое — щёлкнули по списку, и она уже у списка.
        if window !== view.window, !window.isKeyWindow { return false }
        return responder.isDescendant(of: hosting)
    }

    /// ⌥⌘P, пока клавиатура у встроенного редактора: печатается его текст как есть. false — не у
    /// него, пусть печатает панель.
    func printEmbeddedEditorIfFocused() -> Bool {
        guard embeddedEditorHasKeyboard, let action = embeddedEditorPrint.action else { return false }
        action()
        return true
    }

    func showEmbeddedEditor(filePath: String,
                            source: EditorDocumentSource = .fileSystem,
                            operations: FileOperationsService? = nil) {
        if embeddedEditorHasUnsaved {
            afterEmbeddedEditorCloses { [weak self] in
                self?.showEmbeddedEditor(filePath: filePath, source: source, operations: operations)
            }
            return
        }
        clearSlotForEditor()

        let onClose: () -> Void = { [weak self] in
            self?.closeEmbeddedEditor()
        }

        embeddedEditorPath = filePath
        embeddedEditorSource = source
        embeddedEditorIsDirty = false
        let closer = EditorCloseHandle()
        embeddedEditorCloser = closer
        let editor = EmbeddedEditorPanel(filePath: filePath, source: source,
                                         operations: operations, onClose: onClose,
                                         onDirtyChange: { [weak self] in self?.embeddedEditorIsDirty = $0 },
                                         printHandle: embeddedEditorPrint, closeHandle: closer)
        let hostingView = NSHostingView(rootView: editor.focusEffectDisabled())
        placeEditor(hostingView)
    }

    /// Embed the native RTF editor (NSTextView) instead of Monaco, for .rtf/.rtfd files.
    /// Shares the same panel slot and close path as the Monaco editor.
    func showEmbeddedRTFEditor(filePath: String) {
        if embeddedEditorHasUnsaved {
            afterEmbeddedEditorCloses { [weak self] in self?.showEmbeddedRTFEditor(filePath: filePath) }
            return
        }
        clearSlotForEditor()

        let onClose: () -> Void = { [weak self] in
            self?.closeEmbeddedEditor()
        }

        embeddedEditorPath = filePath
        embeddedEditorSource = .fileSystem
        embeddedEditorIsDirty = false
        let closer = EditorCloseHandle()
        embeddedEditorCloser = closer
        let editor = RTFEditorPanel(filePath: filePath, onClose: onClose,
                                    onDirtyChange: { [weak self] in self?.embeddedEditorIsDirty = $0 },
                                    printHandle: embeddedEditorPrint, closeHandle: closer)
        let hostingView = NSHostingView(rootView: editor.focusEffectDisabled())
        placeEditor(hostingView)
    }

    /// Освободить место под правку: просмотр отступает (и вернётся), прежняя правка — в ней уже
    /// нечего терять — закрывается. Окошко рядом с окном при этом остаётся — в него встанет правка.
    private func clearSlotForEditor() {
        handOverSlot {
            stepViewerAsideForEditor()
            closeEmbeddedEditor()
            // Прежняя правка, закрываясь, могла вернуть свой просмотр — он отступает снова.
            stepViewerAsideForEditor()
        }
    }

    /// Поставить правку: у выдвижной панели — в окошко рядом (и дать ему клавиатуру), в
    /// главном окне — на место неактивной панели.
    private func placeEditor(_ hostingView: NSView) {
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        if !placeInSlotPopup(hostingView, takesKeyboard: true) {
            putInPlaceOfInactivePanel(hostingView)
        }
        embeddedEditorHosting = hostingView
        isEditorEmbedded = true
    }

    /// Убрать просмотр с места, запомнив, чем его вернуть.
    private func stepViewerAsideForEditor() {
        guard PanelSlot.step(opening: .editor, current: slotOccupant) == .closeViewerFirst,
              let showing = currentViewer else { return }
        closeEmbeddedViewer()
        viewerBehindEditor = showing
    }

    func closeEmbeddedEditor() {
        guard isEditorEmbedded else { return }
        embeddedEditorHosting?.removeFromSuperview()
        embeddedEditorHosting = nil
        embeddedEditorPrint.action = nil
        embeddedEditorCloser = nil
        leftPanelVC.view.isHidden = false
        rightPanelVC.view.isHidden = isSinglePanel
        isEditorEmbedded = false
        embeddedEditorPath = nil
        embeddedEditorIsDirty = false
        // Место освободилось: сначала то, что ждало очереди (человек нажал F3 поверх правки),
        // иначе — просмотр, отступивший ради этой правки.
        let pending = afterEditorCloses
        afterEditorCloses = nil
        let waiting = viewerBehindEditor
        viewerBehindEditor = nil
        if let pending {
            pending()
            closeSlotPopupIfEmpty()
            return
        }
        if let waiting, PanelSlot.restoresViewer(steppedAside: true) {
            openViewerNow(waiting)
            return
        }
        closeSlotPopupIfEmpty()
        // Return keyboard focus to the active panel (Monaco's WKWebView held it) — same as the
        // embedded viewer. The async tick lets the WebView release first responder first.
        DispatchQueue.main.async { [weak self] in
            self?.activePanelVC.claimFirstResponder()
        }
    }

    /// Во встроенной правке есть что терять: несохранённый текст или правка, не дошедшая до
    /// архива. Об этом спрашивают перед выходом из программы (UnsavedOnQuit) — и про правку
    /// в окошке выдвижной панели тоже, даже когда панель спрятана и окошка не видно.
    var embeddedEditorHasUnsaved: Bool {
        guard isEditorEmbedded else { return false }
        return embeddedEditorCloser?.hasUnsaved?() ?? embeddedEditorIsDirty
    }

    /// Закрыть встроенную правку её собственным путём — с вопросом про несохранённое — и
    /// дождаться ответа. false — она осталась открыта: человек ответил «Отмена» или сохранить
    /// не вышло.
    func closeEmbeddedEditorAsking() async -> Bool {
        guard isEditorEmbedded else { return true }
        guard let close = embeddedEditorCloser?.close else {
            // Редактор ещё не показался — править в нём было нечего.
            closeEmbeddedEditor()
            return true
        }
        return await close()
    }

    /// Path of the embedded editor's file if it has unsaved changes and lives on the given volume
    /// (archive-sourced edits live in temp, so they're excluded). Used by the disk-eject warning.
    func dirtyEmbeddedEditorPath(onVolume volumeRoot: String) -> String? {
        guard isEditorEmbedded, embeddedEditorIsDirty, let path = embeddedEditorPath else { return nil }
        guard case .fileSystem = embeddedEditorSource else { return nil }
        let prefix = volumeRoot.hasSuffix("/") ? volumeRoot : volumeRoot + "/"
        return (path == volumeRoot || path.hasPrefix(prefix)) ? path : nil
    }

    // MARK: - Hidden Files

    func setShowHiddenFiles(_ show: Bool) {
        leftPanelVM.setShowHiddenFiles(show)
        rightPanelVM.setShowHiddenFiles(show)
    }
}

// MARK: - Приём папок в туннель

/// Хостинг туннеля, принимающий перетаскивание папок на всей своей площади.
///
/// SwiftUI-овский .onDrop внутри этого хостинга до бросков не доживал — человек тащил
/// папку, и «абсолютно ничего не менялось». AppKit-назначение на самом виде надёжно:
/// заявленные типы, ясные ответы, и падать некуда.
final class TunnelDropHostingView: NSHostingView<CenterDividerView> {

    required init(rootView: CenterDividerView) {
        super.init(rootView: rootView)
        // Высоту туннеля задаёт окно, а не содержимое: по умолчанию NSHostingView требует
        // под SwiftUI минимальную высоту, а туннель прижат к верху и низу контейнера — при
        // низком окне ограничения спорили, и туннель вылезал над панелями.
        sizingOptions = []
        // SwiftUI за рамку своего вида не режет; если содержимое всё же вылезло — режем сами.
        clipsToBounds = true
        registerForDraggedTypes([.fileURL])
    }

    @MainActor @preconcurrency required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("туннель собирается кодом, не из архива")
    }

    /// Папки из текущего переноса: буфер читается один раз при входе, не на каждый сдвиг.
    private var carried: [URL] = []

    /// Меню по месту щелчка: папки, «Сети», операции или пустого места — по рамкам кнопок,
    /// которые вид отдаёт наружу. Пункты со значками, как в контекстном меню панели.
    func tunnelMenu(for event: NSEvent) -> NSMenu {
        let local = convert(event.locationInWindow, from: nil)
        let fromTop = isFlipped ? local.y : bounds.height - local.y
        let geometry = rootView.drop
        let store = rootView.tunnel
        if let index = geometry.folderSlots.firstIndex(where: { $0.minY <= fromTop && fromTop <= $0.maxY }),
           store.folders.indices.contains(index) {
            return TunnelContextMenu.folder(store.folders[index],
                                            activePanelPath: rootView.activePanelPath, store: store)
        }
        if let slot = geometry.networkSlot, slot.minY <= fromTop, fromTop <= slot.maxY {
            return TunnelContextMenu.network(for: rootView)
        }
        if let index = geometry.actionSlots.firstIndex(where: { $0.minY <= fromTop && fromTop <= $0.maxY }),
           store.actions.indices.contains(index) {
            return TunnelContextMenu.action(store.actions[index], store: store)
        }
        return TunnelContextMenu.split(for: rootView)
    }

    /// Системе — ничего: меню туннеля только своё, в окне меню программы. Отдай его здесь —
    /// щелчок с Control открыл бы системное меню.
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    /// Правый щелчок показывает меню сам: NSHostingView ведёт события по-своему, и
    /// полагаться на то, что он спросит menu(for:), нельзя.
    override func rightMouseDown(with event: NSEvent) {
        ContextPopupMenuController.shared.show(tunnelMenu(for: event), for: event, in: self)
    }

    /// Щелчок с Control — то же, что правый, и дальше к кнопкам не идёт.
    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.control) else { return super.mouseDown(with: event) }
        ContextPopupMenuController.shared.show(tunnelMenu(for: event), for: event, in: self)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        carried = droppedFolders(sender)
        guard !carried.isEmpty else { return [] }
        showInsertion(for: sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !carried.isEmpty else { return [] }
        showInsertion(for: sender)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        rootView.drop.insertionIndex = nil
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        rootView.drop.insertionIndex = nil
        carried = []
    }

    /// Куда бросили, там папка и стоит; несколько — одна под другой, начиная с места броска.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { rootView.drop.insertionIndex = nil }
        let folders = carried.isEmpty ? droppedFolders(sender) : carried
        guard !folders.isEmpty else { return false }
        var index = insertionIndex(for: sender)
        var added = false
        for url in folders where rootView.tunnel.addFolder(path: url.path, at: index) {
            added = true
            index += 1
        }
        return added
    }

    /// Точка переноса в координатах туннеля (ось вниз, как у рамок кнопок).
    private func insertionIndex(for info: NSDraggingInfo) -> Int {
        let local = convert(info.draggingLocation, from: nil)
        let fromTop = isFlipped ? local.y : bounds.height - local.y
        return TunnelDrop.insertionIndex(y: fromTop, slots: rootView.drop.folderSlots)
    }

    private func showInsertion(for info: NSDraggingInfo) {
        let index = insertionIndex(for: info)
        if rootView.drop.insertionIndex != index {
            rootView.drop.insertionIndex = index
        }
    }

    /// Из брошенного — только папки: файлам в списке путей туннеля делать нечего.
    private func droppedFolders(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
    }
}

import AppKit
import SwiftUI

/// Выдвижная панель: второе окно Totum у края экрана, которое выезжает по сочетанию клавиш
/// из любой программы и прячется тем же сочетанием.
///
/// Окно — тот же `MainWindowController`, что и главное, только в роли `.drawer`: те же
/// панели, вкладки, клавиши и действия, свои папки. Здесь — только то, чего у главного окна
/// нет: место у края, въезд, сочетание, рабочие столы, значок в строке меню.
@MainActor
final class DrawerController: NSObject, NSWindowDelegate {

    static let shared = DrawerController()

    private(set) var windowController: MainWindowController?
    private(set) var isShown = false
    /// Почему сочетание не взялось — для настроек.
    private(set) var hotKeyFailure: GlobalHotKey.Failure?

    private var hotKey: GlobalHotKey?
    private var registeredKey: DrawerHotKey?
    private var statusItem: NSStatusItem?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    /// Края и размер, с которыми панель стоит сейчас: настройки меняются — переставляем.
    private var placedEdge: DrawerEdge?
    /// Кнопка «на другую сторону»: другой край на этот показ.
    private var sideFlip = DrawerSideFlip()
    /// Растянутый рукой размер — до закрытия; на следующий показ — по настройке.
    private var sizes = DrawerSizes()
    /// Край, у которого панель стоит в этот показ: из настроек или перекинутый кнопкой.
    private var currentEdge: DrawerEdge { sideFlip.current(setting: DrawerSettings.edge) }
    /// Идёт въезд или выезд — второе нажатие ждёт его конца, а не рвёт посередине.
    private var animating = false
    private var hotKeySuspended = false

    static let hotKeyFailureChanged = Notification.Name("fcxl.drawer.hotKeyFailureChanged")

    // MARK: - Запуск и настройки

    /// Начать следить за настройками. Зовётся один раз при запуске программы.
    func start() {
        guard !started else { return }
        started = true
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Уведомление приходит посреди записи — разбираемся после неё.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.applySettings() } }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceDidChange() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Отстегнули монитор, поменяли разрешение — панель встаёт у края заново.
            MainActor.assumeIsolated { if self?.isShown == true { self?.place() } }
        })
        applySettings()
    }

    /// Привести всё в соответствие с настройками: сочетание, значок, вид окна.
    func applySettings() {
        guard DrawerSettings.isEnabled else {
            turnOff()
            return
        }
        let key = DrawerSettings.hotKey
        if !hotKeySuspended, key != registeredKey || hotKey == nil {
            hotKey?.unregister()
            hotKey = nil
            registeredKey = key
            switch GlobalHotKey.register(key, action: { [weak self] in self?.toggle() }) {
            case .success(let registered):
                hotKey = registered
                setFailure(nil)
            case .failure(let failure):
                setFailure(failure)
            }
        }
        // Запоминать размер выключили — запомненное раньше не должно всплыть, когда включат снова.
        if !DrawerSettings.remembersSize() { DrawerSettings.forgetSizes() }
        installStatusItem()
        updateOutsideClickWatch()
        TrackpadGestures.shared.update()
        if let window = windowController?.window {
            window.collectionBehavior = Self.collectionBehavior(allSpaces: DrawerSettings.staysOnAllSpaces)
            applyLayout()
            refreshTitlebarButtons()
            if isShown, placedEdge != currentEdge { place() }
        }
    }

    /// Отпустить сочетание на время записи нового в настройках — и взять снова.
    func suspendHotKey(_ suspend: Bool) {
        hotKeySuspended = suspend
        if suspend {
            hotKey?.unregister()
            hotKey = nil
            registeredKey = nil
        } else {
            applySettings()
        }
    }

    private func setFailure(_ failure: GlobalHotKey.Failure?) {
        guard failure != hotKeyFailure else { return }
        hotKeyFailure = failure
        NotificationCenter.default.post(name: Self.hotKeyFailureChanged, object: nil)
    }

    private func turnOff() {
        TrackpadGestures.shared.update()
        // Программа выдвижной панели без панели не нужна: не висеть в фоне и не запускаться
        // при входе. Но выход сначала спросит про несохранённый текст (UnsavedOnQuit), и при
        // «Отмене» панель остаётся как была — со значком и сочетанием, чтобы до правки можно
        // было добраться. Поэтому до ответа с неё ничего не снимаем; запись входа снимается
        // при самом выходе (AppDelegate.applicationWillTerminate).
        // Остаётся, если нужна автоматическим правилам: тогда без сочетания и значка, только слежение.
        if AppMode.isDrawer, !FolderRuleBackground.neededNow {
            NSApp.terminate(nil)
            return
        }
        hotKey?.unregister()
        hotKey = nil
        registeredKey = nil
        setFailure(nil)
        if isShown { hide(animated: false) }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    /// На всех рабочих столах — или только на этом. И поверх программ на весь экран: панель
    /// нужна там же, где и всё остальное.
    static func collectionBehavior(allSpaces: Bool) -> NSWindow.CollectionBehavior {
        allSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary]
                  : [.moveToActiveSpace, .fullScreenAuxiliary]
    }

    /// Где туннель. У одной панели — с выбранной стороны; «со стороны середины экрана»:
    /// панель справа — туннель слева от списка, и наоборот, сверху и снизу — слева. У двух
    /// панелей — между ними.
    nonisolated static func tunnelPlace(twoPanels: Bool, showTunnel: Bool, edge: DrawerEdge,
                                        side: DrawerTunnelSide = .center) -> MainSplitViewController.TunnelPlace {
        guard showTunnel else { return .hidden }
        if twoPanels { return .between }
        switch side {
        case .left: return .leading
        case .right: return .trailing
        case .center: return edge == .left ? .trailing : .leading
        }
    }

    private func applyLayout() {
        windowController?.setFooterVisible(DrawerSettings.showsFKeyButtons())
        let two = DrawerSettings.twoPanels
        windowController?.splitVC.setLayout(
            singlePanel: !two,
            tunnel: Self.tunnelPlace(twoPanels: two, showTunnel: DrawerSettings.showsTunnel,
                                     edge: currentEdge, side: DrawerSettings.tunnelSide))
    }

    /// Где встать окошку просмотра: рядом с панелью, на её экране.
    private func previewPopupFrame() -> NSRect? {
        guard let window = windowController?.window,
              let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return nil }
        return DrawerPreviewPopup.frame(drawer: window.frame, visible: visible,
                                        edge: placedEdge ?? currentEdge)
    }

    /// Впереди ли программа панели на самом деле — по тому, кого впереди держит система.
    /// NSApp.isActive для этого не годится: окно панели не включает программу
    /// (.nonactivatingPanel), и когда оно становится ключевым, isActive истинен, хотя впереди
    /// остаётся другая программа — а жесты трекпада система отдаёт именно ей.
    nonisolated static func isFrontmost(front: pid_t?, own: pid_t) -> Bool {
        front == own
    }

    static var isFrontmost: Bool {
        isFrontmost(front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                    own: ProcessInfo.processInfo.processIdentifier)
    }

    /// Что делать с фокусом, когда панель прячется.
    enum FocusReturn: Equatable {
        /// Ничего: фокус не у панели или трогать его нельзя.
        case none
        /// Вернуть программе, у которой панель его забрала.
        case toOwner
        /// Той программы уже нет — просто уступить, следующую выберет система.
        case stepDown
    }

    /// Фокус возвращается, только если панель сама его забирала и он всё ещё у неё: ушли в
    /// другую программу сами (щелчком, ⌘Tab) — её не трогаем. И не при смене рабочего стола:
    /// прежняя программа может быть на другом столе, и система увела бы туда.
    nonisolated static func focusReturn(tookFocus: Bool, frontmost: Bool,
                                        spaceChanged: Bool, ownerAlive: Bool) -> FocusReturn {
        guard tookFocus, frontmost, !spaceChanged else { return .none }
        return ownerAlive ? .toOwner : .stepDown
    }

    /// Прятать ли панель при переходе на другой рабочий стол.
    static func hidesOnSpaceChange(allSpaces: Bool, isShown: Bool) -> Bool {
        isShown && !allSpaces
    }

    /// Прятать ли панель от щелчка мимо неё. Щелчок — нажали и отпустили почти на месте:
    /// если между нажатием и отпусканием мышь уехала, это перетаскивание (может быть, файла
    /// из Finder в саму панель), и панель остаётся.
    nonisolated static func hidesOnOutsideClick(enabled: Bool, isShown: Bool, modalOpen: Bool,
                                    down: NSPoint, up: NSPoint, drawer: NSRect) -> Bool {
        guard enabled, isShown, !modalOpen, !drawer.contains(down) else { return false }
        return hypot(up.x - down.x, up.y - down.y) < 6
    }

    // MARK: - Щелчок мимо панели

    private var outsideMonitors: [Any] = []
    /// Где нажали мимо панели — решается, когда отпустят: щелчок это или перетаскивание.
    private var outsideDown: NSPoint?

    /// Слушать щелчки мимо панели, пока она видна и так задано в настройках.
    private func updateOutsideClickWatch() {
        let wanted = isShown && DrawerSettings.isEnabled && DrawerSettings.hidesOnOutsideClick
        guard wanted != !outsideMonitors.isEmpty else { return }
        guard wanted else {
            outsideMonitors.forEach(NSEvent.removeMonitor)
            outsideMonitors = []
            outsideDown = nil
            return
        }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown]
        // Другие программы: системе не нужно для этого особых разрешений — щелчки, в отличие
        // от нажатий клавиш, видны и так. Видно только, что щёлкнули и где, — не во что.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.outsideMouse(event.type) }
        }) { outsideMonitors.append(global) }
        // Свои окна: мимо панели — это главное окно Totum. Окна вопросов, меню и просмотра,
        // открытые из самой панели, её не прячут.
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if let controller = event.window?.windowController as? MainWindowController, controller.role == .main {
                MainActor.assumeIsolated { self?.outsideMouse(event.type) }
            }
            return event
        }) { outsideMonitors.append(local) }
    }

    private func outsideMouse(_ type: NSEvent.EventType) {
        let point = NSEvent.mouseLocation
        switch type {
        case .leftMouseDown:
            outsideDown = point
        case .rightMouseDown:
            hideIfOutside(down: point, up: point)
        case .leftMouseUp:
            guard let down = outsideDown else { return }
            outsideDown = nil
            hideIfOutside(down: down, up: point)
        default:
            break
        }
    }

    private func hideIfOutside(down: NSPoint, up: NSPoint) {
        guard !animating, let window = windowController?.window else { return }
        guard Self.hidesOnOutsideClick(enabled: DrawerSettings.hidesOnOutsideClick, isShown: isShown,
                                       modalOpen: NSApp.modalWindow != nil,
                                       down: down, up: up, drawer: window.frame) else { return }
        hide(animated: true)
    }

    private func spaceDidChange() {
        guard Self.hidesOnSpaceChange(allSpaces: DrawerSettings.staysOnAllSpaces, isShown: isShown) else { return }
        // Без въезда: стол уже сменился, и анимация доигрывала бы на пустом месте.
        hide(animated: false, spaceChanged: true)
    }

    // MARK: - Окно

    private func makeWindowControllerIfNeeded() -> MainWindowController {
        if let windowController { return windowController }
        let defaults = UserDefaults.standard
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let keys = MainWindowRole.drawer.keys
        let controller = MainWindowController(
            leftInitialPath: defaults.string(forKey: keys.leftPath) ?? home,
            rightInitialPath: defaults.string(forKey: keys.rightPath) ?? home,
            showHiddenFiles: HiddenFilesSetting.stored(in: defaults),
            role: .drawer)
        if let window = controller.window {
            window.delegate = self
            (window as? DrawerWindow)?.onClickWhileBehind = { [weak self] in self?.takeFocus() }
            window.collectionBehavior = Self.collectionBehavior(allSpaces: DrawerSettings.staysOnAllSpaces)
            addTitlebarButtons(to: window)
        }
        windowController = controller
        applyLayout()
        // Просмотр у выдвижной панели — окошком рядом, а не на месте второй панели.
        controller.splitVC.viewerPopupFrame = { [weak self] in self?.previewPopupFrame() }
        // Esc, который ничто в панели не взяло (фильтр, переименование, просмотр, терминал
        // берут его раньше), уводит её — как то же сочетание клавиш.
        controller.splitVC.onEscapeAtRest = { [weak self] in
            guard let self, self.isShown else { return false }
            self.hide(animated: true)
            return true
        }
        return controller
    }

    /// Экран, на котором сейчас указатель: панель выезжает там, куда человек смотрит.
    private static func screenUnderPointer() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    private func targetFrame() -> NSRect? {
        guard let screen = windowController?.window?.screen.flatMap({ isShown ? $0 : nil })
                ?? Self.screenUnderPointer() else { return nil }
        let edge = currentEdge
        return DrawerGeometry.shownFrame(edge: edge, visible: screen.visibleFrame,
                                         fraction: sizes.fraction(for: edge))
    }

    /// Поставить панель у края без въезда.
    private func place() {
        guard let window = windowController?.window, let frame = targetFrame() else { return }
        placedEdge = currentEdge
        window.setFrame(frame, display: true)
    }

    private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Показать и спрятать

    func toggle() {
        guard !animating else { return }
        // Видна ли она на самом деле: ⌘H прячет программу вместе с панелью, и тогда первое
        // же нажатие должно её показать, а не «спрятать» невидимую.
        if isShown, let window = windowController?.window, window.isVisible, window.isOnActiveSpace {
            hide(animated: true)
        } else {
            if isShown { hide(animated: false) }
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }
            show()
        }
    }

    func show() {
        guard DrawerSettings.isEnabled, !isShown else { return }
        let controller = makeWindowControllerIfNeeded()
        // Каждый показ — с края из настроек: перекидка кнопкой была только на прошлый.
        if sideFlip.reset() { applyLayout() }
        // И обычного размера, если запоминать его не просили.
        sizes.newShowing()
        guard let window = controller.window, let frame = targetFrame() else { return }
        let edge = currentEdge
        placedEdge = edge
        isShown = true
        if reducesMotion {
            window.setFrame(frame, display: true)
            window.alphaValue = 1
            window.orderFrontRegardless()
            window.makeKey()
            controller.splitVC.setSlotPopupShown(true)
        } else {
            window.setFrame(DrawerGeometry.slideFrame(edge: edge, from: frame), display: false)
            window.alphaValue = 0
            window.orderFrontRegardless()
            window.makeKey()
            animating = true
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().setFrame(frame, display: true)
                window.animator().alphaValue = 1
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    self?.animating = false
                    // Окошко с незакрытой правкой возвращается, когда панель встала на место.
                    if self?.isShown == true { controller.splitVC.setSlotPopupShown(true) }
                }
            })
        }
        takeFocus()
        updateOutsideClickWatch()
        // Подключения общие с Totum: пока панель была спрятана, их могли изменить там.
        ConnectionManagerService.shared.reloadIfChangedElsewhere()
        // Клавиатура — сразу списку: стрелки и F-клавиши работают без щелчка.
        DispatchQueue.main.async {
            controller.focusActivePanelList()
            // Программа могла остаться впереди и без панели — тогда уведомления об этом не будет.
            guard NSApp.isActive else { return }
            FKeyModeManager.shared.focusGained()
            FKeyCapture.shared.refresh()
        }
    }

    func hide(animated: Bool, spaceChanged: Bool = false) {
        guard isShown, let window = windowController?.window else { return }
        isShown = false
        giveFocusBack(spaceChanged: spaceChanged)
        // Клавиши F — обратно системе, даже если программа осталась впереди без окон.
        if !BorrowedFocus.shared.isHeld { FKeyModeManager.shared.focusLost() }
        // Окошко просмотра уходит вместе с панелью, а не висит без неё. Окошко с правкой
        // прячется, но правка остаётся открытой: несохранённое дождётся возвращения панели.
        windowController?.splitVC.closeEmbeddedViewer()
        windowController?.splitVC.setSlotPopupShown(false)
        updateOutsideClickWatch()
        guard animated, !reducesMotion, let edge = placedEdge else {
            window.orderOut(nil)
            window.alphaValue = 1
            return
        }
        animating = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().setFrame(DrawerGeometry.slideFrame(edge: edge, from: window.frame), display: true)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.animating = false
                // Пока ехала, её могли позвать снова — тогда она остаётся.
                guard self?.isShown == false else { return }
                window.orderOut(nil)
                window.alphaValue = 1
            }
        })
    }

    // MARK: - На другую сторону

    /// Кнопка в заголовке: перекинуть панель к противоположному краю — только на этот показ.
    /// Второе нажатие возвращает; спрятали — следующий показ снова у края из настроек.
    /// Уезжает к своему краю и въезжает от нового, теми же движениями, что выезд и въезд.
    func flipSide() {
        guard isShown, !animating, let controller = windowController, let window = controller.window,
              let from = placedEdge else { return }
        sideFlip.flip(setting: DrawerSettings.edge)
        let to = currentEdge
        guard to != from else { return }
        // Окошки просмотра стоят рядом с панелью — у старого края им не место (как при выезде).
        controller.splitVC.closeEmbeddedViewer()
        controller.splitVC.setSlotPopupShown(false)
        refreshTitlebarButtons()
        let land = { [weak self] in
            guard let self, let frame = self.targetFrame() else { return }
            self.placedEdge = to
            // Туннель «со стороны середины экрана» переходит на другую сторону вместе с панелью.
            self.applyLayout()
            window.setFrame(frame, display: true)
        }
        guard !reducesMotion else {
            land()
            controller.splitVC.setSlotPopupShown(true)
            return
        }
        animating = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().setFrame(DrawerGeometry.slideFrame(edge: from, from: window.frame), display: true)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Пока уезжала, её спрятали (Esc, щелчок мимо) — въезжать некуда.
                guard self.isShown else {
                    self.animating = false
                    return
                }
                land()
                let frame = window.frame
                window.setFrame(DrawerGeometry.slideFrame(edge: to, from: frame), display: false)
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window.animator().setFrame(frame, display: true)
                    window.animator().alphaValue = 1
                }, completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        self?.animating = false
                        if self?.isShown == true { controller.splitVC.setSlotPopupShown(true) }
                    }
                })
            }
        })
    }

    // MARK: - Фокус

    /// Вывести программу панели вперёд. Щипок и другие жесты трекпада macOS отдаёт только
    /// программе, которая впереди, — иначе до панели они не доходят. Счёт общий с окном
    /// настроек (`BorrowedFocus`): пока оно открыто, спрятавшаяся панель фокус не отдаёт.
    private func takeFocus() {
        BorrowedFocus.shared.take(.drawer)
    }

    private func giveFocusBack(spaceChanged: Bool) {
        BorrowedFocus.shared.release(.drawer, spaceChanged: spaceChanged)
    }

    // MARK: - NSWindowDelegate

    /// Красная кнопка прячет панель, а не закрывает: её вкладки и папки остаются как были.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide(animated: true)
        return false
    }

    /// Растянули руками — панель такой и остаётся до закрытия; на следующие показы размер
    /// запоминается, только если это включено в настройках.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = windowController?.window, let screen = window.screen else { return }
        let edge = currentEdge
        sizes.dragged(to: DrawerGeometry.fraction(of: window.frame, edge: edge, visible: screen.visibleFrame),
                      edge: edge)
        // Доля упирается в пределы, а край — в экран: встаём ровно туда, где запомнено.
        place()
    }

    // MARK: - Кнопки в заголовке

    private var titlebarHost: NSHostingView<DrawerTitlebarButtons>?

    private var titlebarButtons: DrawerTitlebarButtons {
        DrawerTitlebarButtons(two: DrawerSettings.twoPanels, edge: currentEdge,
                              onFlip: { [weak self] in self?.flipSide() })
    }

    private func addTitlebarButtons(to window: NSWindow) {
        let host = NSHostingView(rootView: titlebarButtons)
        host.frame.size = host.fittingSize
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = host
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
        titlebarHost = host
    }

    private func refreshTitlebarButtons() {
        // Настройки меняются часто (папки панелей пишутся при каждом переходе) — кнопки
        // перерисовываем, только когда меняются они сами.
        guard let host = titlebarHost else { return }
        let fresh = titlebarButtons
        guard host.rootView.two != fresh.two || host.rootView.edge != fresh.edge else { return }
        host.rootView = fresh
    }

    // MARK: - Значок в строке меню

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "sidebar.squares.right",
                                   accessibilityDescription: L("drawer.title"))
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.toolTip = L("drawer.title")
        }
        statusItem = item
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        let showTitle = (isShown ? L("drawer.menu.hide") : L("drawer.menu.show"))
            + (hotKey != nil ? "   " + DrawerSettings.hotKey.text : "")
        menu.addStyledItem(title: showTitle, symbolName: "sidebar.squares.right") { [weak self] in
            self?.toggle()
        }
        menu.addStyledItem(title: L("drawer.menu.mainWindow"), symbolName: "macwindow") {
            (NSApp.delegate as? AppDelegate)?.showMainWindow()
        }
        menu.addItem(.separator())
        menu.addStyledItem(title: L("drawer.menu.settings"), symbolName: "gearshape") {
            (NSApp.delegate as? AppDelegate)?.showSettings(section: .drawer)
        }
        menu.addStyledItem(title: L("drawer.menu.quit"), symbolName: "power") {
            NSApp.terminate(nil)
        }
        menu.applyAccentStyle()
        ContextPopupMenuController.shared.show(menu, below: sender)
    }
}

/// Кнопки в заголовке выдвижной панели: на другую сторону экрана и одна панель или две.
/// Одного вида и размера, рядом.
struct DrawerTitlebarButtons: View {
    let two: Bool
    /// Край, у которого панель стоит сейчас: от него зависит значок стрелок.
    let edge: DrawerEdge
    let onFlip: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            button(symbol: edge.flipSymbol, help: L("drawer.flip.help"), action: onFlip)
            button(symbol: two ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
                   help: L("drawer.twoPanels.help")) {
                UserDefaults.standard.set(!two, forKey: DrawerSettings.twoPanelsKey)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func button(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 22, height: 18)
        }
        .buttonStyle(FCXLToolbarButtonStyle())
        .help(help)
        .accessibilityLabel(help)
        // Без синего кольца фокуса — как всё в программе.
        .focusEffectDisabled()
    }
}

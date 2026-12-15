import AppKit
import Carbon
import SwiftUI
import SwiftTerm

// MARK: - Input Source Helper

/// Switches the keyboard input source to English (ABC) when terminal gets focus,
/// and restores the previous layout when leaving.
@MainActor
enum TerminalInputSourceHelper {
    private static var savedInputSource: TISInputSource?

    static func switchToEnglish() {
        // Save current input source
        savedInputSource = TISCopyCurrentKeyboardInputSource().takeRetainedValue()

        // Find and select English/ABC input source
        guard let sources = TISCreateInputSourceList(
            [kTISPropertyInputSourceLanguages: ["en"]] as CFDictionary, false
        )?.takeRetainedValue() as? [TISInputSource] else { return }

        for source in sources {
            guard let categoryRef = TISGetInputSourceProperty(source, kTISPropertyInputSourceCategory) else { continue }
            let category = Unmanaged<CFString>.fromOpaque(categoryRef).takeUnretainedValue() as String
            if category == kTISCategoryKeyboardInputSource as String {
                TISSelectInputSource(source)
                return
            }
        }
    }

    static func restore() {
        guard let source = savedInputSource else { return }
        TISSelectInputSource(source)
        savedInputSource = nil
    }
}

// MARK: - Terminal Process Registry

/// Keeps track of every live terminal — a tab's (or the bottom strip's) split view with all its
/// parts — so their shell processes stop when the owning tab is closed.
/// Цвета терминала. Он всегда тёмный, в обеих темах; фон — по слову пользователя (rgb 45 50 61),
/// полоска над частью чуть светлее фона.
enum TerminalPalette {
    static let background = NSColor(srgbRed: 45 / 255, green: 50 / 255, blue: 61 / 255, alpha: 1)
    static let paneHeader = NSColor(srgbRed: 58 / 255, green: 64 / 255, blue: 78 / 255, alpha: 1)
    static let foreground = NSColor(red: 0.8, green: 0.9, blue: 0.8, alpha: 1.0)
    static let cursor = NSColor.green
}

/// Как выглядит терминал — из Настроек ▸ Терминал: цвета и размер вкладок. Пустой цвет —
/// цвет по умолчанию из `TerminalPalette`.
struct TerminalLook: Equatable {
    static let backgroundKey = "terminalBackgroundHex"
    static let foregroundKey = "terminalForegroundHex"
    static let cursorKey = "terminalCursorHex"
    static let selectionKey = "terminalSelectionHex"
    static let headerKey = "terminalHeaderHex"
    static let tabColorKey = "terminalTabColorHex"
    static let tabHeightKey = "terminalTabHeight"
    static let tabWidthKey = "terminalTabWidth"
    static let tabHeightRange: ClosedRange<Double> = 16...32
    static let tabWidthRange: ClosedRange<Double> = 60...260
    static let defaultTabHeight: Double = 20
    static let defaultTabWidth: Double = 140

    var background: NSColor
    var foreground: NSColor
    var cursor: NSColor
    /// Фон выделения. Выделение красит только фон под буквами — сами буквы остаются своего
    /// цвета, — и стандартный светло-голубой macOS под светлыми буквами терминала их прятал.
    var selection: NSColor
    var header: NSColor
    /// Цвет вкладок; не выбран — цвет акцента приложения.
    var tabColor: NSColor?
    var accent: NSColor
    var tabHeight: CGFloat
    var tabWidth: CGFloat

    /// Полоса вкладок над частью: вкладки и зазор над ними.
    var tabStripHeight: CGFloat { tabHeight + 4 }
    /// Полоса вкладок темнее полоски над частью — вкладки на ней читаются.
    var tabStrip: NSColor { header.blended(withFraction: 0.35, of: .black) ?? header }
    var tabFill: NSColor { tabColor ?? accent }

    @MainActor static var current: TerminalLook { read(UserDefaults.standard) }

    /// Выделение по умолчанию — из цветов самого терминала: фон, сдвинутый к цвету текста
    /// настолько, чтобы выделение было заметно на фоне, но буквы на нём читались. Сколько
    /// сдвигать, решают сами цвета: на тёмном фоне хватает пятой части, на светлом нужно больше.
    static func autoSelection(background: NSColor, foreground: NSColor) -> NSColor {
        let bg = background.usingColorSpace(.sRGB) ?? background
        let fg = foreground.usingColorSpace(.sRGB) ?? foreground
        var chosen = bg.blended(withFraction: 0.2, of: fg) ?? bg
        for step in 5...50 {
            guard let candidate = bg.blended(withFraction: CGFloat(step) / 100, of: fg),
                  contrast(fg, candidate) >= 4.5 else { break }
            chosen = candidate
            if contrast(bg, candidate) >= 1.6 { break }
        }
        return chosen
    }

    /// Насколько различимы два цвета (отношение яркостей, как в WCAG): 1 — одинаковы, 21 —
    /// чёрное и белое.
    private static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let c = color.usingColorSpace(.sRGB) else { return 0 }
            func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
        }
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// «По умолчанию» в окне цвета — вернуть исходный цвет терминала.
    static var resetTitle: String { L("terminal.colorDefault") }

    @MainActor static func read(_ defaults: UserDefaults) -> TerminalLook {
        func color(_ key: String) -> NSColor? {
            guard let hex = defaults.string(forKey: key), !hex.isEmpty else { return nil }
            return PanelAppearanceSettings.optionalNSColor(from: hex)
        }
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> CGFloat {
            let raw = (defaults.object(forKey: key) as? NSNumber)?.doubleValue ?? fallback
            return CGFloat(min(range.upperBound, max(range.lowerBound, raw)))
        }
        let background = color(backgroundKey) ?? TerminalPalette.background
        let foreground = color(foregroundKey) ?? TerminalPalette.foreground
        return TerminalLook(
            background: background,
            foreground: foreground,
            cursor: color(cursorKey) ?? TerminalPalette.cursor,
            selection: color(selectionKey) ?? autoSelection(background: background, foreground: foreground),
            header: color(headerKey) ?? TerminalPalette.paneHeader,
            tabColor: color(tabColorKey),
            accent: PanelAppearanceSettings.accentNSColor,
            tabHeight: number(tabHeightKey, defaultTabHeight, tabHeightRange),
            tabWidth: number(tabWidthKey, defaultTabWidth, tabWidthRange))
    }
}

/// Прокрутка терминала — та же, что у всех списков и текстов системы.
///
/// SwiftTerm крутит по `deltaY` — старому, грубому смещению, а NSScrollView везде в системе —
/// по `scrollingDeltaY`. «Естественная» прокрутка учтена в обоих, но утилиты мыши (SteerMouse и
/// подобные), переворачивая колесо, правят одно и не трогают другое — и в терминале текст шёл
/// наоборот, чем во всей системе. Здесь — `scrollingDeltaY`, как у NSScrollView; тачпад и
/// Magic Mouse ведут текст плавно, по точкам, а не рывками по строке.
struct TerminalScroll {
    /// В обратную сторону — флажок в Настройках ▸ Терминал: на случай устройства, которое
    /// и так ведёт наоборот.
    static let reverseKey = "terminalReverseScroll"

    /// Недокрученная доля строки: тачпад шлёт смещения в точках, мелкими долями.
    private(set) var pending: CGFloat = 0

    /// Сколько строк прокрутить: больше нуля — к началу, меньше — к концу.
    mutating func lines(deltaY: CGFloat, precise: Bool, lineHeight: CGFloat, reversed: Bool) -> Int {
        guard deltaY != 0 else { return 0 }
        var step = precise ? deltaY / max(lineHeight, 1) : deltaY
        if reversed { step = -step }
        // Щелчок колеса — хотя бы строка: иначе медленный поворот не сдвигал ничего.
        if !precise, abs(step) < 1 { step = step < 0 ? -1 : 1 }
        pending += step
        let whole = pending.rounded(.towardZero)
        pending -= whole
        return Int(whole)
    }

    /// Новый жест — с чистого листа: остаток прошлого не должен дёрнуть текст.
    mutating func reset() { pending = 0 }
}

@MainActor
final class TerminalProcessRegistry {
    static let shared = TerminalProcessRegistry()
    /// Fixed UUID for the bottom terminal panel (singleton).
    static let bottomTerminalID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private var views: [UUID: TerminalSplitView] = [:]

    func register(_ view: TerminalSplitView, for tabID: UUID) {
        views[tabID] = view
    }

    /// Stop every part of this tab's terminal.
    func terminate(tabID: UUID) {
        if let view = views[tabID] {
            view.terminateAll()
            views[tabID] = nil
        }
    }

    func terminateAll() {
        for (_, view) in views { view.terminateAll() }
        views.removeAll()
    }
}

// MARK: - Container View

/// NSView container that hosts LocalProcessTerminalView from SwiftTerm.
@MainActor
final class SwiftTermContainerView: NSView, LocalProcessTerminalViewDelegate {
    private var localTermView: SearchableTerminalView?
    /// Поиск по тексту этой части — его поле на полоске над ней.
    private(set) var search: TerminalSearchController?
    /// Найденное поменялось — для счётчика в поле поиска.
    var onSearchResult: ((ViewerFindResult) -> Void)?
    /// SwiftTerm's own mouseDown handles selection and never asks for the keyboard, and it is
    /// `public`, not `open`, so it cannot be overridden from here. The terminal typed only
    /// because it grabbed focus once, when its shell started; anything that took focus away
    /// afterwards left no way back short of closing it. A click monitor gives it the
    /// click-to-focus every other input surface has — and the file list now relies on it.
    private var clickFocusMonitor: Any?
    /// ⌥ при нажатии — выделять самим, даже когда программа в терминале забрала мышь
    /// (`TerminalClipboard`).
    private var optionSelectMonitor: Any?
    private var currentDirectory: String = ""
    private var isStarted = false
    private var isFrozen = false
    private var dropHighlightBorder: CALayer?
    private var isDropTarget = false {
        didSet { updateDropHighlight() }
    }
    /// Оболочка вышла сама (`exit`): часть закрывается. Не зовётся, когда процесс останавливаем мы.
    var onProcessExit: (() -> Void)?
    /// Часть выбрали — щелчком или броском файла: она становится активной в своём разделении.
    var onActivated: (() -> Void)?
    /// Меню правого щелчка (и ⌃-щелчка) по терминалу; nil — щелчок уходит дальше.
    var makeContextMenu: (() -> NSMenu?)?
    private var contextMenuMonitor: Any?
    /// Прокрутка своя, по `scrollingDeltaY` (см. `TerminalScroll`): SwiftTerm свою
    /// `scrollWheel` закрыл для наследников (`public`, не `open`), остаётся перехватчик.
    private var scrollMonitor: Any?
    private var scroll = TerminalScroll()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Цвет терминала и под полями вокруг текста — они часть терминала, а не щель.
        layer?.backgroundColor = TerminalLook.current.background.cgColor
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Terminate the shell process when this view is deallocated (tab closed).
    deinit {
        if let clickFocusMonitor { NSEvent.removeMonitor(clickFocusMonitor) }
        if let contextMenuMonitor { NSEvent.removeMonitor(contextMenuMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        if let optionSelectMonitor { NSEvent.removeMonitor(optionSelectMonitor) }
        let tv = localTermView
        MainActor.assumeIsolated {
            let pid = tv?.process.shellPid ?? 0
            tv?.terminate()
            ShellReaper.reap(pid)
        }
    }

    /// Explicitly terminate the shell process (e.g. when closing a tab).
    func terminateProcess() {
        // Сами останавливаем — это не выход оболочки, часть уже убирают.
        onProcessExit = nil
        guard let tv = localTermView else { return }
        // Send SIGHUP to the entire process group (kills shell + its children)
        let pid = tv.process.shellPid
        if pid > 0 {
            kill(-pid, SIGHUP)   // negative PID = send to process group
            kill(pid, SIGTERM)
        }
        tv.terminate()
        ShellReaper.reap(pid)
        removeClickToFocus()
        localTermView = nil
    }

    /// Отдать клавиатуру этой части.
    @discardableResult
    func takeKeyboard() -> Bool {
        // Спрятанный терминал клавиатуру не берёт: набранное ушло бы в невидимую оболочку.
        guard let tv = localTermView, let window, !isHiddenOrHasHiddenAncestor else { return false }
        return window.makeFirstResponder(tv)
    }

    /// Держит ли эта часть клавиатуру — сама или что-то внутри неё.
    var holdsKeyboard: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: self)
    }

    /// Окружение оболочки: SwiftTerm даёт TERM, LANG, COLORTERM; отсюда — то, без чего
    /// оболочка не работает как в Терминале. ZDOTDIR — где zsh держит .zshrc и историю, если
    /// их перенесли (и куда их кладут проверки, подальше от настоящих). SSH_AUTH_SOCK — ssh-агент:
    /// без него `ssh-add -l` и `ssh -A` в нашем терминале не видели ключей, а в Терминале видели.
    nonisolated static func shellEnvironment(from current: [String: String]) -> [String] {
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color", trueColor: true)
        for key in ["PATH", "HOME", "SHELL", "TMPDIR", "ZDOTDIR", "SSH_AUTH_SOCK"] {
            if let value = current[key] { env.append("\(key)=\(value)") }
        }
        return env
    }

    /// Номер процесса оболочки; 0 — оболочки нет.
    var shellProcessID: pid_t { localTermView?.process.shellPid ?? 0 }

    /// Папка, в которой оболочка стоит сейчас: после `cd` новая часть открывается там же.
    /// Оболочка не обязана сообщать о смене папки, поэтому спрашиваем систему о процессе.
    var workingDirectory: String {
        if let pid = localTermView?.process.shellPid,
           let directory = Self.directory(ofProcess: pid) {
            return directory
        }
        return currentDirectory
    }

    /// Текущая папка процесса — у системы, по номеру процесса.
    nonisolated static func directory(ofProcess pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return path.isEmpty ? nil : path
    }

    /// Send a raw byte (e.g. control code) to the terminal process.
    /// Used to work around SwiftTerm bug with non-Latin keyboard layouts.
    func sendBytes(_ bytes: [UInt8]) {
        localTermView?.send(bytes)
    }

    func setFrozen(_ frozen: Bool) {
        if isFrozen && !frozen {
            // Unfreezing — show terminal and update its frame
            isFrozen = false
            localTermView?.isHidden = false
            localTermView?.frame = Self.textFrame(in: bounds)
        } else if !isFrozen && frozen {
            // Freezing — hide terminal to prevent expensive relayouts
            isFrozen = true
            localTermView?.isHidden = true
        }
    }

    override func layout() {
        super.layout()
        if !isFrozen {
            localTermView?.frame = Self.textFrame(in: bounds)
            // Новый размер — строки переложились: рамки на новые места, поиск заново.
            search?.redraw()
            search?.contentChanged()
        }
    }

    /// Своё имя вкладки этой оболочки; nil — имя по папке.
    var tabName: String?

    /// Цвета из настроек поменялись — фон, текст, курсор и выделение сразу, без перезапуска оболочки.
    func applyLook(_ look: TerminalLook) {
        layer?.backgroundColor = look.background.cgColor
        guard let tv = localTermView else { return }
        tv.nativeBackgroundColor = look.background
        tv.nativeForegroundColor = look.foreground
        tv.caretColor = look.cursor
        tv.selectedTextBackgroundColor = look.selection
        tv.needsDisplay = true
    }

    /// Поля вокруг текста: слева и сверху — чтобы первая строка не липла к полосе с поиском,
    /// а буквы — к краю панели.
    static let textInsets = NSEdgeInsets(top: 6, left: 6, bottom: 0, right: 0)

    /// Где стоит сам терминал внутри своей части.
    static func textFrame(in bounds: NSRect) -> NSRect {
        let i = textInsets
        return NSRect(x: bounds.minX + i.left, y: bounds.minY + i.bottom,
                      width: max(0, bounds.width - i.left - i.right),
                      height: max(0, bounds.height - i.top - i.bottom))
    }

    /// Сам терминал — для поиска и проверок.
    var terminalView: SearchableTerminalView? { localTermView }

    func startTerminal(directory: String) {
        guard !isStarted else { return }
        isStarted = true
        currentDirectory = directory

        let tv = SearchableTerminalView(frame: bounds)
        tv.processDelegate = self

        // Style: dark background, green text, monospace font
        let termFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.font = termFont
        let look = TerminalLook.current
        tv.nativeBackgroundColor = look.background
        tv.nativeForegroundColor = look.foreground
        tv.caretColor = look.cursor
        tv.selectedTextBackgroundColor = look.selection
        tv.caretTextColor = NSColor.black

        addSubview(tv)
        tv.frame = Self.textFrame(in: bounds)
        tv.autoresizingMask = [.width, .height]
        localTermView = tv

        let search = TerminalSearchController(terminalView: tv)
        search.onResult = { [weak self] in self?.onSearchResult?($0) }
        tv.onOutput = { [weak search] in search?.contentChanged() }
        tv.onScroll = { [weak search] in search?.redraw() }
        self.search = search

        let currentEnv = ProcessInfo.processInfo.environment
        let env = Self.shellEnvironment(from: currentEnv)

        let shell = currentEnv["SHELL"] ?? "/bin/zsh"
        let startDir = directory.isEmpty ? nil : directory
        tv.startProcess(
            executable: shell,
            args: ["-l"],
            environment: env,
            currentDirectory: startDir
        )

        // Focus terminal so user can type immediately
        DispatchQueue.main.async {
            tv.window?.makeFirstResponder(tv)
        }

        installClickToFocus(on: tv)
        installOptionSelect(on: tv)
        TerminalClipboard.install(on: tv)
        installContextMenu(on: tv)
        installScroll(on: tv)
    }

    /// Clicking anywhere in the terminal hands it the keyboard. The event is passed on untouched,
    /// so SwiftTerm's own selection handling is unaffected.
    private func installClickToFocus(on tv: LocalProcessTerminalView) {
        guard clickFocusMonitor == nil else { return }
        clickFocusMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
            [weak self, weak tv] event in
            // Спрятанный терминал (нижняя полоса в режиме «Прятать») лежит поверх панелей
            // невидимым — щелчок по списку там не должен отдавать ему клавиатуру.
            guard let tv, let window = tv.window,
                  event.window === window, !tv.isHiddenOrHasHiddenAncestor, tv.superview != nil,
                  window.firstResponder !== tv
            else { return event }
            let inTerminal = tv.convert(event.locationInWindow, from: nil)
            if tv.bounds.contains(inTerminal) {
                window.makeFirstResponder(tv)
                self?.onActivated?()
            }
            return event
        }
    }

    private func removeClickToFocus() {
        if let clickFocusMonitor {
            NSEvent.removeMonitor(clickFocusMonitor)
            self.clickFocusMonitor = nil
        }
        if let contextMenuMonitor {
            NSEvent.removeMonitor(contextMenuMonitor)
            self.contextMenuMonitor = nil
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let optionSelectMonitor {
            NSEvent.removeMonitor(optionSelectMonitor)
            self.optionSelectMonitor = nil
        }
    }

    /// Программа, забравшая мышь (tmux, htop, mc), получает и протяжку — выделения нет.
    /// С ⌥ нажатие ей не отдаётся: выделяет сам терминал, ⌘C копирует. Отпустили — мышь
    /// снова её.
    private func installOptionSelect(on tv: LocalProcessTerminalView) {
        guard optionSelectMonitor == nil else { return }
        optionSelectMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
            [weak tv] event in
            guard let tv, event.window === tv.window, !tv.isHiddenOrHasHiddenAncestor else { return event }
            if event.type == .leftMouseDown {
                guard tv.bounds.contains(tv.convert(event.locationInWindow, from: nil)) else { return event }
                tv.allowMouseReporting = TerminalClipboard.mouseGoesToProgram(modifiers: event.modifierFlags)
            } else if !tv.allowMouseReporting {
                // Отпускание дойдёт до терминала после нас — мышь вернуть программе следом.
                DispatchQueue.main.async { [weak tv] in tv?.allowMouseReporting = true }
            }
            return event
        }
    }

    /// Колесо и тачпад над терминалом — его прокрутка, в ту же сторону, что во всей системе.
    private func installScroll(on tv: LocalProcessTerminalView) {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) {
            [weak self, weak tv] event in
            guard let self, let tv, let window = tv.window, event.window === window,
                  !tv.isHiddenOrHasHiddenAncestor,
                  tv.bounds.contains(tv.convert(event.locationInWindow, from: nil))
            else { return event }
            if event.phase == .began { self.scroll.reset() }
            let rows = max(tv.getTerminal().rows, 1)
            let lines = self.scroll.lines(
                deltaY: event.scrollingDeltaY,
                precise: event.hasPreciseScrollingDeltas,
                lineHeight: tv.bounds.height / CGFloat(rows),
                reversed: UserDefaults.standard.bool(forKey: TerminalScroll.reverseKey))
            if lines > 0 {
                tv.scrollUp(lines: lines)
            } else if lines < 0 {
                tv.scrollDown(lines: -lines)
            }
            return nil
        }
    }

    /// Правый щелчок (или ⌃-щелчок) по терминалу — своё меню программы. Сам SwiftTerm меню
    /// не показывает, а мышью удобнее, чем держать в голове клавиши.
    private func installContextMenu(on tv: LocalProcessTerminalView) {
        guard contextMenuMonitor == nil else { return }
        contextMenuMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) {
            [weak self, weak tv] event in
            guard let self, let tv, let window = tv.window, event.window === window,
                  !tv.isHiddenOrHasHiddenAncestor,
                  event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                  tv.bounds.contains(tv.convert(event.locationInWindow, from: nil)),
                  let menu = self.makeContextMenu?()
            else { return event }
            window.makeFirstResponder(tv)
            self.onActivated?()
            ContextPopupMenuController.shared.show(menu, at: window.convertPoint(toScreen: event.locationInWindow))
            return nil
        }
    }

    /// Выделено ли что-нибудь в терминале — есть ли что копировать.
    var hasSelection: Bool { localTermView?.selectionActive ?? false }

    func copySelection() { localTermView?.copy(self) }

    func pasteClipboard() { localTermView?.paste(self) }

    // MARK: - Drag & Drop (file path insertion)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]),
              localTermView != nil else {
            return []
        }
        isDropTarget = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropTarget = false
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        guard let urls = sender.draggingPasteboard.readObjects(
                  forClasses: [NSURL.self],
                  options: [.urlReadingFileURLsOnly: true]
              ) as? [URL] else {
            return false
        }
        // Источника нет — тащили из другой программы (Finder).
        return insertDroppedPaths(urls, fromAnotherApp: sender.draggingSource == nil)
    }

    /// Пути брошенных файлов — в строку терминала, и клавиатура — ему же.
    ///
    /// Бросок в терминал — это начало команды: дальше печатают здесь. Раньше путь вставлялся,
    /// а фокус оставался в списке, откуда тащили, и первое же нажатие уходило не туда.
    /// Из другой программы бросок ещё и выводит окно вперёд — иначе печатать было бы в Finder.
    @discardableResult
    func insertDroppedPaths(_ urls: [URL], fromAnotherApp: Bool) -> Bool {
        guard let tv = localTermView, !urls.isEmpty else { return false }
        let escapedPaths = urls.map { Self.shellEscapePath($0.path) }
        tv.send(Array(escapedPaths.joined(separator: " ").utf8))
        guard let window else { return true }
        if fromAnotherApp {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else if !window.isKeyWindow {
            window.makeKey()
        }
        window.makeFirstResponder(tv)
        onActivated?()
        return true
    }

    private func updateDropHighlight() {
        if isDropTarget {
            if dropHighlightBorder == nil {
                let border = CALayer()
                border.borderColor = NSColor.controlAccentColor.cgColor
                border.borderWidth = 2
                border.cornerRadius = 4
                border.frame = bounds
                border.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
                layer?.addSublayer(border)
                dropHighlightBorder = border
            }
        } else {
            dropHighlightBorder?.removeFromSuperlayer()
            dropHighlightBorder = nil
        }
    }

    /// Escapes a file path for safe insertion into a shell command line.
    ///
    /// Путь уходит в оболочку нажатиями клавиш, а строка оболочки исполняет управляющие знаки
    /// даже внутри кавычек: ^U стирает начатое, ^M — это Enter. Имя файла может содержать
    /// любые байты, кроме «/» и NUL, — и брошенный файл с именем `a^Urm -rf ~^M` выполнил бы
    /// команду. Поэтому путь с управляющими знаками пишется как `$'…'` (zsh и bash), где
    /// каждый такой знак — `\xNN`, и ни один сырой управляющий байт в терминал не уходит.
    static func shellEscapePath(_ path: String) -> String {
        let safeChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-"))
        if path.unicodeScalars.allSatisfy({ safeChars.contains($0) }) {
            return path
        }
        guard path.unicodeScalars.contains(where: isControl) else {
            let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
            return "'\(escaped)'"
        }
        var out = "$'"
        for scalar in path.unicodeScalars {
            switch scalar {
            case "\\": out += "\\\\"
            case "'": out += "\\'"
            case _ where isControl(scalar):
                for byte in String(scalar).utf8 { out += String(format: "\\x%02x", byte) }
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "'"
    }

    /// Знаки, которые строка оболочки читает как клавиши: C0, DEL и C1.
    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
    }

    // MARK: - LocalProcessTerminalViewDelegate

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        // SwiftTerm handles resize internally
    }

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        // Could update window title if needed
    }

    nonisolated func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {
        if let dir = directory {
            Task { @MainActor in
                self.currentDirectory = dir
            }
        }
    }

    nonisolated func processTerminated(source: SwiftTerm.TerminalView, exitCode: Int32?) {
        Task { @MainActor in
            // В разделении часть просто закрывается — как вкладка в iTerm после `exit`.
            if let onProcessExit = self.onProcessExit {
                onProcessExit()
                return
            }
            let msg = "\r\n[Process exited with code \(exitCode ?? -1)]\r\n"
            self.localTermView?.feed(text: msg)
        }
    }
}

/// Подобрать оболочку, которую остановили сами.
///
/// SwiftTerm в `terminate()` перестаёт следить за процессом раньше, чем тот умирает, а
/// `waitpid` зовёт только оттуда — и каждый закрытый терминал оставлял процесс-зомби до
/// выхода из программы. Здесь процесс ждут в фоне и подбирают; не ушёл за 5 с после
/// SIGHUP/SIGTERM — получает SIGKILL (вкладку уже закрыли).
enum ShellReaper {
    static func reap(_ pid: pid_t, attempt: Int = 0) {
        guard pid > 0 else { return }
        var status: Int32 = 0
        let result = waitpid(pid, &status, WNOHANG)
        if result == pid || (result == -1 && errno == ECHILD) { return }
        if attempt == 20 {
            kill(-pid, SIGKILL)
            kill(pid, SIGKILL)
        }
        guard attempt < 40 else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
            reap(pid, attempt: attempt + 1)
        }
    }
}

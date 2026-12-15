import AppKit
import SwiftUI
import WebKit

/// NSView subclass that forces arrow cursor instead of text cursor.
private final class ArrowCursorView: NSView {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

/// Editor window powered by Monaco Editor (VS Code engine) via WKWebView.
/// Replaces NSTextView-based editor for full-featured code editing.
@MainActor
final class MonacoEditorWindow: NSWindowController, NSWindowDelegate {
    private let identifier: UUID
    /// Путь, с которым окно открыли, — заголовок, пока вкладок нет.
    private let initialPath: String
    private let onClose: (UUID) -> Void
    private let operations: FileOperationsService
    private(set) var monaco: MonacoEditorController!
    /// Вид текста — общая полоса редактора (EditorToolbar), одна на все вкладки окна.
    private let viewOptions = EditorViewOptions()
    private var statusLabel: NSTextField?
    private var isDirty = false
    private var bypassCloseValidation = false
    private var keyMonitor: Any?

    // Tab support — чей текст где лежит, ведёт EditorTabBook.
    private var surface: MonacoTextSurface!
    private(set) var book: EditorTabBook!
    private var tabs: [EditorTabBook.Tab] {
        get { book.tabs }
        set { book.tabs = newValue }
    }
    private var activeTabIndex: Int { book.activeIndex }
    private var currentPath: String { book.active?.path ?? initialPath }
    private var tabBar: NSView?
    /// Подложка под текстом и строкой состояния — цветом темы текста (EditorChrome).
    private var contentContainer: NSView?
    /// «Загрузка…» поверх листа — см. showLoading.
    private var loadingOverlay: NSView?
    private var loadingSpinner: NSProgressIndicator?

    /// Paths of unsaved (dirty) tabs backed by a real file on the given volume. Archive-sourced
    /// tabs live in a temp dir (not the volume), so they're excluded — the eject warning only
    /// cares about edits that would be orphaned when the volume disappears.
    func dirtyFileSystemPaths(onVolume volumeRoot: String) -> [String] {
        let prefix = volumeRoot.hasSuffix("/") ? volumeRoot : volumeRoot + "/"
        return tabs.compactMap { tab -> String? in
            guard tab.isDirty else { return nil }
            guard case .fileSystem = tab.source else { return nil }
            return (tab.path == volumeRoot || tab.path.hasPrefix(prefix)) ? tab.path : nil
        }
    }

    init(identifier: UUID, path: String, source: EditorDocumentSource,
         operations: FileOperationsService, onClose: @escaping (UUID) -> Void) {
        self.identifier = identifier
        self.initialPath = path
        self.operations = operations
        self.onClose = onClose

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        // ARC owns this window (a strong reference is kept) — without this flag
        // close() ALSO releases it and the second release crashes (SearchWindow bug).
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 500, height: 350)
        window.setFrameAutosaveName("MonacoEditorFrame")
        if !window.setFrameUsingName("MonacoEditorFrame") { window.center() }

        super.init(window: window)
        window.delegate = self

        // Monaco controller
        monaco = MonacoEditorController()
        viewOptions.editor = monaco
        surface = MonacoTextSurface(monaco: monaco)
        book = EditorTabBook(surface: surface, read: { path in
            await Task.detached(priority: .userInitiated) {
                Result { try Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe]) }
                    .map { MonacoEditorController.decodeText($0) }
            }.value
        })
        // Язык, выбранный на полосе, помнит вкладка: вернувшись к ней, человек видит его же.
        viewOptions.onLanguageChange = { [weak self] language in
            guard let self, self.activeTabIndex < self.tabs.count else { return }
            self.tabs[self.activeTabIndex].language = language
        }
        // Окно целиком — заголовок, вкладки, полосы, строка состояния — цветом темы текста.
        viewOptions.onThemeChange = { [weak self] _ in self?.applyChrome() }

        // Layout: tab bar (accessory) + webView + status bar
        let contentSize = window.contentLayoutRect.size
        let statusH: CGFloat = 22
        let container = NSView(frame: NSRect(origin: .zero, size: contentSize))
        container.wantsLayer = true
        contentContainer = container

        // Status bar
        let statusBar = NSTextField(labelWithString: L("editor.status.initial"))
        statusBar.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusBar.textColor = .secondaryLabelColor
        statusBar.frame = NSRect(x: 8, y: 2, width: contentSize.width - 16, height: statusH - 4)
        statusBar.autoresizingMask = [.width]
        self.statusLabel = statusBar
        container.addSubview(statusBar)

        // Полоса поиска над текстом — пока открыта; закрытая не занимает места.
        let findBar = NSHostingView(rootView: EditorFindBarHost(model: monaco.findModel).editorChrome(viewOptions)
            .focusEffectDisabled())
        findBar.sizingOptions = [.intrinsicContentSize]
        findBar.translatesAutoresizingMaskIntoConstraints = false
        // Ширину задаёт окно, а не длина подписей: узкое окно полосу прокручивает.
        findBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        container.addSubview(findBar)

        // WebView
        monaco.webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(monaco.webView)

        // «Загрузка…» — над листом, по центру; видна, пока редактор не показал файл.
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        let loadingLabel = NSTextField(labelWithString: L("editor.loading"))
        loadingLabel.textColor = .secondaryLabelColor
        let loading = NSStackView(views: [spinner, loadingLabel])
        loading.orientation = .horizontal
        loading.spacing = 8
        loading.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.centerXAnchor.constraint(equalTo: monaco.webView.centerXAnchor),
            loading.centerYAnchor.constraint(equalTo: monaco.webView.centerYAnchor),
        ])
        loadingOverlay = loading
        loadingSpinner = spinner
        monaco.onLoadingChanged = { [weak self] on in self?.showLoading(on) }
        showLoading(true)
        NSLayoutConstraint.activate([
            findBar.topAnchor.constraint(equalTo: container.topAnchor),
            findBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            monaco.webView.topAnchor.constraint(equalTo: findBar.bottomAnchor),
            monaco.webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            monaco.webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            monaco.webView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -statusH),
        ])

        window.contentView = container

        // Tab bar as accessory
        let tabBarView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 26))
        tabBarView.wantsLayer = true
        self.tabBar = tabBarView
        let tabAccessory = NSTitlebarAccessoryViewController()
        tabAccessory.layoutAttribute = .bottom
        tabAccessory.view = tabBarView
        window.addTitlebarAccessoryViewController(tabAccessory)

        // Toolbar as accessory (uses ArrowCursorView to fix cursor)
        let toolbarView = buildToolbar()
        toolbarView.addCursorRect(toolbarView.bounds, cursor: .arrow)
        // Wrap in ArrowCursorView
        let toolbarWrapper = ArrowCursorView(frame: toolbarView.frame)
        toolbarWrapper.addSubview(toolbarView)
        toolbarView.frame.origin = .zero
        let toolbarAccessory = NSTitlebarAccessoryViewController()
        toolbarAccessory.layoutAttribute = .bottom
        toolbarAccessory.view = toolbarWrapper
        window.addTitlebarAccessoryViewController(toolbarAccessory)

        // Callbacks
        monaco.onCursorChanged = { [weak self] line, col, total, selLen in
            guard let self else { return }
            var s = L("editor.status.position", line, col, total)
            if selLen > 0 { s += "  |  " + L("editor.status.selection", selLen) }
            self.cursorStatus = s
            self.refreshStatus()
        }

        monaco.onDirtyChanged = { [weak self] dirty in
            guard let self else { return }
            self.isDirty = dirty
            // Текст — в ту вкладку, чей он был в миг вопроса (EditorTabBook).
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.book.captureEditorText()
                self.updateTitle()
                self.renderTabBar()
            }
        }

        monaco.onReady = { [weak self] in
            guard let self else { return }
            // Файл первой вкладки уже читается (или положен и ждал готовности страницы).
            // Put keyboard focus into the editor so typing works right after F4, and the
            // window's Cmd+S key monitor receives events (it only fires while this window is key).
            self.window?.makeFirstResponder(self.monaco.webView)
            self.monaco.focusEditor()
        }

        surface.onBeginLoading = { [weak self] in self?.showLoading(true) }
        surface.onShow = { [weak self] language in
            guard let self else { return }
            self.viewOptions.language = language
            self.viewOptions.apply(to: self.monaco)
            self.resetStatus()
        }
        book.onChange = { [weak self] in
            self?.updateTitle()
            self?.renderTabBar()
        }
        book.onLoadFailed = { [weak self] error in
            guard let self else { return }
            // Причина — в лист; это не текст вкладки, и сохранить его нельзя (isReadOnly).
            self.monaco.setContent("// Error loading file: \(error.localizedDescription)", language: "plaintext")
            self.resetStatus()
        }

        // Create initial tab
        book.open(path: path, source: source, language: MonacoEditorController.detectLanguage(for: path))
        updateTitle()
        applyChrome()
    }

    /// Окно под тему текста: тёмная тема — тёмное окно со светлыми подписями, светлая — светлое.
    /// Заголовок и вкладки берут оформление окна, подложка под текстом — ровно цвет текста.
    private func applyChrome() {
        let chrome = EditorChrome.forTheme(viewOptions.monacoTheme)
        window?.appearance = chrome.appearance
        contentContainer?.layer?.backgroundColor = chrome.background.cgColor
        renderTabBar()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installKeyMonitor()
        DispatchQueue.main.async { [weak self] in self?.renderTabBar() }
    }

    // MARK: - File Loading

    /// Кодировка открытой вкладки — для строки состояния.
    private var activeEncodingName: String {
        (activeTabIndex < tabs.count ? tabs[activeTabIndex].encoding : .utf8).name
    }

    /// Место курсора в строке состояния — последнее, что сообщил редактор.
    private var cursorStatus = L("editor.status.initial")

    /// Строка состояния: место курсора и кодировка открытой вкладки.
    private func refreshStatus() {
        statusLabel?.stringValue = cursorStatus + "  |  " + activeEncodingName
    }

    /// В редактор положен другой текст: курсор в начале, кодировка — открытой вкладки. Редактор
    /// сообщает место курсора, только когда оно сменилось, поэтому строку ставим сами.
    private func resetStatus() {
        cursorStatus = L("editor.status.initial")
        refreshStatus()
    }

    /// «Загрузка…» поверх листа, пока редактор не показал файл.
    private func showLoading(_ on: Bool) {
        loadingOverlay?.isHidden = !on
        if on { loadingSpinner?.startAnimation(nil) } else { loadingSpinner?.stopAnimation(nil) }
    }

    // MARK: - Tabs

    func addTab(path: String, source: EditorDocumentSource) {
        book.open(path: path, source: source, language: MonacoEditorController.detectLanguage(for: path))
        window?.makeFirstResponder(monaco.webView)
        monaco.focusEditor()
    }

    /// Номер вкладки — на миг щелчка; дальше она узнаётся по пути.
    private func switchToTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        book.select(path: tabs[index].path)
        window?.makeFirstResponder(monaco.webView)
        monaco.focusEditor()
    }

    private func closeTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        let path = tabs[index].path
        book.perform { [weak self] _ in await self?.closeTab(path: path) }
    }

    /// Закрыть вкладку. Идёт в очереди действий над вкладками: пока спрашиваем «Сохранить?»,
    /// другие вкладки не переключаются под ногами.
    private func closeTab(path: String) async {
        // Текст открытой вкладки — в неё, какой бы ни закрывали: иначе правки открытой
        // пропали бы, когда на её место встанет соседняя.
        await book.captureEditorText()
        guard let index = book.index(of: path) else { return }
        if tabs[index].isDirty {
            let fileName = tabs[index].fileName
            let decision = await fcxlPresentModalAsync {
                DialogService.shared.showSaveChangesConfirmation(
                    title: L("editor.saveChanges.title"),
                    message: "«\(fileName)»: " + L("editor.saveChanges.message"))
            }
            switch decision {
            case .save:
                // Keep the tab open if the save failed — don't discard the edits.
                if !(await saveTab(path: path)) { return }
            case .cancel: return
            case .discard: break
            }
        }

        // TC-style: offer to write the edited file back into its archive before closing.
        guard let index = book.index(of: path), await updateArchiveOnClose(at: index) else { return }
        guard let index = book.index(of: path) else { return }
        cleanupArchiveTemp(for: tabs[index])
        book.remove(path: path)
        if tabs.isEmpty {
            bypassCloseValidation = true
            window?.performClose(nil)
        }
    }

    // MARK: - Tab Bar Rendering

    private static let tabBarHeight: CGFloat = 26

    private func renderTabBar() {
        guard let bar = tabBar else { return }
        bar.subviews.forEach { $0.removeFromSuperview() }
        let isDark = (window?.effectiveAppearance ?? NSApp.effectiveAppearance)
            .bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let h = Self.tabBarHeight
        bar.layer?.backgroundColor = (isDark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.9, alpha: 1)).cgColor

        var x: CGFloat = 4
        for (i, tab) in tabs.enumerated() {
            let isActive = i == activeTabIndex
            let title = tab.fileName + (tab.isDirty ? " \u{2022}" : "")

            // Tab button
            let btn = NSButton(frame: NSRect(x: x, y: 2, width: 10, height: h - 4))
            btn.focusRingType = .none
            btn.isBordered = false
            btn.title = title
            btn.font = .systemFont(ofSize: 11, weight: isActive ? .semibold : .regular)
            btn.contentTintColor = isActive ? .labelColor : .secondaryLabelColor
            btn.alignment = .left
            btn.sizeToFit()
            btn.frame.size.width += 28  // room for close button
            btn.frame.size.height = h - 4
            btn.tag = i
            btn.target = self
            btn.action = #selector(tabClicked(_:))
            if isActive {
                btn.wantsLayer = true
                btn.layer?.backgroundColor = (isDark ? NSColor(white: 0.28, alpha: 1) : NSColor(white: 0.8, alpha: 1)).cgColor
                btn.layer?.cornerRadius = 4
            }
            bar.addSubview(btn)

            // Close button (✕) on each tab
            let closeBtn = NSButton(frame: NSRect(x: x + btn.frame.width - 18, y: (h - 14) / 2, width: 14, height: 14))
            closeBtn.isBordered = false
            closeBtn.focusRingType = .none
            closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("tabs.close"))
            closeBtn.imageScaling = .scaleProportionallyDown
            closeBtn.contentTintColor = isDark ? NSColor(white: 0.5, alpha: 1) : NSColor(white: 0.4, alpha: 1)
            closeBtn.tag = i
            closeBtn.target = self
            closeBtn.action = #selector(closeTabClicked(_:))
            closeBtn.toolTip = L("tabs.close")
            bar.addSubview(closeBtn)
            x += btn.frame.width + 2
        }
    }

    @objc private func tabClicked(_ sender: NSButton) { switchToTab(sender.tag) }
    @objc private func closeTabClicked(_ sender: NSButton) { closeTab(sender.tag) }

    // MARK: - Print

    /// Печать (⌥⌘P и кнопка полосы): текст открытой вкладки как есть — с несохранёнными правками.
    @objc func menuPrint(_ sender: Any?) { printCurrent() }

    private func printCurrent() {
        let title = (currentPath as NSString).lastPathComponent
        Task { @MainActor [weak self] in
            guard let self else { return }
            PrintService.print(text: await monaco.getContentAsync(), title: title, window: window)
        }
    }

    // MARK: - Toolbar

    /// Полоса над текстом — общая с панелью напротив (EditorToolbar): слова, а не значки.
    private func buildToolbar() -> NSView {
        let host = NSHostingView(rootView: EditorToolbar(
            options: viewOptions,
            onFind: { [weak self] in self?.monaco.showFind() },
            onReplace: { [weak self] in self?.monaco.showReplace() },
            onPrint: { [weak self] in self?.printCurrent() })
            .editorChrome(viewOptions)
            .focusEffectDisabled())
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 30)
        host.autoresizingMask = [.width]
        return host
    }

    // MARK: - Save

    /// Сохранить вкладку — её собственный текст по её пути и в её кодировке, открыта она
    /// или нет. `false` — файл не тронут.
    @discardableResult
    func saveTab(path: String) async -> Bool {
        guard let index = book.index(of: path) else { return false }

        // A file that can't be written back byte for byte is shown as it reads — never save over it.
        if tabs[index].isReadOnly {
            DialogService.shared.showWarning(
                title: L("editor.error.saveTitle"),
                message: L("editor.error.readOnly"))
            return false
        }

        let text: String
        switch await book.textForSaving(path: path) {
        case .text(let current): text = current
        case .notLoaded:
            // Файл ещё читается — в нём ничего не правили, писать нечего.
            return false
        case .editorSilent:
            DialogService.shared.showError(title: L("editor.error.saveTitle"),
                                           message: L("editor.error.noText"))
            return false
        }
        guard let index = book.index(of: path) else { return false }
        do {
            // For an archive file, `path` is the extracted temp copy — Cmd+S writes there
            // (TC-style), and the archive itself is updated on close via updateArchiveOnClose.
            try TextFileCodec.write(text, to: path, as: tabs[index].encoding)
            if case .archive = tabs[index].source { tabs[index].archiveNeedsUpdate = true }
            if book.editorHolds == path {
                monaco.markSaved()
                isDirty = false
            }
            book.markSaved(path: path, text: text)
            return true
        } catch {
            DialogService.shared.showError(title: L("editor.error.saveTitle"), message: error.localizedDescription)
            return false
        }
    }

    /// TC-style archive write-back: before an archive-sourced tab closes, offer to pack the
    /// edited temp file back into the archive. Returns false only if the user cancels (the
    /// tab must stay open). One prompt, on close — never on every Cmd+S.
    private func updateArchiveOnClose(at index: Int) async -> Bool {
        guard index >= 0, index < tabs.count else { return true }
        guard case let .archive(archivePath, entryPath, _) = tabs[index].source,
              tabs[index].archiveNeedsUpdate else { return true }

        let fileName = tabs[index].fileName
        let decision = await fcxlPresentModalAsync {
            DialogService.shared.showSaveChangesConfirmation(
                title: L("editor.archiveUpdate.title"),
                message: "«\(fileName)»: " + L("editor.archiveUpdate.message"))
        }
        switch decision {
        case .cancel:
            return false
        case .discard:
            return true                       // leave the archive untouched, close the tab
        case .save:
            do {
                try await operations.updateArchiveEntry(
                    editedFilePath: tabs[index].path,
                    archivePath: archivePath,
                    entryPath: entryPath)
                if index < tabs.count { tabs[index].archiveNeedsUpdate = false }
                return true
            } catch {
                let ns = error as NSError
                // User cancelled the pack/rebuild progress — keep the tab open.
                if ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError { return false }
                DialogService.shared.showError(
                    title: L("editor.error.saveTitle"),
                    message: error.localizedDescription)
                return false                  // keep the tab open so the edits aren't lost
            }
        }
    }

    /// Remove the extracted temp directory of an archive-sourced tab once it's fully closed.
    private func cleanupArchiveTemp(for tab: EditorTabBook.Tab) {
        if case let .archive(_, _, temporaryRoot) = tab.source {
            FileOperationsService.cleanupTemporaryDirectory(temporaryRoot)
        }
    }

    @discardableResult
    private func saveFile() async -> Bool {
        guard let path = book.active?.path else { return false }
        return await saveTab(path: path)
    }

    // MARK: - Title

    private func updateTitle() {
        let fileName = (currentPath as NSString).lastPathComponent
        window?.title = "\(fileName) — \(currentPath)\(isDirty ? L("editor.title.dirtySuffix") : "")"
    }

    // MARK: - Key Monitor

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let window = self.window, window.isKeyWindow else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let kc = event.keyCode

            // Esc: открыт поиск — закрывается он, а не всё окно.
            if kc == 53 {                                                       // Esc
                if !EditorFindModel.closeVisible(in: window) { self.requestClose() }
                return nil
            }

            if mods == [.command] {
                switch kc {
                case 13: self.closeTab(self.activeTabIndex); return nil         // Cmd+W
                case 1: Task { @MainActor in await self.saveFile() }; return nil  // Cmd+S
                case 3: self.monaco.showFind(); return nil                     // Cmd+F
                case 15: self.monaco.showReplace(); return nil                 // Cmd+R
                case 37: self.promptGoToLine(); return nil                      // Cmd+L
                default: break
                }
            }

            if mods == [.command, .shift] {
                switch kc {
                case 46: self.toggleMonacoMinimap(); return nil                 // Cmd+Shift+M
                case 13: self.toggleMonacoWordWrap(); return nil                // Cmd+Shift+W
                case 34: self.toggleMonacoWhitespace(); return nil             // Cmd+Shift+I
                default: break
                }
            }

            return event
        }
    }

    // MARK: - Actions

    private func requestClose() {
        Task { @MainActor in await closeAsking() }
    }

    /// В окне есть что терять. Свой флаг — на тот миг, когда редактор уже сказал о правке, а
    /// её текст ещё не дошёл до вкладки.
    var hasUnsaved: Bool { isDirty || book.hasUnsaved }

    /// Закрыть окно, спросив про несохранённое, — путь красной кнопки и Esc; им же окно
    /// закрывают перед выходом из программы (UnsavedOnQuit). false — окно осталось.
    @discardableResult
    func closeAsking() async -> Bool {
        guard await canClose() else { return false }
        bypassCloseValidation = true
        window?.performClose(nil)
        return true
    }

    private func canClose() async -> Bool {
        // Текст открытой вкладки — в неё (EditorTabBook знает, чей он).
        await book.captureEditorText()

        // Check each tab: first the unsaved buffer, then the archive write-back.
        for path in tabs.map(\.path) {
            guard let i = book.index(of: path) else { continue }
            if tabs[i].isDirty {
                let fileName = tabs[i].fileName
                let decision = await fcxlPresentModalAsync {
                    DialogService.shared.askToSaveChanges(fileName: fileName)
                }
                switch decision {
                case .save:
                    // Save the tab by index directly — no switchToTab (which defers by 0.05s
                    // and would race saveFile into writing the wrong tab's content).
                    if !(await saveTab(path: path)) { return false }
                case .cancel: return false
                case .discard: break
                }
            }
            // Archive write-back is independent of buffer dirtiness: the temp file may already
            // differ from the archive from an earlier Cmd+S.
            guard let i = book.index(of: path) else { continue }
            if !(await updateArchiveOnClose(at: i)) { return false }
        }
        return true
    }

    private func promptGoToLine() {
        // Unified input dialog (FCXLMessageDialog); enter via a runloop callout so its
        // buttons work even when invoked from a parked (SwiftUI/key-handler) context.
        fcxlPresentModal {
            guard let value = DialogService.shared.showTextInput(
                title: L("editor.goToLine"),
                message: L("editor.lineNumber"),
                defaultValue: "",
                confirmButtonTitle: "OK",
                cancelButtonTitle: L("common.cancel")
            ), let num = Int(value.trimmingCharacters(in: .whitespaces)), num > 0 else { return }
            self.monaco.goToLine(num)
        }
    }

    // Клавиши окна меняют тот же выбор, что и полоса: она показывает, что в тексте на самом деле.
    private func toggleMonacoMinimap() {
        viewOptions.minimap.toggle()
    }

    private func toggleMonacoWordWrap() {
        viewOptions.wordWrap.toggle()
    }

    private func toggleMonacoWhitespace() {
        viewOptions.whitespace = (viewOptions.whitespace + 1) % EditorViewOptions.whitespaceModes.count
    }

    // MARK: - Window Delegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if bypassCloseValidation { return true }
        // Can't call async from sync delegate — defer to Task
        Task { @MainActor in await closeAsking() }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        // Drop every extracted archive temp dir (write-back already happened in canClose).
        for tab in tabs { cleanupArchiveTemp(for: tab) }
        onClose(identifier)
    }
}

/// Monaco как EditorTextSurface: текст — из страницы, «Загрузка…» и язык — окну.
@MainActor
private final class MonacoTextSurface: EditorTextSurface {
    private unowned let monaco: MonacoEditorController
    var onBeginLoading: (() -> Void)?
    var onShow: ((String) -> Void)?

    init(monaco: MonacoEditorController) { self.monaco = monaco }

    func currentText() async -> String? { await monaco.currentText() }

    func show(_ text: String, language: String) {
        monaco.setContent(text, language: language)
        onShow?(language)
    }

    func beginLoading() { onBeginLoading?() }
}

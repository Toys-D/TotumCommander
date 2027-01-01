import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import TotumComXLApp

/// Выход из программы при несохранённом тексте в редакторе: сначала вопрос «Сохранить /
/// Не сохранять / Отмена», потом выход. Сам выход подменён: проверка не должна завершать себя.
@MainActor
final class UnsavedOnQuitTests: XCTestCase {

    /// Редактор-заглушка: помнит, сколько раз его спросили, и отвечает, как велено.
    private final class FakeEditor {
        var unsaved: Bool
        let agrees: Bool
        var asked = 0

        init(unsaved: Bool, agrees: Bool = true) {
            self.unsaved = unsaved
            self.agrees = agrees
        }

        var editor: UnsavedOnQuit.Editor {
            UnsavedOnQuit.Editor(hasUnsaved: { self.unsaved }, close: {
                self.asked += 1
                if self.agrees { self.unsaved = false }
                return self.agrees
            })
        }
    }

    private var quits = 0
    private var cancels = 0
    /// Что ответил вопрос о выходе, когда выход позвали во второй раз — уже после ответов.
    private var replyDuringQuit: NSApplication.TerminateReply?

    override func setUp() {
        super.setUp()
        quits = 0
        cancels = 0
        replyDuringQuit = nil
        UnsavedOnQuit.terminate = { [weak self] in
            self?.quits += 1
            // Настоящий выход спрашивает делегата ещё раз — на этот раз он должен пройти.
            self?.replyDuringQuit = UnsavedOnQuit.shouldTerminate()
        }
        UnsavedOnQuit.cancelled = { [weak self] in self?.cancels += 1 }
    }

    override func tearDown() {
        UnsavedOnQuit.editors = UnsavedOnQuit.openEditors
        UnsavedOnQuit.terminate = { NSApp.terminate(nil) }
        UnsavedOnQuit.cancelled = UnsavedOnQuit.whenCancelled
        super.tearDown()
    }

    func test_несохранённогоНет_выходСразу() {
        let clean = FakeEditor(unsaved: false)
        UnsavedOnQuit.editors = { [clean.editor] }
        XCTAssertEqual(UnsavedOnQuit.shouldTerminate(), .terminateNow)
        XCTAssertNil(UnsavedOnQuit.asking)
        XCTAssertEqual(clean.asked, 0)
    }

    func test_естьНесохранённое_сначалаВопросПотомВыход() async {
        let clean = FakeEditor(unsaved: false), dirty = FakeEditor(unsaved: true)
        UnsavedOnQuit.editors = { [clean.editor, dirty.editor] }

        XCTAssertEqual(UnsavedOnQuit.shouldTerminate(), .terminateCancel, "до ответа программа не выходит")
        XCTAssertEqual(quits, 0)
        await UnsavedOnQuit.asking?.value

        XCTAssertEqual(dirty.asked, 1)
        XCTAssertEqual(clean.asked, 0, "редактор без правок не трогают")
        XCTAssertEqual(quits, 1, "ответили — выходим")
        XCTAssertEqual(replyDuringQuit, .terminateNow, "второй раз не спрашивают")
        XCTAssertEqual(cancels, 0)
    }

    func test_отмена_выходНеСостоялся() async {
        let first = FakeEditor(unsaved: true, agrees: false), second = FakeEditor(unsaved: true)
        UnsavedOnQuit.editors = { [first.editor, second.editor] }

        XCTAssertEqual(UnsavedOnQuit.shouldTerminate(), .terminateCancel)
        await UnsavedOnQuit.asking?.value

        XCTAssertEqual(first.asked, 1)
        XCTAssertEqual(second.asked, 0, "после «Отмены» остальных не спрашивают")
        XCTAssertEqual(quits, 0)
        XCTAssertEqual(cancels, 1)
        XCTAssertNil(UnsavedOnQuit.asking)

        // Следующий выход спрашивает заново: отмена ничего не запомнила.
        XCTAssertEqual(UnsavedOnQuit.shouldTerminate(), .terminateCancel)
        await UnsavedOnQuit.asking?.value
        XCTAssertEqual(first.asked, 2)
        XCTAssertEqual(quits, 0)
    }

    /// Сама программа: AppKit спрашивает о выходе её делегата — и тот идёт к редакторам.
    func test_делегатПрограммыСпрашиваетРедакторы() async {
        let dirty = FakeEditor(unsaved: true, agrees: false)
        UnsavedOnQuit.editors = { [dirty.editor] }
        let delegate: NSApplicationDelegate = AppDelegate()

        XCTAssertEqual(delegate.applicationShouldTerminate?(NSApplication.shared), .terminateCancel)
        await UnsavedOnQuit.asking?.value
        XCTAssertEqual(dirty.asked, 1)
        XCTAssertEqual(quits, 0)
    }

    /// ⌘Q второй раз, пока вопрос на экране (или текст ещё пишется): второго вопроса нет.
    func test_покаСпрашивают_второйВыходНеСпрашиваетЗаново() async {
        var asked = 0
        var release: CheckedContinuation<Void, Never>?
        UnsavedOnQuit.editors = { [UnsavedOnQuit.Editor(hasUnsaved: { true }, close: {
            asked += 1
            await withCheckedContinuation { release = $0 }
            return true
        })] }

        XCTAssertEqual(UnsavedOnQuit.shouldTerminate(), .terminateCancel)
        for _ in 0..<50 where release == nil { await Task.yield() }
        XCTAssertNotNil(release, "вопрос задан и ждёт ответа")

        XCTAssertEqual(UnsavedOnQuit.shouldTerminate(), .terminateCancel)
        XCTAssertEqual(quits, 0)
        let asking = UnsavedOnQuit.asking
        release?.resume()
        await asking?.value

        XCTAssertEqual(asked, 1)
        XCTAssertEqual(quits, 1)
    }

    /// Смена языка перезапускает программу: помощник ждёт её выхода и открывает заново. Выход
    /// отменили — помощник ждать не должен, иначе программа «вернулась» бы после обычного
    /// выхода когда-нибудь потом.
    func test_выходОтменён_перезапускНеЖдётДальше() throws {
        addTeardownBlock { await MainActor.run { AppLanguage.relauncher?.terminate() } }
        XCTAssertTrue(AppLanguage.relaunchApp(terminate: {}))
        let helper = try XCTUnwrap(AppLanguage.relauncher)
        XCTAssertTrue(helper.isRunning, "помощник ждёт выхода программы")

        AppLanguage.cancelRelaunch()
        let deadline = Date().addingTimeInterval(3)
        while helper.isRunning, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertFalse(helper.isRunning)
        XCTAssertNil(AppLanguage.relauncher)
    }

    /// Программа выдвижной панели выходит, когда панель выключают. Выход отменили — панель
    /// остаётся, а значит остаётся и включённой: иначе её выключило бы первое же изменение
    /// настроек. У самого Totum такого выключателя нет.
    func test_выходПанелиОтменён_панельОстаётсяВключённой() throws {
        let name = "test.unsaved-quit.\(UUID().uuidString)"
        let shared = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { shared.removePersistentDomain(forName: name) }

        shared.set(false, forKey: DrawerSettings.enabledKey)
        DrawerProgram.quitCancelled(isDrawer: true, shared: shared)
        XCTAssertTrue(shared.bool(forKey: DrawerSettings.enabledKey))

        shared.set(false, forKey: DrawerSettings.enabledKey)
        DrawerProgram.quitCancelled(isDrawer: false, shared: shared)
        XCTAssertFalse(shared.bool(forKey: DrawerSettings.enabledKey), "Totum чужой выключатель не трогает")
    }
}

/// Встроенная правка перед выходом: её закрывают её же путём — с тем же вопросом, что и
/// руками, — и узнают ответ. Окошко выдвижной панели при этом спрятано вместе с панелью:
/// так несохранённый текст потерять проще всего.
///
/// Вопрос настоящий, отвечает на него щелчок по настоящей кнопке.
@MainActor
final class EmbeddedEditorOnQuitTests: XCTestCase {

    private var split: MainSplitViewController!
    private var window: NSWindow!
    private var models: [PanelViewModel] = []
    private var folder = ""
    private var note = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        MouseLikeAPerson.setAccessibility(true)
        folder = NSTemporaryDirectory() + "выход-с-правкой-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        note = folder + "/заметка.rtf"
        try write("черновик")
        func vm(_ side: String) -> PanelViewModel {
            PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                           pathDefaultsKey: "test.quit.\(side).\(UUID().uuidString)",
                           viewModeDefaultsKey: "test.quit.\(side).mode.\(UUID().uuidString)",
                           showHiddenFiles: false)
        }
        models = [vm("left"), vm("right")]
        split = MainSplitViewController(
            leftPanel: models[0], rightPanel: models[1],
            leftTabs: PanelTabsViewModel(panelKey: "test.quit.l.\(UUID().uuidString)", initialPath: folder),
            rightTabs: PanelTabsViewModel(panelKey: "test.quit.r.\(UUID().uuidString)", initialPath: folder))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = split
        split.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 600, height: 500))
        // Как у выдвижной панели: одна панель, правка — окошком рядом.
        split.setLayout(singlePanel: true, tunnel: .trailing)
        split.viewerPopupFrame = { NSRect(x: 700, y: 100, width: 420, height: 360) }
        settle()
        window.orderFront(nil)
    }

    override func tearDown() {
        if NSApp.modalWindow != nil { NSApp.abortModal() }
        split.closeEmbeddedEditor()
        for model in models { model.stopWatching() }
        window.contentViewController = nil
        window.close()
        try? FileManager.default.removeItem(atPath: folder)
        MouseLikeAPerson.setAccessibility(false)
        super.tearDown()
    }

    func test_правкаБезИзменений_закрываетсяБезВопроса() throws {
        split.showEmbeddedRTFEditor(filePath: note)
        settle()
        XCTAssertFalse(split.embeddedEditorHasUnsaved, "только открыли — терять нечего")
        split.setSlotPopupShown(false)

        let outcome = closeAsking(answer: L("button.cancel"))
        XCTAssertFalse(outcome.asked, "спрашивать не о чем")
        XCTAssertEqual(outcome.closed, true)
        XCTAssertFalse(split.isEditorEmbedded)
    }

    func test_спрятаннаяПравкаСНесохранённым_отменаОставляетЕё() throws {
        try openTypeAndHide()
        XCTAssertTrue(split.embeddedEditorHasUnsaved)

        let outcome = closeAsking(answer: L("button.cancel"))
        XCTAssertTrue(outcome.asked, "про несохранённое спросили")
        XCTAssertEqual(outcome.closed, false, "«Отмена» — правка не закрылась")
        XCTAssertTrue(split.isEditorEmbedded, "правка осталась")
        XCTAssertTrue(split.embeddedEditorHasUnsaved, "и текст в ней")
        XCTAssertEqual(try savedText(), "черновик", "в файл ничего не ушло")
    }

    func test_спрятаннаяПравкаСНесохранённым_сохранитьПишетФайл() throws {
        try openTypeAndHide()

        let outcome = closeAsking(answer: L("button.save"))
        XCTAssertTrue(outcome.asked)
        XCTAssertEqual(outcome.closed, true)
        XCTAssertFalse(split.isEditorEmbedded)
        XCTAssertEqual(try savedText(), "правка черновик")
    }

    func test_спрятаннаяПравкаСНесохранённым_неСохранятьЗакрываетБезЗаписи() throws {
        try openTypeAndHide()

        let outcome = closeAsking(answer: L("button.discard"))
        XCTAssertTrue(outcome.asked)
        XCTAssertEqual(outcome.closed, true)
        XCTAssertFalse(split.isEditorEmbedded)
        XCTAssertFalse(split.embeddedEditorHasUnsaved)
        XCTAssertEqual(try savedText(), "черновик")
    }

    // MARK: - Другой файл на место правки (⇧F4, «Править» в поиске)

    func test_другойФайлНаМестоПравки_сначалаВопрос_отменаОставляетПрежнюю() throws {
        try openTypeAndHide()
        let other = folder + "/другая.rtf"
        try FileManager.default.copyItem(atPath: note, toPath: other)

        var ticks = 0
        let asked = answering(L("button.cancel"), until: { ticks += 1; return ticks > 30 && NSApp.modalWindow == nil }) {
            split.showEmbeddedRTFEditor(filePath: other)
        }

        XCTAssertTrue(asked, "про несохранённое спросили")
        XCTAssertTrue(split.embeddedEditorHasUnsaved, "прежняя правка на месте")
        XCTAssertEqual(shownText(), "правка черновик")

        // «Отмена» отменяет и само открытие: закрыли правку позже — другой файл сам не выскочит.
        XCTAssertEqual(closeAsking(answer: L("button.discard")).closed, true)
        XCTAssertFalse(split.isEditorEmbedded)
    }

    func test_другойФайлНаМестоПравки_послеОтветаОткрывается() throws {
        try openTypeAndHide()
        let other = folder + "/другая.rtf"
        try write("другой текст")
        try FileManager.default.moveItem(atPath: note, toPath: other)
        try write("черновик")

        let asked = answering(L("button.save"), until: { shownText() == "другой текст" }) {
            split.showEmbeddedRTFEditor(filePath: other)
        }

        XCTAssertTrue(asked)
        XCTAssertEqual(shownText(), "другой текст")
        XCTAssertEqual(try savedText(), "правка черновик", "прежняя правка сохранена")
    }

    private func shownText() -> String? {
        view(NSTextView.self, in: split.slotPopupWindow?.contentView)?.string
    }

    /// В вопросе названо, о каком файле речь: панель спрятана, и правки человек не видит.
    func test_вВопросеИмяФайла() throws {
        try openTypeAndHide()
        var message = false
        let outcome = closeAsking(answer: L("button.cancel")) { modal in
            // Текст вопроса — не кнопка: читалке экрана он отдаётся значением, а не надписью.
            let value = Selector(("accessibilityValue"))
            message = message || !MouseLikeAPerson.frames(in: modal) { node in
                let shown = (node as? NSObject).flatMap { $0.responds(to: value) ? $0.perform(value) : nil }
                let texts = [node.accessibilityLabel?() ?? nil, node.accessibilityTitle?() ?? nil,
                             shown?.takeUnretainedValue() as? String]
                return texts.contains { $0?.hasPrefix("«заметка.rtf»") == true }
            }.isEmpty
        }
        XCTAssertTrue(outcome.asked)
        XCTAssertTrue(message, "в вопросе нет имени файла")
    }

    /// То же с настоящим Monaco: текст для сохранения отдаёт страница редактора, а окошко с
    /// ней в этот миг спрятано вместе с панелью.
    func test_спрятаннаяПравкаMonaco_сохранитьПишетФайл() throws {
        let path = folder + "/заметка.txt"
        try "черновик".write(toFile: path, atomically: true, encoding: .utf8)
        split.showEmbeddedEditor(filePath: path)
        settle()
        let popup = try XCTUnwrap(split.slotPopupWindow)
        let web = try XCTUnwrap(view(WKWebView.self, in: popup.contentView), "в окошке нет редактора")
        try wait("редактор показал файл") { js("editor.getValue()", in: web) as? String == "черновик" }
        XCTAssertFalse(split.embeddedEditorHasUnsaved, "только открыли — терять нечего")

        _ = js("editor.setValue('черновик с правкой'); 1", in: web)
        try wait("правка замечена") { split.embeddedEditorHasUnsaved }
        split.setSlotPopupShown(false)
        XCTAssertFalse(popup.isVisible)

        let outcome = closeAsking(answer: L("button.save"))
        XCTAssertTrue(outcome.asked, "про несохранённое спросили")
        XCTAssertEqual(outcome.closed, true)
        XCTAssertFalse(split.isEditorEmbedded)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "черновик с правкой")
    }

    // MARK: - Помощники

    private func wait(_ what: String, timeout: TimeInterval = 20, until condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTFail("не дождались: \(what)")
        throw XCTSkip("дальше проверять нечего")
    }

    /// Выполнить в странице редактора и дождаться ответа.
    private func js(_ script: String, in web: WKWebView) -> Any? {
        var result: Any?
        var done = false
        web.evaluateJavaScript(script) { value, _ in
            result = value
            done = true
        }
        let deadline = Date().addingTimeInterval(5)
        while !done, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return result
    }

    private func settle(_ seconds: TimeInterval = 0.05) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func write(_ string: String) throws {
        let text = NSAttributedString(string: string)
        let data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try data.write(to: URL(fileURLWithPath: note))
    }

    private func savedText() throws -> String {
        try NSAttributedString(url: URL(fileURLWithPath: note),
                               options: [.documentType: NSAttributedString.DocumentType.rtf],
                               documentAttributes: nil).string
    }

    private func view<V: NSView>(_ kind: V.Type, in view: NSView?) -> V? {
        guard let view else { return nil }
        if let found = view as? V { return found }
        for sub in view.subviews {
            if let found = self.view(kind, in: sub) { return found }
        }
        return nil
    }

    /// Открыть правку окошком, напечатать в ней и спрятать окошко — как прячется панель.
    private func openTypeAndHide() throws {
        split.showEmbeddedRTFEditor(filePath: note)
        settle()
        let popup = try XCTUnwrap(split.slotPopupWindow)
        let text = try XCTUnwrap(view(NSTextView.self, in: popup.contentView), "в окошке нет текста")
        text.insertText("правка ", replacementRange: NSRange(location: 0, length: 0))
        settle()
        split.setSlotPopupShown(false)
        XCTAssertFalse(popup.isVisible)
    }

    /// Закрыть правку с вопросом и ответить на него кнопкой `answer`. `asked` — вопрос был.
    private func closeAsking(answer: String, look: @escaping (NSWindow) -> Void = { _ in })
        -> (asked: Bool, closed: Bool?) {
        var closed: Bool?
        let split = split!
        let asked = answering(answer, look: look, until: { closed != nil }) {
            Task { @MainActor in closed = await split.closeEmbeddedEditorAsking() }
        }
        return (asked, closed)
    }

    /// Сделать `action` и нажать `answer` в вопросе, если он появится. true — вопрос был.
    private func answering(_ answer: String, look: @escaping (NSWindow) -> Void = { _ in },
                           until done: () -> Bool, _ action: () -> Void) -> Bool {
        var asked = false, pressed = false
        // Часы на общих режимах идут и внутри модального окна — ими и нажимаем.
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let modal = NSApp.modalWindow else { return }
                asked = true
                look(modal)
                if !pressed { pressed = MouseLikeAPerson.press(answer, in: modal) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }

        action()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !done() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        if NSApp.modalWindow != nil { NSApp.abortModal() }
        settle(0.3)   // окно вопроса уходит с анимацией
        return asked
    }
}

/// Окно редактора перед выходом — с настоящим Monaco и настоящим вопросом: «Отмена»
/// оставляет окно и текст, «Сохранить» пишет файл и закрывает окно.
@MainActor
final class EditorWindowOnQuitTests: XCTestCase {

    private var folder = ""

    override func setUp() async throws {
        MouseLikeAPerson.setAccessibility(true)
        folder = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-quit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if NSApp.modalWindow != nil { NSApp.abortModal() }
        try? FileManager.default.removeItem(atPath: folder)
        MouseLikeAPerson.setAccessibility(false)
    }

    private func wait(_ what: String, timeout: TimeInterval = 20,
                      until condition: @MainActor () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("не дождались: \(what)")
        throw XCTSkip("дальше проверять нечего")
    }

    /// Отвечает на вопрос кнопкой: часы на общих режимах идут и внутри модального окна.
    private final class Answer {
        private(set) var asked = false
        private var pressed = false
        private var timer: Timer?

        init(_ button: String) {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let modal = NSApp.modalWindow else { return }
                    self.asked = true
                    if !self.pressed { self.pressed = MouseLikeAPerson.press(button, in: modal) }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        func stop() { timer?.invalidate() }
    }

    func test_окноСНесохранённым_отменаОставляет_сохранитьПишетИЗакрывает() async throws {
        let path = (folder as NSString).appendingPathComponent("a.txt")
        try "A".write(toFile: path, atomically: true, encoding: .utf8)
        var closedWindows = 0
        let window = MonacoEditorWindow(identifier: UUID(), path: path, source: .fileSystem,
                                        operations: FileOperationsService(bridgeService: CoreBridgeService()),
                                        onClose: { _ in closedWindows += 1 })
        window.showWindow(nil)
        defer { window.window?.orderOut(nil) }
        try await wait("редактор показал a.txt") {
            let text = await window.monaco.currentText()
            return window.book.editorHolds == path && text == "A"
        }
        XCTAssertFalse(window.hasUnsaved, "только открыли — терять нечего")

        _ = try await window.monaco.webView.evaluateJavaScript("editor.setValue('A с правкой'); 1")
        try await wait("окно знает о правке") { window.hasUnsaved }

        let cancel = Answer(L("button.cancel"))
        let closedOnCancel = await window.closeAsking()
        cancel.stop()
        XCTAssertTrue(cancel.asked, "про несохранённое спросили")
        XCTAssertFalse(closedOnCancel)
        XCTAssertEqual(closedWindows, 0, "окно осталось")
        XCTAssertTrue(window.hasUnsaved, "и текст в нём")
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "A")
        try await Task.sleep(nanoseconds: 400_000_000)   // окно вопроса уходит с анимацией

        let save = Answer(L("button.save"))
        let closedOnSave = await window.closeAsking()
        save.stop()
        XCTAssertTrue(save.asked)
        XCTAssertTrue(closedOnSave)
        XCTAssertEqual(closedWindows, 1, "окно закрылось")
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "A с правкой")
    }
}

/// Встроенный редактор RTF пишет обратно только то, что понимает система. Чего она не понимает,
/// пропасть из документа не должно.
@MainActor
final class RTFEditorSafetyTests: XCTestCase {

    private var path = ""

    override func setUp() {
        super.setUp()
        path = NSTemporaryDirectory() + "договор-\(UUID().uuidString).rtf"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: path)
        super.tearDown()
    }

    private func open(_ body: String) throws -> (RTFEditorState, NSTextView) {
        let text = #"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}{\info{\title Lease}}\paperw11906\paperh16838\margl1701\margr850"#
            + body + "}"
        try text.write(toFile: path, atomically: true, encoding: .ascii)
        let state = RTFEditorState(), view = NSTextView()
        state.load(path, into: view)
        return (state, view)
    }

    private func saved() throws -> String { try String(contentsOfFile: path, encoding: .utf8) }

    /// Строка «Только чтение» не растит окно, а читается и в светлой теме, и в тёмной: подложка у
    /// панели своя, окно под ней бывает любого цвета.
    func test_строкаТолькоЧтение_неРаститОкноИЧитается() throws {
        _ = try open(#"{\header\pard HEAD\par}\pard\f0\fs24 Hello"#)
        for (name, isLight) in [(NSAppearance.Name.aqua, true), (.darkAqua, false)] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: name)
            window.backgroundColor = isLight ? .black : .white
            let host = NSHostingView(rootView: RTFEditorPanel(filePath: path, onClose: {}))
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            window.contentView = root
            host.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: root.leadingAnchor), host.topAnchor.constraint(equalTo: root.topAnchor),
                host.trailingAnchor.constraint(equalTo: root.trailingAnchor), host.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
            window.orderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            XCTAssertEqual(root.frame.height, 300, accuracy: 1, "\(name.rawValue): окно выросло")

            let picture = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: picture)
            let scale = CGFloat(picture.pixelsWide) / root.bounds.width
            // Левый край: заголовок и строка «Только чтение» под ним.
            for y in [4.0, 34.0] {
                let color = try XCTUnwrap(picture.colorAt(x: Int(3 * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
                XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.01, "\(name.rawValue), \(y): подложка прозрачна")
                XCTAssertEqual(color.brightnessComponent > 0.5, isLight, "\(name.rawValue), \(y): \(color)")
            }
            // Лист — бумага: цвета букв взяты из файла, и чёрный обязан читаться в любой теме.
            let sheet = try XCTUnwrap(picture.colorAt(x: Int(200 * scale), y: Int(220 * scale))?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(sheet.brightnessComponent, 0.9, "\(name.rawValue): лист тёмный, а буквы чёрные")
            window.close()
        }
    }

    func test_поляИРазмерЛистаПереживаютСохранение() throws {
        let (state, view) = try open(#"\pard\f0\fs24 Hello {\b bold}"#)
        XCTAssertFalse(state.isReadOnly)
        view.insertText("X", replacementRange: NSRange(location: 0, length: 0))

        XCTAssertTrue(state.save(to: path))

        for mark in [#"\margl1701"#, #"\margr850"#, #"\paperw11906"#, "Lease", "XHello"] {
            XCTAssertTrue(try saved().contains(mark), "пропало: \(mark)")
        }
    }

    func test_документСТемЧтоРедакторНеСохранит_толькоДляЧтения() throws {
        for lost in [#"{\header\pard HEAD\par}"#, #"{\footerr\pard FOOT\par}"#, #"{\footnote note}"#,
                     #"{\*\shppict{\pict\pngblip 89504e47}}"#, #"{\shp{\*\shpinst{\shptxt boxed\par}}}"#,
                     #"{\object\objemb{\*\objdata 00}}"#, #"{\*\annotation com}"#, #"{\deleted old}"#] {
            let (state, view) = try open(lost + #"\pard\f0\fs24 Hello"#)
            XCTAssertTrue(state.isReadOnly, lost)
            XCTAssertFalse(view.isEditable, lost)
            view.setSelectedRange(NSRange(location: 0, length: 3))
            let before = NSAttributedString(attributedString: view.attributedString())
            state.toggleTrait(.boldFontMask)
            state.toggleUnderline()
            XCTAssertEqual(view.attributedString(), before, "кнопки оформления тоже ничего не меняют")
        }
    }

    /// Слова «\\pict» в самом тексте и служебные сноски-разделители Word — не повод запрещать правку.
    func test_обычныйДокументПравитсяКакРаньше() throws {
        let (state, view) = try open(
            #"{\*\ftnsep\chftnsep\par}{\stylesheet{\s1 heading;}}\headery708\footery708\pard\f0\fs24 a \\pict b {\*\bkmkstart _GoBack}{\*\bkmkend _GoBack}"#)
        XCTAssertFalse(state.isReadOnly)
        XCTAssertTrue(view.isEditable)
        XCTAssertTrue(view.string.contains(#"a \pict b"#))
    }
}

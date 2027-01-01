import AppKit
import SwiftUI

/// Rich-text editor for RTF / RTFD files, embedded in a panel like the Monaco editor.
/// Monaco only edits plain text, so RTF (fonts, colours, bold/italic) needs AppKit's native
/// NSTextView, which reads and writes RTF directly. Formatting the user applies is preserved
/// on save because we write the attributed string back out as RTF.
struct RTFEditorPanel: View {
    let filePath: String
    let onClose: () -> Void
    /// Reports the unsaved (dirty) state outward so the disk-eject flow can warn about it.
    var onDirtyChange: ((Bool) -> Void)? = nil
    /// Сюда редактор кладёт свою печать — для ⌥⌘P из окна программы.
    var printHandle: PrintHandle? = nil
    /// Сюда редактор кладёт своё закрытие с вопросом — для выхода из программы.
    var closeHandle: EditorCloseHandle? = nil

    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex: String = ""
    private var accent: Color { PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple) }

    @State private var isDirty = false
    @StateObject private var state = RTFEditorState()

    var body: some View {
        VStack(spacing: 0) {
            // Header: filename + formatting + save + close
            HStack(spacing: 6) {
                Text((filePath as NSString).lastPathComponent)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isDirty {
                    Text("•").foregroundColor(.orange)
                }

                Spacer()

                formatButton("bold", tip: L("editor.rtf.bold")) { state.toggleTrait(.boldFontMask) }
                formatButton("italic", tip: L("editor.rtf.italic")) { state.toggleTrait(.italicFontMask) }
                formatButton("underline", tip: L("editor.rtf.underline")) { state.toggleUnderline() }

                Divider().frame(height: 14)

                formatButton("printer", tip: L("print.button.tip")) { printText() }

                Button {
                    if state.save(to: filePath) { isDirty = false }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .buttonStyle(.borderless).controlSize(.small)
                .disabled(!isDirty).help(L("editor.save.tooltip"))
                .contentShape(Rectangle())

                Button {
                    handleClose()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless).controlSize(.small).help(L("common.close"))
                .contentShape(Rectangle())
            }
            .padding(.horizontal, 8)
            .frame(height: 28)

            Divider()

            if let reason = state.readOnlyReason {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lock").foregroundStyle(accent)
                    // Без fixedSize: с ним наименьшая высота панели считалась бы по столбику в одну
                    // букву шириной, и окно вырастало бы до двух тысяч точек.
                    Text(reason).lineLimit(4)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                Divider()
            }

            RTFTextView(filePath: filePath, state: state, isDirty: $isDirty)
        }
        // Тот же лист, что под текстом: сквозь прозрачную подложку был виден цвет окна, и тёмные
        // буквы терялись на тёмном.
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            printHandle?.action = { printText() }
            closeHandle?.hasUnsaved = { isDirty }
            closeHandle?.close = { await closeAsking() }
        }
        .onChange(of: isDirty) { newDirty in onDirtyChange?(newDirty) }
        .onReceive(NotificationCenter.default.publisher(for: .fcxlRequestEditorClose)) { _ in
            handleClose()
        }
    }

    @ViewBuilder
    private func formatButton(_ symbol: String, tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(.borderless).controlSize(.small).help(tip)
        .disabled(state.isReadOnly && symbol != "printer")
        .contentShape(Rectangle())
    }

    /// Текст как есть, с оформлением и несохранёнными правками.
    private func printText() {
        guard let storage = state.textView?.textStorage else { return }
        PrintService.print(attributed: NSAttributedString(attributedString: storage),
                           title: (filePath as NSString).lastPathComponent)
    }

    private func handleClose() {
        guard isDirty else { onClose(); return }
        Task { @MainActor in await closeAsking() }
    }

    /// Закрыть редактор, спросив про несохранённое. false — он остался открыт: человек
    /// ответил «Отмена» или сохранить не вышло. Этим же путём редактор закрывают перед
    /// выходом из программы (UnsavedOnQuit) — там ответ и нужен.
    @discardableResult
    private func closeAsking() async -> Bool {
        guard isDirty else { onClose(); return true }
        let fileName = (filePath as NSString).lastPathComponent
        // Runloop callout so the FCXLDialog's buttons work from a parked main queue.
        let decision = await fcxlPresentModalAsync {
            DialogService.shared.askToSaveChanges(fileName: fileName)
        }
        switch decision {
        case .save: guard state.save(to: filePath) else { return false }
        case .discard: break
        case .cancel: return false
        }
        onClose()
        return true
    }
}

// MARK: - State

@MainActor
final class RTFEditorState: ObservableObject {
    weak var textView: NSTextView?
    /// Почему документ открыт только для чтения: он не прочитался или в нём есть то, что при
    /// записи пропало бы. Сохранение тогда закрыто.
    private(set) var readOnlyReason: String? {
        // Ставится, пока SwiftUI строит вид, — сообщить ему можно только следом.
        didSet { DispatchQueue.main.async { self.objectWillChange.send() } }
    }
    var isReadOnly: Bool { readOnlyReason != nil }
    /// Поля, размер листа, заголовок и автор: в самом тексте их нет.
    private var documentAttributes: [NSAttributedString.DocumentAttributeKey: Any] = [:]

    /// Системное чтение RTF это молча выбрасывает (проверено на macOS 27), и запись потеряла бы:
    /// картинки, фигуры, вставленные объекты, колонтитулы, сноски, примечания, рецензирование.
    private static let lostOnSave = try? NSRegularExpression(
        pattern: #"(?<!\\)(?:\\\\)*\\(pict|shp|object|header[lrf]?|footer[lrf]?|footnote|annotation|revised|deleted)(?![a-z])"#)

    private static func losesOnSave(_ path: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path),
              let source = String(data: data, encoding: .isoLatin1) else { return false }
        return lostOnSave?.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) != nil
    }

    /// Load the file as RTF/RTFD. On failure open read-only with a placeholder so a save
    /// can't clobber a file we couldn't parse.
    func load(_ path: String, into textView: NSTextView) {
        self.textView = textView
        let isRTFD = path.lowercased().hasSuffix(".rtfd")
        let docType: NSAttributedString.DocumentType = isRTFD ? .rtfd : .rtf
        var attributes: NSDictionary?
        if let attributed = try? NSAttributedString(
            url: URL(fileURLWithPath: path),
            options: [.documentType: docType],
            documentAttributes: &attributes) {
            textView.textStorage?.setAttributedString(attributed)
            documentAttributes = attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:]
            if Self.losesOnSave(isRTFD ? path + "/TXT.rtf" : path) { readOnlyReason = L("editor.rtf.readOnly") }
        } else {
            readOnlyReason = L("editor.error.readOnly")
            textView.string = "(Cannot read RTF file)"
        }
        textView.isEditable = !isReadOnly
    }

    /// Write the current attributed text back out as RTF (RTFD for a .rtfd path).
    func save(to path: String) -> Bool {
        guard let textView, !isReadOnly, let storage = textView.textStorage else {
            if let readOnlyReason {
                DialogService.shared.showWarning(title: L("editor.error.saveTitle"), message: readOnlyReason)
            }
            return false
        }
        let fullRange = NSRange(location: 0, length: storage.length)
        let isRTFD = path.lowercased().hasSuffix(".rtfd")
        let docType: NSAttributedString.DocumentType = isRTFD ? .rtfd : .rtf
        do {
            var attributes = documentAttributes
            attributes[.documentType] = docType
            let data = try storage.data(from: fullRange, documentAttributes: attributes)
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            textView.breakUndoCoalescing()
            return true
        } catch {
            DialogService.shared.showError(
                title: L("editor.error.saveTitle"), message: error.localizedDescription)
            return false
        }
    }

    /// Toggle bold/italic across the selection by converting each run's font.
    func toggleTrait(_ trait: NSFontTraitMask) {
        guard !isReadOnly, let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        guard range.length > 0 else { return }
        let fontManager = NSFontManager.shared

        // If the whole selection already has the trait, remove it; otherwise add it.
        var allHaveTrait = true
        storage.enumerateAttribute(.font, in: range) { value, _, _ in
            let font = (value as? NSFont) ?? NSFont.systemFont(ofSize: 13)
            if !fontManager.traits(of: font).contains(trait) { allHaveTrait = false }
        }

        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = (value as? NSFont) ?? NSFont.systemFont(ofSize: 13)
            let newFont = allHaveTrait
                ? fontManager.convert(font, toNotHaveTrait: trait)
                : fontManager.convert(font, toHaveTrait: trait)
            storage.addAttribute(.font, value: newFont, range: subrange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    /// Toggle underline across the selection.
    func toggleUnderline() {
        guard !isReadOnly, let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        guard range.length > 0 else { return }

        var allUnderlined = true
        storage.enumerateAttribute(.underlineStyle, in: range) { value, _, _ in
            let style = (value as? Int) ?? 0
            if style == 0 { allUnderlined = false }
        }
        let newStyle = allUnderlined ? 0 : NSUnderlineStyle.single.rawValue
        storage.beginEditing()
        storage.addAttribute(.underlineStyle, value: newStyle, range: range)
        storage.endEditing()
        textView.didChangeText()
    }
}

// MARK: - NSTextView wrapper

struct RTFTextView: NSViewRepresentable {
    let filePath: String
    let state: RTFEditorState
    @Binding var isDirty: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        // Лист белый и в тёмной теме: цвета букв заданы в файле, и чёрный на тёмном не прочесть.
        // Перекрашивать их для показа нельзя — новый цвет ушёл бы в файл.
        scrollView.appearance = NSAppearance(named: .aqua)

        textView.isRichText = true
        textView.isEditable = true
        textView.allowsUndo = true
        textView.importsGraphics = filePath.lowercased().hasSuffix(".rtfd")
        textView.usesFontPanel = true
        textView.usesFindPanel = true
        textView.delegate = context.coordinator
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 6, height: 8)

        state.load(filePath, into: textView)
        context.coordinator.install(for: textView)

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(filePath: filePath, state: state, isDirty: $isDirty)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.removeKeyMonitor()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let filePath: String
        private let state: RTFEditorState
        private let isDirty: Binding<Bool>
        private weak var textView: NSTextView?
        private var keyMonitor: Any?

        init(filePath: String, state: RTFEditorState, isDirty: Binding<Bool>) {
            self.filePath = filePath
            self.state = state
            self.isDirty = isDirty
        }

        func install(for textView: NSTextView) {
            self.textView = textView
            // NSTextView doesn't handle Cmd+S itself (no File menu wired to it), so intercept
            // it here — but only while THIS editor's text view actually has keyboard focus.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self, let tv = self.textView, tv.window?.firstResponder === tv else {
                    return event
                }
                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods == [.command], event.keyCode == 1 {   // Cmd+S
                    MainActor.assumeIsolated {
                        if self.state.save(to: self.filePath) { self.isDirty.wrappedValue = false }
                    }
                    return nil
                }
                return event
            }
        }

        func removeKeyMonitor() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        }

        deinit { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }

        func textDidChange(_ notification: Notification) {
            if !isDirty.wrappedValue { isDirty.wrappedValue = true }
        }
    }
}

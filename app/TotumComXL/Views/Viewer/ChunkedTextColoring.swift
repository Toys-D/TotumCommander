import AppKit

/// Раскраска большого текста, показанного порциями (ChunkedTextFeeder).
///
/// Порция показывается сразу, одним цветом; раскраска считается в фоне и ложится следом.
/// Порции раскрашиваются по одной, по порядку: язык находится по первой (имя, расширение,
/// первая строка, содержимое — как у маленького файла), следующие красятся тем же языком.
/// Новый файл, другой язык на кнопке — новое поколение: опоздавшие цвета не ложатся.
@MainActor
final class ChunkedTextColoring {
    weak var textView: NSTextView?
    /// Язык найден: путь файла и язык (nil — одним цветом). Для кнопки языка.
    var onLanguage: ((String, String?) -> Void)?

    /// Найденный язык. nil — не найден или ещё ищется.
    private(set) var language: String?
    /// Тесты: все показанные порции раскрашены (или раскрашивать нечего).
    var isIdle: Bool { !busy && (decided && language == nil || !portions.contains { $0.spans == nil }) }

    private var path = ""
    private var choice: ViewerSyntax.Choice = .auto
    private var theme: TextTheme = .system
    /// Язык для файла уже решён (найден или «одним цветом»).
    private var decided = false
    private var portions: [Portion] = []
    private var generation = 0
    private var busy = false

    private struct Portion {
        let range: NSRange
        /// Куски раскраски от начала порции; nil — ещё не раскрашена.
        var spans: [SyntaxHighlighter.Span]?
    }

    /// Чей текст придёт следующим и как выбран язык. Показанное не перекрашивается.
    func prepare(path: String, choice: ViewerSyntax.Choice) {
        self.path = path
        self.choice = choice
        restart()
    }

    /// В виде новый текст: прежние порции и всё, что для них считается, забыты.
    func restart() {
        generation += 1
        portions = []
        language = nil
        decided = false
    }

    /// Порция легла в вид по `range` — раскрасить её, когда дойдёт очередь.
    func portionShown(_ range: NSRange) {
        guard range.length > 0 else { return }
        portions.append(Portion(range: range, spans: nil))
        colorNext()
    }

    /// Язык выбран на кнопке: показанное — одним цветом, и раскрасить заново.
    func setChoice(_ choice: ViewerSyntax.Choice) {
        guard choice != self.choice else { return }
        self.choice = choice
        generation += 1
        language = nil
        decided = false
        for index in portions.indices {
            if portions[index].spans?.isEmpty == false { paintPlain(portions[index].range) }
            portions[index].spans = nil
        }
        colorNext()
    }

    /// Тема текста сменилась — переложить цвета.
    func setTheme(_ theme: TextTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        for portion in portions {
            if let spans = portion.spans, !spans.isEmpty { paint(spans, in: portion.range) }
        }
    }

    // MARK: - Очередь

    private func colorNext() {
        guard !busy, let storage = textView?.textStorage,
              let index = portions.firstIndex(where: { $0.spans == nil }) else { return }
        // Язык решён — одним цветом: красить нечего.
        if decided, language == nil { return }
        let range = portions[index].range
        guard NSMaxRange(range) <= storage.length else { portions[index].spans = []; return colorNext() }
        let text = (storage.string as NSString).substring(with: range)
        let path = self.path
        let choice: ViewerSyntax.Choice = decided ? .language(language ?? "") : self.choice
        let started = generation
        busy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let coloring = ViewerSyntax.color(text: text, path: path, choice: choice)
            await self?.finish(index: index, generation: started, coloring: coloring)
        }
    }

    private func finish(index: Int, generation started: Int, coloring: ViewerSyntax.Coloring?) {
        busy = false
        defer { colorNext() }
        guard started == generation, index < portions.count else { return }
        if !decided {
            decided = true
            language = coloring?.language
            onLanguage?(path, language)
        }
        let spans = coloring?.spans ?? []
        portions[index].spans = spans
        if !spans.isEmpty { paint(spans, in: portions[index].range) }
    }

    // MARK: - Цвета

    private func paint(_ spans: [SyntaxHighlighter.Span], in range: NSRange) {
        guard let storage = textView?.textStorage, NSMaxRange(range) <= storage.length else { return }
        SyntaxPalette.apply(spans, to: storage, theme: theme, base: .textColor,
                            offset: range.location, within: range)
    }

    private func paintPlain(_ range: NSRange) {
        guard let storage = textView?.textStorage, NSMaxRange(range) <= storage.length else { return }
        storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: range)
    }
}

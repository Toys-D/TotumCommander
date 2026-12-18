import Foundation

/// Раскраска кода в просмотре (F3): какой язык, по чьему выбору и что написать на кнопке.
enum ViewerSyntax {

    /// Как выбран язык. На каждый файл — заново «сам».
    enum Choice: Hashable, Sendable {
        /// По имени, расширению, первой строке, а если молчат — угадать по содержимому.
        case auto
        /// Одним цветом.
        case off
        /// Выбран вручную на кнопке языка.
        case language(String)
    }

    /// Раскраска показанного текста. Помнит, к какому тексту относится: раскраска, опоздавшая
    /// к уже другому тексту, не ляжет на него.
    struct Coloring: Equatable, Sendable {
        let language: String
        let spans: [SyntaxHighlighter.Span]
        let textHash: Int

        /// Сравнивать все куски на каждом обновлении вида незачем: текст и язык те же — и
        /// раскраска та же.
        static func == (a: Coloring, b: Coloring) -> Bool {
            a.language == b.language && a.textHash == b.textHash && a.spans.count == b.spans.count
        }
    }

    /// Раскрасить текст файла. Звать вне главного потока: раскраска большого файла — доли секунды.
    static func color(text: String, path: String, choice: Choice) -> Coloring? {
        let id: String?
        switch choice {
        case .off:
            return nil
        case .language(let chosen):
            id = chosen
        case .auto:
            id = CodeLanguage.detect(path: path, text: text)
                ?? (CodeLanguage.mayGuess(path: path) ? SyntaxHighlighter.shared.guess(text) : nil)
        }
        guard let id, let result = SyntaxHighlighter.shared.highlight(text, language: id) else { return nil }
        return Coloring(language: result.language, spans: result.spans, textHash: text.hashValue)
    }

    /// Подпись кнопки языка: название языка, «Обычный текст» или «Без раскраски».
    static func label(choice: Choice, detected: String?) -> String {
        if choice == .off { return L("viewer.syntax.off") }
        if case .language(let chosen) = choice { return SyntaxHighlighter.shared.name(of: chosen) ?? chosen }
        guard let detected else { return L("viewer.syntax.plain") }
        return SyntaxHighlighter.shared.name(of: detected) ?? detected
    }

    /// Языки первым списком в меню — частые; остальные — в «Все языки».
    static var popular: [String] { CodeLanguage.guessable }
}

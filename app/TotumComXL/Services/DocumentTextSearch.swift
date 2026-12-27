import AppKit
import Foundation
import PDFKit

/// Регулярное выражение поиска на стороне Swift: буквы читает так же, как выражения ядра
/// (`TextRegex`), и так же не зависает — «(a+)+b» на длинной строке думает вечно, поэтому на
/// один ответ даётся время, а не вышел — `gaveUp`, что не то же самое, что «не нашлось».
struct SearchExpression {
    enum Answer { case none, found(Range<String.Index>), gaveUp }

    private let regex: NSRegularExpression
    private let timeLimit: TimeInterval

    /// nil — выражение записано с ошибкой.
    init?(_ pattern: String, caseSensitive: Bool, timeLimit: TimeInterval = 0.5) {
        guard let regex = try? NSRegularExpression(pattern: pattern.precomposedStringWithCanonicalMapping,
                                                   options: caseSensitive ? [] : [.caseInsensitive])
        else { return nil }
        self.regex = regex
        self.timeLimit = timeLimit
    }

    /// Первое совпадение. Выражение хранится в составной форме («ё» — один знак); привести к ней
    /// текст — дело спрашивающего: место совпадения отсчитано в том тексте, который он дал.
    func first(in text: String, shouldCancel: () -> Bool = { false }) -> Answer {
        let deadline = Date().addingTimeInterval(timeLimit)
        var answer = Answer.none
        regex.enumerateMatches(in: text, options: [.reportProgress, .reportCompletion],
                               range: NSRange(text.startIndex..., in: text)) { match, flags, stop in
            if let match, let range = Range(match.range, in: text) {
                answer = .found(range)
                stop.pointee = true
            } else if flags.contains(.internalError) || Date() > deadline || shouldCancel() {
                if !flags.contains(.completed) || flags.contains(.internalError) { answer = .gaveUp }
                stop.pointee = true
            }
        }
        return answer
    }
}

/// Поиск текста внутри документов — PDF и Word (doc, docx, odt, rtf).
///
/// Ядро читает файл таким, какой он лежит на диске. Для документа это не его текст: у docx он
/// сжат, у PDF зашифрован в команды рисования, а служебные слова вроде «font» есть в каждом.
/// Поэтому документы ядро уступает этому поиску целиком — см. `handles`.
///
/// Всё читается прямо в программе, а не через `textutil`: тот тратит на файл 70 мс против 3–10.
enum DocumentTextSearch {

    /// Чем читать файл; nil — PDF.
    private static let wordTypes: [String: NSAttributedString.DocumentType] = [
        "docx": .officeOpenXML, "docm": .officeOpenXML, "dotx": .officeOpenXML,
        "doc": .docFormat, "dot": .docFormat,
        "odt": .openDocument, "ott": .openDocument,
        "rtf": .rtf
    ]

    /// Документ ли это. Excel, PowerPoint и Pages сюда не входят — их текст знает индекс macOS.
    static func handles(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "pdf" || wordTypes[ext] != nil
    }

    // MARK: Вопрос

    struct Question {
        private let text: String
        private let caseSensitive: Bool
        private let expression: SearchExpression?

        /// nil — искать нечего или выражение записано с ошибкой.
        init?(_ text: String, isRegex: Bool, caseSensitive: Bool) {
            // В выражении пробелы — его часть, их не трогаем.
            self.text = isRegex ? text : DocumentTextSearch.flattened(text)
            self.caseSensitive = caseSensitive
            expression = isRegex ? SearchExpression(text, caseSensitive: caseSensitive) : nil
            if self.text.isEmpty || (isRegex && expression == nil) { return nil }
        }

        /// `text` — уже после `flattened`.
        func first(in text: String, shouldCancel: () -> Bool) -> SearchExpression.Answer {
            if let expression { return expression.first(in: text, shouldCancel: shouldCancel) }
            return text.range(of: self.text, options: caseSensitive ? [] : [.caseInsensitive])
                .map { .found($0) } ?? .none
        }
    }

    /// Где искать и какие документы открывать — те же условия, что получает ядро.
    struct Scope {
        var root: String
        var recursive = true
        var includeHidden = false
        var excludes: [String] = []
        var nameMatches: (String) -> Bool = { _ in true }
        var limits = SearchFileLimits(minBytes: 0, maxBytes: 0, from: nil, to: nil)
    }

    // MARK: Поиск

    /// Находка — одна на документ: первое совпавшее место и сколько ещё страниц или абзацев
    /// подошло. Возвращает документы, которые прочитать не удалось.
    @discardableResult
    static func search(_ question: Question, in scope: Scope, shouldCancel: () -> Bool = { false },
                       onFile: (String) -> Void = { _ in }, onFound: (SearchHit) -> Void) -> [String] {
        var unread: [String] = []
        let documents = TextRecognitionService.candidates(
            under: scope.root, recursive: scope.recursive, includeHidden: scope.includeHidden,
            excludes: scope.excludes, shouldCancel: shouldCancel) { path in
                let name = (path as NSString).lastPathComponent
                // «~$письмо.docx» — пометка Word «файл открыт», а не документ.
                return handles(path) && !name.hasPrefix("~$") && scope.nameMatches(name)
            }
        for path in documents {
            if shouldCancel() { break }
            guard scope.limits.allows(path: path) else { continue }
            onFile(path)
            autoreleasepool {
                switch read(path, for: question, shouldCancel: shouldCancel) {
                case .found(let hit): onFound(hit)
                case .none: break
                case .unread: if !shouldCancel() { unread.append(path) }
                }
            }
        }
        return unread
    }

    private enum Outcome { case none, found(SearchHit), unread }

    private static func read(_ path: String, for question: Question, shouldCancel: () -> Bool) -> Outcome {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .none }
        if info.st_size == 0 { return .none }
        // Содержимое лежит в облаке: открыть — значит скачать, а поиск об этом не просили.
        if CloudAppStatus.isDataless(path) { return .unread }

        var shown: String?
        var matches = 0
        var gaveUp = false
        /// false — дальше читать незачем.
        func take(_ raw: String, page: Int?) -> Bool {
            let text = flattened(raw)
            guard !text.isEmpty else { return true }
            switch question.first(in: text, shouldCancel: shouldCancel) {
            case .none: return true
            case .gaveUp: gaveUp = true; return false
            case .found(let range):
                matches += 1
                if shown == nil {
                    let piece = snippet(of: text, around: range)
                    shown = page.map { L("search.page", $0, piece) } ?? piece
                }
                return true
            }
        }

        if (path as NSString).pathExtension.lowercased() == "pdf" {
            guard let document = PDFDocument(url: URL(fileURLWithPath: path)), !document.isLocked
            else { return .unread }
            for index in 0..<document.pageCount {
                if shouldCancel() { return .none }
                // Страница целиком: строки в PDF — это где кончилось место, а не где фраза.
                let goOn = autoreleasepool {
                    take(document.page(at: index)?.string ?? "", page: index + 1)
                }
                if !goOn { break }
            }
        } else {
            guard let text = wordText(path) else { return .unread }
            for paragraph in text.split(whereSeparator: { $0.isNewline }) {
                if shouldCancel() { return .none }
                if !take(String(paragraph), page: nil) { break }
            }
        }

        guard let shown else { return gaveUp ? .unread : .none }
        return .found(SearchHit(
            path: path, name: (path as NSString).lastPathComponent,
            lineNumber: nil, column: nil, lineContent: shown,
            dateModified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)),
            size: UInt64(info.st_size), isDirectory: false, matchCount: matches))
    }

    /// Текст документа Word; nil — не прочитался. Вид файла называем сами: угадывая, система
    /// может счесть его веб-страницей, а их она разбирает только на главном потоке.
    private static func wordText(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        guard var type = wordTypes[url.pathExtension.lowercased()] else { return nil }
        // Под именем .doc часто лежит RTF — так сохраняли старые программы.
        if type == .docFormat, let file = try? FileHandle(forReadingFrom: url) {
            defer { try? file.close() }
            if (try? file.read(upToCount: 5)) == Data("{\\rtf".utf8) { type = .rtf }
        }
        return (try? NSAttributedString(url: url, options: [.documentType: type],
                                        documentAttributes: nil))?.string
    }

    // MARK: Текст

    /// Одной строкой и в составной форме: переносы, неразрывные и двойные пробелы — один пробел.
    fileprivate static func flattened(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let snippetLength = 300
    private static let snippetLead = 60

    /// Кусок вокруг совпадения: страница PDF — это тысячи знаков, а в списке одна строка.
    static func snippet(of text: String, around range: Range<String.Index>) -> String {
        let start = text.index(range.lowerBound, offsetBy: -snippetLead, limitedBy: text.startIndex)
            ?? text.startIndex
        let end = text.index(start, offsetBy: snippetLength, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }
}

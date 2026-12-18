import Foundation
import JavaScriptCore

/// Раскраска кода: highlight.js (194 языка) в JavaScriptCore — без браузера и без окна.
///
/// Движок грузится один раз, при первой раскраске (все языки — около 40 мс), и живёт на
/// своей очереди: JSContext не любит, когда в него ходят из разных потоков сразу. Вызывать
/// можно откуда угодно, кроме главного потока на больших текстах: файл в 180 тысяч знаков
/// раскрашивается за четверть секунды.
///
/// Отдаёт не HTML, а куски текста с видом (`keyword`, `string`, `title.function`…) —
/// смещения в UTF-16, ровно как у NSString: их можно сразу класть на текст.
final class SyntaxHighlighter: @unchecked Sendable {
    static let shared = SyntaxHighlighter()

    struct Span: Equatable, Sendable {
        let range: NSRange
        let scope: String
    }

    struct Result: Sendable {
        let language: String
        let spans: [Span]
    }

    /// Длиннее — не раскрашивается: раскраска шла бы секундами.
    static let maxLength = 1_000_000

    private let queue = DispatchQueue(label: "fcxl.syntax-highlighter", qos: .userInitiated)
    private var context: JSContext?
    private var loaded = false
    /// Имя языка → его название («swift» → «Swift»).
    private var names: [String: String] = [:]
    /// Имя или псевдоним → имя языка («py» → «python»).
    private var aliases: [String: String] = [:]

    init() {}

    // MARK: - Что умеет

    /// Все языки: имя и название, по названию.
    var languages: [(id: String, name: String)] {
        queue.sync {
            load()
            return names.map { ($0.key, $0.value) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    func name(of id: String) -> String? {
        queue.sync { load(); return names[id] }
    }

    /// Имя языка по имени или псевдониму: «py» → «python», «sh» → «bash».
    func canonical(_ nameOrAlias: String) -> String? {
        queue.sync { load(); return aliases[nameOrAlias.lowercased()] }
    }

    // MARK: - Раскраска

    func highlight(_ text: String, language: String) -> Result? {
        guard text.utf16.count <= Self.maxLength else { return nil }
        return queue.sync { () -> Result? in
            load()
            guard let id = aliases[language.lowercased()], let context,
                  let fn = context.objectForKeyedSubscript("fcxlSpans") else { return nil }
            guard let value = fn.call(withArguments: [text, id]), value.isString,
                  let flat = value.toString() else {
                context.exception = nil
                return nil
            }
            return Result(language: id, spans: Self.parse(flat, length: (text as NSString).length))
        }
    }

    /// Угадать язык по содержимому среди частых (`CodeLanguage.guessable`). Смотрится начало
    /// текста. JSON, XML и Markdown узнаются по устройству; журналы не угадываются вовсе.
    /// Остальное — по очкам движка: их должно быть не меньше `minimumRelevance`, и лучший язык
    /// должен обойти языки других семей хотя бы на `margin` очков. Простой текст, дерево
    /// папок, спорный случай — без языка: лучше одним цветом, чем чужими цветами.
    func guess(_ text: String, among subset: [String] = CodeLanguage.guessable,
               minimumRelevance: Int = 7, margin: Int = 3) -> String? {
        let head = String(text.prefix(6000))
        guard head.contains(where: { !$0.isWhitespace }), !CodeLanguage.looksLikeLog(head) else { return nil }
        if let structural = CodeLanguage.fromStructure(text.utf16.count <= 2_000_000 ? text : head),
           subset.contains(structural) {
            return structural
        }
        return queue.sync { () -> String? in
            load()
            guard let best = auto(head, subset), best.relevance >= minimumRelevance else { return nil }
            let family = CodeLanguage.family(of: best.language)
            let others = subset.filter { !family.contains($0) }
            let next = others.isEmpty ? nil : auto(head, others)
            guard best.relevance - (next?.relevance ?? 0) >= margin else { return nil }
            return best.language
        }
    }

    /// Лучший язык среди `subset` с его очками. Только на `queue`.
    private func auto(_ text: String, _ subset: [String]) -> (language: String, relevance: Int)? {
        guard let context, let fn = context.objectForKeyedSubscript("fcxlGuess"),
              let value = fn.call(withArguments: [text, subset]), value.isString,
              let answer = value.toString() else {
            context?.exception = nil
            return nil
        }
        let parts = answer.split(separator: "\u{1}", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, let relevance = Int(parts[1]) else { return nil }
        return (String(parts[0]), relevance)
    }

    // MARK: - Внутри

    /// «начало␁длина␁вид␁…» → куски. Пустые и выходящие за текст отбрасываются.
    static func parse(_ flat: String, length: Int) -> [Span] {
        guard !flat.isEmpty else { return [] }
        let items = flat.split(separator: "\u{1}", omittingEmptySubsequences: false)
        var spans: [Span] = []
        spans.reserveCapacity(items.count / 3)
        var i = 0
        while i + 2 < items.count {
            if let start = Int(items[i]), let count = Int(items[i + 1]), count > 0,
               start >= 0, start + count <= length {
                spans.append(Span(range: NSRange(location: start, length: count), scope: String(items[i + 2])))
            }
            i += 3
        }
        return spans
    }

    /// Обходит дерево разметки, которое highlight.js строит до HTML: у каждого узла вид
    /// (`scope`) и дети — строки и узлы. Смещения JavaScript — те же единицы UTF-16, что у
    /// NSString. Вид родителя пишется раньше детей: внутренний цвет ложится поверх внешнего.
    private static let helpers = """
    var console = { log: function(){}, warn: function(){}, error: function(){}, info: function(){} };
    function fcxlSpans(code, lang) {
      var r = hljs.highlight(code, { language: lang, ignoreIllegals: true });
      var out = []; var off = 0;
      function walk(node) {
        var ch = node.children || [];
        for (var i = 0; i < ch.length; i++) {
          var c = ch[i];
          if (typeof c === 'string') { off += c.length; continue; }
          var s = c.scope; var start = off; var at = -1;
          if (s && s.indexOf('language:') !== 0) { at = out.length; out.push(start, 0, s); }
          walk(c);
          if (at >= 0) out[at + 1] = off - start;
        }
      }
      walk(r._emitter.rootNode);
      return out.join('\\u0001');
    }
    function fcxlGuess(code, subset) {
      var r = hljs.highlightAuto(code, subset);
      return (r.language || '') + '\\u0001' + (r.relevance || 0);
    }
    function fcxlLanguages() {
      var ids = hljs.listLanguages(); var out = [];
      for (var i = 0; i < ids.length; i++) {
        var l = hljs.getLanguage(ids[i]);
        out.push(ids[i] + '\\u0002' + (l.name || ids[i]) + '\\u0002' + (l.aliases || []).join('\\u0003'));
      }
      return out.join('\\u0001');
    }
    """

    /// Только на `queue`.
    private func load() {
        guard !loaded else { return }
        loaded = true
        let root = AppResources.bundle.bundleURL.appendingPathComponent("highlight")
        guard let context = JSContext(),
              let core = try? String(contentsOf: root.appendingPathComponent("highlight.min.js"), encoding: .utf8)
        else {
            NSLog("FCXL: раскраска кода: движок не найден в %@", root.path)
            return
        }
        context.exceptionHandler = { context, exception in
            NSLog("FCXL: раскраска кода: %@", exception?.toString() ?? "?")
            context?.exception = exception
        }
        context.evaluateScript(Self.helpers)
        context.evaluateScript(core)
        let folder = root.appendingPathComponent("languages")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".min.js") }.sorted()
        for file in files {
            if let source = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) {
                context.evaluateScript(source)
                context.exception = nil
            }
        }
        guard let list = context.objectForKeyedSubscript("fcxlLanguages")?.call(withArguments: [])?.toString(),
              !list.isEmpty, list != "undefined" else {
            NSLog("FCXL: раскраска кода: языки не загрузились")
            return
        }
        for entry in list.split(separator: "\u{1}") {
            let parts = entry.split(separator: "\u{2}", omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let id = String(parts[0])
            names[id] = String(parts[1])
            aliases[id.lowercased()] = id
            for alias in parts[2].split(separator: "\u{3}") where aliases[alias.lowercased()] == nil {
                aliases[alias.lowercased()] = id
            }
        }
        self.context = context
    }
}

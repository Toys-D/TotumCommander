import Foundation

/// Rules in the manner of Hazel: "a file that looks like THIS gets THAT done to it".
///
/// The whole engine below is pure — items in, a plan of what would happen out. Nothing here
/// touches the disk, which is what makes it possible to SHOW the plan before anything is done,
/// and to test every rule without a folder full of bait files.

// MARK: - One test a file has to pass

struct RuleCondition: Codable, Equatable, Identifiable {
    /// What is being looked at.
    enum Field: String, Codable, CaseIterable {
        case name, ext, kind, size, modified, created, added, tag
    }

    /// How it is being looked at. Not every test suits every field — `Field.tests` says which.
    enum Test: String, Codable, CaseIterable {
        case matches, notMatches      // name, by the panel's own mask language
        case isOneOf, isNotOneOf      // extension, kind, tag
        case isBigger, isSmaller      // size, in megabytes
        case isOlder, isNewer         // a date, in days
    }

    var id = UUID()
    var field: Field = .name
    var test: Test = .matches
    /// The mask, the list of extensions, the kind or the tag — whatever the field asks for.
    var text: String = ""
    /// Megabytes for a size, days for a date.
    var number: Double = 0

    init(id: UUID = UUID(), field: Field = .name, test: Test = .matches,
         text: String = "", number: Double = 0) {
        self.id = id
        self.field = field
        self.test = test
        self.text = text
        self.number = number
    }
}

extension RuleCondition.Field {
    /// The tests this field can be asked. The editor offers these and nothing else, so a
    /// nonsense pair like "size matches *.jpg" cannot be built in the first place.
    var tests: [RuleCondition.Test] {
        switch self {
        case .name:                       return [.matches, .notMatches]
        case .ext, .kind, .tag:           return [.isOneOf, .isNotOneOf]
        case .size:                       return [.isBigger, .isSmaller]
        case .modified, .created, .added: return [.isOlder, .isNewer]
        }
    }

    var localizedName: String { L("rules.field.\(rawValue)") }
}

extension RuleCondition {
    /// Другой признак в той же строке. Проверка и написанное приводятся к новому признаку:
    /// «размер подходит под *.jpg» и «род файла — отчёт*» смысла не имеют.
    mutating func change(to newField: Field) {
        guard newField != field else { return }
        let wasChosen = field == .kind || field == .tag
        field = newField
        if let first = newField.tests.first, !newField.tests.contains(test) { test = first }
        // Роды и метки отмечают галочками, слова в условии («officedocument», «Red») — внутренние:
        // человек их не писал, и маской или расширением они стать не должны.
        if wasChosen { text = "" }
        switch newField {
        case .ext:  text = FolderRules.normalizedExtensions(text)
        case .kind: text = RuleKind.text(RuleKind.listed(in: text))
        case .tag:  text = FinderTag.text(FinderTag.listed(in: text))
        default:    break
        }
    }
}

// MARK: - Kinds of file

/// Роды файлов, из которых выбирает условие «Род файла». Имена в правиле — те же слова, что и
/// раньше вписывались вручную (image, video, officedocument…), поэтому старые правила читаются
/// как есть. Порядок здесь — порядок в списке.
enum RuleKind: String, CaseIterable {
    case image, vectorimage, video, audio
    case officedocument, pdf, book, djvu, text, markdown
    case archive, drawing, model, font, postscript, other
    case folder

    var localizedName: String { L("rules.kind.\(rawValue)") }

    /// Род одного файла: семейства просмотрщика, а из «остального» выделены архивы. Смотрит на
    /// имя целиком: «Книга.fb2.zip» — книга, хоть и кончается на zip.
    static func of(_ item: FileItem) -> RuleKind {
        if item.isDirectory { return .folder }
        let kind = RuleKind(category: fileCategory(forFileName: item.name))
        return kind == .other && PanelViewModel.opensAsArchive(item.name) ? .archive : kind
    }

    init(category: FileCategory) {
        switch category {
        case .video:          self = .video
        case .audio:          self = .audio
        case .image:          self = .image
        case .vectorImage:    self = .vectorimage
        case .officeDocument: self = .officedocument
        case .pdf:            self = .pdf
        case .djvu:           self = .djvu
        case .book:           self = .book
        case .drawing:        self = .drawing
        case .model:          self = .model
        case .font:           self = .font
        case .postScript:     self = .postscript
        case .text:           self = .text
        case .markdown:       self = .markdown
        case .other:          self = .other
        }
    }

    /// Роды, записанные в условии. Незнакомые слова пропускаются.
    static func listed(in text: String) -> Set<RuleKind> {
        Set(FolderRules.list(text).compactMap { RuleKind(rawValue: $0.lowercased()) })
    }

    /// Выбранное — строкой для правила, всегда в одном порядке.
    static func text(_ kinds: Set<RuleKind>) -> String {
        allCases.filter(kinds.contains).map(\.rawValue).joined(separator: ", ")
    }
}

extension FinderTag {
    /// Метки, записанные в условии. В правиле они по-английски, как их хранит сам Finder;
    /// незнакомые слова пропускаются.
    static func listed(in text: String) -> Set<FinderTag> {
        let words = Set(FolderRules.list(text).map { $0.lowercased() })
        return Set(allCases.filter { words.contains($0.rawValue.lowercased()) })
    }

    /// Выбранное — строкой для правила, всегда в порядке Finder.
    static func text(_ tags: Set<FinderTag>) -> String {
        allCases.filter(tags.contains).map(\.rawValue).joined(separator: ", ")
    }
}

extension RuleCondition.Test {
    var localizedName: String { L("rules.test.\(rawValue)") }
}

// MARK: - What gets done

struct RuleAction: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case move, copy, rename, trash, tag, shelf, unpack
    }

    var kind: Kind = .move
    /// Where to, for move and copy. Empty for the rest.
    var destination: String = ""
    /// A date pattern ("yyyy" or "yyyy/MM") sorting the file into a subfolder of the
    /// destination. Empty means straight into it.
    var subfolder: String = ""
    /// The rename masks — the same language as the group rename, so what is learnt once works
    /// in both places.
    var nameMask: String = "[N]"
    var extMask: String = "[E]"
    /// Which colour to hang on the file.
    var tag: String = FinderTag.red.rawValue

    var localizedName: String { L("rules.action.\(kind.rawValue)") }
}

// MARK: - One fork of a rule

/// «ЕСЛИ эти условия — сделать вот это». Правило держит несколько таких развилок по порядку,
/// и файл забирает первая подошедшая: «картинки — в Картинки, видео — в Видео».
struct RuleBranch: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Every condition, or any one of them.
    var matchAll = true
    var conditions: [RuleCondition] = []
    var action = RuleAction()

    init(id: UUID = UUID(), matchAll: Bool = true, conditions: [RuleCondition] = [],
         action: RuleAction = RuleAction()) {
        self.id = id
        self.matchAll = matchAll
        self.conditions = conditions
        self.action = action
    }
}

// MARK: - The rule itself

struct FolderRule: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String = ""
    var isEnabled = true
    /// Folders are left alone unless asked for: a rule written for downloads should not sweep
    /// up the folder they were unpacked into.
    var includeFolders = false
    /// Своя папка правила. Пусто — правило без папки: применяется к любой, только вручную.
    var folder: String = ""
    /// Раскладывает новые файлы своей папки само, без человека (FolderRuleWatcher).
    var isAutomatic = false
    /// С этого мига файл считается новым. Ставится, когда автоматика включается, — всё, что
    /// лежало в папке раньше, без спроса не трогается.
    var automaticSince: Date?
    var branches: [RuleBranch] = []
    /// «ИНАЧЕ»: что делать с файлом, которому не подошла ни одна развилка. Nil — ничего.
    var otherwise: RuleAction?

    init(id: UUID = UUID(), name: String = "", isEnabled: Bool = true,
         includeFolders: Bool = false, folder: String = "", isAutomatic: Bool = false,
         automaticSince: Date? = nil, branches: [RuleBranch] = [], otherwise: RuleAction? = nil) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.includeFolders = includeFolders
        self.folder = folder
        self.isAutomatic = isAutomatic
        self.automaticSince = automaticSince
        self.branches = branches
        self.otherwise = otherwise
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, isEnabled, includeFolders, folder, isAutomatic, automaticSince,
             branches, otherwise
        // Вид до развилок: условия и действие лежали прямо в правиле.
        case matchAll, conditions, action
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        includeFolders = try c.decodeIfPresent(Bool.self, forKey: .includeFolders) ?? false
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        isAutomatic = try c.decodeIfPresent(Bool.self, forKey: .isAutomatic) ?? false
        automaticSince = try c.decodeIfPresent(Date.self, forKey: .automaticSince)
        otherwise = try c.decodeIfPresent(RuleAction.self, forKey: .otherwise)
        if let branches = try c.decodeIfPresent([RuleBranch].self, forKey: .branches) {
            self.branches = branches
        } else {
            // Правило, записанное до развилок, становится одной развилкой — ничего не теряется.
            branches = [RuleBranch(
                matchAll: try c.decodeIfPresent(Bool.self, forKey: .matchAll) ?? true,
                conditions: try c.decodeIfPresent([RuleCondition].self, forKey: .conditions) ?? [],
                action: try c.decodeIfPresent(RuleAction.self, forKey: .action) ?? RuleAction())]
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(includeFolders, forKey: .includeFolders)
        try c.encode(folder, forKey: .folder)
        try c.encode(isAutomatic, forKey: .isAutomatic)
        try c.encodeIfPresent(automaticSince, forKey: .automaticSince)
        try c.encode(branches, forKey: .branches)
        try c.encodeIfPresent(otherwise, forKey: .otherwise)
    }

    /// Применять ли правило к этой папке вручную. Без своей папки — к любой; со своей — только
    /// к ней самой, не к вложенным.
    func applies(toFolder path: String) -> Bool {
        folder.isEmpty || Self.standardized(folder) == Self.standardized(path)
    }

    /// Почему «Автоматически» включить нельзя — ключ строки; nil — можно.
    ///
    /// Без папки следить не за чем. «На Полку» — действие для человека за экраном: в фоне,
    /// когда Totum закрыт, полку некому показать.
    var automaticBlocker: String? {
        if folder.trimmingCharacters(in: .whitespaces).isEmpty { return "rules.auto.needsFolder" }
        let actions = branches.map(\.action) + (otherwise.map { [$0] } ?? [])
        if actions.contains(where: { $0.kind == .shelf }) { return "rules.auto.noShelf" }
        return nil
    }

    static func standardized(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let standard = (expanded as NSString).standardizingPath
        return standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }
}

/// One line of the plan: what would happen to one file, and why.
struct RuleStep: Equatable, Identifiable {
    var id: String { source }
    let source: String
    let ruleName: String
    let action: RuleAction
    /// Where the file ends up, for the actions that move it somewhere. Empty for the rest.
    let target: String
}

// MARK: - The engine

enum FolderRules {

    // MARK: Matching

    /// Does one file answer one condition?
    ///
    /// Условие, в котором ничего не выбрано или не вписано, не дописано — и отвечает «нет» на
    /// обе проверки. Иначе «не из» и «не подходит под» подходили бы каждому файлу, и автоматическое
    /// правило увезло бы всю папку.
    static func passes(_ item: FileItem, condition: RuleCondition, now: Date,
                       tags: [FinderTag]) -> Bool {
        switch condition.field {
        case .name:
            // The panel's own mask language, so "*.jpg *.png" means here what it means in the
            // quick filter and in search.
            let expression = PanelViewModel.MaskExpression(condition.text)
            guard !expression.isEmpty else { return false }
            let hit = expression.matches(item.name, tags: tags)
            return condition.test == .matches ? hit : !hit

        case .ext:
            // Both sides are stripped of the dot before comparing. The listing carries the
            // extension the way std::filesystem gives it — ".zip", dot included — while a person
            // writing a rule types "zip" as often as ".zip".
            let wanted = list(condition.text).map { $0.lowercased() }
            guard !wanted.isEmpty else { return false }
            let hit = wanted.contains(bareExtension(item.fileExtension))
            return condition.test == .isOneOf ? hit : !hit

        case .kind:
            let wanted = RuleKind.listed(in: condition.text)
            guard !wanted.isEmpty else { return false }
            let hit = wanted.contains(RuleKind.of(item))
            return condition.test == .isOneOf ? hit : !hit

        case .tag:
            let wanted = FinderTag.listed(in: condition.text)
            guard !wanted.isEmpty else { return false }
            let hit = tags.contains { wanted.contains($0) }
            return condition.test == .isOneOf ? hit : !hit

        case .size:
            let bytes = Double(item.size)
            let limit = condition.number * 1024 * 1024
            return condition.test == .isBigger ? bytes > limit : bytes < limit

        case .modified, .created, .added:
            guard let date = date(of: item, field: condition.field) else { return false }
            let age = now.timeIntervalSince(date) / 86_400
            return condition.test == .isOlder ? age > condition.number : age < condition.number
        }
    }

    /// Does one file answer one fork?
    static func matches(_ item: FileItem, branch: RuleBranch, now: Date,
                        tags: [FinderTag] = []) -> Bool {
        // A fork with no conditions matches nothing. The other reading — "matches everything" —
        // turns a half-written rule into a folder-wide sweep.
        guard !branch.conditions.isEmpty else { return false }
        return branch.matchAll
            ? branch.conditions.allSatisfy { passes(item, condition: $0, now: now, tags: tags) }
            : branch.conditions.contains { passes(item, condition: $0, now: now, tags: tags) }
    }

    /// What a rule does to one file: the first fork that matches, else «ИНАЧЕ», else nothing.
    static func decision(for item: FileItem, rule: FolderRule, now: Date,
                         tags: [FinderTag] = []) -> RuleAction? {
        guard rule.isEnabled, item.name != ".." else { return nil }
        guard !item.isDirectory || rule.includeFolders else { return nil }
        if let branch = rule.branches.first(where: { matches(item, branch: $0, now: now, tags: tags) }) {
            return branch.action
        }
        return rule.otherwise
    }

    /// Does one file answer a whole rule?
    static func matches(_ item: FileItem, rule: FolderRule, now: Date,
                        tags: [FinderTag] = []) -> Bool {
        decision(for: item, rule: rule, now: now, tags: tags) != nil
    }

    // MARK: Planning

    /// What would be done to a folder, in the order the rules are written.
    ///
    /// The FIRST rule that matches a file takes it, and the rest are not asked. Two rules that
    /// both want to move the same file would otherwise fight over it, and the loser's move would
    /// happen to a file that is no longer where the plan said it was.
    static func plan(items: [FileItem], rules: [FolderRule], now: Date = Date(),
                     tags: [String: [FinderTag]] = [:],
                     calendar: Calendar = .current) -> [RuleStep] {
        var steps: [RuleStep] = []
        for item in items {
            guard item.name != ".." else { continue }
            let fileTags = tags[item.path] ?? []
            guard let (rule, action) = rules.lazy.compactMap({ rule in
                decision(for: item, rule: rule, now: now, tags: fileTags).map { (rule, $0) }
            }).first else { continue }
            steps.append(RuleStep(source: item.path,
                                  ruleName: rule.name,
                                  action: action,
                                  target: target(for: item, action: action, calendar: calendar)))
        }
        return steps
    }

    /// Правила, которые только что стали следить за папкой: новые автоматические, снова
    /// включённые или с новой папкой. Для них — предпросмотр того, что уже лежит, и с этой
    /// минуты они берут только новые файлы.
    static func newlyAutomatic(before: [FolderRule], after: [FolderRule]) -> [UUID] {
        func watching(_ rule: FolderRule) -> Bool {
            rule.isEnabled && rule.isAutomatic && rule.automaticBlocker == nil
        }
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return after.filter { rule in
            guard watching(rule) else { return false }
            guard let was = old[rule.id], watching(was) else { return true }
            return FolderRule.standardized(was.folder) != FolderRule.standardized(rule.folder)
        }.map(\.id)
    }

    /// Сдвинуть развилку вверх или вниз, не выходя за края списка.
    static func moveBranch(_ branches: inout [RuleBranch], at index: Int, by offset: Int) {
        let target = index + offset
        guard branches.indices.contains(index), branches.indices.contains(target) else { return }
        branches.swapAt(index, target)
    }

    /// Что уходит на сохранение: автоматика, которую нельзя включить (нет папки, есть «На
    /// Полку»), записывается выключенной — переключатель и так показывал её выключенной.
    static func sanitizedForSave(_ rules: [FolderRule]) -> [FolderRule] {
        rules.map { rule in
            var rule = rule
            if rule.automaticBlocker != nil { rule.isAutomatic = false }
            return rule
        }
    }

    /// Where a file lands. Empty for the actions that leave it where it is.
    static func target(for item: FileItem, action: RuleAction,
                       calendar: Calendar = .current) -> String {
        switch action.kind {
        case .move, .copy:
            guard !action.destination.isEmpty else { return "" }
            var folder = action.destination
            if !action.subfolder.isEmpty {
                let formatter = DateFormatter()
                formatter.calendar = calendar
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = action.subfolder
                // The file's OWN date, not today's: sorting last year's photographs into this
                // year's folder is the one thing such a rule must never do.
                let stamped = formatter.string(from: item.dateModified)
                if !stamped.isEmpty {
                    folder = (folder as NSString).appendingPathComponent(stamped)
                }
            }
            return (folder as NSString).appendingPathComponent(item.name)

        case .rename:
            let engine = RenameMaskEngine(calendar: calendar)
            let input = RenameMaskEngine.Input(
                path: item.path, name: item.name, isDirectory: item.isDirectory,
                modified: item.dateModified, created: item.dateCreated, size: item.size,
                width: nil, height: nil)
            var rule = RenameRule()
            rule.nameMask = action.nameMask
            rule.extMask = action.extMask
            guard let plan = engine.preview([input], rule: rule).first else { return "" }
            let folder = (item.path as NSString).deletingLastPathComponent
            return (folder as NSString).appendingPathComponent(plan.newName)

        case .unpack:
            // Beside the archive, in a folder named after it — the same place the panel's own
            // "unpack here" puts things.
            let folder = (item.path as NSString).deletingLastPathComponent
            let stem = RenameMaskEngine.splitName(item.name, isDirectory: false).stem
            return (folder as NSString).appendingPathComponent(stem.isEmpty ? item.name : stem)

        case .trash, .tag, .shelf:
            return ""
        }
    }

    // MARK: Reading the file

    private static func date(of item: FileItem, field: RuleCondition.Field) -> Date? {
        switch field {
        case .modified: return item.dateModified
        case .created:  return item.dateCreated
        case .added:    return item.dateAdded
        default:        return nil
        }
    }

    /// Tidy an extension list AS IT IS TYPED.
    ///
    /// The moment a separator is typed the piece before it is finished, so it gets its dot and
    /// its comma and the person carries on with the next one: "jpg jpeg" becomes ".jpg, .jpeg"
    /// by itself. The piece still being typed is left exactly as typed — rewriting a half-typed
    /// word under the cursor is how a field starts fighting the person using it.
    static func tidiedExtensions(_ text: String) -> String {
        let separators = CharacterSet(charactersIn: ",; ")
        guard let last = text.unicodeScalars.last, separators.contains(last) else { return text }
        let finished = normalizedExtensions(text)
        return finished.isEmpty ? "" : finished + ", "
    }

    /// Every extension list in every rule put in its finished shape. Nothing else is touched —
    /// a name mask means what it says, spaces and all.
    static func tidied(_ rules: [FolderRule]) -> [FolderRule] {
        rules.map { rule in
            var rule = rule
            for b in rule.branches.indices {
                for index in rule.branches[b].conditions.indices
                where rule.branches[b].conditions[index].field == .ext {
                    rule.branches[b].conditions[index].text =
                        normalizedExtensions(rule.branches[b].conditions[index].text)
                }
            }
            return rule
        }
    }

    /// The same list in its FINISHED shape, every piece included.
    ///
    /// Used when a condition is switched over to "Extension" with something already typed in it:
    /// the words were written while the field meant something else, so there is no half-typed
    /// piece to protect and the whole line can be put in order at once.
    static func normalizedExtensions(_ text: String) -> String {
        let pieces = list(text)      // strips dots, spaces, repeats
        guard !pieces.isEmpty else { return "" }
        return pieces.map { ".\($0.lowercased())" }.joined(separator: ", ")
    }

    /// An extension without its dot, lowercased. The one place that knows the listing spells it
    /// ".zip" while every rule, list and comparison here works in bare "zip".
    static func bareExtension(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
    }

    /// "jpg, png png" → ["jpg", "png"]. Commas and spaces both separate, and a leading dot on an
    /// extension is forgiven because everyone types one.
    static func list(_ text: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for piece in text.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" }) {
            let cleaned = piece.trimmingCharacters(in: CharacterSet(charactersIn: ". \t"))
            guard !cleaned.isEmpty, seen.insert(cleaned.lowercased()).inserted else { continue }
            result.append(cleaned)
        }
        return result
    }
}

// MARK: - Reading a folder

/// Единственное место правил, которое читает диск: что лежит в папке и какие на нём метки.
/// Только верхний уровень, без скрытого — как видит папку автоматика.
enum FolderRuleDisk {
    /// Лежит ли в папке недокачанное — на любой глубине. Обломок, в который давно никто не
    /// писал, не в счёт: иначе папка с брошенной когда-то закачкой не разбиралась бы никогда.
    static func holdsPartial(_ folder: String, now: Date = Date()) -> Bool {
        guard let names = FileManager.default.enumerator(atPath: folder) else { return false }
        for case let name as String in names {
            let ext = FolderRules.bareExtension((name as NSString).pathExtension)
            // Забытый кем-то .tmp лежит в папке годами — это ещё не «качается».
            guard ext != "tmp", FolderRuleWatch.partialExtensions.contains(ext) else { continue }
            let written = names.fileAttributes?[.modificationDate] as? Date
            if written.map({ now.timeIntervalSince($0) < FolderRuleWatch.partialLifetime }) ?? true { return true }
        }
        return false
    }

    /// Что программы держат открытым для записи — снятое за один обход всех процессов.
    ///
    /// Обход стоит около десятой доли секунды, поэтому делается раз на разбор папки, а не на
    /// каждый файл: тысяча фотографий ждала бы его полторы минуты.
    struct OpenFiles {
        fileprivate struct Node: Hashable { let device: UInt32, number: UInt64 }
        fileprivate var nodes: Set<Node> = []
        fileprivate var paths: [String] = []

        /// Держит ли кто-нибудь открытым для записи этот файл — или что-то внутри этой папки.
        func holds(_ path: String) -> Bool {
            // Путь в том виде, в каком его назовёт система: «/tmp» для неё — «/private/tmp».
            let handle = open(path, O_EVTONLY | O_NONBLOCK)
            guard handle >= 0 else { return false }
            defer { close(handle) }
            var info = stat()
            var name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fstat(handle, &info) == 0, fcntl(handle, F_GETPATH, &name) == 0 else { return false }
            guard (info.st_mode & S_IFMT) == S_IFDIR else {
                return nodes.contains(Node(device: UInt32(bitPattern: info.st_dev), number: UInt64(info.st_ino)))
            }
            let inside = (String(cString: name) + "/").utf8
            return paths.contains { $0.utf8.starts(with: inside) }
        }
    }

    /// Размер и дата стоят на месте и тогда, когда замерла связь: по ним одним недокачанное не
    /// отличить от готового. Видны только программы этого пользователя — чужих система не
    /// показывает. Обходит все процессы, поэтому зовётся вне главного потока и лишь тогда,
    /// когда по остальным признакам всё уже готово.
    static func openForWriting() -> OpenFiles {
        var open = OpenFiles()
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        for pid in pids.prefix(max(0, Int(found))) where pid > 0 {
            let room = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard room > 0 else { continue }
            var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(room) / MemoryLayout<proc_fdinfo>.stride)
            let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, room)
            for file in files.prefix(max(0, Int(used)) / MemoryLayout<proc_fdinfo>.stride)
            where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var node = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &node, size) == size,
                      node.pfi.fi_openflags & UInt32(FWRITE) != 0 else { continue }
                open.nodes.insert(OpenFiles.Node(device: node.pvip.vip_vi.vi_stat.vst_dev,
                                                 number: node.pvip.vip_vi.vi_stat.vst_ino))
                open.paths.append(withUnsafeBytes(of: &node.pvip.vip_path) { raw in
                    String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
                })
            }
        }
        return open
    }

    /// Держит ли какая-нибудь программа файл — или что-то внутри папки — открытым для записи.
    static func isBeingWritten(_ path: String) -> Bool { openForWriting().holds(path) }

    static func listing(of folder: String) -> (items: [FileItem], tags: [String: [FinderTag]]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        var items: [FileItem] = []
        var tags: [String: [FinderTag]] = [:]
        for name in names.sorted() where !name.hasPrefix(".") {
            let path = (folder as NSString).appendingPathComponent(name)
            guard let item = FileItem.fromPath(path), !item.isHidden else { continue }
            items.append(item)
            let colors = FinderTagService.colorTags(at: path)
            if !colors.isEmpty { tags[path] = colors }
        }
        return (items, tags)
    }
}

// MARK: - Where the rules are kept

/// The rules themselves, as JSON in the preferences.
///
/// Order matters and is the person's own: the first rule that matches a file takes it, so the
/// list is kept exactly as it was arranged rather than sorted by name behind their back.
final class FolderRuleStore {
    static let defaultsKey = "fcxl.folderRules"
    /// «Правила для папок работают в фоне» (Настройки ▸ Основные). Нет записи — включено.
    static let backgroundKey = "fcxl.folderRules.background"
    /// В настройках Totum: их же читает и программа выдвижной панели, которая следит за папками.
    static let shared = FolderRuleStore(defaults: SharedDefaults.host)

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func all() -> [FolderRule] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let list = try? JSONDecoder().decode([Lenient].self, from: data) else { return [] }
        // Правило, которое не читается, пропускается само — остальные остаются.
        return list.compactMap(\.rule)
    }

    private struct Lenient: Decodable {
        let rule: FolderRule?
        init(from decoder: Decoder) throws { rule = try? FolderRule(from: decoder) }
    }

    func replaceAll(_ rules: [FolderRule]) {
        // Tidied on the way in, not on the way out: the last extension typed never met a
        // separator, so it never got its dot — and nobody should have to type a trailing comma
        // to make a saved rule look finished. Every road to saving passes through here.
        guard let data = try? JSONEncoder().encode(FolderRules.tidied(rules)) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    /// The rules that are switched on, in order — what an "apply to this folder" actually runs.
    func active() -> [FolderRule] { all().filter(\.isEnabled) }
}

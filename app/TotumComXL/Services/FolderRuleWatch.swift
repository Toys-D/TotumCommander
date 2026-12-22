import Foundation

/// Решения автоматики — что в папке новое, готово ли оно и не трогали ли его уже. Всё чистое:
/// файлы и время подаются снаружи (FolderRuleWatcher), поэтому каждое решение проверяется
/// тестом без ожидания и без настоящей папки.
enum FolderRuleWatch {

    /// Так браузеры и качалки называют файл, пока он не докачан.
    static let partialExtensions: Set<String> = ["crdownload", "download", "part", "partial",
                                                 "tmp", "opdownload"]

    /// Новый ли файл для правила, включённого в `since`.
    ///
    /// Новизна — по дате добавления в папку: её ставит сама система, когда файл сюда пришёл, —
    /// скачан, перенесён, скопирован. Нет такой даты (том её не помнит) — не новый: иначе не
    /// отличить пришедшее от лежавшего, а лежавшее без спроса не трогается.
    static func isNew(_ item: FileItem, since: Date) -> Bool {
        guard item.name != "..", !item.isHidden, !item.name.hasPrefix(".") else { return false }
        if !item.isDirectory,
           partialExtensions.contains(FolderRules.bareExtension(item.fileExtension)) { return false }
        guard let added = item.dateAdded else { return false }
        return added >= since
    }

    /// Что автоматика сделает в папке сейчас.
    ///
    /// Только включённые автоматические правила этой папки, только новое для каждого из них и
    /// только то, чего автоматика в этой папке ещё не трогала. Файл без идентификатора не берётся:
    /// не запомнив его, нельзя обещать, что он обработается один раз. Перенос и копия прямо в эту
    /// же папку выбрасываются — копия пришла бы сюда новым файлом, и правило копировало бы её вечно.
    static func automaticPlan(items: [FileItem], rules: [FolderRule], folder: String,
                              seen: SeenFiles, fileIDs: [String: String], now: Date,
                              tags: [String: [FinderTag]] = [:],
                              calendar: Calendar = .current) -> [RuleStep] {
        let here = FolderRule.standardized(folder)
        let watching = rules.filter {
            $0.isEnabled && $0.isAutomatic && $0.automaticBlocker == nil && $0.automaticSince != nil
                && FolderRule.standardized($0.folder) == here
        }
        guard !watching.isEmpty else { return [] }
        var steps: [RuleStep] = []
        for item in items {
            guard let id = fileIDs[item.path], !seen.contains(folder: folder, fileID: id) else { continue }
            for rule in watching where isNew(item, since: rule.automaticSince ?? .distantFuture) {
                guard let step = FolderRules.plan(items: [item], rules: [rule], now: now,
                                                  tags: tags, calendar: calendar).first else { continue }
                if [.move, .copy].contains(step.action.kind),
                   FolderRule.standardized((step.target as NSString).deletingLastPathComponent) == here {
                    break
                }
                steps.append(step)
                break
            }
        }
        return steps
    }

    /// Файл, который ещё пишется, не трогается: берётся, только когда размер и дата изменения
    /// не менялись `quiet` секунд.
    struct StabilityTracker {
        private var seen: [String: (size: UInt64, modified: Date, since: Date)] = [:]

        init() {}

        mutating func isSettled(path: String, size: UInt64, modified: Date, now: Date,
                                quiet: TimeInterval = 3) -> Bool {
            if let last = seen[path], last.size == size, last.modified == modified {
                return now.timeIntervalSince(last.since) >= quiet
            }
            seen[path] = (size, modified, now)
            return false
        }

        mutating func forget(_ path: String) { seen[path] = nil }
    }

    /// Что автоматика уже обработала — по папке и файлу (том + номер файла), не по имени: так
    /// переименованный или помеченный файл не берётся снова, а пинг-понг двух правил между
    /// папками останавливается на втором круге. Помним последние `limit` записей.
    struct SeenFiles: Codable, Equatable {
        static let limit = 5000
        private(set) var order: [String] = []
        private var lookup: Set<String> = []

        init() {}

        private enum CodingKeys: String, CodingKey { case order }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            order = try c.decodeIfPresent([String].self, forKey: .order) ?? []
            lookup = Set(order)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(order, forKey: .order)
        }

        private static func key(_ folder: String, _ fileID: String) -> String {
            FolderRule.standardized(folder) + "|" + fileID
        }

        func contains(folder: String, fileID: String) -> Bool {
            lookup.contains(Self.key(folder, fileID))
        }

        mutating func insert(folder: String, fileID: String) {
            let key = Self.key(folder, fileID)
            guard lookup.insert(key).inserted else { return }
            order.append(key)
            if order.count > Self.limit {
                let gone = order.prefix(order.count - Self.limit)
                gone.forEach { lookup.remove($0) }
                order.removeFirst(gone.count)
            }
        }
    }

    /// Том и номер файла — не меняются при переименовании и метке.
    static func fileID(path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }
}

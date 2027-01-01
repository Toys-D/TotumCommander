import Foundation

/// Приметы файла, по которым видно, что он всё тот же: размер и время правки.
struct SourceMark: Codable, Equatable, Sendable {
    let size: Int64
    /// Где сервер времени не сообщает, тут всегда одно и то же — остаётся размер.
    let date: Double

    init(size: Int64, date: Date) {
        self.size = size
        self.date = date.timeIntervalSinceReferenceDate
    }

    init(_ item: FileItem) {
        self.init(size: Int64(clamping: item.size), date: item.dateModified)
    }

    /// Файл на диске — каким он лежит сейчас.
    init?(path: String) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.int64Value else { return nil }
        self.init(size: size, date: attributes[.modificationDate] as? Date ?? .distantPast)
    }
}

/// Журнал недокачанных кусков: от какого файла каждый «имя.part» и каким тот файл был.
///
/// Раньше докачка узнавала свой кусок по одному размеру. Начало прежней версии склеивалось с
/// концом новой, кусок одного файла — с другим таким же именем, а собственный файл человека
/// «отчёт.zip.part» дописывался или стирался. Теперь продолжают только то, что записано здесь и
/// не изменилось; кусок, о котором журнал не знает, — чужой, и его не трогают.
@MainActor
final class TransferDrafts {
    static let shared = TransferDrafts(defaults: .standard)

    private struct Entry: Codable {
        var source: String
        var mark: SourceMark
        var noted: Date
    }

    private static let key = "fcxl.transferDrafts"
    /// Брошенных кусков много не бывает; самые старые записи уходят.
    private static let limit = 300

    /// Ничего — журнал живёт только в памяти (так его берут проверки).
    private let defaults: UserDefaults?
    private var entries: [String: Entry]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        entries = (defaults?.data(forKey: Self.key))
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// Этот кусок начат программой.
    func isOurs(_ draft: String) -> Bool { entries[draft] != nil }

    /// Кусок от этого самого файла, и файл с тех пор тот же.
    func fits(_ draft: String, source: String, mark: SourceMark) -> Bool {
        guard let entry = entries[draft] else { return false }
        return entry.source == source && entry.mark == mark
    }

    func belongs(_ draft: String, to source: String) -> Bool { entries[draft]?.source == source }

    func note(_ draft: String, source: String, mark: SourceMark) {
        entries[draft] = Entry(source: source, mark: mark, noted: Date())
        if entries.count > Self.limit, let oldest = entries.min(by: { $0.value.noted < $1.value.noted }) {
            entries[oldest.key] = nil
        }
        save()
    }

    func forget(_ draft: String) {
        guard entries.removeValue(forKey: draft) != nil else { return }
        save()
    }

    private func save() {
        guard let defaults else { return }
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }
}

/// Места, куда прямо сейчас едут файлы всех передач, — и готовые имена, и черновики.
///
/// Две передачи из очереди друг о друге не знают: файла с нужным именем ещё нет, вопроса «заменить?»
/// нет тоже, и обе писали в один «IMG_0001.MOV.part» — на диске оказывалась смесь двух файлов.
@MainActor
enum PlacesInUse {
    private static var owners: [String: ObjectIdentifier] = [:]

    /// Различает ли приёмник регистр букв, здесь неважно: лишний номер в имени лучше смеси.
    private static func key(_ place: String) -> String { place.folding(options: .caseInsensitive, locale: nil) }

    static func take(_ places: [String], for owner: AnyObject) {
        for place in places { owners[key(place)] = ObjectIdentifier(owner) }
    }

    static func release(_ places: [String], by owner: AnyObject) {
        for place in places where owners[key(place)] == ObjectIdentifier(owner) { owners[key(place)] = nil }
    }

    static func isTaken(_ place: String, byOtherThan owner: AnyObject) -> Bool {
        guard let holder = owners[key(place)] else { return false }
        return holder != ObjectIdentifier(owner)
    }
}

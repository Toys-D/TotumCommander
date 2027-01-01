import Foundation

/// Исходники упаковки, которую просили закончить их удалением.
///
/// Снимок делают до упаковки, а убирают по нему — после: только то, что и правда легло в архив и с
/// тех пор не менялось. Раньше уходило всё выбранное: и подпапки, которые в архив не клали, и файл,
/// записанный, пока шла упаковка.
struct PackedSources: Sendable {
    private struct Source: Sendable {
        let item: FileItem
        let before: DarwinFileOperations.TreeState?
    }

    private let sources: [Source]
    private let includeSubfolders: Bool

    /// - Parameter includeSubfolders: false — из выбранных папок в архив идут только их собственные файлы.
    init(_ items: [FileItem], includeSubfolders: Bool) {
        self.includeSubfolders = includeSubfolders
        sources = items.map { Source(item: $0, before: .of($0.path)) }
    }

    /// То же вне главного потока: снимок обходит папки целиком.
    static func taken(_ items: [FileItem], includeSubfolders: Bool) async -> PackedSources {
        await Task.detached { PackedSources(items, includeSubfolders: includeSubfolders) }.value
    }

    /// Только эти из них — когда остальные в архив не пошли.
    func only(_ items: [FileItem]) -> PackedSources {
        let paths = Set(items.map(\.path))
        return PackedSources(sources: sources.filter { paths.contains($0.item.path) },
                             includeSubfolders: includeSubfolders)
    }

    private init(sources: [Source], includeSubfolders: Bool) {
        self.sources = sources
        self.includeSubfolders = includeSubfolders
    }

    /// Что можно убрать, и отказ по тому, что изменилось, пока шла упаковка.
    func removable() async -> (items: [FileItem], refusal: Error?) {
        await Task.detached { check() }.value
    }

    private func check() -> (items: [FileItem], refusal: Error?) {
        var items: [FileItem] = []
        var refusal: Error?
        for source in sources {
            do {
                try DarwinFileOperations.checkUnchanged(source.item.path, since: source.before)
                items += packed(source.item)
            } catch {
                refusal = refusal ?? error
            }
        }
        return (items, refusal)
    }

    /// Сам объект — или, если в папке есть подпапки, а в архив они не шли, только её файлы.
    private func packed(_ item: FileItem) -> [FileItem] {
        guard !includeSubfolders, DarwinFileOperations.rawStat(item.path).isDir else { return [item] }
        let inside = ((try? FileManager.default.contentsOfDirectory(atPath: item.path)) ?? []).sorted()
            .map { (item.path as NSString).appendingPathComponent($0) }
        let files = inside.filter { !DarwinFileOperations.rawStat($0).isDir }
        return files.count == inside.count ? [item] : files.compactMap { FileItem.fromPath($0) }
    }
}

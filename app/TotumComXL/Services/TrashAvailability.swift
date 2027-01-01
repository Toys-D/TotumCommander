import Foundation

/// Есть ли у тома корзина.
///
/// У сетевой папки (SMB, AFP, NFS) её нет. На «в корзину» система там показывает собственное
/// окно — «объект будет удалён немедленно» — уже после вопроса программы: два вопроса подряд,
/// причём первый обещал корзину, а второй чужого вида. Программа узнаёт об этом заранее и
/// спрашивает один раз, честно: удаление насовсем.
enum TrashAvailability {

    /// Решение по признакам тома. Без корзины — сетевой том, у которого система корзину не
    /// находит, и NTFS, подключённый только для чтения: туда пишет сама программа, в обход
    /// системы. Остальные местные диски идут прежней дорогой: ошибиться здесь значило бы стереть
    /// то, что можно было вернуть.
    static func isWithoutTrash(isLocal: Bool?, trashLookupFails: Bool, isReadOnlyNTFS: Bool = false) -> Bool {
        isReadOnlyNTFS || (isLocal == false && trashLookupFails)
    }

    static func isWithoutTrash(path: String) -> Bool {
        // Том спрашивают у папки: сам файл может оказаться ссылкой на другой диск.
        if isReadOnlyNTFS(folder: (path as NSString).deletingLastPathComponent) { return true }
        let url = URL(fileURLWithPath: path)
        let isLocal = (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal
        guard isLocal == false else { return false }
        let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask,
                                                  appropriateFor: url, create: false)
        return isWithoutTrash(isLocal: isLocal, trashLookupFails: trash == nil)
    }

    private static func isReadOnlyNTFS(folder: String) -> Bool {
        var volume = statfs()
        guard statfs(folder, &volume) == 0, volume.f_flags & UInt32(MNT_RDONLY) != 0 else { return false }
        let type = withUnsafeBytes(of: &volume.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return type.lowercased() == "ntfs"
    }

    /// Разделить на то, что уйдёт в корзину, и то, что корзины не имеет. Том спрашивается раз
    /// на папку: файлы одной папки лежат на одном томе.
    static func split(_ items: [FileItem],
                      withoutTrash: (String) -> Bool = TrashAvailability.isWithoutTrash(path:))
        -> (toTrash: [FileItem], toErase: [FileItem]) {
        var answers: [String: Bool] = [:]
        var toTrash: [FileItem] = [], toErase: [FileItem] = []
        for item in items {
            let folder = (item.path as NSString).deletingLastPathComponent
            let none: Bool
            if let known = answers[folder] {
                none = known
            } else {
                none = withoutTrash(item.path)
                answers[folder] = none
            }
            if none { toErase.append(item) } else { toTrash.append(item) }
        }
        return (toTrash, toErase)
    }
}

/// Что станет с удаляемым — от этого зависит вопрос. Корзина прощает ошибку, поэтому вопрос о ней
/// можно отключить; там, где удаляют насовсем, спрашивают всегда.
enum DeletionFate: Equatable {
    case trash
    /// Мимо корзины по воле человека: Shift+Delete или удаление из самой корзины.
    case erased
    /// Корзины нет у самого диска: сетевая папка или NTFS, куда пишет только сама программа.
    case noTrash
    case server
    case archive

    static func of(_ items: [FileItem], isErasing: Bool, insideArchive: Bool, insideRemote: Bool,
                   withoutTrash: (String) -> Bool = TrashAvailability.isWithoutTrash(path:)) -> DeletionFate {
        if insideArchive { return .archive }
        if insideRemote { return .server }
        if isErasing { return .erased }
        return TrashAvailability.split(items, withoutTrash: withoutTrash).toErase.isEmpty ? .trash : .noTrash
    }
}

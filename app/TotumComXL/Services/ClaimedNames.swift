import Foundation

/// Имена, которые операция уже заняла в месте назначения сама.
///
/// Выделенные файлы бывают из разных папок («Показать подпапки», найденное поиском, Полка), и
/// имена у них совпадают. Приёмник об этом не знает: когда составляется план, первого файла там
/// ещё нет, а после «Заменить все» второй ложился поверх первого — при переносе первый пропадал.
/// Поэтому занятое своим же файлом имя — не повод для вопроса и не цель замены: следующий
/// получает номер.
final class ClaimedNames {
    private let caseSensitive: Bool
    private var taken: Set<String> = []
    private var reserved: Set<String> = []
    /// Что лежит в приёмнике: ключ имени → имя, как оно там написано.
    private var present: [String: String] = [:]
    private var folders: Set<String> = []
    private var lastNumber: [String: Int] = [:]
    /// Имя прямо сейчас занято другой операцией: её файл ещё едет, и на месте его пока не видно.
    var isBusyElsewhere: (String) -> Bool = { _ in false }

    /// - Parameters:
    ///   - caseSensitive: различает ли приёмник «Счёт» и «счёт». Когда неизвестно — не различает:
    ///     лишний номер в имени лучше потерянного файла.
    ///   - wanted: пути, которые получат файлы этой операции, если им никто не помешает. Номер
    ///     для совпавшего имени их обходит.
    init(caseSensitive: Bool, wanted: [String] = []) {
        self.caseSensitive = caseSensitive
        reserved = Set(wanted.map(key))
    }

    /// Для папки на диске: регистр букв — как у её тома.
    convenience init(inFolder folder: String, names: [String]) {
        self.init(caseSensitive: pathconf(folder, _PC_CASE_SENSITIVE) == 1,
                  wanted: names.map { (folder as NSString).appendingPathComponent($0) })
    }

    /// Сравнение строк Swift само не различает «й» одним знаком и двумя. Регистр — как у диска:
    /// «Straße» и «STRASSE» для него одно имя, а `lowercased()` их различает.
    private func key(_ path: String) -> String {
        caseSensitive ? path : path.folding(options: .caseInsensitive, locale: nil)
    }

    /// Что лежало в приёмнике до операции — когда его не спросить о каждом имени (сервер).
    func notePresent<Names: Sequence>(_ paths: Names) where Names.Element == String {
        for path in paths { present[key(path)] = path }
    }

    /// То же для папок: файл папку не заменяет, а папка с папкой сливается.
    func notePresentFolders<Names: Sequence>(_ paths: Names) where Names.Element == String {
        for path in paths {
            present[key(path)] = path
            folders.insert(key(path))
        }
    }

    func isPresent(_ path: String) -> Bool { present[key(path)] != nil }

    /// Под каким написанием это имя лежит в приёмнике: «Отчёт.TXT», когда везут «отчёт.txt».
    func presentForm(of path: String) -> String? { present[key(path)] }

    func isFolder(_ path: String) -> Bool { folders.contains(key(path)) }

    /// Ещё пути, которые получат файлы этой операции: содержимое вложенной папки становится
    /// известно, только когда до неё дошли.
    func expect<Paths: Sequence>(_ paths: Paths) where Paths.Element == String {
        for path in paths { reserved.insert(key(path)) }
    }

    /// Черновик, в который пишется файл `path`, пока он не передан целиком: «имя.part».
    ///
    /// Если в этой же операции едет настоящий файл с таким именем — недокачанное браузером
    /// «видео.mp4.part» рядом с «видео.mp4», — черновик берёт другое имя: иначе один принимался
    /// за начало другого и дописывался к нему или стирал его. Выбор зависит только от состава
    /// операции, поэтому при «Продолжить» он тот же, и докачка находит своё.
    /// - Parameter isForeign: лежит ли под этим именем чужое — собственный файл человека или
    ///   черновик другой передачи. Его не дописывают и не стирают.
    func draft(for path: String, isForeign: (String) -> Bool = { _ in false }) -> String {
        var candidate = ResumableTransfer.partPath(for: path), number = 1
        while reserved.contains(key(candidate)) || isForeign(candidate) {
            number += 1
            candidate = ResumableTransfer.partPath(for: "\(path).\(number)")
        }
        return candidate
    }

    func claim(_ path: String) { taken.insert(key(path)) }

    /// Имя снова ничьё: от решения, по которому оно было занято, отказались.
    func release(_ path: String) { taken.remove(key(path)) }

    /// Имя уже отдано другому файлу — этой же операции или той, что идёт рядом.
    func isClaimed(_ path: String) -> Bool { taken.contains(key(path)) || isBusyElsewhere(path) }

    /// Годится ли имя для номера: не отдано и никем в этой операции не ожидается.
    func isFree(_ path: String) -> Bool { !isClaimed(path) && !reserved.contains(key(path)) }

    /// Имя с номером вместо занятого `path`: `candidate` строит его по номеру, `isTaken` говорит,
    /// занято ли оно в самом приёмнике. Номера идут дальше с того, на котором остановились:
    /// тысяча одноимённых иначе перебирала бы их каждый раз с единицы, спрашивая диск о каждом.
    func numbered(_ path: String, isTaken: (String) -> Bool, candidate: (Int) -> String) -> String {
        let wanted = key(path)
        var number = lastNumber[wanted] ?? 0
        while true {
            number += 1
            let name = candidate(number)
            if isFree(name), !isTaken(name) {
                lastNumber[wanted] = number
                return name
            }
        }
    }

    /// Имя и расширение — так, чтобы номер встал перед расширением целиком: «фото (1).tar.gz»,
    /// а не «фото.tar (1).gz», который по имени уже не архив папки.
    static func parts(of name: String) -> (base: String, ext: String) {
        let whole = name as NSString
        var ext = whole.pathExtension
        var base = ext.isEmpty ? name : whole.deletingPathExtension
        let inner = base as NSString
        if !ext.isEmpty, inner.pathExtension.lowercased() == "tar", !inner.deletingPathExtension.isEmpty {
            ext = inner.pathExtension + "." + ext
            base = inner.deletingPathExtension
        }
        return (base, ext)
    }
}

import Foundation

/// Путь как строка: без «.», «..», двойных и конечных «/». К диску не обращается.
///
/// `URL(fileURLWithPath:).standardizedFileURL.path` делает то же, но сначала спрашивает том,
/// папка ли это. На сетевом томе такой вопрос ждёт сервер: в главном потоке он стоил переходу
/// на сетевую вкладку и обратно до секунды.
enum PlainPath {
    nonisolated static func of(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": _ = parts.popLast()
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }
}

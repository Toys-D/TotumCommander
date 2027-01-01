import Foundation

/// Что передача уже решила о своих файлах — чтобы «Продолжить» не решала это заново.
///
/// Имена раздаются по ходу дела: второму «a.txt» достаётся «a (копия).txt», и его недокачанный
/// черновик ждёт под этим именем. Раздай их после обрыва заново — готовые файлы первого захода
/// сдвинут счёт, и черновик достанется другому файлу: тот допишется к чужому началу. А о своих
/// же готовых файлах программа спросила бы «заменить?». Очередь хранит эту память, пока строку
/// операции можно продолжить.
@MainActor
final class TransferMemory {
    struct Place {
        /// Куда файл ложится.
        var path: String
        /// На замену того, что там лежит, согласились.
        var replaces: Bool
        /// Передан целиком.
        var isDone = false
    }

    private var places: [String: Place] = [:]

    /// Один источник бывает выделен дважды — папкой и файлом из неё, — и мест у него тогда два.
    private func key(_ source: String, _ wanted: String) -> String { source + "\u{0}" + wanted }

    /// Куда решено положить `source`, просившийся на `wanted`. Ничего — решать сейчас.
    func place(of source: String, wanting wanted: String) -> Place? { places[key(source, wanted)] }

    func settle(_ source: String, wanting wanted: String, at path: String, replaces: Bool) {
        places[key(source, wanted)] = Place(path: path, replaces: replaces)
    }

    /// - Parameter mark: каким файл был, когда его передали.
    func finish(_ source: String, wanting wanted: String, mark: SourceMark? = nil) {
        places[key(source, wanted)]?.isDone = true
        if let mark { arrived[source] = mark }
    }

    func forget(_ source: String, wanting wanted: String) { places[key(source, wanted)] = nil }

    /// Что скачано целиком и каким оно было: перенос удаляет на сервере только это.
    private(set) var arrived: [String: SourceMark] = [:]

    /// Все решённые места: в новом заходе их никому другому не отдавать.
    var settledPaths: [String] { places.values.map(\.path) }
}

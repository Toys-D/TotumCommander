import Foundation

/// Куда F5/F6 предлагают копировать — и когда окно «куда» показывается обязательно.
///
/// Обычно получатель — папка другой панели, и она на виду. При одной панели вторая скрыта:
/// файлы уходили в папку, которой человек не видит, а с выключенным «Подтверждать
/// копирование/перемещение» — ещё и без вопроса. Поэтому при одной панели окно показывается
/// всегда, а в него подставляется папка, в которую копировали в прошлый раз.
enum TransferDestination {

    /// Куда смотрит панель-получатель.
    struct OtherPanel: Equatable {
        let path: String
        /// Имя сервера, если панель открыта на нём: путь тогда — путь НА СЕРВЕРЕ.
        var server: String?
        /// Имя архива, если панель стоит внутри него.
        var archive: String?

        init(path: String, server: String? = nil, archive: String? = nil) {
            self.path = path
            self.server = server
            self.archive = archive
        }

        /// Обычная местная папка: только такую есть смысл запоминать и подставлять.
        var isPlainLocal: Bool { server == nil && archive == nil }
    }

    /// Приписка в окне: почему оно показано и откуда взялась папка.
    enum Note: Equatable {
        case lastDestination
        case hiddenPanelFolder
        case hiddenPanelOnServer(String)
        case hiddenPanelInArchive(String)

        var text: String {
            switch self {
            case .lastDestination: return L("copy.hiddenPanel.last")
            case .hiddenPanelFolder: return L("copy.hiddenPanel.folder")
            case .hiddenPanelOnServer(let name): return L("copy.hiddenPanel.server", name)
            case .hiddenPanelInArchive(let name): return L("copy.hiddenPanel.archive", name)
            }
        }
    }

    /// Что показать в окне «куда».
    struct Ask: Equatable {
        /// Папка, подставленная в окно.
        let destination: String
        /// Есть приписка — значит, вторая панель не видна.
        var note: Note?

        /// Окно показывается, даже если подтверждение выключено.
        var alwaysAsk: Bool { note != nil }
    }

    /// - Parameters:
    ///   - explicit: получатель назван заранее (перетащили на папку, вставка) — его не трогают.
    ///   - other: куда смотрит вторая панель.
    ///   - sourceFolder: папка, из которой копируют, если она местная; иначе nil.
    ///   - last: папка прошлого копирования.
    ///   - exists: есть ли ещё такая папка.
    static func ask(explicit: String?,
                    singlePanel: Bool,
                    other: OtherPanel,
                    sourceFolder: String?,
                    last: String?,
                    exists: (String) -> Bool) -> Ask {
        if let explicit { return Ask(destination: explicit) }
        guard singlePanel else { return Ask(destination: other.path) }

        // Путь в окне читается в мире второй панели: на сервере это путь на сервере, и местная
        // прошлая папка ушла бы туда как чужой адрес.
        if let server = other.server {
            return Ask(destination: other.path, note: .hiddenPanelOnServer(server))
        }
        if let archive = other.archive {
            return Ask(destination: other.path, note: .hiddenPanelInArchive(archive))
        }
        if let last, !trimmed(last).isEmpty,
           sourceFolder.map({ trimmed($0) != trimmed(last) }) ?? true,
           exists(last) {
            return Ask(destination: last, note: .lastDestination)
        }
        return Ask(destination: other.path, note: .hiddenPanelFolder)
    }

    /// Показывать ли окно: выключенное подтверждение не действует, пока получатель не виден.
    static func showsDialog(confirmationOff: Bool, ask: Ask) -> Bool {
        !confirmationOff || ask.alwaysAsk
    }

    // MARK: Память о прошлой папке

    static let lastKey = "fcxl.transfer.lastDestination"

    static func last(defaults: UserDefaults = .standard) -> String? {
        guard let stored = defaults.string(forKey: lastKey), !trimmed(stored).isEmpty else { return nil }
        return stored
    }

    static func remember(_ path: String, defaults: UserDefaults = .standard) {
        guard !trimmed(path).isEmpty else { return }
        defaults.set(path, forKey: lastKey)
    }

    /// Запоминать ли папку этого копирования. Вставка и «Установить» идут без вопроса в заранее
    /// известное место — их не запоминают; путь на сервере или в архиве местной папкой не станет.
    static func remembers(skipConfirmation: Bool, destination: OtherPanel) -> Bool {
        !skipConfirmation && destination.isPlainLocal
    }

    /// Путь без пробелов по краям и без косой черты на конце — чтобы «/a/b» и «/a/b/» были одной
    /// папкой. Только строки: к диску не обращаются.
    private static func trimmed(_ path: String) -> String {
        var result = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result
    }
}

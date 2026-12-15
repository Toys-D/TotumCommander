import Foundation

/// Какая это программа: сам Totum Commander или его выдвижная панель.
///
/// Код у обеих один. Выдвижная панель — отдельная программа «Totum Drawer» внутри
/// `Totum Commander.app` (`Contents/Library/LoginItems`): она живёт в фоне, без главного
/// окна и значка в Dock, и не зависит от того, запущен ли Totum. Настройки у неё свои;
/// закладки, подключения и пароли — общие с Totum (`SharedDefaults`).
enum AppMode: String {
    case commander, drawer

    /// Запись в `Info.plist` второй программы.
    static let infoKey = "FCXLAppMode"

    nonisolated static func mode(info: [String: Any]?) -> AppMode {
        (info?[infoKey] as? String).flatMap(AppMode.init(rawValue:)) ?? .commander
    }

    static let current = mode(info: Bundle.main.infoDictionary)

    static var isDrawer: Bool { current == .drawer }
}

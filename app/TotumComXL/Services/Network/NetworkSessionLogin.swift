import Foundation

/// Имя и пароль, набранные в нашем окне входа, — на время работы программы, только в памяти.
///
/// Список папок компьютера (`smbutil view`) и подключение папки (NetFS) — два разных разговора
/// с сервером: сеанс списка закрывается вместе с утилитой. Без этой памяти человек, вошедший
/// на Mac ради списка папок, набирал пароль второй раз, открывая папку, — и снова, возвращаясь
/// к списку. «Запомнить» в окне входа по-прежнему кладёт вход в связку ключей насовсем.
enum NetworkSessionLogin {
    struct Login: Equatable {
        let account: String
        let password: String
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var logins: [String: Login] = [:]

    static func login(for server: String) -> Login? {
        lock.lock(); defer { lock.unlock() }
        return logins[server.lowercased()]
    }

    static func remember(_ server: String, account: String, password: String) {
        lock.lock(); defer { lock.unlock() }
        logins[server.lowercased()] = Login(account: account, password: password)
    }

    /// Сервер этот вход больше не принимает.
    static func forget(_ server: String) {
        lock.lock(); defer { lock.unlock() }
        logins[server.lowercased()] = nil
    }
}

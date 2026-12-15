import Foundation

/// Всё, что программа помнит о входе на компьютер, — под его постоянным именем.
///
/// Ищется под каждым из имён компьютера (`NetworkServerIdentity.aliases`): прежняя программа
/// запоминала то под адресом, то под именем NetBIOS, и это не должно пропасть. Запоминается —
/// под одним ключом, который не меняется вместе с адресом.
enum NetworkLoginMemory {

    // MARK: - Гость

    static func isGuest(_ identity: NetworkServerIdentity, defaults: UserDefaults = .standard) -> Bool {
        identity.aliases.contains { NetworkGuestMemory.isGuest($0, defaults: defaults) }
    }

    static func rememberGuest(_ identity: NetworkServerIdentity, defaults: UserDefaults = .standard) {
        NetworkGuestMemory.remember(identity.key, defaults: defaults)
    }

    static func forgetGuest(_ identity: NetworkServerIdentity, defaults: UserDefaults = .standard) {
        for alias in identity.aliases { NetworkGuestMemory.forget(alias, defaults: defaults) }
    }

    // MARK: - Вход за эту работу программы

    static func sessionLogin(_ identity: NetworkServerIdentity) -> NetworkSessionLogin.Login? {
        for alias in identity.secretAliases {
            if let login = NetworkSessionLogin.login(for: alias) { return login }
        }
        return nil
    }

    static func rememberSession(_ identity: NetworkServerIdentity, account: String, password: String) {
        NetworkSessionLogin.remember(identity.key, account: account, password: password)
    }

    static func forgetSession(_ identity: NetworkServerIdentity) {
        for alias in identity.aliases { NetworkSessionLogin.forget(alias) }
    }

    // MARK: - Вход, сохранённый в связке ключей

    /// Вход, который программа сама сохранила, — под любым из имён компьютера (под адресом —
    /// только у компьютера без имени, см. `secretAliases`).
    static func savedLogin(_ identity: NetworkServerIdentity,
                           lookup: (String) -> NetworkCredentialStore.Credentials?) -> NetworkCredentialStore.Credentials? {
        for alias in identity.secretAliases {
            if let found = lookup(alias) { return found }
        }
        return nil
    }

    static func savedLogin(_ identity: NetworkServerIdentity, scheme: String) -> NetworkCredentialStore.Credentials? {
        savedLogin(identity) { NetworkCredentialStore.lookup(server: $0, scheme: scheme) }
    }

    static func save(_ identity: NetworkServerIdentity, scheme: String, account: String, password: String) {
        NetworkCredentialStore.save(server: identity.key, scheme: scheme, account: account, password: password)
    }

    /// Сервер этот вход не принимает — убрать его под всеми именами.
    static func removeSaved(_ identity: NetworkServerIdentity, scheme: String, account: String) {
        for alias in identity.aliases {
            NetworkCredentialStore.remove(server: alias, scheme: scheme, account: account)
        }
    }

    // MARK: - Имя для окна входа

    /// Под каким именем сюда уже входили — в этой программе или в Finder. Окно входа
    /// подставляет его вместо имени хозяина этого Mac. Пароль при этом не читается.
    static func knownAccount(_ identity: NetworkServerIdentity, lookup: (String) -> String?) -> String? {
        var servers: [String] = []
        for server in identity.aliases + identity.finderServers where !servers.contains(server) {
            servers.append(server)
        }
        for server in servers {
            if let account = lookup(server), !account.isEmpty { return account }
        }
        return nil
    }

    static func knownAccount(_ identity: NetworkServerIdentity, scheme: String) -> String? {
        if let session = sessionLogin(identity) { return session.account }
        return knownAccount(identity) { NetworkCredentialStore.account(server: $0, scheme: scheme) }
    }
}

/// Папки компьютера, какими их показал сервер в последний раз.
///
/// Mac пускает гостя, но папок ему не показывает, а пароль, сохранённый в Finder, программе не
/// прочесть — его отдают только системе. Подключить же папку система может и с ним, молча.
/// Поэтому папки, которые уже были видны, показываются сразу, без окна входа, — дальше их
/// подключает система, как Finder.
struct NetworkShareCache {
    static let key = "fcxl.network.sharesByServer"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func shares(for identity: NetworkServerIdentity) -> [String]? {
        let all = defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
        for alias in identity.aliases {
            if let shares = all[alias] { return shares }
        }
        return nil
    }

    func store(_ shares: [String], for identity: NetworkServerIdentity) {
        guard !identity.key.isEmpty, !shares.isEmpty else { return }
        var all = defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
        guard all[identity.key] != shares else { return }
        all[identity.key] = shares
        defaults.set(all, forKey: Self.key)
    }
}

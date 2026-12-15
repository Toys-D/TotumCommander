import Foundation

/// Одно поле настройки хранилища — так, как его описывает сам rclone.
struct RcloneOption: Equatable {
    /// Готовый вариант значения: «eu — Europe».
    struct Choice: Equatable {
        let value: String
        let help: String
        /// Для какого поставщика этот вариант (пусто — для любого).
        var provider: String = ""
    }

    let name: String
    /// Подсказка rclone, по-английски: переводить семь десятков описаний некому, а без
    /// подсказки поле «endpoint» не заполнить.
    var help: String = ""
    /// «string», «bool», «int»…
    var type: String = "string"
    var defaultValue: String = ""
    var isRequired: Bool = false
    var isPassword: Bool = false
    /// Имя входа, ключ: rclone просит не светить такое в журналах. В аргументы чужого
    /// процесса (видны в `ps`) оно тоже не идёт.
    var isSensitive: Bool = false
    var isAdvanced: Bool = false
    var isHidden: Bool = false
    /// Значение — только из вариантов; иначе варианты — лишь подсказка.
    var isExclusive: Bool = false
    /// Поле показывается только при таком поставщике (значение поля «provider»).
    var provider: String = ""
    var choices: [Choice] = []
}

/// Вид хранилища, который умеет rclone: Mega, Proton Drive, Koofr…
struct RcloneBackend: Equatable, Identifiable {
    /// Как его зовёт rclone: «mega», «protondrive».
    let name: String
    /// Как его зовут люди.
    let title: String
    /// Приставка флагов командной строки: у «google cloud storage» это «gcs».
    var prefix: String = ""
    var isHidden: Bool = false
    var options: [RcloneOption] = []

    var id: String { name }
}

/// Все хранилища, которые умеет встроенный rclone, — из его же описания (`rclone config
/// providers`). Список и поля формы берутся отсюда, а не зашиты в программу: обновился
/// rclone — появились новые облака, и править здесь нечего.
enum RcloneBackendCatalog {

    // MARK: - Разбор описания

    private struct RawBackend: Decodable {
        let name: String
        let description: String?
        let prefix: String?
        let hide: Bool?
        let options: [RawOption]?
        enum CodingKeys: String, CodingKey {
            case name = "Name", description = "Description", prefix = "Prefix"
            case hide = "Hide", options = "Options"
        }
    }

    private struct RawOption: Decodable {
        let name: String
        let help: String?
        let type: String?
        let defaultStr: String?
        let required: Bool?
        let isPassword: Bool?
        let sensitive: Bool?
        let advanced: Bool?
        /// У поля это число (биты «где прятать»), у самого хранилища — да/нет.
        let hide: Int?
        let exclusive: Bool?
        let provider: String?
        let examples: [RawExample]?
        enum CodingKeys: String, CodingKey {
            case name = "Name", help = "Help", type = "Type", defaultStr = "DefaultStr"
            case required = "Required", isPassword = "IsPassword", sensitive = "Sensitive"
            case advanced = "Advanced", hide = "Hide", exclusive = "Exclusive"
            case provider = "Provider", examples = "Examples"
        }
    }

    private struct RawExample: Decodable {
        let value: String
        let help: String?
        let provider: String?
        enum CodingKeys: String, CodingKey {
            case value = "Value", help = "Help", provider = "Provider"
        }
    }

    /// Разобрать описание rclone.
    static func parse(_ data: Data) -> [RcloneBackend] {
        guard let raw = try? JSONDecoder().decode([RawBackend].self, from: data) else { return [] }
        return raw.map { item in
            let described = (item.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = described.isEmpty ? item.name : described
            return RcloneBackend(
                name: item.name,
                // «seafile» у rclone со строчной — в списке названий это выглядит опечаткой.
                title: title.prefix(1).uppercased() + title.dropFirst(),
                prefix: item.prefix ?? "",
                isHidden: item.hide ?? false,
                options: (item.options ?? []).map { option in
                    RcloneOption(
                        name: option.name,
                        help: option.help ?? "",
                        type: option.type ?? "string",
                        defaultValue: option.defaultStr ?? "",
                        isRequired: option.required ?? false,
                        isPassword: option.isPassword ?? false,
                        isSensitive: option.sensitive ?? false,
                        isAdvanced: option.advanced ?? false,
                        isHidden: (option.hide ?? 0) != 0,
                        isExclusive: option.exclusive ?? false,
                        provider: option.provider ?? "",
                        choices: (option.examples ?? []).map {
                            RcloneOption.Choice(value: $0.value, help: $0.help ?? "",
                                                provider: $0.provider ?? "")
                        })
                })
        }
    }

    // MARK: - Что показывать

    /// У этих в окне «Новое подключение» своя плитка: облака — входом в браузере, серверы —
    /// привычной формой с адресом. Второй путь к тому же самому только путал бы.
    static let ownTiles: Set<String> =
        Set(RcloneCloudService.popular.map(\.type)).union(["ftp", "sftp", "smb", "webdav", "s3"])

    /// Не облака: папка на этом же Mac и хранилище в памяти.
    private static let notClouds: Set<String> = ["local", "memory"]

    /// Ключи своего приложения у службы — для тех, кто его завёл. В простой форме им не место.
    private static let appKeys: Set<String> = ["client_id", "client_secret"]

    /// Что предлагать как «другое облако»: без тех, у кого в окне своя плитка, и без
    /// служебных обёрток (шифрование, объединение, псевдоним) — это не облака.
    static func offered(_ all: [RcloneBackend]) -> [RcloneBackend] {
        all.filter { backend in
            guard !backend.isHidden, !ownTiles.contains(backend.name),
                  !notClouds.contains(backend.name) else { return false }
            // Обёртка узнаётся по полю «над каким хранилищем работать».
            return !backend.options.contains { $0.name == "remote" || $0.name == "upstreams" }
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Поиск по списку: по названию и по имени у rclone.
    static func search(_ list: [RcloneBackend], _ text: String) -> [RcloneBackend] {
        let wanted = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return list }
        return list.filter {
            $0.title.lowercased().contains(wanted) || $0.name.lowercased().contains(wanted)
        }
    }

    /// Подходит ли поле (или вариант) с такой пометкой выбранному поставщику.
    ///
    /// Пометка — список через запятую; с «!» впереди — «всем, кроме этих».
    static func matches(filter: String, provider: String) -> Bool {
        guard !filter.isEmpty else { return true }
        let negated = filter.hasPrefix("!")
        let names = (negated ? String(filter.dropFirst()) : filter)
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return names.contains(provider) != negated
    }

    private static func isSimple(_ option: RcloneOption) -> Bool {
        !option.isAdvanced && !option.isHidden && !appKeys.contains(option.name)
    }

    /// Поля формы при уже выбранных значениях.
    static func fields(of backend: RcloneBackend, values: [String: String]) -> [RcloneOption] {
        let provider = values["provider"] ?? ""
        return backend.options.filter {
            isSimple($0) && matches(filter: $0.provider, provider: provider)
        }
    }

    /// Варианты поля, подходящие выбранному поставщику.
    static func choices(of option: RcloneOption, values: [String: String]) -> [RcloneOption.Choice] {
        let provider = values["provider"] ?? ""
        return option.choices.filter { matches(filter: $0.provider, provider: provider) }
    }

    /// С чем форма открывается.
    static func initialValues(of backend: RcloneBackend) -> [String: String] {
        var values: [String: String] = [:]
        for option in backend.options where isSimple(option) && values[option.name] == nil {
            // Поставщик выбирается сразу: от него зависит, какие поля вообще показать.
            if option.name == "provider", option.defaultValue.isEmpty, let first = option.choices.first {
                values[option.name] = first.value
            } else {
                values[option.name] = option.defaultValue
            }
        }
        return values
    }

    /// Значение поля так, как оно уйдёт rclone. Пароль — как набран: пробел в нём может
    /// быть его частью.
    private static func value(of option: RcloneOption, in values: [String: String]) -> String {
        let raw = values[option.name] ?? ""
        return option.isPassword ? raw : raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Обязательные поля, которые остались пустыми.
    static func missing(in backend: RcloneBackend, values: [String: String]) -> [RcloneOption] {
        fields(of: backend, values: values).filter { $0.isRequired && value(of: $0, in: values).isEmpty }
    }

    /// Что отдать rclone: только заполненное и отличное от умолчания.
    static func parameters(of backend: RcloneBackend, values: [String: String]) -> [String: String] {
        var parameters: [String: String] = [:]
        for option in fields(of: backend, values: values) {
            let value = value(of: option, in: values)
            if !value.isEmpty, value != option.defaultValue { parameters[option.name] = value }
        }
        return parameters
    }

    /// То из `parameters`, что можно показать в аргументах процесса входа через браузер:
    /// ни паролей, ни имён входа.
    static func openParameters(of backend: RcloneBackend, values: [String: String]) -> [String: String] {
        let all = parameters(of: backend, values: values)
        var open: [String: String] = [:]
        for option in fields(of: backend, values: values)
        where !option.isPassword && !option.isSensitive {
            if let value = all[option.name] { open[option.name] = value }
        }
        return open
    }

    // MARK: - Имена и подписи

    /// Короткое имя для подключения: у rclone в имени хранилища нельзя ни запятых, ни скобок,
    /// а «Koofr, Digi Storage and other Koofr-compatible storage providers» и не имя вовсе.
    static func connectionName(for backend: RcloneBackend) -> String {
        var title = backend.title
        for stop in [",", " ("] {
            if let cut = title.range(of: stop) { title = String(title[..<cut.lowerBound]) }
        }
        let name = cleanName(title)
        return name.isEmpty ? cleanName(backend.name) : name
    }

    /// Привести введённое человеком имя к тому, что rclone примет: буквы, цифры, пробел и
    /// «_ - . + @»; не с минуса и без пробелов по краям.
    static func cleanName(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-.+@ "))
        let kept = String(String.UnicodeScalarView(text.unicodeScalars.map {
            allowed.contains($0) ? $0 : " "
        }))
        var name = kept.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        while name.hasPrefix("-") || name.hasPrefix(" ") { name.removeFirst() }
        return name
    }

    private static let labelKeys: [String: String] = [
        "user": "rclone.field.user", "username": "rclone.field.user",
        "email": "rclone.field.email", "apple_id": "rclone.field.appleID",
        "pass": "rclone.field.password", "password": "rclone.field.password",
        "host": "rclone.field.host", "port": "rclone.field.port", "url": "rclone.field.url",
        "endpoint": "rclone.field.endpoint", "region": "rclone.field.region",
        "provider": "rclone.field.provider", "key": "rclone.field.key",
        "api_key": "rclone.field.apiKey", "account": "rclone.field.account",
        "token": "rclone.field.token"
    ]

    /// Подпись поля: знакомые — по-русски, остальные — как у rclone, только читаемо.
    static func label(for option: RcloneOption) -> String {
        if option.name == "2fa" {
            // Одно имя — два смысла: у одних это сам код, у других — «защита включена».
            return L(option.type == "bool" ? "rclone.field.twoFactorOn" : "rclone.field.twoFactor")
        }
        if let key = labelKeys[option.name] { return L(key) }
        let words = option.name.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    // MARK: - Чтение у самого rclone

    private static let lock = NSLock()
    private static var loaded: [String: [RcloneBackend]] = [:]

    /// Спросить список у встроенного rclone. Читается раз за запуск: программа та же.
    static func load(binary: String? = RcloneDaemon.binaryPath()) async throws -> [RcloneBackend] {
        guard let binary else {
            throw RemoteFileSystemError.connectionFailed(
                L("rclone.error.notInstalled", RcloneDaemon.installHint))
        }
        lock.lock()
        let ready = loaded[binary]
        lock.unlock()
        if let ready {
            // Названия кладутся и здесь: настройки программы могли сбросить посреди работы.
            rememberTitles(of: ready)
            return ready
        }

        let data: Data = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: binary)
                // Пустой путь настройки: описание хранилищ от неё не зависит, а настройку
                // человека (она бывает под паролем) этот вызов тогда не трогает вовсе.
                task.arguments = ["config", "providers", "--config", ""]
                let output = Pipe()
                task.standardOutput = output
                task.standardError = FileHandle.nullDevice
                task.standardInput = FileHandle.nullDevice
                do {
                    try task.run()
                } catch {
                    continuation.resume(throwing: RemoteFileSystemError.connectionFailed(
                        L("rclone.error.cannotStart", error.localizedDescription)))
                    return
                }
                // Читать до конца раньше, чем ждать выхода: описание — мегабайт, труба
                // вмещает куда меньше, и rclone замер бы на записи.
                let data = output.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                continuation.resume(returning: data)
            }
        }

        let list = parse(data)
        guard !list.isEmpty else {
            throw RemoteFileSystemError.operationFailed(L("rclone.other.noList"))
        }
        lock.lock()
        loaded[binary] = list
        lock.unlock()
        rememberTitles(of: list)
        return list
    }

    // MARK: - Названия для уже заведённых подключений

    /// Где между запусками лежат названия служб. Проверки подставляют своё имя.
    static var titlesKey = "fcxl.rclone.backendTitles"

    /// Список подключений рисуется сразу, а описание rclone читается четверть секунды и
    /// только когда открыли «Другое облако». Поэтому названия запоминаются: иначе Mega в
    /// списке звалась бы «rclone».
    private static func rememberTitles(of list: [RcloneBackend]) {
        var titles: [String: String] = [:]
        for backend in list { titles[backend.name] = connectionName(for: backend) }
        UserDefaults.standard.set(titles, forKey: titlesKey)
    }

    /// Как зовётся служба с таким именем у rclone — для списка подключений.
    static func rememberedTitle(forType type: String) -> String? {
        guard !type.isEmpty else { return nil }
        let titles = UserDefaults.standard.dictionary(forKey: titlesKey) as? [String: String]
        return titles?[type]
    }
}

import AppKit
import Foundation

/// «Другое облако»: человек выбирает хранилище из списка rclone, заполняет его поля — и оно
/// подключается. Здесь вся логика шага; рисует его `OtherCloudView`.
@MainActor
final class OtherCloudModel: ObservableObject {

    enum Stage: Equatable {
        /// Список хранилищ ещё читается.
        case loading
        /// Список: выбрать хранилище.
        case list
        /// Форма выбранного хранилища.
        case form
        /// rclone задал вопрос, на который может ответить только человек.
        case question(RcloneQuestion)
        /// Ждём, пока человек разрешит доступ в браузере.
        case browser
        /// Проверяем, что хранилище открывается.
        case checking
    }

    /// Всё, что делается руками rclone. Отдельным предметом — чтобы логику шага можно было
    /// проверить без rclone, сети и браузера.
    struct Engine {
        var catalog: () async throws -> [RcloneBackend]
        var takenNames: () async -> [String]
        var setUp: (_ name: String, _ type: String, _ parameters: [String: String],
                    _ reply: (state: String, result: String)?) async throws -> RcloneSetupTurn
        var authorize: (_ backend: RcloneBackend, _ open: [String: String],
                        _ onLink: @escaping (URL) -> Void) async throws -> String
        var verify: (_ name: String) async throws -> Void
        var delete: (_ name: String) async -> Void
    }

    @Published private(set) var stage: Stage = .loading
    @Published private(set) var backends: [RcloneBackend] = []
    @Published var query = ""
    @Published private(set) var chosen: RcloneBackend?
    /// Под каким именем подключение будет в списке.
    @Published var name = ""
    @Published var values: [String: String] = [:]
    /// Ответ на вопрос rclone.
    @Published var reply = ""
    /// Ссылка, открытая в браузере, — чтобы её можно было открыть ещё раз или скопировать.
    @Published private(set) var link: URL?
    @Published private(set) var trouble: String?
    /// Идёт разговор с rclone: кнопки ждут.
    @Published private(set) var working = false

    /// Хранилище заведено и открывается: его имя и вид.
    var onDone: ((String, RcloneBackend) -> Void)?
    /// Открыть ссылку в браузере. Проверки подставляют своё: настоящий браузер им трогать нельзя.
    var openLink: (URL) -> Void = { NSWorkspace.shared.open($0) }

    private let engine: Engine
    private(set) var loading: Task<Void, Never>?
    private(set) var naming: Task<Void, Never>?
    private(set) var work: Task<Void, Never>?

    init(engine: Engine) {
        self.engine = engine
    }

    /// Список с учётом поиска.
    var shown: [RcloneBackend] { RcloneBackendCatalog.search(backends, query) }

    /// Поля формы выбранного хранилища.
    var fields: [RcloneOption] {
        chosen.map { RcloneBackendCatalog.fields(of: $0, values: values) } ?? []
    }

    /// Можно ли нажать «Подключить» / «Далее».
    var canSubmit: Bool {
        guard !working else { return false }
        switch stage {
        case .form, .question: return true
        case .loading, .list, .browser, .checking: return false
        }
    }

    // MARK: - Список

    func load() {
        trouble = nil
        stage = .loading
        loading = Task { [weak self, engine] in
            do {
                let list = try await engine.catalog()
                guard let self, !Task.isCancelled else { return }
                self.backends = list
                self.stage = .list
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.backends = []
                self.stage = .list
                self.trouble = Self.text(of: error)
            }
        }
    }

    func choose(_ backend: RcloneBackend) {
        chosen = backend
        values = RcloneBackendCatalog.initialValues(of: backend)
        trouble = nil
        stage = .form

        // Имя — сразу, а свободно ли оно, выясняется следом: ради этого поднимается rclone,
        // и ждать его с пустой формой незачем.
        let base = RcloneBackendCatalog.connectionName(for: backend)
        name = base
        naming = Task { [weak self, engine] in
            let taken = await engine.takenNames()
            guard let self, !Task.isCancelled, self.chosen == backend, self.name == base else { return }
            self.name = RcloneCloudSetup.freeName(basedOn: base, among: taken)
        }
    }

    // MARK: - Подключение

    /// Хранилище, которое сейчас заводится.
    private struct Attempt {
        let name: String
        let backend: RcloneBackend
        var parameters: [String: String]
        /// За пропуском уже ходили: второй раз в браузер не ведём.
        var authorized = false
        /// На чём rclone ждёт ответа человека.
        var state = ""
    }

    private var attempt: Attempt?
    /// Имя, под которым rclone уже что-то записал: не дошли до конца — это надо убрать.
    private var created: String?

    func submit() {
        guard canSubmit else { return }
        switch stage {
        case .form:
            start()
        case .question(let question):
            answer(question)
        case .loading, .list, .browser, .checking:
            break
        }
    }

    private func start() {
        guard let backend = chosen else { return }
        let wanted = RcloneBackendCatalog.cleanName(name)
        guard !wanted.isEmpty else {
            trouble = L("rclone.other.needName")
            return
        }
        let missing = RcloneBackendCatalog.missing(in: backend, values: values)
        guard missing.isEmpty else {
            trouble = L("rclone.other.fillIn",
                        missing.map(RcloneBackendCatalog.label(for:)).joined(separator: ", "))
            return
        }
        let parameters = RcloneBackendCatalog.parameters(of: backend, values: values)

        run { [engine] model in
            // Заведение под занятым именем молча перезаписало бы чужое хранилище.
            let taken = await engine.takenNames()
            guard !taken.contains(wanted) else {
                model.trouble = L("rclone.other.nameTaken", wanted)
                return nil
            }
            model.attempt = Attempt(name: wanted, backend: backend, parameters: parameters)
            // rclone пишет хранилище в настройку раньше, чем задаёт вопросы.
            model.created = wanted
            return try await engine.setUp(wanted, backend.name, parameters, nil)
        }
    }

    private func answer(_ question: RcloneQuestion) {
        guard let attempt else { return }
        let result = question.isPassword ? reply : reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(question.isRequired && result.isEmpty) else {
            trouble = L("rclone.other.needAnswer")
            return
        }
        run { [engine] _ in
            try await engine.setUp(attempt.name, attempt.backend.name, attempt.parameters,
                                   (attempt.state, result))
        }
    }

    /// Вести разговор с rclone от первого хода до места, где снова нужен человек.
    ///
    /// - first: первый ход; nil — начинать не с чего (причина уже показана).
    private func run(_ first: @escaping (OtherCloudModel) async throws -> RcloneSetupTurn?) {
        trouble = nil
        working = true
        work = Task { [weak self, engine] in
            guard let self else { return }
            defer { self.working = false }
            do {
                guard var turn = try await first(self) else { return }
                while true {
                    try Task.checkCancellation()
                    guard var attempt = self.attempt else { return }
                    switch turn {
                    case .done:
                        self.stage = .checking
                        try await engine.verify(attempt.name)
                        try Task.checkCancellation()
                        self.created = nil
                        self.attempt = nil
                        self.onDone?(attempt.name, attempt.backend)
                        return

                    case .browser:
                        // Пропуск уже отдан, а rclone снова зовёт в браузер: не принял.
                        guard !attempt.authorized else {
                            throw RemoteFileSystemError.authenticationFailed(L("rclone.error.noToken"))
                        }
                        self.stage = .browser
                        let open = RcloneBackendCatalog.openParameters(of: attempt.backend, values: self.values)
                        let token = try await engine.authorize(attempt.backend, open) { [weak self] url in
                            Task { @MainActor in
                                self?.link = url
                                self?.openLink(url)
                            }
                        }
                        try Task.checkCancellation()
                        self.link = nil
                        self.stage = .checking
                        attempt.authorized = true
                        attempt.parameters["token"] = token
                        self.attempt = attempt
                        // С пропуском разговор начинается заново: теперь rclone о браузере
                        // не спросит.
                        turn = try await engine.setUp(attempt.name, attempt.backend.name,
                                                      attempt.parameters, nil)

                    case .ask(let question, let state, let complaint):
                        attempt.state = state
                        self.attempt = attempt
                        self.reply = question.defaultValue
                        self.trouble = complaint.isEmpty ? nil : complaint
                        self.stage = .question(question)
                        return
                    }
                }
            } catch {
                // Человек ушёл сам — убирает за собой тот, кто уводил (`back`, `cancel`).
                if error is CancellationError || Task.isCancelled { return }
                if case RemoteFileSystemError.transferCancelled = error { return }
                await self.cleanUp()
                self.link = nil
                self.stage = .form
                self.trouble = Self.text(of: error)
            }
        }
    }

    /// Убрать начатое, но не доведённое до конца хранилище.
    private func cleanUp() async {
        attempt = nil
        guard let name = created else { return }
        created = nil
        await engine.delete(name)
    }

    /// Снять идущий разговор и убрать начатое.
    private func abandon() {
        let running = work
        running?.cancel()
        attempt = nil
        link = nil
        guard let name = created else { return }
        created = nil
        work = Task { [engine] in
            // Сначала дождаться снятого разговора: иначе он дописал бы хранилище уже
            // после того, как его убрали.
            await running?.value
            await engine.delete(name)
        }
    }

    // MARK: - Уход

    /// «Назад». false — возвращаться некуда: уходим к плиткам.
    func back() -> Bool {
        switch stage {
        case .loading, .list:
            loading?.cancel()
            return false
        case .form:
            naming?.cancel()
            chosen = nil
            trouble = nil
            stage = .list
            return true
        case .question, .browser, .checking:
            abandon()
            trouble = nil
            stage = .form
            return true
        }
    }

    /// Окно закрывают: всё снять и убрать за собой.
    func cancel() {
        loading?.cancel()
        naming?.cancel()
        abandon()
    }

    private static func text(of error: Error) -> String {
        (error as? RemoteFileSystemError)?.errorDescription ?? error.localizedDescription
    }
}

extension OtherCloudModel.Engine {
    /// Настоящий rclone программы.
    static let live = real()

    /// Настоящий rclone. Помощник и путь к программе подставляют проверки: у них свой
    /// rclone со своей настройкой, настройку человека они не трогают.
    static func real(daemon: RcloneDaemon = .shared,
                     binary: String? = RcloneDaemon.binaryPath()) -> OtherCloudModel.Engine {
        OtherCloudModel.Engine(
            catalog: { RcloneBackendCatalog.offered(try await RcloneBackendCatalog.load(binary: binary)) },
            takenNames: { (try? await RcloneRemoteFileSystem.availableRemotes(daemon: daemon)) ?? [] },
            setUp: { name, type, parameters, reply in
                try await RcloneCloudSetup.setUp(name: name, type: type, parameters: parameters,
                                                 reply: reply, daemon: daemon)
            },
            authorize: { backend, open, onLink in
                try await RcloneCloudSetup.authorize(
                    service: RcloneCloudService(type: backend.name, title: backend.title,
                                                icon: "cloud.fill", logo: "", tint: "",
                                                extras: open, flagPrefix: backend.prefix),
                    onLink: onLink)
            },
            verify: { try await RcloneCloudSetup.verify(name: $0, daemon: daemon) },
            delete: { try? await RcloneCloudSetup.deleteRemote(named: $0, daemon: daemon) })
    }
}

import AppKit
import ServiceManagement

/// Вторая программа — «Totum Drawer», выдвижная панель: где она лежит, как её зовут, как её
/// запустить, остановить и о чём попросить. Что это за программа — см. `AppMode`.
enum DrawerProgram {

    static let appName = "Totum Drawer.app"

    nonisolated static func appURL(host: URL) -> URL {
        host.appendingPathComponent(AppResources.nestedFolder).appendingPathComponent(appName)
    }

    nonisolated static func bundleID(hostID: String) -> String { hostID + ".drawer" }

    /// Идентификатор Totum по идентификатору его выдвижной панели.
    nonisolated static func hostID(drawerID: String) -> String? {
        drawerID.hasSuffix(".drawer") ? String(drawerID.dropLast(".drawer".count)) : nil
    }

    /// Идентификатор Totum — одинаково из обеих программ. У проверочной копии он свой, и её
    /// выдвижная панель говорит только с ней.
    static let hostBundleID: String = {
        let own = Bundle.main.bundleIdentifier ?? "com.fcxl.filecommander"
        guard AppMode.isDrawer else { return own }
        return Bundle(url: AppResources.hostAppURL)?.bundleIdentifier ?? hostID(drawerID: own) ?? own
    }()

    static var drawerBundleID: String { bundleID(hostID: hostBundleID) }

    static var appURL: URL { appURL(host: AppResources.hostAppURL) }

    /// Есть ли вторая программа в этой сборке (у запуска из-под сборки её нет).
    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: appURL.appendingPathComponent("Contents/Info.plist").path)
    }

    static var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: drawerBundleID)
    }

    static var isRunning: Bool { !running.isEmpty }

    // MARK: - Команды

    /// О чём Totum просит выдвижную панель. Уходит распределённым уведомлением: программы
    /// разные, общей памяти у них нет.
    enum Command: String {
        case quit, showSettings, toggle
        /// Правила для папок или выключатель фона изменились — перечитать (FolderRuleWatcher).
        case rulesChanged
        /// Только ключом запуска: попросить «Универсальный доступ» сразу (TrackpadGestures).
        case requestAccess

        nonisolated func name(hostID: String) -> Notification.Name {
            Notification.Name(hostID + ".drawer." + rawValue)
        }

        /// Ключ запуска с той же просьбой — когда программа ещё не запущена.
        var argument: String { "--fcxl-drawer-" + rawValue }
    }

    static func send(_ command: Command) {
        DistributedNotificationCenter.default().postNotificationName(
            command.name(hostID: hostBundleID), object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Слушать просьбы Totum — в самой выдвижной панели.
    static func observe(_ command: Command, handler: @escaping @MainActor () -> Void) {
        DistributedNotificationCenter.default().addObserver(
            forName: command.name(hostID: hostBundleID), object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { handler() } }
    }

    // MARK: - Запуск и остановка (из Totum)

    /// Запустить выдвижную панель, не выводя её вперёд.
    @MainActor
    static func launch(_ command: Command? = nil) {
        guard isInstalled else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        if let command { configuration.arguments = [command.argument] }
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
            if let error { NSLog("FCXL: выдвижная панель не запустилась — %@", error.localizedDescription) }
        }
    }

    /// Включить или выключить выдвижную панель. Флаг общий: его читают обе программы.
    @MainActor
    static func setEnabled(_ enabled: Bool) {
        SharedDefaults.host.set(enabled, forKey: DrawerSettings.enabledKey)
        if enabled {
            // Программа уже следит за папками без панели — ей сказать, а не запускать заново.
            if isRunning { send(.rulesChanged) } else { launch() }
        } else {
            send(disableCommand(rulesNeeded: FolderRuleBackground.neededNow))
        }
    }

    /// Панель выключили. Нужна программа автоматическим правилам — она остаётся без панели и
    /// значка; не нужна — выходит.
    nonisolated static func disableCommand(rulesNeeded: Bool) -> Command {
        rulesNeeded ? .rulesChanged : .quit
    }

    /// Выход программы панели отменили: в редакторе несохранённый текст, и человек ответил
    /// «Отмена» (UnsavedOnQuit). Панель остаётся — а значит, остаётся и включённой, даже если
    /// выходила она оттого, что её выключили: иначе её выключило бы снова первое же
    /// изменение настроек. У самого Totum такого выключателя нет.
    static func quitCancelled(isDrawer: Bool = AppMode.isDrawer, shared: UserDefaults = SharedDefaults.host) {
        guard isDrawer, !shared.bool(forKey: DrawerSettings.enabledKey) else { return }
        shared.set(true, forKey: DrawerSettings.enabledKey)
    }

    /// При запуске Totum: панель включена, а её программа не запущена — запустить. Запущена,
    /// но другой сборкой — перезапустить: Totum обновили и открыли заново, а панель, отдельная
    /// программа, так и работала бы прежней версией из памяти.
    @MainActor
    static func startIfEnabled() {
        // Нужна панели — или автоматическим правилам, которые следят за папками и без неё.
        guard FolderRuleBackground.programShouldRunNow, isInstalled else { return }
        if !isRunning {
            launch()
        } else if isStale(recordedBuild: recordedBuild(), ownBuild: APP_BUILD) {
            send(.quit)
            launchWhenGone()
        }
    }

    /// Выход панели может отменить человек (в её редакторе несохранённый текст) — тогда она
    /// остаётся как есть, а заново запускается при следующем запуске Totum.
    @MainActor
    private static func launchWhenGone(attempt: Int = 0) {
        if !isRunning { launch(); return }
        guard attempt < 240 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { launchWhenGone(attempt: attempt + 1) }
    }

    // MARK: - Сборка запущенной панели

    /// Программа панели при запуске пишет сюда свою сборку — в общие с Totum настройки.
    static let runningBuildKey = "fcxl.drawer.runningBuild"

    static func recordRunningBuild(_ build: Int = APP_BUILD, in defaults: UserDefaults = SharedDefaults.host) {
        defaults.set(build, forKey: runningBuildKey)
    }

    static func recordedBuild(in defaults: UserDefaults = SharedDefaults.host) -> Int? {
        defaults.object(forKey: runningBuildKey) as? Int
    }

    /// Панель не из той же сборки, что Totum. Нет записи — панель старше 1.27, тоже не та.
    nonisolated static func isStale(recordedBuild: Int?, ownBuild: Int) -> Bool {
        recordedBuild != ownBuild
    }

    /// Окно настроек выдвижной панели — её собственное.
    @MainActor
    static func showSettings() {
        if isRunning { send(.showSettings) } else { launch(.showSettings) }
    }

    /// Открыть сам Totum — из значка выдвижной панели.
    @MainActor
    static func openCommander() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: AppResources.hostAppURL, configuration: configuration,
                                           completionHandler: nil)
    }
}

/// Настройки, общие для Totum и его выдвижной панели: закладки, подключения, флаг «панель
/// включена». Лежат в наборе настроек Totum; выдвижная панель читает и пишет их там же.
enum SharedDefaults {
    /// Ключи, которые у выдвижной панели не свои, а общие с Totum.
    static let keys: Set<String> = FKeyModeManager.sharedKeys.union([   // кнопка «Fn» одна на обе программы
        "fcxl.remoteConnections", FavoriteFolders.key, DrawerSettings.enabledKey,
        DrawerProgram.runningBuildKey,
        // Правила для папок: следит за ними программа панели, и когда Totum закрыт.
        FolderRuleStore.defaultsKey, FolderRuleStore.backgroundKey,
        ImageConvertMemory.key,
    ])

    nonisolated(unsafe) static let host: UserDefaults = {
        guard AppMode.isDrawer else { return .standard }
        return UserDefaults(suiteName: DrawerProgram.hostBundleID) ?? .standard
    }()
}

/// Первый запуск выдвижной панели: её настройки начинаются с копии настроек Totum — тот же
/// вид, цвета, шрифт, — а дальше живут отдельно.
enum DrawerFirstRun {
    static let importedKey = "fcxl.drawer.importedHostSettings"

    /// Что перенести. Своё не затирается; общее не копируется — оно читается у Totum; места
    /// окон и системные записи — не настройки вида.
    nonisolated static func settingsToImport(host: [String: Any], own: [String: Any],
                                             shared: Set<String> = SharedDefaults.keys) -> [String: Any] {
        host.filter { key, _ in
            own[key] == nil && !shared.contains(key)
                && !key.hasPrefix("NS") && !key.hasPrefix("Apple") && !key.hasPrefix("com.apple.")
        }
    }

    /// Один раз, до того как что-либо прочитает настройки.
    static func importHostSettingsIfNeeded() {
        guard AppMode.isDrawer else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: importedKey) else { return }
        defaults.set(true, forKey: importedKey)
        let host = defaults.persistentDomain(forName: DrawerProgram.hostBundleID) ?? [:]
        let ownID = Bundle.main.bundleIdentifier ?? DrawerProgram.drawerBundleID
        let own = defaults.persistentDomain(forName: ownID) ?? [:]
        for (key, value) in settingsToImport(host: host, own: own) {
            defaults.set(value, forKey: key)
        }
    }
}

/// Запуск выдвижной панели при входе в систему. Записывает себя сама программа панели и
/// только по слову человека: это постоянная запись в системе.
enum DrawerLoginItem {
    enum State: Equatable {
        case on, off
        /// Записана, но человек должен разрешить её в Системных настройках ▸ Объекты входа.
        case needsApproval

        init(status: SMAppService.Status) {
            switch status {
            case .enabled: self = .on
            case .requiresApproval: self = .needsApproval
            default: self = .off
            }
        }
    }

    /// Чего хочет человек: запускать при входе или нет. Записи нет — ещё не спрашивали.
    static let wantedKey = "fcxl.drawer.launchAtLogin"

    static var wanted: Bool? { UserDefaults.standard.object(forKey: wantedKey) as? Bool }

    static var state: State { State(status: SMAppService.mainApp.status) }

    /// Решение человека: запомнить и выполнить. Ошибка — текстом.
    @discardableResult
    static func choose(_ enabled: Bool) -> String? {
        UserDefaults.standard.set(enabled, forKey: wantedKey)
        return set(enabled)
    }

    /// Панель выключили: запись входа снимается, желание остаётся — включат снова, вернётся.
    static func suspend() { set(false) }

    /// Панель запущена: человек хотел запуск при входе, а записи нет — вернуть её.
    static func resume() {
        if wanted == true, state == .off { set(true) }
    }

    /// Записать или снять. Ошибка — текстом, чтобы показать её в настройках.
    @discardableResult
    private static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else if SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            NSLog("FCXL: запуск при входе — %@", error.localizedDescription)
            return error.localizedDescription
        }
    }
}

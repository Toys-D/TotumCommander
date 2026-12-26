import AppKit

/// Сторож программы облака.
///
/// Папка облака в ~/Library/CloudStorage — витрина: файлы видны все, но большинство из них —
/// пустые «ярлыки», а настоящее содержимое приносит из интернета программа поставщика (Google
/// Drive, OneDrive, Dropbox, Box). Если программа не запущена, файл просить бесполезно: система
/// ждёт минуту и отвечает «Operation timed out». Сторож говорит, чьё это облако, стоит ли и
/// запущена ли его программа, будит её перед чтением и объясняет человеку словами, что случилось.
///
/// iCloud здесь ни при чём: его обслуживает сама macOS, своей программы у него нет.
enum CloudAppStatus {

    enum State: Equatable {
        /// Программа работает — файлы скачиваются.
        case running
        /// Программа стоит, но спит: её можно разбудить.
        case notRunning(appURL: URL)
        /// Программы на этом Mac нет — скачать файл некому.
        case notInstalled
    }

    /// Сколько ждать, пока разбуженная программа поднимется, прежде чем читать файл.
    static let launchWait: TimeInterval = 15

    // MARK: - Чьё облако

    /// Облако, которому принадлежит путь, — только то, у которого есть своя программа.
    static func provider(for path: String,
                         cloudStorageRoot: String = CloudStorageVolumes.root) -> CloudProvider? {
        let storage = PlainPath.of(cloudStorageRoot)
        let std = PlainPath.of(path)
        guard std.hasPrefix(storage + "/"),
              let folder = std.dropFirst(storage.count + 1).split(separator: "/").first,
              let provider = CloudProvider.match(folder: String(folder)),
              !provider.appNames.isEmpty
        else { return nil }
        return provider
    }

    // MARK: - Что с программой

    /// Где стоит программа поставщика, если стоит. Те же имена и то же место, что у меню
    /// глобуса (`CloudProvider.isInstalled`).
    static func installedAppURL(_ provider: CloudProvider) -> URL? {
        provider.appNames
            .map { URL(fileURLWithPath: "/Applications/\($0).app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Запущена ли программа, лежащая по этому адресу. Помощники внутри неё (у Google Drive —
    /// показ списка файлов) запущенной программой не считаются: у них свой адрес внутри пакета.
    static func isRunning(_ appURL: URL) -> Bool {
        let wanted = appURL.resolvingSymlinksInPath().standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.contains {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == wanted
        }
    }

    static func state(of provider: CloudProvider,
                      installedApp: (CloudProvider) -> URL? = installedAppURL,
                      running: (URL) -> Bool = isRunning) -> State {
        guard let app = installedApp(provider) else { return .notInstalled }
        return running(app) ? .running : .notRunning(appURL: app)
    }

    /// Файл (или папка) — пустой «ярлык»: содержимого на Mac нет, его надо скачивать.
    /// Спрашивает только сведения о файле — скачивания это не будит.
    static func isDataless(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return isDataless(flags: info.st_flags)
    }

    /// То же по уже прочитанным сведениям о файле.
    static func isDataless(flags: UInt32) -> Bool { flags & dataless != 0 }

    /// SF_DATALESS из <sys/stat.h>: «содержимое не на этом диске».
    private static let dataless: UInt32 = 0x4000_0000

    // MARK: - Разбудить

    /// Запустить программу тихо (без окна, только значок в строке меню) и подождать, пока она
    /// поднимется. Не вышло — не беда: чтение само скажет, что не так.
    @MainActor
    static func launchAndWait(_ appURL: URL) async {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        let deadline = Date().addingTimeInterval(launchWait)
        while !isRunning(appURL), Date() < deadline {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// Перед чтением файлов: спящие программы облаков разбудить. Вернуть облако, программы
    /// которого нет, а файл из него на Mac не сохранён, — тогда читать бесполезно, и человеку
    /// надо сразу это сказать, а не держать его минуту в ожидании.
    static func prepare(paths: [String],
                        cloudStorageRoot: String = CloudStorageVolumes.root,
                        stateOf: (CloudProvider) -> State = { state(of: $0) },
                        isDataless: (String) -> Bool = isDataless,
                        launch: (URL) async -> Void = { await launchAndWait($0) }) async -> CloudProvider? {
        var seen: [CloudProvider: State] = [:]
        for path in paths {
            guard let provider = provider(for: path, cloudStorageRoot: cloudStorageRoot) else { continue }
            let current: State
            if let known = seen[provider] {
                current = known
            } else {
                current = stateOf(provider)
                seen[provider] = current
                if case .notRunning(let app) = current { await launch(app) }
            }
            if current == .notInstalled, isDataless(path) { return provider }
        }
        return nil
    }

    /// Перед копированием или переносом: то же, что `prepare`, а если программы нет — спросить
    /// «Установить?» и остановить операцию (установка — дело долгое, копировать потом заново).
    static func prepareForTransfer(_ paths: [String]) async throws {
        guard let missing = await prepare(paths: paths) else { return }
        let name = missing.title
        let install = DialogService.blockingDialogOnMain {
            DialogService.shared.showConfirmationCustom(
                title: L("cloud.app.missing.title", name),
                message: L("cloud.app.missing.message", name, name),
                confirmTitle: L("cloud.app.install", name),
                cancelTitle: L("button.cancel"))
        }
        if install {
            await MainActor.run { CloudPlaces.activate(missing, placement: .menuInstall) }
        }
        throw CocoaError(.userCancelled)
    }

    // MARK: - Сказать словами

    /// Ошибки, которыми кончается неудачное скачивание из облака.
    private static let downloadFailures: Set<Int32> = [
        ETIMEDOUT, EAGAIN, EIO, EDEADLK, ENETDOWN, ENETUNREACH, ENOTCONN, ECONNRESET, EHOSTUNREACH
    ]

    /// Понятная причина вместо «Operation timed out» — для файла из облака, который не удалось
    /// скачать. Для всего остального — nil: своя причина остаётся своей.
    static func reason(code: Int32, path: String,
                       cloudStorageRoot: String = CloudStorageVolumes.root,
                       stateOf: (CloudProvider) -> State = { state(of: $0) }) -> String? {
        guard downloadFailures.contains(code),
              let provider = provider(for: path, cloudStorageRoot: cloudStorageRoot) else { return nil }
        return reason(provider, state: stateOf(provider))
    }

    private static func reason(_ provider: CloudProvider, state: State) -> String {
        let name = provider.title
        switch state {
        case .running:      return L("cloud.app.reason.timedOut", name, name)
        case .notRunning:   return L("cloud.app.reason.notRunning", name, name)
        case .notInstalled: return L("cloud.app.reason.notInstalled", name, name)
        }
    }

    /// Текст ошибки чтения файла для человека: у файла из облака — что случилось и что делать,
    /// у остальных — как был.
    static func describe(_ error: Error, path: String,
                         cloudStorageRoot: String = CloudStorageVolumes.root,
                         stateOf: (CloudProvider) -> State = { state(of: $0) }) -> String {
        guard let provider = provider(for: path, cloudStorageRoot: cloudStorageRoot) else {
            return error.localizedDescription
        }
        let name = (path as NSString).lastPathComponent
        let state = stateOf(provider)
        if let code = posixCode(of: error) {
            guard downloadFailures.contains(code) else { return error.localizedDescription }
        } else if state == .running {
            // Причина без номера при работающей программе — не наша догадка, оставить как есть.
            return error.localizedDescription
        }
        return L("cloud.app.fileReason", name, reason(provider, state: state))
    }

    /// Номер ошибки POSIX: сам по себе или внутри обёртки Cocoa.
    private static func posixCode(of error: Error) -> Int32? {
        var current: NSError? = error as NSError
        while let e = current {
            if e.domain == NSPOSIXErrorDomain { return Int32(e.code) }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    // MARK: - Когда будить самим

    /// Будить программу самим — только когда панель ВОШЛА в облако. Если человек закрыл
    /// программу, пока стоит в её папке, ходьба по подпапкам не запускает её снова: полоска
    /// скажет, что она не запущена, и даст кнопку.
    static func shouldLaunchOnEntry(into provider: CloudProvider?, from previous: CloudProvider?,
                                    state: State?) -> Bool {
        guard let provider, provider != previous, case .notRunning = state else { return false }
        return true
    }
}

/// Что сказать полоской над списком, когда панель стоит в облаке.
enum CloudAppBannerStatus: Equatable {
    case hidden
    /// Будим программу — пара секунд.
    case launching(CloudProvider)
    /// Программа не запущена (человек её закрыл) — кнопка «Запустить».
    case stopped(CloudProvider)
    /// Программы нет — кнопка «Установить».
    case notInstalled(CloudProvider)

    static func of(provider: CloudProvider?, state: CloudAppStatus.State?,
                   launching: Bool, dismissed: Bool) -> CloudAppBannerStatus {
        guard let provider, let state, !dismissed else { return .hidden }
        switch state {
        case .running:      return .hidden
        case .notRunning:   return launching ? .launching(provider) : .stopped(provider)
        case .notInstalled: return .notInstalled(provider)
        }
    }
}

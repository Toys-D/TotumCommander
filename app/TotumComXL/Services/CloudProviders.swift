import AppKit
import Foundation

/// Облака, которые умеет показывать полоса томов: iCloud Drive (системный) и облака,
/// подключаемые их родными программами через File Provider (Google Drive for desktop,
/// OneDrive, Dropbox). Подключённое стоит в полосе, остальное — в меню сети, откуда его
/// можно подключить или вернуть после извлечения.
enum CloudProvider: String, CaseIterable, Identifiable {
    case icloud, googleDrive, oneDrive, dropbox, box, pCloud, yandexDisk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icloud:      return "iCloud Drive"
        case .googleDrive: return "Google Drive"
        case .oneDrive:    return "OneDrive"
        case .dropbox:     return "Dropbox"
        case .box:         return "Box"
        case .pCloud:      return "pCloud"
        case .yandexDisk:  return "Яндекс Диск"
        }
    }

    var icon: String { self == .icloud ? "icloud" : "cloud" }

    /// Фирменный логотип из ресурсов (те же, что у плиток менеджера подключений); у iCloud
    /// системный значок.
    var logo: NSImage? {
        let name: String
        switch self {
        case .icloud:      return nil
        case .googleDrive: name = "cloud-drive"
        case .oneDrive:    name = "cloud-onedrive"
        case .dropbox:     name = "cloud-dropbox"
        case .box:         name = "cloud-box"
        case .pCloud:      name = "cloud-pcloud"
        case .yandexDisk:  name = "cloud-yandex"
        }
        return CloudLogos.image(named: name)
    }

    /// Начала имён папки в ~/Library/CloudStorage: «GoogleDrive-почта», «OneDrive-Personal»,
    /// «Box-Box». У pCloud и Яндекса имена точно не известны — перечислены вероятные.
    var folderPrefixes: [String] {
        switch self {
        case .icloud:      return []
        case .googleDrive: return ["GoogleDrive"]
        case .oneDrive:    return ["OneDrive"]
        case .dropbox:     return ["Dropbox"]
        case .box:         return ["Box"]
        case .pCloud:      return ["pCloud"]
        case .yandexDisk:  return ["Yandex", "YandexDisk", "Яндекс"]
        }
    }

    /// Где ещё может лежать диск поставщика, если он подключает его не через CloudStorage.
    /// pCloud Drive монтирует свой том (pCloudFS) в /Volumes — такой том полоса показывает
    /// как обычный диск, а здесь он нужен, чтобы pCloud считался подключённым и не звал
    /// «войти» из меню. Яндекс Диск кладёт папку в домашнюю («~» — домашняя папка).
    var extraPaths: [String] {
        switch self {
        case .pCloud:     return ["/Volumes/pCloud Drive", "~/pCloud Drive", "~/pCloudDrive"]
        case .yandexDisk: return ["~/Yandex.Disk.localized", "~/Yandex.Disk", "~/Яндекс.Диск"]
        default:          return []
        }
    }

    /// Возможные имена программы поставщика в /Applications.
    var appNames: [String] {
        switch self {
        case .icloud:      return []
        case .googleDrive: return ["Google Drive"]
        case .oneDrive:    return ["OneDrive"]
        case .dropbox:     return ["Dropbox"]
        case .box:         return ["Box"]
        case .pCloud:      return ["pCloud Drive"]
        case .yandexDisk:  return ["Yandex Disk", "Яндекс Диск", "Yandex.Disk"]
        }
    }

    /// Прямой адрес установщика у поставщика (проверены 2026-09-25), если он есть.
    var installerURL: URL? {
        switch self {
        case .googleDrive: return URL(string: "https://dl.google.com/drive-file-stream/GoogleDrive.dmg")
        case .oneDrive:    return URL(string: "https://go.microsoft.com/fwlink/?linkid=823060")
        case .dropbox:     return URL(string: "https://www.dropbox.com/download?full=1&plat=mac")
        case .box:         return URL(string: "https://e3.boxcdn.net/desktop/releases/mac/BoxDrive.pkg")
        default:           return nil
        }
    }

    /// Как назвать скачанный установщик в «Загрузках».
    var installerFileName: String {
        switch self {
        case .googleDrive: return "GoogleDrive.dmg"
        case .oneDrive:    return "OneDrive.pkg"
        case .dropbox:     return "DropboxInstaller.dmg"
        case .box:         return "BoxDrive.pkg"
        default:           return "\(title).dmg"
        }
    }

    /// Чьё имя должно стоять в подписи разработчика на установщике.
    var signer: String {
        switch self {
        case .icloud:      return "Apple"
        case .googleDrive: return "Google"
        case .oneDrive:    return "Microsoft"
        case .dropbox:     return "Dropbox"
        case .box:         return "Box"
        case .pCloud:      return "pCloud"
        case .yandexDisk:  return "Yandex"
        }
    }

    /// Страница загрузки — когда прямого адреса нет.
    var downloadPage: URL? {
        switch self {
        case .icloud:      return nil
        case .googleDrive: return URL(string: "https://www.google.com/drive/download/")
        case .oneDrive:    return URL(string: "https://www.microsoft.com/microsoft-365/onedrive/download")
        case .dropbox:     return URL(string: "https://www.dropbox.com/install")
        case .box:         return URL(string: "https://www.box.com/resources/downloads")
        case .pCloud:      return URL(string: "https://www.pcloud.com/how-to-install-pcloud-drive-mac-os.html?download=mac")
        case .yandexDisk:  return URL(string: "https://360.yandex.com/disk/download/")
        }
    }

    /// Какому облаку принадлежит папка из CloudStorage. У Apple в имени неразрывный пробел
    /// («iCloud\u{00A0}Drive-…»), потому iCloud узнаётся по началу без учёта регистра.
    static func match(folder name: String) -> CloudProvider? {
        if name.lowercased().hasPrefix("icloud") { return .icloud }
        return allCases.first { p in
            p.folderPrefixes.contains { name == $0 || name.hasPrefix($0 + "-") || name.hasPrefix($0 + " ") }
        }
    }

    var isInstalled: Bool {
        if appNames.isEmpty { return true }
        return appNames.contains { FileManager.default.fileExists(atPath: "/Applications/\($0).app") }
    }

    /// Где диск поставщика сейчас: папка в CloudStorage или один из запасных путей.
    func connectedPath(cloudStorage: [CloudStorageVolumes.Volume],
                       home: String = NSHomeDirectory(),
                       exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? {
        if let folder = cloudStorage.first(where: { $0.provider == self }) { return folder.path }
        return extraPaths.map { $0.replacingOccurrences(of: "~", with: home) }.first(where: exists)
    }
}

/// Где облаку место: в полосе или в меню сети, и почему.
enum CloudPlacement: Equatable {
    /// В полосе, открывается по этому пути.
    case bar(path: String)
    /// В меню: подключено, но убрано человеком; вернётся по щелчку.
    case menuHidden(path: String)
    /// В меню: программа стоит, но входа нет — по щелчку запускается программа.
    case menuSignIn
    /// В меню: программы нет — по щелчку предлагается её взять.
    case menuInstall
    /// В меню: iCloud Drive выключен — по щелчку открываются Системные настройки.
    case menuSystemSettings
}

/// Аккаунт облака: один вход в него.
struct CloudAccount: Equatable {
    enum Source: Equatable {
        /// Через программу облака: папка на диске. `hidden` — убрана с полосы дисков.
        case folder(path: String, hidden: Bool)
        /// Через браузер: подключение из списка «Подключений».
        case connection(id: RemoteConnection.ID)
    }
    let title: String
    let source: Source
}

/// Строка облака в меню сети.
enum CloudMenuEntry: Equatable {
    /// Один аккаунт — щелчок открывает его.
    case open(CloudAccount)
    /// Несколько — стрелка со списком.
    case accounts([CloudAccount])
    /// Ни одного — «подключить…».
    case connect
    /// iCloud Drive выключен — в Системные настройки.
    case systemSettings
}

/// Облако, добавленное через «Другое облако…» (Mega, Koofr), — строка меню сети. Своего
/// поставщика в `CloudProvider` у него нет: ни программы, ни папки в CloudStorage, только
/// подключения.
struct OtherCloudEntry: Equatable {
    let title: String
    let icon: String
    /// Подключения этой службы: одно открывается щелчком, несколько — списком.
    let accounts: [CloudAccount]
}

/// Что выбрали в меню облаков.
enum CloudMenuAction: Equatable {
    case open(CloudAccount)
    /// Подключить облако или ещё один его аккаунт.
    case connect
    case systemSettings
}

enum CloudPlaces {
    static let hiddenKey = "fcxl.clouds.hidden"

    static var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: hiddenKey) }
    }

    /// Чем облако записано в списке убранных. Аккаунт в CloudStorage — именем своей папки:
    /// у облака их бывает несколько, и убирают их по одному. Остальное (iCloud, Яндекс в
    /// домашней) — именем поставщика. Старые записи — тоже имена поставщиков: облако,
    /// убранное целиком до появления аккаунтов, остаётся убранным со всеми аккаунтами.
    static func hiddenEntry(_ provider: CloudProvider, at path: String?) -> String {
        if let path, CloudStorageVolumes.isRoot(path) { return (PlainPath.of(path) as NSString).lastPathComponent }
        return provider.rawValue
    }

    static func hide(_ provider: CloudProvider, at path: String? = nil) {
        hidden.insert(hiddenEntry(provider, at: path))
    }

    static func isHidden(_ provider: CloudProvider, at path: String?, in entries: Set<String> = hidden) -> Bool {
        entries.contains(provider.rawValue) || entries.contains(hiddenEntry(provider, at: path))
    }

    /// Корень облака, в котором лежит путь: iCloud Drive, папка поставщика в CloudStorage или
    /// его папка в домашней (Яндекс Диск). nil — путь не в облаке. Только сравнение строк, без
    /// обращения к диску. Том в /Volumes (pCloud Drive) — не сюда: это обычный диск.
    static func root(containing path: String,
                     iCloudRoot: String = CloudStatusService.cloudDriveRoot,
                     cloudStorageRoot: String = CloudStorageVolumes.root,
                     home: String = NSHomeDirectory()) -> String? {
        let std = PlainPath.of(path)
        func holds(_ root: String) -> Bool { std == root || std.hasPrefix(root + "/") }
        let icloud = PlainPath.of(iCloudRoot)
        if holds(icloud) { return icloud }
        let storage = PlainPath.of(cloudStorageRoot)
        if std.hasPrefix(storage + "/"),
           let folder = std.dropFirst(storage.count + 1).split(separator: "/").first {
            return storage + "/" + folder
        }
        return CloudProvider.allCases.lazy
            .flatMap(\.extraPaths)
            .filter { $0.hasPrefix("~") }
            .map { PlainPath.of($0.replacingOccurrences(of: "~", with: home)) }
            .first(where: holds)
    }
    /// Вернуть облако в полосу. Было убрано целиком, а вернули один аккаунт — остальные его
    /// аккаунты остаются убранными, теперь каждый своей записью.
    static func show(_ provider: CloudProvider, at path: String? = nil,
                     cloudStorage: [CloudStorageVolumes.Volume]? = nil) {
        var entries = hidden
        let entry = hiddenEntry(provider, at: path)
        entries.remove(entry)
        if entry != provider.rawValue, entries.remove(provider.rawValue) != nil {
            for other in (cloudStorage ?? CloudStorageVolumes.volumes())
            where other.provider == provider && other.path != path {
                entries.insert(hiddenEntry(provider, at: other.path))
            }
        }
        hidden = entries
    }

    /// Меню облаков — по аккаунтам, а не по тому, стоит ли программа поставщика. Аккаунт —
    /// любой вход в облако: через его программу (папка на диске, на полосе или убранная с
    /// неё) и через браузер (подключение из списка). Один аккаунт открывается щелчком,
    /// несколько — списком, ни одного — «подключить…»: как именно, решают уже в окне
    /// подключения, там же и установка программы.
    static func menu(icloudAvailable: Bool,
                     cloudStorage: [CloudStorageVolumes.Volume] = CloudStorageVolumes.volumes(),
                     hidden: Set<String> = hidden,
                     connections: [RemoteConnection],
                     extraPath: (CloudProvider) -> String? = { $0.connectedPath(cloudStorage: []) }
    ) -> [(provider: CloudProvider, entry: CloudMenuEntry)] {
        CloudProvider.allCases.map { provider in
            if provider == .icloud {
                guard icloudAvailable else { return (provider, .systemSettings) }
                let root = CloudStatusService.cloudDriveRoot
                return (provider, .open(CloudAccount(
                    title: provider.title,
                    source: .folder(path: root, hidden: isHidden(provider, at: root, in: hidden)))))
            }
            var accounts = cloudStorage.filter { $0.provider == provider }.map {
                CloudAccount(title: $0.label,
                             source: .folder(path: $0.path, hidden: isHidden(provider, at: $0.path, in: hidden)))
            }
            // Диск поставщика не в CloudStorage (Яндекс — папкой в домашней, pCloud — томом).
            if accounts.isEmpty, let path = extraPath(provider) {
                accounts.append(CloudAccount(
                    title: provider.title,
                    source: .folder(path: path, hidden: isHidden(provider, at: path, in: hidden))))
            }
            accounts += connections
                .filter { $0.proto == .rclone && CloudAccountAdding.provider(forServiceType: $0.cloudService) == provider }
                .map { CloudAccount(title: $0.label, source: .connection(id: $0.id)) }
            switch accounts.count {
            case 0:  return (provider, .connect)
            case 1:  return (provider, .open(accounts[0]))
            default: return (provider, .accounts(accounts))
            }
        }
    }

    /// Облака из «Другого облака…» — те подключения, которых нет ни в одной строке `menu`:
    /// их службы среди известных поставщиков не числятся. По строке на службу, в порядке
    /// подключений. Название службы неизвестно — у каждого подключения своя строка с его
    /// именем: одно ли это облако, не узнать.
    static func otherClouds(connections: [RemoteConnection],
                            title: (String) -> String? = { RcloneBackendCatalog.rememberedTitle(forType: $0) }
    ) -> [OtherCloudEntry] {
        var rows: [(service: String?, entry: OtherCloudEntry)] = []
        for connection in connections where connection.proto == .rclone
            && CloudAccountAdding.provider(forServiceType: connection.cloudService) == nil {
            let account = CloudAccount(title: connection.label, source: .connection(id: connection.id))
            guard let known = title(connection.cloudService) else {
                rows.append((nil, OtherCloudEntry(title: connection.label, icon: connection.kindIcon, accounts: [account])))
                continue
            }
            if let row = rows.firstIndex(where: { $0.service == connection.cloudService }) {
                let entry = rows[row].entry
                rows[row].entry = OtherCloudEntry(title: entry.title, icon: entry.icon, accounts: entry.accounts + [account])
            } else {
                rows.append((connection.cloudService,
                             OtherCloudEntry(title: known, icon: connection.kindIcon, accounts: [account])))
            }
        }
        return rows.map(\.entry)
    }

    /// Щелчок по облаку в меню: вернуть в полосу, запустить программу для входа, предложить
    /// взять программу или открыть Системные настройки для iCloud.
    @MainActor
    static func activate(_ provider: CloudProvider, placement: CloudPlacement) {
        switch placement {
        case .bar(let path), .menuHidden(let path):
            show(provider, at: path)
        default:
            show(provider)
        }
        switch placement {
        case .bar, .menuHidden:
            break
        case .menuSignIn:
            if let appName = provider.appNames.first(where: {
                FileManager.default.fileExists(atPath: "/Applications/\($0).app") }) {
                NSWorkspace.shared.openApplication(
                    at: URL(fileURLWithPath: "/Applications/\(appName).app"),
                    configuration: NSWorkspace.OpenConfiguration())
            }
        case .menuInstall:
            if provider.installerURL != nil {
                Task { await CloudInstallerDownload.fetch(provider) }
            } else if let page = provider.downloadPage {
                NSWorkspace.shared.open(page)
            }
        case .menuSystemSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings?iCloud") {
                NSWorkspace.shared.open(url)
            }
        }
        NotificationCenter.default.post(name: .volumeBarNeedsRefresh, object: nil)
    }
}

/// Подключение облака и ещё одного его аккаунта. Два пути: через программу поставщика
/// (файлы можно держать на Mac; аккаунт сам появится в полосе отдельной кнопкой) или вход в
/// браузере (без программы; подключение ложится в «Подключения»). Оба — в окне «Новое
/// подключение», шагом после плитки облака.
enum CloudAccountAdding {
    /// У кого можно добавить аккаунт: все, кроме iCloud — у него одна учётная запись на Mac.
    static let providers: [CloudProvider] = CloudProvider.allCases.filter { $0 != .icloud }

    /// Та же служба в «Подключениях».
    static func service(for provider: CloudProvider) -> RcloneCloudService? {
        let type: String
        switch provider {
        case .icloud:      return nil
        case .googleDrive: type = "drive"
        case .oneDrive:    type = "onedrive"
        case .dropbox:     type = "dropbox"
        case .box:         type = "box"
        case .pCloud:      type = "pcloud"
        case .yandexDisk:  type = "yandex"
        }
        return RcloneCloudService.popular.first { $0.type == type }
    }

    /// Облако, которое стоит за плиткой «Нового подключения».
    static func provider(for service: RcloneCloudService) -> CloudProvider? {
        provider(forServiceType: service.type)
    }

    /// Облако по имени службы, как оно записано в подключении («onedrive», «drive»).
    static func provider(forServiceType type: String) -> CloudProvider? {
        guard !type.isEmpty else { return nil }
        return providers.first { service(for: $0)?.type == type }
    }

    /// Есть ли у облака уже подключённый аккаунт: папка в CloudStorage или диск поставщика.
    static func isConnected(_ provider: CloudProvider,
                            cloudStorage: [CloudStorageVolumes.Volume] = CloudStorageVolumes.volumes()) -> Bool {
        provider.connectedPath(cloudStorage: cloudStorage) != nil
    }

    /// Что даёт путь через программу поставщика.
    enum AppRoute: Equatable {
        /// Программа стоит — открыть её и войти.
        case open
        /// Программы нет — поставить.
        case install
        /// Аккаунт уже подключён, а второго программа не держит.
        case unavailable
    }

    static func appRoute(_ provider: CloudProvider, connected: Bool, installed: Bool) -> AppRoute {
        if connected, !appAddsAccounts(provider) { return .unavailable }
        return installed ? .open : .install
    }

    /// Умеет ли программа поставщика держать больше одного аккаунта. Box Drive, pCloud Drive
    /// и Яндекс Диск — по одному: второй у них только через «Подключения».
    static func appAddsAccounts(_ provider: CloudProvider) -> Bool {
        [.googleDrive, .oneDrive, .dropbox].contains(provider)
    }

    /// Где в программе поставщика добавить аккаунт — подсказка человеку.
    static func appHint(_ provider: CloudProvider) -> String {
        switch provider {
        case .googleDrive: return L("cloud.account.hint.googleDrive")
        case .oneDrive:    return L("cloud.account.hint.oneDrive")
        case .dropbox:     return L("cloud.account.hint.dropbox")
        default:           return L("cloud.account.hint.single", provider.title)
        }
    }

    /// Открыть программу поставщика и сказать, что в ней сделать: войти (первый аккаунт) или
    /// где добавить второй. Программы нет — предложить её поставить, как пункт «— установить».
    @MainActor
    static func openProviderApp(_ provider: CloudProvider) {
        guard let app = CloudAppStatus.installedAppURL(provider) else {
            CloudPlaces.activate(provider, placement: .menuInstall)
            return
        }
        let connected = isConnected(provider)
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        DialogService.shared.showInfo(
            title: L("cloud.account.opened.title", provider.title),
            message: connected ? appHint(provider) + "\n\n" + L("cloud.account.opened.message")
                               : L("cloud.account.opened.first"))
    }
}

/// Следит за ~/Library/CloudStorage: папка поставщика появляется после входа в его программу
/// и исчезает после выхода — полоса должна узнать об этом сама, без перезапуска.
final class CloudStorageWatcher {
    static let shared = CloudStorageWatcher()
    private var source: DispatchSourceFileSystemObject?
    private var descriptor: Int32 = -1

    func start(path: String = CloudStorageVolumes.root) {
        guard source == nil else { return }
        descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                            eventMask: [.write, .rename, .delete],
                                                            queue: .main)
        src.setEventHandler {
            NotificationCenter.default.post(name: .volumeBarNeedsRefresh, object: nil)
        }
        src.setCancelHandler { [descriptor] in close(descriptor) }
        src.resume()
        source = src
    }
}

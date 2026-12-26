import XCTest
@testable import TotumComXLApp

/// Где облаку место: подключённое — в полосе, убранное — в меню и возвращается оттуда,
/// неподключённое — в меню с тем, что случится по щелчку.
final class CloudPlacesTests: XCTestCase {

    private var savedHidden: [String]?

    override func setUp() {
        super.setUp()
        savedHidden = UserDefaults.standard.stringArray(forKey: CloudPlaces.hiddenKey)
        UserDefaults.standard.removeObject(forKey: CloudPlaces.hiddenKey)
    }

    override func tearDown() {
        if let savedHidden { UserDefaults.standard.set(savedHidden, forKey: CloudPlaces.hiddenKey) }
        else { UserDefaults.standard.removeObject(forKey: CloudPlaces.hiddenKey) }
        super.tearDown()
    }

    // MARK: - Меню облаков: по аккаунтам, а не по тому, стоит ли программа

    private func oneDrive(_ label: String) -> RemoteConnection {
        RemoteConnection(label: label, proto: .rclone, rcloneRemote: label, cloudService: "onedrive")
    }

    private func entry(_ provider: CloudProvider, storage: [CloudStorageVolumes.Volume] = [],
                       connections: [RemoteConnection] = [], icloud: Bool = true) -> CloudMenuEntry? {
        CloudPlaces.menu(icloudAvailable: icloud, cloudStorage: storage, hidden: CloudPlaces.hidden,
                         connections: connections, extraPath: { _ in nil })
            .first { $0.provider == provider }?.entry
    }

    /// Аккаунтов нет — «подключить…», и неважно, стоит ли программа облака: меню говорит об
    /// аккаунтах, а установка живёт в окне подключения.
    func test_менюОблаков_нетАккаунтов_подключить() {
        XCTAssertEqual(entry(.oneDrive), .connect)
        XCTAssertEqual(NetworkMenu.cloudTitle(.oneDrive, .connect), "OneDrive — " + L("cloud.menu.connect"))
        XCTAssertEqual(entry(.icloud, icloud: false), .systemSettings, "iCloud выключен — в настройки")
    }

    /// Вход в браузере — тоже аккаунт: один — строка облака открывает его сразу.
    func test_менюОблаков_одинАккаунт_открываетсяЩелчком() {
        let conn = oneDrive("OneDrive 2")
        XCTAssertEqual(entry(.oneDrive, connections: [conn]),
                       .open(CloudAccount(title: "OneDrive 2", source: .connection(id: conn.id))))
        XCTAssertEqual(NetworkMenu.cloudTitle(.oneDrive, entry(.oneDrive, connections: [conn])!), "OneDrive",
                       "без «установить»: аккаунт есть")
        XCTAssertEqual(entry(.icloud),
                       .open(CloudAccount(title: CloudProvider.icloud.title,
                                          source: .folder(path: CloudStatusService.cloudDriveRoot, hidden: false))))
    }

    /// Несколько аккаунтов — список: и через программу облака (на полосе или убранные с неё),
    /// и через браузер.
    func test_менюОблаков_несколькоАккаунтов_список() {
        let folder = CloudStorageVolumes.Volume(label: "OneDrive", path: CloudStorageVolumes.root + "/OneDrive-Personal",
                                                provider: .oneDrive)
        let conn = oneDrive("OneDrive 2")
        XCTAssertEqual(entry(.oneDrive, storage: [folder], connections: [conn]),
                       .accounts([CloudAccount(title: "OneDrive", source: .folder(path: folder.path, hidden: false)),
                                  CloudAccount(title: "OneDrive 2", source: .connection(id: conn.id))]))
        CloudPlaces.hide(.googleDrive, at: work)
        XCTAssertEqual(entry(.googleDrive, storage: twoAccounts),
                       .accounts([CloudAccount(title: "Google Drive · ivan", source: .folder(path: ivan, hidden: false)),
                                  CloudAccount(title: "Google Drive · work", source: .folder(path: work, hidden: true))]))
    }

    /// В самом меню: у облака с несколькими аккаунтами — стрелка со списком и «Добавить ещё
    /// аккаунт…» внизу; щелчки доходят с тем, что выбрали.
    func test_менюОблаков_строкиИЩелчки() {
        let conn = oneDrive("OneDrive 2")
        let folder = CloudAccount(title: "OneDrive", source: .folder(path: "/cs/OneDrive-Personal", hidden: false))
        let browser = CloudAccount(title: "OneDrive 2", source: .connection(id: conn.id))
        var got: [String] = []
        let menu = NetworkMenu.build(
            onLocalNetwork: nil, onConnectNetworkDrive: nil, onFTPDisk: nil,
            clouds: [(.oneDrive, .accounts([folder, browser])), (.dropbox, .connect), (.box, .open(browser))],
            onCloud: { provider, action in got.append("\(provider.rawValue):\(action)") })
        let many = menu.items[4]
        XCTAssertEqual(many.title, "OneDrive")
        XCTAssertEqual(many.submenu?.items.map(\.title),
                       ["OneDrive", "OneDrive 2", "", L("cloud.account.addAnother")])
        XCTAssertEqual(menu.items[5].title, "Dropbox — " + L("cloud.menu.connect"))
        XCTAssertNil(menu.items[5].submenu)
        XCTAssertEqual(menu.items[6].title, "Box")

        for item in [many.submenu!.items[1], many.submenu!.items[3], menu.items[5], menu.items[6]] {
            _ = item.target?.perform(item.action, with: item)
        }
        XCTAssertEqual(got, ["oneDrive:\(CloudMenuAction.open(browser))", "oneDrive:\(CloudMenuAction.connect)",
                             "dropbox:\(CloudMenuAction.connect)", "box:\(CloudMenuAction.open(browser))"])
    }

    // MARK: - «Другое облако…»: Mega, Koofr и всё, чего нет среди известных

    private func other(_ label: String, _ type: String) -> RemoteConnection {
        RemoteConnection(label: label, proto: .rclone, rcloneRemote: label, cloudService: type)
    }

    private func others(_ connections: [RemoteConnection]) -> [OtherCloudEntry] {
        CloudPlaces.otherClouds(connections: connections) { ["mega": "Mega", "koofr": "Koofr"][$0] }
    }

    func test_другиеОблака_строкаНаСлужбу() {
        let mega = other("Моё", "mega"), koofr = other("Koofr", "koofr"), work = other("Работа", "mega")
        let list = others([mega, koofr, work])
        XCTAssertEqual(list.map(\.title), ["Mega", "Koofr"], "по службам, в порядке подключений")
        XCTAssertEqual(list.first?.accounts, [CloudAccount(title: "Моё", source: .connection(id: mega.id)),
                                              CloudAccount(title: "Работа", source: .connection(id: work.id))])
        XCTAssertEqual(list.last?.accounts, [CloudAccount(title: "Koofr", source: .connection(id: koofr.id))])
        XCTAssertEqual(list.first?.icon, mega.kindIcon, "значок — как в «Подключениях»")
    }

    /// Известное облако со входом в браузере уже стоит своей строкой, сервер — не облако.
    func test_другиеОблака_безИзвестныхИСерверов() {
        XCTAssertTrue(others([oneDrive("OneDrive 2"), RemoteConnection(label: "Сервер", proto: .sftp, host: "server.test")]).isEmpty)
    }

    /// Службу не назвать (список хранилищ ещё не читали или запись старая) — имя подключения;
    /// две безымянные — две строки: одно ли это облако, неизвестно.
    func test_другиеОблака_службаНеизвестна_имяПодключения() {
        XCTAssertEqual(others([other("Архив", "b2")]).map(\.title), ["Архив"])
        XCTAssertEqual(others([other("Первое", ""), other("Второе", "")]).map(\.title), ["Первое", "Второе"])
    }

    func test_другиеОблака_вМенюПослеИзвестных() {
        let one = CloudAccount(title: "Koofr", source: .connection(id: UUID()))
        let mine = CloudAccount(title: "Моё", source: .connection(id: UUID()))
        let work = CloudAccount(title: "Работа", source: .connection(id: UUID()))
        var got: [CloudAccount] = []
        let menu = NetworkMenu.build(
            onLocalNetwork: nil, onConnectNetworkDrive: nil, onFTPDisk: nil,
            clouds: [(.dropbox, .connect)],
            otherClouds: [OtherCloudEntry(title: "Koofr", icon: "cloud.fill", accounts: [one]),
                          OtherCloudEntry(title: "Mega", icon: "cloud.fill", accounts: [mine, work])],
            onOtherCloud: { got.append($0) })
        XCTAssertEqual(menu.items.dropFirst(4).map(\.title), ["Dropbox — " + L("cloud.menu.connect"), "Koofr", "Mega"])
        guard menu.items.count == 7, let list = menu.items[6].submenu else { return XCTFail("нет строк других облаков") }
        XCTAssertEqual(list.items.map(\.title), ["Моё", "Работа"])
        XCTAssertNotNil(menu.items[5].image)
        XCTAssertNotNil(menu.items[6].image)
        for item in [menu.items[5], list.items[1]] { _ = item.target?.perform(item.action, with: item) }
        XCTAssertEqual(got, [one, work])
    }

    func test_папкиCloudStorageУзнаются() {
        XCTAssertEqual(CloudProvider.match(folder: "GoogleDrive-me@gmail.com"), .googleDrive)
        XCTAssertEqual(CloudProvider.match(folder: "OneDrive-Personal"), .oneDrive)
        XCTAssertEqual(CloudProvider.match(folder: "Dropbox"), .dropbox)
        XCTAssertEqual(CloudProvider.match(folder: "iCloud\u{00A0}Drive-iCloudDrive (x)"), .icloud)
        XCTAssertEqual(CloudProvider.match(folder: "Box-Box"), .box)
        XCTAssertNil(CloudProvider.match(folder: "Proton Drive-x"))
    }

    /// pCloud и Яндекс кладут диск не в CloudStorage — ищутся по запасным путям.
    func test_дискВнеCloudStorage_НаходитсяПоЗапасномуПути() {
        let path = CloudProvider.yandexDisk.connectedPath(cloudStorage: [], home: "/Users/x",
                                                          exists: { $0 == "/Users/x/Yandex.Disk.localized" })
        XCTAssertEqual(path, "/Users/x/Yandex.Disk.localized")
        XCTAssertNil(CloudProvider.pCloud.connectedPath(cloudStorage: [], home: "/Users/x", exists: { _ in false }))
        XCTAssertEqual(CloudProvider.pCloud.connectedPath(cloudStorage: [], home: "/Users/x",
                                                          exists: { $0 == "/Volumes/pCloud Drive" }),
                       "/Volumes/pCloud Drive", "том pCloudFS считается подключением")
        let folder = CloudStorageVolumes.Volume(label: "pCloud", path: "/cs/pCloud-x", provider: .pCloud)
        XCTAssertEqual(CloudProvider.pCloud.connectedPath(cloudStorage: [folder], exists: { _ in false }),
                       "/cs/pCloud-x", "папка в CloudStorage важнее запасных путей")
    }

    func test_извлечениеПрячетИЗапоминается_ЩелчокВозвращает() {
        CloudPlaces.hide(.googleDrive)
        XCTAssertEqual(CloudPlaces.hidden, ["googleDrive"])
        let volumes = [CloudStorageVolumes.Volume(label: "Google Drive", path: "/gd", provider: .googleDrive)]
        XCTAssertEqual(entry(.googleDrive, storage: volumes),
                       .open(CloudAccount(title: "Google Drive", source: .folder(path: "/gd", hidden: true))),
                       "убранное с полосы остаётся аккаунтом: щелчок в меню возвращает и открывает")

        CloudPlaces.show(.googleDrive)
        XCTAssertTrue(CloudPlaces.hidden.isEmpty)
    }

    /// Убранное облако, возвращённое из меню глобуса, ещё и открывается — как щелчок по его
    /// кнопке на полосе. Раньше кнопка возвращалась, а панель оставалась где была. Облако,
    /// которое ещё не подключено (войти, поставить программу, включить iCloud), открыть
    /// нечем — по щелчку только то, что было.
    @MainActor
    func test_возвращённоеИзМенюОблакоОткрывается() {
        let drive = "/Users/someone/Library/CloudStorage/GoogleDrive-someone@example.com"
        XCTAssertEqual(PanelVolumeBar.cloudPathToOpen(after: .menuHidden(path: drive)), drive)
        XCTAssertEqual(PanelVolumeBar.cloudPathToOpen(after: .bar(path: drive)), drive)
        XCTAssertNil(PanelVolumeBar.cloudPathToOpen(after: .menuSignIn))
        XCTAssertNil(PanelVolumeBar.cloudPathToOpen(after: .menuInstall))
        XCTAssertNil(PanelVolumeBar.cloudPathToOpen(after: .menuSystemSettings))
    }

    // MARK: - Несколько аккаунтов одного облака

    private let ivan = CloudStorageVolumes.root + "/GoogleDrive-ivan@example.com"
    private let work = CloudStorageVolumes.root + "/GoogleDrive-work@example.org"
    private var twoAccounts: [CloudStorageVolumes.Volume] {
        [CloudStorageVolumes.Volume(label: "Google Drive · ivan", path: ivan, provider: .googleDrive),
         CloudStorageVolumes.Volume(label: "Google Drive · work", path: work, provider: .googleDrive)]
    }

    /// ⏏ на кнопке аккаунта убирает только его: второй аккаунт того же облака остаётся.
    func test_убираетсяОдинАккаунт_второйОстаётся() {
        CloudPlaces.hide(.googleDrive, at: work)
        XCTAssertTrue(CloudPlaces.isHidden(.googleDrive, at: work))
        XCTAssertFalse(CloudPlaces.isHidden(.googleDrive, at: ivan))
    }

    /// Облако, убранное целиком до этой версии, остаётся убранным, а возвращается по одному
    /// аккаунту: вернули один — другой так и ждёт в меню.
    func test_убранноеЦеликом_возвращаетсяПоОдномуАккаунту() {
        CloudPlaces.hide(.googleDrive)
        XCTAssertTrue(CloudPlaces.isHidden(.googleDrive, at: ivan))
        XCTAssertTrue(CloudPlaces.isHidden(.googleDrive, at: work))
        CloudPlaces.show(.googleDrive, at: ivan, cloudStorage: twoAccounts)
        XCTAssertFalse(CloudPlaces.isHidden(.googleDrive, at: ivan))
        XCTAssertTrue(CloudPlaces.isHidden(.googleDrive, at: work))
    }

    /// «Добавить аккаунт»: через «Подключения» — та же служба, что у облака; через программу
    /// поставщика — только там, где она умеет больше одного аккаунта.
    func test_добавитьАккаунт_путиУКаждогоОблака() {
        XCTAssertFalse(CloudAccountAdding.providers.contains(.icloud), "у iCloud одна учётная запись на Mac")
        XCTAssertEqual(CloudAccountAdding.providers.compactMap { CloudAccountAdding.service(for: $0)?.type },
                       ["drive", "onedrive", "dropbox", "box", "pcloud", "yandex"])
        XCTAssertTrue(CloudAccountAdding.appAddsAccounts(.googleDrive))
        XCTAssertTrue(CloudAccountAdding.appAddsAccounts(.oneDrive))
        XCTAssertTrue(CloudAccountAdding.appAddsAccounts(.dropbox))
        XCTAssertFalse(CloudAccountAdding.appAddsAccounts(.box), "Box Drive держит один аккаунт")
        XCTAssertFalse(CloudAccountAdding.appAddsAccounts(.yandexDisk))
    }

    /// Плитка облака в «Новом подключении» знает своё облако — по нему и предлагаются пути.
    func test_плиткаОблака_знаетСвоёОблако() {
        XCTAssertEqual(RcloneCloudService.popular.map { CloudAccountAdding.provider(for: $0) },
                       [.googleDrive, .dropbox, .oneDrive, .yandexDisk, .box, .pCloud])
    }

    /// Путь через программу облака: стоит — открыть, нет — поставить. Закрыт он только там,
    /// где аккаунт уже подключён, а программа второго не держит (Box, pCloud, Яндекс Диск).
    func test_путьЧерезПрограмму() {
        XCTAssertEqual(CloudAccountAdding.appRoute(.googleDrive, connected: true, installed: true), .open)
        XCTAssertEqual(CloudAccountAdding.appRoute(.googleDrive, connected: false, installed: false), .install)
        XCTAssertEqual(CloudAccountAdding.appRoute(.box, connected: false, installed: true), .open,
                       "первый аккаунт Box — через его программу")
        XCTAssertEqual(CloudAccountAdding.appRoute(.box, connected: true, installed: true), .unavailable)
    }

    /// Новое подключение к облаку зовётся своим именем («Google Drive 2»), а не именем
    /// службы: иначе два аккаунта в «Подключениях» не различить.
    func test_новоеПодключение_зовётсяСвоимИменем() {
        let service = RcloneCloudService.popular[0]
        let conn = RemoteConnection.cloud(name: "Google Drive 2", service: service)
        XCTAssertEqual(conn.label, "Google Drive 2")
        XCTAssertEqual(conn.rcloneRemote, "Google Drive 2")
        XCTAssertEqual(conn.proto, .rclone)
    }
}

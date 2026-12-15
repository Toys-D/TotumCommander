import Network
import XCTest

@testable import TotumComXLApp

/// Компьютер в сети узнаётся по имени, а не по адресу.
///
/// Как было: Mac перешёл с провода на Wi-Fi, адрес сменился (…114 → …189), и программа забыла
/// всё — вход был запомнен «на адрес», память «гость» тоже, а Bonjour один раз не успел
/// ответить, и компьютер остался в списке только под именем NetBIOS, для которого не было
/// известно ничего. Вставало окно входа, хотя Finder в ту же минуту заходил молча.
final class NetworkIdentityTests: XCTestCase {

    private func bonjour(_ name: String, ip: String, hostName: String? = nil,
                         netbios: String? = nil) -> DiscoveredHost {
        DiscoveredHost(name: name, host: ip, proto: "SMB",
                       endpoint: .hostPort(host: NWEndpoint.Host(ip), port: 445),
                       viaScan: false, resolvedIP: ip,
                       bonjourName: name, localHostName: hostName, netbiosName: netbios)
    }

    private func scanned(_ name: String, ip: String) -> DiscoveredHost {
        DiscoveredHost(name: name, host: ip, proto: "SMB",
                       endpoint: .hostPort(host: NWEndpoint.Host(ip), port: 445),
                       viaScan: true, resolvedIP: ip,
                       netbiosName: name == ip ? nil : name)
    }

    // MARK: - Ключ памяти

    func test_компьютерПоBonjour_ключТотЖеЧтоУFinder() {
        let mac = bonjour("Mac Test — Anna", ip: "192.168.77.189",
                          hostName: "Mac-Test-Anna.local.", netbios: "MAC-TEST-ANNA")
        let identity = mac.identity
        XCTAssertEqual(identity.key, "mac test — anna._smb._tcp.local")
        XCTAssertEqual(identity.aliases, ["mac test — anna._smb._tcp.local", "mac-test-anna.local",
                                          "mac-test-anna", "192.168.77.189"])
        XCTAssertEqual(identity.finderServers.first, "Mac Test — Anna._smb._tcp.local",
                       "в связке ключей Finder регистр букв сохранён — искать надо так же")
    }

    func test_компьютерИзОбхода_ключПоИмениNetBIOS() {
        let identity = scanned("SERVER_TEST", ip: "192.168.77.169").identity
        XCTAssertEqual(identity.key, "server_test")
        XCTAssertEqual(identity.aliases, ["server_test", "192.168.77.169"])
    }

    func test_безымянныйКомпьютер_ключПоАдресу() {
        XCTAssertEqual(scanned("192.168.77.50", ip: "192.168.77.50").identity.key, "192.168.77.50")
    }

    func test_сменаАдреса_ключНеМеняется() {
        let wired = bonjour("Mac Test — Anna", ip: "192.168.77.114", hostName: "Mac-Test-Anna.local")
        let wifi = bonjour("Mac Test — Anna", ip: "192.168.77.189", hostName: "Mac-Test-Anna.local")
        XCTAssertEqual(wired.identity.key, wifi.identity.key)
        XCTAssertEqual(scanned("SERVER_TEST", ip: "10.0.0.5").identity.key,
                       scanned("SERVER_TEST", ip: "10.0.0.9").identity.key)
    }

    /// Ввёл адрес сам («Подключиться к серверу»): ключ — то, что набрано.
    func test_набранныйАдрес() {
        let typed = NetworkServerIdentity.forServer("NAS-Test.local")
        XCTAssertEqual(typed.key, "nas-test.local")
        XCTAssertEqual(typed.aliases, ["nas-test.local"])
    }

    // MARK: - Один компьютер — одна строка

    /// Mac называет себя по NetBIOS именем своего .local, заглавными и не длиннее 15 знаков.
    func test_имяNetBIOS_иИмяBonjour_одинКомпьютер() {
        XCTAssertTrue(NetworkServerIdentity.sameMachine(netbios: "MAC-TEST-ANNA", hostName: "Mac-Test-Anna.local."))
        XCTAssertTrue(NetworkServerIdentity.sameMachine(netbios: "VERYLONGCOMPUTE", hostName: "VeryLongComputerName.local"))
        XCTAssertFalse(NetworkServerIdentity.sameMachine(netbios: "SERVER_TEST", hostName: "Mac-Test-Anna.local"))
        XCTAssertFalse(NetworkServerIdentity.sameMachine(netbios: "", hostName: ".local"))
    }

    /// NetBIOS хранит только первые 15 знаков. Два Mac с одним началом длинного имени — имя
    /// не указывает ни на один: строку обхода не приписать ни тому, ни другому.
    func test_длинныеИменаСОдинаковымНачалом_неОдинКомпьютер() {
        let both = ["MacBook-Pro-Anna-2.local", "MacBook-Pro-Anna-3.local"]
        XCTAssertFalse(NetworkServerIdentity.sameMachine(netbios: "MACBOOK-PRO-ANN", hostName: both[0], among: both))
        XCTAssertTrue(NetworkServerIdentity.sameMachine(netbios: "MACBOOK-PRO-ANN", hostName: both[0],
                                                         among: [both[0], "Mac-Test.local"]))
    }

    /// Обход нашёл тот же компьютер на новом адресе — строка переезжает, а не остаётся на
    /// старом адресе, загораживая новый.
    func test_компьютерИзОбходаСменилАдрес_строкаПереезжает() {
        let hosts = [scanned("SERVER_TEST", ip: "192.168.77.114")]
        let result = NetworkHostList.addingScanned(hosts, ip: "192.168.77.189", name: "SERVER_TEST")
        XCTAssertTrue(result.changed)
        XCTAssertEqual(result.hosts.count, 1)
        XCTAssertEqual(result.hosts[0].host, "192.168.77.189")
        XCTAssertEqual(result.hosts[0].resolvedIP, "192.168.77.189")
    }

    /// Bonjour знает Mac со старого адреса, обход нашёл его на новом под именем NetBIOS — это
    /// он же, второй строки нет.
    func test_bonjourСоСтарымАдресом_обходНаНовом_однаСтрока() {
        let hosts = [bonjour("Mac Test — Anna", ip: "192.168.77.114", hostName: "Mac-Test-Anna.local.")]
        let result = NetworkHostList.addingScanned(hosts, ip: "192.168.77.189", name: "MAC-TEST-ANNA")
        XCTAssertEqual(result.hosts.count, 1)
        XCTAssertEqual(result.hosts[0].name, "Mac Test — Anna")
        XCTAssertEqual(result.hosts[0].host, "192.168.77.189")
        XCTAssertEqual(result.hosts[0].netbiosName, "MAC-TEST-ANNA")
    }

    /// Bonjour ответил позже обхода — строка обхода уступает место строке с человеческим
    /// именем, а имя NetBIOS остаётся при ней.
    func test_bonjourПозжеОбхода_строкаОбходаУступает() {
        let hosts = [scanned("MAC-TEST-ANNA", ip: "192.168.77.189"), scanned("SERVER_TEST", ip: "192.168.77.169")]
        let result = NetworkHostList.addingResolved(hosts, bonjourName: "Mac Test — Anna", proto: "SMB",
                                                    hostName: "Mac-Test-Anna.local.", ip: "192.168.77.189")
        XCTAssertTrue(result.changed)
        XCTAssertEqual(result.hosts.map(\.name), ["Mac Test — Anna", "SERVER_TEST"])
        XCTAssertEqual(result.hosts[0].netbiosName, "MAC-TEST-ANNA")
        XCTAssertEqual(result.hosts[0].localHostName, "Mac-Test-Anna.local.")
    }

    /// Тот же Mac по Bonjour на другом адресе — тоже он: имя .local совпадает с NetBIOS.
    func test_bonjourНаДругомАдресе_строкаОбходаВсёРавноУступает() {
        let hosts = [scanned("MAC-TEST-ANNA", ip: "192.168.77.189")]
        let result = NetworkHostList.addingResolved(hosts, bonjourName: "Mac Test — Anna", proto: "SMB",
                                                    hostName: "Mac-Test-Anna.local", ip: "192.168.77.190")
        XCTAssertEqual(result.hosts.map(\.name), ["Mac Test — Anna"])
    }

    /// Повторный ответ Bonjour с новым адресом обновляет строку, а не добавляет вторую.
    func test_повторныйОтветBonjour_обновляетАдрес() {
        let hosts = [bonjour("Mac Test — Anna", ip: "192.168.77.114", hostName: "Mac-Test-Anna.local.")]
        let result = NetworkHostList.addingResolved(hosts, bonjourName: "Mac Test — Anna", proto: "SMB",
                                                    hostName: "Mac-Test-Anna.local.", ip: "192.168.77.189")
        XCTAssertEqual(result.hosts.count, 1)
        XCTAssertEqual(result.hosts[0].host, "192.168.77.189")
        let same = NetworkHostList.addingResolved(result.hosts, bonjourName: "Mac Test — Anna", proto: "SMB",
                                                  hostName: "Mac-Test-Anna.local.", ip: "192.168.77.189")
        XCTAssertFalse(same.changed)
    }

    /// Человек стоит в «Сеть ▸ MAC-TEST-ANNA», а строка тем временем стала «Mac Test — Anna»:
    /// папки этого компьютера по-прежнему находятся.
    func test_строкаСменилаИмя_компьютерНаходитсяПоСтарому() {
        let hosts = [bonjour("Mac Test — Anna", ip: "192.168.77.189", hostName: "Mac-Test-Anna.local",
                             netbios: "MAC-TEST-ANNA")]
        XCTAssertEqual(NetworkHostList.host(named: "MAC-TEST-ANNA", in: hosts)?.name, "Mac Test — Anna")
        XCTAssertEqual(NetworkHostList.host(named: "Mac Test — Anna", in: hosts)?.name, "Mac Test — Anna")
        XCTAssertNil(NetworkHostList.host(named: "OTHER", in: hosts))
    }

    /// Папка смонтирована по имени, а строка обхода знает адрес — компьютер жив, не вычёркивать.
    func test_смонтированПоИмени_неВычёркивается() {
        let hosts = [scanned("SERVER_TEST", ip: "192.168.77.169")]
        let drop = NetworkBrowserService.hostsToDrop(hosts, confirmed: [], mounted: ["server_test"],
                                                     aliveOnRecheck: [])
        XCTAssertTrue(drop.isEmpty)
    }

    // MARK: - Подключение по имени .local

    /// Mac из Bonjour — по имени .local: адрес сменится, имя — нет.
    func test_macИзBonjour_подключениеПоИмениLocal() {
        let mac = bonjour("Mac Test — Anna", ip: "192.168.77.189", hostName: "Mac-Test-Anna.local.")
        XCTAssertEqual(mac.stableConnectHost, "Mac-Test-Anna.local")
        XCTAssertNil(scanned("SERVER_TEST", ip: "192.168.77.169").stableConnectHost)
    }

    /// Адрес папки по имени службы Bonjour — так подключает Finder, и так система находит пароль,
    /// сохранённый в Finder: пробелы и тире в имени кодируются, а не ломают адрес.
    func test_адресПапкиПоИмениСлужбы() {
        let url = NetworkBrowserService.shareURL(scheme: "smb", host: "Mac Test — Anna._smb._tcp.local",
                                                 share: "Загрузки")
        XCTAssertEqual(url?.absoluteString,
                       "smb://Mac%20Test%20%E2%80%94%20Anna._smb._tcp.local/%D0%97%D0%B0%D0%B3%D1%80%D1%83%D0%B7%D0%BA%D0%B8")
        XCTAssertEqual(NetworkBrowserService.shareURL(scheme: "smb", host: "192.168.77.169", share: "D")?.absoluteString,
                       "smb://192.168.77.169/D")
    }

    // MARK: - Вход делает система, как у Finder

    /// Систему спрашивают по тому имени, под которым сервер знает Finder: у Mac из Bonjour —
    /// имя службы (с ним записан пароль и «знакомый сервер»), иначе — обычный адрес.
    func test_системуСпрашиваютПоИмениFinder() {
        let mac = bonjour("Mac Test — Anna", ip: "192.168.77.189", hostName: "Mac-Test-Anna.local.")
        XCTAssertEqual(mac.systemServer, "Mac Test — Anna._smb._tcp.local")
        XCTAssertNil(scanned("SERVER_TEST", ip: "192.168.77.169").systemServer)
        XCTAssertEqual(NetworkBrowserService.serverURL(scheme: "smb", host: "Mac Test — Anna._smb._tcp.local")?.absoluteString,
                       "smb://Mac%20Test%20%E2%80%94%20Anna._smb._tcp.local")
    }

    /// Подключённая по имени Bonjour папка показывается под именем компьютера, без хвоста службы.
    func test_имяСлужбыВТомеПоказываетсяБезХвоста() {
        XCTAssertEqual(NetworkMountInfo.displayName(forServiceHost: "Mac Test — Anna._smb._tcp.local"),
                       "Mac Test — Anna")
        XCTAssertEqual(NetworkMountInfo.displayName(forServiceHost: "Mac%20Test._smb._tcp.local."), "Mac Test")
        XCTAssertNil(NetworkMountInfo.displayName(forServiceHost: "192.168.77.169"))
    }
}

/// Память о входе ищется под всеми именами компьютера, а хранится под одним — постоянным.
final class NetworkLoginMemoryTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suite = ""
    private let unique = UUID().uuidString.lowercased()

    override func setUp() {
        super.setUp()
        suite = "fcxl.test.network-memory.\(unique)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        for alias in identity(ip: "10.0.0.5").aliases + identity(ip: "10.0.0.9").aliases {
            NetworkSessionLogin.forget(alias)
        }
        super.tearDown()
    }

    private func identity(ip: String) -> NetworkServerIdentity {
        NetworkServerIdentity(bonjourName: "Test Mac \(unique)", proto: "SMB",
                              localHostName: "test-mac-\(unique).local", netbiosName: nil, address: ip)
    }

    /// Гостем входили, когда компьютер был на старом адресе (так помнила прежняя программа) —
    /// и на новом он остаётся гостевым.
    func test_гостьЗапомненныйПоАдресу_находитсяПоИмени() {
        NetworkGuestMemory.remember("10.0.0.5", defaults: defaults)
        XCTAssertTrue(NetworkLoginMemory.isGuest(identity(ip: "10.0.0.5"), defaults: defaults))
        XCTAssertFalse(NetworkLoginMemory.isGuest(identity(ip: "10.0.0.9"), defaults: defaults),
                       "старый адрес — ещё не имя")
        NetworkLoginMemory.rememberGuest(identity(ip: "10.0.0.5"), defaults: defaults)
        XCTAssertTrue(NetworkLoginMemory.isGuest(identity(ip: "10.0.0.9"), defaults: defaults),
                      "запомнено под постоянным ключом — адрес больше не важен")
        NetworkLoginMemory.forgetGuest(identity(ip: "10.0.0.5"), defaults: defaults)
        XCTAssertFalse(NetworkLoginMemory.isGuest(identity(ip: "10.0.0.5"), defaults: defaults),
                       "забыт под всеми именами")
        XCTAssertFalse(NetworkLoginMemory.isGuest(identity(ip: "10.0.0.9"), defaults: defaults))
    }

    func test_входЗаЭтуРаботу_переживаетСменуАдреса() {
        NetworkLoginMemory.rememberSession(identity(ip: "10.0.0.5"), account: "test-user", password: "pw-1")
        XCTAssertEqual(NetworkLoginMemory.sessionLogin(identity(ip: "10.0.0.9"))?.account, "test-user")
        NetworkLoginMemory.forgetSession(identity(ip: "10.0.0.9"))
        XCTAssertNil(NetworkLoginMemory.sessionLogin(identity(ip: "10.0.0.5")))
    }

    /// Сохранённый вход ищется под каждым именем по очереди — первым находится тот, что под ключом.
    func test_сохранённыйВход_подЛюбымИменем() {
        let id = identity(ip: "10.0.0.9")
        var asked: [String] = []
        let found = NetworkLoginMemory.savedLogin(id) { server in
            asked.append(server)
            return server == "test-mac-\(unique).local" ? .init(account: "test-user", password: "pw-1") : nil
        }
        XCTAssertEqual(found?.account, "test-user")
        XCTAssertEqual(asked.first, id.key)
    }

    /// Пароль, сохранённый под адресом, у компьютера с именем не ищется: адрес по DHCP
    /// переходит к другому компьютеру, и пароль ушёл бы ему. Компьютеру без имени — ищется.
    func test_парольПодАдресом_неУходитКомпьютеруСИменем() {
        let byAddress: (String) -> NetworkCredentialStore.Credentials? = { server in
            server == "10.0.0.9" ? .init(account: "test-user", password: "pw-1") : nil
        }
        XCTAssertNil(NetworkLoginMemory.savedLogin(identity(ip: "10.0.0.9"), lookup: byAddress))
        XCTAssertEqual(NetworkLoginMemory.savedLogin(.forServer("10.0.0.9"), lookup: byAddress)?.account, "test-user")

        NetworkSessionLogin.remember("10.0.0.9", account: "test-user", password: "pw-1")
        defer { NetworkSessionLogin.forget("10.0.0.9") }
        XCTAssertNil(NetworkLoginMemory.sessionLogin(identity(ip: "10.0.0.9")))
    }

    /// Окно входа подставляет имя, под которым сюда уже входили (в том числе через Finder), а
    /// не имя хозяина этого Mac.
    func test_окноВхода_подставляетИзвестноеИмя() {
        let id = identity(ip: "10.0.0.9")
        let account = NetworkLoginMemory.knownAccount(id) { server in
            server == id.finderServers.first ? "Anna" : nil
        }
        XCTAssertEqual(account, "Anna")
        XCTAssertNil(NetworkLoginMemory.knownAccount(id) { _ in nil })
    }

    // MARK: - Папки компьютера, запомненные

    func test_папкиЗапоминаютсяПоКлючу() {
        let cache = NetworkShareCache(defaults: defaults)
        XCTAssertNil(cache.shares(for: identity(ip: "10.0.0.5")))
        cache.store(["Docs", "Загрузки"], for: identity(ip: "10.0.0.5"))
        XCTAssertEqual(cache.shares(for: identity(ip: "10.0.0.9")), ["Docs", "Загрузки"])
    }

    /// Сервер ответил, но без входа папок не показал: известные папки — сразу, без окна. Сервер
    /// молчит — запомненным не подменять: его нет.
    func test_когдаПоказатьЗапомненныеПапки() {
        typealias Listing = NetworkBrowserService.SmbListing
        XCTAssertEqual(NetworkBrowserService.rememberedShares(after: Listing(shares: [], failure: .authentication),
                                                              cached: ["Docs"]), ["Docs"])
        XCTAssertEqual(NetworkBrowserService.rememberedShares(after: Listing(shares: [], failure: nil),
                                                              cached: ["Docs"]), ["Docs"])
        XCTAssertNil(NetworkBrowserService.rememberedShares(after: Listing(shares: [], failure: .other),
                                                            cached: ["Docs"]))
        XCTAssertNil(NetworkBrowserService.rememberedShares(after: Listing(shares: [], failure: .authentication),
                                                            cached: nil))
        XCTAssertNil(NetworkBrowserService.rememberedShares(after: Listing(shares: [], failure: .authentication),
                                                            cached: []))
    }
}

/// Порядок попыток подключить папку — молча, как Finder.
final class NetworkMountOrderTests: XCTestCase {
    private typealias Service = NetworkBrowserService

    func test_ничегоНеИзвестно_связкаКлючей() {
        XCTAssertEqual(Service.mountAttempts(guestFirst: false, sessionLogin: nil, saved: nil), [.keychain])
    }

    func test_известныйВход_первым_потомСвязкаКлючей() {
        let session = NetworkSessionLogin.Login(account: "test-user", password: "pw-new")
        let saved = NetworkCredentialStore.Credentials(account: "test-user", password: "pw-old")
        XCTAssertEqual(Service.mountAttempts(guestFirst: false, sessionLogin: session, saved: saved),
                       [.login(account: "test-user", password: "pw-new"),
                        .login(account: "test-user", password: "pw-old"), .keychain])
        let same = NetworkCredentialStore.Credentials(account: "test-user", password: "pw-new")
        XCTAssertEqual(Service.mountAttempts(guestFirst: false, sessionLogin: session, saved: same),
                       [.login(account: "test-user", password: "pw-new"), .keychain])
    }

    func test_гостевойКомпьютер_сразуГость() {
        XCTAssertEqual(Service.mountAttempts(guestFirst: true, sessionLogin: nil, saved: nil), [.guest])
    }
}

import XCTest
@testable import TotumComXLApp

/// Папки сервера руками системы — так их получает Finder. Здесь — как читается её ответ и что он
/// значит для остальных попыток.
final class NetworkSystemSessionTests: XCTestCase {

    private typealias Session = NetworkSystemSession
    private typealias Service = NetworkBrowserService

    /// Система вошла паролем, сохранённым в Finder: все папки, и с пробелами, и с кавычками в
    /// имени. Служебные (с «$» на конце), принтеры и каналы — не папки.
    func test_вошлиПодИменем_всеПапки() {
        let info: [String: Any] = ["MountedByUser": "test-user", "MountedWithAuthenticationInfo": 1]
        let shares: [String: Any] = [
            "Macintosh HD": ["NetShareTypeStr": "Disk"],
            "Папка «Общие» (Test)": ["NetShareTypeStr": "Disk"],
            "Загрузки": ["NetShareTypeStr": "Disk"],
            "IPC$": ["NetShareTypeStr": "Pipe"],
            "ADMIN$": ["NetShareTypeStr": "Disk"],
            "HP LaserJet": ["NetShareTypeStr": "Printer"]
        ]
        let listing = Session.listing(sessionInfo: info, shares: shares)
        XCTAssertFalse(listing.asGuest)
        XCTAssertEqual(listing.shares, ["Macintosh HD", "Загрузки", "Папка «Общие» (Test)"])
    }

    /// Гостю Mac показывает одну «домашнюю папку» гостя — nobody, а открыть её нельзя. Это не
    /// папки: дальше — запомненные или окно входа, как после отказа.
    func test_гостьНаMac_папокНет() {
        let listing = Session.listing(sessionInfo: ["MountedByGuest": 1],
                                      shares: ["nobody": ["NetShareTypeStr": "Disk"]])
        XCTAssertTrue(listing.asGuest)
        XCTAssertEqual(listing.shares, [])
    }

    /// Сервер, который пускает гостя к папкам (Windows, NAS), — его папки и есть ответ.
    func test_гостьНаСервереСПапками() {
        let listing = Session.listing(sessionInfo: ["MountedByGuest": true],
                                      shares: ["Public": ["NetShareTypeStr": "Disk"], "D": [String: Any]()])
        XCTAssertTrue(listing.asGuest)
        XCTAssertEqual(listing.shares, ["D", "Public"])
    }

    func test_пустойОтвет() {
        XCTAssertEqual(Session.listing(sessionInfo: nil, shares: nil), Session.Listing(shares: [], asGuest: false))
    }

    // MARK: - Место среди попыток

    /// Система показала папки — это ответ, дальше не пробуем.
    func test_системаПоказалаПапки_этоОтвет() {
        let step = Service.systemStep(.listed(.init(shares: ["Загрузки"], asGuest: false)))
        XCTAssertEqual(step?.listing, Service.SmbListing(shares: ["Загрузки"], failure: nil))
        XCTAssertTrue(Service.stopsTrying(after: step!.listing))
    }

    /// Система вошла гостем: гостю уже ответили — второй раз гостем (утилитой) не спрашиваем.
    func test_системаВошлаГостем_гостяНеПовторяем() {
        let step = Service.systemStep(.listed(.init(shares: [], asGuest: true)))
        XCTAssertEqual(step?.guestAnswered, true)
        XCTAssertEqual(step?.listing, Service.SmbListing(shares: [], failure: nil))
        XCTAssertTrue(Service.asksForLogin(afterGuest: step!.listing))
    }

    /// Не вышло или вызова нет в этой системе — шаг пропускается: дальше гость, как было.
    func test_системаНеСмогла_шагПропускается() {
        XCTAssertNil(Service.systemStep(.failed(Int32(ETIMEDOUT))))
        XCTAssertNil(Service.systemStep(.failed(Int32(EAUTH))))
        XCTAssertNil(Service.systemStep(.unavailable))
    }

    /// Систему спрашивают по тому имени, под которым сервер знает Finder: у Mac из Bonjour — имя
    /// службы (с ним записан пароль, и под ним сервер «знакомый»). По адресу — по адресу.
    func test_системуСпрашиваютПоИмениСлужбы() {
        var mac = DiscoveredHost(name: "Mac Test — Anna", host: "192.168.77.189", proto: "SMB",
                                 endpoint: .hostPort(host: "192.168.77.189", port: 445))
        mac.bonjourName = "Mac Test — Anna"
        mac.localHostName = "Mac-Test-Anna.local."
        XCTAssertEqual(Service.systemHost(for: mac, target: "Mac-Test-Anna.local", byName: "Mac-Test-Anna.local"),
                       "Mac Test — Anna._smb._tcp.local")
        XCTAssertEqual(Service.systemHost(for: mac, target: "192.168.77.189", byName: "Mac-Test-Anna.local"),
                       "192.168.77.189")

        var afp = DiscoveredHost(name: "Mac Test — Anna", host: "192.168.77.189", proto: "AFP",
                                 endpoint: .hostPort(host: "192.168.77.189", port: 548))
        afp.bonjourName = "Mac Test — Anna"
        XCTAssertEqual(Service.systemHost(for: afp, target: "Mac-Test-Anna.local", byName: "Mac-Test-Anna.local"),
                       "Mac-Test-Anna.local")

        let server = DiscoveredHost(name: "SERVER_TEST", host: "192.168.77.169", proto: "SMB",
                                    endpoint: .hostPort(host: "192.168.77.169", port: 445), viaScan: true)
        XCTAssertEqual(Service.systemHost(for: server, target: "SERVER_TEST", byName: "SERVER_TEST"), "SERVER_TEST")
    }
}

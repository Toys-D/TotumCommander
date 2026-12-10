import XCTest
@testable import TotumComXLApp

/// Разбор `smbutil view`: какие папки показывать и когда пустой ответ — отказ во входе,
/// а когда просто тишина. От этого зависит, появится ли наше окно входа.
final class SmbutilListingTests: XCTestCase {

    func test_папкиDiskБезСкрытых() {
        let output = """
        Share                                           Type    Comments
        -------------------------------
        Public                                          Disk
        ADMIN$                                          Disk    Remote Admin
        print$                                          Disk    Printer Drivers
        HP LaserJet                                     Printer
        Фото                                            Disk

        3 shares listed
        """
        XCTAssertEqual(NetworkBrowserService.parseSmbutilShares(output), ["Public", "Фото"])
    }

    /// Имя папки с пробелами — целиком. Раньше строка делилась по каждому пробелу, и «Macintosh
    /// HD» читалась как папка «Macintosh» типа «HD» — и пропадала из списка.
    func test_имяСПробеламиЦеликом() {
        let output = """
        Share                                           Type    Comments
        -------------------------------
        Macintosh HD                                    Disk
        Папка «Общие» (Test)                            Disk
        Backup Disk                                     Disk    Копии
        IPC$                                            Pipe    IPC Service

        4 shares listed
        """
        XCTAssertEqual(NetworkBrowserService.parseSmbutilShares(output),
                       ["Macintosh HD", "Папка «Общие» (Test)", "Backup Disk"])
    }

    func test_отказВоВходеОтличаемОтТишины() {
        XCTAssertEqual(NetworkBrowserService.smbutilFailure(
            status: 1, stderr: "smbutil: server rejected the connection: Authentication error"),
                       .authentication)
        XCTAssertEqual(NetworkBrowserService.smbutilFailure(status: 1, stderr: "Permission denied"),
                       .authentication)
        XCTAssertEqual(NetworkBrowserService.smbutilFailure(status: 1, stderr: "Connection refused"),
                       .other)
        XCTAssertEqual(NetworkBrowserService.smbutilFailure(status: 68, stderr: "Host is down"), .other)
        XCTAssertNil(NetworkBrowserService.smbutilFailure(status: 0, stderr: ""))
    }
}

/// Mac пускает гостя, но гостю показывает только служебный IPC$ — ни одной папки. Это не
/// «папок нет», а «войдите»: раньше панель оставалась пустой, пока человек не заходил на тот же
/// компьютер через Finder (его сеанс под учётной записью программа потом и подхватывала).
final class SmbGuestSeesNothingTests: XCTestCase {

    private typealias Listing = NetworkBrowserService.SmbListing

    func test_гостьВошёлНоНичегоНеВидит_просимВойти() {
        let macAnswer = """
        Share                                           Type    Comments
        -------------------------------
        IPC$                                            Pipe

        1 shares listed
        """
        let guest = Listing(shares: NetworkBrowserService.parseSmbutilShares(macAnswer), failure: nil)
        XCTAssertTrue(guest.shares.isEmpty)
        XCTAssertTrue(NetworkBrowserService.asksForLogin(afterGuest: guest))
    }

    func test_отказГостю_просимВойти() {
        XCTAssertTrue(NetworkBrowserService.asksForLogin(afterGuest: Listing(shares: [], failure: .authentication)))
    }

    func test_серверМолчит_окнаНет() {
        XCTAssertFalse(NetworkBrowserService.asksForLogin(afterGuest: Listing(shares: [], failure: .other)))
    }

    func test_гостюПапкиВидны_окнаНет() {
        XCTAssertFalse(NetworkBrowserService.asksForLogin(afterGuest: Listing(shares: ["Public"], failure: nil)))
    }

    /// Ответ в нашем окне входа: что дальше.
    func test_вОкнеВходаГостьНичегоНеУвидел_спрашиваемСнова() {
        XCTAssertEqual(NetworkBrowserService.authStep(after: Listing(shares: [], failure: nil), asGuest: true),
                       .askAgain(.guest))
        XCTAssertEqual(NetworkBrowserService.authStep(after: Listing(shares: [], failure: .authentication), asGuest: true),
                       .askAgain(.guest))
    }

    func test_вОкнеВходаНеверныйПароль_спрашиваемСнова() {
        XCTAssertEqual(NetworkBrowserService.authStep(after: Listing(shares: [], failure: .authentication), asGuest: false),
                       .askAgain(.credentials))
    }

    func test_вОкнеВходаВошли_илиСерверПропал_конец() {
        XCTAssertEqual(NetworkBrowserService.authStep(after: Listing(shares: ["Docs"], failure: nil), asGuest: false),
                       .done(["Docs"]))
        XCTAssertEqual(NetworkBrowserService.authStep(after: Listing(shares: [], failure: nil), asGuest: false),
                       .done([]), "вошёл под именем, а папок у него нет — так и есть")
        XCTAssertEqual(NetworkBrowserService.authStep(after: Listing(shares: [], failure: .other), asGuest: true),
                       .done([]))
    }
}

/// «Отмена» во входе на сервер — это «передумал», а не «папок нет»: панель возвращается
/// к списку компьютеров. Раньше она оставалась в пустой папке, и сеть выглядела пропавшей.
final class NetworkSharesResultTests: XCTestCase {

    func test_отменаОтличаетсяОтПустогоСписка() {
        let cancelled = NetworkBrowserService.SharesResult(shares: [], cancelled: true)
        let empty = NetworkBrowserService.SharesResult(shares: [], cancelled: false)
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertFalse(empty.cancelled)
        XCTAssertTrue(cancelled.shares.isEmpty)
    }

    func test_неизвестныйКомпьютерНеСчитаетсяОтменой() async {
        let result = await NetworkBrowserService.shared.listShares(computerName: "нет-такого-\(UUID().uuidString)")
        XCTAssertTrue(result.shares.isEmpty)
        XCTAssertFalse(result.cancelled, "нечего отменять — панель остаётся на месте")
    }
}

/// Вход, набранный в нашем окне, живёт, пока открыта программа: список папок и подключение
/// папки — два разных разговора с сервером, и без этой памяти пароль спрашивался бы дважды.
/// На диск не пишется — для этого есть «Запомнить» (связка ключей).
final class NetworkSessionLoginTests: XCTestCase {

    private let host = "test-host-\(UUID().uuidString).example"

    override func tearDown() {
        NetworkSessionLogin.forget(host)
        super.tearDown()
    }

    func test_запомненныйВходНаходитсяБезУчётаРегистра() {
        XCTAssertNil(NetworkSessionLogin.login(for: host))
        NetworkSessionLogin.remember(host, account: "anna", password: "secret-1")
        let login = NetworkSessionLogin.login(for: host.uppercased())
        XCTAssertEqual(login?.account, "anna")
        XCTAssertEqual(login?.password, "secret-1")
    }

    func test_забытыйВходПропадает() {
        NetworkSessionLogin.remember(host, account: "anna", password: "secret-1")
        NetworkSessionLogin.forget(host)
        XCTAssertNil(NetworkSessionLogin.login(for: host))
    }
}

/// Порядок, в котором программа пробует войти, чтобы прочитать папки компьютера, — молча, как
/// Finder: сначала вход, который она уже знает (набранный за эту работу, сохранённый ею в связке
/// ключей), потом открытый сеанс системы (Finder уже заходил), потом гость. Окно входа — только
/// если ничего из этого не дало папок.
final class SmbListingOrderTests: XCTestCase {

    private typealias Service = NetworkBrowserService
    private typealias Listing = NetworkBrowserService.SmbListing

    func test_ничегоНеИзвестно_системаПотомГость() {
        XCTAssertEqual(Service.listingAttempts(guestFirst: false, sessionLogin: nil, saved: nil),
                       [.system, .guest])
    }

    /// Вход, сохранённый программой, утилите списка передаёт сама программа: в связку ключей
    /// утилита не ходит, и раньше первая попытка шла без пароля — сервер отказывал, вставало окно.
    func test_сохранённыйВход_первым() {
        let saved = NetworkCredentialStore.Credentials(account: "test-user", password: "pw-1")
        XCTAssertEqual(Service.listingAttempts(guestFirst: false, sessionLogin: nil, saved: saved),
                       [.login(account: "test-user", password: "pw-1"), .system, .guest])
    }

    func test_набранныйЗаРаботуВход_передСохранённым_иНеДважды() {
        let session = NetworkSessionLogin.Login(account: "test-user", password: "pw-new")
        let saved = NetworkCredentialStore.Credentials(account: "test-user", password: "pw-old")
        XCTAssertEqual(Service.listingAttempts(guestFirst: false, sessionLogin: session, saved: saved),
                       [.login(account: "test-user", password: "pw-new"),
                        .login(account: "test-user", password: "pw-old"), .system, .guest])
        let same = NetworkCredentialStore.Credentials(account: "test-user", password: "pw-new")
        XCTAssertEqual(Service.listingAttempts(guestFirst: false, sessionLogin: session, saved: same),
                       [.login(account: "test-user", password: "pw-new"), .system, .guest])
    }

    func test_тамГдеВходилиГостем_сразуГость() {
        let saved = NetworkCredentialStore.Credentials(account: "test-user", password: "pw-1")
        XCTAssertEqual(Service.listingAttempts(guestFirst: true, sessionLogin: nil, saved: saved), [.guest])
    }

    /// Папки есть — дальше не пробуем. Сервер не ответил — тоже: гостю он не ответит так же, а
    /// каждая попытка — до пяти секунд ожидания.
    func test_когдаОстановиться() {
        XCTAssertTrue(Service.stopsTrying(after: Listing(shares: ["Docs"], failure: nil)))
        XCTAssertTrue(Service.stopsTrying(after: Listing(shares: [], failure: .other)))
        XCTAssertFalse(Service.stopsTrying(after: Listing(shares: [], failure: .authentication)))
        XCTAssertFalse(Service.stopsTrying(after: Listing(shares: [], failure: nil)), "гость без папок — дальше")
    }
}

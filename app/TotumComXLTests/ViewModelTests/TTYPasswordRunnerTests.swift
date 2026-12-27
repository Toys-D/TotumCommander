import Foundation
import XCTest
@testable import TotumComXLApp

/// Пароль SMB уходит утилите через её терминал, а не строкой запуска, которую видит `ps`.
final class TTYPasswordRunnerTests: XCTestCase {
    /// Стоит вместо `smbutil`: спрашивает пароль у терминала без эха, как она, и пишет, что
    /// получила и с какой строкой запуска. Эхо выключено до вопроса: иначе ответ, пришедший
    /// быстро, терминал успевал показать.
    private let asker = ["-f", "-c", "stty -echo; print -n 'Password for nas.test: '; read -r got; print; print \"args:$*\"; print \"got:$got\"", "zsh", "view", "//user@nas.test"]

    func test_парольУходитВТерминал_аНеВСтрокуЗапуска() throws {
        let secret = "тест-пароль 1"
        let result = try XCTUnwrap(TTYPasswordRunner.run("/bin/zsh", arguments: asker, password: secret))
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("got:\(secret)"), result.output)
        XCTAssertTrue(result.output.contains("args:view //user@nas.test"), result.output)
        XCTAssertFalse(asker.joined(separator: " ").contains(secret))
        XCTAssertFalse(result.output.contains("\r"), "строки без \\r — разбор списка папок их не ждёт")
        XCTAssertEqual(result.output.components(separatedBy: secret).count, 2, "пароль не отражён эхом")
    }

    func test_утилитаМолчит_останавливаетсяПоСроку() throws {
        let started = Date()
        let result = try XCTUnwrap(TTYPasswordRunner.run("/bin/sleep", arguments: ["30"], password: "x", timeout: 0.5))
        XCTAssertEqual(result.status, -1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    /// Вопрос утилиты о пароле — не ответ сервера: пропавший сервер не сходит за неверный пароль.
    func test_вопросОПаролеНеСчитаетсяОтказом() {
        let gone = NetworkBrowserService.smbutilListing(
            status: 64, terminalOutput: "Password for nas.test: \nsmbutil: server connection failed: Host is down\n")
        XCTAssertEqual(gone.failure, .other)
        let refused = NetworkBrowserService.smbutilListing(
            status: 77, terminalOutput: "Password for nas.test: \nsmbutil: server rejected the authentication: Authentication error\n")
        XCTAssertEqual(refused.failure, .authentication)
        let listed = NetworkBrowserService.smbutilListing(status: 0, terminalOutput: """
            Password for nas.test: 
            Share                                           Type    Comments
            -------------------------------
            Общая                                           Disk
            IPC$                                            Pipe
            
            2 shares listed
            """)
        XCTAssertEqual(listed.shares, ["Общая"])
        XCTAssertNil(listed.failure)
    }
}

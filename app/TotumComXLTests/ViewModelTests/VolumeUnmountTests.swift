import Foundation
import XCTest
@testable import TotumComXLApp

/// Отключение тома через диспетчер дисков, память «гостя» и имя, по которому идём к серверу.
final class VolumeUnmountTests: XCTestCase {

    /// Свой маленький образ диска: подключить, отключить нашей дорогой, убедиться, что тома
    /// нет, — и прибрать за собой.
    func test_образДискаОтключаетсяЧерезДиспетчер() throws {
        let folderName = "fcxl-unmount-\(UUID().uuidString)"
        let folder = NSTemporaryDirectory() + folderName
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        // «Прибрать за собой» проверяется, а не подразумевается: после теста образ не должен
        // числиться присоединённым.
        addTeardownBlock {
            XCTAssertFalse(self.output("/usr/bin/hdiutil", ["info"]).contains(folderName),
                           "образ остался присоединённым после теста")
        }
        let image = folder + "/том.dmg"
        let name = "FCXLUnmount\(Int.random(in: 1000...9999))"
        guard run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "4m", "-fs", "APFS",
                                       "-volname", name, image]) == 0 else {
            throw XCTSkip("образ не создался")
        }
        let attach = output("/usr/bin/hdiutil", ["attach", "-nobrowse", image])
        // Отсоединяем по устройству образа — первому «/dev/disk…» в ответе, — а не по точке
        // подключения: том к концу теста уже отключён, точки нет, и по ней образ оставался
        // присоединённым — по одному на каждый прогон, до перезагрузки.
        let device = attach.split(whereSeparator: \.isWhitespace).first { $0.hasPrefix("/dev/disk") }
        defer {
            if let device { _ = run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", String(device)]) }
        }
        let mountPoint = "/Volumes/" + name
        guard attach.contains(mountPoint) else { throw XCTSkip("образ не подключился: \(attach)") }

        // Как в программе — не с главного потока, а главный тем временем крутится: диспетчер
        // перед отключением спрашивает согласия у своих клиентов, и среди них бывает сам этот
        // процесс (после тестов с терминалом — всегда), а отвечает он главным потоком. Занятый
        // ожиданием главный поток не отвечает, и диспетчер ждёт его 10 с («not responding»).
        let started = Date()
        let answer = OutcomeSlot()
        DispatchQueue.global(qos: .userInitiated).async {
            answer.set(VolumeUnmount.unmount(path: mountPoint))
        }
        while answer.value == nil, Date().timeIntervalSince(started) < 40 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        let outcome = try XCTUnwrap(answer.value, "диспетчер не ответил")
        XCTAssertEqual(outcome, .done)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mountPoint), "тома больше нет")
        XCTAssertLessThan(ms, 5000, "отключение без посредника — не секунды")

        // Том, которого уже нет, — отключён: это не ошибка.
        XCTAssertEqual(VolumeUnmount.unmount(path: mountPoint), .done)
    }

    func test_памятьГостя() {
        let defaults = UserDefaults(suiteName: "fcxl.guest.tests")!
        defaults.removePersistentDomain(forName: "fcxl.guest.tests")
        XCTAssertFalse(NetworkGuestMemory.isGuest("Server_FS", defaults: defaults))
        NetworkGuestMemory.remember("Server_FS", defaults: defaults)
        XCTAssertTrue(NetworkGuestMemory.isGuest("server_fs", defaults: defaults), "без учёта регистра")
        NetworkGuestMemory.remember("192.168.77.5", defaults: defaults)
        NetworkGuestMemory.forget("SERVER_FS", defaults: defaults)
        XCTAssertFalse(NetworkGuestMemory.isGuest("server_fs", defaults: defaults))
        XCTAssertTrue(NetworkGuestMemory.isGuest("192.168.77.5", defaults: defaults))
    }

    func test_имяИзОтветаNetBIOS() {
        XCTAssertEqual(NetworkBrowserService.parseNetBIOSLookup(
            "Got response from 192.168.77.169\nIP address of server_fs: 192.168.77.169\n"), "192.168.77.169")
        XCTAssertNil(NetworkBrowserService.parseNetBIOSLookup("smbutil: unable to resolve nobody\n"))
        XCTAssertTrue(NetworkBrowserService.looksLikeIPv4("192.168.77.169"))
        XCTAssertFalse(NetworkBrowserService.looksLikeIPv4("server_fs"))
        XCTAssertFalse(NetworkBrowserService.looksLikeIPv4("macbook.local"))
        XCTAssertFalse(NetworkBrowserService.looksLikeIPv4("1.2.3"))
    }

    private func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func output(_ tool: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Ответ отключения из фоновой очереди — для главного потока, который его ждёт.
private final class OutcomeSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: VolumeUnmount.Outcome?
    var value: VolumeUnmount.Outcome? { lock.withLock { stored } }
    func set(_ outcome: VolumeUnmount.Outcome) { lock.withLock { stored = outcome } }
}

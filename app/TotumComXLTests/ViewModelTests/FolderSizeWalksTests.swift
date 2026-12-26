import XCTest
@testable import TotumComXLApp

/// Подсчёт размера одной папки: считает всё, что внутри, и одну папку двум панелям — один раз.
final class FolderSizeWalksTests: XCTestCase {

    /// Обход, который длится, пока его не отпустят, и помнит, сколько раз его начинали.
    private final class SlowWalk: @unchecked Sendable {
        private let lock = NSLock()
        private var _started: [String] = []
        private var _stopped = 0
        private var _open = false
        var started: [String] { lock.withLock { _started } }
        var stopped: Int { lock.withLock { _stopped } }
        func release() { lock.withLock { _open = true } }
        func run(_ path: String, _ isCancelled: () -> Bool) -> UInt64 {
            lock.withLock { _started.append(path) }
            while !lock.withLock({ _open }) {
                if isCancelled() { lock.withLock { _stopped += 1 }; return 1 }
                usleep(2_000)
            }
            return 100
        }
    }

    private func wait(_ title: String, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), title)
    }

    func test_двеПанелиОднуПапкуСчитаютОдинРаз() async throws {
        let slow = SlowWalk()
        let walks = FolderSizeWalks { path, _, cancelled in slow.run(path, cancelled) }
        let left = Task { await walks.measure("/a", priority: .utility) }
        let right = Task { await walks.measure("/a", priority: .utility) }
        try await wait("обход не начался") { walks.waiting(for: "/a") == 2 }
        slow.release()
        let sizes = await [left.value?.size, right.value?.size]
        XCTAssertEqual(sizes, [100, 100])
        XCTAssertEqual(slow.started, ["/a"])
    }

    /// Одна панель ушла из папки — вторая свой ответ получает.
    func test_ушлаОднаПанель_втораяДождётся() async throws {
        let slow = SlowWalk()
        let walks = FolderSizeWalks { path, _, cancelled in slow.run(path, cancelled) }
        let left = Task { await walks.measure("/a", priority: .utility) }
        let right = Task { await walks.measure("/a", priority: .utility) }
        try await wait("обход не начался") { walks.waiting(for: "/a") == 2 }
        left.cancel()
        try await wait("ушедшую не отпустили") { walks.waiting(for: "/a") == 1 }
        slow.release()
        let size = await right.value?.size
        XCTAssertEqual(size, 100)
        XCTAssertEqual(slow.stopped, 0)
    }

    /// Ушли все — обход останавливается, а недосчитанное число никому не отдаётся.
    func test_ушлиВсе_обходОстановлен() async throws {
        let slow = SlowWalk()
        let walks = FolderSizeWalks { path, _, cancelled in slow.run(path, cancelled) }
        let only = Task { await walks.measure("/a", priority: .utility) }
        try await wait("обход не начался") { slow.started.count == 1 }
        only.cancel()
        let answer = await only.value
        XCTAssertNil(answer)
        try await wait("обход идёт дальше") { slow.stopped == 1 }
    }

    /// Программы — тоже файлы: папка «Программы» показывала 19 ГБ вместо 126.
    func test_содержимоеПрограммСчитается() async throws {
        let root = NSTemporaryDirectory() + "размер-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        try FileManager.default.createDirectory(atPath: root + "/Игра.app/Contents", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root + "/Игра.app/Contents/данные", contents: Data(count: 5000))
        FileManager.default.createFile(atPath: root + "/текст", contents: Data(count: 10))
        let measured = await FolderSizeWalks().measure(root, priority: .utility)
        XCTAssertEqual(measured?.size, 5010)
    }

    /// В медиатеку «Фото» — только по просьбе: иначе macOS спросила бы разрешение посреди работы.
    func test_медиатекаФото_толькоПоПросьбе() async throws {
        let root = NSTemporaryDirectory() + "размер-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        try FileManager.default.createDirectory(atPath: root + "/Моя.photoslibrary/originals", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root + "/Моя.photoslibrary/originals/снимок", contents: Data(count: 5000))
        FileManager.default.createFile(atPath: root + "/текст", contents: Data(count: 10))
        let quiet = await FolderSizeWalks().measure(root, priority: .utility)
        let asked = await FolderSizeWalks().measure(root, byRequest: true, priority: .utility)
        XCTAssertEqual([quiet?.size, asked?.size], [10, 5010])
    }
}

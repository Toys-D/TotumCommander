import XCTest
@testable import TotumComXLApp

/// WebDAV по умолчанию затирает: перенос на занятое имя сначала стирает то, что там лежит, а
/// удаление папки сносит всё дерево. Программа должна просить сервер этого не делать.
final class WebDAVSafetyTests: XCTestCase {

    private var server: Process?
    private var root = ""
    private var fileSystem: WebDAVRemoteFileSystem!

    override func setUp() async throws {
        root = NSTemporaryDirectory() + "webdav-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", FileManager.default.currentDirectoryPath
                             + "/app/TotumComXLTests/Fixtures/webdav_test_server.py", root]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        server = process
        // Порт сервер печатает первой строкой; закрытый вывод означает, что он не поднялся.
        var line = Data()
        while !line.contains(0x0A) {
            let chunk = pipe.fileHandleForReading.availableData
            guard !chunk.isEmpty else { throw XCTSkip("пробный сервер не запустился") }
            line.append(chunk)
        }
        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        fileSystem = WebDAVRemoteFileSystem(
            connection: RemoteConnection(proto: .webdav, host: "127.0.0.1", port: try XCTUnwrap(UInt16(text))),
            password: "")
        try await fileSystem.connect()
    }

    override func tearDown() async throws {
        fileSystem?.disconnect()
        server?.terminate()
        try? FileManager.default.removeItem(atPath: root)
    }

    private func put(_ path: String, _ text: String) throws {
        let full = root + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: full))
    }

    private func text(_ path: String) -> String? { try? String(contentsOfFile: root + path, encoding: .utf8) }

    private func assertRefused(_ what: String, _ action: () async throws -> Void) async {
        do { try await action(); XCTFail("сервер не отказал: \(what)") } catch {}
    }

    func test_переименованиеНаЗанятоеИмя_ПрежнийФайлЦел() async throws {
        try put("/draft.txt", "новый")
        try put("/report.txt", "прежний")

        await assertRefused("переименование") { try await self.fileSystem.rename(at: "/draft.txt", to: "report.txt") }

        XCTAssertEqual(text("/report.txt"), "прежний")
        XCTAssertEqual(text("/draft.txt"), "новый")
    }

    func test_переносНаЗанятуюПапку_ЕёСодержимоеЦело() async throws {
        try put("/a/photo/1.jpg", "один")
        try put("/b/photo/2.jpg", "два")

        await assertRefused("перенос") { try await self.fileSystem.moveItem(from: "/a/photo", to: "/b/photo") }

        XCTAssertEqual(text("/b/photo/2.jpg"), "два")
        XCTAssertEqual(text("/a/photo/1.jpg"), "один")
    }

    func test_удалениеФайла_ПапкуПодЭтимИменемНеСносит() async throws {
        try put("/archive/letter.txt", "письмо")

        await assertRefused("удаление") { try await self.fileSystem.deleteItem(at: "/archive", isDirectory: false) }

        XCTAssertEqual(text("/archive/letter.txt"), "письмо")
    }

    func test_обычныеПереименованиеПереносИУдаление_Работают() async throws {
        try put("/one.txt", "1")
        try put("/folder/two.txt", "2")

        try await fileSystem.rename(at: "/one.txt", to: "first.txt")
        try await fileSystem.moveItem(from: "/first.txt", to: "/folder/first.txt")
        XCTAssertEqual(text("/folder/first.txt"), "1")
        try await fileSystem.deleteItem(at: "/folder/first.txt", isDirectory: false)
        XCTAssertNil(text("/folder/first.txt"))
        try await fileSystem.deleteItem(at: "/folder", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/folder"))
    }
}

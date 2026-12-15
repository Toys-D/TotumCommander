import XCTest
@testable import TotumComXLApp

/// Файлы, о которых молчит имя (HEAD, config, index из .git), просмотр показывает по
/// содержимому: текст — текстом, двоичное без известного типа — HEX.
final class ViewerContentSniffTests: XCTestCase {

    func test_безРасширенияИНеизвестноеСмотрятсяПоСодержимому() {
        for name in ["HEAD", "config", "index", "COMMIT_EDITMSG", "Makefile", ".gitignore", "notes.qqq"] {
            XCTAssertTrue(needsContentSniff(fileName: name), name)
        }
    }

    func test_известноеПоИмениНеТрогается() {
        for name in ["a.txt", "README.md", "photo.png", "pack.zip", "tool.exe", "book.pdf"] {
            XCTAssertFalse(needsContentSniff(fileName: name), name)
        }
    }

    func test_текстТекстом() {
        XCTAssertEqual(contentMode(forSample: Data("ref: refs/heads/main\n".utf8), fileName: "HEAD"), .text)
        XCTAssertEqual(contentMode(forSample: Data("[core]\n\tbare = false\n".utf8), fileName: "config"), .text)
        XCTAssertEqual(contentMode(forSample: Data(), fileName: "empty"), .text, "пустой — текст, «файл пуст»")
        var utf16 = Data([0xFF, 0xFE])
        utf16.append("привет".data(using: .utf16LittleEndian)!)
        XCTAssertEqual(contentMode(forSample: utf16, fileName: "note"), .text, "нули UTF-16 — не двоичное")
    }

    func test_двоичноеБезТипаВHEXСТипомКарточкой() {
        var index = Data("DIRC".utf8)
        index.append(Data(repeating: 0, count: 60))
        index.append(Data("app/main.swift".utf8))
        XCTAssertEqual(contentMode(forSample: index, fileName: "index"), .hex, "index из .git — HEX")
        XCTAssertEqual(contentMode(forSample: index, fileName: "blob.qqq"), .hex, "тип неизвестен и системе")
        XCTAssertEqual(contentMode(forSample: index, fileName: "data.plist"), .info,
                       "двоичное известного системе типа — карточка, как раньше")
    }

    func test_правитьУТекстаБезРасширения() {
        XCTAssertTrue(viewerOffersEdit(fileName: "HEAD", fileExtension: "", isDirectory: false,
                                       insideRemote: false, looksLikeText: true))
        XCTAssertFalse(viewerOffersEdit(fileName: "index", fileExtension: "", isDirectory: false,
                                        insideRemote: false, looksLikeText: false),
                       "двоичное без расширения — не править")
    }

    func test_файлСДискаЧитаетсяПоНачалу() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fcxl-sniff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let head = dir.appendingPathComponent("HEAD")
        try "ref: refs/heads/TotumCommander\n".write(to: head, atomically: true, encoding: .utf8)
        let mode = await sniffContentMode(path: head.path)
        XCTAssertEqual(mode, .text)
        let missing = await sniffContentMode(path: dir.appendingPathComponent("нет").path)
        XCTAssertEqual(missing, .info, "не прочиталось — карточка сведений")
    }

    /// Чтение, которое не дождалось данных, — ошибка, которую просмотр покажет надписью, а не
    /// падение программы. Так было с файлом Google Drive, который не успел скачаться: открыть
    /// его можно, а чтение кончается «время ожидания истекло», и программа вылетала. Здесь то
    /// же самое даёт соединение, по которому ничего не приходит, с ожиданием в 0,2 секунды.
    func test_чтениеНеДождалось_ошибка_аНеПадение() throws {
        let server = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { Darwin.close(server) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = Darwin.bind(server, $0, length)
                _ = Darwin.getsockname(server, $0, &length)
            }
        }
        XCTAssertEqual(Darwin.listen(server, 1), 0)
        let client = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        let connected = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(client, $0, length) }
        }
        XCTAssertEqual(connected, 0)
        let accepted = Darwin.accept(server, nil, nil)
        defer { Darwin.close(accepted) }
        // Другая сторона молчит; ждём не дольше 0,2 секунды.
        var wait = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))

        let handle = FileHandle(fileDescriptor: client, closeOnDealloc: true)
        XCTAssertThrowsError(try readPrefix(of: handle, maxBytes: 64 * 1024),
                             "не дождались — ошибка; просмотр покажет её, программа жива")
    }
}

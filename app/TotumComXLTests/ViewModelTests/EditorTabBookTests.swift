import Foundation
import XCTest
@testable import TotumComXLApp

/// Редактор вместо Monaco: отвечает, как страница, — текстом на миг вопроса, но позже.
@MainActor
private final class FakeSurface: EditorTextSurface {
    /// Что сейчас в редакторе; `nil` — редактор не готов или страница упала.
    var text: String?
    var shown: [String] = []
    var loadingShown = 0
    /// Держать ответы, пока тест не отпустит, — как долгий ответ страницы.
    var holdReplies = false
    private var waiting: [(CheckedContinuation<String?, Never>, String?)] = []

    func currentText() async -> String? {
        let snapshot = text   // страница считает текст в миг вопроса
        if holdReplies {
            return await withCheckedContinuation { waiting.append(($0, snapshot)) }
        }
        await Task.yield()
        return snapshot
    }

    func show(_ text: String, language: String) {
        self.text = text
        shown.append(text)
    }

    func beginLoading() { loadingShown += 1 }

    var hasWaitingReplies: Bool { !waiting.isEmpty }

    func releaseReplies() {
        holdReplies = false
        let replies = waiting
        waiting = []
        for (continuation, snapshot) in replies { continuation.resume(returning: snapshot) }
    }
}

/// Диск вместо файлов: отвечает сразу или ждёт, пока тест не отпустит.
@MainActor
private final class FakeDisk {
    var files: [String: String] = [:]
    var reads: [String] = []
    var gated: Set<String> = []
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]

    func read(_ path: String) async -> Result<EditorTabBook.Decoded, Error> {
        reads.append(path)
        if gated.contains(path) {
            await withCheckedContinuation { waiting[path] = $0 }
        }
        guard let text = files[path] else { return .failure(CocoaError(.fileNoSuchFile)) }
        return .success((text, .utf8, true))
    }

    func release(_ path: String) {
        gated.remove(path)
        waiting.removeValue(forKey: path)?.resume()
    }
}

@MainActor
final class EditorTabBookTests: XCTestCase {
    private var surface: FakeSurface!
    private var disk: FakeDisk!
    private var book: EditorTabBook!

    override func setUp() async throws {
        surface = FakeSurface()
        disk = FakeDisk()
        disk.files = ["/a.txt": "A", "/b.txt": "B", "/c.txt": "C"]
        let disk = disk!
        book = EditorTabBook(surface: surface, read: { await disk.read($0) })
    }

    /// Дождаться, пока прочитанное ляжет и учёт успокоится.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    private func open(_ path: String) async {
        await book.open(path: path, source: .fileSystem, language: "plaintext").value
        await settle()
    }

    private func content(_ path: String) -> String? {
        book.index(of: path).map { book.tabs[$0].content }
    }

    /// Закрыли вкладку ЛЕВЕЕ открытой: правки открытой остаются в ней и в редакторе.
    func test_закрытиеСоседнейВкладки_неСтираетПравкиОткрытой() async {
        await open("/a.txt"); await open("/b.txt"); await open("/c.txt")
        await book.select(path: "/b.txt").value
        surface.text = "B с правкой"   // человек печатает

        await book.perform { book in
            await book.captureEditorText()
            book.remove(path: "/a.txt")
        }.value

        XCTAssertEqual(book.active?.path, "/b.txt", "открытой остаётся та же вкладка")
        XCTAssertEqual(content("/b.txt"), "B с правкой")
        XCTAssertTrue(book.active?.isDirty == true, "правка видна как несохранённая")
        XCTAssertEqual(surface.text, "B с правкой", "редактор не перезаписан чужим текстом")
    }

    /// Есть ли в окне что терять — спрашивают перед выходом из программы: несохранённая
    /// вкладка (и не открытая сейчас тоже) или правка, сохранённая, но не дошедшая до архива.
    func test_естьЛиЧтоТерять() async {
        await open("/a.txt"); await open("/b.txt")
        XCTAssertFalse(book.hasUnsaved, "только открыли")

        surface.text = "B с правкой"
        await book.captureEditorText()
        await book.select(path: "/a.txt").value
        XCTAssertTrue(book.hasUnsaved, "правка осталась во вкладке, с которой ушли")

        book.markSaved(path: "/b.txt", text: "B с правкой")
        XCTAssertFalse(book.hasUnsaved)

        book.tabs[0].archiveNeedsUpdate = true
        XCTAssertTrue(book.hasUnsaved, "сохранено во временную копию, а в архив ещё нет")
    }

    /// Закрыли открытую — на её месте соседняя со СВОИМ текстом.
    func test_закрытиеОткрытойВкладки_показываетСоседнюю() async {
        await open("/a.txt"); await open("/b.txt"); await open("/c.txt")
        await book.select(path: "/b.txt").value
        book.remove(path: "/b.txt")
        XCTAssertEqual(book.active?.path, "/c.txt")
        XCTAssertEqual(surface.text, "C")
    }

    /// Открыли второй файл, пока редактор отвечал про первый: текст первого — в первый,
    /// второй — со своим текстом.
    func test_ответРедактора_уходитВСвоюВкладку() async {
        await open("/a.txt")
        surface.text = "A с правкой"
        surface.holdReplies = true
        let opening = book.open(path: "/b.txt", source: .fileSystem, language: "plaintext")
        await settle()
        XCTAssertTrue(surface.hasWaitingReplies, "окно спросило текст A перед переходом")
        surface.releaseReplies()
        await opening.value
        await settle()

        XCTAssertEqual(content("/a.txt"), "A с правкой", "правки A не потерялись")
        XCTAssertEqual(content("/b.txt"), "B", "в B — текст B, а не A")
        XCTAssertEqual(surface.text, "B")

        await book.select(path: "/a.txt").value
        XCTAssertEqual(surface.text, "A с правкой", "вернулись к A — видна правка")
    }

    /// Пока новый файл читается, сохранить его нечего, а прежний сохраняется своим текстом.
    func test_сохранениеВоВремяЗагрузки_неПишетЧужойТекст() async {
        await open("/a.txt")
        surface.text = "A с правкой"
        disk.gated = ["/b.txt"]
        await book.open(path: "/b.txt", source: .fileSystem, language: "plaintext").value
        XCTAssertNil(book.editorHolds, "пока B читается, в редакторе не вкладка")

        let forB = await book.textForSaving(path: "/b.txt")
        XCTAssertEqual(forB, .notLoaded, "в B нельзя писать текст A")
        let forA = await book.textForSaving(path: "/a.txt")
        XCTAssertEqual(forA, .text("A с правкой"))

        disk.release("/b.txt")
        await settle()
        XCTAssertEqual(surface.text, "B")
        let afterLoad = await book.textForSaving(path: "/b.txt")
        XCTAssertEqual(afterLoad, .text("B"))
    }

    /// Редактор не ответил (страница упала) — сохранять нельзя: вышел бы пустой файл.
    func test_молчащийРедактор_сохранениеОтказывает() async {
        await open("/a.txt")
        surface.text = nil
        let result = await book.textForSaving(path: "/a.txt")
        XCTAssertEqual(result, .editorSilent)
    }

    /// Стёрли весь текст и ушли на другую вкладку — вернувшись, видим пустой лист, а не файл
    /// с диска поверх правки.
    func test_пустаяВкладка_неПеречитываетсяСДиска() async {
        await open("/a.txt")
        surface.text = ""
        await open("/b.txt")
        await book.select(path: "/a.txt").value
        XCTAssertEqual(disk.reads.filter { $0 == "/a.txt" }.count, 1, "A прочитан один раз")
        XCTAssertEqual(surface.text, "")
        XCTAssertTrue(book.active?.isDirty == true)
    }

    /// Ушли с вкладки, пока её файл читался: прочитанное ложится в неё, а не в редактор.
    func test_дочитанныйФайлУшедшейВкладки_неЛезетВРедактор() async {
        await open("/a.txt")
        disk.gated = ["/b.txt"]
        await book.open(path: "/b.txt", source: .fileSystem, language: "plaintext").value
        await book.select(path: "/a.txt").value
        XCTAssertEqual(surface.text, "A")
        disk.release("/b.txt")
        await settle()
        XCTAssertEqual(surface.text, "A", "редактор по-прежнему показывает A")
        XCTAssertEqual(content("/b.txt"), "B")
        await book.select(path: "/b.txt").value
        XCTAssertEqual(surface.text, "B")
    }
}

/// То же — в настоящем окне редактора с настоящим Monaco: правка первого файла переживает
/// открытие второго, и каждый файл сохраняется своим текстом.
@MainActor
final class MonacoEditorWindowTabsTests: XCTestCase {
    private var folder: String!

    override func setUp() async throws {
        folder = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func wait(_ what: String, timeout: TimeInterval = 20,
                      until condition: @MainActor () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("не дождались: \(what)")
        throw XCTSkip("дальше проверять нечего")
    }

    func test_правкаПервогоФайла_переживаетОткрытиеВторого() async throws {
        let a = (folder as NSString).appendingPathComponent("a.txt")
        let b = (folder as NSString).appendingPathComponent("b.txt")
        try "A".write(toFile: a, atomically: true, encoding: .utf8)
        try "B".write(toFile: b, atomically: true, encoding: .utf8)

        let window = MonacoEditorWindow(identifier: UUID(), path: a, source: .fileSystem,
                                        operations: FileOperationsService(bridgeService: CoreBridgeService()),
                                        onClose: { _ in })
        defer { window.window?.orderOut(nil) }
        try await wait("редактор показал a.txt") {
            let text = await window.monaco.currentText()
            return window.book.editorHolds == a && text == "A"
        }

        // Человек правит a.txt и сразу открывает b.txt (F4 из панели).
        _ = try await window.monaco.webView.evaluateJavaScript("editor.setValue('A с правкой'); 1")
        window.addTab(path: b, source: .fileSystem)
        try await wait("редактор показал b.txt") {
            let text = await window.monaco.currentText()
            return window.book.editorHolds == b && text == "B"
        }

        let saveA = await window.saveTab(path: a)
        let saveB = await window.saveTab(path: b)
        XCTAssertTrue(saveA)
        XCTAssertTrue(saveB)
        XCTAssertEqual(try String(contentsOfFile: a, encoding: .utf8), "A с правкой")
        XCTAssertEqual(try String(contentsOfFile: b, encoding: .utf8), "B", "в b.txt не попал текст a.txt")
    }
}

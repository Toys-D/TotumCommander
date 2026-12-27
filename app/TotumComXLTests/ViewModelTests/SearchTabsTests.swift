import AppKit
import PDFKit
import SwiftUI
import XCTest

@testable import TotumComXLApp

@MainActor
extension AdvancedSearchViewModel {
    /// Заполнить форму так, чтобы начался поиск этого рода.
    func ask(_ kind: SearchMode, text: String = "договор") {
        tab = kind == .duplicates ? .duplicates : .files
        fromIndex = kind == .spotlight
        contentQuery = kind == .byContent ? text : ""
    }
}

/// Две вкладки поиска: «Файлы» (имя и текст вместе) и «Дубликаты».
@MainActor
final class SearchTabsTests: XCTestCase {

    private var folder: URL!

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fcxl-tabs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    private func model() -> AdvancedSearchViewModel {
        let vm = AdvancedSearchViewModel()
        vm.sortDefaults = nil
        vm.placesDefaults = UserDefaults(suiteName: "search-tabs-\(UUID().uuidString)")!
        vm.rootPath = folder.path
        return vm
    }

    private func find(_ vm: AdvancedSearchViewModel) -> [String] {
        vm.search()
        let limit = Date().addingTimeInterval(20)
        while vm.isSearching, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertFalse(vm.isSearching, "поиск закончился")
        XCTAssertNil(vm.errorMessage)
        return vm.results.map(\.name).sorted()
    }

    private func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    /// Настоящий документ Word (или RTF, ODT) с этими абзацами.
    private func writeDocument(_ name: String, _ text: String, _ type: NSAttributedString.DocumentType) throws {
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
        try string.data(from: NSRange(location: 0, length: string.length),
                        documentAttributes: [.documentType: type]).write(to: folder.appendingPathComponent(name))
    }

    /// Настоящий PDF с текстом: по странице на строку массива.
    private func writePDF(_ name: String, _ pages: [String]) throws {
        let document = PDFDocument()
        for (index, text) in pages.enumerated() {
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            view.string = text
            document.insert(try XCTUnwrap(PDFDocument(data: view.dataWithPDF(inside: view.bounds))?.page(at: 0)), at: index)
        }
        XCTAssertTrue(document.write(to: folder.appendingPathComponent(name)))
    }

    // MARK: - Вкладки и что ищем

    func test_двеВкладки() {
        XCTAssertEqual(SearchTab.allCases, [.files, .duplicates])
        for tab in SearchTab.allCases {
            XCTAssertFalse(tab.title.hasPrefix("search."), "нет перевода: \(tab.title)")
            XCTAssertNotNil(NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil))
        }
    }

    /// Какой это поиск, решает то, что введено, а не отдельный режим.
    func test_родПоискаСледуетИзФормы() {
        let vm = model()
        XCTAssertEqual(vm.searchMode, .byName)
        vm.contentQuery = "  \n"
        XCTAssertEqual(vm.searchMode, .byName, "пробелы — не текст")
        vm.contentQuery = "договор"
        XCTAssertEqual(vm.searchMode, .byContent)
        vm.fromIndex = true
        XCTAssertEqual(vm.searchMode, .spotlight)
        vm.contentQuery = ""
        XCTAssertEqual(vm.searchMode, .spotlight)
        vm.tab = .duplicates
        XCTAssertEqual(vm.searchMode, .duplicates)
    }

    func test_имяИТекстВместе() throws {
        try write("договор 1.txt", "аренда склада")
        try write("договор 2.txt", "поставка")
        try write("смета.txt", "аренда крана")
        let vm = model()
        vm.pattern = "договор"
        XCTAssertEqual(find(vm), ["договор 1.txt", "договор 2.txt"], "без текста — просто по имени")
        vm.contentQuery = "АРЕНДА"
        XCTAssertEqual(find(vm), ["договор 1.txt"])
        vm.pattern = ""
        XCTAssertEqual(find(vm), ["договор 1.txt", "смета.txt"], "имя не задано — любые файлы")
        XCTAssertEqual(SearchHistory.load(.name, from: vm.placesDefaults), ["договор"])
        XCTAssertEqual(SearchHistory.load(.text, from: vm.placesDefaults), ["АРЕНДА"])
    }

    /// Regex у каждого поля свой.
    func test_выраженияПорознь() throws {
        try write("Отчёт 12.txt", "итог: 500 (руб.)")
        try write("отчёт.txt", "итог: 500 (руб.)")
        let vm = model()
        vm.pattern = "^отч[а-яё]+ \\d+"
        vm.nameRegex = true
        XCTAssertEqual(find(vm), ["Отчёт 12.txt"])
        vm.contentQuery = "500 (руб.)"
        XCTAssertEqual(find(vm), ["Отчёт 12.txt"], "скобки в тексте — просто скобки")
        vm.pattern = "*"
        XCTAssertEqual(find(vm).count, 2, "звёздочка по умолчанию — не ошибка в выражении")
        vm.contentQuery = "\\d{3}\\s\\("
        vm.textRegex = true
        XCTAssertEqual(find(vm).count, 2)
    }

    // MARK: - Внутри PDF и Word

    func test_находитВнутриДокументов() throws {
        try writeDocument("письмо.docx", "Здравствуйте!\nСрок аренды — год.", .officeOpenXML)
        try writeDocument("старое.doc", "Срок аренды — два года.", .docFormat)
        try writeDocument("заметка.rtf", "Срок аренды — три.", .rtf)
        try writeDocument("открытый.odt", "Срок аренды — четыре.", .openDocument)
        try writePDF("скан.pdf", ["Первая страница", "Срок\nаренды — пять"])
        try write("простой.txt", "срок аренды")
        try write("мимо.txt", "ничего")
        let vm = model()
        vm.contentQuery = "срок аренды"
        XCTAssertEqual(find(vm), ["заметка.rtf", "открытый.odt", "письмо.docx", "простой.txt", "скан.pdf", "старое.doc"])
        func hit(_ name: String) -> SearchHit? { vm.results.first { $0.name == name } }
        XCTAssertEqual(hit("письмо.docx")?.lineContent, "Срок аренды — год.")
        XCTAssertEqual(hit("скан.pdf")?.lineContent, L("search.page", 2, "Срок аренды — пять"), "перенос строки — не помеха")
        XCTAssertNotNil(hit("письмо.docx")?.size)
        XCTAssertNotNil(hit("письмо.docx")?.dateModified)
        XCTAssertTrue(vm.unchecked.isEmpty, "\(vm.unchecked)")

        vm.pattern = "*.pdf"
        XCTAssertEqual(find(vm), ["скан.pdf"], "имя решает и для документов")
        vm.pattern = "*"
        vm.caseSensitive = true
        XCTAssertEqual(find(vm), ["простой.txt"], "регистр тоже")
    }

    /// В списке — кусок вокруг найденного, даже если оно в глубине длинного абзаца; «ё» и «й» в
    /// документе бывают записаны двумя знаками.
    func test_кусокВокругНайденного() throws {
        let long = String(repeating: "Ёжик и чайник 😀 ", count: 80).decomposedStringWithCanonicalMapping
        try writeDocument("длинный.docx", long + "счёт № 1742 оплачен " + long, .officeOpenXML)
        let vm = model()
        for (query, isRegex) in [("счёт № 1742", false), ("сч[её]т № \\d{4}", true)] {
            vm.contentQuery = query
            vm.textRegex = isRegex
            XCTAssertEqual(find(vm), ["длинный.docx"], query)
            let shown = try XCTUnwrap(vm.results.first?.lineContent)
            XCTAssertTrue(shown.contains("счёт № 1742 оплачен"), shown)
            XCTAssertTrue(shown.hasPrefix("…") && shown.hasSuffix("…"), shown)
            XCTAssertLessThan(shown.count, 320)
        }
    }

    /// Служебная начинка PDF и RTF — не текст документа.
    func test_разметкаДокументаНеНаходится() throws {
        try writePDF("пустой.pdf", ["Привет"])
        try writeDocument("пустой.rtf", "Привет", .rtf)
        let vm = model()
        for word in ["endobj", "fonttbl"] {
            vm.contentQuery = word
            XCTAssertEqual(find(vm), [], word)
        }
    }

    /// Не прочитался — значит не проверен, а не «не нашлось».
    func test_документКоторыйНеОткрылся_названСреди_непроверенных() throws {
        try write("битый.docx", "это не документ")
        try writePDF("под паролем.pdf", ["аренда"])
        let locked = folder.appendingPathComponent("под паролем.pdf")
        let document = try XCTUnwrap(PDFDocument(url: locked))
        XCTAssertTrue(document.write(to: locked, withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "y"]))
        try write("~$письмо.docx", "служебный файл Word")
        try write("пустой.doc", "")
        let vm = model()
        vm.contentQuery = "аренда"
        XCTAssertEqual(find(vm), [])
        XCTAssertEqual(Set(vm.unchecked.map { ($0 as NSString).lastPathComponent }), ["битый.docx", "под паролем.pdf"])
    }

    /// Закрытый правами документ видят и ядро, и чтение документов — а место одно.
    func test_закрытыйДокумент_названОдинРаз() throws {
        try writeDocument("закрытый.docx", "аренда", .officeOpenXML)
        try write("закрытый.txt", "аренда")
        for name in ["закрытый.docx", "закрытый.txt"] {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.appendingPathComponent(name).path)
        }
        let vm = model()
        vm.contentQuery = "аренда"
        XCTAssertEqual(find(vm), [])
        XCTAssertEqual(vm.unchecked.map { ($0 as NSString).lastPathComponent }.sorted(), ["закрытый.docx", "закрытый.txt"])
    }

    func test_документыСлушаютсяПропускатьИРазмера() throws {
        try writeDocument("письмо.docx", "аренда", .officeOpenXML)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("старьё"), withIntermediateDirectories: true)
        try writeDocument("старьё/ещё.docx", "аренда", .officeOpenXML)
        let question = try XCTUnwrap(DocumentTextSearch.Question("аренда", isRegex: false, caseSensitive: false))
        func names(_ change: (inout DocumentTextSearch.Scope) -> Void) -> [String] {
            var scope = DocumentTextSearch.Scope(root: folder.path)
            change(&scope)
            var found: [String] = []
            DocumentTextSearch.search(question, in: scope) { found.append($0.name) }
            return found.sorted()
        }
        XCTAssertEqual(names { _ in }, ["ещё.docx", "письмо.docx"].sorted())
        XCTAssertEqual(names { $0.excludes = ["старьё"] }, ["письмо.docx"])
        XCTAssertEqual(names { $0.recursive = false }, ["письмо.docx"])
        XCTAssertEqual(names { $0.limits = SearchFileLimits(minBytes: 50_000_000, maxBytes: 0, from: nil, to: nil) }, [])
    }

    /// Выражение, которое может думать вечно, отпускают; поиск идёт дальше.
    func test_тяжёлоеВыражениеНеВешаетПоиск() throws {
        let expression = try XCTUnwrap(SearchExpression("(a+)+b", caseSensitive: false, timeLimit: 0.2))
        let started = Date()
        guard case .gaveUp = expression.first(in: String(repeating: "a", count: 60)) else { return XCTFail("не отпустил") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        guard case .found = expression.first(in: "xaab") else { return XCTFail("простое находит") }
        XCTAssertNil(SearchExpression("(", caseSensitive: false, timeLimit: 0.2))
    }

    // MARK: - Условия формы

    func test_условияПоВкладкам() {
        let vm = model()
        vm.nameMask = "*.txt"
        XCTAssertEqual(vm.filterState.nameMask, "", "на «Файлах» имя — сам вопрос")
        vm.tab = .duplicates
        XCTAssertEqual(vm.filterState.nameMask, "*.txt")
        vm.tab = .files
        vm.fileType = .dirsOnly
        XCTAssertEqual(vm.filterState.type, .dirsOnly)
        XCTAssertFalse(vm.textRulesOutFolders)
        vm.contentQuery = "договор"
        XCTAssertEqual(vm.filterState.type, .all, "внутри папки текста нет — условие не действует")
        XCTAssertTrue(vm.textRulesOutFolders, "и об этом сказано")
    }

    func test_изИндекса_нуженВопрос() {
        let vm = model()
        XCTAssertNil(vm.problemBeforeSearch, "обходом можно спросить и всё подряд")
        vm.fromIndex = true
        XCTAssertEqual(vm.problemBeforeSearch, L("search.spot.needQuery"))
        vm.pattern = "отчёт"
        XCTAssertNil(vm.problemBeforeSearch)
    }

    /// Всё раскрыто и все подсказки на месте: форма не вытесняет список и помещается на экран
    /// небольшого ноутбука.
    func test_спискуОстаётсяМесто() throws {
        let defaults = UserDefaults.standard
        let before = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(before.merging(["fcxl.search.filtersExpanded": true]) { $1 },
                                   forName: UserDefaults.argumentDomain)
        let vm = model()
        vm.contentQuery = "аренда"
        vm.readPictures = true
        vm.fileType = .dirsOnly
        vm.panelIsOnServer = true
        let host = NSHostingView(rootView: AdvancedSearchContentView(vm: vm))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 560), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.layoutIfNeeded()
        func table(in view: NSView) -> NSTableView? {
            (view as? NSTableView) ?? view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        let list = try XCTUnwrap(table(in: host)?.enclosingScrollView)
        XCTAssertGreaterThanOrEqual(list.frame.height, 90)
        XCTAssertGreaterThanOrEqual(host.convert(list.bounds, from: list).minY, 0)
        XCTAssertLessThanOrEqual(window.frame.height, 800)
    }

    /// Окно поиска с этой моделью и его список находок.
    private func window(_ vm: AdvancedSearchViewModel) throws -> (window: NSWindow, table: NSTableView) {
        let host = NSHostingView(rootView: AdvancedSearchContentView(vm: vm))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 640), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        settle()
        func table(in view: NSView) -> NSTableView? {
            (view as? NSTableView) ?? view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        return (window, try XCTUnwrap(table(in: host)))
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }

    /// Удалили находку — её строки в списке больше нет, а не только счётчик стал меньше.
    func test_удалённоеУходитИзСписка() throws {
        for name in ["а.txt", "б.txt"] { try write(name, "одно и то же") }
        try write("в.txt", "другое")
        let vm = model()
        _ = find(vm)
        let files = try window(vm)
        XCTAssertEqual(files.table.numberOfRows, 3)
        vm.removeFromResults([folder.appendingPathComponent("в.txt").path])
        settle()
        XCTAssertEqual(files.table.numberOfRows, 2)

        vm.tab = .duplicates
        _ = find(vm)
        settle()
        XCTAssertEqual(files.table.numberOfRows, 3, "заголовок группы и две копии")
        vm.removeFromResults([folder.appendingPathComponent("б.txt").path])
        settle()
        XCTAssertEqual(files.table.numberOfRows, 0, "одна копия — уже не дубликат")
    }

    /// Находки «Файлов» под вкладкой «Дубликаты» выглядели дубликатами, и «Удалить» была готова их
    /// удалить. Ответ виден и доступен только на своей вкладке, а вернёшься — он на месте.
    func test_находкиТолькоНаСвоейВкладке() throws {
        for name in ["а.txt", "б.txt"] { try write(name, "разное: " + name) }
        let vm = model()
        _ = find(vm)
        let chosen = folder.appendingPathComponent("б.txt").path
        vm.selectedResults = [chosen]
        var deleted: [String] = []
        vm.onDeleteFiles = { deleted = $0 }
        let shown = try window(vm)
        XCTAssertEqual(shown.table.selectedRowIndexes.count, 1)

        vm.tab = .duplicates
        settle()
        XCTAssertEqual(shown.table.numberOfRows, 0)
        vm.perform(.delete)
        XCTAssertEqual(deleted, [], "удалять то, чего не видно, нельзя")

        vm.tab = .files
        settle()
        XCTAssertEqual(shown.table.numberOfRows, 2)
        XCTAssertEqual(shown.table.selectedRowIndexes.count, 1, "выбор тоже на месте")
        vm.perform(.delete)
        XCTAssertEqual(deleted, [chosen])
    }

    /// «Одинаковые имена» нужны, чтобы решить, какой файл лишний, а размер был пуст.
    func test_одинаковыеИмена_размерПоказан() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("ещё"), withIntermediateDirectories: true)
        try write("имя.txt", "раз")
        try write("ещё/имя.txt", "совсем другое")
        let vm = model()
        vm.tab = .duplicates
        vm.duplicateMode = .byName
        _ = find(vm)
        let table = try window(vm).table
        let column = table.column(withIdentifier: SearchResultColumn.size.identifier)
        func texts(in view: NSView) -> [String] {
            ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { texts(in: $0) }
        }
        let sizes = (0..<table.numberOfRows).compactMap { table.view(atColumn: column, row: $0, makeIfNecessary: true) }
            .flatMap { texts(in: $0) }
        for bytes in [6, 25] { XCTAssertTrue(sizes.contains(ByteText.file(Int64(bytes))), "\(bytes): \(sizes)") }

        // Файл дописали и поискали снова — размер новый, а не запомненный.
        try write("имя.txt", "раз, два, три")
        _ = find(vm)
        settle()
        let after = (0..<table.numberOfRows).compactMap { table.view(atColumn: column, row: $0, makeIfNecessary: true) }
            .flatMap { texts(in: $0) }
        XCTAssertTrue(after.contains(ByteText.file(22)), "\(after)")
    }

    /// Находка в картинке приходит с размером и датой, как все: без них порядок «по размеру» врал.
    func test_находкаВКартинке_сРазмеромИДатой() throws {
        try write("скан.png", "12345")
        let path = folder.appendingPathComponent("скан.png").path
        let hit = SearchHit.inPicture(path: path, line: 3, text: "срок аренды")
        XCTAssertEqual(hit.size, 5)
        XCTAssertNotNil(hit.dateModified)
        XCTAssertEqual(hit.lineNumber, 3)
    }

    /// Файл того же размера, который не открылся, мог быть копией: об этом сказано.
    func test_дубликаты_закрытыйФайлНазван() throws {
        for name in ["а.txt", "б.txt", "закрытый.txt"] { try write(name, "одно и то же") }
        let closed = folder.appendingPathComponent("закрытый.txt").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        let vm = model()
        vm.tab = .duplicates
        _ = find(vm)
        XCTAssertEqual(vm.resultCount, 2)
        XCTAssertEqual(vm.unchecked.map { ($0 as NSString).lastPathComponent }, ["закрытый.txt"])
    }

    /// Окно в обеих темах — в FCXL_LOOK_DIR, посмотреть глазами. Язык программа выбирает один раз
    /// за запуск, поэтому английский — отдельным запуском одной этой проверки: FCXL_LOOK_LANG=en.
    func test_снимок() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let dir = environment["FCXL_LOOK_DIR"] else { return }
        let language = environment["FCXL_LOOK_LANG"] ?? "ru"
        let filters = "fcxl.search.filtersExpanded"
        let defaults = UserDefaults.standard
        let before = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        func assume(filtersOpen: Bool) {
            defaults.setVolatileDomain(before.merging([AppLanguage.defaultsKey: language, filters: filtersOpen]) { $1 },
                                       forName: UserDefaults.argumentDomain)
        }
        for (name, setup) in [("файлы", { (vm: AdvancedSearchViewModel) in vm.pattern = "*.docx; отчёт"; vm.contentQuery = "срок аренды" }),
                              ("пусто", { _ in }),
                              ("быстро", { $0.fromIndex = true; $0.contentQuery = "срок аренды" }),
                              ("фильтры", { $0.contentQuery = "срок аренды"; $0.readPictures = true; $0.fileType = .dirsOnly }),
                              ("дубликаты", { $0.tab = .duplicates })] as [(String, (AdvancedSearchViewModel) -> Void)] {
            assume(filtersOpen: name == "фильтры")
            for (theme, appearance) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
                let vm = model()
                vm.rootPath = "/Users/me/Documents"
                setup(vm)
                let host = NSHostingView(rootView: AdvancedSearchContentView(vm: vm).background(Color(nsColor: .windowBackgroundColor)))
                host.appearance = NSAppearance(named: appearance)
                host.frame = NSRect(x: 0, y: 0, width: 700, height: 640)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = host.appearance
                window.contentView = host
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: dir + "/поиск-\(language)-\(name)-\(theme).png"))
            }
        }
    }
}

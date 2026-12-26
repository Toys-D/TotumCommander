import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Чего поиск и сравнение не увидели — о том они говорят, а не молчат; и поиск с сервера.

private func ownFolder(_ name: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("fcxl-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func setMode(_ mode: Int, _ url: URL) throws {
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
}

@MainActor
final class SearchUncheckedTests: XCTestCase {

    /// Папка с файлом и закрытая папка рядом.
    private func tree() throws -> (root: URL, closed: URL) {
        let root = try ownFolder("unchecked")
        let closed = root.appendingPathComponent("закрытая")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data("договор\n".utf8).write(to: root.appendingPathComponent("видимый.txt"))
        try Data("договор\n".utf8).write(to: closed.appendingPathComponent("нет.txt"))
        try setMode(0, closed)
        return (root, closed)
    }

    private func remove(_ tree: (root: URL, closed: URL)) {
        try? setMode(0o755, tree.closed)
        try? FileManager.default.removeItem(at: tree.root)
    }

    private func model(_ root: URL, _ mode: SearchMode) -> AdvancedSearchViewModel {
        let vm = AdvancedSearchViewModel()
        vm.sortDefaults = nil
        vm.placesDefaults = UserDefaults(suiteName: "search-unchecked-\(UUID().uuidString)")!
        vm.rootPath = root.path
        vm.searchMode = mode
        return vm
    }

    private func wait(_ vm: AdvancedSearchViewModel) {
        let limit = Date().addingTimeInterval(10)
        while vm.isSearching, Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(vm.isSearching, "поиск закончился")
    }

    func test_мост_называетЗакрытуюПапку_воВсехРежимах() throws {
        let tree = try tree()
        defer { remove(tree) }
        let service = CoreBridgeService()
        let hits = try service.advancedSearch(rootPath: tree.root.path, pattern: "*.txt", useRegex: false)
        XCTAssertEqual(hits.map(\.name), ["видимый.txt"])
        XCTAssertEqual(service.uncheckedPaths.map { ($0 as NSString).lastPathComponent }, ["закрытая"])

        let byText = CoreBridgeService()
        _ = try byText.searchContent(rootPath: tree.root.path, pattern: "договор", useRegex: false)
        XCTAssertEqual(byText.uncheckedPaths.count, 1)

        let duplicates = CoreBridgeService()
        _ = try duplicates.findDuplicates(rootPath: tree.root.path)
        XCTAssertEqual(duplicates.uncheckedPaths.count, 1)
    }

    func test_окно_говоритЧтоНеПроверено_иЗабываетСНовымПоиском() throws {
        let tree = try tree()
        defer { remove(tree) }
        let vm = model(tree.root, .byName)
        vm.search()
        wait(vm)
        XCTAssertEqual(vm.results.count, 2, "файл и сама закрытая папка: её имя видно")
        XCTAssertEqual(vm.unchecked.map { ($0 as NSString).lastPathComponent }, ["закрытая"])

        try setMode(0o755, tree.closed)
        vm.search()
        XCTAssertTrue(vm.unchecked.isEmpty, "прежнее — уже не про этот поиск")
        wait(vm)
        XCTAssertTrue(vm.unchecked.isEmpty)
        XCTAssertEqual(vm.results.count, 3)
    }

    func test_закрытаяПапкаВПолеГде_этоОшибка_аНеПустойОтвет() throws {
        let tree = try tree()
        defer { remove(tree) }
        for mode in [SearchMode.byName, .byContent, .duplicates] {
            let vm = model(tree.closed, mode)
            vm.contentQuery = "договор"
            vm.search()
            wait(vm)
            XCTAssertEqual(vm.errorMessage, L("search.error.noAccess"), "\(mode)")
        }
    }

    /// Слово, которое искали по имени, не должно решать, в каких файлах искать текст.
    func test_поСодержимому_послеПоискаПоИмени_находитВЛюбыхФайлах() throws {
        let tree = try tree()
        defer { remove(tree) }
        let vm = model(tree.root, .byName)
        vm.pattern = "договор"
        vm.search()
        wait(vm)
        XCTAssertTrue(vm.results.isEmpty, "файла с таким именем нет")

        vm.searchMode = .byContent
        vm.contentQuery = "договор"
        vm.search()
        wait(vm)
        XCTAssertEqual(vm.results.map(\.name), ["видимый.txt"])
    }

    /// Остановленный поиск досчитывает и отвечает позже нового — список уже не его.
    func test_ответОстановленногоПоиска_неПопадаетВСписокНового() throws {
        let slow = try ownFolder("slow"), quick = try ownFolder("quick")
        defer {
            try? FileManager.default.removeItem(at: slow)
            try? FileManager.default.removeItem(at: quick)
        }
        for index in 0..<4000 {
            try Data().write(to: slow.appendingPathComponent("старый\(index).txt"))
        }
        try Data().write(to: quick.appendingPathComponent("новый.txt"))

        let vm = model(slow, .byName)
        vm.pattern = "*.txt"
        vm.search()
        vm.cancelSearch()
        vm.rootPath = quick.path
        vm.search()
        wait(vm)
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(vm.results.map(\.name), ["новый.txt"])
    }

    func test_списокНепроверенного_вПодсказке_неБесконечный() {
        XCTAssertNil(SearchUncheckedNote.text([]))
        XCTAssertEqual(SearchUncheckedNote.text(["/а", "/б"]), String(format: L("search.unchecked"), 2))
        let many = (1...50).map { "/папка\($0)" }
        let tip = SearchUncheckedNote.tip(many)
        XCTAssertTrue(tip.contains("/папка1\n"))
        XCTAssertFalse(tip.contains("/папка50"))
        XCTAssertTrue(tip.contains(String(format: L("search.unchecked.more"),
                                          50 - SearchUncheckedNote.shownInTip)))
    }
}

// MARK: - Сравнение папок

final class CompareUnreadTests: XCTestCase {

    func test_закрытаяПапка_неДелаетОстальноеТолькоСправа() throws {
        let base = try ownFolder("compare")
        let left = base.appendingPathComponent("л"), right = base.appendingPathComponent("п")
        for side in [left, right] {
            for index in 1...5 {
                let folder = side.appendingPathComponent("п\(index)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("одно".utf8).write(to: folder.appendingPathComponent("ф.txt"))
            }
        }
        let closed = left.appendingPathComponent("п2")
        try setMode(0, closed)
        defer {
            try? setMode(0o755, closed)
            try? FileManager.default.removeItem(at: base)
        }

        let answer = try XCTUnwrap(CompareScan.run(left: left.path, right: right.path, byContent: false))
        XCTAssertEqual(answer.entries.count, 8, "четыре папки и четыре файла")
        XCTAssertTrue(answer.entries.allSatisfy { $0.status == .same })
        XCTAssertEqual(answer.unread, ["п2"])

        try setMode(0, left)
        XCTAssertNil(CompareScan.run(left: left.path, right: right.path, byContent: false),
                     "одна из двух не открылась — сравнивать нечего")
        try setMode(0o755, left)
    }
}

// MARK: - Поиск с сервера

@MainActor
final class SearchFromServerTests: XCTestCase {

    private final class EmptyServer: RemoteFileSystemProtocol, @unchecked Sendable {
        var isConnected = true
        let protocolDisplayName = "ПУСТО"
        func connect() async throws { isConnected = true }
        func disconnect() {}
        func listDirectory(at path: String) async throws -> [FileItem] { [] }
        func createDirectory(at path: String, name: String) async throws {}
        func deleteItem(at path: String, isDirectory: Bool) async throws {}
        func rename(at path: String, to newName: String) async throws {}
        func moveItem(from sourcePath: String, to destinationPath: String) async throws {}
        func download(remotePath: String, to localPath: String,
                      progress: @escaping (Int64, Int64) -> Bool) async throws {}
        func upload(localPath: String, to remotePath: String,
                    progress: @escaping (Int64, Int64) -> Bool) async throws {}
    }

    private func settle(_ seconds: TimeInterval = 0.4) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func panelModel(_ path: String) -> PanelViewModel {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: path,
                                pathDefaultsKey: "panel.path.srv.\(id)",
                                viewModeDefaultsKey: "panel.mode.srv.\(id)",
                                showHiddenFiles: false)
        addTeardownBlock { [weak vm] in MainActor.assumeIsolated { vm?.stopWatching() } }
        return vm
    }

    private func session() -> RemoteSession {
        RemoteSession(connection: RemoteConnection(proto: .rclone, host: "х"), fileSystem: EmptyServer())
    }

    func test_местнаяПапкаПанели() throws {
        let folder = try ownFolder("local")
        defer { try? FileManager.default.removeItem(at: folder) }
        let vm = panelModel(folder.path)
        XCTAssertEqual(vm.localFolder, folder.path)

        vm.insideArchive = true
        vm.archivePath = "/Users/me/Загрузки/архив.zip"
        vm.currentPath = "/Users/me/Загрузки/архив.zip::/внутри"
        XCTAssertEqual(vm.localFolder, "/Users/me/Загрузки", "внутри архива — папка, где он лежит")
        vm.insideArchive = false
        vm.archivePath = nil

        for place in [TrashService.trashRoot, DropStackStore.stackRoot, NetworkBrowserService.networkRoot] {
            vm.currentPath = place
            XCTAssertNil(vm.localFolder, place)
        }
        vm.enterRemote(session: session())
        XCTAssertNil(vm.localFolder, "у сервера местной папки нет")
    }

    /// «Перейти» с вкладки сервера: путь этого Mac уходил серверу, и открывалась его папка (или
    /// ошибка). Теперь файл показывает местная вкладка, а вкладка сервера остаётся жить.
    func test_находкаСВкладкиСервера_открываетсяВМестнойВкладке() throws {
        let folder = try ownFolder("goto")
        let key = "srv.\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: folder)
            UserDefaults.standard.removeObject(forKey: "panelTabs_\(key)")
            UserDefaults.standard.removeObject(forKey: "panelTabs_\(key)_activeTabID")
        }
        let inside = folder.appendingPathComponent("внутри")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inside.appendingPathComponent("находка.txt"))

        let vm = panelModel(folder.path)
        let tabs = PanelTabsViewModel(panelKey: key, initialPath: folder.path)
        let vc = PanelViewController(viewModel: vm, tabsVM: tabs, side: .left)
        vc.loadViewIfNeeded()
        settle()
        let server = session()
        tabs.newRemoteTab(title: "сервер", connectionID: server.connection.id)
        vm.enterRemote(session: server)
        settle()
        XCTAssertTrue(vm.insideRemote)

        vc.stepAsideFromServer(for: inside.path)
        vm.loadDirectory(at: inside.path,
                         preferredCursorPath: inside.appendingPathComponent("находка.txt").path)
        // Папку, а не отмеренное время: на занятом Mac она читается дольше.
        let limit = Date().addingTimeInterval(10)
        while vm.cursorItem?.name != "находка.txt", Date() < limit { settle(0.05) }
        XCTAssertFalse(vm.insideRemote)
        XCTAssertEqual((vm.currentPath as NSString).lastPathComponent, "внутри")
        XCTAssertEqual(vm.cursorItem?.name, "находка.txt")
        XCTAssertEqual(tabs.tabs.filter(\.isRemote).count, 1, "вкладка сервера на месте")
        XCTAssertFalse(tabs.activeTab.isRemote)
    }

    func test_сМестнойВкладки_вкладкаТаЖе() throws {
        let folder = try ownFolder("stay")
        defer { try? FileManager.default.removeItem(at: folder) }
        let vm = panelModel(folder.path)
        let key = "srv.\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removeObject(forKey: "panelTabs_\(key)")
            UserDefaults.standard.removeObject(forKey: "panelTabs_\(key)_activeTabID")
        }
        let tabs = PanelTabsViewModel(panelKey: key, initialPath: folder.path)
        let vc = PanelViewController(viewModel: vm, tabsVM: tabs, side: .left)
        vc.loadViewIfNeeded()
        let before = tabs.activeTab.id
        vc.stepAsideFromServer(for: "/")
        XCTAssertEqual(tabs.activeTab.id, before)
        XCTAssertEqual(tabs.tabs.count, 1)
    }
}

// MARK: - Как это выглядит

@MainActor
final class SearchUncheckedLookTests: XCTestCase {

    private func model() -> AdvancedSearchViewModel {
        let vm = AdvancedSearchViewModel()
        vm.sortDefaults = nil
        vm.placesDefaults = UserDefaults(suiteName: "search-look-\(UUID().uuidString)")!
        vm.rootPath = "/Users/me/Documents"
        return vm
    }

    func test_окноПоиска_сЗаметками() throws {
        let key = "fcxl.search.filtersExpanded"
        let before = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        let vm = model()
        vm.panelIsOnServer = true
        vm.fileType = .dirsOnly
        vm.minSizeValue = "1"
        vm.unchecked = ["/Users/me/Documents/Закрытая", "/Users/me/Documents/Архив 2019"]
        try snapshot(AdvancedSearchContentView(vm: vm), NSSize(width: 760, height: 760), "поиск-заметки")
    }

    func test_окноСравнения_сЗаметкой() throws {
        let base = try ownFolder("look")
        let left = base.appendingPathComponent("Слева"), right = base.appendingPathComponent("Справа")
        for side in [left, right] {
            for name in ["Договоры", "Фото", "Черновики"] {
                let folder = side.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(side.path.utf8).write(to: folder.appendingPathComponent("файл.txt"))
            }
        }
        let closed = left.appendingPathComponent("Фото")
        try setMode(0, closed)
        defer {
            try? setMode(0o755, closed)
            try? FileManager.default.removeItem(at: base)
        }
        try snapshot(DirectoryCompareDialogView(session: FCXLDialogSession<DirectorySyncPlan>(),
                                                leftRoot: left.path, rightRoot: right.path),
                     NSSize(width: 900, height: 620), "сравнение-заметка", wait: 1.5)
    }

    /// Снимки обеих тем — глазами; без FCXL_LOOK_DIR не пишутся.
    private func snapshot<V: View>(_ view: V, _ size: NSSize, _ name: String,
                                   wait: TimeInterval = 0.4) throws {
        guard let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] else { return }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host
        for (label, look) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            window.appearance = NSAppearance(named: look)
            window.backgroundColor = .windowBackgroundColor
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(label).png"))
        }
        window.close()
    }
}

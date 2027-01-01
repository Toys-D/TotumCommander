import AppKit
import XCTest
@testable import TotumComXLApp

/// «Ветвь» (⌃B) и находки в панели: в каждом виде видно, из какой подпапки файл, — иначе два
/// «отчёт.txt» из разных папок не различить. И само имя подпапка не вытесняет.
@MainActor
final class BranchFolderInViewsTests: XCTestCase {

    private var folder = ""

    override func setUp() async throws {
        try await super.setUp()
        folder = NSTemporaryDirectory() + "branchfolder-\(UUID().uuidString)"
        for sub in ["договоры/2026", "письма"] {
            try FileManager.default.createDirectory(atPath: folder + "/" + sub, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: folder + "/" + sub + "/отчёт.txt", contents: Data("x".utf8))
        }
        FileManager.default.createFile(atPath: folder + "/верхний.txt", contents: Data("x".utf8))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(atPath: folder)
        try await super.tearDown()
    }

    func test_подпапкаФайла() {
        func item(_ branchPath: String?) -> FileItem {
            var item = FileItem(path: "/a/отчёт.txt", name: "отчёт.txt", fileExtension: "txt", size: 1,
                                isDirectory: false, isHidden: false, isSymlink: false, permissions: "",
                                dateModified: Date())
            item.branchPath = branchPath
            return item
        }
        XCTAssertEqual(item("договоры/2026/отчёт.txt").branchFolder, "договоры/2026")
        XCTAssertEqual(item("~/Письма/отчёт.txt").branchFolder, "~/Письма")
        XCTAssertNil(item("отчёт.txt").branchFolder, "лежит в самой папке — показывать нечего")
        XCTAssertNil(item(nil).branchFolder, "обычный список")
    }

    func test_краткийВид_ветвь() throws { try check(.brief, found: false) }
    func test_краткийВид_находки() throws { try check(.brief, found: true) }
    func test_значки_ветвь() throws { try check(.thumbnails, found: false) }
    func test_значки_находки() throws { try check(.thumbnails, found: true) }

    // MARK: - Подробный вид

    func test_подробныйВид_ветвь() throws { try checkDetailed(found: false) }
    func test_подробныйВид_находки() throws { try checkDetailed(found: true) }

    /// Узкая колонка: укорачивается подпапка, имя остаётся целым — и когда ячейка построена, и
    /// когда по ней прошёл курсор (строка тогда перекрашивается в другом месте).
    private func checkDetailed(found: Bool) throws {
        try withPanel(.detailed) { vm, vc in
            open(vm, found: found)
            let table = try XCTUnwrap(first(NSTableView.self, in: vc.view))
            // Не «три строки»: в обычной папке их тоже три, и ждать было бы нечего.
            let expected: Set = ["верхний.txt", "договоры/2026/отчёт.txt", "письма/отчёт.txt"]
            wait { Set(self.shown(in: table)) == expected }
            XCTAssertEqual(Set(shown(in: table)), expected,
                           "в широкой колонке путь виден целиком")

            try narrow(table, vm)
            wait { self.shown(in: table).contains { $0.hasPrefix("…") } }
            XCTAssertEqual(shown(in: table).filter { $0.hasPrefix("…") && $0.hasSuffix("/отчёт.txt") }.count, 1,
                           "«договоры/2026/» укоротилась с начала: \(shown(in: table))")
            for row in 0..<vm.items.count {
                vm.setCursor(index: row)
                wait(0.2)
                XCTAssertTrue(shown(in: table).allSatisfy { $0.hasSuffix(".txt") }, "курсор на строке \(row): \(shown(in: table))")
            }
            try snapshot(vc.view, "подпапка-подробный-\(found ? "находки" : "ветвь")")

            // В обычной папке укорачивать с начала нечего — ячейки те же, их переиспользует таблица.
            vm.exitBranchView()
            wait { !self.fields(in: table).contains { $0.stringValue.contains("отчёт") } }
            XCTAssertTrue(fields(in: table).allSatisfy { $0.folderLength == 0 })
        }
    }

    /// Двойной щелчок по границе колонки — «по содержимому»: содержимое здесь путь, а не имя.
    func test_подробныйВид_ширинаПоСодержимому() throws {
        try withPanel(.detailed) { vm, vc in
            open(vm, found: false)
            let table = try XCTUnwrap(first(NSTableView.self, in: vc.view))
            // Не «три строки»: в обычной папке их тоже три, и ширина мерилась бы по ней.
            let expected: Set = ["верхний.txt", "договоры/2026/отчёт.txt", "письма/отчёт.txt"]
            wait { Set(self.shown(in: table)) == expected }
            try narrow(table, vm)
            vc.handleAutoFitColumn(.name)
            wait { Set(self.shown(in: table)).contains("договоры/2026/отчёт.txt") }
            XCTAssertEqual(Set(shown(in: table)), expected)
        }
    }

    /// Колонка имени — самая узкая, какую даёт программа.
    // MARK: - Курсор

    /// Возврат в программу перечитывает ветвь, а щелчок, которым вернулись, ставит курсор, пока
    /// обход ещё идёт. Обход не вправе отбросить курсор туда, где он стоял до щелчка: следующая
    /// клавиша досталась бы другому файлу.
    func test_перечитываниеВетви_неОтбрасываетКурсор() throws {
        try withPanel(.detailed) { vm, _ in
            vm.toggleBranchView()
            wait { vm.items.count == 4 && !vm.isBranchScanning }
            XCTAssertEqual(vm.cursorIndex, 0)

            vm.rebuildBranchView(resetCursor: false)
            let clicked = try XCTUnwrap(vm.items.firstIndex { $0.path.hasSuffix("письма/отчёт.txt") })
            vm.setCursor(index: clicked)
            wait { !vm.isBranchScanning }
            XCTAssertEqual(vm.cursorItem?.path, vm.items[clicked].path)
            XCTAssertTrue(vm.cursorItem?.path.hasSuffix("письма/отчёт.txt") == true, "курсор: \(vm.cursorItem?.name ?? "нет")")
        }
    }

    private func narrow(_ table: NSTableView, _ vm: PanelViewModel) throws {
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("name")))
        vm.userColumnWidths["name"] = column.minWidth
        column.width = column.minWidth
        table.layoutSubtreeIfNeeded()
    }

    private func fields(in table: NSTableView) -> [MarqueeTextField] {
        let column = table.column(withIdentifier: .init("name"))
        return (0..<table.numberOfRows).compactMap { row in
            (table.view(atColumn: column, row: row, makeIfNecessary: false) as? NameCellView)?.label
        }.filter { !$0.stringValue.isEmpty && $0.stringValue != ".." }
    }

    /// Имена так, как они нарисованы, — с «…», если не влезли.
    private func shown(in table: NSTableView) -> [String] {
        fields(in: table).map {
            MarqueeTextField.truncatedToFit($0.attributedStringValue, width: $0.bounds.width,
                                            folderLength: $0.folderLength).string
        }
    }

    // MARK: - Панель

    private func open(_ vm: PanelViewModel, found: Bool) {
        if found {
            vm.showFoundFiles(["/договоры/2026/отчёт.txt", "/письма/отчёт.txt", "/верхний.txt"].map { folder + $0 }, root: folder)
        } else {
            vm.toggleBranchView()
        }
    }

    private func check(_ mode: ViewMode, found: Bool) throws {
        try withPanel(mode) { vm, vc in
            XCTAssertFalse(names(in: vc.view).contains { $0.contains("письма/") }, "обычная папка — имена как есть")
            open(vm, found: found)
            let expected = mode == .brief ? ["верхний", "договоры/2026/отчёт", "письма/отчёт"]
                                          : ["верхний.txt", "отчёт.txt\nдоговоры/2026", "отчёт.txt\nписьма"]
            wait { Set(self.names(in: vc.view)).isSuperset(of: expected) }
            XCTAssertEqual(Set(names(in: vc.view)).subtracting([".."]), Set(expected))
            try snapshot(vc.view, "подпапка-\(mode.rawValue)-\(found ? "находки" : "ветвь")")

            // Вернулись в обычную папку — подпапок в именах нет.
            vm.exitBranchView()
            wait { !self.names(in: vc.view).contains { $0.contains("отчёт") } }
            XCTAssertFalse(names(in: vc.view).contains { $0.contains("отчёт") })
        }
    }

    private func withPanel(_ mode: ViewMode, _ body: (PanelViewModel, PanelViewController) throws -> Void) throws {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                                pathDefaultsKey: "panel.path.branchfolder.\(id)",
                                viewModeDefaultsKey: "panel.mode.branchfolder.\(id)", showHiddenFiles: false)
        vm.viewMode = mode
        let tabs = PanelTabsViewModel(panelKey: "tabs.branchfolder.\(id)", initialPath: folder)
        let vc = PanelViewController(viewModel: vm, tabsVM: tabs, side: .left)
        vc.loadViewIfNeeded()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 360),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = vc.view
        defer {
            vm.stopWatching(); window.contentView = nil; window.close()
            for key in ["panel.path.branchfolder.\(id)", "panel.mode.branchfolder.\(id)", "tabs.branchfolder.\(id)"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        vm.loadFileSystemDirectory(at: folder, resetCursor: true)
        wait { vm.items.count == 4 }
        try body(vm, vc)
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(_ done: () -> Bool) {
        let limit = Date().addingTimeInterval(4)
        while Date() < limit, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    /// Имена в клетках списка — только в нём: на полосе пути и вкладке свои надписи.
    private func names(in view: NSView) -> [String] {
        guard let list = first(NSCollectionView.self, in: view) else { return [] }
        return list.visibleItems().flatMap { labels(in: $0.view) }.filter { !$0.isEmpty && !$0.hasPrefix(".t") }
    }

    private func labels(in view: NSView) -> [String] {
        if view.isHidden { return [] }
        if let label = view as? MarqueeTextField { return [label.stringValue] }
        if let label = view as? NSTextField { return [label.stringValue] }
        return view.subviews.flatMap(labels)
    }

    private func first<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let hit = view as? T { return hit }
        for sub in view.subviews { if let hit = first(type, in: sub) { return hit } }
        return nil
    }

    /// Снимки обеих тем — глазами; без FCXL_LOOK_DIR не пишутся.
    private func snapshot(_ view: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] else { return }
        for (label, look) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            view.window?.appearance = NSAppearance(named: look)
            view.window?.backgroundColor = .windowBackgroundColor
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(label).png"))
        }
    }
}

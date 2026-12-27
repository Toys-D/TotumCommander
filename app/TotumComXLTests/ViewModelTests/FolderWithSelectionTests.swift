import AppKit
import SwiftUI
import XCTest

@testable import TotumComXLApp

/// F7 и «Создать папку» при выделенных файлах: они переезжают в новую папку.
@MainActor
final class FolderWithSelectionTests: XCTestCase {

    private var folder = ""
    private let ops = FileOperationsService(bridgeService: CoreBridgeService())

    override func setUp() async throws {
        try await super.setUp()
        folder = (NSTemporaryDirectory() as NSString).appendingPathComponent("mkdir-sel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: folder + "/альбом", withIntermediateDirectories: true)
        for name in ["а.txt", "б.txt", "в.txt"] { try Data(name.utf8).write(to: URL(fileURLWithPath: folder + "/" + name)) }
        UndoJournal.shared.reset()
    }

    override func tearDown() async throws {
        UndoJournal.shared.reset()
        try? FileManager.default.removeItem(atPath: folder)
        try await super.tearDown()
    }

    private func item(_ name: String, isDirectory: Bool = false) -> FileItem {
        FileItem(path: folder + "/" + name, name: name, fileExtension: (name as NSString).pathExtension, size: 1,
                 isDirectory: isDirectory, isHidden: false, isSymlink: false, permissions: "", dateModified: Date())
    }

    private func panel() -> PanelViewModel {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                                pathDefaultsKey: "mkdirsel.path.\(id)", viewModeDefaultsKey: "mkdirsel.mode.\(id)",
                                showHiddenFiles: false)
        addTeardownBlock { [weak vm] in MainActor.assumeIsolated { vm?.stopWatching() } }
        vm.loadFileSystemDirectory(at: folder, resetCursor: true)
        let limit = Date().addingTimeInterval(4)
        while Date() < limit, vm.items.count < 5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(Set(vm.items.map(\.name)), ["..", "альбом", "а.txt", "б.txt", "в.txt"])
        return vm
    }

    private func names(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
    }

    // MARK: - Что переезжает

    /// Курсор на файле — ещё не выделение: обычная F7 никого не трогает.
    func test_безВыделения_никогоНеПредлагаем() {
        let vm = panel()
        vm.setCursor(index: 2)
        XCTAssertNotNil(vm.cursorItem)
        XCTAssertEqual(FolderWithSelection.marked(in: vm).map(\.name), [])
    }

    func test_предлагаемВыделенные() {
        let vm = panel()
        vm.setCursor(index: 4)
        vm.selectedPaths = [folder + "/альбом", folder + "/б.txt", folder + "/.."]
        XCTAssertEqual(Set(FolderWithSelection.marked(in: vm).map(\.name)), ["альбом", "б.txt"], "без «..» и без курсора")
    }

    /// Архив, корзина, полка, обзор сети — не папки, где можно собрать файлы.
    func test_гдеНельзя() {
        let places: [(String, (PanelViewModel) -> Void)] = [
            ("архив", { $0.state.insideArchive = true }), ("корзина", { $0.state.insideTrash = true }),
            ("полка", { $0.state.insideStack = true }), ("обзор сети", { $0.state.insideNetworkBrowser = true })]
        for (name, enter) in places {
            let vm = panel()
            vm.selectedPaths = [folder + "/б.txt"]
            XCTAssertTrue(FolderWithSelection.isAllowed(in: vm))
            enter(vm)
            XCTAssertFalse(FolderWithSelection.isAllowed(in: vm), name)
            XCTAssertEqual(FolderWithSelection.marked(in: vm).count, 0, name)
        }
    }

    /// Имя-дорога «альбом/2026» при выделенном «альбоме»: сам в себя он не переезжает, остальные — да.
    func test_папкаНаПутиОстаётся() {
        let target = FolderWithSelection.path(ofNew: " альбом/2026/ ", in: folder)
        XCTAssertEqual(target, folder + "/альбом/2026")
        let all = [item("альбом", isDirectory: true), item("альбом 2", isDirectory: true), item("а.txt")]
        XCTAssertEqual(FolderWithSelection.movable(all, into: target).map(\.name), ["альбом 2", "а.txt"])
        XCTAssertEqual(FolderWithSelection.path(ofNew: "новая", in: "/"), "/новая")
    }

    /// Вся дорога: создали, перенесли; ⌘Z возвращает файлы, второе ⌘Z убирает папку.
    func test_переездИОтмена() async throws {
        let moving = [item("а.txt"), item("альбом", isDirectory: true)]
        try ops.createDirectory(at: folder, name: "новая")
        let target = FolderWithSelection.path(ofNew: "новая", in: folder)
        guard target == folder + "/новая" else { return XCTFail("не туда: «\(target)»") }
        try await ops.moveItems(FolderWithSelection.movable(moving, into: target), to: target)
        XCTAssertEqual(names(folder), ["б.txt", "в.txt", "новая"].sorted())
        XCTAssertEqual(names(target), ["а.txt", "альбом"].sorted())

        try await UndoJournal.shared.undo { try await self.ops.performUndo(of: $0) }
        XCTAssertEqual(names(folder), ["а.txt", "альбом", "б.txt", "в.txt", "новая"].sorted(), "файлы вернулись")
        try await UndoJournal.shared.undo { try await self.ops.performUndo(of: $0) }
        XCTAssertEqual(names(folder), ["а.txt", "альбом", "б.txt", "в.txt"].sorted(), "папки нет")
    }

    // MARK: - Вопрос

    func test_вопрос() throws {
        XCTAssertNil(FolderWithSelection.question(for: []))
        XCTAssertEqual(FolderWithSelection.question(for: [item("а.txt")]), L("mkdir.moveOne", "а.txt"))
        XCTAssertEqual(FolderWithSelection.question(for: [item("а.txt"), item("б.txt")]), L("mkdir.moveMany", 2))

        let plain = DialogService.newFolderConfig(moving: [])
        XCTAssertNil(plain.checkboxTitle, "без выделения окно прежнее")
        let config = DialogService.newFolderConfig(moving: [item("а.txt"), item("б.txt")])
        XCTAssertEqual(config.checkboxTitle, L("mkdir.moveMany", 2))
        XCTAssertTrue(config.checkboxInitial, "переключатель сразу включён")
        XCTAssertFalse(FCXLMessageConfig(title: "", buttons: []).checkboxInitial, "у остальных окон — как было")
    }

    /// Окно в обеих темах — в FCXL_LOOK_DIR, посмотреть глазами.
    func test_снимок() throws {
        guard let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] else { return }
        let config = DialogService.newFolderConfig(moving: [item("а.txt"), item("б.txt"), item("в.txt")])
        let layout = FCXLMessageDialog.layout(for: config)
        XCTAssertFalse(layout.messageScrolls)
        for (name, appearance) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            let view = VStack(spacing: 0) {
                FCXLMessageBody(config: config, checkboxOn: .constant(config.checkboxInitial),
                                text: .constant("Отчёты за декабрь"), isMeasuring: true)
                Spacer(minLength: 0)
                FCXLDialogMultiButtonBar(buttons: config.buttons.map {
                    FCXLDialogBarButton(title: $0.title, role: $0.kind == .primary ? .primary : .normal) {} })
            }
            .frame(width: config.width, height: layout.windowHeight)
            .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: appearance)
            host.frame = NSRect(x: 0, y: 0, width: config.width, height: layout.windowHeight)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: dir + "/папка-с-выделенным-\(name).png"))
        }
    }

    // MARK: - Меню файла

    func test_пунктВМенюФайла() throws {
        let vm = panel()
        let tabs = PanelTabsViewModel(panelKey: "mkdirsel.tabs.\(UUID().uuidString)", initialPath: folder)
        let vc = PanelViewController(viewModel: vm, tabsVM: tabs, side: .left)
        vc.loadViewIfNeeded()
        func ids(_ item: FileItem) -> [String] {
            let menu = NSMenu()
            vc.makeFileContextMenu(for: item, into: menu, nestedOpenWith: false)
            return menu.items.compactMap { $0.identifier?.rawValue }
        }
        let file = ids(item("а.txt"))
        let at = try XCTUnwrap(file.firstIndex(of: "context.mkdirSelection"), "\(file)")
        XCTAssertEqual(file[at - 1], "context.multiRename")
        XCTAssertTrue(ids(item("альбом", isDirectory: true)).contains("context.mkdirSelection"))
        XCTAssertFalse(ids(item("..", isDirectory: true)).contains("context.mkdirSelection"))
        vm.state.insideStack = true
        XCTAssertFalse(ids(item("а.txt")).contains("context.mkdirSelection"), "на полке")
    }
}

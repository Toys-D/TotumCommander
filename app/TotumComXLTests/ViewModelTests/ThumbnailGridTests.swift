import AppKit
import SwiftUI
import XCTest

@testable import TotumComXLApp

/// Сетка вида «Значки»: сколько клеток в ряд и на высоту.
final class ThumbnailGridTests: XCTestCase {

    /// «Авто» в обе стороны — как было всегда: квадрат по ползунку размера.
    func test_автоКвадратПоРазмеру() {
        let grid = ThumbnailGrid(columns: 0, rows: 0, size: 100, gap: 4)
        XCTAssertFalse(grid.isCounted)
        XCTAssertEqual(grid.cell(visible: NSSize(width: 700, height: 500)), NSSize(width: 100, height: 100))
        XCTAssertEqual(grid.previewSide(cell: NSSize(width: 100, height: 100)), 64, "картинка — прежние 64 из 100")
        XCTAssertEqual(grid.previewSide(cell: NSSize(width: 130, height: 130)), 83)
    }

    /// Имя в две строки, как в Finder: когда высоту не задают строки, клетка не ниже картинки
    /// с местом под две строки имени.
    func test_автоКлеткаВышеПодДвеСтрокиИмени() {
        let auto = ThumbnailGrid(columns: 0, rows: 0, size: 100, gap: 4, nameRoom: 60)
        XCTAssertEqual(auto.cell(visible: NSSize(width: 700, height: 500)), NSSize(width: 100, height: 124))
        let columns = ThumbnailGrid(columns: 4, rows: 0, size: 100, gap: 4, nameRoom: 60)
        XCTAssertEqual(columns.cell(visible: NSSize(width: 408, height: 600)), NSSize(width: 97, height: 122))
        // Места и так хватает — клетка квадратная.
        XCTAssertEqual(ThumbnailGrid(columns: 0, rows: 0, size: 300, gap: 4, nameRoom: 60)
            .cell(visible: NSSize(width: 700, height: 500)), NSSize(width: 300, height: 300))
        // Высоту задали строки — она и остаётся.
        let rows = ThumbnailGrid(columns: 0, rows: 3, size: 100, gap: 4, nameRoom: 60)
        XCTAssertEqual(rows.cell(visible: NSSize(width: 700, height: 600)), NSSize(width: 100, height: 194))
    }

    /// Четыре столбца — клетки делят ширину между собой; высота та же, что ширина.
    func test_столбцыДелятШирину() {
        let grid = ThumbnailGrid(columns: 4, rows: 0, size: 100, gap: 4)
        // 408 − 8 по краям = 400; 400 − 3 промежутка по 4 = 388; по 97 на клетку.
        let cell = grid.cell(visible: NSSize(width: 408, height: 600))
        XCTAssertEqual(cell, NSSize(width: 97, height: 97))
        XCTAssertEqual(grid.columnsPerRow(visibleWidth: 408, cellWidth: cell.width), 4)
    }

    /// Строки делят высоту видимой части; ширина — по ползунку, раз столбцы «Авто».
    func test_строкиДелятВысоту() {
        let grid = ThumbnailGrid(columns: 0, rows: 3, size: 100, gap: 4)
        // 600 − 8 = 592; 592 − 2 промежутка = 584; по 194.
        XCTAssertEqual(grid.cell(visible: NSSize(width: 700, height: 600)), NSSize(width: 100, height: 194))
    }

    /// Шире промежуток — клетки уже, но их столько же.
    func test_промежутокУчтён() {
        let grid = ThumbnailGrid(columns: 3, rows: 2, size: 100, gap: 20)
        // 400 − 8 = 392; 392 − 40 = 352; по 117. 300 − 8 = 292; 292 − 20 = 272; по 136.
        let cell = grid.cell(visible: NSSize(width: 400, height: 300))
        XCTAssertEqual(cell, NSSize(width: 117, height: 136))
        XCTAssertEqual(grid.columnsPerRow(visibleWidth: 400, cellWidth: cell.width), 3)
    }

    /// В узкой панели клетка не мельче 48 точек — столбцов тогда сколько влезет.
    func test_неМельчеНаименьшей() {
        let grid = ThumbnailGrid(columns: 12, rows: 12, size: 100, gap: 4)
        let cell = grid.cell(visible: NSSize(width: 300, height: 200))
        XCTAssertEqual(cell, NSSize(width: 48, height: 48))
        XCTAssertEqual(grid.columnsPerRow(visibleWidth: 300, cellWidth: cell.width), 5)
    }

    /// Пока список не разложен (размер ещё нулевой) — клетка по ползунку.
    func test_доРазметкиПоРазмеру() {
        let grid = ThumbnailGrid(columns: 4, rows: 3, size: 120, gap: 4)
        XCTAssertEqual(grid.cell(visible: .zero), NSSize(width: 120, height: 120))
    }

    /// Картинка по меньшей стороне клетки и шагом в 4 точки: тянут окно — эскизы не
    /// пересоздаются на каждой точке.
    func test_картинкаПоМеньшейСтороне() {
        let grid = ThumbnailGrid(columns: 4, rows: 0, size: 100, gap: 4)
        XCTAssertEqual(grid.previewSide(cell: NSSize(width: 97, height: 97)), 60)
        XCTAssertEqual(grid.previewSide(cell: NSSize(width: 98, height: 99)), 60)
        XCTAssertEqual(grid.previewSide(cell: NSSize(width: 200, height: 120)), 76)
    }

    /// Число из настроек — в пределах 1…12, остальное — «Авто».
    func test_числоИзНастроек() {
        XCTAssertEqual(ThumbnailGrid.count(from: 0), 0)
        XCTAssertEqual(ThumbnailGrid.count(from: 5), 5)
        XCTAssertEqual(ThumbnailGrid.count(from: 40), 12)
        XCTAssertEqual(ThumbnailGrid.count(from: -3), 0)
    }
}

/// Та же сетка в настоящем списке: клетки и число столбцов.
@MainActor
final class ThumbnailGridInViewTests: XCTestCase {

    func test_столбцыИСтрокиВСписке() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("fcxl-grid-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for i in 1...12 { try Data().write(to: root.appendingPathComponent(String(format: "f_%02d.txt", i))) }
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: root.path,
                                pathDefaultsKey: "grid.\(UUID().uuidString)",
                                viewModeDefaultsKey: "gridm.\(UUID().uuidString)", showHiddenFiles: false)
        vm.loadFileSystemDirectory(at: root.path, resetCursor: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        var columns: Int?
        let view = FileListThumbnailsView(
            viewModel: vm, isActive: true, cellSize: 100, cellGap: 4, previewSize: 64,
            columns: 3, rows: 2,
            useQuickLookPreviews: false, folderIconStyle: .macos, folderIconTintColor: nil,
            fileIconLook: FileIconLook(style: .macos, backgrounds: []),
            upIconScale: 1.0, upIconWeight: PanelAppearanceSettings.defaultUpIconWeight,
            upIconSymbol: PanelAppearanceSettings.defaultUpIconSymbol,
            folderNameColor: .labelColor, fileNameColor: .labelColor, colorGeneration: 0,
            cursorNameColor: .systemBlue, cursorBackgroundColor: nil,
            cursorBeauty: false, cursorBlur: 0, cursorCorner: 8,
            renamingPath: nil, renameText: "", onRenameTextChanged: { _ in },
            onCommitRename: { _ in }, onCancelRename: {},
            onColumnsPerRowChanged: { columns = $0 },
            onItemPrimaryClick: { _, _ in }, onItemDoubleClick: { _ in }, onItemRightClick: { _, _ in },
            menuForItem: { _ in NSMenu() }, backgroundMenu: { NSMenu() }, onBackgroundPrimaryClick: {},
            onBeginDrag: { _ in NSItemProvider() }, onDropPaths: { _, _, _ in },
            onDropArchiveEntries: { _, _ in }, keyHandler: { _ in false })
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let list = try XCTUnwrap(find(in: host), "список значков на месте")
        let visible = try XCTUnwrap(list.enclosingScrollView).contentView.bounds.size
        let expected = ThumbnailGrid(columns: 3, rows: 2, size: 100, gap: 4).cell(visible: visible)
        let frames = (0..<min(6, vm.items.count)).compactMap {
            list.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))?.frame
        }
        XCTAssertEqual(frames.first?.size, expected, "клетка по сетке")
        XCTAssertEqual(Set(frames.map { $0.minY }).count, 2, "шесть клеток — две строки по три")
        XCTAssertEqual(columns, 3, "стрелки вверх-вниз ходят через три")
        XCTAssertGreaterThan(expected.height, expected.width, "две строки на 420 точек — клетки выше, чем шире")
    }

    private func find(in view: NSView) -> ThumbnailsCollectionView? {
        if let list = view as? ThumbnailsCollectionView { return list }
        for sub in view.subviews { if let found = find(in: sub) { return found } }
        return nil
    }
}

/// Раздел «Эскизы» в настройках вида списка — в обеих темах. Только смотрит.
@MainActor
final class ThumbnailGridSettingsLookTests: XCTestCase {

    func test_разделВОбеихТемах() throws {
        let folder = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] ?? NSTemporaryDirectory()
        for (theme, name) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            let host = NSHostingView(rootView: SettingsListView()
                .frame(width: 560, height: 1500)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.appearance = try XCTUnwrap(NSAppearance(named: name))
            host.frame.size = NSSize(width: 560, height: 1500)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder + "/сетка-эскизов-\(theme).png"))
        }
    }
}

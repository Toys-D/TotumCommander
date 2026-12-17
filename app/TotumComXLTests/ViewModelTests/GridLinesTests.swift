import AppKit
import XCTest
@testable import TotumComXLApp

/// Линии сетки в подробном и кратком режимах: где стоят, какого цвета, и что они
/// действительно рисуются в таблице — по пикселям.
@MainActor
final class GridLinesTests: XCTestCase {

    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "fcxl.gridlines.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private let columns = [(id: "icon", rect: NSRect(x: 0, y: 0, width: 40, height: 10)),
                           (id: "name", rect: NSRect(x: 40, y: 0, width: 260, height: 10)),
                           (id: "size", rect: NSRect(x: 300, y: 0, width: 100, height: 10)),
                           (id: "modified", rect: NSRect(x: 400, y: 0, width: 200, height: 10))]
    private let rows = [NSRect(x: 0, y: 0, width: 600, height: 24),
                        NSRect(x: 0, y: 24, width: 600, height: 24)]
    private let bounds = NSRect(x: 0, y: 0, width: 600, height: 200)

    // MARK: - Подробный режим: где стоят

    /// Вертикальные — по правой кромке каждого столбца, кроме последнего и кроме значка:
    /// значок и имя читаются одним столбцом, линия между папкой и её именем резала глаз.
    func test_вертикальныеКромеПоследнейИЗначка() {
        let lines = GridLines.table(columns: columns, rows: rows, bounds: bounds,
                                    style: .init(vertical: true, horizontal: false))
        XCTAssertEqual(lines.map(\.minX), [299.5, 399.5])
        XCTAssertEqual(lines.map(\.height), [200, 200], "во всю высоту")
        XCTAssertTrue(GridLines.table(columns: [columns[0]], rows: rows, bounds: bounds,
                                      style: .init(vertical: true)).isEmpty, "один столбец — линий нет")
        XCTAssertTrue(GridLines.table(columns: Array(columns[0...1]), rows: rows, bounds: bounds,
                                      style: .init(vertical: true)).isEmpty, "значок и имя — без линии")
    }

    /// Горизонтальные — под каждой строкой во всю ширину, включая последнюю.
    func test_горизонтальныеПодКаждойСтрокой() {
        let lines = GridLines.table(columns: columns, rows: rows, bounds: bounds,
                                    style: .init(vertical: false, horizontal: true))
        XCTAssertEqual(lines.map(\.minY), [23.5, 47.5])
        XCTAssertEqual(lines.map(\.width), [600, 600])
        XCTAssertTrue(GridLines.table(columns: columns, rows: rows, bounds: bounds, style: .init()).isEmpty,
                      "оба выключены — ничего")
        XCTAssertEqual(GridLines.table(columns: columns, rows: rows, bounds: bounds,
                                       style: .init(vertical: true, horizontal: true)).count, 4)
    }

    // MARK: - Краткий режим

    /// Семь имён по три в колонке: три колонки (3, 3, 1). Горизонтальные — под каждым
    /// именем в ширину его колонки; вертикальные — между колонками, на полную колонку.
    func test_краткийРежим() {
        let horizontal = GridLines.brief(itemCount: 7, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                         style: .init(horizontal: true))
        XCTAssertEqual(horizontal.count, 7)
        XCTAssertEqual(horizontal[0], NSRect(x: 0, y: 19.5, width: 200, height: 1))
        XCTAssertEqual(horizontal[3], NSRect(x: 200, y: 19.5, width: 200, height: 1), "четвёртое имя — верх второй колонки")
        XCTAssertEqual(horizontal[6], NSRect(x: 400, y: 19.5, width: 200, height: 1), "седьмое — одно в третьей")

        let vertical = GridLines.brief(itemCount: 7, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                       style: .init(vertical: true))
        XCTAssertEqual(vertical, [NSRect(x: 199.5, y: 0, width: 1, height: 60),
                                  NSRect(x: 399.5, y: 0, width: 1, height: 60)])

        // С промежутком вертикальная стоит посередине промежутка.
        XCTAssertEqual(GridLines.brief(itemCount: 7, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                       columnGap: 10, style: .init(vertical: true)).first,
                       NSRect(x: 204.5, y: 0, width: 1, height: 60))

        XCTAssertTrue(GridLines.brief(itemCount: 2, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                      style: .init(vertical: true)).isEmpty, "одна колонка — вертикальных нет")
        XCTAssertTrue(GridLines.brief(itemCount: 0, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                      style: .init(vertical: true, horizontal: true)).isEmpty, "пусто — ничего")
    }

    /// Промежуток между столбцами линию не рвёт: строка тянется через него к соседней
    /// колонке, по половине промежутка с каждой стороны — встык. Где у соседа справа строки
    /// нет (последняя колонка неполная), линия кончается у своей колонки. Сам промежуток —
    /// любой, какой выставлен в настройках.
    func test_краткийРежим_линииСквозьПромежуток() {
        for gap: CGFloat in [10, 24] {
            let lines = GridLines.brief(itemCount: 7, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                        columnGap: gap, style: .init(horizontal: true))
            let pitch = 200 + gap
            XCTAssertEqual(lines[0], NSRect(x: 0, y: 19.5, width: 200 + gap / 2, height: 1),
                           "первая колонка: слева не тянется, справа — до середины промежутка")
            XCTAssertEqual(lines[3], NSRect(x: pitch - gap / 2, y: 19.5, width: 200 + gap, height: 1),
                           "средняя колонка с соседом справа — в обе стороны")
            XCTAssertEqual(lines[0].maxX, lines[3].minX, "встык, без разрыва (промежуток \(gap))")
            XCTAssertEqual(lines[3].maxX, lines[6].minX, "встык и со следующей колонкой")
            XCTAssertEqual(lines[4], NSRect(x: pitch - gap / 2, y: 39.5, width: 200 + gap / 2, height: 1),
                           "справа строки нет — дальше своей колонки не идёт")
            XCTAssertEqual(lines[6], NSRect(x: 2 * pitch - gap / 2, y: 19.5, width: 200 + gap / 2, height: 1),
                           "последняя колонка: за правый край не тянется")
        }
    }

    /// Жалоба: в выдвижной панели линии с разрывами. Последняя колонка неполная, и там, где у
    /// неё строки нет, горизонтальная кончалась у своей колонки — в полпромежутке от
    /// вертикальной. С вертикальной линией горизонтальная доходит до неё; без вертикальной
    /// тянуться не к чему, и она по-прежнему кончается у своей колонки.
    func test_краткийРежим_линияДоходитДоВертикальной() {
        for gap: CGFloat in [10, 42] {
            let pitch = 200 + gap
            // Колонки 3, 3, 1: у строк 1 и 2 средней колонки соседа справа нет.
            let both = GridLines.brief(itemCount: 7, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                       columnGap: gap, style: .init(vertical: true, horizontal: true))
            let vertical = both[8]                       // между средней и последней колонкой
            XCTAssertEqual(vertical.midX, 2 * pitch - gap / 2)
            XCTAssertEqual(both[4].maxX, vertical.midX, "встык с вертикальной (промежуток \(gap))")
            XCTAssertEqual(both[5].maxX, vertical.midX)
            XCTAssertEqual(both[4].minX, pitch - gap / 2, "слева — как было")
            XCTAssertEqual(both[6].maxX, 2 * pitch + 200, "последняя колонка: за правый край не тянется")

            let horizontalOnly = GridLines.brief(itemCount: 7, rowsPerColumn: 3, itemWidth: 200, itemHeight: 20,
                                                 columnGap: gap, style: .init(horizontal: true))
            XCTAssertEqual(horizontalOnly[4].maxX, pitch + 200, "вертикальной нет — у своей колонки")
        }
    }

    // MARK: - Какого цвета

    /// Прозрачность — с ползунка, а не из кода цвета; без выбранного цвета — свой на тему.
    func test_цветИПрозрачность() throws {
        let red = try XCTUnwrap(PanelAppearanceSettings.gridLineColor(hex: "#FF0000", opacity: 0.3, dark: true))
        XCTAssertEqual(red.alphaComponent, 0.3, accuracy: 0.001)
        XCTAssertEqual(red.usingColorSpace(.sRGB)?.redComponent ?? 0, 1, accuracy: 0.01)

        let onDark = try XCTUnwrap(PanelAppearanceSettings.gridLineColor(hex: "", opacity: 0.5, dark: true))
        XCTAssertGreaterThan(onDark.usingColorSpace(.sRGB)?.brightnessComponent ?? 0, 0.9, "на тёмной — белая")
        let onLight = try XCTUnwrap(PanelAppearanceSettings.gridLineColor(hex: "", opacity: 0.5, dark: false))
        XCTAssertLessThan(onLight.usingColorSpace(.sRGB)?.brightnessComponent ?? 1, 0.1, "на светлой — чёрная")
    }

    func test_прозрачностьИВыключатели() {
        XCTAssertEqual(PanelAppearanceSettings.resolvedGridLinesOpacity(defaults),
                       PanelAppearanceSettings.defaultGridLinesOpacity, accuracy: 0.001)
        defaults.set(7.0, forKey: PanelAppearanceSettings.gridLinesOpacityKey)
        XCTAssertEqual(PanelAppearanceSettings.resolvedGridLinesOpacity(defaults), 1, "не больше единицы")
        XCTAssertFalse(PanelAppearanceSettings.resolvedGridStyle(defaults).isOn)
        defaults.set(true, forKey: PanelAppearanceSettings.gridLinesHorizontalKey)
        XCTAssertEqual(PanelAppearanceSettings.resolvedGridStyle(defaults),
                       GridLines.Style(vertical: false, horizontal: true))
    }

    // MARK: - В таблице

    private final class Rows: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        func numberOfRows(in tableView: NSTableView) -> Int { 4 }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FileListRowView() }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { NSView() }
    }

    private func rendered(lineColor: NSColor?, style: GridLines.Style) throws
        -> (rep: NSBitmapImageRep, boundary: CGFloat, row0: NSRect, scale: CGFloat) {
        let frame = NSRect(x: 0, y: 0, width: 500, height: 24 * 4 + 40)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let table = PanelNSTableView(frame: frame)
        table.headerView = nil
        table.rowHeight = 24
        table.intercellSpacing = .zero
        table.backgroundColor = .black
        let first = NSTableColumn(identifier: .init("name")); first.width = 300
        let second = NSTableColumn(identifier: .init("size")); second.width = 200
        table.addTableColumn(first); table.addTableColumn(second)
        let rows = Rows(); table.dataSource = rows; table.delegate = rows
        window.contentView = table
        table.reloadData(); table.layoutSubtreeIfNeeded()
        table.gridLineColor = lineColor
        table.gridStyle = style
        let rep = try XCTUnwrap(table.bitmapImageRepForCachingDisplay(in: table.bounds))
        table.cacheDisplay(in: table.bounds, to: rep)
        withExtendedLifetime(rows) {}
        return (rep, table.rect(ofColumn: 0).maxX, table.rect(ofRow: 0), CGFloat(rep.pixelsWide) / frame.width)
    }

    private func red(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat, scale: CGFloat) -> CGFloat {
        rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.deviceRGB)?.redComponent ?? -1
    }

    /// Вертикальная стоит на границе столбцов и нигде больше; выключена — нет и там.
    func test_вертикальнаяРисуетсяНаГраницеСтолбцов() throws {
        let on = try rendered(lineColor: .red, style: .init(vertical: true))
        let y = on.row0.midY
        XCTAssertGreaterThan(red(on.rep, x: on.boundary - 0.5, y: y, scale: on.scale), 0.9, "на границе — линия")
        XCTAssertLessThan(red(on.rep, x: on.boundary - 6, y: y, scale: on.scale), 0.05, "в столбце — нет")
        XCTAssertLessThan(red(on.rep, x: 499, y: y, scale: on.scale), 0.05, "за последним столбцом линии нет")

        let half = try rendered(lineColor: NSColor.red.withAlphaComponent(0.5), style: .init(vertical: true))
        XCTAssertEqual(red(half.rep, x: half.boundary - 0.5, y: y, scale: half.scale), 0.5, accuracy: 0.1,
                       "прозрачность видна на чёрном")

        let off = try rendered(lineColor: nil, style: .init(vertical: true))
        XCTAssertLessThan(red(off.rep, x: off.boundary - 0.5, y: y, scale: off.scale), 0.05)
    }

    /// Горизонтальная — под строкой, во всю ширину; в середине строки и ниже последней — нет.
    func test_горизонтальнаяРисуетсяПодСтрокой() throws {
        let on = try rendered(lineColor: .red, style: .init(horizontal: true))
        let under = on.row0.maxY - 0.5
        XCTAssertGreaterThan(red(on.rep, x: 100, y: under, scale: on.scale), 0.9, "под первой строкой")
        XCTAssertGreaterThan(red(on.rep, x: 450, y: under, scale: on.scale), 0.9, "и во втором столбце")
        XCTAssertLessThan(red(on.rep, x: 100, y: on.row0.midY, scale: on.scale), 0.05, "в середине строки — нет")
        let belowLast = on.row0.maxY * 4 + 20
        XCTAssertLessThan(red(on.rep, x: 100, y: belowLast, scale: on.scale), 0.05, "ниже последней строки — нет")
        XCTAssertLessThan(red(on.rep, x: on.boundary - 0.5, y: on.row0.midY, scale: on.scale), 0.05,
                          "вертикальной без её выключателя нет")
    }

    // MARK: - Краткий режим по пикселям

    private final class BriefItems: NSObject, NSCollectionViewDataSource {
        let count: Int
        init(_ count: Int) { self.count = count }
        func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { count }
        func collectionView(_ collectionView: NSCollectionView,
                            itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = NSCollectionViewItem()
            item.view = NSView()
            return item
        }
    }

    /// Настоящий список краткого режима: линия под строкой проходит и сквозь промежуток между
    /// столбцами, при любом промежутке; у неполной последней колонки — нет. Картинка — в
    /// FCXL_LOOK_DIR.
    func test_краткийРежим_линияСквозьПромежутокНаЭкране() throws {
        for gap: CGFloat in [16, 40] {
            let itemWidth: CGFloat = 200, itemHeight: CGFloat = 24, rows = 4
            let frame = NSRect(x: 0, y: 0, width: 3 * itemWidth + 2 * gap, height: CGFloat(rows) * itemHeight)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            let layout = BriefFlowLayout()
            layout.itemSize = NSSize(width: itemWidth, height: itemHeight)
            layout.columnGap = gap
            let list = BriefCollectionView(frame: frame)
            list.collectionViewLayout = layout
            list.backgroundColors = [.clear]           // как в панели: список прозрачный
            let items = BriefItems(10)                    // колонки 4, 4, 2
            list.dataSource = items
            window.contentView = list
            list.reloadData(); list.layoutSubtreeIfNeeded()
            list.alternateRowHeight = itemHeight
            list.alternateRowCount = rows
            list.gridItemWidth = itemWidth
            list.gridColumnGap = gap
            list.gridLineColor = .red
            list.gridStyle = .init(horizontal: true)

            let rep = try XCTUnwrap(list.bitmapImageRepForCachingDisplay(in: list.bounds))
            list.cacheDisplay(in: list.bounds, to: rep)
            withExtendedLifetime(items) {}
            let scale = CGFloat(rep.pixelsWide) / frame.width
            if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir + "/brief-grid-gap-\(Int(gap)).png"))
            }
            // Перевёрнутые координаты списка: строка 0 сверху, её нижняя кромка — y = itemHeight.
            let under = itemHeight - 0.5
            for x in [itemWidth + 1, itemWidth + gap / 2, itemWidth + gap - 1] {
                XCTAssertGreaterThan(red(rep, x: x, y: under, scale: scale), 0.9,
                                     "промежуток \(gap), x \(x): линия не рвётся между первой и второй колонкой")
            }
            XCTAssertGreaterThan(red(rep, x: 2 * itemWidth + gap + gap / 2, y: under, scale: scale), 0.9,
                                 "и между второй и третьей")
            let row3 = 3 * itemHeight + itemHeight - 0.5
            XCTAssertLessThan(red(rep, x: 2 * itemWidth + gap + gap / 2 + 2, y: row3, scale: scale), 0.05,
                              "в третьей колонке четвёртой строки нет — в правую половину промежутка линия не идёт")
            XCTAssertLessThan(red(rep, x: itemWidth + gap / 2, y: itemHeight / 2, scale: scale), 0.05,
                              "посреди строки в промежутке — пусто")

            // С вертикальными: под четвёртой строкой второй колонки линия доходит до вертикальной
            // (соседа справа у неё нет), а за вертикальную не переходит.
            list.gridStyle = .init(vertical: true, horizontal: true)
            let both = try XCTUnwrap(list.bitmapImageRepForCachingDisplay(in: list.bounds))
            list.cacheDisplay(in: list.bounds, to: both)
            let edge = 2 * itemWidth + gap                 // правый край второй колонки
            XCTAssertGreaterThan(red(both, x: edge + gap / 4, y: row3, scale: scale), 0.9,
                                 "промежуток \(gap): разрыв между линией и вертикальной")
            XCTAssertLessThan(red(both, x: edge + gap / 2 + 2, y: row3, scale: scale), 0.05,
                              "за вертикальной строки нет — и линии нет")
        }
    }
}

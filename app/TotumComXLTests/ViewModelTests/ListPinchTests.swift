import AppKit
import XCTest
@testable import TotumComXLApp

/// Щипок двумя пальцами меняет то же, что ползунки настроек: в значках — клетку, в подробном и
/// кратком видах — шрифт и значки списка.
final class ListPinchTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "ListPinchTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var size: Double { defaults.double(forKey: PanelAppearanceSettings.thumbnailSizeKey) }
    private var columns: Int { defaults.integer(forKey: ThumbnailGrid.columnsKey) }
    private var rows: Int { defaults.integer(forKey: ThumbnailGrid.rowsKey) }

    /// Щипок целиком: начало, шаги, конец.
    private func pinch(_ steps: [CGFloat], on pinch: inout ListPinch) {
        pinch.feed(magnification: 0, phase: .began, defaults: defaults)
        for step in steps { pinch.feed(magnification: step, phase: .changed, defaults: defaults) }
        pinch.feed(magnification: 0, phase: .ended, defaults: defaults)
    }

    func test_развестиПальцы_клеткаКрупнее() {
        defaults.set(100.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([0.2, 0.3], on: &gesture)
        XCTAssertEqual(size, 150)
    }

    func test_свестиПальцы_клеткаМельче() {
        defaults.set(150.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([-0.2, -0.2], on: &gesture)
        XCTAssertEqual(size, 90)
    }

    func test_размерБезНастройки_отПрежнегоПоУмолчанию() {
        var gesture = ListPinch(kind: .thumbnails)
        pinch([0.5], on: &gesture)
        XCTAssertEqual(size, PanelAppearanceSettings.defaultThumbnailSize * 1.5)
    }

    func test_размерШагомВДесять_какУПолзунка() {
        defaults.set(100.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([0.13], on: &gesture)
        XCTAssertEqual(size, 110)
    }

    func test_размерНеВыходитЗаПределыПолзунка() {
        defaults.set(200.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([2], on: &gesture)
        XCTAssertEqual(size, PanelAppearanceSettings.maximumThumbnailSize)
        pinch([-0.95], on: &gesture)
        XCTAssertEqual(size, PanelAppearanceSettings.minimumThumbnailSize)
    }

    func test_столбцыЗаданыЧислом_щипокМеняетЧислоСтолбцов() {
        defaults.set(100.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        defaults.set(6, forKey: ThumbnailGrid.columnsKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([1], on: &gesture)
        XCTAssertEqual(columns, 3, "вдвое крупнее — вдвое меньше столбцов")
        XCTAssertEqual(size, 100, "ползунок размера при заданных столбцах не работает — щипок его не трогает")
        pinch([-0.5], on: &gesture)
        XCTAssertEqual(columns, 6)
    }

    func test_строкиЗаданыЧислом_меняютсяВместе() {
        defaults.set(4, forKey: ThumbnailGrid.columnsKey)
        defaults.set(4, forKey: ThumbnailGrid.rowsKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([1], on: &gesture)
        XCTAssertEqual(columns, 2)
        XCTAssertEqual(rows, 2)
    }

    func test_строкиАвто_остаютсяАвто() {
        defaults.set(4, forKey: ThumbnailGrid.columnsKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([1], on: &gesture)
        XCTAssertEqual(rows, 0)
        XCTAssertNil(defaults.object(forKey: ThumbnailGrid.rowsKey), "лишнего не записывает")
    }

    func test_числоНеВыходитЗаОдинИДвенадцать() {
        defaults.set(2, forKey: ThumbnailGrid.columnsKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([3], on: &gesture)
        XCTAssertEqual(columns, 1)
        pinch([-0.95], on: &gesture)
        XCTAssertEqual(columns, ThumbnailGrid.countRange.upperBound)
    }

    func test_новыйЩипокСчитаетсяОтНовогоРазмера() {
        defaults.set(100.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([0.5], on: &gesture)
        pinch([0.5], on: &gesture)
        XCTAssertEqual(size, 230)
    }

    func test_безНачала_щипокВсёРавноРаботает() {
        defaults.set(100.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        var gesture = ListPinch(kind: .thumbnails)
        gesture.feed(magnification: 0.2, phase: [], defaults: defaults)
        XCTAssertEqual(size, 120)
    }

    // MARK: - Подробный и краткий виды

    private var font: Double { defaults.double(forKey: PanelAppearanceSettings.listFontSizeKey) }
    private var iconScale: Double { defaults.double(forKey: PanelAppearanceSettings.iconScaleKey) }

    func test_списки_развестиПальцы_шрифтИЗначкиКрупнее() {
        defaults.set(12.0, forKey: PanelAppearanceSettings.listFontSizeKey)
        defaults.set(1.0, forKey: PanelAppearanceSettings.iconScaleKey)
        var gesture = ListPinch(kind: .rows)
        pinch([0.5], on: &gesture)
        XCTAssertEqual(font, 18)
        XCTAssertEqual(iconScale, 1.5, accuracy: 0.001)
    }

    func test_списки_безНастроек_отПрежних() {
        var gesture = ListPinch(kind: .rows)
        pinch([-0.25], on: &gesture)
        XCTAssertEqual(font, PanelAppearanceSettings.defaultListFontSize * 0.75)
        XCTAssertEqual(iconScale, PanelAppearanceSettings.minimumIconScale, accuracy: 0.001)
    }

    func test_списки_вПределахПолзунков() {
        defaults.set(20.0, forKey: PanelAppearanceSettings.listFontSizeKey)
        defaults.set(2.0, forKey: PanelAppearanceSettings.iconScaleKey)
        var gesture = ListPinch(kind: .rows)
        pinch([3], on: &gesture)
        XCTAssertEqual(font, 28)
        XCTAssertEqual(iconScale, PanelAppearanceSettings.maximumIconScale, accuracy: 0.001)
        pinch([-0.95], on: &gesture)
        XCTAssertEqual(font, 8)
        XCTAssertEqual(iconScale, PanelAppearanceSettings.minimumIconScale, accuracy: 0.001)
    }

    func test_списки_клеткуЗначковНеТрогают() {
        defaults.set(100.0, forKey: PanelAppearanceSettings.thumbnailSizeKey)
        var gesture = ListPinch(kind: .rows)
        pinch([0.5], on: &gesture)
        XCTAssertEqual(size, 100)
    }

    func test_значки_шрифтНеТрогают() {
        defaults.set(12.0, forKey: PanelAppearanceSettings.listFontSizeKey)
        var gesture = ListPinch(kind: .thumbnails)
        pinch([0.5], on: &gesture)
        XCTAssertEqual(font, 12)
    }

    private var row: Double { defaults.double(forKey: PanelAppearanceSettings.listRowHeightKey) }

    func test_списки_строкаРастётВместеСоЗначками() {
        defaults.set(12.0, forKey: PanelAppearanceSettings.listFontSizeKey)
        defaults.set(1.0, forKey: PanelAppearanceSettings.iconScaleKey)
        defaults.set(26.0, forKey: PanelAppearanceSettings.listRowHeightKey)
        var gesture = ListPinch(kind: .rows)
        pinch([1], on: &gesture)
        XCTAssertEqual(row, 52, "вдвое крупнее — и строка вдвое выше")
    }

    func test_списки_значкиНеНаезжаютДругНаДруга() {
        defaults.set(12.0, forKey: PanelAppearanceSettings.listFontSizeKey)
        defaults.set(1.0, forKey: PanelAppearanceSettings.iconScaleKey)
        defaults.set(18.0, forKey: PanelAppearanceSettings.listRowHeightKey)
        var gesture = ListPinch(kind: .rows)
        pinch([1.5], on: &gesture)
        XCTAssertGreaterThanOrEqual(row, 16 * iconScale + 8, "между значками соседних строк есть зазор")
        XCTAssertGreaterThanOrEqual(row, font + 12)
    }

    func test_списки_сильноУменьшили_строкаНеСжимаетсяВНитку() {
        defaults.set(12.0, forKey: PanelAppearanceSettings.listFontSizeKey)
        defaults.set(1.0, forKey: PanelAppearanceSettings.iconScaleKey)
        defaults.set(26.0, forKey: PanelAppearanceSettings.listRowHeightKey)
        var gesture = ListPinch(kind: .rows)
        pinch([-0.75], on: &gesture)
        XCTAssertEqual(font, 8)
        XCTAssertEqual(row, 20, "строка вмещает мелкий шрифт и значок с запасом")
    }

    func test_списки_строкаВПределахПолзунка() {
        defaults.set(20.0, forKey: PanelAppearanceSettings.listFontSizeKey)
        defaults.set(2.0, forKey: PanelAppearanceSettings.iconScaleKey)
        defaults.set(40.0, forKey: PanelAppearanceSettings.listRowHeightKey)
        var gesture = ListPinch(kind: .rows)
        pinch([3], on: &gesture)
        XCTAssertEqual(row, 60)
    }

    /// Щипок: фаза 1 — начало, 4 — конец.
    private func gestureEvent(phase: Int64 = 1) -> NSEvent {
        let cg = CGEvent(source: nil)!
        cg.type = CGEventType(rawValue: 29)!
        cg.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)
        cg.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)
        return NSEvent(cgEvent: cg)!
    }

    @MainActor
    func test_щипокОтдаётсяСписку_аНеСтрокеПодПальцами() {
        let list = NSView(), row = NSView()
        XCTAssertTrue(ListPinch.hitTarget(row, list: list, event: gestureEvent()) === list)
    }

    @MainActor
    func test_щелчкиПоПрежнемуПолучаетСтрока() {
        let list = NSView(), row = NSView()
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        XCTAssertTrue(ListPinch.hitTarget(row, list: list, event: click) === row)
        XCTAssertNil(ListPinch.hitTarget(nil, list: list, event: gestureEvent()), "мимо списка — мимо")
    }

    @MainActor
    func test_послеЩипка_строкаСноваСвоя() {
        let list = NSView(), row = NSView()
        XCTAssertTrue(ListPinch.hitTarget(row, list: list, event: gestureEvent(phase: 4)) === row,
                      "щипок кончился, а ещё числится текущим событием — щелчки идут строкам")
    }
}

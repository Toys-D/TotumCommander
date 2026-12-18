import AppKit
import XCTest
@testable import TotumComXLApp

/// Где стоят картинка и имя внутри квадратной ячейки вида «Эскизы».
///
/// Курсор закрашивает всю ячейку; пока содержимое прижималось к верху, пустой остаток
/// оставался снизу — и подсветка выглядела сдвинутой вниз.
final class ThumbnailCellLayoutTests: XCTestCase {

    private let nameArea = ThumbnailCellLayout.nameHeight(font: .systemFont(ofSize: 11))

    func test_имяЗанимаетСтрокуШрифта() {
        let font = NSFont.systemFont(ofSize: 11)
        let line = (font.ascender - font.descender + font.leading).rounded(.up)
        // По умолчанию одна строка: имя в эскизах обрезается многоточием, а не переносится.
        XCTAssertEqual(ThumbnailCellLayout.nameHeight(font: font), line)
        XCTAssertEqual(ThumbnailCellLayout.nameHeight(font: font, lines: 2), line * 2)
        // Крупнее шрифт — выше место под имя.
        XCTAssertGreaterThan(ThumbnailCellLayout.nameHeight(font: .systemFont(ofSize: 16)),
                             ThumbnailCellLayout.nameHeight(font: font))
    }

    /// Две строки имени — когда под картинкой на них есть место; иначе одна.
    func test_строкИмени() {
        let font = NSFont.systemFont(ofSize: 16)
        let line = ThumbnailCellLayout.nameHeight(font: font)
        // «Авто»: клетка под картинку и место под две строки — влезают.
        let room = ThumbnailCellLayout.nameRoom(previewSize: 64, font: font)
        XCTAssertEqual(ThumbnailCellLayout.nameLines(cellHeight: 64 + room, previewSize: 64, font: font), 2)
        XCTAssertEqual(room, ThumbnailCellLayout.restGap(previewSize: 64) + line * 2
                       + ThumbnailCellLayout.minimumTopInset * 2)
        // Квадрат 100 при шрифте 16 — только одна.
        XCTAssertEqual(ThumbnailCellLayout.nameLines(cellHeight: 100, previewSize: 64, font: font), 1)
        XCTAssertEqual(ThumbnailCellLayout.nameLines(cellHeight: 0, previewSize: 64, font: font), 2,
                       "до разметки — две")
    }

    /// Плашка под именем — по самой широкой строке, по середине поля и от его верха.
    func test_плашкаИмени() throws {
        let label = NSRect(x: 4, y: 10, width: 112, height: 40)
        let pill = try XCTUnwrap(ThumbnailCellLayout.namePill(labelFrame: label, lineWidths: [60, 80],
                                                              textHeight: 36, cellWidth: 120))
        XCTAssertEqual(pill.width, 80 + ThumbnailCellLayout.namePadX * 2)
        XCTAssertEqual(pill.midX, label.midX, accuracy: 1)
        XCTAssertEqual(pill.maxY, label.maxY + ThumbnailCellLayout.namePadY, accuracy: 1)
        XCTAssertEqual(pill.height, 36 + ThumbnailCellLayout.namePadY * 2, accuracy: 1)
        // Длинная строка — плашка не шире клетки.
        let wide = try XCTUnwrap(ThumbnailCellLayout.namePill(labelFrame: label, lineWidths: [200],
                                                              textHeight: 18, cellWidth: 120))
        XCTAssertLessThanOrEqual(wide.width, 118)
        XCTAssertNil(ThumbnailCellLayout.namePill(labelFrame: label, lineWidths: [], textHeight: 18, cellWidth: 120))
    }

    /// Подложка под картинкой растёт вместе с подъёмом под курсором.
    func test_подложкаКартинки() {
        let icon = NSRect(x: 18, y: 40, width: 64, height: 64)
        let rest = ThumbnailCellLayout.iconBacking(iconFrame: icon, liftScale: 1)
        let lifted = ThumbnailCellLayout.iconBacking(iconFrame: icon, liftScale: 1.3)
        XCTAssertTrue(rest.contains(icon))
        XCTAssertEqual(rest.midX, icon.midX, accuracy: 1)
        XCTAssertEqual(lifted.width - rest.width, 64 * 0.3, accuracy: 1.5)
        // Под курсором значок вырос почти до края клетки — подложка за край не выходит.
        let cell = NSRect(x: 0, y: 0, width: 100, height: 110)
        let clamped = ThumbnailCellLayout.iconBacking(iconFrame: NSRect(x: 18, y: 40, width: 64, height: 64),
                                                      liftScale: 1.4, within: cell)
        XCTAssertTrue(cell.contains(clamped))
    }

    /// Пустое место делится пополам: сверху ровно столько же, сколько снизу.
    func test_содержимоеСтоитВСередине() {
        let cell: CGFloat = 210
        let preview: CGFloat = 134
        let inset = ThumbnailCellLayout.topInset(cellSize: cell, previewSize: preview, nameHeight: nameArea)
        let content = preview + ThumbnailCellLayout.iconToName + nameArea
        let below = cell - inset - content
        XCTAssertEqual(inset, below, accuracy: 1, "сверху и снизу — поровну")
        XCTAssertGreaterThan(inset, ThumbnailCellLayout.minimumTopInset,
                             "при 210 пустого места хватает на настоящий отступ")
    }

    /// Мелкая ячейка: содержимое выше неё самой — тогда прижимаем к верху, а не срезаем
    /// картинке шапку.
    func test_когдаСодержимоеНеВлезает_ПрижимаетсяКВерху() {
        let inset = ThumbnailCellLayout.topInset(cellSize: 60, previewSize: 38, nameHeight: nameArea)
        XCTAssertEqual(inset, ThumbnailCellLayout.minimumTopInset)
        XCTAssertEqual(ThumbnailCellLayout.topInset(cellSize: 0, previewSize: 134, nameHeight: nameArea),
                       ThumbnailCellLayout.minimumTopInset)
    }

    /// Прежнее поведение — постоянные шесть точек сверху — на крупной ячейке уводило
    /// содержимое вверх, и это то, что было видно на экране.
    func test_прежнийПостоянныйОтступБылМеньшеСерединного() {
        for cell in [stride(from: 120.0, through: 240.0, by: 10.0)].flatMap({ $0 }) {
            let preview = (CGFloat(cell) * 0.64).rounded()
            let inset = ThumbnailCellLayout.topInset(cellSize: CGFloat(cell),
                                                     previewSize: preview, nameHeight: nameArea)
            XCTAssertGreaterThanOrEqual(inset, ThumbnailCellLayout.minimumTopInset,
                                        "размер \(cell)")
        }
        XCTAssertGreaterThan(ThumbnailCellLayout.topInset(cellSize: 210, previewSize: 134,
                                                          nameHeight: nameArea),
                             ThumbnailCellLayout.minimumTopInset)
    }
}

/// Признак картинки и признак раскраски — врозь.
///
/// Они жили одной строкой, и правило «гаснущая свежесть» (перекраска раз в пятнадцать
/// секунд) выбрасывало все готовые эскизы: картинки мигали сами по себе.
final class ThumbnailAppearanceTokenTests: XCTestCase {

    private func picture(previewSize: CGFloat = 134, quickLook: Bool = true,
                         folderTint: String = "none", fileIcons: String = "macos-l-", scale: CGFloat = 1,
                         weight: CGFloat = 0, symbol: String = "arrow.up") -> String {
        ThumbnailAppearance.pictureToken(previewSize: previewSize, quickLook: quickLook,
                                        folderTint: folderTint, fileIcons: fileIcons, upIconScale: scale,
                                        upIconWeight: weight, upIconSymbol: symbol)
    }

    private func paint(generation: Int, cursorName: NSColor = .systemOrange) -> String {
        ThumbnailAppearance.paintToken(folderName: .systemYellow, fileName: .labelColor,
                                       cursorName: cursorName, cursorBackground: nil,
                                       generation: generation)
    }

    /// Главное: шаг угасания меняет раскраску и НЕ трогает признак картинки.
    func test_счётчикПерекрасок_НеВыбрасываетЭскизы() {
        XCTAssertEqual(picture(), picture(), "картинка от счётчика не зависит вовсе")
        XCTAssertNotEqual(paint(generation: 1), paint(generation: 2))
    }

    /// А то, что действительно меняет картинку, признак меняет.
    func test_признакКартинки_МеняетсяОтРазмераИПредпросмотра() {
        XCTAssertNotEqual(picture(), picture(previewSize: 96))
        XCTAssertNotEqual(picture(), picture(quickLook: false))
        XCTAssertNotEqual(picture(), picture(folderTint: "FF8800"))
        XCTAssertNotEqual(picture(), picture(fileIcons: FileIconLook(style: .totum, backgrounds: [.white]).cacheToken),
                          "другой стиль значков файлов — другие картинки")
        XCTAssertNotEqual(picture(), picture(scale: 1.4))
        XCTAssertNotEqual(picture(), picture(weight: 2))
        XCTAssertNotEqual(picture(), picture(symbol: "arrowshape.up"))
    }

    /// Цвет курсора — раскраска: эскизы при его смене остаются.
    func test_цветаИдутВРаскраску() {
        XCTAssertNotEqual(paint(generation: 1), paint(generation: 1, cursorName: .systemPink))
    }
}

/// Под курсором значок увеличивается — имя под ним опускается и на значок не наезжает.
final class ThumbnailNameBelowLiftTests: XCTestCase {

    /// Без подъёма — подложка картинки и ещё зазор: плашка имени подложки не касается.
    func test_безПодъёма_обычныйЗазор() {
        let rest = ThumbnailCellLayout.restGap(previewSize: 100)
        XCTAssertEqual(rest, ThumbnailCellLayout.iconPad(previewSize: 100) + ThumbnailCellLayout.iconToName)
        XCTAssertEqual(ThumbnailCellLayout.nameGap(previewSize: 100, liftScale: 1), rest)
        XCTAssertEqual(ThumbnailCellLayout.nameGap(previewSize: 100, liftScale: 0.8), rest,
                       "ближе обычного не подходит")
    }

    func test_поднятыйЗначок_имяОпускаетсяНаСтолькоЖе() {
        // Значок растёт от середины: вниз он вылезает на половину прибавки.
        XCTAssertEqual(ThumbnailCellLayout.nameGap(previewSize: 100, liftScale: 1.4),
                       ThumbnailCellLayout.restGap(previewSize: 100) + 20, accuracy: 0.01)
    }

    @MainActor
    func test_курсор_имяНеНаезжаетНаПоднятыйЗначок() throws {
        let keys = [PanelAppearanceSettings.cursorIconZoomEnabledKey, PanelAppearanceSettings.cursorIconZoomAmountKey]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        UserDefaults.standard.set(true, forKey: PanelAppearanceSettings.cursorIconZoomEnabledKey)
        UserDefaults.standard.set(1.5, forKey: PanelAppearanceSettings.cursorIconZoomAmountKey)

        let cell = ThumbnailItemView(frame: NSRect(x: 0, y: 0, width: 160, height: 160))
        let item = FileItem(path: "/tmp/Папка", name: "Папка", fileExtension: "", size: 0,
                            isDirectory: true, isHidden: false, isSymlink: false,
                            permissions: "drwxr-xr-x", dateModified: Date())
        cell.configure(item: item, git: nil, tags: [], image: NSImage(size: NSSize(width: 80, height: 80)),
                       previewSize: 80, iconTint: nil, folderNameColor: .labelColor,
                       fileNameColor: .labelColor, cursorNameColor: .systemBlue,
                       cursorBackgroundColor: nil, isCursor: true, cursorDistance: 0,
                       isSelected: false, isRenaming: false, renameText: "",
                       onRenameTextChanged: { _ in }, onCommitRename: {}, onCancelRename: {})
        cell.layoutSubtreeIfNeeded()
        let icon = try XCTUnwrap(Self.views(in: cell).first { $0 is LiftImageView })
        let name = try XCTUnwrap(Self.views(in: cell).first {
            ($0 as? NSTextField)?.stringValue == "Папка" && !$0.isHidden
        })
        // Низ значка с подъёмом: рамка плюс половина прибавки.
        let overhang = icon.frame.height * (1.5 - 1) / 2
        let gap = cell.isFlipped ? name.frame.minY - icon.frame.maxY : icon.frame.minY - name.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, overhang + ThumbnailCellLayout.iconToName - 0.5,
                                    "имя ниже увеличенного значка, а не на нём")
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + views(in: $0) }
    }
}

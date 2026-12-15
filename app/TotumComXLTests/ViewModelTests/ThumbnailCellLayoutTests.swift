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

    func test_безПодъёма_обычныйЗазор() {
        XCTAssertEqual(ThumbnailCellLayout.nameGap(previewSize: 100, liftScale: 1), ThumbnailCellLayout.iconToName)
        XCTAssertEqual(ThumbnailCellLayout.nameGap(previewSize: 100, liftScale: 0.8), ThumbnailCellLayout.iconToName,
                       "ближе обычного не подходит")
    }

    func test_поднятыйЗначок_имяОпускаетсяНаСтолькоЖе() {
        // Значок растёт от середины: вниз он вылезает на половину прибавки.
        XCTAssertEqual(ThumbnailCellLayout.nameGap(previewSize: 100, liftScale: 1.4),
                       ThumbnailCellLayout.iconToName + 20, accuracy: 0.01)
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

import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Цвета значков туннеля: у каждой папки и операции свой цвет сразу, любой меняется правой
/// кнопкой, флажок в настройках возвращает серые.
final class TunnelIconTintTests: XCTestCase {

    private typealias T = TunnelIconTint
    private let home = "/Users/tester"

    func test_папкиПоУмолчанию_уВсехСвойЦвет() {
        let paths = ["/Applications", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
            .map { $0.hasPrefix("/") ? $0 : home + "/" + $0 }
        let tints = paths.map { T.automatic(folder: $0, home: home) }
        XCTAssertEqual(Set(tints).count, tints.count, "соседние папки одного цвета не различить: \(tints)")
    }

    func test_операцииПоУмолчанию_уВсехСвойЦвет_удалениеКрасное() {
        let keys = ["builtin:copy", "builtin:move", "builtin:delete", "builtin:mkdir", "builtin:view", "builtin:edit"]
        let tints = keys.map { T.automatic(action: $0) }
        XCTAssertEqual(Set(tints).count, tints.count, "\(tints)")
        XCTAssertEqual(T.automatic(action: "builtin:delete"), .red)
    }

    func test_своиПапкиИКоманды_цветУстойчивИНеКрасный() {
        // Красный — знак удаления: случайной папке он не достаётся. И цвет не скачет от
        // запуска к запуску — Swift перемешивает hashValue при каждом старте.
        for path in ["/Users/tester/Проекты", "/Volumes/Диск/Фото", "/tmp/x"] {
            let first = T.automatic(folder: path, home: home)
            XCTAssertEqual(first, T.automatic(folder: path, home: home))
            XCTAssertNotEqual(first, .red, path)
        }
        XCTAssertEqual(T.automatic(action: "menu:Файл▸Упаковать"), T.automatic(action: "menu:Файл▸Упаковать"))
        XCTAssertNotEqual(T.automatic(action: "menu:Файл▸Упаковать"), .red)
        // Устойчивость — не только в одном запуске: значение прибито.
        XCTAssertEqual(T.stableIndex("Проекты", count: 10), T.stableIndex("Проекты", count: 10))
        XCTAssertNotEqual(T.stableIndex("a", count: 1000), T.stableIndex("b", count: 1000))
    }

    func test_выбранныйЦвет_главнееАвтоматического() {
        XCTAssertEqual(T.resolve(stored: "green", automatic: .blue, colored: true), .green)
        XCTAssertEqual(T.resolve(stored: nil, automatic: .blue, colored: true), .blue)
        XCTAssertNil(T.resolve(stored: T.noneValue, automatic: .blue, colored: true), "«Без цвета» — серый")
        XCTAssertEqual(T.resolve(stored: "непонятно", automatic: .blue, colored: true), .blue)
    }

    func test_цветаВыключены_всеСерые() {
        XCTAssertNil(T.resolve(stored: "green", automatic: .blue, colored: false))
        XCTAssertNil(T.resolve(stored: nil, automatic: .blue, colored: false))
    }

    func test_уКаждогоЦветаЕстьНазваниеНаОбоихЯзыках() {
        for tint in T.allCases {
            XCTAssertNotEqual(L(tint.titleKey), tint.titleKey, "нет перевода \(tint.titleKey)")
        }
        XCTAssertFalse(T.allCases.contains { $0.rawValue == T.noneValue })
    }

    // MARK: Хранение

    @MainActor
    func test_цветПапкиИОперации_сохраняется() throws {
        let name = "fcxl.tests.tunnel.tint.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = TunnelStore(defaults: defaults)
        let folder = try XCTUnwrap(store.folders.first)
        let action = try XCTUnwrap(store.actions.first)
        XCTAssertNil(folder.color)

        store.setFolderColor(path: folder.path, color: "pink")
        store.setActionColor(key: action.key, color: T.noneValue)
        let again = TunnelStore(defaults: defaults)
        XCTAssertEqual(again.folders.first?.color, "pink")
        XCTAssertEqual(again.actions.first?.color, T.noneValue)

        store.setFolderColor(path: folder.path, color: nil)
        XCTAssertNil(TunnelStore(defaults: defaults).folders.first?.color, "«Автоматически» — без записи")
    }

    func test_старыеЗаписиБезЦвета_читаются() throws {
        let folders = try JSONDecoder().decode([TunnelStore.Folder].self,
                                               from: Data(#"[{"path":"/x","icon":"folder"}]"#.utf8))
        XCTAssertEqual(folders.first?.path, "/x")
        XCTAssertNil(folders.first?.color)
        let actions = try JSONDecoder().decode([TunnelStore.Action].self,
                                               from: Data(#"[{"key":"builtin:copy","icon":"doc.on.doc"}]"#.utf8))
        XCTAssertNil(actions.first?.color)
    }

    // MARK: Вид

    func test_размерЗначка_плиткаНеВылезаетЗаТуннель() {
        let small = TunnelIconLook(size: 11, style: .tile, maxBox: 30)
        XCTAssertGreaterThan(small.boxSide, 11)
        XCTAssertLessThanOrEqual(small.boxSide, 30)
        let huge = TunnelIconLook(size: 22, style: .tile, maxBox: 28)
        XCTAssertEqual(huge.boxSide, 28, "в узком туннеле плитка сжимается до его ширины")
        XCTAssertLessThan(huge.glyphSize, huge.boxSide)
        let glyph = TunnelIconLook(size: 14, style: .glyph, maxBox: 28)
        XCTAssertEqual(glyph.glyphSize, 14)
        XCTAssertGreaterThan(TunnelIconLook(size: 16, style: .glyph, maxBox: 40).boxSide,
                             TunnelIconLook(size: 11, style: .glyph, maxBox: 40).boxSide)
    }

    func test_размер_ограниченДиапазоном() {
        XCTAssertEqual(TunnelIconLook.clampedSize(3), TunnelIconLook.sizeRange.lowerBound)
        XCTAssertEqual(TunnelIconLook.clampedSize(99), TunnelIconLook.sizeRange.upperBound)
        XCTAssertEqual(TunnelIconLook.clampedSize(TunnelIconLook.defaultSize), TunnelIconLook.defaultSize)
    }
}

/// Как выглядят цветные значки туннеля: рисунком и плиткой, в обеих темах.
@MainActor
final class TunnelIconLookTests: XCTestCase {

    private static var folder: String {
        ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] ?? NSTemporaryDirectory()
    }

    func test_значкиРисуютсяВОбоихВидахИТемах() throws {
        let items: [(String, String, TunnelIconTint?, Bool)] = [
            ("a.square.fill", "Программы", .blue, false),
            ("desktopcomputer", "Рабочий стол", .indigo, false),
            ("doc", "Документы", .orange, true),
            ("arrow.down.circle", "Загрузки", .green, false),
            ("film", "Фильмы", .purple, false),
            ("music.note", "Музыка", .pink, false),
            ("photo", "Картинки", .teal, false),
            ("network", "Сеть", .cyan, false),
            ("trash", "Удалить", .red, false),
            ("pencil", "Редакт.", nil, false),
        ]
        let app = NSApplication.shared
        let before = app.appearance
        defer { app.appearance = before }
        for (themeName, scheme) in [("светлая", ColorScheme.light), ("тёмная", ColorScheme.dark)] {
            app.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            for style in TunnelIconLook.Style.allCases {
                for width in [36.0, 150.0] {
                    let look = TunnelIconLook(size: 14, style: style, maxBox: width - 8)
                    let column = VStack(spacing: 4) {
                        ForEach(items, id: \.1) { item in
                            DividerButtonView(icon: item.0, tooltip: item.1, subtitle: width > 100 ? item.1 : nil,
                                              isActive: item.3, horizontal: width > 100,
                                              tint: item.2.map { Color(nsColor: $0.color) }, look: look) {}
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(width: width)
                    .background(scheme == .dark ? Color(white: 0.11) : Color(white: 0.95))
                    .environment(\.colorScheme, scheme)

                    let renderer = ImageRenderer(content: column)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.nsImage)
                    let data = try XCTUnwrap(image.tiffRepresentation)
                    let png = try XCTUnwrap(NSBitmapImageRep(data: data)?
                        .representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath:
                        Self.folder + "/туннель-\(style.rawValue)-\(Int(width))-\(themeName).png"))
                }
            }
        }
    }
}

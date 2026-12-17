import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Цвета значков туннеля: по умолчанию все без цвета, любой красится правой кнопкой,
/// флажок в настройках гасит и выбранные.
final class TunnelIconTintTests: XCTestCase {

    private typealias T = TunnelIconTint

    /// «Цвета по умолчанию — все без цвета»: пока человек сам не выбрал, значок серый.
    @MainActor
    func test_поУмолчанию_всеЗначкиБезЦвета() throws {
        let name = "fcxl.tests.tunnel.tint.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = TunnelStore(defaults: defaults)
        XCTAssertFalse(store.folders.isEmpty)
        XCTAssertFalse(store.actions.isEmpty)
        for folder in store.folders {
            XCTAssertNil(T.resolve(stored: folder.color, colored: true), folder.path)
        }
        for action in store.actions {
            XCTAssertNil(T.resolve(stored: action.color, colored: true), action.key)
        }
        XCTAssertNil(T.resolve(stored: store.networkColor, colored: true), "«Сеть» — тоже серая")
    }

    func test_выбранныйЦвет_показывается() {
        XCTAssertEqual(T.resolve(stored: "green", colored: true), .green)
        XCTAssertNil(T.resolve(stored: nil, colored: true))
        // Записи прежних сборок: «none» — «Без цвета», непонятное — тоже серый.
        XCTAssertNil(T.resolve(stored: "none", colored: true))
        XCTAssertNil(T.resolve(stored: "непонятно", colored: true))
    }

    func test_цветаВыключены_всеСерые() {
        XCTAssertNil(T.resolve(stored: "green", colored: false))
        XCTAssertNil(T.resolve(stored: nil, colored: false))
    }

    func test_уКаждогоЦветаЕстьНазваниеНаОбоихЯзыках() {
        for tint in T.allCases {
            XCTAssertNotEqual(L(tint.titleKey), tint.titleKey, "нет перевода \(tint.titleKey)")
        }
        XCTAssertFalse(T.allCases.contains { $0.rawValue == "none" })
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
        store.setActionColor(key: action.key, color: "teal")
        let again = TunnelStore(defaults: defaults)
        XCTAssertEqual(again.folders.first?.color, "pink")
        XCTAssertEqual(again.actions.first?.color, "teal")

        store.setFolderColor(path: folder.path, color: nil)
        XCTAssertNil(TunnelStore(defaults: defaults).folders.first?.color, "«Без цвета» — без записи")
    }

    /// У «Сети» записи в списках нет — её цвет лежит отдельно, у выдвижной панели свой.
    @MainActor
    func test_цветСети_сохраняется_уПанелиСвой() throws {
        let name = "fcxl.tests.tunnel.tint.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = TunnelStore(defaults: defaults)
        XCTAssertNil(store.networkColor)

        store.setNetworkColor("teal")
        XCTAssertEqual(TunnelStore(defaults: defaults).networkColor, "teal")
        let drawer = TunnelStore(defaults: defaults, foldersKey: "d.folders", actionsKey: "d.actions",
                                 networkColorKey: "d.network")
        XCTAssertNil(drawer.networkColor, "цвет главного окна панели не достаётся")

        store.setNetworkColor(nil)
        XCTAssertNil(TunnelStore(defaults: defaults).networkColor)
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

import XCTest
@testable import TotumComXLApp

/// «Сбросить раздел» и «Определить по умолчанию»: что относится к разделу, как он
/// возвращается к набору по умолчанию и что уходит в файл для вшивания.
@MainActor
final class SettingsDefaultsTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "fcxl.tests.settingsDefaults.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    // MARK: - Сброс

    /// Сброс убирает записи человека — отвечает набор по умолчанию; чужой раздел не задет.
    func test_сброс_возвращаетНаборПоУмолчанию_чужоеНеТрогает() {
        defaults.register(defaults: ["briefRowHeight": 39, PanelAppearanceSettings.iconScaleKey: 2.17])
        defaults.set(60, forKey: "briefRowHeight")
        defaults.set(1.0, forKey: PanelAppearanceSettings.iconScaleKey)
        defaults.set(20, forKey: "tabFontSize")

        SettingsDefaults.reset(.list, in: defaults, drawer: false)

        XCTAssertEqual(defaults.integer(forKey: "briefRowHeight"), 39)
        XCTAssertEqual(defaults.double(forKey: PanelAppearanceSettings.iconScaleKey), 2.17, accuracy: 0.001)
        XCTAssertEqual(defaults.integer(forKey: "tabFontSize"), 20, "вкладки — другой раздел")
    }

    /// Цвет по темам хранится трижды (светлая, тёмная, действующая) — уходят все три.
    func test_сброс_цветПоТемам_уходятВсеТриЗаписи() {
        let own = defaults.persistentDomain(forName: suiteName) ?? [:]
        XCTAssertTrue(own.isEmpty)
        for key in [PanelAppearanceSettings.accentColorHexKey,
                    PanelAppearanceSettings.accentColorHexLightKey,
                    PanelAppearanceSettings.accentColorHexDarkKey,
                    PanelAppearanceSettings.panelBackgroundKey(dark: true),
                    FolderIconStyle.lightKey] {
            defaults.set("#112233FF", forKey: key)
        }

        SettingsDefaults.reset(.colors, in: defaults, drawer: false)

        let left = defaults.persistentDomain(forName: suiteName) ?? [:]
        XCTAssertNil(left[PanelAppearanceSettings.accentColorHexKey])
        XCTAssertNil(left[PanelAppearanceSettings.accentColorHexLightKey])
        XCTAssertNil(left[PanelAppearanceSettings.accentColorHexDarkKey])
        XCTAssertNil(left[PanelAppearanceSettings.panelBackgroundKey(dark: true)])
        XCTAssertNotNil(left[FolderIconStyle.lightKey], "картинка папок — раздел «Папки и иконки»")

        SettingsDefaults.reset(.folders, in: defaults, drawer: false)
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?[FolderIconStyle.lightKey])
    }

    /// Язык требует перезапуска и спрашивает о нём — сброс раздела его не трогает.
    func test_сброс_языкОстаётся() {
        defaults.set("en", forKey: AppLanguage.defaultsKey)
        defaults.set(7, forKey: "fcxl.maxConcurrentTransfers")
        SettingsDefaults.reset(.general, in: defaults, drawer: false)
        XCTAssertEqual(defaults.string(forKey: AppLanguage.defaultsKey), "en")
        XCTAssertNil(defaults.object(forKey: "fcxl.maxConcurrentTransfers"))
    }

    /// Где сбрасывать нечего, кнопок нет: «О программе» и страница панели в самом Totum
    /// (там один выключатель самой программы панели).
    func test_разделыБезНастроек() {
        XCTAssertFalse(SettingsDefaults.hasDefaults(.about, drawer: false))
        XCTAssertFalse(SettingsDefaults.hasDefaults(.drawer, drawer: false))
        XCTAssertTrue(SettingsDefaults.hasDefaults(.drawer, drawer: true))
        XCTAssertFalse(SettingsDefaults.keys(for: .drawer, drawer: true).contains(DrawerSettings.enabledKey),
                       "сброс не выключает саму программу панели")
        for section in SettingsSection.allCases where section != .about && section != .drawer {
            XCTAssertTrue(SettingsDefaults.hasDefaults(section, drawer: false), "\(section)")
        }
    }

    // MARK: - Хранилища со своей памятью

    func test_туннель_возвращаетсяКНаборуПоУмолчанию() {
        let store = TunnelStore(defaults: defaults)
        store.addFolder(path: "/private/tmp")
        store.setNetworkColor(TunnelIconTint.red.rawValue)
        XCTAssertNotEqual(store.folders, TunnelStore.defaultFolders)

        store.resetToDefaults()

        XCTAssertEqual(store.folders, TunnelStore.defaultFolders)
        XCTAssertEqual(store.actions, TunnelStore.defaultActions)
        XCTAssertNil(store.networkColor)
        XCTAssertNil(defaults.object(forKey: TunnelStore.foldersKey), "запись убрана, а не переписана")
    }

    func test_контекстноеМеню_перечитываетсяПослеСброса() {
        let layout = ContextMenuLayout(defaults: defaults)
        layout.setExtra(["context.copy"])
        XCTAssertTrue(layout.isCustomised)

        SettingsDefaults.reset(.contextMenu, in: defaults, drawer: false)
        layout.reloadFromDefaults()

        XCTAssertFalse(layout.isCustomised)
        XCTAssertTrue(layout.extra.isEmpty)
    }

    func test_правилаЦветов_перечитываютсяПослеСброса() {
        let store = FileColorRulesStore(defaults: defaults)
        store.replaceAll([FileColorRule(mask: "*.one", colorHex: "#FF0000")])
        XCTAssertEqual(store.rules.count, 1)

        SettingsDefaults.reset(.fileColors, in: defaults, drawer: false)
        store.reloadFromDefaults()

        XCTAssertEqual(store.rules.map(\.mask), FileColorRulesStore.starterRules.map(\.mask))
    }

    /// Свой рисунок курсора убирается (в программе — в Корзину), и курсор берёт рисунок
    /// программы; второй раз убирать нечего.
    func test_рисунокКурсора_убирается() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fcxl-mask-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previous = CursorMaskStore.storageOverride
        CursorMaskStore.storageOverride = .init(directory: directory, defaults: defaults)
        defer {
            CursorMaskStore.storageOverride = previous
            try? FileManager.default.removeItem(at: directory)
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        XCTAssertTrue(CursorMaskStore.save(rep))
        XCTAssertTrue(CursorMaskStore.saveArtwork(rep))
        XCTAssertNotNil(CursorMaskStore.loadImage())
        let revision = CursorMaskStore.revision

        var trashed: [String] = []
        let removed = CursorMaskStore.discardOwnDrawing {
            trashed.append($0.lastPathComponent)
            try FileManager.default.removeItem(at: $0)
        }

        XCTAssertTrue(removed)
        XCTAssertEqual(trashed.sorted(), ["cursor-mask-artwork.png", "cursor-mask.png"])
        XCTAssertNil(CursorMaskStore.loadImage(), "своего рисунка больше нет")
        XCTAssertGreaterThan(CursorMaskStore.revision, revision, "запечённые курсоры устарели")
        XCTAssertFalse(CursorMaskStore.discardOwnDrawing { _ in XCTFail("убирать нечего") })
    }

    /// Перед сбросом человеку говорят, что кроме флажков уйдёт и собранное руками.
    func test_предупреждениеПередСбросом() {
        XCTAssertNotNil(SettingsDefaults.resetNoteKey(for: .colors, drawer: false))
        XCTAssertNil(SettingsDefaults.resetNoteKey(for: .colors, drawer: true),
                     "рисунок общий с Totum — панель его не трогает")
        XCTAssertNil(SettingsDefaults.resetNoteKey(for: .font, drawer: false))
        for section in SettingsSection.allCases {
            guard let key = SettingsDefaults.resetNoteKey(for: section, drawer: false) else { continue }
            XCTAssertNotEqual(L(key), key, "нет перевода: \(key)")
        }
    }

    // MARK: - Захват

    /// В файл уходит действующее значение настроек раздела; личное (пути, язык) — никогда.
    func test_захват_настройкиРаздела_безЛичного() {
        defaults.register(defaults: ["fcxl.folderSizeLoadPercent": 10])
        defaults.set(5, forKey: "fcxl.maxConcurrentTransfers")
        defaults.set(true, forKey: "showHiddenFiles")
        defaults.set("/Applications/Editor.app", forKey: FileOperationsService.externalEditorKey)
        defaults.set(20, forKey: "tabFontSize")

        let captured = SettingsDefaults.capture(.general, from: defaults, drawer: false)

        XCTAssertEqual(captured["fcxl.maxConcurrentTransfers"] as? Int, 5)
        XCTAssertEqual(captured["fcxl.folderSizeLoadPercent"] as? Int, 10, "и то, что отвечает из набора")
        XCTAssertNil(captured["showHiddenFiles"], "личное")
        XCTAssertNil(captured[FileOperationsService.externalEditorKey], "путь на этом Mac")
        XCTAssertNil(captured["tabFontSize"], "другой раздел")
    }

    /// Файл один на все разделы и обе программы: раздел дописывается, повторный — заменяется;
    /// двоичные значения (правила цветов) переживают дорогу в JSON и обратно.
    func test_файлЗахвата_копитРазделы_иЧитаетсяОбратно() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fcxl-capture-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let blob = Data([0, 1, 2, 250])

        try SettingsDefaultsCapture.save(section: "list", program: "prog.one",
                                         values: ["briefRowHeight": 39, "flag": true], build: 1, to: url)
        try SettingsDefaultsCapture.save(section: "fileColors", program: "prog.one",
                                         values: ["rules": blob, "names": ["a", "b"]], build: 2, to: url)
        try SettingsDefaultsCapture.save(section: "list", program: "prog.two",
                                         values: ["briefRowHeight": 20], build: 2, to: url)
        try SettingsDefaultsCapture.save(section: "list", program: "prog.one",
                                         values: ["briefRowHeight": 44, "flag": false], build: 3, to: url)

        let one = SettingsDefaultsCapture.load(from: url, program: "prog.one")
        XCTAssertEqual(one["briefRowHeight"] as? Int, 44, "повторный захват заменил раздел")
        XCTAssertEqual(one["flag"] as? Bool, false)
        XCTAssertEqual(one["rules"] as? Data, blob)
        XCTAssertEqual(one["names"] as? [String], ["a", "b"])
        XCTAssertEqual(SettingsDefaultsCapture.load(from: url, program: "prog.two")["briefRowHeight"] as? Int, 20)
        XCTAssertTrue(SettingsDefaultsCapture.load(from: url, program: "prog.three").isEmpty)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\"flag\" : false"), "флажок — true/false, а не 0/1: \(text)")
    }

    /// Захваченное сразу отвечает как набор по умолчанию: сброс возвращает к нему, а не к
    /// прежнему. Личное из файла не регистрируется, даже если туда попало.
    func test_захваченное_становитсяНаборомПоУмолчанию() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fcxl-capture-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        defaults.register(defaults: ["briefRowHeight": 39])
        try SettingsDefaultsCapture.save(section: "list", program: "prog",
                                         values: ["briefRowHeight": 52, "leftPanelPath": "/somewhere"],
                                         build: 1, to: url)

        let count = SettingsDefaultsCapture.register(into: defaults, from: url, program: "prog")

        XCTAssertEqual(count, 1)
        XCTAssertEqual(defaults.integer(forKey: "briefRowHeight"), 52)
        XCTAssertNil(defaults.object(forKey: "leftPanelPath"))
        defaults.set(18, forKey: "briefRowHeight")
        SettingsDefaults.reset(.list, in: defaults, drawer: false)
        XCTAssertEqual(defaults.integer(forKey: "briefRowHeight"), 52)
    }

    /// Свой набор выдвижной панели ложится поверх общего — и только у неё.
    func test_наборПанели_поверхОбщего_толькоУПанели() {
        let shared: [String: Any] = ["briefRowHeight": 39, "tabFontSize": 10, "leftPanelPath": "/x"]
        let drawerOnly: [String: Any] = ["briefRowHeight": 24]
        let commander = DefaultStyle.shipped(style: shared, drawerStyle: drawerOnly, drawer: false)
        let drawer = DefaultStyle.shipped(style: shared, drawerStyle: drawerOnly, drawer: true)
        XCTAssertEqual(commander["briefRowHeight"] as? Int, 39)
        XCTAssertEqual(drawer["briefRowHeight"] as? Int, 24)
        XCTAssertEqual(drawer["tabFontSize"] as? Int, 10)
        XCTAssertNil(drawer["leftPanelPath"], "личное не регистрируется")
    }

    // MARK: - Список не отстаёт от страниц

    /// Каждая настройка, привязанная на странице раздела, обязана быть в его списке — либо в
    /// сбрасываемых, либо в оставляемых нарочно. Иначе новая настройка молча переживёт сброс.
    func test_всеНастройкиСтраниц_учтеныВСписке() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TotumComXL")
        let registry = try String(contentsOf: root.appendingPathComponent("Services/SettingsDefaults.swift"),
                                  encoding: .utf8)
        let pages: [SettingsSection: [String]] = [
            .general: ["Sections/SettingsGeneralView.swift"], .keys: ["Sections/SettingsKeysView.swift"],
            .drawer: ["Sections/SettingsDrawerView.swift"], .terminal: ["Sections/SettingsTerminalView.swift"],
            .list: ["Sections/SettingsListView.swift"],
            .colors: ["Sections/SettingsColorsView.swift", "CursorMaskEditorView.swift"],
            .fileColors: ["Sections/SettingsFileColorsView.swift"], .cursor: ["Sections/SettingsCursorView.swift"],
            .folders: ["Sections/SettingsFoldersView.swift"], .font: ["Sections/SettingsFontView.swift"],
            .tabs: ["Sections/SettingsTabsView.swift"], .divider: ["Sections/SettingsDividerView.swift"],
            .contextMenu: ["Sections/SettingsContextMenuView.swift"],
            .networkNTFS: ["Sections/SettingsNetworkNTFSView.swift"],
            .updates: ["Sections/SettingsUpdatesView.swift"], .about: ["Sections/SettingsAboutView.swift"],
        ]
        XCTAssertEqual(Set(pages.keys), Set(SettingsSection.allCases), "у каждого раздела — своя страница")
        // Акцентный цвет страницы читают, чтобы подкраситься; принадлежит он «Цветам».
        let decorative = "PanelAppearanceSettings.accentColorHexKey"
        let pattern = try NSRegularExpression(pattern: #"@AppStorage\(\s*([^,)\s]+)"#)

        for (section, files) in pages {
            let block = try XCTUnwrap(Self.block(of: registry, section: section), "\(section): нет в списке")
            for file in files {
                let source = try String(contentsOf: root.appendingPathComponent("Views/Settings/" + file),
                                        encoding: .utf8)
                let range = NSRange(source.startIndex..., in: source)
                for match in pattern.matches(in: source, range: range) {
                    let expression = (source as NSString).substring(with: match.range(at: 1))
                    if expression == decorative, section != .colors { continue }
                    XCTAssertTrue(block.contains(expression),
                                  "\(file): настройка \(expression) не учтена в разделе «\(section.rawValue)» "
                                  + "(Services/SettingsDefaults.swift)")
                }
            }
        }
    }

    /// Текст списка одного раздела: от «// MARK: раздел» до следующей такой метки.
    private static func block(of registry: String, section: SettingsSection) -> String? {
        let mark = "// MARK: \(section.rawValue)\n"
        guard let start = registry.range(of: mark) else { return nil }
        let rest = registry[start.upperBound...]
        let end = rest.range(of: "// MARK: ")?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }
}

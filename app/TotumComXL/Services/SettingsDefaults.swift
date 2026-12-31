import AppKit

/// Настройки по разделам: что лежит на странице раздела, как вернуть её к набору по
/// умолчанию и как снять нынешние значения, чтобы они сами стали набором.
///
/// Сброс ничего не «записывает по умолчанию» — он убирает записи человека, и отвечать
/// начинает зарегистрированный набор (DefaultStyle), тот же, что у нового пользователя.
/// Поэтому сброшенное и после обновления программы следует за её набором.
///
/// Список — по страницам: каждая настройка, привязанная на странице, обязана стоять в её
/// блоке ниже (за этим следит проверка test_всеНастройкиСтраниц_учтеныВСписке). Цвета и
/// флажки, которые помнятся по темам, пишутся одним, действующим ключом — светлая и тёмная
/// записи добавляются сами (см. `expanded`).
enum SettingsDefaults {

    // MARK: - Что относится к разделу

    /// Настройки страницы, которые сброс возвращает к набору по умолчанию.
    static func keys(for section: SettingsSection, drawer: Bool = AppMode.isDrawer) -> [String] {
        expanded(pageKeys(section, drawer: drawer))
    }

    /// Есть ли у раздела что сбрасывать — без этого кнопок на странице нет.
    static func hasDefaults(_ section: SettingsSection, drawer: Bool = AppMode.isDrawer) -> Bool {
        !pageKeys(section, drawer: drawer).isEmpty
    }

    private static func pageKeys(_ section: SettingsSection, drawer: Bool) -> [String] {
        switch section {
        // MARK: general
        case .general: return [
            HiddenFilesSetting.key, DoubleClickSettings.intervalKey, ForceTouchSupport.actionKey,
            MarqueeSelection.enabledKey,
            DialogService.skipCopyMoveDialogKey, DialogService.skipDeleteDialogKey,
            DialogService.skipPackDialogKey, DialogService.skipExtractDialogKey,
            "fcxl.maxConcurrentTransfers", FileOperationsService.externalEditorKey,
            "fcxl.breadcrumbSelectAll", "fcxl.calculateFolderSizes", "fcxl.folderSizeLoadPercent",
            "fcxl.saveViewModePerTab", "fcxl.persistColumnWidths", DiskImageOpenMode.defaultsKey,
            FolderRuleStore.backgroundKey,
            ToolbarLook.defaultsKey, ToolbarLook.separatorsKey, WindowLaunchMode.defaultsKey,
            // Остаётся нарочно: язык меняется с перезапуском и сам о нём спрашивает.
            // kept: AppLanguage.defaultsKey
        ]
        // MARK: keys
        case .keys: return [
            "fcxl.spaceAction", "fcxl.quickViewMode", "fcxl.backspaceAsBack", "fcxl.cmdQToQuit",
            "fcxl.viewerInPanel", "fcxl.editorInPanel", FKeyCapture.enabledKey,
            KeyBindings.profileKey, KeyBindings.storeKey,
            PanelViewModel.includeCursorInOperationsKey,
        ]
        // MARK: drawer
        case .drawer: return !drawer ? [] : [
            // В самом Totum на этой странице один выключатель программы панели — сбрасывать
            // нечего. У панели выключатель тоже остаётся: сброс не закрывает её саму.
            // kept: DrawerSettings.enabledKey
            DrawerSettings.edgeKey, DrawerSettings.rememberSizeKey, DrawerSettings.allSpacesKey, DrawerSettings.twoPanelsKey,
            DrawerSettings.hideOnOutsideClickKey, DrawerSettings.showTunnelKey,
            DrawerSettings.tunnelSideKey, DrawerSettings.fKeyButtonsKey, DrawerSettings.hotKeyKey,
            DrawerSettings.edgeSwipeKey, DrawerSettings.edgeExitHidesKey,
        ]
        // MARK: terminal
        case .terminal: return [
            "terminalPlacement", ExternalTerminal.defaultsKey, TerminalToggleMode.defaultsKey,
            TerminalScroll.reverseKey, TerminalClipboard.allowWriteKey,
            TerminalLook.backgroundKey, TerminalLook.foregroundKey, TerminalLook.cursorKey,
            TerminalLook.selectionKey, TerminalLook.headerKey, TerminalLook.tabColorKey,
            TerminalLook.tabHeightKey, TerminalLook.tabWidthKey,
        ]
        // MARK: list
        case .list: return [
            "briefColumnWidth", "briefRowHeight",
            PanelAppearanceSettings.iconScaleKey, PanelAppearanceSettings.upIconScaleKey,
            PanelAppearanceSettings.thumbnailSizeKey, PanelAppearanceSettings.upIconWeightKey,
            PanelAppearanceSettings.upIconSymbolKey, "iconNameGap",
            PanelAppearanceSettings.iconEdgeInsetKey, PanelAppearanceSettings.columnGapKey,
            ThumbnailGrid.columnsKey, ThumbnailGrid.rowsKey,
            PanelAppearanceSettings.gitStatusEnabledKey,
            SortSettings.fieldKey, SortSettings.ascendingKey, SortSettings.perFolderKey,
        ]
        // MARK: colors
        case .colors: return [
            PanelAppearanceSettings.appearanceModeKey,
            PanelAppearanceSettings.accentColorHexKey, PanelAppearanceSettings.folderIconColorHexKey,
            PanelAppearanceSettings.folderNameColorHexKey, PanelAppearanceSettings.fileNameColorHexKey,
            PanelAppearanceSettings.selectedNameColorHexKey,
            PanelAppearanceSettings.cursorUnderNameColorHexKey,
            PanelAppearanceSettings.beautyModeEnabledKey, CursorLift.enabledKey,
            PanelAppearanceSettings.alternateRowsEnabledKey,
            PanelAppearanceSettings.gridLinesVerticalKey, PanelAppearanceSettings.gridLinesHorizontalKey,
            PanelAppearanceSettings.gridLinesOpacityKey,
            PanelAppearanceSettings.cursorBlurKey, PanelAppearanceSettings.cursorHeightKey,
            PanelAppearanceSettings.cursorWidthKey, PanelAppearanceSettings.cursorCornerKey,
            PanelAppearanceSettings.cursorOffsetXKey, PanelAppearanceSettings.cursorOffsetYKey,
            PanelAppearanceSettings.cursorAnchorXKey, PanelAppearanceSettings.cursorAnchorYKey,
            // Цвета, у которых действующего ключа нет: только светлый и тёмный.
            PanelAppearanceSettings.panelBackgroundKey(dark: false), PanelAppearanceSettings.panelBackgroundKey(dark: true),
            PanelAppearanceSettings.alternateRowColorKey(dark: false), PanelAppearanceSettings.alternateRowColorKey(dark: true),
            PanelAppearanceSettings.gridLineColorKey(dark: false), PanelAppearanceSettings.gridLineColorKey(dark: true),
            PanelAppearanceSettings.interfaceColorKey(dark: false), PanelAppearanceSettings.interfaceColorKey(dark: true),
            PanelAppearanceSettings.titlebarColorKey(dark: false), PanelAppearanceSettings.titlebarColorKey(dark: true),
            // Свой курсор: выключатель и растяжки его редактора. Сам рисунок — файл, см. resetLive.
            CursorMaskStore.enabledKey, CursorMaskStore.verticalGradientKey,
            // Имена из закрытого редактора маски (CursorMaskEditorView): hOnKey, hKindKey, vOnKey, vKindKey.
            "fcxl.cursorMaskGradHOn", "fcxl.cursorMaskGradKind",
            "fcxl.cursorMaskGradVOn", "fcxl.cursorMaskGradKindV",
            "fcxl.cursorMaskGradPosition", "fcxl.cursorMaskGradSoftness", "fcxl.cursorMaskGradCore",
            "fcxl.cursorMaskGradPositionV", "fcxl.cursorMaskGradSoftnessV", "fcxl.cursorMaskGradCoreV",
        ]
        // MARK: fileColors
        case .fileColors: return [FileColorRulesStore.defaultsKey, FolderNews.defaultsKey]
        // MARK: cursor
        case .cursor: return [
            PanelAppearanceSettings.cursorUsesCustomColorKey,
            PanelAppearanceSettings.cursorBackgroundColorHexKey, PanelAppearanceSettings.cursorNameColorHexKey,
            PanelAppearanceSettings.cursorOutlineEnabledKey, PanelAppearanceSettings.cursorOutlineWidthKey,
            PanelAppearanceSettings.cursorOutlineColorHexKey,
        ]
        // MARK: folders
        case .folders: return [
            FolderIconStyle.storageKey, FileIconStyle.storageKey, FileIconStyle.contourKey,
            PanelAppearanceSettings.folderIconColorHexKey,
            PanelAppearanceSettings.cursorIconZoomEnabledKey, PanelAppearanceSettings.cursorIconZoomAmountKey,
            PanelAppearanceSettings.cursorIconZoomSpreadKey, CustomFolderIconService.enabledKey,
            // Остаётся: счётчик перерисовки библиотеки стилей — не настройка.
            // kept: FolderStyleLibrary.generationKey
        ]
        // MARK: font
        case .font: return [
            PanelAppearanceSettings.listFontFamilyKey, PanelAppearanceSettings.listFontSizeKey,
            PanelAppearanceSettings.listFontBoldKey, PanelAppearanceSettings.listLetterSpacingKey,
            PanelAppearanceSettings.cursorFontZoomEnabledKey, PanelAppearanceSettings.cursorFontZoomAmountKey,
        ]
        // MARK: tabs
        case .tabs: return [
            "tabFontSize", "tabCornerRadius", "tabChipHeight", "tabMaxWidth", "tabMinWidth",
            "tabBarHeight", "tabBarSpacing", TabLook.activeLiftKey,
            PanelAppearanceSettings.tabActiveOpacityKey, PanelAppearanceSettings.tabActiveTitleColorHexKey,
            MountedPlace.networkShare.defaultsKey, MountedPlace.networkBrowser.defaultsKey,
            MountedPlace.externalDisk.defaultsKey, MountedPlace.diskImage.defaultsKey,
            MountedPlace.cloud.defaultsKey, PlaceTabs.fromPinnedKey,
        ]
        // MARK: divider
        case .divider: return [
            // Папки и операции самого туннеля хранит TunnelStore — их возвращает resetLive.
            TunnelWidth.defaultsKey, "quickLinksGap", "dividerIconSpacing", "dividerOffsetY",
            "dividerShowQuickLinks", "dividerShowLabels", TunnelLabelFont.defaultsKey,
            TunnelIconTint.coloredKey, TunnelIconLook.styleKey, TunnelIconLook.sizeKey,
        ]
        // MARK: contextMenu
        case .contextMenu: return [
            ContextMenuSettings.fontSizeKey, ContextMenuSettings.rowHeightKey,
            ContextMenuSettings.iconSizeKey, ContextMenuSettings.paddingKey,
            ContextMenuSettings.cornerRadiusKey, ContextMenuSettings.minWidthKey,
            ContextMenuLayout.mainKey, ContextMenuLayout.extraKey, ContextMenuLayout.explicitKey,
        ]
        // MARK: networkNTFS
        case .networkNTFS: return ["fcxl.remoteDirectToQueue", TransferSpeedLimit.key]
        // MARK: updates
        case .updates: return [UpdateChecker.enabledKey]
        // MARK: about
        case .about: return []
        }
        // MARK: -
    }

    /// К действующему ключу — его светлая и тёмная записи: настройка «по темам» хранится
    /// трижды, и сбросить (или снять) одну из трёх значит оставить программу спорить с собой.
    static func expanded(_ keys: [String]) -> [String] {
        var siblings: [String: [String]] = [:]
        for themed in PanelAppearanceSettings.themedColorKeys { siblings[themed.effective] = [themed.light, themed.dark] }
        for themed in PanelAppearanceSettings.themedBoolKeys { siblings[themed.effective] = [themed.light, themed.dark] }
        siblings[FolderIconStyle.storageKey] = [FolderIconStyle.lightKey, FolderIconStyle.darkKey]
        siblings[FileIconStyle.storageKey] = [FileIconStyle.lightKey, FileIconStyle.darkKey]
        var seen = Set<String>()
        return keys.flatMap { [$0] + (siblings[$0] ?? []) }.filter { seen.insert($0).inserted }
    }

    // MARK: - Сброс

    /// О чём предупредить особо, прежде чем сбрасывать раздел: кроме флажков и ползунков
    /// на странице уходит и собранное руками.
    static func resetNoteKey(for section: SettingsSection, drawer: Bool = AppMode.isDrawer) -> String? {
        switch section {
        case .keys:        return "settings.defaults.reset.note.keys"
        case .colors:      return drawer ? nil : "settings.defaults.reset.note.cursorMask"
        case .fileColors:  return "settings.defaults.reset.note.fileColors"
        case .divider:     return "settings.defaults.reset.note.tunnel"
        case .contextMenu: return "settings.defaults.reset.note.contextMenu"
        // Ключ Google Drive и пароль для NTFS — не настройки вида, а доступы: остаются.
        case .networkNTFS: return "settings.defaults.reset.note.network"
        default:           return nil
        }
    }

    /// Убрать записи человека для настроек раздела. Чистая часть сброса: только хранилище.
    static func reset(_ section: SettingsSection, in defaults: UserDefaults = .standard,
                      drawer: Bool = AppMode.isDrawer) {
        for key in keys(for: section, drawer: drawer) { defaults.removeObject(forKey: key) }
    }

    /// Сброс раздела в работающей программе: записи убраны, а всё, что держит их копию в
    /// памяти или узнаёт о перемене не из хранилища, перечитано и оповещено — так же, как
    /// это делает сама страница, когда настройку меняют рукой.
    @MainActor
    static func resetLive(_ section: SettingsSection) {
        reset(section)
        switch section {
        case .general:
            NotificationCenter.default.post(name: .fcxlToolbarLookChanged, object: nil)
        case .keys:
            KeyBindings.apply()
            FKeyCapture.shared.refresh()
        case .colors:
            // Рисунок курсора общий у Totum и выдвижной панели: её сброс чужое не трогает.
            if !AppMode.isDrawer { CursorMaskStore.discardOwnDrawing() }
            PanelAppearanceSettings.applyAppearanceMode()
        case .fileColors:
            FileColorRulesStore.shared.reloadFromDefaults()
            NotificationCenter.default.post(name: .fcxlFileColorsChanged, object: nil)
        case .folders:
            CustomFolderIconService.clearCache()
        case .divider:
            (AppMode.isDrawer ? TunnelStore.drawer : TunnelStore.shared).resetToDefaults()
        case .contextMenu:
            ContextMenuLayout.shared.reloadFromDefaults()
        case .drawer, .terminal, .list, .cursor, .font, .tabs, .networkNTFS, .updates, .about:
            break
        }
        // Действующие ключи «по темам» только что опустели — вернуть в них значение темы,
        // что на экране, и сказать панелям перерисоваться.
        PanelAppearanceSettings.syncThemedColorsToEffective()
        NotificationCenter.default.post(name: .fcxlCursorMaskChanged, object: nil)
        NotificationCenter.default.post(name: .fcxlAppearanceChanged, object: nil)
    }

    // MARK: - Захват

    /// Нынешние значения настроек раздела — и выбранные человеком, и те, что отвечают из
    /// набора. Личное (пути, язык, окна — см. DefaultStyle.isPersonal) набором стать не
    /// может и в захват не идёт.
    static func capture(_ section: SettingsSection, from defaults: UserDefaults = .standard,
                        drawer: Bool = AppMode.isDrawer) -> [String: Any] {
        var values: [String: Any] = [:]
        for key in keys(for: section, drawer: drawer) where !DefaultStyle.isPersonal(key) {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        return values
    }

    /// «Определить по умолчанию»: снять раздел в файл и сразу считать снятое набором — чтобы
    /// сброс тут же возвращал к нему. Отвечает, сколько настроек записано.
    @discardableResult
    static func captureLive(_ section: SettingsSection) throws -> Int {
        let values = capture(section)
        let program = Bundle.main.bundleIdentifier ?? "unknown"
        try SettingsDefaultsCapture.save(section: section.rawValue, program: program, values: values,
                                         build: APP_BUILD, to: SettingsDefaultsCapture.fileURL)
        UserDefaults.standard.register(defaults: values)
        return values.count
    }
}

/// Файл, куда «Определить по умолчанию» складывает снятые настройки, — один на все разделы
/// и на обе программы (Totum и выдвижную панель). Из него набор вшивается в программу
/// (scripts/apply_defaults.py); до тех пор сборка автора сама читает его при запуске.
enum SettingsDefaultsCapture {
    static let format = 1

    static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TotumCommander", isDirectory: true)
            .appendingPathComponent("defaults-capture.json")
    }

    /// Дописать раздел. Прежний захват того же раздела той же программы заменяется целиком.
    static func save(section: String, program: String, values: [String: Any], build: Int,
                     to url: URL) throws {
        var root = (try? Data(contentsOf: url))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        var programs = root["programs"] as? [String: Any] ?? [:]
        var entry = programs[program] as? [String: Any] ?? [:]
        var sections = entry["sections"] as? [String: Any] ?? [:]
        sections[section] = [
            "captured": ISO8601DateFormatter().string(from: Date()),
            "build": build,
            "values": values.mapValues(encode),
        ] as [String: Any]
        entry["sections"] = sections
        programs[program] = entry
        root["format"] = format
        root["programs"] = programs
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root,
                                              options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    /// Всё снятое для программы одним словарём — в том виде, в каком лежало в настройках.
    static func load(from url: URL, program: String) -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let programs = root["programs"] as? [String: Any],
              let entry = programs[program] as? [String: Any],
              let sections = entry["sections"] as? [String: Any] else { return [:] }
        var values: [String: Any] = [:]
        for name in sections.keys.sorted() {
            guard let section = sections[name] as? [String: Any],
                  let captured = section["values"] as? [String: Any] else { continue }
            for (key, value) in captured { values[key] = decode(value) }
        }
        return values
    }

    /// Считать снятое набором по умолчанию — поверх вшитого. Только в сборке автора: у
    /// людей набор приходит с программой. Личное не регистрируется, что бы ни лежало в файле.
    @discardableResult
    static func register(into defaults: UserDefaults = .standard, from url: URL = fileURL,
                         program: String = Bundle.main.bundleIdentifier ?? "unknown") -> Int {
        let values = load(from: url, program: program).filter { !DefaultStyle.isPersonal($0.key) }
        guard !values.isEmpty else { return 0 }
        defaults.register(defaults: values)
        return values.count
    }

    // JSON не знает двоичных значений: они едут строкой base64 под своей меткой.
    private static let dataTag = "$data"

    private static func encode(_ value: Any) -> Any {
        switch value {
        case let data as Data: return [dataTag: data.base64EncodedString()]
        case let date as Date: return ISO8601DateFormatter().string(from: date)
        case let list as [Any]: return list.map(encode)
        case let map as [String: Any]: return map.mapValues(encode)
        default: return value
        }
    }

    private static func decode(_ value: Any) -> Any {
        switch value {
        case let map as [String: Any]:
            if map.count == 1, let text = map[dataTag] as? String, let data = Data(base64Encoded: text) {
                return data
            }
            return map.mapValues(decode)
        case let list as [Any]: return list.map(decode)
        default: return value
        }
    }
}

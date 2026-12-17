import SwiftUI

/// Builds ONLY the selected section's content (lazy → fast). Each section view
/// is a Form that scrolls itself; the title is a fixed header above it.
struct SettingsDetailView: View {
    let section: SettingsSection
    /// Строка из поиска, которую надо показать и обвести после появления страницы.
    var spotlight: SettingsSearchHit? = nil
    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex: String = ""
    /// Растёт с каждым сбросом раздела: страница строится заново и читает настройки с
    /// нуля. Привязки с точкой в имени («fcxl.…») сами перемену в хранилище не замечают.
    @State private var resetGeneration = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(
                title: section.title,
                // Только у автора: снять нынешние настройки раздела в набор по умолчанию.
                defineTitle: hasDefaults && AppIdentity.showsBuildInTitle
                    ? L("settings.defaults.define") : nil,
                resetTitle: hasDefaults ? L("settings.defaults.reset") : nil,
                defineHelp: L("settings.defaults.define.help"),
                resetHelp: L("settings.defaults.reset.help"),
                onDefine: defineDefaults,
                onReset: resetSection)
            content.id(resetGeneration)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(SettingsSpotlightOverlay(
            hit: spotlight?.section == section ? spotlight : nil,
            accent: PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple)))
    }

    private var hasDefaults: Bool { SettingsDefaults.hasDefaults(section) }

    /// «Сбросить раздел»: спросить и вернуть всё, что на странице, к набору по умолчанию.
    private func resetSection() {
        let section = section
        fcxlPresentModal {
            var message = L("settings.defaults.reset.message")
            if let note = SettingsDefaults.resetNoteKey(for: section) { message += "\n\n" + L(note) }
            guard DialogService.shared.showConfirmationCustom(
                title: String(format: L("settings.defaults.reset.title"), section.title),
                message: message,
                confirmTitle: L("settings.defaults.reset.confirm"),
                cancelTitle: L("button.cancel")) else { return }
            SettingsDefaults.resetLive(section)
            resetGeneration += 1
        }
    }

    /// «Определить по умолчанию»: записать нынешние настройки раздела в файл набора.
    private func defineDefaults() {
        let section = section
        fcxlPresentModal {
            do {
                let count = try SettingsDefaults.captureLive(section)
                DialogService.shared.showInfo(
                    title: String(format: L("settings.defaults.define.doneTitle"), section.title),
                    message: String(format: L("settings.defaults.define.doneMessage"), count,
                                    SettingsDefaultsCapture.fileURL.path))
            } catch {
                DialogService.shared.showOperationError(title: L("settings.defaults.define"), error: error)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .general:     SettingsGeneralView()
        case .keys:        SettingsKeysView()
        case .drawer:      SettingsDrawerView()
        case .terminal:    SettingsTerminalView()
        case .list:        SettingsListView()
        case .colors:      SettingsColorsView()
        case .fileColors:  SettingsFileColorsView()
        case .cursor:      SettingsCursorView()
        case .folders:     SettingsFoldersView()
        case .font:        SettingsFontView()
        case .tabs:        SettingsTabsView()
        case .divider:     SettingsDividerView()
        case .contextMenu: SettingsContextMenuView()
        case .networkNTFS: SettingsNetworkNTFSView()
        case .updates:     SettingsUpdatesView()
        case .about:       SettingsAboutView()
        }
    }
}

/// Шапка страницы настроек: название раздела и справа кнопки набора по умолчанию.
struct SettingsSectionHeader: View {
    let title: String
    /// Подписи кнопок; nil — кнопки нет.
    var defineTitle: String? = nil
    var resetTitle: String? = nil
    var defineHelp = ""
    var resetHelp = ""
    var onDefine: () -> Void = {}
    var onReset: () -> Void = {}

    var body: some View {
        // Всё в одну строку и своей ширины: в тесноте длинная подпись переносилась, и кнопка
        // становилась выше соседней. Чтобы шапке хватало места, окно настроек не сужается
        // меньше, чем ей нужно (SettingsWindowSizeGuard.minimum).
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title2).fontWeight(.semibold)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 12)
            if let defineTitle {
                Button(defineTitle, action: onDefine)
                    .buttonStyle(FCXLChipButtonStyle())
                    .lineLimit(1)
                    .fixedSize()
                    .help(defineHelp)
            }
            if let resetTitle {
                Button(resetTitle, action: onReset)
                    .buttonStyle(FCXLChipButtonStyle())
                    .lineLimit(1)
                    .fixedSize()
                    .help(resetHelp)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }
}

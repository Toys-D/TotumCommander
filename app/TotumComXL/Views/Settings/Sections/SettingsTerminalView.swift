import SwiftUI

struct SettingsTerminalView: View {
    @AppStorage("terminalPlacement") private var terminalPlacement: String = "ask"
    @AppStorage(ExternalTerminal.defaultsKey) private var externalTerminal: String = ""
    @AppStorage(TerminalToggleMode.defaultsKey) private var toggleAction: String = TerminalToggleMode.hide.rawValue
    @AppStorage(TerminalScroll.reverseKey) private var reverseScroll = false
    @AppStorage(TerminalClipboard.allowWriteKey) private var allowClipboardWrite = true
    @AppStorage(TerminalLook.backgroundKey) private var backgroundHex = ""
    @AppStorage(TerminalLook.foregroundKey) private var foregroundHex = ""
    @AppStorage(TerminalLook.cursorKey) private var cursorHex = ""
    @AppStorage(TerminalLook.selectionKey) private var selectionHex = ""
    @AppStorage(TerminalLook.headerKey) private var headerHex = ""
    @AppStorage(TerminalLook.tabColorKey) private var tabColorHex = ""
    @AppStorage(TerminalLook.tabHeightKey) private var tabHeight = TerminalLook.defaultTabHeight
    @AppStorage(TerminalLook.tabWidthKey) private var tabWidth = TerminalLook.defaultTabWidth

    var body: some View {
        Form {
            Section(L("settings.section.terminal")) {
                Toggle(L("settings.terminal.reverseScroll"), isOn: $reverseScroll)
                    .settingAnchor("settings.terminal.reverseScroll")
                Text(L("settings.terminal.reverseScroll.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Toggle(L("settings.terminal.clipboardWrite"), isOn: $allowClipboardWrite)
                    .settingAnchor("settings.terminal.clipboardWrite")
                Text(L("settings.terminal.clipboardWrite.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                LabeledContent(L("settings.terminalPlacement")) {
                    FCXLDialogMenuPicker(
                        items: ["ask", "bottom", "activePanel", "leftPanel", "rightPanel"],
                        selection: $terminalPlacement,
                        title: { L("settings.terminalPlacement.\($0)") })
                }
                LabeledContent(L("settings.terminalToggleAction")) {
                    FCXLDialogMenuPicker(
                        items: TerminalToggleMode.allCases.map(\.rawValue),
                        selection: $toggleAction,
                        title: { L("settings.terminalToggleAction.\($0)") })
                }
                .settingAnchor("settings.terminalToggleAction")
                Text(L("settings.terminalToggleAction.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                // Only what this Mac actually has: a picker of absent apps is broken buttons.
                LabeledContent(L("settings.externalTerminal")) {
                    FCXLDialogMenuPicker(
                        items: ExternalTerminal.installed.map(\.rawValue),
                        selection: $externalTerminal,
                        title: { raw in
                            ExternalTerminal(rawValue: raw)?.displayName ?? raw
                        })
                }
                Text(L("settings.externalTerminal.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            // Терминал один для светлой и тёмной темы — и цвета у него одни на обе.
            Section(L("settings.terminal.look")) {
                colorRow(L("settings.terminal.background"), anchor: "settings.terminal.background",
                         hex: $backgroundHex, fallback: TerminalPalette.background)
                colorRow(L("settings.terminal.foreground"), anchor: "settings.terminal.foreground",
                         hex: $foregroundHex, fallback: TerminalPalette.foreground)
                colorRow(L("settings.terminal.cursor"), anchor: "settings.terminal.cursor",
                         hex: $cursorHex, fallback: TerminalPalette.cursor)
                // По умолчанию выделение подбирается из фона и текста — и меняется вместе с ними.
                colorRow(L("settings.terminal.selection"), anchor: "settings.terminal.selection",
                         hex: $selectionHex, fallback: TerminalLook.autoSelection(
                            background: PanelAppearanceSettings.optionalNSColor(from: backgroundHex)
                                ?? TerminalPalette.background,
                            foreground: PanelAppearanceSettings.optionalNSColor(from: foregroundHex)
                                ?? TerminalPalette.foreground))
                colorRow(L("settings.terminal.header"), anchor: "settings.terminal.header",
                         hex: $headerHex, fallback: TerminalPalette.paneHeader)
                colorRow(L("settings.terminal.tabColor"), anchor: "settings.terminal.tabColor",
                         hex: $tabColorHex, fallback: PanelAppearanceSettings.accentNSColor)
                Text(L("settings.terminal.look.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                slider(L("settings.terminal.tabHeight"), anchor: "settings.terminal.tabHeight",
                       value: $tabHeight, in: TerminalLook.tabHeightRange, step: 1, unit: "pt")
                slider(L("settings.terminal.tabWidth"), anchor: "settings.terminal.tabWidth",
                       value: $tabWidth, in: TerminalLook.tabWidthRange, step: 10, unit: "px")
            }
            Section(L("settings.keys.terminal")) {
                HStack {
                    Text(L("settings.terminal.shortcut")).settingAnchor("settings.terminal.shortcut")
                    Spacer()
                    TerminalKeyCaps(keys: ["⌘", "`"])
                }
                Text(L("settings.terminal.shortcut.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                shortcutRow(Text(L("settings.terminal.splitSideBySide")),
                            anchor: "settings.terminal.splitSideBySide", keys: ["⌘", "D"])
                shortcutRow(Text(L("settings.terminal.splitStacked")),
                            anchor: "settings.terminal.splitStacked", keys: ["⇧", "⌘", "D"])
                shortcutRow(Text(L("settings.terminal.movePane")),
                            anchor: "settings.terminal.movePane", keys: ["⌥", "⌘", "← ↑ ↓ →"])
                shortcutRow(Text(L("settings.terminal.closePane")),
                            anchor: "settings.terminal.closePane", keys: ["⌘", "W"])
                shortcutRow(Text(L("settings.terminal.newTab")),
                            anchor: "settings.terminal.newTab", keys: ["⌘", "T"])
                shortcutRow(Text(L("settings.terminal.tabByNumber")),
                            anchor: "settings.terminal.tabByNumber", keys: ["⌥", "1…9"])
                shortcutRow(Text(L("settings.terminal.switchTab")),
                            anchor: "settings.terminal.switchTab", keys: ["⇧", "⌘", "[ ]"])
                Text(L("settings.terminal.splitHint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Строка цвета: название слева, образец справа; сброс возвращает цвет по умолчанию.
    private func colorRow(_ title: String, anchor: String, hex: Binding<String>,
                          fallback: NSColor) -> some View {
        HStack {
            Text(title).settingAnchor(anchor)
            Spacer()
            FCXLColorPicker(hex: hex, allowsReset: true, resetTitle: TerminalLook.resetTitle,
                            fallback: Color(nsColor: fallback))
        }
    }

    /// Ползунок с числом справа — как в Настройках ▸ Вкладки.
    private func slider(_ title: String, anchor: String, value: Binding<Double>,
                        in range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).settingAnchor(anchor)
                Spacer()
                Text("\(Int(value.wrappedValue)) \(unit)")
                    .foregroundColor(.secondary)
                    .frame(width: 50, alignment: .trailing)
            }
            Slider(value: value.snapped(to: step), in: range)
        }
    }

    /// Строка клавиши: что делает — слева, клавиши плашками — справа.
    private func shortcutRow(_ title: Text, anchor: String, keys: [String]) -> some View {
        HStack {
            title.settingAnchor(anchor)
            Spacer()
            TerminalKeyCaps(keys: keys)
        }
    }
}

/// Сочетание клавиш плашками, по одной на клавишу, — как на самой клавиатуре. Слитное «⌘⌥←↑↓→»
/// читалось с трудом. Цвета от `primary`, поэтому плашки одинаково видны в светлой и тёмной теме.
struct TerminalKeyCaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .frame(minWidth: 14)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.18), lineWidth: 0.5))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

import SwiftUI

struct SettingsListView: View {
    @AppStorage("briefColumnWidth") private var briefColumnWidth: Double = 190
    @AppStorage("briefRowHeight") private var briefRowHeight: Double = 26
    @AppStorage(PanelAppearanceSettings.iconScaleKey) private var iconScale: Double = PanelAppearanceSettings.defaultIconScale
    @AppStorage(PanelAppearanceSettings.upIconScaleKey) private var upIconScale: Double = PanelAppearanceSettings.defaultUpIconScale
    @AppStorage(PanelAppearanceSettings.thumbnailSizeKey) private var thumbnailSize: Double = PanelAppearanceSettings.defaultThumbnailSize
    @AppStorage(PanelAppearanceSettings.upIconWeightKey) private var upIconWeight: Double = PanelAppearanceSettings.defaultUpIconWeight
    @AppStorage(PanelAppearanceSettings.upIconSymbolKey) private var upIconSymbol: String = PanelAppearanceSettings.defaultUpIconSymbol
    @AppStorage("iconNameGap") private var iconNameGap: Double = 6
    // Lives here, with the other row measurements: it is about how a ROW is laid out, not
    // about what a folder icon looks like.
    @AppStorage(PanelAppearanceSettings.iconEdgeInsetKey) private var iconEdgeInset: Double =
        PanelAppearanceSettings.defaultIconEdgeInset
    @AppStorage(PanelAppearanceSettings.columnGapKey) private var columnGap: Double =
        PanelAppearanceSettings.defaultColumnGap
    /// Сетка эскизов: столбцов и строк на видимую часть, 0 — «Авто» (ThumbnailGrid).
    @AppStorage(ThumbnailGrid.columnsKey) private var thumbnailColumns: Int = 0
    @AppStorage(ThumbnailGrid.rowsKey) private var thumbnailRows: Int = 0

    @AppStorage(PanelAppearanceSettings.gitStatusEnabledKey) private var showGitStatus = true

    @AppStorage(SortSettings.fieldKey) private var defaultSortField: String = PanelSortField.name.rawValue
    @AppStorage(SortSettings.ascendingKey) private var defaultSortAscending = true
    @AppStorage(SortSettings.perFolderKey) private var rememberSortPerFolder = false

    var body: some View {
        Form {
            Section {
                LabeledContent(L("settings.sort.field")) {
                    FCXLDialogMenuPicker(
                        items: SortSettings.choices.map(\.rawValue),
                        selection: $defaultSortField,
                        title: { raw in L(PanelSortField(rawValue: raw)?.titleKey ?? "") })
                }
                LabeledContent(L("settings.sort.direction")) {
                    FCXLDialogMenuPicker(
                        items: [true, false],
                        selection: $defaultSortAscending,
                        title: { $0 ? L("settings.sort.ascending") : L("settings.sort.descending") },
                        icon: { $0 ? "arrow.up" : "arrow.down" })
                }
                Toggle(L("settings.sort.perFolder"), isOn: $rememberSortPerFolder).settingAnchor("settings.sort.perFolder")
                Text(L("settings.sort.perFolderNote")).settingAnchor("settings.sort.perFolderNote")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text(L("settings.sort.title"))
            }

            Section {
                Toggle(L("settings.git.show"), isOn: $showGitStatus).settingAnchor("settings.git.show")
                Text(L("settings.git.note")).settingAnchor("settings.git.note")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text(L("settings.git.title"))
            }

            // Три группы вместо одной длинной ленты ползунков: заголовок говорит, к чему
            // относится каждый, и подписи под отдельными строками больше не нужны — они
            // висели посреди списка и читались как приписка к соседнему ползунку.
            Section {
                row(L("design.briefColumnWidth"), value: $briefColumnWidth, in: 120...800, step: 10,
                    display: "\(Int(briefColumnWidth)) \(L("unit.pixels"))")
                row(L("design.rowHeight"), value: $briefRowHeight, in: 18...60, step: 0.5,
                    display: String(format: "%.1f \(L("unit.pixels"))", briefRowHeight))
                row(L("design.iconScale"), value: $iconScale,
                    in: PanelAppearanceSettings.minimumIconScale...PanelAppearanceSettings.maximumIconScale,
                    step: 0.01,
                    display: String(format: "%.2fx", iconScale))
                row(L("design.iconNameGap"), value: $iconNameGap, in: 0...20, step: 0.5,
                    display: String(format: "%.1f \(L("unit.pixels"))", iconNameGap))
                row(L("settings.performance.iconEdgeInset"), value: $iconEdgeInset,
                    in: 0...40, step: 1,
                    display: "\(Int(iconEdgeInset)) \(L("unit.pixels"))")
                row(L("design.columnGap"), value: $columnGap, in: 0...40, step: 1,
                    display: "\(Int(columnGap)) \(L("unit.pixels"))")
            } header: {
                Text(L("design.section.rows"))
            } footer: {
                Text(L("settings.performance.iconEdgeInsetHint") + "\n" + L("design.columnGapHint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                row(L("design.thumbnailSize"), value: $thumbnailSize,
                    in: PanelAppearanceSettings.minimumThumbnailSize...PanelAppearanceSettings.maximumThumbnailSize,
                    step: 10,
                    display: "\(Int(thumbnailSize)) \(L("unit.pixels"))")
                    // Столбцы заданы числом — ширину клетки делят они, ползунку нечего менять.
                    .disabled(ThumbnailGrid.count(from: thumbnailColumns) > 0)
                Text(L("design.thumbnailSize.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                countRow(L("design.thumbnailColumns"), value: $thumbnailColumns)
                countRow(L("design.thumbnailRows"), value: $thumbnailRows)
                // Тот же промежуток, что в «Строках»: он общий с краткими столбцами.
                row(L("design.thumbnailGap"), value: $columnGap, in: 0...40, step: 1,
                    display: "\(Int(columnGap)) \(L("unit.pixels"))")
                Text(L("design.thumbnailGrid.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            } header: {
                Text(L("design.section.thumbnails"))
            }

            Section {
                LabeledContent(L("design.upIcon.kind")) {
                    FCXLDialogMenuPicker(
                        items: PanelAppearanceSettings.upIconSymbolOptions.map(\.symbol),
                        selection: $upIconSymbol,
                        title: { symbol in
                            let options = PanelAppearanceSettings.upIconSymbolOptions
                            return L(options.first { $0.symbol == symbol }?.nameKey ?? "")
                        },
                        icon: { $0 })
                }
                row(L("design.upIcon.scale"), value: $upIconScale, in: 0.3...2.0, step: 0.05,
                    display: String(format: "%.2fx", upIconScale))
                row(L("design.upIcon.weight"), value: $upIconWeight, in: 0...6, step: 1,
                    display: upIconWeightName(Int(upIconWeight.rounded())))
            } header: {
                Text(L("design.section.upIcon"))
            }
        }
        .formStyle(.grouped)
    }

    /// A CONTINUOUS slider (no `step:` — that maps to NSSlider tick marks, and a
    /// fine step like 0.01 draws ~125 ticks every frame → stutter). The value is
    /// snapped to `step` on change instead.
    /// Ползунок «Авто» (крайнее левое) … 12 — столбцов либо строк сетки эскизов. Список
    /// меняется прямо под рукой, пока тянут.
    private func countRow(_ title: String, value: Binding<Int>) -> some View {
        let count = ThumbnailGrid.count(from: value.wrappedValue)
        return row(title,
                   value: Binding(get: { Double(count) },
                                  set: { value.wrappedValue = ThumbnailGrid.count(from: Int($0.rounded())) }),
                   in: 0...Double(ThumbnailGrid.countRange.upperBound), step: 1,
                   display: count == 0 ? L("design.thumbnailGrid.auto") : "\(count)")
    }

    private func row(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
                     step: Double, display: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(display)
                    .foregroundColor(.secondary)
            }
            Slider(value: value.snapped(to: step), in: range)
        }
    }

    /// Human name for a ".." chevron weight index (matches PanelAppearanceSettings.upIconWeights).
    private func upIconWeightName(_ index: Int) -> String {
        let keys = ["weight.ultraLight", "weight.thin", "weight.light",
                    "weight.regular", "weight.medium", "weight.semibold", "weight.bold"]
        return L(keys[max(0, min(keys.count - 1, index))])
    }
}

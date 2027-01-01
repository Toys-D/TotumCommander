import AppKit
import SwiftUI

/// Converting and resizing a pile of pictures — with the plan shown before anything is made.
///
/// The list at the bottom is the point of the window: it says, file by file, what will be
/// written and what size it will be. A batch that quietly replaced originals or stretched
/// photographs would only be noticed much later.
struct ImageConvertDialogView: View {
    let session: FCXLDialogSession<ImageConversionService.Options>
    let paths: [String]

    @State private var options: ImageConversionService.Options
    @State private var steps: [ImageConversionService.Step] = []
    /// Read from the files once, when the window opens: the plan is made anew at every
    /// keystroke, and a thousand pictures must not be opened for each of them.
    @State private var sizes: [String: CGSize] = [:]
    @State private var types: Set<String> = []
    /// The sizes of the pages after the first, read once: the plan is rebuilt on every keystroke.
    @State private var laterSizes: [String: [CGSize]] = [:]
    /// Where to go back to when the folder picker is closed without a choice.
    @State private var lastDestination: ImageConversionService.Destination
    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex: String = ""
    private var accent: Color {
        PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple)
    }

    /// `options` — what the window opens with (see `ImageConvertMemory.opening`).
    init(session: FCXLDialogSession<ImageConversionService.Options>, paths: [String],
         options: ImageConversionService.Options) {
        self.session = session
        self.paths = paths
        _options = State(initialValue: options)
        _lastDestination = State(initialValue: options.destination)
    }

    private var depths: [ImageConversionService.Depth] {
        ImageConversionService.Depth.available(for: options.format, sourceTypes: types)
    }

    private var destinations: [ImageConversionService.Destination] {
        ImageConversionService.Destination.allCases.filter {
            $0 != .otherPanel || options.otherPanelFolder != nil
        }
    }

    private var changes: Bool {
        ImageConversionService.changesAnything(options, steps: steps)
    }

    var body: some View {
        VStack(spacing: 0) {
            FCXLDialogHeader(title: L("convert.title"), icon: "photo.badge.arrow.down")

            Text(String(format: L("convert.subtitle"), paths.count))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    FCXLFormCard {
                        FCXLFormRow(label: L("convert.format")) {
                            FCXLDropdown(
                                selection: $options.format,
                                options: ImageConversionService.Format.allCases.map {
                                    ($0, $0.localizedName)
                                },
                                onChange: rebuild)
                            Spacer()
                        }
                        if options.format.usesQuality {
                            FCXLFormRow(label: L("convert.quality")) {
                                Slider(value: $options.quality, in: 0.3...1.0)
                                Text("\(Int(options.quality * 100))%")
                                    .font(.system(size: 11)).monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                        if depths.count > 1 {
                            FCXLFormRow(label: L("convert.depth")) {
                                FCXLDropdown(selection: $options.depth,
                                             options: depths.map { ($0, $0.localizedName) },
                                             onChange: rebuild)
                                Spacer()
                            }
                        }
                        FCXLToggleRow(label: L("convert.keepMetadata"),
                                      isOn: $options.keepsMetadata, showDivider: false)
                    }

                    FCXLFormCard {
                        FCXLFormRow(label: L("convert.turn")) {
                            FCXLDropdown(
                                selection: $options.turn,
                                options: ImageConversionService.Turn.allCases.map {
                                    ($0, $0.localizedName)
                                },
                                onChange: rebuild)
                            Spacer()
                        }
                        FCXLFormRow(label: L("convert.size")) {
                            FCXLDropdown(
                                selection: $options.resize,
                                options: ImageConversionService.Resize.allCases.map {
                                    ($0, $0.localizedName)
                                },
                                onChange: rebuild)
                            Spacer()
                        }
                        if options.resize == .fit {
                            FCXLFormRow(label: L("convert.side")) {
                                number($options.side, placeholder: "2000")
                                Text(L("convert.pixels")).font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                note("convert.side.note")
                            }
                        }
                        if options.resize == .percent {
                            FCXLFormRow(label: L("convert.percent")) {
                                number($options.percent, placeholder: "50")
                                Text("%").font(.system(size: 11)).foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
                        if options.resize == .exact {
                            FCXLFormRow(label: L("convert.exact")) {
                                number($options.width, placeholder: L("convert.exact.auto"), zeroIsEmpty: true)
                                Text("×").font(.system(size: 12)).foregroundStyle(.secondary)
                                number($options.height, placeholder: L("convert.exact.auto"), zeroIsEmpty: true)
                                Text(L("convert.pixels")).font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                note("convert.exact.note")
                            }
                            if options.width > 0, options.height > 0 {
                                FCXLFormRow(label: L("convert.mismatch")) {
                                    FCXLDropdown(
                                        selection: $options.mismatch,
                                        options: ImageConversionService.Mismatch.allCases.map {
                                            ($0, $0.localizedName)
                                        },
                                        onChange: rebuild)
                                    Spacer()
                                }
                            }
                        }
                        if options.resize == .fit || options.resize == .percent {
                            FCXLToggleRow(label: L("convert.allowUpscale"),
                                          isOn: $options.allowsUpscale)
                                .onChange(of: options.allowsUpscale) { _ in rebuild() }
                        }
                        FCXLFormRow(label: L("convert.dpi"), showDivider: false) {
                            number($options.dpi, placeholder: L("convert.dpi.keep"), zeroIsEmpty: true)
                            note("convert.dpi.note")
                        }
                    }

                    FCXLFormCard {
                        FCXLFormRow(label: L("convert.where")) {
                            FCXLDropdown(
                                selection: $options.destination,
                                options: destinations.map { ($0, $0.localizedName) },
                                onChange: destinationChanged)
                            Spacer()
                        }
                        if options.destination == .beside {
                            FCXLFormRow(label: L("convert.suffix"), showDivider: false) {
                                FCXLDialogTextField(text: $options.suffix,
                                                    placeholder: L("convert.suffix.default"),
                                                    onSubmit: rebuild)
                            }
                            .onChange(of: options.suffix) { _ in rebuild() }
                        }
                        if options.destination == .subfolder {
                            FCXLFormRow(label: L("convert.subfolder"), showDivider: false) {
                                FCXLDialogTextField(text: $options.subfolderName,
                                                    placeholder: L("convert.subfolder.default"),
                                                    onSubmit: rebuild, keepsOneLine: true)
                            }
                            .onChange(of: options.subfolderName) { _ in rebuild() }
                        }
                        if options.destination == .otherPanel {
                            FCXLFormRow(label: L("convert.subfolder"), showDivider: false) {
                                place(options.otherPanelFolder ?? "")
                            }
                        }
                        if options.destination == .folder {
                            FCXLFormRow(label: L("convert.subfolder"), showDivider: false) {
                                place(options.folder)
                                Button("\(L("button.select"))…") { chooseFolder() }
                                    .buttonStyle(FCXLChipButtonStyle(compact: true))
                            }
                        }
                        if options.destination == .replace {
                            FCXLFormRow(showDivider: false) {
                                Text(L("convert.where.replace.note"))
                                    .font(.system(size: 11)).foregroundColor(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                            }
                        }
                    }

                    Text(L("convert.plan"))
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    FCXLFormCard {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                            FCXLFormRow(showDivider: index < steps.count - 1) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((step.target as NSString).lastPathComponent)
                                        .font(.system(size: 12)).lineLimit(1)
                                    Text(line(for: step))
                                        .font(.system(size: 10)).foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .padding(.horizontal, 20)

            if !changes {
                Text(L("convert.error.nothing"))
                    .font(.system(size: 11)).foregroundColor(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 6)
            }

            FCXLDialogButtonBar(
                primaryTitle: L("convert.confirm"),
                primaryEnabled: changes && !steps.isEmpty
                    && (options.destination != .folder || !options.folder.isEmpty),
                primaryAction: { session.finish(options) },
                destructive: options.destination == .replace,
                cancelAction: { session.cancel() })
        }
        .frame(minWidth: 620, minHeight: 560)
        .onAppear {
            for path in paths {
                sizes[path] = ImageConversionService.pixelSize(of: path)
                if let type = ImageConversionService.type(of: path) { types.insert(type) }
            }
            rebuild()
            // Страницы после первой читаются в стороне: у сотни сканов их тысячи, и окно на это
            // время замирало бы. Нужны они одному вопросу — меняет ли что-то уменьшение.
            let paths = paths
            Task.detached(priority: .userInitiated) {
                var later: [String: [CGSize]] = [:]
                for path in paths { later[path] = ImageConversionService.laterSizes(of: path) }
                let found = later
                await MainActor.run {
                    laterSizes = found
                    rebuild()
                }
            }
        }
    }

    /// "1200 × 600 → 600 × 300" — or just the size, when it is left alone. A quarter turn
    /// swaps the sides, so it shows up here too.
    private func line(for step: ImageConversionService.Step) -> String {
        let original = step.originalSize.map { "\(Int($0.width)) × \(Int($0.height))" } ?? "—"
        guard var new = step.newSize ?? (options.turn.swapsSides ? step.originalSize : nil) else {
            return original
        }
        if options.turn.swapsSides { new = CGSize(width: new.height, height: new.width) }
        return "\(original) → \(Int(new.width)) × \(Int(new.height))"
    }

    private func number(_ value: Binding<Int>, placeholder: String, zeroIsEmpty: Bool = false) -> some View {
        FCXLDialogTextField(
            text: Binding(get: { zeroIsEmpty && value.wrappedValue == 0 ? "" : String(value.wrappedValue) },
                          set: {
                              value.wrappedValue = Int($0.filter(\.isNumber)) ?? 0
                              rebuild()
                          }),
            placeholder: placeholder)
        .frame(width: 80)
    }

    private func note(_ key: String) -> some View {
        Text(L(key))
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func place(_ path: String) -> some View {
        Text((path as NSString).abbreviatingWithTildeInPath)
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(path)
    }

    private func destinationChanged() {
        if options.destination == .folder, options.folder.isEmpty {
            chooseFolder()
        } else {
            lastDestination = options.destination
            rebuild()
        }
    }

    private func chooseFolder() {
        fcxlPresentModal {
            if let picked = DialogService.shared.showFolderPicker(
                title: L("copy.selectFolder"),
                defaultPath: options.folder.isEmpty
                    ? paths.first.map { ($0 as NSString).deletingLastPathComponent } : options.folder) {
                options.folder = picked
            } else if options.folder.isEmpty {
                options.destination = lastDestination
            }
            lastDestination = options.destination
            rebuild()
        }
    }

    /// The plan follows every change of the settings — otherwise the list at the bottom would
    /// describe a batch nobody asked for any more.
    private func rebuild() {
        // The format changed and cannot hold these colours: back to the original's.
        if !depths.contains(options.depth) { options.depth = .same }
        steps = ImageConversionService.plan(paths: paths, options: options, sizeOf: { sizes[$0] },
                                            laterSizesOf: { laterSizes[$0] ?? [] })
    }
}

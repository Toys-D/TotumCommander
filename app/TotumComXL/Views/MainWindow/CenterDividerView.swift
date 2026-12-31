import SwiftUI

// MARK: - Quick Link model

struct QuickLink {
    let icon: String
    let label: String
    let short: String
    let path: String
}

// Прошитого списка больше нет: папки туннеля живут в TunnelStore, и человек
// правит их сам — правой кнопкой и перетаскиванием.

// MARK: - Шрифт подписей

/// Размер подписей туннеля — одна настройка на все кнопки и строку процентов наверху.
enum TunnelLabelFont {
    static let defaultsKey = "dividerLabelFontSize"
    static let defaultSize: Double = 8
    static let range: ClosedRange<Double> = 7...14
    /// В широком туннеле значок и подпись стоят в строку, места больше — подпись на 3 pt
    /// крупнее, как было всегда (8 под значком, 11 в строку).
    static let rowExtra: CGFloat = 3

    /// Подписи не показываются (выключены или туннель для них узок) — настройка не
    /// действует: ползунок в настройках погашен, строка процентов обычного размера.
    static func size(_ stored: Double, row: Bool = false, labelsShown: Bool = true) -> CGFloat {
        let base = labelsShown && stored.isFinite
            ? min(max(stored, range.lowerBound), range.upperBound) : defaultSize
        return CGFloat(base) + (row ? rowExtra : 0)
    }

    /// Строка процентов в узком туннеле сжимается, чтобы влезть, но не мельче, чем
    /// сжималась при обычном размере (8 pt × 0.7), — крупный шрифт не режет её на «50.0 / 5…».
    static func readoutMinimumScale(_ size: CGFloat) -> CGFloat {
        min(1, CGFloat(defaultSize) * 0.7 / max(size, 1))
    }
}

// MARK: - DividerButtonView

struct DividerButtonView: View {

    /// Что кнопка сообщает туннелю, когда её тащат: где мышь (по вертикали, в координатах
    /// туннеля) и что отпустили.
    enum ReorderPhase {
        case moved(CGFloat)
        case ended
    }

    let icon: String
    let tooltip: String
    var subtitle: String? = nil
    var isActive: Bool = false
    /// A wide tunnel reads as a list: icon and name side by side, like a menu row. A narrow
    /// one stacks them, the way it always has. The tunnel decides — it knows its own width.
    var horizontal: Bool = false
    /// Кнопку можно тащить: зажал и повёл — она едет. nil — кнопка стоит на месте.
    var onReorder: ((ReorderPhase) -> Void)? = nil
    /// Призрак под курсором: цветом акцента, крупнее, с тенью — видно, что взято в руку.
    var lifted: Bool = false
    /// Цвет значка. nil — серый, как подпись (цвета выключены или «Без цвета»).
    var tint: Color? = nil
    /// Размер значка и вид: цветной рисунок или цветная плитка.
    var look: TunnelIconLook = .standard
    let action: () -> Void

    init(icon: String, tooltip: String, subtitle: String? = nil, isActive: Bool = false,
         horizontal: Bool = false, onReorder: ((ReorderPhase) -> Void)? = nil,
         lifted: Bool = false, tint: Color? = nil, look: TunnelIconLook = .standard,
         action: @escaping () -> Void) {
        self.icon = icon
        self.tooltip = tooltip
        self.subtitle = subtitle
        self.isActive = isActive
        self.horizontal = horizontal
        self.onReorder = onReorder
        self.lifted = lifted
        self.tint = tint
        self.look = look
        self.action = action
    }
    /// Отступ строки слева: туннель ставит столбик кнопок по своей середине.
    @Environment(\.tunnelRowInset) private var rowInset
    @State private var isHovered = false
    @State private var isDragging = false
    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex: String = ""
    private var accent: Color { PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple) }
    @AppStorage(TunnelLabelFont.defaultsKey) private var labelFontSize: Double = TunnelLabelFont.defaultSize

    /// Нажатие — свой жест, а не Button: у Button на macOS щелчок и перетаскивание не
    /// уживаются (после протяжки он всё равно срабатывает, как будто щёлкнули).
    /// Отпустили, не сдвинув, — щелчок; повели — перетаскивание, и щелчка не будет.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(CenterDividerView.spaceName))
            .onChanged { value in
                guard onReorder != nil else { return }
                if !isDragging, abs(value.translation.height) > 5 { isDragging = true }
                if isDragging { onReorder?(.moved(value.location.y)) }
            }
            .onEnded { value in
                if isDragging {
                    isDragging = false
                    onReorder?(.ended)
                    return
                }
                if abs(value.translation.width) < 6, abs(value.translation.height) < 6 {
                    action()
                }
            }
    }

    /// «Вы здесь» — значок жирнее и чуть крупнее, без рамок и плашек. Одним цветом не
    /// обойтись: у серо-синего акцента значок в нём неотличим от обычного серого.
    ///
    /// Цветной значок держит свой цвет и под мышью: акцентом загорается подпись. Плитка
    /// «вы здесь» — с каймой цвета акцента.
    @ViewBuilder
    private var iconView: some View {
        let weight: Font.Weight = isActive ? .bold : .medium
        if look.style == .tile, let tint {
            let corner = look.boxSide * 0.26
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(tint)
                .overlay(
                    Image(systemName: icon)
                        .font(.system(size: look.glyphSize, weight: weight))
                        .foregroundStyle(.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: corner + 2, style: .continuous)
                        .strokeBorder(accent, lineWidth: isActive ? 1.5 : 0)
                        .padding(-2.5)
                )
                .frame(width: look.boxSide, height: look.boxSide)
        } else {
            let glyph = Image(systemName: icon)
                .font(.system(size: look.glyphSize + (isActive ? 2 : 0), weight: weight))
                .frame(width: look.boxSide, height: (look.size * 1.3).rounded())
            if let tint {
                glyph.foregroundStyle(tint)
            } else {
                glyph
            }
        }
    }

    var body: some View {
        Group {
            Group {
                if horizontal, let subtitle {
                    HStack(spacing: TunnelWidth.rowSpacing) {
                        iconView
                        Text(subtitle)
                            .font(.system(size: TunnelLabelFont.size(labelFontSize, row: true)))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, rowInset)
                    // Справа — обычное поле: место имени нужнее пустоты (под мышью оно крупнее).
                    .padding(.trailing, TunnelWidth.rowPadding)
                } else {
                    VStack(spacing: 1) {
                        iconView
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: TunnelLabelFont.size(labelFontSize)))
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 22)
            // Где человек стоит сейчас — подпись акцентом и чуть крупнее, но слабее, чем под
            // мышью: подсказка «вы здесь», а не вторая кнопка.
            .foregroundStyle(isHovered || lifted || isActive ? accent : Color.secondary)
            .scaleEffect(isHovered || lifted ? 1.15 : 1.0)
            .shadow(color: .black.opacity(lifted ? 0.35 : 0), radius: 4, y: 2)
            .contentShape(Rectangle())
            .animation(.easeInOut(duration: 0.15), value: isHovered)
            .animation(.easeInOut(duration: 0.2), value: isActive)
        }
        .gesture(press)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

/// «Fn» внизу туннеля. Отдельным видом — чтобы переключение перерисовывало одну кнопку, а не
/// весь туннель. Включён — под кнопкой плашка цвета акцента, как у «Fn» в нижней полосе окна:
/// одного цвета значка мало, у серо-синего акцента он неотличим от обычного серого.
private struct TunnelFnButton: View {
    @ObservedObject var mode: FKeyModeManager
    let subtitle: String?
    let horizontal: Bool
    let look: TunnelIconLook
    let accent: Color

    var body: some View {
        DividerButtonView(icon: "fn", tooltip: L(mode.isEnabled ? "fn.tooltip.on" : "fn.tooltip.off"),
                          subtitle: subtitle, isActive: mode.isEnabled, horizontal: horizontal, look: look) {
            mode.toggle()
        }
        .background {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(accent.opacity(mode.isEnabled ? 0.18 : 0))
                .padding(.horizontal, 4)
        }
        .accessibilityLabel(L("tunnel.fn"))
        .accessibilityAddTraits(mode.isEnabled ? .isSelected : [])
    }
}

private struct TunnelRowInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = TunnelWidth.rowPadding
}

private extension EnvironmentValues {
    /// Один на все кнопки туннеля — чтобы значки стояли в одной колонке.
    var tunnelRowInset: CGFloat {
        get { self[TunnelRowInsetKey.self] }
        set { self[TunnelRowInsetKey.self] = newValue }
    }
}

/// Высота, которую туннелю дал контейнер.
private struct TunnelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Рамки кнопок туннеля в его координатах — чтобы знать, где чьё место.
private struct TunnelFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private extension View {
    /// Кнопка отчитывается о своей рамке в координатах туннеля.
    func reportsTunnelFrame(id: String) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: TunnelFramesKey.self,
                                   value: [id: geo.frame(in: .named(CenterDividerView.spaceName))])
        })
    }
}

// MARK: - CenterDividerView

struct CenterDividerView: View {
    @State private var networkAnchor = MenuAnchorBox()
    /// The queue drops out of its own button — the same popover manner as the network menu.
    /// A separate floating window was one more window to find, move and lose.
    @State private var showQueuePopover = false
    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var dividerAccentHex: String = ""
    private var dividerAccent: Color {
        PanelAppearanceSettings.swiftUIColor(from: dividerAccentHex, fallback: .purple)
    }
    let activePanelPath: String
    let isLeftPanelActive: Bool
    let splitRatio: CGFloat
    let onSwap: () -> Void
    let onCopy: () -> Void
    let onMove: () -> Void
    let onDelete: () -> Void
    let onMkdir: () -> Void
    let onView: () -> Void
    let onEdit: () -> Void
    let onQuickLink: (String) -> Void
    var onNetwork: (() -> Void)? = nil
    var onLocalNetwork: (() -> Void)? = nil
    /// Finder-style "Connect to Server" — same entry the drive bar's globe offers.
    /// Declared last so the existing call site's argument order stays valid.
    var onConnectNetworkDriveAction: (() -> Void)? = nil
    var queueVM: OperationQueueViewModel? = nil
    var onShowQueuePanel: (() -> Void)? = nil
    /// Меню туннеля (пропорции, обмен панелей) — теперь общее контекстное меню вида,
    /// а не перехват правого клика на подлёте: перехват съедал и меню папок с операциями.
    var onSetRatio: ((CGFloat) -> Void)? = nil
    var onSyncLeftToRight: (() -> Void)? = nil
    var onSyncRightToLeft: (() -> Void)? = nil
    /// Показать меню «Ещё» — AppKit-меню со значками, всплывающее у курсора.
    var onPopUpMenu: ((NSMenu) -> Void)? = nil
    /// Туннель одной панели (выдвижной): без обмена панелей и пропорций.
    var singlePanel: Bool = false
    /// «Fn» и «Терминал» у нижнего края: у выдвижной панели нет нижней полосы, где они стоят
    /// в главном окне.
    var bottomButtons: Bool = false
    var onTerminal: (() -> Void)? = nil
    var onTerminalPlacement: ((TerminalPlacement) -> Void)? = nil
    /// Чей режим Fn показывает кнопка.
    var keyMode: FKeyModeManager = .shared
    @State private var terminalAnchor = MenuAnchorBox()
    @AppStorage(TerminalPlacement.defaultsKey) private var terminalPlacement: String = "ask"

    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex: String = ""
    private var accent: Color { PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple) }

    /// Папки и операции этого туннеля: у главного окна и у выдвижной панели они разные.
    @ObservedObject var tunnel: TunnelStore = .shared

    /// Имя координатного пространства туннеля: в нём меряются рамки кнопок и движение мыши.
    static let spaceName = "tunnel"
    @State private var frames: [String: CGRect] = [:]
    @State private var reorder: TunnelReorder?
    /// Высота, которую туннелю дал контейнер, — от неё считается, сколько кнопок влезает.
    @State private var tunnelHeight: CGFloat = 0
    /// Бросок папки извне: AppKit ведёт точку, вид рисует черту там, куда она встанет.
    @ObservedObject var drop: TunnelDropState = TunnelDropState()

    @AppStorage(TunnelWidth.defaultsKey) private var storedWidth: Double = Double(TunnelWidth.standard)
    /// Ширина на экране: пока край тянут или окно узкое, она не та, что в настройках.
    @ObservedObject var width: TunnelWidthState = TunnelWidthState()
    private var tunnelWidth: CGFloat { width.shown ?? CGFloat(storedWidth) }
    @AppStorage("dividerShowLabels") private var dividerShowLabels: Bool = true
    @AppStorage("dividerIconSpacing") private var dividerIconSpacing: Double = 2
    @AppStorage("dividerOffsetY") private var dividerOffsetY: Double = 0
    @AppStorage("dividerShowQuickLinks") private var dividerShowQuickLinks: Bool = true
    @AppStorage("dividerBorderOpacity") private var dividerBorderOpacity: Double = 0.15
    @AppStorage("dividerBorderWidth") private var dividerBorderWidth: Double = 1
    // Цвет каймы зависит от фона туннеля и цвета заголовка этой темы — перерисовать, когда они
    // меняются или меняется сама тема.
    @AppStorage(PanelAppearanceSettings.interfaceColorHexLightKey) private var interfaceLightHex = ""
    @AppStorage(PanelAppearanceSettings.interfaceColorHexDarkKey) private var interfaceDarkHex = ""
    @AppStorage(PanelAppearanceSettings.titlebarColorHexLightKey) private var titlebarLightHex = ""
    @AppStorage(PanelAppearanceSettings.titlebarColorHexDarkKey) private var titlebarDarkHex = ""
    @Environment(\.colorScheme) private var colorScheme

    /// Кайма по краям туннеля (TunnelBorder): на светлом фоне — цветом заголовка этой темы.
    private var borderColor: Color {
        _ = colorScheme
        let dark = PanelAppearanceSettings.isDarkAppearance
        let background = TunnelBorder.resolved(PanelAppearanceSettings.interfaceNSColor(dark: dark), dark: dark)
        return Color(nsColor: TunnelBorder.color(background: background,
                                                 titlebar: PanelAppearanceSettings.titlebarNSColor(dark: dark),
                                                 opacity: dividerBorderOpacity))
    }
    @AppStorage("quickLinksGap") private var quickLinksGap: Double = 12
    @AppStorage(TunnelLabelFont.defaultsKey) private var labelFontSize: Double = TunnelLabelFont.defaultSize
    @AppStorage(TunnelIconTint.coloredKey) private var iconsColored: Bool = true
    @AppStorage(TunnelIconLook.styleKey) private var iconStyleRaw: String = TunnelIconLook.Style.glyph.rawValue
    @AppStorage(TunnelIconLook.sizeKey) private var iconSize: Double = TunnelIconLook.defaultSize

    /// Размер и вид значков: плитка шире туннеля не бывает.
    private var iconLook: TunnelIconLook {
        TunnelIconLook(size: CGFloat(TunnelIconLook.clampedSize(iconSize)),
                       style: TunnelIconLook.Style(rawValue: iconStyleRaw) ?? .glyph,
                       maxBox: tunnelWidth - 8)
    }

    private func folderTint(_ folder: TunnelStore.Folder) -> Color? {
        TunnelIconTint.resolve(stored: folder.color, colored: iconsColored)
            .map { Color(nsColor: $0.color) }
    }

    private func actionTint(_ action: TunnelStore.Action) -> Color? {
        TunnelIconTint.resolve(stored: action.color, colored: iconsColored)
            .map { Color(nsColor: $0.color) }
    }

    private enum LabelMode {
        case full, short, none
    }

    private var effectiveLabelMode: LabelMode {
        guard dividerShowLabels else { return .none }
        if tunnelWidth >= 46 { return .full }
        if tunnelWidth >= 40 { return .short }
        return .none
    }

    /// Wide enough for "icon — name" in one line: the row layout. The threshold is where the
    /// longest label here plus the icon stops being cramped.
    private var rowLayout: Bool {
        guard dividerShowLabels, tunnelWidth >= 100 else { return false }
        return tunnelWidth >= TunnelWidth.rowThreshold(labels: rowLabels,
                                                       fontSize: TunnelLabelFont.size(labelFontSize, row: true),
                                                       iconBox: iconLook.boxSide)
    }

    /// Все имена, которые могут встать строками, — и те, что сейчас под «Ещё»: иначе столбик
    /// сдвигался бы вбок от одной лишь высоты окна.
    private var rowLabels: [String] {
        var labels = tunnel.actions.map(\.label)
        if dividerShowQuickLinks { labels += tunnel.folders.map(\.label) + [L("quickLink.network")] }
        if bottomButtons { labels += [L("tunnel.fn"), L("terminal.title")] }
        return labels
    }

    private var rowInset: CGFloat {
        guard rowLayout else { return TunnelWidth.rowPadding }
        return TunnelWidth.rowInset(labels: rowLabels, width: tunnelWidth,
                                    fontSize: TunnelLabelFont.size(labelFontSize, row: true),
                                    iconBox: iconLook.boxSide)
    }

    private func labelText(_ full: String, short: String, mode: LabelMode) -> String? {
        switch mode {
        case .full: return full
        case .short: return short
        case .none: return nil
        }
    }

    /// Пропорции и обмен панелей — то, что раньше жило в перехваченном правом клике.
    // MARK: - Туннель: операции

    /// Стрелка «переместить» смотрит в сторону соседней панели — как смотрела всегда.
    private func actionIcon(for action: TunnelStore.Action) -> String {
        guard action.key == "builtin:move" else { return action.icon }
        return isLeftPanelActive ? "arrow.right" : "arrow.left"
    }

    private func actionTooltip(for action: TunnelStore.Action) -> String {
        if let builtin = TunnelStore.builtinActions[action.key] { return L(builtin.help) }
        return action.label
    }

    private func run(_ action: TunnelStore.Action) {
        switch action.key {
        case "builtin:copy": onCopy()
        case "builtin:move": onMove()
        case "builtin:delete": onDelete()
        case "builtin:mkdir": onMkdir()
        case "builtin:view": onView()
        case "builtin:edit": onEdit()
        default:
            // Команда меню — исполняется ровно так, как выбор её в меню: тем же пунктом,
            // с теми же проверками. Ключ — «Группа▸Название», как её знает палитра.
            let body = String(action.key.dropFirst("menu:".count))
            guard let split = body.range(of: "▸") else { return }
            let group = String(body[..<split.lowerBound])
            let title = String(body[split.upperBound...])
            if let command = CommandRegistry.commands()
                .first(where: { $0.group == group && $0.title == title }) {
                CommandRegistry.run(command)
            }
        }
    }

    var body: some View {
        let labelMode = effectiveLabelMode

        // Туннель никогда не выходит за свои границы: основа — пустой прямоугольник ровно в
        // размер, который дал контейнер; кнопки лежат поверх него от верхнего края, а что не
        // влезло — уходит в «Ещё» и в крайнем случае режется по рамке. Раньше высоту задавала
        // сама стопка кнопок, и при низком окне она рисовалась поверх панели инструментов.
        Color.clear
            .background(GeometryReader { geo in
                Color.clear.preference(key: TunnelHeightKey.self, value: geo.size.height)
            })
            .overlay(alignment: .top) {
                stack(labelMode: labelMode).padding(.bottom, bottomBlockHeight)
            }
            .overlay(alignment: .bottom) {
                if bottomButtons { bottomBlock(labelMode: labelMode) }
            }
            .frame(width: tunnelWidth)
            .overlay(alignment: .leading) {
                borderColor.frame(width: dividerBorderWidth)
            }
            .overlay(alignment: .trailing) {
                borderColor.frame(width: dividerBorderWidth)
            }
            // Правая кнопка — у AppKit (TunnelDropHostingView.menu(for:)): SwiftUI-меню на
            // macOS значков не рисует, а меню туннеля со значками были всегда. Кто под
            // курсором — папка, операция или пустое место — решается по рамкам кнопок ниже.
            .contentShape(Rectangle())
            // OPAQUE: the tunnel used to be 0.5-translucent over the window background,
            // which looked identical while the window bg WAS the interface colour — but a
            // custom titlebar colour now owns the window bg and bled through. An opaque
            // interface fill renders exactly the same colour, independent of the window.
            .interfaceBackground()
            .clipped()
            .coordinateSpace(name: Self.spaceName)
            .onPreferenceChange(TunnelHeightKey.self) { tunnelHeight = $0 }
            .onPreferenceChange(TunnelFramesKey.self) { value in
                frames = value
                drop.folderSlots = visibleFolders.compactMap { value[$0.path] }
                drop.actionSlots = visibleActions.compactMap { value[$0.key] }
                drop.networkSlot = value[Self.networkID]
                drop.gap = CGFloat(dividerIconSpacing)
            }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    if let reorder { ghost(reorder, labelMode: labelMode) }
                    if let index = drop.insertionIndex,
                       let y = TunnelDrop.lineY(index: index, slots: drop.folderSlots, gap: drop.gap) {
                        Capsule().fill(accent)
                            .frame(width: max(tunnelWidth - 12, 8), height: 3)
                            .position(x: tunnelWidth / 2, y: y)
                            .allowsHitTesting(false)
                    }
                }
            }
            .focusEffectDisabled()
            .environment(\.tunnelRowInset, rowInset)
    }

    /// Стопка кнопок: шапка, папки, разделитель, операции — с «Ещё» там, где не влезло.
    @ViewBuilder
    private func stack(labelMode: LabelMode) -> some View {
        let spacing = CGFloat(dividerIconSpacing)
        VStack(spacing: spacing) {
            VStack(spacing: spacing) {
                Spacer().frame(maxHeight: 8)

                if !singlePanel {
                    DividerButtonView(icon: "arrow.left.arrow.right", tooltip: L("divider.swap"),
                                      look: iconLook) {
                        onSwap()
                    }
                    .accessibilityLabel(L("accessibility.swap_panels"))

                    let readoutSize = TunnelLabelFont.size(labelFontSize, labelsShown: labelMode != .none)
                    Text(TunnelWidth.ratioText(splitRatio, width: tunnelWidth, fontSize: readoutSize))
                        .font(.system(size: readoutSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(TunnelLabelFont.readoutMinimumScale(readoutSize))
                        // Высота — своя: стопка туннеля отдавала строке меньше нужного, и она при
                        // любом размере сжималась до предела. Сжиматься ей можно только по ширине.
                        .fixedSize(horizontal: false, vertical: true)
                }

                // The queue's own door, always in the tunnel. Two circling arrows with a clock
                // inside; when something is queued, the CLOCK gives its place to the count —
                // the icon itself answers "how many", no separate badge anywhere. Drawn a step
                // larger than the other tunnel buttons so the digit is legible at a glance.
                QueueTunnelButton(queueVM: queueVM, accent: accent, width: tunnelWidth) {
                    showQueuePopover.toggle()
                }
                .fcxlPopover(isPresented: $showQueuePopover, arrowEdge: .bottom) {
                    if let queueVM {
                        OperationQueuePanelContent(viewModel: queueVM)
                            .frame(width: 440, height: 340)
                            .modifier(EscapeClosesPopover { showQueuePopover = false })
                    }
                }
                .accessibilityLabel(L("queue.title"))

                // MARK: - Queue mini progress bars
                if let queueVM {
                    QueueMiniProgressView(queueVM: queueVM) {
                        showQueuePopover = true
                    }
                }
            }
            .reportsTunnelFrame(id: Self.topBlockID)

            Rectangle().fill(Color.clear).frame(maxHeight: .infinity).contentShape(Rectangle())

            if dividerOffsetY < 0 {
                Spacer().frame(maxHeight: max(-stackOffset, 0))
            }

            if dividerShowQuickLinks {
                VStack(spacing: spacing) {
                    ForEach(visibleFolders) { folder in
                        DividerButtonView(
                            icon: folder.icon,
                            tooltip: folder.label,
                            subtitle: labelText(folder.label, short: folder.shortLabel,
                                                mode: labelMode),
                            isActive: TunnelStore.marksCurrent(folder: folder.path,
                                                             panel: activePanelPath),
                            horizontal: rowLayout,
                            onReorder: { drag($0, section: .folders, id: folder.path) },
                            tint: folderTint(folder),
                            look: iconLook
                        ) {
                            onQuickLink(folder.path)
                        }
                        .accessibilityLabel(folder.label)
                        .opacity(reorder?.id == folder.path ? 0.25 : 1)
                        .reportsTunnelFrame(id: folder.path)
                    }

                    if plan.foldersHidden {
                        moreButton(labelMode: labelMode) { showMoreFolders() }
                    }

                    // Same LAN / FTP choice the drive bar's network icon offers — this
                    // button used to jump straight to FTP, silently dropping half the options.
                    if networkVisible {
                        DividerButtonView(icon: "network", tooltip: L("network.connectToServer"),
                                          subtitle: labelText(L("quickLink.network"), short: L("quickLink.short.network"), mode: labelMode),
                                          horizontal: rowLayout,
                                          tint: TunnelIconTint.resolve(stored: tunnel.networkColor,
                                                                       colored: iconsColored)
                                              .map { Color(nsColor: $0.color) },
                                          look: iconLook) {
                            ContextPopupMenuController.shared.show(networkMenu(), anchoredTo: networkAnchor.view,
                                                                   edge: .maxX)
                        }
                        .background(MenuAnchorProbe(networkAnchor))
                        .reportsTunnelFrame(id: Self.networkID)
                    }
                }
                VStack(spacing: 0) {
                    Spacer().frame(maxHeight: CGFloat(quickLinksGap))
                    Divider().padding(.horizontal, 4)
                    Spacer().frame(maxHeight: 4)
                }
                .reportsTunnelFrame(id: Self.midBlockID)
            } else {
                Spacer().frame(maxHeight: 4)
            }

            ForEach(visibleActions) { action in
                DividerButtonView(icon: actionIcon(for: action),
                                  tooltip: actionTooltip(for: action),
                                  subtitle: labelText(action.label, short: action.shortLabel,
                                                      mode: labelMode),
                                  horizontal: rowLayout,
                                  onReorder: { drag($0, section: .actions, id: action.key) },
                                  tint: actionTint(action),
                                  look: iconLook) {
                    run(action)
                }
                .accessibilityLabel(action.label)
                .opacity(reorder?.id == action.key ? 0.25 : 1)
                .reportsTunnelFrame(id: action.key)
            }

            if plan.actionsHidden {
                moreButton(labelMode: labelMode) { showMoreActions() }
            }

            if dividerOffsetY > 0 {
                Spacer().frame(maxHeight: max(stackOffset, 0))
            }

            Rectangle().fill(Color.clear).frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .frame(width: tunnelWidth)
    }

    // MARK: - Нижние кнопки

    /// Прижаты к нижнему краю и видны всегда: место под них отнимается у папок и операций.
    private func bottomBlock(labelMode: LabelMode) -> some View {
        VStack(spacing: CGFloat(dividerIconSpacing)) {
            Divider().padding(.horizontal, 4)
            TunnelFnButton(mode: keyMode,
                           subtitle: labelText(L("tunnel.fn"), short: L("tunnel.short.fn"), mode: labelMode),
                           horizontal: rowLayout, look: iconLook, accent: accent)
            DividerButtonView(icon: "terminal", tooltip: L("terminal.title") + " (Cmd+`)",
                              subtitle: labelText(L("terminal.title"), short: L("tunnel.short.terminal"),
                                                  mode: labelMode),
                              horizontal: rowLayout, look: iconLook) { terminalPressed() }
                .accessibilityLabel(L("terminal.title"))
                .background(MenuAnchorProbe(terminalAnchor))
        }
        .padding(.bottom, 6)
        .frame(width: tunnelWidth)
        .interfaceBackground()
        .reportsTunnelFrame(id: Self.bottomBlockID)
    }

    /// Как у кнопки в нижней полосе главного окна: «Спрашивать» — меню мест, иначе сразу.
    private func terminalPressed() {
        guard terminalPlacement == "ask" else {
            onTerminal?()
            return
        }
        ContextPopupMenuController.shared.show(
            TerminalPlacement.menu(singlePanel: singlePanel) { onTerminalPlacement?($0) },
            anchoredTo: terminalAnchor.view, edge: .maxX)
    }

    private var bottomBlockHeight: CGFloat {
        bottomButtons ? (frames[Self.bottomBlockID]?.height ?? 60) : 0
    }

    // MARK: - Когда не влезает

    static let bottomBlockID = "tunnel.bottom"
    static let topBlockID = "tunnel.top"
    static let midBlockID = "tunnel.mid"
    static let networkID = "tunnel.network"

    /// Меню «Сети» — одно и для щелчка по кнопке, и для правой кнопки по ней.
    /// Shared with the drive bar's globe button — see NetworkMenu.
    func networkMenu() -> NSMenu {
        NetworkMenu.build(onLocalNetwork: onLocalNetwork,
                          onConnectNetworkDrive: onConnectNetworkDriveAction,
                          onFTPDisk: onNetwork)
    }

    /// Сколько кнопок показать и на сколько сдвинуть стопку. И то и другое — из одной и
    /// той же измеренной высоты, поэтому между собой они не спорят: сначала место кнопкам,
    /// остаток — сдвигу.
    ///
    /// Считается из высоты контейнера и измеренных рамок: шапки, разделителя и одной
    /// кнопки — ни одна из них от самого расчёта не зависит, поэтому перерасчёт не
    /// зацикливается.
    private var measured: (plan: TunnelOverflow.Plan, offsetY: CGFloat) {
        let foldersNeed = dividerShowQuickLinks ? tunnel.folders.count + 1 : 0   // + «Сеть»
        let actionsNeed = tunnel.actions.count
        let wanted = CGFloat(dividerOffsetY)
        guard tunnelHeight > 0 else {
            return (.all(folders: foldersNeed, actions: actionsNeed), wanted)
        }
        let spacing = CGFloat(dividerIconSpacing)
        let top = frames[Self.topBlockID]?.height ?? 80
        let mid = dividerShowQuickLinks ? (frames[Self.midBlockID]?.height ?? 20) : 4
        let blocks: Set<String> = [Self.topBlockID, Self.midBlockID, Self.bottomBlockID]
        let buttons = frames.filter { !blocks.contains($0.key) }
        let item = TunnelOverflow.itemHeight(measured: buttons.values.map(\.height),
                                             showsLabels: dividerShowLabels)
        let available = TunnelOverflow.available(tunnelHeight: tunnelHeight - bottomBlockHeight, topBlock: top,
                                                 midBlock: mid, hasOffset: wanted != 0,
                                                 spacing: spacing)
        let plan = TunnelOverflow.plan(available: available, itemHeight: item, spacing: spacing,
                                       folders: foldersNeed, actions: actionsNeed)
        let left = TunnelOverflow.leftover(available: available,
                                           shown: plan.folders + plan.actions,
                                           itemHeight: item, spacing: spacing)
        return (plan, TunnelOverflow.usableOffset(wanted, leftover: left))
    }

    private var plan: TunnelOverflow.Plan { measured.plan }

    /// Сдвиг стопки после проверки на место.
    private var stackOffset: CGFloat { measured.offsetY }

    private var visibleFolders: [TunnelStore.Folder] {
        guard plan.foldersHidden else { return tunnel.folders }
        // Одно место — «Ещё», одно — «Сеть»: папкам достаётся остальное.
        return Array(tunnel.folders.prefix(max(0, plan.folders - 2)))
    }

    private var networkVisible: Bool {
        dividerShowQuickLinks && (!plan.foldersHidden || plan.folders >= 2)
    }

    private var visibleActions: [TunnelStore.Action] {
        guard plan.actionsHidden else { return tunnel.actions }
        return Array(tunnel.actions.prefix(max(0, plan.actions - 1)))
    }

    private func moreButton(labelMode: LabelMode, action: @escaping () -> Void) -> some View {
        DividerButtonView(icon: "ellipsis.circle", tooltip: L("tunnel.more"),
                          subtitle: labelText(L("tunnel.more"), short: L("tunnel.more"), mode: labelMode),
                          horizontal: rowLayout, look: iconLook, action: action)
            .accessibilityLabel(L("tunnel.more"))
    }

    /// Спрятанные папки — списком; «Сеть», если не влезла, — тремя её пунктами.
    private func showMoreFolders() {
        let menu = NSMenu(title: "")
        for folder in tunnel.folders.dropFirst(visibleFolders.count) {
            menu.addStyledItem(title: folder.label, symbolName: folder.icon) { onQuickLink(folder.path) }
        }
        if !networkVisible {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addStyledItem(title: L("network.localNetwork"), symbolName: "network") { onLocalNetwork?() }
            menu.addStyledItem(title: L("network.connectDrive"), symbolName: "externaldrive.connected.to.line.below") {
                onConnectNetworkDriveAction?()
            }
            menu.addStyledItem(title: L("network.connectToServer"), symbolName: "globe") { onNetwork?() }
        }
        menu.applyAccentStyle()
        onPopUpMenu?(menu)
    }

    private func showMoreActions() {
        let menu = NSMenu(title: "")
        for action in tunnel.actions.dropFirst(visibleActions.count) {
            menu.addStyledItem(title: action.label, symbolName: actionIcon(for: action)) { run(action) }
        }
        menu.applyAccentStyle()
        onPopUpMenu?(menu)
    }

    // MARK: - Перетаскивание кнопок

    /// Кнопку тащат. Первый сдвиг — захват: снимок мест части; дальше призрак идёт за
    /// мышью, а кнопка переставляется к ближайшему месту, соседи съезжают с анимацией.
    private func drag(_ phase: DividerButtonView.ReorderPhase,
                      section: TunnelReorder.Section, id: String) {
        switch phase {
        case .moved(let y):
            if reorder?.id != id {
                let ids = section == .folders ? visibleFolders.map(\.path)
                                              : visibleActions.map(\.key)
                reorder = TunnelReorder(section: section, id: id, ids: ids,
                                        frames: frames, mouseY: y)
            }
            guard var current = reorder else { return }
            current.follow(mouseY: y)
            reorder = current
            let target = current.targetIndex
            switch section {
            case .folders:
                guard tunnel.folders.firstIndex(where: { $0.path == id }) != target else { return }
                withAnimation(.easeInOut(duration: 0.15)) { tunnel.moveFolder(path: id, to: target) }
            case .actions:
                guard tunnel.actions.firstIndex(where: { $0.key == id }) != target else { return }
                withAnimation(.easeInOut(duration: 0.15)) { tunnel.moveAction(key: id, to: target) }
            }
        case .ended:
            withAnimation(.easeOut(duration: 0.15)) { reorder = nil }
        }
    }

    /// Призрак взятой кнопки: та же кнопка, только поднятая, и мышь сквозь неё проходит.
    @ViewBuilder
    private func ghost(_ reorder: TunnelReorder, labelMode: LabelMode) -> some View {
        let look: (icon: String, label: String, short: String, tint: Color?)? = {
            switch reorder.section {
            case .folders:
                return tunnel.folders.first { $0.path == reorder.id }
                    .map { ($0.icon, $0.label, $0.shortLabel, folderTint($0)) }
            case .actions:
                return tunnel.actions.first { $0.key == reorder.id }
                    .map { (actionIcon(for: $0), $0.label, $0.shortLabel, actionTint($0)) }
            }
        }()
        if let look {
            DividerButtonView(icon: look.icon, tooltip: "",
                              subtitle: labelText(look.label, short: look.short, mode: labelMode),
                              horizontal: rowLayout, lifted: true, tint: look.tint,
                              look: iconLook) {}
                .frame(width: tunnelWidth, height: reorder.slotHeight)
                .position(x: tunnelWidth / 2, y: reorder.ghostCenter)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Escape closes the queue popover

/// Escape takes the popover down. The panels own several key monitors of their own, and
/// NSPopover's built-in Esc handling loses to them — so the popover carries its OWN
/// listener, installed while it is open and removed with it: one owner, one removal, the
/// app-wide monitor lesson.
private struct EscapeClosesPopover: ViewModifier {
    let close: () -> Void
    /// В коробке, не в `@State` напрямую — иначе снятое не отпускалось (см. EventMonitorBox).
    @State private var monitor = EventMonitorBox()

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor.install(matching: .keyDown) { event in
                    if event.keyCode == 53 {   // Escape
                        close()
                        return nil
                    }
                    return event
                }
            }
            .onDisappear {
                monitor.remove()
            }
    }
}

// MARK: - Queue Tunnel Button

/// The queue's icon, after the user's own sketch: two arrows chasing each other in a
/// circle, a clock in the middle — "operations going around, waiting their turn". While
/// the queue holds something, the clock steps aside and the COUNT takes the centre, in the
/// accent colour; it breathes only while bytes actually move. Styled by hand to match
/// DividerButtonView (hover accent, gentle grow) — a stock control here would be a
/// stranger among the tunnel's own buttons.
private struct QueueTunnelButton: View {
    var queueVM: OperationQueueViewModel?
    let accent: Color
    /// Ширина туннеля: в самом узком значок сжимается, чтобы стрелки не резало краями.
    let width: CGFloat
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if let queueVM {
                    QueueTunnelArrows(queueVM: queueVM, accent: accent)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 19, weight: .semibold))
                }
                if let queueVM {
                    QueueTunnelCentre(queueVM: queueVM, accent: accent)
                } else {
                    Image(systemName: "clock")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .scaleEffect(min(1, max(width - 2, 1) / 28))
            .frame(maxWidth: .infinity)
            .frame(minHeight: 30)
            .foregroundStyle(isHovered ? accent : Color.secondary)
            .scaleEffect(isHovered ? 1.15 : 1.0)
            .contentShape(Rectangle())
            .animation(.easeInOut(duration: 0.15), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(L("queue.title"))
    }
}

/// В каком настроении очередь — и как выглядит её значок.
///
/// Три состояния, потому что «есть задачи» и «задачи идут» — разные вещи: очередь, стоящая
/// на паузе, не должна выглядеть работающей. Чистое перечисление, чтобы правило можно было
/// проверить без экрана.
enum QueueIconState: Equatable {
    /// Пусто — значок как был, серый и неподвижный.
    case idle
    /// Задачи есть, но ничего не движется: пауза или ожидание очереди.
    case waiting
    /// Байты идут прямо сейчас.
    case working

    static func of(activeCount: Int, isProcessing: Bool) -> QueueIconState {
        guard activeCount > 0 else { return .idle }
        return isProcessing ? .working : .waiting
    }

    var spins: Bool { self == .working }
}

/// Кружащие стрелки: пока очередь работает — крутятся и зеленеют, пока стоит с задачами —
/// янтарные и неподвижные, пусто — как были. Свой вид, потому что только он смотрит за
/// очередью: наведение на кнопку не должно зависеть от неё.
private struct QueueTunnelArrows: View {
    @ObservedObject var queueVM: OperationQueueViewModel
    let accent: Color
    @State private var spin = false
    /// Цвет имени под курсором — тот же, что горит на файле, когда на нём стоишь.
    /// Через @AppStorage, чтобы значок перекрасился сразу, как только его поменяли в
    /// настройках, и по теме: у светлой и тёмной он свой.
    @AppStorage(PanelAppearanceSettings.cursorNameColorHexKey) private var cursorNameHex: String = ""

    private var state: QueueIconState {
        QueueIconState.of(activeCount: queueVM.operations.filter(\.isActive).count,
                          isProcessing: queueVM.isProcessing)
    }

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(tint)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(state.spins
                       ? .linear(duration: 1.6).repeatForever(autoreverses: false)
                       : .easeOut(duration: 0.25),
                       value: spin)
            .animation(.easeInOut(duration: 0.3), value: state)
            .onAppear { spin = state.spins }
            .onChange(of: state) { newState in spin = newState.spins }
    }

    /// Цвет говорит сам: работа идёт — цветом имени под курсором, задачи ждут — янтарный,
    /// пусто — обычный серый.
    private var tint: Color {
        switch state {
        case .working: return accent
        case .waiting: return .orange
        case .idle:    return .secondary
        }
    }
}

/// The centre of the circling arrows: a clock while the queue is empty, the count while it
/// is not. Split out because only THIS part observes the view model — hovering the button
/// must not depend on the queue, and the queue must repaint only its own middle.
private struct QueueTunnelCentre: View {
    @ObservedObject var queueVM: OperationQueueViewModel
    let accent: Color
    @State private var pulse = false

    var body: some View {
        let count = queueVM.operations.filter(\.isActive).count
        if count > 0 {
            let working = queueVM.isProcessing
            Text("\(count)")
                .font(.system(size: count > 9 ? 8 : 10, weight: .heavy))
                .foregroundStyle(accent)
                .opacity(working && pulse ? 0.5 : 1.0)
                .help(String(format: L(working ? "queue.badge.tooltip" : "queue.badge.tooltip.idle"), count))
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                        pulse = true
                    }
                }
        } else {
            Image(systemName: "clock")
                .font(.system(size: 8, weight: .bold))
        }
    }
}

// MARK: - Queue Mini Progress Bars

private struct QueueMiniProgressView: View {
    @ObservedObject var queueVM: OperationQueueViewModel
    let onTap: () -> Void

    private static let maxVisible = 5

    var body: some View {
        let active = queueVM.operations.filter(\.isActive)

        if !active.isEmpty {
            let visible = Array(active.prefix(Self.maxVisible))
            let extra = active.count - visible.count

            VStack(spacing: 2) {
                ForEach(visible) { op in
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.white.opacity(0.1))
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(opColor(op.kind))
                                .frame(width: geo.size.width * max(0.02, op.progress))
                                .animation(.linear(duration: 0.3), value: op.progress)
                        }
                    }
                    .frame(height: 3)
                    .help("\(op.displayTitle) — \(Int(op.progress * 100))%")
                }
                if extra > 0 {
                    Text("+\(extra)")
                        .font(.system(size: 7, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 4)
            .contentShape(Rectangle())
            .onTapGesture { onTap() }
        }
    }

    private func opColor(_ kind: OperationKind) -> Color {
        switch kind {
        case .copy:           return .blue
        case .move:           return .orange
        case .delete:         return .red
        case .pack:           return .purple
        case .unpack:         return .green
        case .archiveDelete:  return .red
        case .archiveRename:  return .yellow
        case .archiveExtract: return .green
        case .remoteDownload: return .cyan
        case .remoteUpload:   return .cyan
        case .remoteDelete:   return .red
        case .multiRename:    return .orange
        }
    }
}

/// Кайма по краям туннеля — по фону, на котором она лежит.
///
/// Была всегда белой: на тёмном фоне её видно, а на светлом сером туннеля (у автора #DADADA)
/// белая полоса пропадала, и туннель не отделялся от панелей. Теперь на светлом фоне кайма —
/// цвет строки заголовка этой темы (грифельный #5A666F у автора), смешанный с фоном туннеля:
/// сплошной мягкий серый в тон программы — чистый цвет заголовка выделялся слишком, пополам с
/// фоном — тоже. Без своего цвета заголовка или если он сливается с фоном — серая из чёрного,
/// смешанного так же. На тёмном — белая, как была.
enum TunnelBorder {
    /// Доля цвета заголовка в кайме на светлом фоне; остальное — фон туннеля. Подобрано автором
    /// на глаз: 1,0 и 0,5 выделялись слишком.
    static let lightMix: CGFloat = 0.3

    static func color(background: NSColor, titlebar: NSColor?, opacity: Double) -> NSColor {
        if ContrastAppearance.isDark(background) {
            return NSColor.white.withAlphaComponent(CGFloat(opacity))
        }
        let ink = titlebar.flatMap { TitlebarButton.contrastRatio($0, background) >= 1.5 ? $0 : nil } ?? .black
        return mix(ink, into: background, amount: lightMix)
    }

    /// `amount` цвета `top` и остальное — `base`; сплошной цвет, без прозрачности.
    static func mix(_ top: NSColor, into base: NSColor, amount: CGFloat) -> NSColor {
        guard let t = top.usingColorSpace(.sRGB), let b = base.usingColorSpace(.sRGB) else { return top }
        func blend(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * amount + y * (1 - amount) }
        return NSColor(srgbRed: blend(t.redComponent, b.redComponent), green: blend(t.greenComponent, b.greenComponent),
                       blue: blend(t.blueComponent, b.blueComponent), alpha: 1)
    }

    /// Системный цвет (фон окна, если свой не задан) — в цифрах нужной темы.
    static func resolved(_ color: NSColor, dark: Bool) -> NSColor {
        var result = color
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.sRGB) ?? color
        }
        return result
    }
}

/// Черта цвета каймы туннеля (TunnelBorder): между панелями и нижней полосой кнопок. Системный
/// separatorColor брался один раз при создании — и в светлой теме это была тёмная полоса, а
/// после смены темы цвет не менялся вовсе. Эта черта рисует себя по нынешним теме и цветам.
final class TunnelBorderLine: NSView {
    private var observer: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        observeAppearance()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        observeAppearance()
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Цвета интерфейса и заголовка меняют в настройках — перерисоваться.
    private func observeAppearance() {
        observer = NotificationCenter.default.addObserver(forName: .fcxlAppearanceChanged, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Тот же цвет, что у каймы туннеля сейчас.
    static var currentColor: NSColor {
        let dark = PanelAppearanceSettings.isDarkAppearance
        let background = TunnelBorder.resolved(PanelAppearanceSettings.interfaceNSColor(dark: dark), dark: dark)
        let opacity = UserDefaults.standard.object(forKey: "dividerBorderOpacity") as? Double ?? 0.15
        return TunnelBorder.color(background: background, titlebar: PanelAppearanceSettings.titlebarNSColor(dark: dark),
                                  opacity: opacity)
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.currentColor.setFill()
        bounds.fill()
    }
}


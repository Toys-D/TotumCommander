import SwiftUI

/// Настройки ▸ Выдвижная панель: однопанельный Totum у края экрана по сочетанию клавиш.
struct SettingsDrawerView: View {
    /// Флаг общий с Totum — лежит в его настройках.
    @AppStorage(DrawerSettings.enabledKey, store: SharedDefaults.host) private var enabled = false
    @AppStorage(DrawerSettings.edgeKey) private var edgeRaw = DrawerEdge.right.rawValue
    @AppStorage(DrawerSettings.allSpacesKey) private var allSpaces = false
    @AppStorage(DrawerSettings.twoPanelsKey) private var twoPanels = false
    @AppStorage(DrawerSettings.hideOnOutsideClickKey) private var hideOnOutsideClick = false
    @AppStorage(DrawerSettings.rememberSizeKey) private var rememberSize = false
    @AppStorage(DrawerSettings.showTunnelKey) private var showTunnel = true
    @AppStorage(DrawerSettings.tunnelSideKey) private var tunnelSideRaw = DrawerTunnelSide.center.rawValue
    @AppStorage(DrawerSettings.fKeyButtonsKey) private var fKeyButtons = false
    @AppStorage(DrawerSettings.hotKeyKey) private var hotKeyRaw = DrawerHotKey.standard.storage
    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex = ""

    @State private var recording = false
    @State private var note: String?
    @State private var failure = DrawerController.shared.hotKeyFailure
    @State private var monitor = EventMonitorBox()

    private var accent: Color { PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple) }
    private var hotKey: DrawerHotKey { DrawerHotKey(storage: hotKeyRaw) ?? .standard }

    @State private var loginState = DrawerLoginItem.state
    @State private var loginFailure: String?

    var body: some View {
        if AppMode.isDrawer { drawerPage } else { commanderPage }
    }

    /// В настройках самого Totum: включить, выключить и открыть настройки панели. Всё
    /// остальное — в её собственном окне настроек: панель — отдельная программа.
    private var commanderPage: some View {
        Form {
            Section {
                Toggle(L("settings.drawer.enabled"), isOn: Binding(
                    get: { enabled },
                    set: { DrawerProgram.setEnabled($0) }
                ))
                .settingAnchor("settings.drawer.enabled")
                .disabled(!DrawerProgram.isInstalled)
                Text(L(DrawerProgram.isInstalled ? "settings.drawer.enabled.hint" : "settings.drawer.missing.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Button(L("drawer.menu.settings")) {
                    // Окно настроек Totum — модальное и держит всю программу; настройки панели
                    // открывает другая программа, так что это окно им не мешает.
                    DrawerProgram.showSettings()
                }
                .buttonStyle(FCXLToolbarButtonStyle())
                .disabled(!enabled || !DrawerProgram.isInstalled)
                .settingAnchor("drawer.menu.settings")
                Text(L("settings.drawer.own.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private var drawerPage: some View {
        Form {
            Section {
                Toggle(L("settings.drawer.enabled"), isOn: $enabled).settingAnchor("settings.drawer.enabled")
                Text(L("settings.drawer.enabled.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L("settings.drawer.login"), isOn: Binding(
                    get: { loginState != .off },
                    set: { wanted in
                        loginFailure = DrawerLoginItem.choose(wanted)
                        loginState = DrawerLoginItem.state
                    }
                ))
                .settingAnchor("settings.drawer.login")
                if let line = loginFailure ?? (loginState == .needsApproval ? L("settings.drawer.login.approve.hint") : nil) {
                    Text(line)
                        .font(.caption)
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section(L("settings.drawer.how")) {
                LabeledContent(L("settings.drawer.hotKey")) {
                    Button { recording ? stopRecording() : startRecording() } label: {
                        keyCap
                    }
                    .buttonStyle(.plain)
                    // Нажимается вся клавиша, а не только буквы на ней.
                    .contentShape(Rectangle())
                }
                .settingAnchor("settings.drawer.hotKey")
                if let line = note ?? failureText {
                    Text(line)
                        .font(.caption)
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L("settings.drawer.hotKey.hint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent(L("settings.drawer.edge")) {
                    FCXLDialogMenuPicker(items: DrawerEdge.allCases.map(\.rawValue), selection: $edgeRaw,
                                         title: { L(DrawerEdge(rawValue: $0)?.titleKey ?? $0) })
                }
                .settingAnchor("settings.drawer.edge")
                Toggle(L("settings.drawer.rememberSize"), isOn: $rememberSize)
                    .settingAnchor("settings.drawer.rememberSize")
                Text(L("settings.drawer.rememberSize.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L("settings.drawer.twoPanels"), isOn: $twoPanels).settingAnchor("settings.drawer.twoPanels")
                Toggle(L("settings.drawer.showTunnel"), isOn: $showTunnel).settingAnchor("settings.drawer.showTunnel")
                LabeledContent(L("settings.drawer.tunnelSide")) {
                    FCXLDialogMenuPicker(items: DrawerTunnelSide.allCases.map(\.rawValue), selection: $tunnelSideRaw,
                                         title: { L(DrawerTunnelSide(rawValue: $0)?.titleKey ?? $0) })
                }
                .settingAnchor("settings.drawer.tunnelSide")
                // Сторона — только у одной панели: у двух туннель всегда между ними.
                .disabled(!showTunnel || twoPanels)
                Text(L("settings.drawer.showTunnel.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L("settings.drawer.fKeyButtons"), isOn: $fKeyButtons)
                    .settingAnchor("settings.drawer.fKeyButtons")
                Text(L("settings.drawer.fKeyButtons.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L("settings.drawer.hideOnOutsideClick"), isOn: $hideOnOutsideClick)
                    .settingAnchor("settings.drawer.hideOnOutsideClick")
                Text(L("settings.drawer.hideOnOutsideClick.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L("settings.drawer.allSpaces"), isOn: $allSpaces).settingAnchor("settings.drawer.allSpaces")
                Text(L("settings.drawer.allSpaces.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!enabled)
            DrawerGesturesSection()
                .disabled(!enabled)
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: DrawerController.hotKeyFailureChanged)) { _ in
            failure = DrawerController.shared.hotKeyFailure
        }
        .onDisappear { stopRecording() }
    }

    private var failureText: String? {
        guard enabled, let failure else { return nil }
        return failure == .taken ? L("settings.drawer.hotKey.error.taken") : L("settings.drawer.hotKey.failed")
    }

    /// Сочетание в виде клавиши — так видно, что на него можно нажать.
    private var keyCap: some View {
        Text(recording ? L("settings.drawer.hotKey.press.hint") : hotKey.text)
            .font(.system(size: 13, weight: recording ? .regular : .medium))
            .foregroundStyle(recording ? accent : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minWidth: 120, minHeight: 24)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(recording ? accent.opacity(0.15) : Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(recording ? accent : Color.secondary.opacity(0.35), lineWidth: recording ? 1.5 : 1))
            .contentShape(Rectangle())
    }

    private func startRecording() {
        note = nil
        recording = true
        // Пока пишем новое, старое не должно срабатывать: нажатие ушло бы в панель, а не сюда.
        DrawerController.shared.suspendHotKey(true)
        monitor.remove()
        monitor.install(matching: .keyDown) { event in
            guard recording else { return event }
            if event.keyCode == 53, event.modifierFlags.intersection(DrawerHotKey.relevant).isEmpty {
                stopRecording()                       // Esc — передумал
                return nil
            }
            let pressed = DrawerHotKey(keyCode: event.keyCode, modifiers: event.modifierFlags)
            guard pressed.isAllowed else {
                note = L("settings.drawer.hotKey.error.notAllowed")
                return nil
            }
            hotKeyRaw = pressed.storage
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        guard recording else { return }
        recording = false
        monitor.remove()
        DrawerController.shared.suspendHotKey(false)
    }
}

/// Настройки выдвижной панели ▸ Жесты трекпада.
struct DrawerGesturesSection: View {
    @AppStorage(DrawerSettings.edgeSwipeKey) private var edgeSwipeRaw = DrawerGestureAction.none.rawValue
    @AppStorage(DrawerSettings.edgeExitHidesKey) private var edgeExitHides = false
    @State private var status: TrackpadGestures.Status
    /// Для проверки вида: показать заданное состояние, а не настоящее.
    private let fixedStatus: Bool

    init(status: TrackpadGestures.Status? = nil) {
        _status = State(initialValue: status ?? TrackpadGestures.shared.status)
        fixedStatus = status != nil
    }

    var body: some View {
        Section(L("settings.drawer.gestures")) {
            LabeledContent(L("settings.drawer.gesture.edgeSwipe")) {
                FCXLDialogMenuPicker(items: DrawerGestureAction.allCases.map(\.rawValue), selection: $edgeSwipeRaw,
                                     title: { L(DrawerGestureAction(rawValue: $0)?.titleKey ?? $0) })
            }
            .settingAnchor("settings.drawer.gesture.edgeSwipe")
            Text(L("settings.drawer.gesture.edgeSwipe.hint"))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if status == .needsAccess {
                Text(L("settings.drawer.gesture.needsAccess"))
                    .font(.caption)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("settings.drawer.gesture.allow")) { TrackpadGestures.shared.requestAccess() }
                    .buttonStyle(FCXLToolbarButtonStyle())
            } else if status == .noTrackpad {
                Text(L("settings.drawer.gesture.noTrackpad"))
                    .font(.caption)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(L("settings.drawer.gesture.edgeExit"), isOn: $edgeExitHides)
                .settingAnchor("settings.drawer.gesture.edgeExit")
            Text(L("settings.drawer.gesture.edgeExit.hint"))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: TrackpadGestures.statusChanged)) { _ in
            if !fixedStatus { status = TrackpadGestures.shared.status }
        }
        // Подключили Magic Trackpad — найдётся, когда откроют настройки.
        .onAppear { if !fixedStatus { TrackpadGestures.shared.rescan() } }
    }
}

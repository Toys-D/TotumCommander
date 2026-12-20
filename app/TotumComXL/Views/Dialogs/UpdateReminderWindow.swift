import AppKit
import SwiftUI

/// Окно «Вышла новая версия»: номер, что нового во всех пропущенных версиях и две кнопки.
/// «Установить» ставит обновление прямо здесь, ход виден в этом же окне; «Отмена» откладывает
/// напоминание на сутки (`UpdateReminder`). Установка — тот же `AppUpdater`, что у кнопки в
/// «Настройки ▸ Обновления»: подпись и сумма сверяются одинаково.
struct UpdateReminderView: View {
    let newer: [UpdateChecker.Release]
    let installed: String
    @ObservedObject var updater: AppUpdater
    let onCancel: () -> Void
    let onInstall: () -> Void

    init(newer: [UpdateChecker.Release], installed: String, updater: AppUpdater,
         onCancel: @escaping () -> Void, onInstall: @escaping () -> Void) {
        self.newer = newer
        self.installed = installed
        self.updater = updater
        self.onCancel = onCancel
        self.onInstall = onInstall
    }

    private var failed: Bool {
        if case .failed = updater.stage { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            FCXLDialogHeader(title: String(format: L("updates.reminder.title"), newer.first?.version ?? ""),
                             subtitle: String(format: L("updates.reminder.subtitle"), installed),
                             icon: "arrow.down.circle",
                             iconColor: PanelAppearanceSettings.accentColor,
                             iconBusy: updater.isBusy)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(newer, id: \.version) { ReleaseNotesView(release: $0) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            status
            FCXLDialogButtonBar(primaryTitle: failed ? L("updates.retry") : L("updates.reminder.install"),
                                primaryEnabled: !updater.isBusy,
                                primaryAction: onInstall,
                                cancelAction: onCancel)
        }
        .tint(PanelAppearanceSettings.accentColor)
        .focusEffectDisabled()
        .onExitCommand(perform: onCancel)
    }

    /// Ход установки между заметками и кнопками; в покое строки нет.
    @ViewBuilder private var status: some View {
        switch updater.stage {
        case .idle:
            EmptyView()
        case .downloading(let fraction):
            statusBox {
                Text(String(format: L("updates.stage.downloading"), Int((fraction * 100).rounded())))
                    .foregroundStyle(.secondary).monospacedDigit()
                ProgressView(value: fraction).progressViewStyle(.linear)
            }
        case .verifying, .installing, .relaunching:
            statusBox {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(stageTitle).foregroundStyle(.secondary)
                }
            }
        case .failed(let message):
            statusBox {
                Text(message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let latest = newer.first { ReleasePageLink(release: latest) }
            }
        }
    }

    private func statusBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) { content() }
            .font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
    }

    private var stageTitle: String {
        switch updater.stage {
        case .verifying: return L("updates.stage.verifying")
        case .installing: return L("updates.stage.installing")
        case .relaunching: return L("updates.stage.relaunching")
        default: return ""
        }
    }
}

/// Когда показать окно «Вышла новая версия» — и само окно.
///
/// Решает по трём поводам: проверка нашла другую версию, человек вернулся в программу, прошёл
/// час. Окно не выскакивает поверх чужой программы, другого вопроса или идущего обновления,
/// и второе поверх первого не открывается. Любое закрытие — «Отмена»: срок на сутки.
@MainActor
final class UpdateReminderPresenter: NSObject, NSWindowDelegate {
    static let shared = UpdateReminderPresenter()

    static let size = NSSize(width: 520, height: 560)

    private var panel: NSPanel?
    private var shownRelease: UpdateChecker.Release?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    static func mayPresent(due: Bool, appActive: Bool, otherDialogOpen: Bool,
                           updaterBusy: Bool, alreadyShown: Bool) -> Bool {
        due && appActive && !otherDialogOpen && !updaterBusy && !alreadyShown
    }

    enum CloseAction: Equatable { case close, stopDownload, keepOpen }

    /// Что делает закрытие окна — «Отмена», ⎋ или ⌘W одинаково. Пока качается — остановить
    /// загрузку, окно остаётся; пока сверяется или ставится — не бросать на полпути; иначе закрыть.
    static func closeAction(for stage: AppUpdater.Stage) -> CloseAction {
        switch stage {
        case .downloading: return .stopDownload
        case .verifying, .installing, .relaunching: return .keepOpen
        case .idle, .failed: return .close
        }
    }

    /// Начать следить. Вызывается один раз, после первой проверки обновлений.
    func start() {
        guard observers.isEmpty else { return }
        for name in [Notification.Name.fcxlUpdateAvailabilityChanged, NSApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in UpdateReminderPresenter.shared.considerShowing() }
            })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in UpdateReminderPresenter.shared.considerShowing() }
        }
        considerShowing()
    }

    func considerShowing(now: Date = Date()) {
        let release = UpdateChecker.shared.available
        let otherDialog = NSApp.modalWindow != nil
            || NSApp.windows.contains { $0.isVisible && $0.attachedSheet != nil }
        guard let release,
              Self.mayPresent(due: UpdateReminder.isDue(release, defaults: .standard, now: now),
                              appActive: NSApp.isActive, otherDialogOpen: otherDialog,
                              updaterBusy: AppUpdater.shared.isBusy, alreadyShown: panel != nil)
        else { return }
        show(release)
    }

    private func show(_ release: UpdateChecker.Release) {
        shownRelease = release
        let checker = UpdateChecker.shared
        let view = UpdateReminderView(newer: checker.newer.isEmpty ? [release] : checker.newer,
                                      installed: UpdateChecker.currentVersion(),
                                      updater: AppUpdater.shared,
                                      onCancel: { [weak self] in self?.cancelPressed() },
                                      onInstall: { [weak self] in self?.installPressed() })
        let hosting = NSHostingController(rootView: view)
        // Размер окна задаёт AppKit, как у остальных диалогов программы.
        hosting.sizingOptions = []
        let panel = UpdateReminderPanel(contentViewController: hosting)
        panel.styleMask = [.titled, .closable, .utilityWindow, .fullSizeContentView]
        panel.title = String(format: L("updates.reminder.title"), release.version)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .normal
        panel.delegate = self
        panel.setContentSize(Self.size)
        panel.contentView?.layoutSubtreeIfNeeded()
        // Прозрачный заголовок всё равно отнимает место сверху — окно подрастает на него, как
        // в `FCXLDialog.runModal`, чтобы кнопки внизу остались полной высоты.
        let inset = panel.contentView?.safeAreaInsets.top ?? 0
        if inset > 0 {
            panel.setContentSize(NSSize(width: Self.size.width, height: Self.size.height + inset))
            panel.contentView?.layoutSubtreeIfNeeded()
        }
        SettingsWindowAnimator.centerOnScreen(panel)
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func installPressed() {
        guard let release = shownRelease else { return }
        if case .failed = AppUpdater.shared.stage { AppUpdater.shared.reset() }
        AppUpdater.shared.start(release)
    }

    private func cancelPressed() {
        guard let panel, windowShouldClose(panel) else { return }
        panel.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        switch Self.closeAction(for: AppUpdater.shared.stage) {
        case .close: return true
        case .stopDownload: AppUpdater.shared.cancel(); return false
        case .keepOpen: return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let release = shownRelease {
            UpdateReminder.snoozeNow(release, defaults: .standard, now: Date())
        }
        panel = nil
        shownRelease = nil
    }
}

/// ⌘W закрывает окно, а не вкладку в главном окне за ним: меню программы получило бы
/// нажатие раньше, чем это окно. Клавиша узнаётся по месту (13 — W), как в редакторе:
/// на русской раскладке она даёт «ц».
final class UpdateReminderPanel: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.keyCode == 13 {
            // Как кнопка закрытия: окно спрашивает разрешения у того, кто его показал.
            if delegate?.windowShouldClose?(self) ?? true { close() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

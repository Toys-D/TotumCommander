import Foundation

/// «Показывать скрытые файлы» — одна настройка на программу, а у окна своя копия: её держат
/// панели и кнопка-глаз в заголовке.
///
/// Окно узнавало о настройке только при запуске и от глаза. Флажок в Настройках ▸ Основные
/// и «Сбросить раздел» меняли одну запись: на странице «выкл», а панели показывали скрытые и
/// глаз горел; следующий щелчок по глазу считал от устаревшей копии. Этот наблюдатель следит
/// за записью и зовёт окно, когда она разошлась с его копией, — тем же путём, что глаз.
@MainActor
final class HiddenFilesSetting {
    nonisolated static let key = "showHiddenFiles"

    /// Что записано. Записи нет — скрытые не показываются.
    nonisolated static func stored(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? false
    }

    private let defaults: UserDefaults
    private let current: () -> Bool
    private let apply: (Bool) -> Void
    private var observer: NSObjectProtocol?

    /// `current` — копия окна, `apply` — показать или спрятать скрытые в окне.
    init(defaults: UserDefaults = .standard, current: @escaping () -> Bool,
         apply: @escaping (Bool) -> Void) {
        self.defaults = defaults
        self.current = current
        self.apply = apply
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Запись разошлась с копией окна — окно идёт за записью. Совпадает — ничего: так и
    /// после щелчка по глазу, который меняет обе сам.
    private func follow() {
        let wanted = Self.stored(in: defaults)
        if wanted != current() { apply(wanted) }
    }
}

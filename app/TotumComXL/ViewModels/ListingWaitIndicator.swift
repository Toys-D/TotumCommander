import Foundation

/// Ожидание списка папки с сети, видимое человеку.
///
/// Папку сетевого тома панель показывает сразу готовой — со сведениями, — и пока сервер
/// отвечает, на экране остаётся прежняя папка: щелчок выглядел так, будто ничего не
/// произошло. Короткое ожидание не показывается, чтобы кружок не мигал на каждой быстрой
/// папке. Ждут одно чтение — последнее начатое: конец прежнего, перебитого следующим
/// щелчком, ожидания не снимает.
@MainActor
final class ListingWaitIndicator {
    static let defaultDelay: TimeInterval = 0.3

    /// Сколько ждать молча, прежде чем показать. 0 — показать сразу.
    var delay: TimeInterval
    /// Зовётся, когда показ начинается или кончается.
    var onChange: ((Bool) -> Void)?
    private(set) var isShowing = false
    private(set) var pending: UUID?

    init(delay: TimeInterval = ListingWaitIndicator.defaultDelay) {
        self.delay = delay
    }

    /// Чтение `id` началось. Уже идущий показ продолжается: человек щёлкнул следующую папку,
    /// не дождавшись прежней, — ожидание для него одно.
    func begin(_ id: UUID) {
        pending = id
        guard delay > 0 else { return show(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pending == id else { return }
                self.show(true)
            }
        }
    }

    /// Чтение `id` кончилось — пришёл список или ошибка.
    func end(_ id: UUID) {
        guard pending == id else { return }
        cancel()
    }

    /// Ждать больше нечего: панель ушла в другое место.
    func cancel() {
        pending = nil
        show(false)
    }

    private func show(_ on: Bool) {
        guard isShowing != on else { return }
        isShowing = on
        onChange?(on)
    }
}

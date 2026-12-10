import AppKit

/// Кружок ожидания у указателя мыши: запуск программы, подключение образа диска, ожидание сети.
///
/// Его держат причины. Запуск программы держит «на время» и гаснет сам — страховка на случай,
/// если ответа о запуске не будет. Ожидание сети держит, пока не скажут `hide`: список
/// большой сетевой папки идёт и дольше пяти секунд, и прежняя страховка гасила кружок
/// посреди ожидания. Пока открыто модальное окно (вход на сервер), кружок спрятан — он
/// висел бы над вопросом, на который человек должен ответить.
@MainActor
final class CursorSpinner {
    enum Reason { case launch, network }

    static let size: CGFloat = 28

    private var window: NSWindow?
    private var holds: [Reason: Int] = [:]
    private var counter = 0
    private var globalMonitor: Any?
    private let localMonitor = EventMonitorBox()
    private var modalCheck: Timer?
    private let modalIsUp: () -> Bool

    init(modalIsUp: @escaping () -> Bool = { NSApp.modalWindow != nil }) {
        self.modalIsUp = modalIsUp
    }

    /// Кого-то ждём — кружок есть (виден или спрятан на время модального окна).
    var isShown: Bool { window != nil }
    /// Кружок на экране.
    var isVisible: Bool { window?.isVisible ?? false }

    static func origin(mouse: NSPoint, size: CGFloat = size) -> NSPoint {
        NSPoint(x: mouse.x + 16, y: mouse.y - size - 2)
    }

    /// Показать по причине `reason`. С `hidingAfter` — погаснет сам, если за это время
    /// не скажут `hide` и не покажут по той же причине заново.
    func show(_ reason: Reason, hidingAfter timeout: TimeInterval? = nil) {
        counter += 1
        let mark = counter
        holds[reason] = mark
        if window == nil { open() }
        guard let timeout else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.holds[reason] == mark else { return }
                self.hide(reason)
            }
        }
    }

    func hide(_ reason: Reason) {
        holds[reason] = nil
        if holds.isEmpty { close() }
    }

    private func open() {
        let size = Self.size
        let window = NSWindow(
            contentRect: NSRect(origin: Self.origin(mouse: NSEvent.mouseLocation),
                                size: NSSize(width: size, height: size)),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.isReleasedWhenClosed = false   // ARC owns it (see SearchWindow bug)
        window.backgroundColor = .clear
        window.level = .floating
        window.ignoresMouseEvents = true
        window.hasShadow = false

        let container = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        container.layer?.cornerRadius = size / 2

        let spinner = NSProgressIndicator(frame: NSRect(x: 4, y: 4, width: size - 8, height: size - 8))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.appearance = NSAppearance(named: .darkAqua)
        spinner.startAnimation(nil)
        container.addSubview(spinner)

        window.contentView = container
        self.window = window
        if !modalIsUp() { window.orderFront(nil) }

        // За указателем — и над чужими окнами, и над своими.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        localMonitor.install(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) { [weak self] event in
            MainActor.assumeIsolated { self?.follow() }
            return event
        }
        // Модальное окно приходит без движения мыши — его замечают часы, а не перехватчик.
        // Общий режим цикла: в модальном сеансе обычный таймер стоит.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followModal() }
        }
        RunLoop.main.add(timer, forMode: .common)
        modalCheck = timer
    }

    private func close() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = nil
        localMonitor.remove()
        modalCheck?.invalidate()
        modalCheck = nil
        window?.orderOut(nil)
        window = nil
    }

    private func follow() {
        window?.setFrameOrigin(Self.origin(mouse: NSEvent.mouseLocation))
    }

    private func followModal() {
        guard let window else { return }
        if modalIsUp() {
            if window.isVisible { window.orderOut(nil) }
        } else if !window.isVisible {
            follow()
            window.orderFront(nil)
        }
    }
}

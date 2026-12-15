import AppKit

/// Выделение рамкой, как в Проводнике: нажали на пустом месте списка, потянули —
/// прямоугольник, и всё, что в него попало, выделено.
///
/// Правила одни для всех видов списка (таблица, краткий, значки):
/// - рамка тянется с пустого места: мимо строк и плиток или с той части ячейки, где нет ни
///   значка, ни имени. За значок и имя по-прежнему берут и тащат сам файл;
/// - просто рамка заменяет выделение, с ⇧ добавляет к нему, с ⌘ переключает;
/// - щелчок без движения остаётся щелчком.
enum MarqueeSelection {

    // MARK: - Настройка

    static let enabledKey = "fcxl.mouse.marqueeSelection"

    /// У выдвижной панели, где всё делают мышью, рамка включена сразу; в самом Totum её
    /// включают в настройках. Выбор человека главнее умолчания.
    static func isEnabled(defaults: UserDefaults, isDrawer: Bool) -> Bool {
        (defaults.object(forKey: enabledKey) as? Bool) ?? isDrawer
    }

    static var defaultValue: Bool { AppMode.isDrawer }
    static var isEnabled: Bool { isEnabled(defaults: .standard, isDrawer: AppMode.isDrawer) }

    // MARK: - Правила

    enum Mode: Equatable {
        /// Выделено то, что в рамке.
        case replace
        /// ⇧: добавить к уже выделенному.
        case add
        /// ⌘: выделенное в рамке снять, невыделенное выделить.
        case toggle
    }

    /// Что сообщает список, пока рамку тянут.
    enum Change {
        /// Нажали; `pressed` — строка под нажатием, если нажали на ячейку.
        case began(pressed: Int?)
        /// Строки, попавшие в рамку сейчас.
        case moved(Set<Int>, Mode)
        case ended
    }

    static func mode(for flags: NSEvent.ModifierFlags) -> Mode {
        if flags.contains(.command) { return .toggle }
        if flags.contains(.shift) { return .add }
        return .replace
    }

    /// Насколько мышь должна уйти от места нажатия, чтобы щелчок стал рамкой.
    static let threshold: CGFloat = 4

    static func isDrag(from start: NSPoint, to current: NSPoint) -> Bool {
        let dx = current.x - start.x, dy = current.y - start.y
        return dx * dx + dy * dy >= threshold * threshold
    }

    static func rect(from start: NSPoint, to current: NSPoint) -> NSRect {
        NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
               width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    /// Что выделено при такой рамке. `base` — выделение на момент нажатия, `hit` — что в
    /// рамке. `pressed` — файл под нажатием: его уже обработал сам щелчок (⌘-щелчок
    /// переключил), и рамка с ⌘ второй раз его не переключает.
    static func result(base: Set<String>, hit: Set<String>, mode: Mode,
                       pressed: String? = nil) -> Set<String> {
        switch mode {
        case .replace: return hit
        case .add: return base.union(hit)
        case .toggle:
            var toggled = hit
            if let pressed { toggled.remove(pressed) }
            return base.symmetricDifference(toggled)
        }
    }

    // MARK: - За что берут файл

    /// Значок и подпись ячейки. Нажатие на них — это «взять файл» (щелчок, перетаскивание);
    /// нажатие мимо них — пустое место, оттуда тянется рамка.
    struct GrabArea: Equatable {
        /// Значок, подпись и, где есть, расширение — каждое своим прямоугольником.
        var rects: [NSRect]

        func contains(_ point: NSPoint) -> Bool {
            rects.contains { !$0.isEmpty && $0.insetBy(dx: -2, dy: -2).contains(point) }
        }

        func intersects(_ rect: NSRect) -> Bool {
            rects.contains { !$0.isEmpty && $0.intersects(rect) }
        }

        /// Те же места в координатах другого вида.
        func converted(from cell: NSView, to list: NSView) -> GrabArea {
            GrabArea(rects: rects.map { $0.isEmpty ? $0 : list.convert($0, from: cell) })
        }
    }

    /// - label: поле подписи целиком; сама подпись занимает в нём `textWidth` — от начала
    ///   поля или по центру (плитки). Длинная подпись обрезана полем: дальше поля не берут.
    static func grabRect(icon: NSRect, label: NSRect, textWidth: CGFloat, centered: Bool) -> GrabArea {
        let width = min(max(0, textWidth), label.width)
        let x = centered ? label.minX + (label.width - width) / 2 : label.minX
        let text = width > 0 ? NSRect(x: x, y: label.minY, width: width, height: label.height) : .zero
        return GrabArea(rects: [icon, text])
    }
}

/// Что списку нужно для рамки; одно и то же у таблицы, краткого вида и значков.
struct MarqueeHost {
    /// Включена ли рамка. Читается при каждом нажатии: настройку меняют на ходу.
    var isEnabled: () -> Bool = { MarqueeSelection.isEnabled }
    /// Кому сообщать, что попало в рамку.
    var onChange: ((MarqueeSelection.Change) -> Void)?
    /// Откуда брать события мыши; nil — из очереди окна. Подменяется в проверках.
    var events: (() -> MarqueeTracker.Step)?
}

/// Список, в котором выделяют рамкой.
protocol MarqueeList: NSView {
    var marquee: MarqueeHost { get set }
    /// Строка или плитка под точкой.
    func marqueeItem(at point: NSPoint) -> Int?
    /// Её прямоугольник в координатах списка.
    func marqueeFrame(ofItem index: Int) -> NSRect
    /// За что в ней берут файл, в координатах списка; nil — ячейки сейчас нет на экране.
    func marqueeGrabArea(ofItem index: Int) -> MarqueeSelection.GrabArea?
    /// Что попало в прямоугольник.
    func marqueeItems(in rect: NSRect) -> Set<Int>
}

extension MarqueeList {
    /// Начинается ли с этого нажатия рамка: настройка включена, и нажали на пустом месте —
    /// мимо строк или мимо значка и имени в строке.
    func marqueeStarts(at point: NSPoint, item: Int?, event: NSEvent) -> Bool {
        // ⌃-щелчок — контекстное меню.
        guard marquee.isEnabled(), !event.modifierFlags.contains(.control) else { return false }
        guard let item else { return true }
        // Ячейки не видно — судить не по чему, пусть будет как без рамки.
        guard let grab = marqueeGrabArea(ofItem: item) else { return false }
        return !grab.contains(point)
    }

    /// Ведёт рамку от нажатия до отпускания мыши.
    /// - Returns: true — рамка была; false — мышь не сдвинулась, это простой щелчок.
    func runMarquee(from event: NSEvent, pressed: Int?) -> Bool {
        marquee.onChange?(.began(pressed: pressed))
        defer { marquee.onChange?(.ended) }
        return MarqueeTracker().track(
            in: self, from: event,
            hit: { [unowned self] in self.marqueeItems(in: $0) },
            apply: { [unowned self] in self.marquee.onChange?(.moved($0, $1)) },
            next: marquee.events)
    }
}

/// Ячейка списка говорит, за какую её часть берут файл.
protocol MarqueeGrabCell: NSView {
    /// В координатах самой ячейки.
    var grabArea: MarqueeSelection.GrabArea { get }
}

/// Сама рамка: полупрозрачный прямоугольник цвета акцента поверх списка.
final class MarqueeOverlayView: NSView {
    override var isOpaque: Bool { false }
    /// Рамка мышь не перехватывает: под ней обычный список.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let accent = PanelAppearanceSettings.accentNSColor
        accent.withAlphaComponent(0.16).setFill()
        bounds.fill()
        accent.withAlphaComponent(0.85).setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }
}

/// Ведёт рамку от нажатия до отпускания: рисует её, прокручивает список у края и сообщает,
/// какие строки в неё попали. Зовётся только из обработчиков мыши самого списка.
final class MarqueeTracker {

    /// Очередной шаг ведения.
    enum Step {
        case event(NSEvent)
        /// Мышь стоит — время подошло: у края список прокручивается дальше.
        case tick
        case released
    }

    /// - view: сам список (документ прокрутки): рамка живёт в его координатах и едет вместе
    ///   с ним при прокрутке.
    /// - hit: какие строки попали в прямоугольник.
    /// - apply: что с ними сделать.
    /// - next: откуда брать события; в проверках — подставные.
    /// - Returns: true — рамка была; false — мышь не ушла с места, это простой щелчок.
    @discardableResult
    func track(in view: NSView, from down: NSEvent,
               hit: (NSRect) -> Set<Int>,
               apply: (Set<Int>, MarqueeSelection.Mode) -> Void,
               next: (() -> Step)? = nil) -> Bool {
        guard let window = view.window else { return false }
        let source = next ?? {
            // .pressure — глубокое нажатие на трекпаде: список ждёт его и на пустом месте строки.
            guard let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .pressure],
                                               until: Date(timeIntervalSinceNow: 0.05),
                                               inMode: .eventTracking, dequeue: true) else { return .tick }
            return event.type == .leftMouseUp ? .released : .event(event)
        }
        let start = view.convert(down.locationInWindow, from: nil)
        let mode = MarqueeSelection.mode(for: down.modifierFlags)
        var overlay: MarqueeOverlayView?
        var lastDrag: NSEvent?
        defer { overlay?.removeFromSuperview() }

        tracking: while view.window != nil {
            let windowPoint: NSPoint
            switch source() {
            case .released:
                break tracking
            case .event(let event):
                if event.type == .leftMouseUp { break tracking }
                if event.type == .pressure, overlay == nil { view.pressureChange(with: event) }
                guard event.type == .leftMouseDragged else { continue }
                lastDrag = event
                windowPoint = event.locationInWindow
            case .tick:
                // Рамку ещё не начали — ждать нечего; начали — мышь может стоять за краем
                // списка, и он должен ехать дальше.
                guard overlay != nil else { continue }
                windowPoint = window.mouseLocationOutsideOfEventStream
            }
            if overlay == nil {
                guard MarqueeSelection.isDrag(from: start, to: view.convert(windowPoint, from: nil)) else { continue }
                let frame = MarqueeOverlayView()
                view.addSubview(frame, positioned: .above, relativeTo: nil)
                overlay = frame
            }
            // Список при прокрутке достаёт новые строки и кладёт их сверху — рамка должна
            // оставаться над ними.
            if let overlay, view.subviews.last !== overlay {
                view.addSubview(overlay, positioned: .above, relativeTo: nil)
            }
            if let lastDrag { view.autoscroll(with: lastDrag) }
            // После прокрутки та же точка окна — уже другое место списка: рамка растёт.
            let current = view.convert(windowPoint, from: nil)
            let rect = MarqueeSelection.rect(from: start, to: current).intersection(view.bounds)
            overlay?.frame = rect
            overlay?.needsDisplay = true
            apply(hit(rect), mode)
        }
        return overlay != nil
    }
}

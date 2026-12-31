import AppKit

/// Невидимая ручка на границе туннеля и списка: курсор «↔», потянуть — туннель шире или уже.
///
/// Обычный вид AppKit поверх обоих соседей: SwiftUI внутри туннеля курсор и нажатия у самого
/// края отдаёт ненадёжно (см. ColumnResizeOverlay).
final class TunnelEdgeHandle: NSView {
    /// Больше — внутрь туннеля: у списка на этой границе может стоять полоса прокрутки.
    static let inside: CGFloat = 5
    static let outside: CGFloat = 2

    let edge: TunnelWidth.Edge
    var onBegin: (() -> Void)?
    /// На сколько провели вправо от места нажатия.
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?

    private var startX: CGFloat?

    init(edge: TunnelWidth.Edge) {
        self.edge = edge
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Ручке — только обычное нажатие. Правая кнопка и Control со щелчком — меню туннеля под ней.
    static func takes(_ type: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) -> Bool {
        switch type {
        case .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel: return false
        case .leftMouseDown: return !modifiers.contains(.control)
        default: return true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let event = NSApp.currentEvent
        guard Self.takes(event?.type, modifiers: event?.modifierFlags ?? []) else { return nil }
        return super.hitTest(point)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        startX = event.locationInWindow.x
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startX else { return }
        onDrag?(event.locationInWindow.x - startX)
    }

    override func mouseUp(with event: NSEvent) {
        guard startX != nil else { return }
        startX = nil
        onEnd?()
    }
}

import AppKit

/// Пока щипок меняет размер, то, что под пальцами, остаётся на месте, — как при увеличении в
/// браузере. Список перестраивается чуть позже щипка, поэтому место держится полсекунды после
/// последнего движения; потом перестройки (окно потянули) список не двигают.
@MainActor
struct PinchAnchor {
    enum Axis { case vertical, horizontal }
    let axis: Axis
    private var item: Int?
    private var offset: CGFloat = 0
    private var until: TimeInterval = 0

    init(axis: Axis) { self.axis = axis }

    /// Очередное движение щипка над `view`. В начале — запомнить, что под пальцами и где.
    mutating func note(at point: NSPoint, began: Bool, in view: NSView,
                       itemAt: (NSPoint) -> Int?, frameOf: (Int) -> NSRect) {
        let now = ProcessInfo.processInfo.systemUptime
        if began || until < now {
            item = itemAt(point)
            if let item { offset = middle(of: frameOf(item)) - start(of: view.visibleRect) }
        }
        until = now + 0.5
    }

    /// То же для события щипка.
    mutating func note(_ event: NSEvent, in view: NSView,
                       itemAt: (NSPoint) -> Int?, frameOf: (Int) -> NSRect) {
        note(at: view.convert(event.locationInWindow, from: nil), began: event.phase.contains(.began),
             in: view, itemAt: itemAt, frameOf: frameOf)
    }

    /// Список перестроился: вернуть запомненное на место. Следующим ходом — посреди разметки
    /// прокручивать нельзя.
    func restore(in view: NSView, count: @escaping () -> Int, frameOf: @escaping (Int) -> NSRect) {
        guard let item, ProcessInfo.processInfo.systemUptime <= until else { return }
        let offset = offset, axis = axis
        DispatchQueue.main.async { [weak view] in
            guard let view, let scrollView = view.enclosingScrollView else { return }
            view.layoutSubtreeIfNeeded()
            guard item < count() else { return }
            let frame = frameOf(item)
            let clip = scrollView.contentView
            var origin = clip.bounds.origin
            switch axis {
            case .vertical:
                origin.y = min(max(frame.midY - offset, 0), max(0, view.bounds.height - clip.bounds.height))
            case .horizontal:
                origin.x = min(max(frame.midX - offset, 0), max(0, view.bounds.width - clip.bounds.width))
            }
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
        }
    }

    private func middle(of frame: NSRect) -> CGFloat { axis == .vertical ? frame.midY : frame.midX }
    private func start(of rect: NSRect) -> CGFloat { axis == .vertical ? rect.minY : rect.minX }
}

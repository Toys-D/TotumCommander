import AppKit

/// Просмотр или правка файла у выдвижной панели — окошко рядом с ней, со стороны середины
/// экрана.
///
/// При просмотре клавиатуру не берёт: она остаётся у списка, стрелки ведут курсор, и
/// просмотр идёт за ним; Esc, F3 или щелчок по списку закрывают окошко. Правке клавиатура
/// нужна — тогда окошко её берёт (`takesKeyboard`), а программу при этом вперёд не тянет.
final class DrawerPreviewPopup: NSPanel {

    /// Правка — да, просмотр — нет.
    private(set) var takesKeyboard = false
    /// По просмотру щёлкнули — клавиатура ему, как просмотру на месте второй панели: ⌘C
    /// копирует выделенное в нём, а не файлы списка. Пока не щёлкнули, стрелки водят по списку.
    private var keyboardByClick = false

    override var canBecomeKey: Bool { takesKeyboard || keyboardByClick }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !takesKeyboard, !keyboardByClick {
            keyboardByClick = true
            if isVisible { makeKey() }
        }
        super.sendEvent(event)
    }
    override var canBecomeMain: Bool { false }

    init(content: NSView, frame: NSRect, takesKeyboard: Bool = false) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.fullScreenAuxiliary, .transient]

        self.takesKeyboard = takesKeyboard
        let box = Background(frame: NSRect(origin: .zero, size: frame.size))
        contentView = box
        Self.pin(content, in: box)
        setFrame(frame, display: false)
    }

    /// Сменить содержимое в том же окошке: просмотр уступил место правке или вернулся.
    func setContent(_ content: NSView, takesKeyboard: Bool) {
        self.takesKeyboard = takesKeyboard
        keyboardByClick = false
        guard let box = contentView else { return }
        for old in box.subviews where old !== content { old.removeFromSuperview() }
        Self.pin(content, in: box)
    }

    private static func pin(_ content: NSView, in box: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: box.topAnchor),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ])
    }

    /// Скруглённая подложка в цвет окна — и в светлой теме, и в тёмной: цвет слоя берётся
    /// заново при каждой смене темы.
    private final class Background: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 10
            layer?.masksToBounds = true
        }
        required init?(coder: NSCoder) { nil }
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    // MARK: - Где встать

    static let gap: CGFloat = 8
    static let preferred = NSSize(width: 720, height: 720)
    static let minimum = NSSize(width: 400, height: 300)

    /// Рядом с панелью, со стороны середины экрана: панель справа — окошко левее, слева —
    /// правее, сверху — ниже, снизу — выше. Не хватает места рядом — поверх, но целиком на
    /// экране.
    nonisolated static func frame(drawer: NSRect, visible: NSRect, edge: DrawerEdge) -> NSRect {
        var rect: NSRect
        switch edge {
        case .left, .right:
            let room = edge == .right ? drawer.minX - visible.minX - gap : visible.maxX - drawer.maxX - gap
            let width = min(preferred.width, max(minimum.width, room))
            let height = min(preferred.height, drawer.height, visible.height)
            let x = edge == .right ? drawer.minX - gap - width : drawer.maxX + gap
            rect = NSRect(x: x, y: drawer.midY - height / 2, width: width, height: height)
        case .top, .bottom:
            let room = edge == .top ? drawer.minY - visible.minY - gap : visible.maxY - drawer.maxY - gap
            let height = min(preferred.height, max(minimum.height, room))
            let width = min(preferred.width, visible.width)
            let y = edge == .top ? drawer.minY - gap - height : drawer.maxY + gap
            rect = NSRect(x: drawer.midX - width / 2, y: y, width: width, height: height)
        }
        // На экран целиком.
        rect.size.width = min(rect.width, visible.width)
        rect.size.height = min(rect.height, visible.height)
        rect.origin.x = min(max(rect.minX, visible.minX), visible.maxX - rect.width)
        rect.origin.y = min(max(rect.minY, visible.minY), visible.maxY - rect.height)
        return rect.integral
    }
}

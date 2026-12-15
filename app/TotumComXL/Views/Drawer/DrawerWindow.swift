import AppKit

/// Окно выдвижной панели.
///
/// Висит над другими программами — щёлкнули в браузер, а панель осталась на месте.
///
/// Само оно программу панели вперёд не выводит (.nonactivatingPanel), это делает
/// DrawerController: при показе и по щелчку в панель. Щипок и другие жесты трекпада macOS
/// отдаёт только программе, которая впереди, — иначе до панели они не доходят.
///
/// NSApp.isActive здесь ничего не говорит: у такого окна, ставшего ключевым, он истинен,
/// хотя впереди остаётся другая программа. Впереди ли панель — см. DrawerController.isFrontmost.
final class DrawerWindow: NSPanel {
    /// Щёлкнули в панель, а впереди другая программа.
    var onClickWhileBehind: (() -> Void)?

    /// Выводить ли программу панели вперёд от этого события.
    nonisolated static func activatesOnClick(type: NSEvent.EventType, frontmost: Bool) -> Bool {
        !frontmost && [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(type)
    }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        // У панели по умолчанию — прятаться, когда программа уходит в фон. Здесь как раз
        // наоборот: ею пользуются, работая в другой программе.
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        // Въезд рисует DrawerController сам.
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if Self.activatesOnClick(type: event.type, frontmost: DrawerController.isFrontmost) { onClickWhileBehind?() }
        super.sendEvent(event)
    }
}

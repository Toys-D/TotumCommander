import AppKit
import Combine
import Darwin
import IOKit
import os.log

private let fkLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "FCP", category: "FKeyMode")

// NSLog-обёртка: уровень Default, всегда виден в Console.app без спецнастроек
private func fkNSLog(_ msg: String) {
    NSLog("[FKeyMode] %@", msg)
}

// MARK: - FKeyModeManager

/// Управляет F-key режимом в двух вариантах:
///
/// **App-only** (`isSystemWide == false`, по умолчанию):
///   Пока программа впереди, HIDFKeyMode=1 (F-клавиши); ушли в другую — всё как было у человека.
///
/// **System-wide** (`isSystemWide == true`):
///   Меняет глобальную настройку macOS (IOKit + CFPreferences) для всех приложений
///   на весь период работы Fn-режима.
///
/// Программ две — Totum и выдвижная панель, — а клавиатура одна, и режим у них один: он лежит в
/// общих настройках (`SharedDefaults`), и кнопка, нажатая в одной, действует в обеих. Клавиши
/// берёт та, что впереди, и она же их возвращает.
///
/// ВАЖНО: При выключении Fn — ВСЕГДА сбрасывает глобальную настройку
/// (защита от «зависания» fnState=true после crash или force-quit).
@MainActor
final class FKeyModeManager: ObservableObject {

    // MARK: - Singleton

    static let shared = FKeyModeManager()

    // MARK: - Published state

    @Published private(set) var isEnabled: Bool
    @Published private(set) var isSystemWide: Bool

    /// F-клавиши сейчас включены нами — значит, нам их и возвращать.
    private(set) var isHolding = false {
        didSet { fkeysHeldByUs = isHolding ? 1 : 0 }
    }

    // MARK: - Private

    private static let enabledKey = "fKeyMode"
    private static let systemWideKey = "fKeyModeSystemWide"
    private static let originalFnStateKey = "fKeyModeOriginalFnState"

    /// Общие для Totum и выдвижной панели (`SharedDefaults.keys`).
    nonisolated static let sharedKeys: Set<String> = ["fKeyMode", "fKeyModeSystemWide", "fKeyModeOriginalFnState"]

    /// Через сколько повторить включение, взяв клавиши: вторая программа, у которой их
    /// перехватили, возвращает свои чуть позже и затёрла бы наше включение.
    private static let settleDelay: TimeInterval = 0.3

    private let store: UserDefaults
    private let isDrawer: Bool
    private let center: NotificationCenter
    private let isActive: @MainActor () -> Bool
    private let systemState: @MainActor () -> Bool
    private let applyOverride: (@MainActor (Bool) -> Void)?
    private var focusObservers: [NSObjectProtocol] = []

    // MARK: - Init

    /// Всё, кроме общего экземпляра, — для проверок: клавиатуру они трогать не должны.
    init(store: UserDefaults = SharedDefaults.host, isDrawer: Bool = AppMode.isDrawer,
         center: NotificationCenter = .default,
         isActive: @escaping @MainActor () -> Bool = { NSApp.isActive },
         systemState: @escaping @MainActor () -> Bool = { FKeyModeManager.readSystemFnState() },
         apply: (@MainActor (Bool) -> Void)? = nil) {
        self.store = store
        self.isDrawer = isDrawer
        self.center = center
        self.isActive = isActive
        self.systemState = systemState
        applyOverride = apply
        isEnabled    = store.bool(forKey: Self.enabledKey)
        isSystemWide = store.bool(forKey: Self.systemWideKey)
    }

    /// Перечитать общие настройки: режим могла переключить вторая программа.
    func reload() {
        let enabled = store.bool(forKey: Self.enabledKey), wide = store.bool(forKey: Self.systemWideKey)
        if enabled != isEnabled { isEnabled = enabled }
        if wide != isSystemWide { isSystemWide = wide }
    }

    // MARK: - Original system fnState (so we never clobber the user's macOS setting)

    /// The user's macOS "Use F1, F2… as standard function keys" setting, captured ONCE before
    /// we ever touch it. Restoring to this (instead of a hard `false`) means a user who prefers
    /// standard F-keys system-wide doesn't get it silently reset every launch/quit.
    private var originalFnState: Bool {
        store.bool(forKey: Self.originalFnStateKey)
    }

    private func captureOriginalFnStateIfNeeded() {
        guard store.object(forKey: Self.originalFnStateKey) == nil else { return }
        store.set(systemState(), forKey: Self.originalFnStateKey)
    }

    /// Read the current global fnState from CFPreferences (macOS default is media keys = false).
    static func readSystemFnState() -> Bool {
        let value = CFPreferencesCopyValue(
            "com.apple.keyboard.fnState" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        if let boolValue = value as? Bool { return boolValue }
        if let intValue = value as? Int { return intValue != 0 }
        return false
    }

    // MARK: - Синхронизация при запуске

    /// Вызывается из applicationDidFinishLaunching.
    /// Применяет сохранённое состояние: сразу — если программа впереди или режим общесистемный,
    /// иначе — когда окажется впереди.
    func syncOnLaunch() {
        // Capture the user's system fnState before we ever change it.
        captureOriginalFnStateIfNeeded()
        fkNSLog("syncOnLaunch: isEnabled=\(isEnabled), isSystemWide=\(isSystemWide)")
        watchFocus()
        if isEnabled {
            if isSystemWide || isActive() { hold() }
        } else if !isDrawer {
            // Our Fn mode is off → leave the system as the user had it, don't force media keys.
            // Панель этого не делает: она запускается в фоне и клавиш ещё не брала.
            applyGlobalSetting(enabled: originalFnState)
        }
        fkNSLog("syncOnLaunch done")
    }

    // MARK: - Public API: кнопка Fn (нижняя полоса окна, низ туннеля выдвижной панели)

    func toggle() {
        isEnabled.toggle()
        fkNSLog("toggle: isEnabled=\(isEnabled), isSystemWide=\(isSystemWide)")
        store.set(isEnabled, forKey: Self.enabledKey)
        if isEnabled {
            captureOriginalFnStateIfNeeded()
            watchFocus()
            if isSystemWide || isActive() { hold() }
        } else {
            // Restore the user's original system setting (not a hard false), so turning our
            // Fn mode off doesn't wipe a "standard F-keys" preference.
            letGo()
        }
    }

    // MARK: - Public API: System-wide checkbox (Settings)

    func setSystemWide(_ value: Bool) {
        guard isSystemWide != value else { return }
        isSystemWide = value
        store.set(value, forKey: Self.systemWideKey)
        if !value { letGo() }
        if isEnabled, value || isActive() { hold() }
    }

    // MARK: - Аварийное восстановление (кнопка в Settings)

    /// Called at app termination. Restores the user's ORIGINAL system fnState (not a hard media
    /// reset) and stops observing, so quitting never wipes a "standard F-keys" preference.
    /// Панель, которая клавиш не держит, выходит молча: впереди может быть Totum со своим Fn.
    func restoreSystemStateOnExit() {
        focusObservers.forEach { center.removeObserver($0) }
        focusObservers.removeAll()
        guard isHolding || !isDrawer else { return }
        letGo()
    }

    /// Принудительно сбрасывает глобальную настройку и выключает Fn режим.
    func forceRestoreMediaKeys() {
        fkNSLog("forceRestoreMediaKeys() called — isEnabled=\(isEnabled), isSystemWide=\(isSystemWide), isHolding=\(isHolding)")
        isEnabled = false
        store.set(false, forKey: Self.enabledKey)
        isHolding = false
        applyGlobalSetting(enabled: false)
        fkNSLog("forceRestoreMediaKeys() done")
    }

    // MARK: - App-only: клавиши — у той программы, что впереди

    private func watchFocus() {
        guard focusObservers.isEmpty else { return }
        focusObservers = [
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                               queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.focusGained() }
            },
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                               queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.focusLost() }
            },
        ]
    }

    /// Программа вышла вперёд. Выдвижная панель зовёт это и сама, выехав: программа могла
    /// остаться впереди, пока панель была спрятана, и уведомления не будет.
    func focusGained() {
        reload()
        guard isEnabled else {
            if isHolding { letGo() }
            return
        }
        hold()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay) { [weak self] in
            guard let self, self.isHolding, self.isActive() else { return }
            self.applyGlobalSetting(enabled: true)
        }
    }

    /// Программа ушла с переднего плана — или выдвижная панель спряталась.
    func focusLost() {
        guard isHolding, !isSystemWide else { return }
        letGo()
    }

    private func hold() {
        isHolding = true
        applyGlobalSetting(enabled: true)
    }

    private func letGo() {
        isHolding = false
        applyGlobalSetting(enabled: originalFnState)
    }

    // MARK: - Global setting

    /// Применяет fnState через два механизма:
    /// 1. IOKit — мгновенно меняет поведение HID без перезагрузки
    /// 2. CFPreferences — сохраняет на диск без внешних процессов, sandbox-safe
    private func applyGlobalSetting(enabled: Bool) {
        if let applyOverride {
            applyOverride(enabled)
            return
        }
        fkNSLog("applyGlobalSetting(enabled: \(enabled))")

        // Механизм 1: IOKit (самый надёжный, мгновенный)
        applyViaIOKit(functionKeysEnabled: enabled)

        // Механизм 2: CFPreferences (persistence, sandbox-safe, без Process)
        CFPreferencesSetValue(
            "com.apple.keyboard.fnState" as CFString,
            enabled ? kCFBooleanTrue : kCFBooleanFalse,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        let syncOK = CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        fkNSLog("CFPreferencesSynchronize(AnyApp) → \(syncOK ? "OK" : "FAILED")")

        // Readback: проверяем, что значение реально записалось
        let readback = CFPreferencesCopyValue(
            "com.apple.keyboard.fnState" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        fkNSLog("fnState readback (AnyApp): \(readback.map { String(describing: $0) } ?? "nil")")

        // Дополнительно пробуем GlobalPreferences домен напрямую
        let syncGlobal = CFPreferencesSynchronize(
            ".GlobalPreferences" as CFString,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        let readbackGlobal = CFPreferencesCopyValue(
            "com.apple.keyboard.fnState" as CFString,
            ".GlobalPreferences" as CFString,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        fkNSLog("fnState readback (.GlobalPreferences, syncOK=\(syncGlobal)): \(readbackGlobal.map { String(describing: $0) } ?? "nil")")
    }

    // MARK: - IOKit: мгновенное изменение HID-параметра

    /// Напрямую говорит IOHIDSystem изменить режим F-клавиш.
    /// Работает без перезагрузки и (предположительно) без привилегий root.
    ///
    /// HIDFKeyMode: 0 = медиа-клавиши (яркость, громкость — «mac default», special_function_key)
    ///              1 = стандартные F-клавиши (F1–F12 без Fn, standard_function_key)
    private func applyViaIOKit(functionKeysEnabled: Bool) {
        // 0 = media keys (macOS default), 1 = standard F-keys — НЕ наоборот!
        let targetMode: UInt32 = functionKeysEnabled ? 1 : 0
        fkNSLog("applyViaIOKit: functionKeysEnabled=\(functionKeysEnabled) → HIDFKeyMode=\(targetMode) (\(targetMode == 0 ? "media keys" : "F-keys"))")

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOHIDSystem")
        )
        guard service != IO_OBJECT_NULL else {
            fkNSLog("❌ IOServiceGetMatchingService(IOHIDSystem) → IO_OBJECT_NULL")
            return
        }
        defer { IOObjectRelease(service) }
        fkNSLog("✓ IOServiceGetMatchingService OK (service=\(service))")

        var connect: io_connect_t = IO_OBJECT_NULL
        // kIOHIDParamConnectType = 1
        let krOpen = IOServiceOpen(service, mach_task_self_, 1, &connect)
        guard krOpen == kIOReturnSuccess, connect != IO_OBJECT_NULL else {
            fkNSLog("❌ IOServiceOpen FAILED: kr=0x\(String(krOpen, radix: 16)) connect=\(connect)")
            return
        }
        defer { IOServiceClose(connect) }
        fkNSLog("✓ IOServiceOpen OK (connect=\(connect))")

        var mode: UInt32 = targetMode
        let krSet = IOHIDSetParameter(connect, "HIDFKeyMode" as CFString, &mode, IOByteCount(MemoryLayout<UInt32>.size))
        fkNSLog("IOHIDSetParameter(HIDFKeyMode=\(mode)) → kr=0x\(String(krSet, radix: 16)) \(krSet == kIOReturnSuccess ? "✓ SUCCESS" : "❌ FAILED")")

        // Readback: проверяем, что параметр реально изменился
        var readMode: UInt32 = 99
        var readSize: IOByteCount = IOByteCount(MemoryLayout<UInt32>.size)
        let krGet = IOHIDGetParameter(connect, "HIDFKeyMode" as CFString, IOByteCount(MemoryLayout<UInt32>.size), &readMode, &readSize)
        if krGet == kIOReturnSuccess {
            fkNSLog("IOHIDGetParameter readback=\(readMode) expected=\(targetMode) \(readMode == targetMode ? "✓ MATCH" : "❌ MISMATCH")")
        } else {
            fkNSLog("❌ IOHIDGetParameter FAILED: kr=0x\(String(krGet, radix: 16))")
        }
    }

    // MARK: - Crash Guard

    /// Install signal handlers that restore media keys on crash/hang/kill.
    /// Uses raw POSIX signals + IOKit — no Swift runtime, no allocations, signal-safe.
    func installCrashGuard() {
        fkNSLog("installCrashGuard()")
        let signals: [Int32] = [SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP, SIGTERM, SIGQUIT]
        for sig in signals {
            signal(sig, fkeyRestoreSignalHandler)
        }
        // Also handle uncaught exceptions
        NSSetUncaughtExceptionHandler { _ in
            fkeyRestoreIOKit()
        }
    }
}

// MARK: - Signal-safe IOKit restore (C-level, no Swift runtime)

/// 1 — F-клавиши включила эта программа. Обработчик сбоя возвращает клавиши только тогда: сбой
/// панели в фоне не должен отнимать их у Totum, который впереди.
nonisolated(unsafe) private var fkeysHeldByUs: Int32 = 0

/// Restore HIDFKeyMode=0 (media keys) via IOKit.
/// This function is signal-safe: no ObjC, no Swift runtime, no allocations.
private func fkeyRestoreIOKit() {
    guard fkeysHeldByUs != 0 else { return }
    let service = IOServiceGetMatchingService(
        kIOMainPortDefault,
        IOServiceMatching("IOHIDSystem")
    )
    guard service != IO_OBJECT_NULL else { return }

    var connect: io_connect_t = IO_OBJECT_NULL
    let kr = IOServiceOpen(service, mach_task_self_, 1, &connect)
    IOObjectRelease(service)
    guard kr == kIOReturnSuccess, connect != IO_OBJECT_NULL else { return }

    var mode: UInt32 = 0 // media keys
    IOHIDSetParameter(connect, "HIDFKeyMode" as CFString, &mode, IOByteCount(MemoryLayout<UInt32>.size))
    IOServiceClose(connect)
}

/// C-compatible signal handler.
private func fkeyRestoreSignalHandler(_ sig: Int32) {
    fkeyRestoreIOKit()
    // Re-raise the signal with default handler so the process actually terminates
    signal(sig, SIG_DFL)
    raise(sig)
}

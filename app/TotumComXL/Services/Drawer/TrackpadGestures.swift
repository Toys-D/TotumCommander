import AppKit
import ApplicationServices
import os

/// Жесты трекпада в программе выдвижной панели — она работает в фоне всегда, поэтому жест
/// срабатывает из любой программы, даже когда Totum закрыт.
///
/// Касания читаются через системную библиотеку трекпада MultitouchSupport. Apple её не
/// описывает, но ею живут все программы жестов; разрешений для чтения она не просит. Если
/// после обновления macOS она пропадёт или изменится, жесты просто перестанут работать —
/// программа от этого не падает.
///
/// Чтобы браузер не уходил назад от того же движения, нужен фильтр событий, а ему — разрешение
/// «Универсальный доступ». Без разрешения жест всё равно работает.
@MainActor
final class TrackpadGestures {

    static let shared = TrackpadGestures()

    enum Status: Equatable {
        /// Жест выключен в настройках.
        case off
        /// Трекпада нет или библиотека трекпада недоступна.
        case noTrackpad
        /// Жест работает, но без разрешения программы получают то же движение.
        case needsAccess
        case ready
    }

    static let statusChanged = Notification.Name("fcxl.drawer.gestures.statusChanged")

    nonisolated private static let log = Logger(subsystem: "fcxl.drawer", category: "gestures")

    private(set) var status: Status = .off {
        didSet { if status != oldValue { NotificationCenter.default.post(name: Self.statusChanged, object: nil) } }
    }

    private var accessTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    /// Слушать ли трекпад. Только в программе выдвижной панели: Totum и панель работают
    /// одновременно, и жест не должен срабатывать дважды.
    nonisolated static func wanted(isDrawer: Bool, enabled: Bool, action: DrawerGestureAction,
                                   exitHides: Bool) -> Bool {
        isDrawer && enabled && (action != .none || exitHides)
    }

    /// Фильтр событий нужен только жесту с края: обратный узнаётся, когда пальцы уже ушли, и
    /// держать нечего.
    nonisolated static func needsFilter(action: DrawerGestureAction) -> Bool { action != .none }

    /// Привести в соответствие с настройками. Зовётся при каждой их перемене — когда ничего
    /// не поменялось, ничего и не делает.
    func update() {
        let action = DrawerSettings.edgeSwipeAction()
        guard Self.wanted(isDrawer: AppMode.isDrawer, enabled: DrawerSettings.isEnabled,
                          action: action, exitHides: DrawerSettings.edgeExitHides()) else {
            stop()
            return
        }
        if !Multitouch.isRunning {
            // Трекпада не нашлось — заново ищем только по просьбе (настройки, пробуждение), а
            // не при каждой записи настроек.
            guard status != .noTrackpad else { return }
            guard Multitouch.start() > 0 else {
                Multitouch.stop()
                status = .noTrackpad
                return
            }
            watchWake()
        }
        guard Self.needsFilter(action: action) else {
            EventFilter.remove()
            accessTimer?.invalidate()
            accessTimer = nil
            status = .ready
            return
        }
        installFilter()
    }

    /// Найти трекпады заново: подключили Magic Trackpad, открыли настройки.
    func rescan() {
        Multitouch.stop()
        if status == .noTrackpad { status = .off }
        update()
    }

    private func stop() {
        Multitouch.stop()
        EventFilter.remove()
        accessTimer?.invalidate()
        accessTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        status = .off
    }

    /// После сна трекпад перестаёт присылать касания старым слушателям — слушаем заново.
    private func watchWake() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { TrackpadGestures.shared.rescan() }
        }
    }

    /// Поставить фильтр, если разрешение уже есть; нет — проверять, пока не дадут.
    private func installFilter() {
        if !EventFilter.isInstalled, AXIsProcessTrusted() { EventFilter.install() }
        guard EventFilter.isInstalled else {
            status = .needsAccess
            guard accessTimer == nil else { return }
            accessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated { TrackpadGestures.shared.installFilterIfAllowed() }
            }
            return
        }
        accessTimer?.invalidate()
        accessTimer = nil
        status = .ready
    }

    private func installFilterIfAllowed() {
        guard Multitouch.isRunning, Self.needsFilter(action: DrawerSettings.edgeSwipeAction()),
              AXIsProcessTrusted() else { return }
        installFilter()
    }

    private var requestedThisLaunch = false

    /// macOS принимает просьбу о «Универсальном доступе» от запущенной программы один раз: если
    /// запись из списка потом убрали (кнопкой «−» или после переподписи), вторая просьба того же
    /// запуска ничего не добавляет — кнопка «Разрешить…» молча открывала список без панели.
    /// Тогда панель перезапускается и просит снова, уже новым запуском.
    nonisolated static func asksByRelaunch(requestedBefore: Bool, trusted: Bool) -> Bool {
        requestedBefore && !trusted
    }

    /// Попросить разрешение: система добавит программу в список «Универсальный доступ», и
    /// сразу открываем этот список.
    func requestAccess() {
        if Self.asksByRelaunch(requestedBefore: requestedThisLaunch, trusted: AXIsProcessTrusted()),
           AppLanguage.relaunchApp(arguments: [DrawerProgram.Command.requestAccess.argument]) {
            Self.log.notice("просит «Универсальный доступ» новым запуском")
            return
        }
        requestedThisLaunch = true
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let trusted = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        Self.log.notice("просит «Универсальный доступ»: уже есть = \(trusted, privacy: .public)")
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Жест узнан. Действие то же, что у сочетания клавиш, у значка в строке меню и у Esc.
    fileprivate func perform(_ gesture: EdgeSwipeRecognizer.Gesture) {
        switch gesture {
        case .edgeIn:
            switch DrawerSettings.edgeSwipeAction() {
            case .none: break
            case .toggleDrawer: DrawerController.shared.toggle()
            case .openCommander: (NSApp.delegate as? AppDelegate)?.showMainWindow()
            }
        case .edgeOut:
            guard DrawerSettings.edgeExitHides(), DrawerController.shared.isShown else { return }
            DrawerController.shared.hide(animated: true)
        }
    }

    // MARK: - Касания и решение — общие для потока трекпада и фильтра событий

    nonisolated private static let recognizer = OSAllocatedUnfairLock(initialState: EdgeSwipeRecognizer())

    nonisolated fileprivate static func receive(_ touches: [TouchPoint]) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let gesture = recognizer.withLock({ $0.feed(touches, at: now) }) else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { TrackpadGestures.shared.perform(gesture) }
        }
    }

    nonisolated fileprivate static func blocksEvents() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        return recognizer.withLock { $0.blocksEvents(at: now) }
    }

    nonisolated fileprivate static func reset() {
        recognizer.withLock { $0 = EdgeSwipeRecognizer() }
    }
}

// MARK: - Библиотека трекпада

/// MultitouchSupport: список трекпадов и касания каждого кадра.
private enum Multitouch {
    typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    typealias Register = @convention(c) (UnsafeMutableRawPointer?, Callback?) -> Void
    typealias Start = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    typealias Stop = @convention(c) (UnsafeMutableRawPointer?) -> Void

    /// Один палец в кадре — 96 байт: номер на 16-м, состояние на 20-м, x и y (от 0 до 1)
    /// на 32-м и 36-м.
    static let fingerSize = 96

    private struct Functions {
        let createList: CreateList
        let register: Register
        let unregister: Register
        let start: Start
        let stop: Stop
    }

    private static let functions: Functions? = {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW),
              let createList = dlsym(handle, "MTDeviceCreateList"),
              let register = dlsym(handle, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let start = dlsym(handle, "MTDeviceStart"),
              let stop = dlsym(handle, "MTDeviceStop") else { return nil }
        return Functions(createList: unsafeBitCast(createList, to: CreateList.self),
                         register: unsafeBitCast(register, to: Register.self),
                         unregister: unsafeBitCast(unregister, to: Register.self),
                         start: unsafeBitCast(start, to: Start.self),
                         stop: unsafeBitCast(stop, to: Stop.self))
    }()

    /// Трекпады, которые сейчас слушаем. Трогается только с главного потока.
    nonisolated(unsafe) private static var devices: CFArray?

    static var isRunning: Bool { devices != nil }

    private static let callback: Callback = { _, data, count, _, _ in
        var touches: [TouchPoint] = []
        if let data, count > 0 {
            for index in 0..<Int(count) {
                let finger = data + index * fingerSize
                guard EdgeSwipeRecognizer.isTouching(state: finger.load(fromByteOffset: 20, as: Int32.self)) else { continue }
                touches.append(TouchPoint(id: finger.load(fromByteOffset: 16, as: Int32.self),
                                          x: finger.load(fromByteOffset: 32, as: Float.self),
                                          y: finger.load(fromByteOffset: 36, as: Float.self)))
            }
        }
        TrackpadGestures.receive(touches)
        return 0
    }

    /// Начать слушать все трекпады. Сколько нашлось; 0 — нет ни одного или нет библиотеки.
    static func start() -> Int {
        guard devices == nil, let functions, let list = functions.createList()?.takeRetainedValue() else { return 0 }
        let count = CFArrayGetCount(list)
        for index in 0..<count {
            let device = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(list, index))
            functions.register(device, callback)
            _ = functions.start(device, 0)
        }
        devices = list
        return count
    }

    static func stop() {
        guard let list = devices, let functions else { return }
        for index in 0..<CFArrayGetCount(list) {
            let device = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(list, index))
            functions.unregister(device, callback)
            functions.stop(device)
        }
        devices = nil
        TrackpadGestures.reset()
    }
}

// MARK: - Фильтр событий

/// Не отдаёт программам прокрутку и смахивания, пока на трекпаде пальцы, въехавшие с края.
private enum EventFilter {
    /// Прокрутка, поворот, начало и конец жеста, жест, щипок, смахивание, умное увеличение.
    private static let types: [UInt64] = [22, 18, 19, 20, 29, 30, 31, 32]
    private static var mask: CGEventMask { types.reduce(0) { $0 | (1 << $1) } }

    /// Трогается только с главного потока: там и ставится, и вызывается фильтр.
    nonisolated(unsafe) private static var port: CFMachPort?
    nonisolated(unsafe) private static var source: CFRunLoopSource?

    static var isInstalled: Bool { port != nil }

    private static let callback: CGEventTapCallBack = { _, type, event, _ in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Система выключает фильтр, если он задержался; включаем снова.
            if let port = EventFilter.port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        return TrackpadGestures.blocksEvents() ? nil : Unmanaged.passUnretained(event)
    }

    static func install() {
        guard port == nil,
              let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: callback, userInfo: nil) else { return }
        let runLoopSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        port = tap
        source = runLoopSource
    }

    static func remove() {
        guard let tap = port else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        port = nil
        source = nil
    }
}

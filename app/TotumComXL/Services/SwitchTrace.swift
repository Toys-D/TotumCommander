import Foundation
import os

/// Сколько длится переключение вкладки и где оно стоит — в миллисекундах.
///
/// `begin` — щелчок по вкладке, `mark` — пройденный этап, `step` — этап с замером. Пока идёт
/// переключение (`Recorder.window`), каждая остановка главного потока дольше
/// `Recorder.stallDuringSwitch` записывается: сколько он был занят и после какого этапа. Вне
/// переключения — остановки от `Recorder.stallOtherwise`: подвисание видно, откуда бы оно ни
/// пришло. Всё — в системный журнал, уровень notice:
///
///     /usr/bin/log show --last 5m --predicate 'category == "SwitchTrace"' --style compact
///
/// Строки без путей и имён файлов: этап, миллисекунды, число строк.
@MainActor
enum SwitchTrace {

    /// Сама арифметика, без часов и журнала, — её можно проверить.
    struct Recorder {
        static let window: TimeInterval = 5
        static let stallDuringSwitch: TimeInterval = 0.03
        static let stallOtherwise: TimeInterval = 0.15

        private(set) var label: String?
        private var started: TimeInterval = 0
        private var lastPhase = ""

        mutating func begin(_ label: String, at now: TimeInterval) -> String {
            self.label = label
            started = now
            lastPhase = "щелчок"
            return "\(label): начало"
        }

        func isActive(at now: TimeInterval) -> Bool {
            label != nil && now - started <= Self.window
        }

        /// Этап пройден. Вне переключения — nil: писать нечего.
        mutating func mark(_ phase: String, at now: TimeInterval) -> String? {
            guard isActive(at: now), let label else { return nil }
            lastPhase = phase
            return "\(label) +\(ms(now - started)) ms: \(phase)"
        }

        /// Этап занял `duration`. Короткие (до 5 мс) не пишутся.
        mutating func step(_ phase: String, duration: TimeInterval, endedAt now: TimeInterval) -> String? {
            guard isActive(at: now), let label else { return nil }
            lastPhase = phase
            guard duration >= 0.005 else { return nil }
            return "\(label) +\(ms(now - started)) ms: \(phase) — \(ms(duration)) ms"
        }

        /// Главный поток был занят `busy` без передышки.
        func stall(busy: TimeInterval, endedAt now: TimeInterval) -> String? {
            if isActive(at: now), let label {
                guard busy >= Self.stallDuringSwitch else { return nil }
                return "\(label) +\(ms(now - started)) ms: главный поток занят \(ms(busy)) ms (после «\(lastPhase)»)"
            }
            guard busy >= Self.stallOtherwise else { return nil }
            return "главный поток занят \(ms(busy)) ms"
        }

        private func ms(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }
    }

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.fcxl.filecommander",
                                    category: "SwitchTrace")
    private static var recorder = Recorder()
    private static var observer: CFRunLoopObserver?
    private static var busySince: TimeInterval = 0

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func begin(_ label: String) {
        write(recorder.begin(label, at: now))
    }

    static func mark(_ phase: String) {
        write(recorder.mark(phase, at: now))
    }

    @discardableResult
    static func step<T>(_ phase: String, _ work: () throws -> T) rethrows -> T {
        let started = now
        let result = try work()
        let ended = now
        write(recorder.step(phase, duration: ended - started, endedAt: ended))
        return result
    }

    /// Конец этапа, начатого в `started` (`ProcessInfo.systemUptime`), — для этапов, обернуть
    /// которые в `step` неудобно.
    static func stepEnded(_ phase: String, since started: TimeInterval) {
        let ended = now
        write(recorder.step(phase, duration: ended - started, endedAt: ended))
    }

    /// Следить за главным потоком: от пробуждения до засыпания цикла событий — сколько он был
    /// занят. Один раз, при запуске программы.
    static func watchMainThread() {
        guard observer == nil else { return }
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let watcher = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { _, activity in
            MainActor.assumeIsolated {
                let time = now
                if activity == .afterWaiting {
                    busySince = time
                } else if busySince > 0 {
                    write(recorder.stall(busy: time - busySince, endedAt: time))
                    busySince = 0
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watcher, .commonModes)
        observer = watcher
    }

    private static func write(_ line: String?) {
        guard let line else { return }
        log.notice("\(line, privacy: .public)")
    }
}

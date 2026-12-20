import Foundation

/// Когда окно «Вышла новая версия» пора показать снова.
///
/// Красная точка на кнопке настроек — единственный знак новой версии, и её легко не заметить.
/// Окно напоминает само; «Отмена» откладывает его на сутки — и пока программа открыта, и при
/// следующих запусках. Вышла версия ещё новее отложенной — напомнить сразу: это уже другая
/// новость. Выключенная проверка обновлений выключает и окно.
@MainActor
enum UpdateReminder {
    /// Версия, напоминание о которой отложили.
    static let remindVersionKey = "fcxl.updates.remindVersion"
    /// До какого времени о ней не напоминать.
    static let remindAfterKey = "fcxl.updates.remindAfter"
    static let snooze: TimeInterval = 24 * 60 * 60

    static func isDue(version: String?, checkEnabled: Bool, now: Date,
                      remindVersion: String?, remindAfter: Date?) -> Bool {
        guard let version, checkEnabled else { return false }
        guard let remindVersion, let remindAfter else { return true }
        if UpdateChecker.isNewer(version, than: remindVersion) { return true }
        // Срок дальше суток от «сейчас» бывает, только если часы перевели назад: тогда
        // отложенное могло бы молчать неделями.
        if remindAfter.timeIntervalSince(now) > snooze { return true }
        return now >= remindAfter
    }

    static func isDue(_ release: UpdateChecker.Release?, defaults: UserDefaults, now: Date) -> Bool {
        isDue(version: release?.version, checkEnabled: UpdateChecker.isEnabled(defaults), now: now,
              remindVersion: defaults.string(forKey: remindVersionKey),
              remindAfter: defaults.object(forKey: remindAfterKey) as? Date)
    }

    /// «Отмена» в окне: не напоминать об этой версии сутки.
    static func snoozeNow(_ release: UpdateChecker.Release, defaults: UserDefaults, now: Date) {
        defaults.set(release.version, forKey: remindVersionKey)
        defaults.set(now.addingTimeInterval(snooze), forKey: remindAfterKey)
    }
}

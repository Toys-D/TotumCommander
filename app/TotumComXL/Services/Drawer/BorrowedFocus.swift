import AppKit

/// Кто сейчас держит программу впереди и что делать, когда отпустят.
///
/// Жесты трекпада, клавиши и активный вид элементов (цветные переключатели и ползунки вместо
/// серых) macOS даёт только программе, которая впереди. Выдвижная панель — фоновая программа:
/// вперёд её выводят сама панель и её окно настроек, а потом фокус возвращается туда, где
/// человек был. Держателей двое, и они перекрываются: настройки открывают из панели, панель
/// под ними прячется — и, отдай она фокус сразу, окно настроек осталось бы неактивным. Поэтому
/// счёт общий: возвращает тот, кто отпустил последним.
struct FocusLedger {
    enum Holder { case drawer, settings }

    private(set) var holders: Set<Holder> = []
    /// Программу вывели вперёд сами (а не застали её там).
    private var took = false
    /// Пока держали, сменился рабочий стол: прежняя программа могла остаться на другом.
    private var spaceChanged = false

    /// Держатель просит фокус. Ответ — надо ли выводить программу вперёд.
    mutating func take(_ holder: Holder, frontmost: Bool) -> Bool {
        holders.insert(holder)
        guard !frontmost else { return false }
        took = true
        return true
    }

    /// Держатель отпустил. Пока есть другой — ничего; последний решает по общим правилам.
    mutating func release(_ holder: Holder, frontmost: Bool, spaceChanged: Bool,
                          ownerAlive: Bool) -> DrawerController.FocusReturn {
        holders.remove(holder)
        if spaceChanged { self.spaceChanged = true }
        guard holders.isEmpty else { return .none }
        defer { took = false; self.spaceChanged = false }
        return DrawerController.focusReturn(tookFocus: took, frontmost: frontmost,
                                            spaceChanged: self.spaceChanged, ownerAlive: ownerAlive)
    }
}

/// Тот же счёт, но с делом: вывести программу вперёд и вернуть фокус прежней.
@MainActor
final class BorrowedFocus {

    static let shared = BorrowedFocus()

    private var ledger = FocusLedger()
    /// Программа, где был фокус до нас.
    private var owner: NSRunningApplication?

    /// Панель или её настройки на экране.
    var isHeld: Bool { !ledger.holders.isEmpty }

    func take(_ holder: FocusLedger.Holder) {
        guard ledger.take(holder, frontmost: DrawerController.isFrontmost) else { return }
        owner = NSWorkspace.shared.frontmostApplication
        // Вежливую просьбу activate() система здесь отклоняет (проверено на macOS 27, из-под
        // двух разных программ): панель зовут сочетанием или жестом, окно настроек — из Totum,
        // и программа, что впереди, очередь не уступала. С этим флагом программа выходит вперёд.
        NSApp.activate(ignoringOtherApps: true)
    }

    func release(_ holder: FocusLedger.Holder, spaceChanged: Bool = false) {
        let previous = owner
        switch ledger.release(holder, frontmost: DrawerController.isFrontmost, spaceChanged: spaceChanged,
                              ownerAlive: previous.map { !$0.isTerminated } ?? false) {
        case .none:
            return
        case .toOwner:
            owner = nil
            guard let previous else { return }
            NSApp.yieldActivation(to: previous)
            _ = previous.activate(from: .current, options: [])
        case .stepDown:
            owner = nil
            NSApp.deactivate()
        }
    }
}

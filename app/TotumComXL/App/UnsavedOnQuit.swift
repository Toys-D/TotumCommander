import AppKit

/// Закрытие встроенного редактора с вопросом про несохранённое. Кладёт сюда его сам редактор
/// (Monaco или RTF) — так же, как печать (`PrintHandle`): текст и его сохранение живут в нём.
@MainActor
final class EditorCloseHandle {
    /// Есть что терять: несохранённый текст или правка, не дошедшая до архива.
    var hasUnsaved: (() -> Bool)?
    /// Закрыть, спросив про несохранённое. false — редактор остался открыт.
    var close: (() async -> Bool)?
}

/// Выход из программы при несохранённом тексте в редакторе: молча он не теряется.
///
/// Каждый редактор с несохранённым закрывается своим путём — с тем же вопросом «Сохранить /
/// Не сохранять / Отмена», что и при закрытии руками, — и только потом программа выходит.
/// «Отмена» в любом из них выход отменяет. Сюда сходятся все пути выхода (все они зовут
/// `NSApp.terminate`): ⌘Q, меню, Dock, выключение Mac, закрытие последнего окна, а у программы
/// выдвижной панели — «Закрыть выдвижную панель» и её выключение в настройках.
///
/// Вопрос асинхронный: текст сохраняется через страницу редактора. Поэтому выход сначала
/// отклоняется, а после ответов зовётся заново — уже без вопроса; так же устроено закрытие
/// окна редактора (`MonacoEditorWindow.windowShouldClose`). Ответ «позже» (`terminateLater`)
/// сюда не годится: AppKit ждёт его во вложенном цикле, а выход часто приходит блоком главной
/// очереди (просьба Totum панели), и тогда этот цикл не даёт очереди работать — вопрос,
/// который сам идёт через неё, так и не появился бы.
@MainActor
enum UnsavedOnQuit {

    /// Редактор, в котором может быть несохранённое.
    struct Editor {
        let hasUnsaved: () -> Bool
        /// Закрыть своим путём — с вопросом. false — человек ответил «Отмена» или сохранить
        /// не вышло.
        let close: () async -> Bool
    }

    static var editors: () -> [Editor] = openEditors
    static var terminate: () -> Void = { NSApp.terminate(nil) }
    /// Выход отменён человеком: что было затеяно ради него, отменяется тоже.
    static var cancelled: () -> Void = whenCancelled

    static func whenCancelled() {
        DrawerProgram.quitCancelled()
        AppLanguage.cancelRelaunch()
    }

    /// Все редакторы программы: окна редактора и правка, встроенная в окно, — в главном на
    /// месте панели, у выдвижной панели в окошке рядом, даже когда панель спрятана.
    static func openEditors() -> [Editor] {
        let windows = EditorWindowManager.shared.windows.map { window in
            Editor(hasUnsaved: { window.hasUnsaved }, close: { await window.closeAsking() })
        }
        let embedded = MainWindowController.all.map { controller in
            let split = controller.splitVC
            return Editor(hasUnsaved: { split.embeddedEditorHasUnsaved },
                          close: { await split.closeEmbeddedEditorAsking() })
        }
        return windows + embedded + [remoteCopies(.shared)]
    }

    /// Копии файлов с сервера и из архива, открытые в других программах: правки в них вернулись не
    /// все. Стоят последними — редактор, закрываясь, мог сохранить в такую копию и свой текст.
    static func remoteCopies(_ watcher: RemoteEditWatcher) -> Editor {
        Editor(hasUnsaved: { watcher.hasUnsent }, close: { await watcher.settleBeforeQuit() })
    }

    /// Идущий сейчас опрос редакторов.
    private(set) static var asking: Task<Void, Never>?
    /// На все вопросы ответили: выход, позванный заново, проходит без них.
    private static var answered = false

    /// Ответ на `applicationShouldTerminate`.
    static func shouldTerminate() -> NSApplication.TerminateReply {
        if answered { return .terminateNow }
        // Вопрос уже на экране (или текст ещё пишется) — второго не задаём.
        if asking != nil { return .terminateCancel }
        let unsaved = editors().filter { $0.hasUnsaved() }
        guard !unsaved.isEmpty else { return .terminateNow }
        asking = Task { @MainActor in
            var agreed = true
            for editor in unsaved where editor.hasUnsaved() {
                if !(await editor.close()) {
                    agreed = false
                    break
                }
            }
            asking = nil
            guard agreed else {
                cancelled()
                return
            }
            answered = true
            terminate()
            // Выход не состоялся по другой причине — в следующий раз спросим заново.
            answered = false
        }
        return .terminateCancel
    }
}

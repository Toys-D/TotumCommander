import AppKit

/// Однострочное значение — имя файла, папки, архива, — вставленное из многострочного текста.
/// Заголовок статьи, скопированный из PDF, приходит с переносами строк; они уходили в имя
/// файла, и строка списка расползалась на несколько.
enum OneLineText {

    /// Перенос строки вместе с пробелами вокруг — один пробел; переносы по краям — убрать.
    /// Текст без переносов возвращается как есть, с пробелами на концах: человек может как раз
    /// набирать пробел.
    nonisolated static func of(_ text: String) -> String {
        let breaks = CharacterSet.newlines
        guard text.unicodeScalars.contains(where: breaks.contains) else { return text }
        var result = String.UnicodeScalarView()
        var gap = String.UnicodeScalarView()
        var gapHasBreak = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                gap.append(scalar)
                if breaks.contains(scalar) { gapHasBreak = true }
                continue
            }
            if gapHasBreak {
                if !result.isEmpty { result.append(" ") }
            } else {
                result.append(contentsOf: gap)
            }
            gap.removeAll()
            gapHasBreak = false
            result.append(scalar)
        }
        if !gapHasBreak { result.append(contentsOf: gap) }
        return String(result)
    }

    /// То же — прямо в редакторе поля, пока его правят: вставили многострочное — в поле сразу
    /// одна строка, каретка после вставленного, отмена вернёт как было.
    @MainActor
    static func flatten(_ editor: NSTextView) {
        let text = editor.string
        let flat = of(text)
        guard flat != text else { return }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let caret = min(editor.selectedRange().upperBound, whole.length)
        let caretAfter = (of((text as NSString).substring(to: caret)) as NSString).length
        guard editor.shouldChangeText(in: whole, replacementString: flat) else { return }
        editor.replaceCharacters(in: whole, with: flat)
        editor.didChangeText()
        editor.setSelectedRange(NSRange(location: min(caretAfter, (flat as NSString).length), length: 0))
    }
}

/// Поле в одну строку: вставленные переносы строк становятся пробелами сразу, при вставке.
class OneLineTextField: NSTextField {
    override func textDidChange(_ notification: Notification) {
        if let editor = currentEditor() as? NSTextView { OneLineText.flatten(editor) }
        super.textDidChange(notification)
    }
}

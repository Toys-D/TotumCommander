import AppKit
import SwiftTerm

/// Копирование из терминала, в котором работает программа, забравшая мышь себе (tmux с
/// `mouse on`, htop, mc, vim). SwiftTerm отдаёт ей все нажатия, и своё выделение не
/// начинается; программа же копирует выделенное у себя кодом OSC 52.
enum TerminalClipboard {

    /// Отдать ли нажатие программе. С ⌥ — нет: выделяет сам терминал, как в iTerm2.
    nonisolated static func mouseGoesToProgram(modifiers: NSEvent.ModifierFlags) -> Bool {
        !modifiers.contains(.option)
    }

    /// Текст из кода OSC 52 «буферы;base64». tmux шлёт его без буфера («;…»), vim и neovim —
    /// с «c»; SwiftTerm брал только «c» и остальное молча отбрасывал. «?» — просьба прочитать
    /// буфер обмена Mac: не отвечаем.
    nonisolated static func text(fromOSC52 data: ArraySlice<UInt8>) -> String? {
        guard let separator = data.firstIndex(of: UInt8(ascii: ";")) else { return nil }
        let payload = data[data.index(after: separator)...]
        // Буфер обмена — для скопированного человеком, а не для потока с сервера.
        guard payload.count <= (maxCopiedBytes / 3 + 1) * 4 else { return nil }
        guard !payload.isEmpty, payload.first != UInt8(ascii: "?"),
              let decoded = Data(base64Encoded: Data(payload)), decoded.count <= maxCopiedBytes,
              let text = String(data: decoded, encoding: .utf8), !text.isEmpty
        else { return nil }
        return text
    }

    /// Предел скопированного: мегабайт текста.
    nonisolated static let maxCopiedBytes = 1 << 20

    /// Настройка «Программы в терминале могут писать в буфер обмена». Любой вывод — в том числе
    /// `cat` чужого файла на сервере — может нести OSC 52 и молча подменить скопированное
    /// человеком; кому это не нужно, выключает.
    nonisolated static let allowWriteKey = "terminalAllowsClipboardWrite"

    nonisolated static var isWriteAllowed: Bool {
        UserDefaults.standard.object(forKey: allowWriteKey) as? Bool ?? true
    }

    /// Подключить к терминалу: скопированное программой кодом OSC 52 — в буфер обмена Mac
    /// (`write` и `allowed` подменяют проверки).
    @MainActor
    static func install(on view: TerminalView,
                        allowed: @escaping @Sendable () -> Bool = { isWriteAllowed },
                        write: @escaping @MainActor (String) -> Void = toPasteboard) {
        view.getTerminal().registerOscHandler(code: 52) { data in
            guard allowed(), let copied = text(fromOSC52: data) else { return }
            DispatchQueue.main.async { write(copied) }
        }
    }

    @MainActor
    static func toPasteboard(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

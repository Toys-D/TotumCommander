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
        guard !payload.isEmpty, payload.first != UInt8(ascii: "?"),
              let decoded = Data(base64Encoded: Data(payload)),
              let text = String(data: decoded, encoding: .utf8), !text.isEmpty
        else { return nil }
        return text
    }

    /// Подключить к терминалу: скопированное программой кодом OSC 52 — в буфер обмена Mac
    /// (`write` подменяют проверки).
    @MainActor
    static func install(on view: TerminalView, write: @escaping @MainActor (String) -> Void = toPasteboard) {
        view.getTerminal().registerOscHandler(code: 52) { data in
            guard let copied = text(fromOSC52: data) else { return }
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

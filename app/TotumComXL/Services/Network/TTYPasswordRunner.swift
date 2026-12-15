import Darwin
import Foundation
import SwiftTerm

/// Запуск утилиты, которая спрашивает пароль у своего терминала (`smbutil view` без `-N`).
///
/// Пароль уходит в её терминал, а не в строку запуска: строку запуска (`smbutil view
/// //логин:пароль@сервер`) любой пользователь этого Mac видит в `ps`, пока утилита работает.
/// Без терминала `smbutil` пароль не спрашивает вовсе — входной поток она не читает, —
/// поэтому ей даётся псевдотерминал, как оболочке во вкладке терминала.
enum TTYPasswordRunner {
    struct Result: Equatable {
        /// Код выхода; −1 — не дождались и остановили.
        var status: Int32
        /// Всё, что утилита написала в терминал (вывод и ошибки вместе), строки через "\n".
        var output: String
    }

    /// Запустить `executable` с `arguments`, на вопрос с `prompt` ответить `password`.
    /// nil — не удалось запустить.
    static func run(_ executable: String, arguments: [String], password: String,
                    prompt: String = "assword", timeout: TimeInterval = 5) -> Result? {
        var size = winsize(ws_row: 24, ws_col: 250, ws_xpixel: 0, ws_ypixel: 0)
        let env = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        guard let child = PseudoTerminalHelpers.fork(andExec: executable, args: [executable] + arguments,
                                                     env: env, desiredWindowSize: &size)
        else { return nil }
        defer { close(child.masterFd) }

        let deadline = Date().addingTimeInterval(timeout)
        var collected = Data()
        var answered = false
        var timedOut = false
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let left = deadline.timeIntervalSinceNow
            if left <= 0 { timedOut = true; break }
            var waiting = pollfd(fd: child.masterFd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, Int32(max(1, min(left, 0.25) * 1000)))
            if ready < 0 { if errno == EINTR { continue } else { break } }
            if ready == 0 { continue }
            let count = read(child.masterFd, &buffer, buffer.count)
            if count <= 0 { break }   // утилита закрыла терминал — вышла
            collected.append(contentsOf: buffer[0..<count])
            if !answered, String(decoding: collected, as: UTF8.self).contains(prompt) {
                answered = true
                let line = Array((password + "\n").utf8)
                _ = line.withUnsafeBufferPointer { write(child.masterFd, $0.baseAddress, $0.count) }
            }
        }
        if timedOut { kill(child.pid, SIGKILL) }
        var status: Int32 = 0
        while waitpid(child.pid, &status, 0) < 0, errno == EINTR {}
        let exited = (status & 0x7f) == 0
        let text = String(decoding: collected, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        return Result(status: timedOut || !exited ? -1 : (status >> 8) & 0xff, output: text)
    }
}

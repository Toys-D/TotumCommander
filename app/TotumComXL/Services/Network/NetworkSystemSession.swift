import Foundation
import NetFS

/// Папки сервера руками самой системы — так их получает Finder.
///
/// Finder папки сервера не читает сам: он просит системную службу входа (NetAuth) открыть сеанс,
/// перечислить папки и закрыть его. Входит служба сама — паролем, который Finder сохранил в
/// связке ключей (эту запись отдают только ей), — и без окна, если сервер ей «знаком». Mac из
/// Bonjour знаком под именем службы («MacBook Air — Anna._smb._tcp.local»); по адресу или имени
/// .local служба входит туда гостем.
///
/// Открытого способа у Apple нет. NetFS без окна входит, перечисляет папки и тут же закрывает
/// сеанс, отвечая «папка не выбрана» (−6003), — списка не отдаёт. `smbutil` в связку ключей не
/// ходит. Поэтому здесь — те же вызовы NetAuth, что у sharingd (на нём держится «Сеть» в Finder):
/// открыть сеанс, перечислить папки, закрыть. Не окажется их в будущей системе — шаг
/// пропускается, остальное работает, как прежде (утилита, гость, своё окно входа).
enum NetworkSystemSession {

    struct Listing: Equatable {
        var shares: [String]
        /// Служба вошла гостем: пароля для этого сервера она не знает.
        var asGuest: Bool
    }

    enum Outcome: Equatable {
        case listed(Listing)
        case failed(Int32)
        /// Вызовов NetAuth в этой системе нет.
        case unavailable

        /// Для журнала.
        var traceText: String {
            switch self {
            case .listed(let listing): return "\(listing.shares.count)\(listing.asGuest ? " (гость)" : "")"
            case .failed(let status): return "\(status)"
            case .unavailable: return "нет вызовов NetAuth"
            }
        }
    }

    /// Ответ службы — в папки. Служебные (с «$» на конце), принтеры и каналы — не папки. Гостю
    /// Mac показывает «домашнюю папку» гостя — nobody, — открыть её нельзя, это тоже не папка.
    nonisolated static func listing(sessionInfo: [String: Any]?, shares: [String: Any]?) -> Listing {
        let asGuest = (sessionInfo?["MountedByGuest"] as? NSNumber)?.boolValue ?? false
        var names: [String] = []
        for (name, value) in shares ?? [:] {
            let type = (value as? [String: Any])?["NetShareTypeStr"] as? String
            if let type, type.caseInsensitiveCompare("Disk") != .orderedSame { continue }
            if name.isEmpty || name.hasSuffix("$") { continue }
            if asGuest && name == "nobody" { continue }
            names.append(name)
        }
        names.sort { $0.compare($1, options: [.caseInsensitive, .numeric]) == .orderedAscending }
        return Listing(shares: names, asGuest: asGuest)
    }

    /// Папки сервера `url` (без папки в адресе) — без окна. Не ответила за `timeout` — ждать
    /// нечего: вызов досидит своё в фоне и сам закроет сеанс.
    nonisolated static func list(url: URL, timeout: TimeInterval = 8) async -> Outcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            let once = OnceFlag()
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = listNow(url: url)
                if once.claim() { continuation.resume(returning: outcome) }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if once.claim() { continuation.resume(returning: .failed(Int32(ETIMEDOUT))) }
            }
        }
    }

    // MARK: - Вызовы NetAuth

    // Подписи сняты с самого NetAuth (macOS 15–27): открыть — адрес, параметры входа, сведения
    // о сеансе (+1), сеанс; перечислить — сеанс, параметры, папки (+1); закрыть — сеанс.
    private typealias OpenSession = @convention(c) (
        CFURL, CFDictionary?, UnsafeMutablePointer<Unmanaged<CFDictionary>?>?,
        UnsafeMutablePointer<UnsafeMutableRawPointer?>?) -> Int32
    private typealias EnumerateShares = @convention(c) (
        UnsafeMutableRawPointer, CFDictionary?, UnsafeMutablePointer<Unmanaged<CFDictionary>?>?) -> Int32
    private typealias CloseSession = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private struct Calls {
        let open: OpenSession
        let enumerate: EnumerateShares
        let close: CloseSession
    }

    private nonisolated(unsafe) static let calls: Calls? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/NetAuth.framework/NetAuth", RTLD_NOW),
              let open = dlsym(handle, "NAOpenSessionSync"),
              let enumerate = dlsym(handle, "NAEnumerateSharesSync"),
              let close = dlsym(handle, "NACloseSessionSync")
        else { return nil }
        return Calls(open: unsafeBitCast(open, to: OpenSession.self),
                     enumerate: unsafeBitCast(enumerate, to: EnumerateShares.self),
                     close: unsafeBitCast(close, to: CloseSession.self))
    }()

    private nonisolated static func listNow(url: URL) -> Outcome {
        guard let calls else { return .unavailable }
        // Без окна: не знает пароля — входит гостем или отказывает, но ничего не показывает.
        let options = [kNAUIOptionKey as String: kNAUIOptionNoUI as String] as CFDictionary
        var info: Unmanaged<CFDictionary>?
        var session: UnsafeMutableRawPointer?
        let opened = calls.open(url as CFURL, options, &info, &session)
        let sessionInfo = info?.takeRetainedValue() as? [String: Any]
        guard opened == 0, let session else { return .failed(opened == 0 ? -1 : opened) }
        defer { _ = calls.close(session) }

        var shares: Unmanaged<CFDictionary>?
        let listed = calls.enumerate(session, nil, &shares)
        let shareInfo = shares?.takeRetainedValue() as? [String: Any]
        guard listed == 0 else { return .failed(listed) }
        return .listed(listing(sessionInfo: sessionInfo, shares: shareInfo))
    }
}

/// Ответ приходит один раз: от системы или от таймера — кто первый.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return false }
        done = true
        return true
    }
}

import AppKit
import UniformTypeIdentifiers

/// Application icons, remembered.
///
/// Asking the system for a program's icon costs about a tenth of a millisecond: it opens the
/// bundle and goes through LaunchServices. An icon by file TYPE — what every ordinary file
/// uses — is free next to that. A folder of programs is therefore a folder where every single
/// row pays the expensive price, on every cursor move and every scroll tick, and it shows:
/// /Applications dragged while ordinary folders flew.
///
/// This lives apart from any one view because all three list modes draw the same icons, and
/// each of them had its own uncached copy of this code — which is why fixing the detailed list
/// alone left the brief one, where three times as many rows are on screen at once, still slow.
///
/// На сетевом диске цена другая: чтобы дать значок, система регистрирует пакет и читает его
/// по сети — исполняемый файл целиком, секунды на программу. Папка с программами на чужом
/// компьютере («Загрузки») стояла намертво, пока не прочтутся все. Там строка сразу получает
/// общий значок программы, а настоящий спрашивается в фоне, по одной программе за раз, и
/// приходит уведомлением `didLoad` — виды перерисовывают эту строку.
enum AppIconCache {

    private static var cache: [String: NSImage] = [:]
    /// Ответы системы из фона, ещё не подогнанные под размер: виды просят разные.
    private static var fetched: [String: NSImage] = [:]
    /// Пакеты, за значком которых сейчас ходят по сети.
    private static var loading: Set<String> = []
    private static var placeholders: [String: NSImage] = [:]
    private static let queue = DispatchQueue(label: "AppIconCache.network", qos: .utility)

    /// Настоящий значок программы с сетевого диска пришёл. В `userInfo["path"]` — её путь.
    static let didLoad = Notification.Name("AppIconCache.didLoad")

    static let systemFetch: (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }
    /// Откуда берётся значок. Подменяется в проверках: настоящий ответ системы ради пакета
    /// регистрирует его в LaunchServices.
    nonisolated(unsafe) static var fetch: (String) -> NSImage = systemFetch

    /// За значком `path` сейчас ходят по сети — то, что выдано, пока общий значок.
    @MainActor
    static func isLoading(_ path: String) -> Bool { loading.contains(path) }

    /// The icon for a program at `path`, sized for the list.
    ///
    /// The bundle's modification time is part of the key, so a program replaced by an update
    /// gets its new icon with nothing to invalidate. A stat is free next to what it protects.
    ///
    /// The image is COPIED before being resized: the one the system hands back is shared, and
    /// setting its size in place changes the icon for everyone else holding it.
    @MainActor
    static func icon(path: String, size: CGFloat) -> NSImage {
        var info = stat()
        let found = lstat(path, &info) == 0
        let stamp = found ? info.st_mtimespec.tv_sec : 0
        let key = "\(path)|\(Int(size))|\(stamp)"
        if let cached = cache[key] { return cached }

        let fetchKey = "\(path)|\(stamp)"
        let system: NSImage
        if let ready = fetched[fetchKey] {
            system = ready
        } else if VolumeInterfaceDetector.isOnNetworkVolume(path) {
            let isDirectory = found && (info.st_mode & S_IFMT) == S_IFDIR
            load(path: path, fetchKey: fetchKey)
            return placeholder(for: path, isDirectory: isDirectory, size: size)
        } else {
            system = fetch(path)
        }
        let icon = (system.copy() as? NSImage) ?? system
        icon.size = NSSize(width: size, height: size)
        // A folder of programs is a few dozen entries; clearing wholesale beats tracking
        // least-recently-used at this size.
        if cache.count > 512 { cache.removeAll() }
        cache[key] = icon
        return icon
    }

    /// Forget everything. Not needed in the ordinary way of things — the key carries the
    /// bundle's modification time — but tests want a clean slate.
    @MainActor
    static func forget() {
        cache.removeAll()
        fetched.removeAll()
        loading.removeAll()
        placeholders.removeAll()
    }

    /// Один поход в фоне на пакет: размеры нарезаются уже из ответа. Очередь последовательная —
    /// сеть и LaunchServices не заваливаются десятками запросов разом.
    @MainActor
    private static func load(path: String, fetchKey: String) {
        guard !loading.contains(path) else { return }
        loading.insert(path)
        let fetch = fetch
        queue.async {
            nonisolated(unsafe) let system = fetch(path)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard loading.remove(path) != nil else { return }   // forget() между делом
                    if fetched.count > 512 { fetched.removeAll() }
                    fetched[fetchKey] = system
                    NotificationCenter.default.post(name: didLoad, object: nil, userInfo: ["path": path])
                }
            }
        }
    }

    /// Общий значок по типу — программы, пакета, файла: его система даёт, не читая пакет.
    @MainActor
    private static func placeholder(for path: String, isDirectory: Bool, size: CGFloat) -> NSImage {
        let ext = (path as NSString).pathExtension.lowercased()
        let key = "\(ext)|\(isDirectory)|\(Int(size))"
        if let ready = placeholders[key] { return ready }
        let type = isDirectory
            ? (ext.isEmpty ? .folder : UTType(filenameExtension: ext, conformingTo: .directory) ?? .folder)
            : (ext.isEmpty ? .data : UTType(filenameExtension: ext) ?? .data)
        let system = NSWorkspace.shared.icon(for: type)
        let icon = (system.copy() as? NSImage) ?? system
        icon.size = NSSize(width: size, height: size)
        placeholders[key] = icon
        return icon
    }
}

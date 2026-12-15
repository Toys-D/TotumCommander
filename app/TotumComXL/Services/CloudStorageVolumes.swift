import Foundation

/// Облачные диски, подключённые их родными программами через File Provider macOS:
/// «Google Drive for desktop», OneDrive, Dropbox. Все они живут в `~/Library/CloudStorage/`,
/// и ходить по ним можно как по обычным папкам — без rclone и без квот Google.
/// iCloud здесь пропускается: у него своя кнопка через «Mobile Documents».
enum CloudStorageVolumes {
    struct Volume: Equatable {
        let label: String
        let path: String
        /// Известное облако, если папка его; незнакомый поставщик — nil.
        var provider: CloudProvider? = nil
    }

    static let root = NSHomeDirectory() + "/Library/CloudStorage"

    /// Папки поставщиков, как они лежат на диске. Полоса зовёт это при каждой перерисовке,
    /// и не раз (по кнопке на диск), потому ответ помнится секунду — измерено в пробе
    /// стеков: чтение каталога шло из отрисовки.
    private static var memo: (root: String, at: Date, volumes: [Volume])?
    private static let memoLock = NSLock()

    static func volumes(in root: String = root, now: Date = Date()) -> [Volume] {
        memoLock.lock()
        if let memo, memo.root == root, now.timeIntervalSince(memo.at) < 1 {
            memoLock.unlock()
            return memo.volumes
        }
        memoLock.unlock()
        let scanned = scan(root)
        memoLock.lock(); memo = (root, now, scanned); memoLock.unlock()
        return scanned
    }

    private static func scan(_ root: String) -> [Volume] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        return labeled(names.sorted().compactMap { name in
            var isDir: ObjCBool = false
            guard !name.hasPrefix("."), fm.fileExists(atPath: root + "/" + name, isDirectory: &isDir),
                  isDir.boolValue, let label = label(forFolder: name) else { return nil }
            return Volume(label: label, path: root + "/" + name, provider: CloudProvider.match(folder: name))
        })
    }

    /// Имя кнопки по имени папки: «GoogleDrive-почта» → «Google Drive», «OneDrive-Personal»
    /// → «OneDrive». Папки iCloud — nil: они не сюда.
    static func label(forFolder name: String) -> String? {
        switch CloudProvider.match(folder: name) {
        case .icloud?: return nil
        case let known?: return known.title
        case nil: return name.split(separator: "-").first.map(String.init) ?? name
        }
    }

    /// Аккаунт, к которому относится папка поставщика: то, что он дописал после своего
    /// имени. «GoogleDrive-ivan@example.com» → «ivan@example.com», «OneDrive-Personal» →
    /// «Personal». Без приписки (просто «Dropbox») — nil.
    static func account(forFolder name: String) -> String? {
        guard let provider = CloudProvider.match(folder: name), provider != .icloud,
              let prefix = provider.folderPrefixes.first(where: {
                  name.hasPrefix($0 + "-") || name.hasPrefix($0 + " ") }) else { return nil }
        let rest = name.dropFirst(prefix.count + 1).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }

    /// Имена кнопок, когда у облака несколько аккаунтов: «Google Drive · ivan» и «Google Drive
    /// · work». Один аккаунт — имя облака, как было. Почта — до «@»; если начала совпали,
    /// вся почта: две кнопки с одним именем не различить.
    static func labeled(_ volumes: [Volume]) -> [Volume] {
        var result = volumes
        let byProvider = Dictionary(grouping: volumes.indices.filter { volumes[$0].provider != nil },
                                    by: { volumes[$0].provider! })
        for (provider, indices) in byProvider where indices.count > 1 {
            let folders = indices.map { (volumes[$0].path as NSString).lastPathComponent }
            let full = folders.map { account(forFolder: $0) ?? $0 }
            let short = full.map { $0.split(separator: "@").first.map(String.init) ?? $0 }
            let names = Set(short).count == short.count ? short : full
            for (n, i) in indices.enumerated() {
                result[i] = Volume(label: "\(provider.title) · \(names[n])", path: volumes[i].path,
                                   provider: provider)
            }
        }
        return result
    }

    /// Корень облачного диска: выше него лежит служебная папка CloudStorage, куда «..»
    /// вести не должно, как и из корня iCloud Drive.
    /// Только строки: путь может лежать на сетевом томе, и вопрос к нему ждал бы сервер.
    static func isRoot(_ path: String, root: String = root) -> Bool {
        let std = PlainPath.of(path)
        let base = PlainPath.of(root)
        return (std as NSString).deletingLastPathComponent == base && std != base
    }
}

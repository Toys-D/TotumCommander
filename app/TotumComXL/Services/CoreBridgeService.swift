import Foundation
import FCXLBridgeObjC

struct DuplicateGroup: Identifiable {
    let id = UUID()
    let size: UInt64
    let hash: String
    let files: [String]
}

struct SearchHit: Identifiable, Hashable {
    let path: String
    let name: String
    let lineNumber: UInt64?
    let column: UInt64?
    let lineContent: String?
    let dateModified: Date?
    let size: UInt64?
    let isDirectory: Bool
    /// How many lines of the file matched — a content find stands for all of them and shows
    /// the first. 1 for everything that is not a content find.
    var matchCount: Int = 1

    var id: String {
        if let lineNumber {
            return "\(path)#\(lineNumber):\(column ?? 0)"
        }
        return path
    }
}

struct ArchiveListEntry: Hashable {
    let path: String
    let uncompressedSize: UInt64
    let compressedSize: UInt64
    let isDirectory: Bool
}

enum ArchiveCreationFormat: String, CaseIterable, Identifiable {
    case zip = "ZIP"
    case tar = "TAR"
    case tarGz = "TAR.GZ"
    case sevenZip = "7Z"
    case tarBz2 = "TAR.BZ2"
    case tarXz = "TAR.XZ"
    case tarZst = "TAR.ZST"
    case tarLz = "TAR.LZ"
    case tarLz4 = "TAR.LZ4"
    case iso = "ISO"

    var id: String { rawValue }
}

final class CoreBridgeService {
    private let fileSystemBridge = FCXLFileSystemBridge()
    private let searchBridge = FCXLSearchBridge()
    private let archiveBridge = FCXLArchiveBridge()

    func listDirectory(path: String, showHidden: Bool = false) throws -> [FileItem] {
        let rawItems = try fileSystemBridge.listDirectory(path, showHidden: showHidden)
        return convertRawFileItems(rawItems)
    }

    func listDirectoryFast(path: String, showHidden: Bool = false) throws -> [FileItem] {
        let rawItems = try fileSystemBridge.listDirectoryFast(path, showHidden: showHidden)
        return convertRawFileItems(rawItems, skipExpensiveFallback: true)
    }

    /// Ultra-fast listing via readdir() only — no stat() calls.
    /// Returns names, types, hidden flags. Size/dates/permissions/owner are empty.
    func listDirectoryNamesOnly(path: String, showHidden: Bool = false) throws -> [FileItem] {
        let rawItems = try fileSystemBridge.listDirectoryNamesOnly(path, showHidden: showHidden)
        return convertRawFileItems(rawItems, skipExpensiveFallback: true)
    }

    private func convertRawFileItems(_ rawItems: [[String: Any]], skipExpensiveFallback: Bool = false) -> [FileItem] {
        let fileManager = skipExpensiveFallback ? nil : FileManager.default
        return rawItems.compactMap { raw -> FileItem? in
            guard
                let name = raw["name"] as? String,
                let itemPath = raw["path"] as? String,
                let ext = raw["extension"] as? String,
                let isDirectory = raw["isDirectory"] as? Bool,
                let isHidden = raw["isHidden"] as? Bool,
                let isSymlink = raw["isSymlink"] as? Bool
            else {
                return nil
            }

            let sizeValue = (raw["size"] as? NSNumber)?.uint64Value ?? 0
            // -1 when the volume never reported one; only the bulk listing fills it.
            let entryCount = (raw["entryCount"] as? NSNumber)?.intValue ?? -1
            var permissions = raw["permissions"] as? String ?? ""
            var dateModified = raw["dateModified"] as? Date
            var dateCreated = raw["dateCreated"] as? Date
            var owner = raw["owner"] as? String ?? ""

            if let fileManager,
               permissions.isEmpty || dateModified == nil || dateCreated == nil || owner.isEmpty {
                if let attributes = try? fileManager.attributesOfItem(atPath: itemPath) {
                    if permissions.isEmpty {
                        let mask = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
                        permissions = String(format: "%03o", mask & 0o777)
                    }
                    if dateModified == nil {
                        dateModified = attributes[.modificationDate] as? Date
                    }
                    if dateCreated == nil {
                        dateCreated = attributes[.creationDate] as? Date
                    }
                    if owner.isEmpty {
                        owner = (attributes[.ownerAccountName] as? String) ?? ""
                    }
                }
            }

            let dateAdded: Date? = try? URL(fileURLWithPath: itemPath)
                .resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate

            // Hard link count via lstat (cheap syscall, already cached by FS)
            var nlink: UInt = 1
            var statBuf = stat()
            if lstat(itemPath, &statBuf) == 0 {
                nlink = UInt(statBuf.st_nlink)
            }

            var linkTarget: String?
            if isSymlink {
                if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: itemPath) {
                    if dest.hasPrefix("/") {
                        linkTarget = dest
                    } else {
                        linkTarget = URL(fileURLWithPath: dest,
                                         relativeTo: URL(fileURLWithPath: itemPath).deletingLastPathComponent())
                            .standardized.path
                    }
                }
            }

            return FileItem(
                path: itemPath,
                name: name,
                fileExtension: ext,
                size: sizeValue,
                isDirectory: isDirectory,
                isHidden: isHidden,
                isSymlink: isSymlink,
                isAlias: (raw["isAlias"] as? Bool) ?? false,
                symlinkTarget: linkTarget,
                hardlinkCount: nlink,
                permissions: permissions,
                dateModified: dateModified ?? Date.distantPast,
                dateCreated: dateCreated,
                dateAdded: dateAdded,
                owner: owner,
                entryCount: entryCount
            )
        }
    }

    func parentPath(for path: String) throws -> String {
        let rawParent = try fileSystemBridge.parentPath(path)
        return rawParent as String
    }

    func listArchiveEntries(archivePath: String, password: String = "") throws -> [ArchiveListEntry] {
        let effective = password.isEmpty
            ? (ArchivePasswords.remembered(for: archivePath) ?? "") : password
        let rawItems = try archiveBridge.listEntries(inArchive: archivePath, password: effective)

        return rawItems.compactMap { raw in
            guard
                let entryPath = raw["path"] as? String,
                let isDirectory = raw["isDirectory"] as? Bool
            else {
                return nil
            }

            return ArchiveListEntry(
                path: entryPath,
                uncompressedSize: (raw["size"] as? NSNumber)?.uint64Value ?? 0,
                compressedSize: (raw["compressedSize"] as? NSNumber)?.uint64Value ?? 0,
                isDirectory: isDirectory
            )
        }
    }

    func extractArchiveAll(archivePath: String,
                           destinationPath: String,
                           overwriteExisting: Bool,
                           password: String = "",
                           entries knownEntries: [ArchiveListEntry]? = nil,
                           progress: @escaping (String, Double, Int64, Int64, Int, Int) -> Void) throws {
        // Архив из сети: всё вынутое получит его признак карантина. `knownEntries` — список,
        // уже прочитанный вызывающим: у сжатого tar второе чтение — лишний проход по архиву.
        try ArchiveQuarantine.extracting(
            archivePath, into: destinationPath, overwriteExisting: overwriteExisting,
            entries: {
                try knownEntries ?? listArchiveEntries(archivePath: archivePath, password: password)
            },
            extract: {
                _ = try archiveBridge.extractAll(
                    fromArchive: archivePath,
                    toDestination: destinationPath,
                    overwriteExisting: overwriteExisting,
                    password: password.isEmpty
                        ? (ArchivePasswords.remembered(for: archivePath) ?? "") : password
                ) { currentFile, progressValue, bytesDone, bytesTotal, filesDone, filesTotal in
                    progress(
                        currentFile,
                        progressValue,
                        bytesDone,
                        bytesTotal,
                        Int(filesDone),
                        Int(filesTotal)
                    )
                }
            })
    }

    /// Сколько байт выйдет по каждому пути архива (папка — всё под ней): для хода извлечения.
    /// Считает ядро по своему списку — без перевода сюда всех записей огромного архива.
    func plannedArchiveBytes(archivePath: String, entries: [String]) -> [String: Int64] {
        let password = ArchivePasswords.remembered(for: archivePath) ?? ""
        guard let sums = try? archiveBridge.plannedBytes(forEntries: entries, inArchive: archivePath,
                                                          password: password),
              sums.count == entries.count else { return [:] }
        return Dictionary(zip(entries, sums.map(\.int64Value)), uniquingKeysWith: { first, _ in first })
    }

    func extractArchiveEntry(archivePath: String,
                             entryPath: String,
                             destinationPath: String) throws {
        // Одна запись из скачанного архива — то же скачанное: признак карантина идёт с ней.
        let quarantine = ArchiveQuarantine(archivePath: archivePath)
        defer { quarantine?.mark(extracted: entryPath, under: destinationPath) }
        _ = try archiveBridge.extractEntry(
            inArchive: archivePath,
            entryPath: entryPath,
            destinationPath: destinationPath,
            password: ArchivePasswords.remembered(for: archivePath) ?? ""
        )
    }

    func createArchive(archivePath: String,
                       format: ArchiveCreationFormat,
                       sources: [String],
                       includeSubfolders: Bool,
                       preservePaths: Bool,
                       compressionLevel: Int,
                       password: String = "",
                       links: ArchiveLinkMode = .keep,
                       progress: ((String, Int64, Int64, Int, Int, Int64) -> Void)? = nil) throws {
        _ = try archiveBridge.createArchive(
            atPath: archivePath,
            format: format.rawValue,
            sources: sources,
            includeSubfolders: includeSubfolders,
            preservePaths: preservePaths,
            compressionLevel: compressionLevel,
            password: password,
            links: links.bridgeValue,
            progressCallback: { currentFile, bytesRead, bytesTotal, filesDone, filesTotal, compressedBytes in
                progress?(
                    currentFile,
                    bytesRead,
                    bytesTotal,
                    Int(filesDone),
                    Int(filesTotal),
                    compressedBytes
                )
            }
        )
    }

    func addFilesToArchive(archivePath: String,
                           filePaths: [String],
                           basePath: String,
                           progress: ((String, Int64, Int64, Int, Int, Int64) -> Void)? = nil) throws {
        // Архив под паролем: добавленное закрывается тем же паролем, что и всё остальное в нём.
        _ = try archiveBridge.addFiles(
            toArchive: archivePath,
            files: filePaths,
            basePath: basePath,
            password: ArchivePasswords.remembered(for: archivePath) ?? "",
            progressCallback: { currentFile, bytesRead, bytesTotal, filesDone, filesTotal, compressedBytes in
                progress?(
                    currentFile,
                    bytesRead,
                    bytesTotal,
                    Int(filesDone),
                    Int(filesTotal),
                    compressedBytes
                )
            }
        )
    }

    func deleteEntriesFromArchive(archivePath: String,
                                  entryPaths: [String],
                                  progress: ((String, Int64, Int64, Int, Int, Int64) -> Void)? = nil) throws {
        _ = try archiveBridge.deleteEntries(
            fromArchive: archivePath,
            entries: entryPaths,
            progressCallback: { currentFile, bytesRead, bytesTotal, filesDone, filesTotal, compressedBytes in
                progress?(
                    currentFile,
                    bytesRead,
                    bytesTotal,
                    Int(filesDone),
                    Int(filesTotal),
                    compressedBytes
                )
            }
        )
    }

    func renameEntryInArchive(archivePath: String,
                              oldEntryPath: String,
                              newEntryPath: String,
                              progress: ((String, Int64, Int64, Int, Int, Int64) -> Void)? = nil) throws {
        _ = try archiveBridge.renameEntry(
            inArchive: archivePath,
            oldEntry: oldEntryPath,
            newEntry: newEntryPath,
            progressCallback: { currentFile, bytesRead, bytesTotal, filesDone, filesTotal, compressedBytes in
                progress?(
                    currentFile,
                    bytesRead,
                    bytesTotal,
                    Int(filesDone),
                    Int(filesTotal),
                    compressedBytes
                )
            }
        )
    }

    func cancelArchiveOperations() {
        archiveBridge.cancelCurrentArchiveOperation()
    }

    func copyItem(from source: String, to destination: String) throws {
        _ = try fileSystemBridge.copyItem(atPath: source, toPath: destination)
    }

    func moveItem(from source: String, to destination: String) throws {
        _ = try fileSystemBridge.moveItem(atPath: source, toPath: destination)
    }

    func trashItem(path: String) throws {
        _ = try fileSystemBridge.trashItem(atPath: path)
    }

    func createDirectory(path: String) throws {
        _ = try fileSystemBridge.createDirectory(atPath: path)
    }

    func homePath() -> String {
        NSHomeDirectory()
    }

    func searchFiles(rootPath: String,
                     pattern: String,
                     useRegex: Bool,
                     recursive: Bool = true,
                     includeHidden: Bool = false) throws -> [SearchHit] {
        let rawItems = try searchBridge.findFiles(
            atPath: rootPath,
            pattern: pattern,
            useRegex: useRegex,
            recursive: recursive,
            includeHidden: includeHidden
        )

        return rawItems.compactMap { raw in
            guard
                let path = raw["path"] as? String,
                let name = raw["name"] as? String
            else {
                return nil
            }

            return SearchHit(
                path: path,
                name: name,
                lineNumber: nil,
                column: nil,
                lineContent: nil,
                dateModified: raw["dateModified"] as? Date,
                size: (raw["size"] as? NSNumber)?.uint64Value,
                isDirectory: (raw["isDirectory"] as? NSNumber)?.boolValue ?? false
            )
        }
    }

    func advancedSearch(rootPath: String, pattern: String, useRegex: Bool,
                        recursive: Bool = true, includeHidden: Bool = false,
                        minSize: UInt64 = 0, maxSize: UInt64 = 0,
                        dateFrom: Date? = nil, dateTo: Date? = nil,
                        typeFilter: Int = 0,
                        excludePatterns: [String] = [],
                        onScanDir: ((String) -> Void)? = nil,
                        onFound: (([SearchHit]) -> Void)? = nil) throws -> [SearchHit] {
        let rawItems = try searchBridge.advancedSearch(
            atPath: rootPath, pattern: pattern, useRegex: useRegex,
            recursive: recursive, includeHidden: includeHidden,
            minSize: minSize, maxSize: maxSize,
            dateFrom: dateFrom?.timeIntervalSince1970 ?? 0,
            dateTo: dateTo?.timeIntervalSince1970 ?? 0,
            typeFilter: Int32(typeFilter),
            excludePatterns: excludePatterns,
            onScanDir: onScanDir,
            onFound: onFound.map { told in { batch in told(batch.compactMap(Self.nameHit)) } }
        )
        return rawItems.compactMap(Self.nameHit)
    }

    /// A find of the name search, as the bridge hands it over.
    private static func nameHit(_ raw: [String: Any]) -> SearchHit? {
        guard let path = raw["path"] as? String, let name = raw["name"] as? String else { return nil }
        return SearchHit(
            path: path, name: name,
            lineNumber: nil, column: nil, lineContent: nil,
            dateModified: raw["dateModified"] as? Date,
            size: (raw["size"] as? NSNumber)?.uint64Value,
            isDirectory: (raw["isDirectory"] as? NSNumber)?.boolValue ?? false
        )
    }

    /// A find of the content search: one per file, with the first matching line.
    private static func contentHit(_ raw: [String: Any]) -> SearchHit? {
        guard let path = raw["path"] as? String, let name = raw["name"] as? String else { return nil }
        return SearchHit(
            path: path,
            name: name,
            lineNumber: (raw["lineNumber"] as? NSNumber)?.uint64Value,
            column: (raw["column"] as? NSNumber)?.uint64Value,
            lineContent: raw["lineContent"] as? String,
            dateModified: raw["dateModified"] as? Date,
            size: (raw["size"] as? NSNumber)?.uint64Value,
            isDirectory: false,
            matchCount: (raw["matchCount"] as? NSNumber)?.intValue ?? 1
        )
    }

    func findDuplicates(rootPath: String, mode: Int = 2, recursive: Bool = true,
                        includeHidden: Bool = false,
                        minSize: UInt64 = 0, maxSize: UInt64 = 0,
                        dateFrom: Date? = nil, dateTo: Date? = nil,
                        excludePatterns: [String] = [],
                        onScanDir: ((String) -> Void)? = nil) throws -> [DuplicateGroup] {
        let rawGroups = try searchBridge.findDuplicates(atPath: rootPath, mode: Int32(mode),
                                                        recursive: recursive,
                                                        includeHidden: includeHidden,
                                                        minSize: minSize, maxSize: maxSize,
                                                        dateFrom: dateFrom?.timeIntervalSince1970 ?? 0,
                                                        dateTo: dateTo?.timeIntervalSince1970 ?? 0,
                                                        excludePatterns: excludePatterns,
                                                        onScanDir: onScanDir)

        return rawGroups.compactMap { raw in
            guard let files = raw["files"] as? [String] else { return nil }
            return DuplicateGroup(
                size: (raw["size"] as? NSNumber)?.uint64Value ?? 0,
                hash: raw["hash"] as? String ?? "",
                files: files
            )
        }
    }

    func searchContent(rootPath: String,
                       pattern: String,
                       useRegex: Bool,
                       recursive: Bool = true,
                       caseSensitive: Bool = false,
                       includeHidden: Bool = false,
                       nameMask: String = "",
                       nameIsRegex: Bool = false,
                       minSize: UInt64 = 0, maxSize: UInt64 = 0,
                       dateFrom: Date? = nil, dateTo: Date? = nil,
                       excludePatterns: [String] = [],
                       onScanDir: ((String) -> Void)? = nil,
                       onFound: (([SearchHit]) -> Void)? = nil) throws -> [SearchHit] {
        let rawItems = try searchBridge.findContent(
            atPath: rootPath,
            pattern: pattern,
            useRegex: useRegex,
            recursive: recursive,
            caseSensitive: caseSensitive,
            includeHidden: includeHidden,
            nameMask: nameMask,
            nameIsRegex: nameIsRegex,
            minSize: minSize, maxSize: maxSize,
            dateFrom: dateFrom?.timeIntervalSince1970 ?? 0,
            dateTo: dateTo?.timeIntervalSince1970 ?? 0,
            excludePatterns: excludePatterns,
            onScanDir: onScanDir,
            onFound: onFound.map { told in { batch in told(batch.compactMap(Self.contentHit)) } }
        )
        return rawItems.compactMap(Self.contentHit)
    }

    /// Мимо чего прошёл последний поиск этой службы: папки, которые не открылись, и файлы, на
    /// которых выражению не хватило времени. Спрашивать на том же потоке, где искали.
    var uncheckedPaths: [String] { searchBridge.uncheckedPaths }

    func cancelSearch() {
        searchBridge.cancelSearch()
    }
}

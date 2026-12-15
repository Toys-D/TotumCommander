import XCTest
@testable import TotumComXLApp

/// Облачные диски из `~/Library/CloudStorage` в полосе томов: Google Drive for desktop,
/// OneDrive, Dropbox. Проверяется на временной папке, а не на настоящей CloudStorage.
final class CloudStorageVolumesTests: XCTestCase {

    func test_имяКнопкиПоИмениПапки() {
        XCTAssertEqual(CloudStorageVolumes.label(forFolder: "GoogleDrive-pixmap@gmail.com"), "Google Drive")
        XCTAssertEqual(CloudStorageVolumes.label(forFolder: "OneDrive-Personal"), "OneDrive")
        XCTAssertEqual(CloudStorageVolumes.label(forFolder: "Dropbox"), "Dropbox")
        XCTAssertEqual(CloudStorageVolumes.label(forFolder: "Proton Drive-user"), "Proton Drive", "незнакомый — до дефиса")
        XCTAssertNil(CloudStorageVolumes.label(forFolder: "iCloud\u{00A0}Drive-iCloudDrive (09.02.2025 12:08)"),
                     "iCloud уже есть своей кнопкой; у Apple в имени неразрывный пробел")
        XCTAssertNil(CloudStorageVolumes.label(forFolder: "iCloud Drive-iCloudDrive"))
    }

    func test_папкиПоставщиковСтановятсяДисками() throws {
        let root = NSTemporaryDirectory() + "fcxl-cloudstorage-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: root) }
        for name in ["GoogleDrive-me@gmail.com", "iCloud\u{00A0}Drive-iCloudDrive (x)", ".hidden", "Dropbox"] {
            try FileManager.default.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: true)
        }
        FileManager.default.createFile(atPath: root + "/OneDrive-Personal", contents: Data())   // файл, не папка
        let volumes = CloudStorageVolumes.volumes(in: root)
        XCTAssertEqual(volumes.map(\.label), ["Dropbox", "Google Drive"])
        XCTAssertEqual(volumes.first?.path, root + "/Dropbox")
    }

    func test_безПапкиCloudStorage_Пусто() {
        XCTAssertEqual(CloudStorageVolumes.volumes(in: "/нет/такой/папки"), [])
    }

    func test_корнемСчитаетсяТолькоПапкаПоставщика() {
        let root = "/Users/x/Library/CloudStorage"
        XCTAssertTrue(CloudStorageVolumes.isRoot(root + "/GoogleDrive-me", root: root))
        XCTAssertFalse(CloudStorageVolumes.isRoot(root + "/GoogleDrive-me/Docs", root: root), "внутри — обычная папка")
        XCTAssertFalse(CloudStorageVolumes.isRoot(root, root: root), "сама CloudStorage — не диск")
        XCTAssertFalse(CloudStorageVolumes.isRoot("/Users/x/Documents", root: root))
    }

    // MARK: - Несколько аккаунтов одного облака

    /// Аккаунт — то, что поставщик дописал к имени папки после своего имени.
    func test_аккаунтИзИмениПапки() {
        XCTAssertEqual(CloudStorageVolumes.account(forFolder: "GoogleDrive-ivan@example.com"), "ivan@example.com")
        XCTAssertEqual(CloudStorageVolumes.account(forFolder: "OneDrive-Personal"), "Personal")
        XCTAssertEqual(CloudStorageVolumes.account(forFolder: "OneDrive-Contoso Ltd"), "Contoso Ltd")
        XCTAssertEqual(CloudStorageVolumes.account(forFolder: "YandexDisk-ivan"), "ivan")
        XCTAssertNil(CloudStorageVolumes.account(forFolder: "Dropbox"), "без приписки аккаунта нет")
        XCTAssertNil(CloudStorageVolumes.account(forFolder: "iCloud Drive-iCloudDrive"))
    }

    /// Один аккаунт — кнопка зовётся как облако. Два — у каждой своё имя: почта до «@»,
    /// а если начала совпали — вся почта.
    func test_дваАккаунта_уКаждогоСвоёИмя() throws {
        let root = NSTemporaryDirectory() + "fcxl-cloudstorage-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: root) }
        for name in ["GoogleDrive-ivan@example.com", "GoogleDrive-work@example.org", "Dropbox"] {
            try FileManager.default.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: true)
        }
        XCTAssertEqual(CloudStorageVolumes.volumes(in: root).map(\.label),
                       ["Dropbox", "Google Drive · ivan", "Google Drive · work"])

        let same = [CloudStorageVolumes.Volume(label: "Google Drive", path: "/cs/GoogleDrive-ivan@example.com",
                                               provider: .googleDrive),
                    CloudStorageVolumes.Volume(label: "Google Drive", path: "/cs/GoogleDrive-ivan@example.org",
                                               provider: .googleDrive)]
        XCTAssertEqual(CloudStorageVolumes.labeled(same).map(\.label),
                       ["Google Drive · ivan@example.com", "Google Drive · ivan@example.org"])
    }

    /// Вкладка в корне аккаунта зовётся так же, как его кнопка.
    func test_вкладкаАккаунта_зовётсяКакКнопка() throws {
        let root = NSTemporaryDirectory() + "fcxl-cloudstorage-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: root) }
        for name in ["GoogleDrive-ivan@example.com", "GoogleDrive-work@example.org"] {
            try FileManager.default.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: true)
        }
        XCTAssertEqual(PanelTabsViewModel.folderTitle(root + "/GoogleDrive-work@example.org", cloudStorageRoot: root),
                       "Google Drive · work")
    }
}

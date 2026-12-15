import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Папка облака — витрина: файлы видны, а содержимое того, чего нет на Mac, приносит
/// программа поставщика (Google Drive, OneDrive, Dropbox, Box). Сторож говорит, чьё облако,
/// стоит ли и запущена ли его программа, будит её перед чтением и объясняет человеку словами,
/// что случилось, вместо «Operation timed out».
final class CloudAppStatusTests: XCTestCase {

    private let root = "/Users/someone/Library/CloudStorage"
    private var drivePath: String { root + "/GoogleDrive-someone@example.com/Мой диск/Отчёт.pdf" }
    private let driveApp = URL(fileURLWithPath: "/Applications/Google Drive.app")

    // MARK: - Чьё облако и что с программой

    func test_чьёОблако() {
        XCTAssertEqual(CloudAppStatus.provider(for: drivePath, cloudStorageRoot: root), .googleDrive)
        XCTAssertEqual(CloudAppStatus.provider(for: root + "/OneDrive-Personal", cloudStorageRoot: root), .oneDrive)
        XCTAssertEqual(CloudAppStatus.provider(for: root + "/Dropbox/папка", cloudStorageRoot: root), .dropbox)
        XCTAssertNil(CloudAppStatus.provider(for: root + "/iCloud\u{00A0}Drive (Archive)/a", cloudStorageRoot: root),
                     "iCloud — часть самой macOS, своей программы у него нет")
        XCTAssertNil(CloudAppStatus.provider(for: root, cloudStorageRoot: root), "сама папка CloudStorage — не облако")
        XCTAssertNil(CloudAppStatus.provider(for: "/Users/someone/Documents/Отчёт.pdf", cloudStorageRoot: root))
    }

    func test_состояниеПрограммы() {
        XCTAssertEqual(CloudAppStatus.state(of: .googleDrive, installedApp: { _ in nil }, running: { _ in false }),
                       .notInstalled)
        XCTAssertEqual(CloudAppStatus.state(of: .googleDrive, installedApp: { _ in self.driveApp }, running: { _ in false }),
                       .notRunning(appURL: driveApp))
        XCTAssertEqual(CloudAppStatus.state(of: .googleDrive, installedApp: { _ in self.driveApp }, running: { _ in true }),
                       .running)
    }

    /// Запущенную программу узнаём по её месту на диске: Finder запущен всегда.
    func test_запущеннаяПрограммаУзнаётся() {
        XCTAssertTrue(CloudAppStatus.isRunning(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")))
        XCTAssertFalse(CloudAppStatus.isRunning(URL(fileURLWithPath: "/Applications/Нет такой программы.app")))
    }

    /// Обычный файл лежит на диске целиком — он не «ярлык» облака.
    func test_обычныйФайлНеЯрлык() throws {
        let file = NSTemporaryDirectory() + "облако-\(UUID().uuidString).txt"
        try Data("текст".utf8).write(to: URL(fileURLWithPath: file))
        defer { try? FileManager.default.removeItem(atPath: file) }
        XCTAssertFalse(CloudAppStatus.isDataless(file))
    }

    // MARK: - Перед чтением

    func test_спящуюПрограммуБудит_иЧитаетДальше() async {
        var launched: [URL] = []
        let missing = await CloudAppStatus.prepare(
            paths: [drivePath], cloudStorageRoot: root,
            stateOf: { _ in .notRunning(appURL: self.driveApp) },
            isDataless: { _ in true },
            launch: { launched.append($0) })
        XCTAssertNil(missing)
        XCTAssertEqual(launched, [driveApp])
    }

    func test_программыНет_аФайлВОблаке_сразуГоворит() async {
        let missing = await CloudAppStatus.prepare(
            paths: [drivePath], cloudStorageRoot: root,
            stateOf: { _ in .notInstalled },
            isDataless: { _ in true },
            launch: { _ in XCTFail("запускать нечего") })
        XCTAssertEqual(missing, .googleDrive)
    }

    /// Файл, сохранённый на Mac, читается и без программы — мешать нечему.
    func test_программыНет_аФайлНаMac_читаетсяКакЕсть() async {
        let missing = await CloudAppStatus.prepare(
            paths: [drivePath], cloudStorageRoot: root,
            stateOf: { _ in .notInstalled },
            isDataless: { _ in false },
            launch: { _ in XCTFail("запускать нечего") })
        XCTAssertNil(missing)
    }

    func test_запущенаИлиНеОблако_ничегоНеДелает() async {
        let running = await CloudAppStatus.prepare(
            paths: [drivePath], cloudStorageRoot: root,
            stateOf: { _ in .running },
            isDataless: { _ in true },
            launch: { _ in XCTFail("уже запущена") })
        XCTAssertNil(running)
        let local = await CloudAppStatus.prepare(
            paths: ["/Users/someone/Documents/Отчёт.pdf"], cloudStorageRoot: root,
            stateOf: { _ in XCTFail("не облако — спрашивать не о чем"); return .running },
            isDataless: { _ in true },
            launch: { _ in XCTFail("не облако") })
        XCTAssertNil(local)
    }

    // MARK: - Понятные слова вместо «Operation timed out»

    func test_понятнаяПричина() {
        let running = CloudAppStatus.reason(code: ETIMEDOUT, path: drivePath, cloudStorageRoot: root,
                                            stateOf: { _ in .running })
        XCTAssertEqual(running, L("cloud.app.reason.timedOut", "Google Drive", "Google Drive"))
        let asleep = CloudAppStatus.reason(code: ETIMEDOUT, path: drivePath, cloudStorageRoot: root,
                                           stateOf: { _ in .notRunning(appURL: self.driveApp) })
        XCTAssertEqual(asleep, L("cloud.app.reason.notRunning", "Google Drive", "Google Drive"))
        let missing = CloudAppStatus.reason(code: ETIMEDOUT, path: drivePath, cloudStorageRoot: root,
                                            stateOf: { _ in .notInstalled })
        XCTAssertEqual(missing, L("cloud.app.reason.notInstalled", "Google Drive", "Google Drive"))
    }

    func test_чужаяПричинаОстаётсяСвоей() {
        XCTAssertNil(CloudAppStatus.reason(code: ETIMEDOUT, path: "/Users/someone/Отчёт.pdf",
                                           cloudStorageRoot: root, stateOf: { _ in .running }),
                     "не облако")
        XCTAssertNil(CloudAppStatus.reason(code: ENOENT, path: drivePath, cloudStorageRoot: root,
                                           stateOf: { _ in .running }),
                     "файла нет — это не про скачивание")
    }

    /// Ошибка чтения приходит обёрнутой (Cocoa поверх POSIX) — причина достаётся изнутри.
    func test_объяснениеОшибкиЧтения() {
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ETIMEDOUT))
        ])
        XCTAssertEqual(CloudAppStatus.describe(wrapped, path: drivePath, cloudStorageRoot: root,
                                               stateOf: { _ in .running }),
                       L("cloud.app.fileReason", "Отчёт.pdf",
                         L("cloud.app.reason.timedOut", "Google Drive", "Google Drive")))
        // Программы нет — объяснить, даже если причина без номера.
        let bare = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)
        XCTAssertEqual(CloudAppStatus.describe(bare, path: drivePath, cloudStorageRoot: root,
                                               stateOf: { _ in .notInstalled }),
                       L("cloud.app.fileReason", "Отчёт.pdf",
                         L("cloud.app.reason.notInstalled", "Google Drive", "Google Drive")))
        // Не облако — текст ошибки как был.
        XCTAssertEqual(CloudAppStatus.describe(wrapped, path: "/Users/someone/Отчёт.pdf", cloudStorageRoot: root,
                                               stateOf: { _ in .running }),
                       wrapped.localizedDescription)
    }

    // MARK: - Полоска над списком

    func test_полоскаНадСписком() {
        typealias S = CloudAppBannerStatus
        let asleep = CloudAppStatus.State.notRunning(appURL: driveApp)
        XCTAssertEqual(S.of(provider: nil, state: nil, launching: false, dismissed: false), .hidden)
        XCTAssertEqual(S.of(provider: .googleDrive, state: .running, launching: false, dismissed: false), .hidden)
        XCTAssertEqual(S.of(provider: .googleDrive, state: asleep, launching: true, dismissed: false),
                       .launching(.googleDrive))
        XCTAssertEqual(S.of(provider: .googleDrive, state: asleep, launching: false, dismissed: false),
                       .stopped(.googleDrive))
        XCTAssertEqual(S.of(provider: .googleDrive, state: .notInstalled, launching: false, dismissed: false),
                       .notInstalled(.googleDrive))
        XCTAssertEqual(S.of(provider: .googleDrive, state: .notInstalled, launching: false, dismissed: true),
                       .hidden, "закрыли крестиком — до следующего входа в облако")
    }

    /// Будить программу сами — только когда панель ВОШЛА в облако. Если человек закрыл
    /// Google Drive, пока стоит в его папке, ходьба по подпапкам не запускает его снова.
    func test_будитьПриВходеВОблако() {
        let asleep = CloudAppStatus.State.notRunning(appURL: driveApp)
        XCTAssertTrue(CloudAppStatus.shouldLaunchOnEntry(into: .googleDrive, from: nil, state: asleep))
        XCTAssertTrue(CloudAppStatus.shouldLaunchOnEntry(into: .googleDrive, from: .dropbox, state: asleep))
        XCTAssertFalse(CloudAppStatus.shouldLaunchOnEntry(into: .googleDrive, from: .googleDrive, state: asleep))
        XCTAssertFalse(CloudAppStatus.shouldLaunchOnEntry(into: .googleDrive, from: nil, state: .running))
        XCTAssertFalse(CloudAppStatus.shouldLaunchOnEntry(into: .googleDrive, from: nil, state: .notInstalled))
        XCTAssertFalse(CloudAppStatus.shouldLaunchOnEntry(into: nil, from: .googleDrive, state: nil))
    }
}

/// Как выглядит полоска облака в обеих темах. Рисуется в картинку — и это же проверка, что
/// вид собирается; картинки — в FCXL_LOOK_DIR, чтобы посмотреть глазами.
@MainActor
final class CloudAppBannerLookTests: XCTestCase {

    func test_полоскаРисуетсяВОбеихТемах() throws {
        let states: [(String, CloudAppBannerStatus)] = [
            ("запускаю", .launching(.googleDrive)),
            ("не-запущен", .stopped(.googleDrive)),
            ("не-установлен", .notInstalled(.googleDrive)),
        ]
        for (stateName, status) in states {
            for (theme, appearanceName) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
                let appearance = try XCTUnwrap(NSAppearance(named: appearanceName))
                let host = NSHostingView(rootView: CloudAppBanner(status: status)
                    .padding(20)
                    .background(Color(nsColor: .controlBackgroundColor)))
                host.appearance = appearance
                host.frame.size = host.fittingSize
                host.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(host.bounds.width, 120, "\(stateName), \(theme)")
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"],
                   let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: dir + "/облако-\(stateName)-\(theme).png"))
                }
            }
        }
    }
}

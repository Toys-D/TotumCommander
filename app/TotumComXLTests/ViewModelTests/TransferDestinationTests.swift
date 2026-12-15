import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Куда F5/F6 предлагают копировать и когда окно «куда» показывается обязательно.
///
/// При одной панели получатель — папка второй, скрытой панели: файлы уходили туда, куда человек
/// не смотрит, а с выключенным подтверждением — ещё и без вопроса.
final class TransferDestinationTests: XCTestCase {

    private typealias T = TransferDestination

    private func ask(explicit: String? = nil, single: Bool,
                     other: T.OtherPanel = .init(path: "/Users/tester/Второй"),
                     source: String? = "/Users/tester/Документы",
                     last: String? = nil,
                     existing: Set<String> = ["/Users/tester/Архив"]) -> T.Ask {
        T.ask(explicit: explicit, singlePanel: single, other: other, sourceFolder: source,
              last: last, exists: { existing.contains($0) })
    }

    // MARK: Две панели и явная папка — как было

    func test_двеПанели_папкаДругойПанели_окноПоНастройке() {
        let result = ask(single: false, last: "/Users/tester/Архив")
        XCTAssertEqual(result.destination, "/Users/tester/Второй")
        XCTAssertFalse(result.alwaysAsk, "другая панель на виду — окно слушается настройки")
        XCTAssertNil(result.note)
    }

    func test_явнаяПапка_приОднойПанели_неМеняется() {
        // Перетащили на папку: получатель назван, прошлая папка ни при чём.
        let result = ask(explicit: "/Users/tester/Документы/Счета", single: true,
                         last: "/Users/tester/Архив")
        XCTAssertEqual(result.destination, "/Users/tester/Документы/Счета")
        XCTAssertFalse(result.alwaysAsk)
        XCTAssertNil(result.note)
    }

    // MARK: Одна панель

    func test_однаПанель_окноВсегда_иПапкаПрошлогоКопирования() {
        let result = ask(single: true, last: "/Users/tester/Архив")
        XCTAssertEqual(result.destination, "/Users/tester/Архив")
        XCTAssertTrue(result.alwaysAsk, "вторая панель не видна — без окна файлы ушли бы вслепую")
        XCTAssertEqual(result.note, .lastDestination)
    }

    func test_однаПанель_ещёНиРазуНеКопировали_папкаСкрытойПанели() {
        let result = ask(single: true, last: nil)
        XCTAssertEqual(result.destination, "/Users/tester/Второй")
        XCTAssertTrue(result.alwaysAsk)
        XCTAssertEqual(result.note, .hiddenPanelFolder)
    }

    func test_однаПанель_прошлаяПапкаПропала_папкаСкрытойПанели() {
        let result = ask(single: true, last: "/Volumes/Флешка/Фото")
        XCTAssertEqual(result.destination, "/Users/tester/Второй")
        XCTAssertEqual(result.note, .hiddenPanelFolder)
    }

    func test_однаПанель_прошлаяПапка_этоСамИсточник_неПодставляется() {
        // Зашли в папку, куда копировали в прошлый раз: копировать её в саму себя незачем.
        for last in ["/Users/tester/Архив", "/Users/tester/Архив/"] {
            let result = ask(single: true, source: "/Users/tester/Архив", last: last)
            XCTAssertEqual(result.destination, "/Users/tester/Второй", last)
            XCTAssertEqual(result.note, .hiddenPanelFolder, last)
        }
    }

    func test_однаПанель_источникНеМестный_прошлаяПапкаПодставляется() {
        // Источник на сервере или в архиве: его путь с местной папкой не сравнивают.
        let result = ask(single: true, source: nil, last: "/Users/tester/Архив")
        XCTAssertEqual(result.destination, "/Users/tester/Архив")
    }

    func test_однаПанель_скрытаяПанельНаСервере_путьЕёИОбЭтомСказано() {
        // Путь в окне читается как путь НА СЕРВЕРЕ: местная прошлая папка ушла бы не туда.
        let other = T.OtherPanel(path: "/var/www", server: "Тестовый сервер")
        let result = ask(single: true, other: other, last: "/Users/tester/Архив")
        XCTAssertEqual(result.destination, "/var/www")
        XCTAssertTrue(result.alwaysAsk)
        XCTAssertEqual(result.note, .hiddenPanelOnServer("Тестовый сервер"))
    }

    func test_однаПанель_скрытаяПанельВАрхиве_путьЕёИОбЭтомСказано() {
        let other = T.OtherPanel(path: "/Users/tester/набор.zip/фото", archive: "набор.zip")
        let result = ask(single: true, other: other, last: "/Users/tester/Архив")
        XCTAssertEqual(result.destination, "/Users/tester/набор.zip/фото")
        XCTAssertEqual(result.note, .hiddenPanelInArchive("набор.zip"))
    }

    func test_приписки_естьНаОбоихЯзыкахИНазываютМесто() {
        XCTAssertFalse(T.Note.lastDestination.text.isEmpty)
        XCTAssertFalse(T.Note.hiddenPanelFolder.text.isEmpty)
        XCTAssertNotEqual(T.Note.lastDestination.text, T.Note.hiddenPanelFolder.text)
        XCTAssertTrue(T.Note.hiddenPanelOnServer("Тестовый сервер").text.contains("Тестовый сервер"))
        XCTAssertTrue(T.Note.hiddenPanelInArchive("набор.zip").text.contains("набор.zip"))
    }

    // MARK: Показывать ли окно

    func test_окно_приВыключенномПодтверждении_показываетсяТолькоКогдаПанельСкрыта() {
        XCTAssertFalse(T.showsDialog(confirmationOff: true, ask: ask(single: false)))
        XCTAssertTrue(T.showsDialog(confirmationOff: true, ask: ask(single: true)),
                      "с выключенным подтверждением файлы уходили в невидимую папку без вопроса")
        XCTAssertTrue(T.showsDialog(confirmationOff: false, ask: ask(single: false)))
        XCTAssertTrue(T.showsDialog(confirmationOff: false, ask: ask(single: true)))
    }

    // MARK: Память о прошлой папке

    func test_прошлаяПапка_запоминаетсяИЧитается() throws {
        let name = "fcxl.tests.transfer.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertNil(T.last(defaults: defaults))
        T.remember("/Users/tester/Архив", defaults: defaults)
        XCTAssertEqual(T.last(defaults: defaults), "/Users/tester/Архив")
        T.remember("   ", defaults: defaults)
        XCTAssertEqual(T.last(defaults: defaults), "/Users/tester/Архив", "пустое прошлую папку не стирает")
    }

    func test_запоминается_толькоМестнаяПапкаИзОкнаИлиF5() {
        let local = T.OtherPanel(path: "/Users/tester/Второй")
        XCTAssertTrue(T.remembers(skipConfirmation: false, destination: local))
        XCTAssertFalse(T.remembers(skipConfirmation: true, destination: local),
                       "вставка ⌘V идёт в папку, где стоят: её запоминать незачем")
        XCTAssertFalse(T.remembers(skipConfirmation: false,
                                   destination: .init(path: "/var/www", server: "Тестовый сервер")))
        XCTAssertFalse(T.remembers(skipConfirmation: false,
                                   destination: .init(path: "/Users/tester/набор.zip", archive: "набор.zip")))
    }
}

/// Как выглядит окно «куда», когда вторая панель скрыта: вместо флажка «Не показывать это
/// окно» — приписка, почему оно показано.
@MainActor
final class TransferDestinationLookTests: XCTestCase {

    private static var folder: String {
        ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] ?? NSTemporaryDirectory()
    }

    private static var report: FileItem {
        FileItem(path: "/Users/tester/Документы/отчёт.pdf", name: "отчёт.pdf", fileExtension: "pdf",
                 size: 10, isDirectory: false, isHidden: false, isSymlink: false,
                 permissions: "rw-r--r--", dateModified: Date())
    }

    func test_сПрипиской_флажкаНеПоказыватьНет() {
        let item = Self.report
        let plain = CopyMoveDialogView(session: FCXLDialogSession(), items: [item],
                                       defaultDestination: "/Users/tester/Второй", isCopy: true)
        XCTAssertTrue(plain.offersDontShowAgain)
        let hidden = CopyMoveDialogView(session: FCXLDialogSession(), items: [item],
                                        defaultDestination: "/Users/tester/Архив", isCopy: true,
                                        note: TransferDestination.Note.lastDestination.text)
        XCTAssertFalse(hidden.offersDontShowAgain,
                       "окно при скрытой панели показывается всегда — флажок обещал бы невозможное")
    }

    func test_окноСПрипискойРисуетсяВОбеихТемах() throws {
        let item = Self.report
        // Шапка и кнопки окна берут цвета у темы ПРОГРАММЫ, а не окна: её и переключают.
        let app = NSApplication.shared
        let before = app.appearance
        defer { app.appearance = before }
        for (name, appearance) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            app.appearance = NSAppearance(named: appearance)
            let view = CopyMoveDialogView(session: FCXLDialogSession(), items: [item],
                                          defaultDestination: "/Users/tester/Архив", isCopy: true,
                                          note: TransferDestination.Note.lastDestination.text)
                // Шапка и полоса кнопок прозрачные: в программе под ними фон окна, а без него
                // на снимке белый текст тёмной темы лёг бы на белое.
                .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))

            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: Self.folder + "/куда-одна-панель-\(name).png"))
            XCTAssertGreaterThan(rep.pixelsWide, 100)
            window.contentView = nil
            window.close()
        }
    }
}

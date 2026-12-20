import AppKit
import SwiftUI
import XCTest

@testable import TotumComXLApp

/// Окно «Вышла новая версия»: когда пора напомнить. «Отмена» откладывает на сутки, ещё более
/// новая версия напоминает сразу, выключенная проверка не напоминает вовсе.
@MainActor
final class UpdateReminderTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 60 * 60
    private var defaults: UserDefaults!
    private let suite = "fcxl.updates.reminder.tests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func test_нетНовойВерсии_неНапоминает() {
        XCTAssertFalse(UpdateReminder.isDue(version: nil, checkEnabled: true, now: now,
                                            remindVersion: nil, remindAfter: nil))
    }

    func test_проверкаВыключена_неНапоминает() {
        XCTAssertFalse(UpdateReminder.isDue(version: "1.29", checkEnabled: false, now: now,
                                            remindVersion: nil, remindAfter: nil))
    }

    func test_неОткладывали_напоминает() {
        XCTAssertTrue(UpdateReminder.isDue(version: "1.29", checkEnabled: true, now: now,
                                           remindVersion: nil, remindAfter: nil))
    }

    func test_отложили_сутокНеПрошло() {
        XCTAssertFalse(UpdateReminder.isDue(version: "1.29", checkEnabled: true, now: now,
                                            remindVersion: "1.29", remindAfter: now.addingTimeInterval(hour)))
    }

    func test_черезСутки_снова() {
        XCTAssertTrue(UpdateReminder.isDue(version: "1.29", checkEnabled: true, now: now,
                                           remindVersion: "1.29", remindAfter: now))
    }

    func test_вышлаЕщёНовее_сразу() {
        XCTAssertTrue(UpdateReminder.isDue(version: "1.30", checkEnabled: true, now: now,
                                           remindVersion: "1.29", remindAfter: now.addingTimeInterval(20 * hour)))
    }

    /// Срок дальше суток от «сейчас» бывает, только если часы Mac перевели назад: молчать
    /// неделями из-за этого нельзя.
    func test_часыНазад_напоминает() {
        XCTAssertTrue(UpdateReminder.isDue(version: "1.29", checkEnabled: true, now: now,
                                           remindVersion: "1.29", remindAfter: now.addingTimeInterval(3 * 24 * hour)))
    }

    func test_отложитьЗаписываетСутки() throws {
        defaults.set(true, forKey: UpdateChecker.enabledKey)
        let release = UpdateChecker.Release(version: "1.29", url: try XCTUnwrap(URL(string: "https://x/v1.29")))
        XCTAssertTrue(UpdateReminder.isDue(release, defaults: defaults, now: now))
        UpdateReminder.snoozeNow(release, defaults: defaults, now: now)
        XCTAssertEqual(defaults.string(forKey: UpdateReminder.remindVersionKey), "1.29")
        XCTAssertEqual(defaults.object(forKey: UpdateReminder.remindAfterKey) as? Date, now.addingTimeInterval(86_400))
        XCTAssertFalse(UpdateReminder.isDue(release, defaults: defaults, now: now.addingTimeInterval(86_399)))
        XCTAssertTrue(UpdateReminder.isDue(release, defaults: defaults, now: now.addingTimeInterval(86_400)))
        XCTAssertFalse(UpdateReminder.isDue(nil, defaults: defaults, now: now.addingTimeInterval(86_400)))
    }

    // MARK: - Окно

    /// Окно выходит, только когда пора, Totum впереди, нет другого вопроса, обновление не
    /// идёт из настроек и окно ещё не открыто. Любое одно условие против — окна нет.
    func test_показТолькоКогдаМожно() {
        XCTAssertTrue(UpdateReminderPresenter.mayPresent(due: true, appActive: true, otherDialogOpen: false,
                                                         updaterBusy: false, alreadyShown: false))
        XCTAssertFalse(UpdateReminderPresenter.mayPresent(due: false, appActive: true, otherDialogOpen: false,
                                                          updaterBusy: false, alreadyShown: false))
        XCTAssertFalse(UpdateReminderPresenter.mayPresent(due: true, appActive: false, otherDialogOpen: false,
                                                          updaterBusy: false, alreadyShown: false))
        XCTAssertFalse(UpdateReminderPresenter.mayPresent(due: true, appActive: true, otherDialogOpen: true,
                                                          updaterBusy: false, alreadyShown: false))
        XCTAssertFalse(UpdateReminderPresenter.mayPresent(due: true, appActive: true, otherDialogOpen: false,
                                                          updaterBusy: true, alreadyShown: false))
        XCTAssertFalse(UpdateReminderPresenter.mayPresent(due: true, appActive: true, otherDialogOpen: false,
                                                          updaterBusy: false, alreadyShown: true))
    }

    /// Окно, как его видит человек на 1.10, когда вышли 1.11 и 1.12: заголовок с 1.12, заметки
    /// обеих версий, внизу «Отмена» и цветная «Установить». Обе темы; снимки — в FCXL_LOOK_DIR.
    func test_окноВОбеихТемах() throws {
        let url = try XCTUnwrap(URL(string: "https://x/v1.12"))
        let newer = [
            UpdateChecker.Release(version: "1.12", url: url, notes: """
                ## What's new

                **Printing**
                - One print for the whole app: File ▸ Print… (⌥⌘P).

                ---

                ## Что нового

                **Печать**
                - Одна печать на всю программу: «Файл ▸ Печать…» (⌥⌘P).
                - Несколько выбранных файлов уходят на принтер **одним заданием**.
                """, published: Date(timeIntervalSince1970: 1_793_361_496)),
            UpdateChecker.Release(version: "1.11", url: url,
                                  notes: "## What's new\n\n- Faster.\n\n---\n\n## Что нового\n\n- Быстрее распаковка одного файла из большого архива.",
                                  published: Date(timeIntervalSince1970: 1_792_957_060))
        ]
        let size = NSSize(width: 520, height: 560)
        // Акцент — тот, что сейчас, и серо-синий из набора по умолчанию: кнопка следует любому.
        let key = PanelAppearanceSettings.accentColorHexKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        for accentHex in [UserDefaults.standard.string(forKey: key), "#59676FFF"] {
        UserDefaults.standard.set(accentHex, forKey: key)
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let view = UpdateReminderView(newer: newer, installed: "1.10", updater: AppUpdater(),
                                          onCancel: {}, onInstall: {})
                .frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: name)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            for _ in 0..<10 { RunLoop.current.run(until: Date().addingTimeInterval(0.03)) }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)

            // Кнопка «Установить» залита цветом акцента — каким бы он ни был: в наборе по
            // умолчанию он серо-синий, у человека может быть любой. Правая половина нижних 40 pt
            // почти вся этого цвета, а не фона окна.
            // Образец акцента рисуется тем же путём, что и окно: цвет кнопки сверяется в том же
            // цветовом пространстве.
            let swatch = NSHostingView(rootView: Rectangle().fill(PanelAppearanceSettings.accentColor)
                .frame(width: 20, height: 20))
            let swatchWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20),
                                        styleMask: [.borderless], backing: .buffered, defer: false)
            swatchWindow.isReleasedWhenClosed = false
            swatchWindow.appearance = NSAppearance(named: name)
            swatchWindow.contentView = swatch
            swatch.layoutSubtreeIfNeeded()
            let swatchRep = try XCTUnwrap(swatch.bitmapImageRepForCachingDisplay(in: swatch.bounds))
            swatch.cacheDisplay(in: swatch.bounds, to: swatchRep)
            let accent = try XCTUnwrap(swatchRep.colorAt(x: swatchRep.pixelsWide / 2, y: swatchRep.pixelsHigh / 2)?
                .usingColorSpace(.sRGB))
            swatchWindow.close()
            let scale = CGFloat(rep.pixelsWide) / size.width
            var colored = 0
            for x in Int(size.width / 2 * scale)..<rep.pixelsWide {
                for y in (rep.pixelsHigh - Int(40 * scale))..<rep.pixelsHigh {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    if abs(c.redComponent - accent.redComponent) < 0.06,
                       abs(c.greenComponent - accent.greenComponent) < 0.06,
                       abs(c.blueComponent - accent.blueComponent) < 0.06 { colored += 1 }
                }
            }
            XCTAssertGreaterThan(colored, Int(200 * 30 * scale * scale), "«Установить» цветом акцента — \(name.rawValue)")
            if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir + "/окно-обновления-\(name.rawValue).png"))
            }
            window.close()
        }
        }
    }
    /// ⌘W закрывает окно на любой раскладке: на русской клавиша W даёт «ц», и сверка по букве
    /// пропускала нажатие дальше, к меню главного окна.
    func test_cmdWЗакрываетОкноНаРусскойРаскладке() throws {
        let panel = UpdateReminderPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.orderFront(nil)
        XCTAssertTrue(panel.isVisible)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                   timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                   characters: "ц", charactersIgnoringModifiers: "ц",
                                                   isARepeat: false, keyCode: 13))
        XCTAssertTrue(panel.performKeyEquivalent(with: event))
        XCTAssertFalse(panel.isVisible)
    }
    /// Закрыть окно (кнопкой, ⎋ или ⌘W) — то же, что «Отмена»: пока качается — остановить
    /// загрузку, окно остаётся; пока сверяется или ставится — не закрывать; иначе закрыть.
    /// Иначе ⌘W посреди загрузки прятал окно, а Totum через минуту перезапускался сам.
    func test_закрытиеВоВремяУстановки() {
        XCTAssertEqual(UpdateReminderPresenter.closeAction(for: .idle), .close)
        XCTAssertEqual(UpdateReminderPresenter.closeAction(for: .failed("нет сети")), .close)
        XCTAssertEqual(UpdateReminderPresenter.closeAction(for: .downloading(0.4)), .stopDownload)
        XCTAssertEqual(UpdateReminderPresenter.closeAction(for: .verifying), .keepOpen)
        XCTAssertEqual(UpdateReminderPresenter.closeAction(for: .installing), .keepOpen)
        XCTAssertEqual(UpdateReminderPresenter.closeAction(for: .relaunching), .keepOpen)
    }

    /// ⌘W спрашивает у окна разрешения, как кнопка закрытия: нельзя — окно остаётся.
    func test_cmdWСпрашиваетРазрешения() throws {
        final class Refuse: NSObject, NSWindowDelegate {
            func windowShouldClose(_ sender: NSWindow) -> Bool { false }
        }
        let refuse = Refuse()
        let panel = UpdateReminderPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.delegate = refuse
        panel.orderFront(nil)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                   timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                   characters: "w", charactersIgnoringModifiers: "w",
                                                   isARepeat: false, keyCode: 13))
        XCTAssertTrue(panel.performKeyEquivalent(with: event))
        XCTAssertTrue(panel.isVisible)
        panel.delegate = nil
        panel.close()
    }
}

import AppKit
import XCTest

@testable import TotumComXLApp

/// Курсор на «..» и ничего не выделено: копировать, переносить и упаковывать нечего. F5 открывала
/// окно «Копировать 0 элемент(ов)», и кнопка в нём ничего не делала.
@MainActor
final class NothingToTransferTests: XCTestCase {

    /// Открылось ли окно; открывшееся закрывается само, чтобы проверка не повисла.
    private func opensDialog(_ ask: () -> Bool) -> (opened: Bool, answered: Bool) {
        var opened = false
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard NSApp.modalWindow != nil else { return }
                opened = true
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        let answered = ask()
        return (opened, answered)
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
    }

    func test_копироватьИПеренестиНечего_окнаНет() {
        for isCopy in [true, false] {
            let result = opensDialog {
                DialogService.shared.showCopyMoveDialog(items: [], defaultDestination: "/tmp", isCopy: isCopy) != nil
            }
            XCTAssertFalse(result.opened, "окно про ноль файлов")
            XCTAssertFalse(result.answered, "и переносить никуда не велено")
        }
    }

    /// «Не показывать это окно» включено: ответ «копируй» без вопроса — тоже не про ноль файлов.
    func test_окноОтключено_нечегоЗначитНечего() {
        let defaults = UserDefaults.standard
        let before = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(before.merging([DialogService.skipCopyMoveDialogKey: true]) { $1 },
                                   forName: UserDefaults.argumentDomain)
        XCTAssertNil(DialogService.shared.showCopyMoveDialog(items: [], defaultDestination: "/tmp", isCopy: true))
    }

    func test_упаковатьНечего_окнаНет() {
        let result = opensDialog {
            DialogService.shared.showArchivePackDialog(defaultArchivePath: "/tmp/x.zip", defaultFormat: .zip,
                                                       selectedItemsCount: 0) != nil
        }
        XCTAssertFalse(result.opened)
        XCTAssertFalse(result.answered)
    }
}

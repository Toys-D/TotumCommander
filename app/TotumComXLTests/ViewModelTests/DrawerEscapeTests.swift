import AppKit
import XCTest

@testable import TotumComXLApp

/// Esc в выдвижной панели: если его больше ничто не берёт — панель уезжает.
@MainActor
final class DrawerEscapeTests: XCTestCase {

    @MainActor private struct Panel {
        let vc: PanelViewController
        let vm: PanelViewModel
        let window: NSWindow
        let folder: String

        func key(_ characters: String, code: UInt16) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil,
                                         characters: characters, charactersIgnoringModifiers: characters,
                                         isARepeat: false, keyCode: code)!
            return vc.handleKeyEvent(event)
        }
        func esc() -> Bool { key("\u{1b}", code: 53) }

        func close() {
            vm.stopWatching()
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(atPath: folder)
        }
    }

    private func panel() throws -> Panel {
        let folder = NSTemporaryDirectory() + "esc-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.txt"] {
            FileManager.default.createFile(atPath: folder + "/" + name, contents: Data("x".utf8))
        }
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                                pathDefaultsKey: "panel.path.esc.\(id)",
                                viewModeDefaultsKey: "panel.mode.esc.\(id)", showHiddenFiles: false)
        let vc = PanelViewController(viewModel: vm, tabsVM: PanelTabsViewModel(panelKey: "tabs.esc.\(id)",
                                                                             initialPath: folder), side: .left)
        vc.loadViewIfNeeded()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = vc.view
        vm.loadFileSystemDirectory(at: folder, resetCursor: true)
        let deadline = Date().addingTimeInterval(3)
        while !vm.items.contains(where: { $0.name == "c.txt" }), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        vc.isActivePanel = true
        return Panel(vc: vc, vm: vm, window: window, folder: folder)
    }

    /// Выдвижная панель: Esc на списке уводит её, выделение остаётся до следующего раза.
    func test_escНаСпискеУводитПанель() throws {
        let p = try panel()
        defer { p.close() }
        var hidden = 0
        p.vc.onEscapeAtRest = { hidden += 1; return true }
        let path = try XCTUnwrap(p.vm.items.first { $0.name == "b.txt" }?.path)
        p.vm.selectedPaths = [path]

        XCTAssertTrue(p.esc())
        XCTAssertEqual(hidden, 1, "панель уехала")
        XCTAssertEqual(p.vm.selectedPaths, [path], "выделение на месте")
    }

    /// Быстрый фильтр забирает Esc первым: закрывается он, панель остаётся.
    func test_быстрыйФильтрПервым() throws {
        let p = try panel()
        defer { p.close() }
        var hidden = 0
        p.vc.onEscapeAtRest = { hidden += 1; return true }

        XCTAssertTrue(p.key("b", code: 11))
        XCTAssertTrue(p.vc.isQuickFilterActive, "буква открыла быстрый фильтр")
        XCTAssertTrue(p.esc())
        XCTAssertFalse(p.vc.isQuickFilterActive, "Esc закрыл фильтр")
        XCTAssertEqual(hidden, 0, "панель на месте")
        XCTAssertTrue(p.esc())
        XCTAssertEqual(hidden, 1, "второй Esc — панель уехала")
    }

    /// Главное окно: Esc, как и раньше, снимает выделение.
    func test_вГлавномОкнеСнимаетВыделение() throws {
        let p = try panel()
        defer { p.close() }
        let path = try XCTUnwrap(p.vm.items.first { $0.name == "b.txt" }?.path)
        p.vm.selectedPaths = [path]

        XCTAssertTrue(p.esc())
        XCTAssertTrue(p.vm.selectedPaths.isEmpty)
    }

    /// Нижняя полоса выдвижной панели: без «Fn», кнопки F — по настройке, по умолчанию нет.
    func test_нижняяПолосаВыдвижнойПанели() {
        let suite = "drawer.footer.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(DrawerSettings.showsFKeyButtons(defaults: defaults), "по умолчанию спрятаны")
        defaults.set(true, forKey: DrawerSettings.fKeyButtonsKey)
        XCTAssertTrue(DrawerSettings.showsFKeyButtons(defaults: defaults))

        XCTAssertTrue(FooterBar().showsFnToggle, "по умолчанию «Fn» есть")
        XCTAssertFalse(FooterBar.fnToggleShown(for: .drawer), "у выдвижной — нет")
        XCTAssertTrue(FooterBar.fnToggleShown(for: .main), "у главного окна — есть")
    }
}

import AppKit
import XCTest
@testable import TotumComXLApp

/// Выдвижная панель — отдельная программа внутри Totum: кто она, где её файлы и что у неё
/// общего с Totum.
final class DrawerProgramTests: XCTestCase {

    private let host = URL(fileURLWithPath: "/Applications/Totum Commander.app")
    private var drawer: URL {
        host.appendingPathComponent("Contents/Library/LoginItems/Totum Drawer.app")
    }

    // MARK: - Кто я

    func test_режимПоЗаписиВInfoPlist() {
        XCTAssertEqual(AppMode.mode(info: ["FCXLAppMode": "drawer"]), .drawer)
        XCTAssertEqual(AppMode.mode(info: ["FCXLAppMode": "что-то"]), .commander)
        XCTAssertEqual(AppMode.mode(info: [:]), .commander)
        XCTAssertEqual(AppMode.mode(info: nil), .commander)
    }

    // MARK: - Где мои файлы

    func test_внешняяПрограммаДляВложенной() {
        XCTAssertEqual(AppResources.hostAppURL(of: drawer).path, host.path)
        XCTAssertEqual(AppResources.hostAppURL(of: host).path, host.path, "сам Totum — сам себе хозяин")
        let build = URL(fileURLWithPath: "/tmp/сборка/debug")
        XCTAssertEqual(AppResources.hostAppURL(of: build).path, build.path)
        // Чужая вложенность — не наша раскладка.
        let other = URL(fileURLWithPath: "/Applications/Чужая.app/Contents/Library/Другое/Totum Drawer.app")
        XCTAssertEqual(AppResources.hostAppURL(of: other).path, other.path)
    }

    /// Ресурсы вложенная программа ищет сначала во внешней: своих у неё нет.
    func test_ресурсыВложеннойПрограммыВоВнешней() {
        let list = AppResources.candidates(mainBundleURL: drawer,
                                           resourceURL: drawer.appendingPathComponent("Contents/Resources"))
        XCTAssertEqual(list.first?.path,
                       host.appendingPathComponent("Contents/Resources/TotumComXL_TotumComXLApp.bundle").path)
        // У самого Totum порядок прежний.
        let own = AppResources.candidates(mainBundleURL: host,
                                          resourceURL: host.appendingPathComponent("Contents/Resources"))
        XCTAssertEqual(own.first?.path,
                       host.appendingPathComponent("Contents/Resources/TotumComXL_TotumComXLApp.bundle").path)
        XCTAssertEqual(Set(own.map(\.path)).count, own.count)
    }

    func test_помощникиВоВнешнейПрограмме() {
        XCTAssertEqual(AppResources.helperURL("rclone", mainBundleURL: drawer).path,
                       host.appendingPathComponent("Contents/Helpers/rclone").path)
        XCTAssertEqual(AppResources.helperURL("ffmpeg", mainBundleURL: host).path,
                       host.appendingPathComponent("Contents/Helpers/ffmpeg").path)
    }

    // MARK: - Где вторая программа и как её зовут

    func test_адресИИмяВторойПрограммы() {
        XCTAssertEqual(DrawerProgram.appURL(host: host).path, drawer.path)
        XCTAssertEqual(DrawerProgram.bundleID(hostID: "com.fcxl.filecommander"), "com.fcxl.filecommander.drawer")
        XCTAssertEqual(DrawerProgram.hostID(drawerID: "com.fcxl.filecommander.drawer"), "com.fcxl.filecommander")
        XCTAssertEqual(DrawerProgram.hostID(drawerID: "com.fcxl.filecommander.fresh.drawer"),
                       "com.fcxl.filecommander.fresh")
        XCTAssertNil(DrawerProgram.hostID(drawerID: "com.fcxl.filecommander"))
    }

    func test_уКомандСвоиИменаНаКаждуюКопию() {
        let a = DrawerProgram.Command.quit.name(hostID: "com.fcxl.filecommander")
        let b = DrawerProgram.Command.quit.name(hostID: "com.fcxl.filecommander.fresh")
        XCTAssertNotEqual(a, b, "проверочная копия не командует установленной")
        XCTAssertNotEqual(a, DrawerProgram.Command.showSettings.name(hostID: "com.fcxl.filecommander"))
    }

    // MARK: - Настройки при первом запуске

    func test_настройкиTotumКопируютсяОдинРаз() {
        let host: [String: Any] = [
            "fcxl.fontSize": 15,
            "showHiddenFiles": true,
            "fcxl.drawer.edge": "left",
            "fcxl.bookmarks": ["/tmp/а"],
            "fcxl.remoteConnections": Data([1, 2, 3]),
            "fcxl.drawer.enabled": true,
            "NSWindow Frame FCXLMain": "0 0 100 100",
            "AppleLanguages": ["ru"],
        ]
        let own: [String: Any] = ["fcxl.fontSize": 11]
        let copied = DrawerFirstRun.settingsToImport(host: host, own: own)
        XCTAssertNil(copied["fcxl.fontSize"], "своё значение не затирается")
        XCTAssertEqual(copied["showHiddenFiles"] as? Bool, true)
        XCTAssertEqual(copied["fcxl.drawer.edge"] as? String, "left", "край и сочетание переезжают")
        XCTAssertNil(copied["fcxl.bookmarks"], "общее не копируется: оно читается у Totum")
        XCTAssertNil(copied["fcxl.remoteConnections"])
        XCTAssertNil(copied["fcxl.drawer.enabled"])
        XCTAssertNil(copied["NSWindow Frame FCXLMain"], "места окон — свои")
        XCTAssertNil(copied["AppleLanguages"])
    }

    // MARK: - Окно настроек

    func test_разделыНастроекВторойПрограммы() {
        XCTAssertFalse(SettingsSection.visible(in: .drawer).contains(.updates), "обновляет Totum")
        XCTAssertTrue(SettingsSection.visible(in: .drawer).contains(.drawer))
        XCTAssertEqual(SettingsSection.visible(in: .commander), SettingsSection.allCases)
    }

    // MARK: - Запуск при входе

    func test_чтоПоказатьПроЗапускПриВходе() {
        XCTAssertEqual(DrawerLoginItem.State(status: .enabled), .on)
        XCTAssertEqual(DrawerLoginItem.State(status: .notRegistered), .off)
        XCTAssertEqual(DrawerLoginItem.State(status: .requiresApproval), .needsApproval)
        XCTAssertEqual(DrawerLoginItem.State(status: .notFound), .off)
    }

    /// Запись в объекты входа — постоянное изменение в системе, а вопрос о ней всплывает
    /// сам. Клавиша, нажатая для другого окна, не должна ответить «да»: согласие — только
    /// щелчком, Enter отвечает «нет».
    func test_согласиеНаЗаписьВходаТолькоЩелчком() {
        let config = DialogService.consentConfig(
            title: "Вопрос", message: "Текст", allowTitle: "Запускать", declineTitle: "Не сейчас")
        XCTAssertEqual(config.buttons.map { $0.title }, ["Не сейчас", "Запускать"])
        XCTAssertTrue(config.buttons.allSatisfy { $0.kind == .normal }, "главной кнопки нет")
        XCTAssertEqual(config.defaultButtonIndex, 0, "Enter отвечает «нет»")
    }

    /// Обычный вопрос с главной кнопкой по-прежнему подтверждается клавишей Enter.
    func test_вОбычномВопросеEnterЖмётГлавнуюКнопку() {
        let config = FCXLMessageConfig(title: "Вопрос", buttons: [
            FCXLMessageButton(title: "Отмена", kind: .normal),
            FCXLMessageButton(title: "Да", kind: .primary)])
        XCTAssertEqual(config.defaultButtonIndex, 1)
    }
}

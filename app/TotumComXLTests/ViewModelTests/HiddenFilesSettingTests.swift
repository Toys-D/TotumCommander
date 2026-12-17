import XCTest
@testable import TotumComXLApp

/// «Показывать скрытые файлы»: окно держит свою копию флага (панели и кнопка-глаз), а
/// флажок в настройках и «Сбросить раздел» меняют только запись. Окно должно идти за ней.
@MainActor
final class HiddenFilesSettingTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "fcxl.tests.hiddenFiles.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    /// Уведомления о перемене в настройках приходят через очередь главного потока.
    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func test_безЗаписи_скрытыеНеПоказываются() {
        XCTAssertFalse(HiddenFilesSetting.stored(in: defaults))
        defaults.set(true, forKey: HiddenFilesSetting.key)
        XCTAssertTrue(HiddenFilesSetting.stored(in: defaults))
    }

    /// Флажок в настройках включили — окно, где скрытые не показаны, их показывает.
    func test_флажокВНастройках_доходитДоОкна() {
        var shown = false
        var applied: [Bool] = []
        let follower = HiddenFilesSetting(defaults: defaults, current: { shown },
                                          apply: { shown = $0; applied.append($0) })

        defaults.set(true, forKey: HiddenFilesSetting.key)
        settle()

        XCTAssertEqual(applied, [true])
        withExtendedLifetime(follower) {}
    }

    /// «Сбросить раздел» убрал запись — окно, где скрытые показаны, их прячет.
    func test_сбросРаздела_доходитДоОкна() {
        defaults.set(true, forKey: HiddenFilesSetting.key)
        var shown = true
        var applied: [Bool] = []
        let follower = HiddenFilesSetting(defaults: defaults, current: { shown },
                                          apply: { shown = $0; applied.append($0) })

        SettingsDefaults.reset(.general, in: defaults, drawer: false)
        settle()

        XCTAssertEqual(applied, [false])
        withExtendedLifetime(follower) {}
    }

    /// Глаз сам меняет и копию, и запись — повторно окно не трогается. Чужие настройки
    /// тоже его не трогают.
    func test_совпадает_окноНеТрогается() {
        var shown = false
        var applied: [Bool] = []
        let follower = HiddenFilesSetting(defaults: defaults, current: { shown },
                                          apply: { shown = $0; applied.append($0) })

        shown = true
        defaults.set(true, forKey: HiddenFilesSetting.key)
        defaults.set(42, forKey: "briefRowHeight")
        settle()

        XCTAssertEqual(applied, [])
        withExtendedLifetime(follower) {}
    }
}

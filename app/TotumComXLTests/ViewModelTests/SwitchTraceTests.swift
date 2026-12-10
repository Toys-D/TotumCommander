import XCTest
@testable import TotumComXLApp

/// Замер переключения вкладки: этапы — от щелчка, остановки главного потока — с этапом, после
/// которого он встал. Вне переключения — только заметные подвисания.
@MainActor
final class SwitchTraceTests: XCTestCase {

    private typealias Recorder = SwitchTrace.Recorder

    func test_этапыОтЩелчка() {
        var r = Recorder()
        XCTAssertEqual(r.begin("вкладка 2→3", at: 100), "вкладка 2→3: начало")
        XCTAssertEqual(r.mark("обработчик вкладки готов", at: 100.012), "вкладка 2→3 +12 ms: обработчик вкладки готов")
        XCTAssertEqual(r.step("какой том", duration: 0.040, endedAt: 100.060),
                       "вкладка 2→3 +60 ms: какой том — 40 ms")
        XCTAssertNil(r.step("кэш папки", duration: 0.001, endedAt: 100.061), "быстрый этап не пишется")
    }

    func test_остановкаГлавногоПотока_сЭтапом() {
        var r = Recorder()
        _ = r.begin("вкладка 1→2", at: 10)
        _ = r.mark("список применён (30)", at: 10.1)
        XCTAssertEqual(r.stall(busy: 0.85, endedAt: 11),
                       "вкладка 1→2 +1000 ms: главный поток занят 850 ms (после «список применён (30)»)")
        XCTAssertNil(r.stall(busy: 0.01, endedAt: 11.1), "обычный кадр — не остановка")
    }

    func test_внеПереключения_толькоЗаметное() {
        var r = Recorder()
        XCTAssertNil(r.mark("этап", at: 1), "переключения не было")
        XCTAssertNil(r.stall(busy: 0.1, endedAt: 1))
        XCTAssertEqual(r.stall(busy: 0.4, endedAt: 1), "главный поток занят 400 ms")
        _ = r.begin("вкладка 1→2", at: 10)
        XCTAssertNil(r.mark("поздно", at: 10 + Recorder.window + 1), "переключение давно кончилось")
    }
}

import AppKit
import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Жест «два пальца с левого края трекпада вправо». Числа — из записи настоящих касаний:
/// с корпуса пальцы садятся на x 0,000–0,006, обычные смахивания начинаются от x 0,12.
final class EdgeSwipeRecognizerTests: XCTestCase {

    /// Два пальца: первый у края, второй садится чуть позже, оба едут вправо на `dx` за `steps` кадров.
    private func swipe(from x: Float, dx: Float, dy: Float = 0, fingers: Int = 2, steps: Int = 8,
                       start: TimeInterval = 100) -> [(TimeInterval, [TouchPoint])] {
        var frames: [(TimeInterval, [TouchPoint])] = []
        frames.append((start, [TouchPoint(id: 5, x: x, y: 0.43)]))
        for step in 0...steps {
            let k = Float(step) / Float(steps)
            var points = [TouchPoint(id: 5, x: x + dx * k, y: 0.43 + dy * k),
                          TouchPoint(id: 4, x: x + dx * k, y: 0.65 + dy * k)]
            if fingers == 3 { points.append(TouchPoint(id: 6, x: 0.5, y: 0.2)) }
            if fingers == 1 { points.removeLast() }
            frames.append((start + 0.02 + 0.015 * Double(step), points))
        }
        return frames
    }

    /// Прогнать кадры, потом отпустить пальцы. Сколько раз узнан жест и держались ли события.
    private func run(_ frames: [(TimeInterval, [TouchPoint])],
                     on recognizer: inout EdgeSwipeRecognizer) -> (fired: Int, out: Int, blocked: [Bool]) {
        var gestures: [EdgeSwipeRecognizer.Gesture] = []
        var blocked: [Bool] = []
        for (time, points) in frames {
            if let gesture = recognizer.feed(points, at: time) { gestures.append(gesture) }
            blocked.append(recognizer.blocksEvents(at: time))
        }
        if let gesture = recognizer.feed([], at: (frames.last?.0 ?? 0) + 0.02) { gestures.append(gesture) }
        return (gestures.filter { $0 == .edgeIn }.count, gestures.filter { $0 == .edgeOut }.count, blocked)
    }

    func test_дваПальцаСКраяВправо_жестОдинРазИСобытияДержатся() {
        var recognizer = EdgeSwipeRecognizer()
        let result = run(swipe(from: 0.0, dx: 0.35), on: &recognizer)
        XCTAssertEqual(result.fired, 1)
        XCTAssertTrue(result.blocked.allSatisfy { $0 }, "браузеру прокрутка и смахивания не достаются")
    }

    func test_обычноеСмахиваниеВнутри_неЖестИНичегоНеДержит() {
        var recognizer = EdgeSwipeRecognizer()
        let result = run(swipe(from: 0.19, dx: 0.5), on: &recognizer)
        XCTAssertEqual(result.fired, 0)
        XCTAssertFalse(result.blocked.contains(true))
        XCTAssertFalse(recognizer.blocksEvents(at: 101))
    }

    func test_одинПалецСКрая_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.0, dx: 0.35, fingers: 1), on: &recognizer).fired, 0)
    }

    func test_третийПалец_жестаНетИСобытияОтпускаются() {
        var recognizer = EdgeSwipeRecognizer()
        let result = run(swipe(from: 0.0, dx: 0.35, fingers: 3), on: &recognizer)
        XCTAssertEqual(result.fired, 0)
        XCTAssertFalse(result.blocked.last ?? true, "жесты тремя пальцами — системе")
    }

    func test_сКраяВверх_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.0, dx: 0.2, dy: 0.4), on: &recognizer).fired, 0)
    }

    func test_короткийСдвигСКрая_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.003, dx: 0.08), on: &recognizer).fired, 0)
    }

    func test_послеЖеста_инерцияДержитсяНедолго() {
        var recognizer = EdgeSwipeRecognizer()
        let frames = swipe(from: 0.0, dx: 0.35)
        _ = run(frames, on: &recognizer)
        let lifted = frames.last!.0 + 0.02
        XCTAssertTrue(recognizer.blocksEvents(at: lifted + 0.3), "хвост прокрутки после жеста не уходит в браузер")
        XCTAssertFalse(recognizer.blocksEvents(at: lifted + EdgeSwipeRecognizer.momentumTail + 0.01))
    }

    func test_новоеКасаниеСразуПослеЖеста_неДержится() {
        var recognizer = EdgeSwipeRecognizer()
        let frames = swipe(from: 0.0, dx: 0.35)
        _ = run(frames, on: &recognizer)
        let next = frames.last!.0 + 0.2
        _ = recognizer.feed([TouchPoint(id: 9, x: 0.4, y: 0.5)], at: next) as EdgeSwipeRecognizer.Gesture?
        XCTAssertFalse(recognizer.blocksEvents(at: next), "новое смахивание сразу после жеста работает")
    }

    /// Пальцы друг за другом: ведущий садится у края и едет один, второй садится у края позже.
    private func train(leadStart: Float = 0.0, trailAt: Float = 0.12, total: Float = 0.3,
                       start: TimeInterval = 100) -> [(TimeInterval, [TouchPoint])] {
        var frames: [(TimeInterval, [TouchPoint])] = []
        var time = start
        var lead = leadStart
        while lead < trailAt {
            frames.append((time, [TouchPoint(id: 5, x: lead, y: 0.5)]))
            lead += 0.02
            time += 0.01
        }
        var trail: Float = 0.0
        while lead < leadStart + total {
            frames.append((time, [TouchPoint(id: 5, x: lead, y: 0.5), TouchPoint(id: 4, x: trail, y: 0.51)]))
            lead += 0.02
            trail += 0.02
            time += 0.01
        }
        return frames
    }

    func test_пальцыДругЗаДругом_жестКакТолькоСелВторой() {
        var recognizer = EdgeSwipeRecognizer()
        let frames = train()
        var firedAt: Int?
        for (index, (time, points)) in frames.enumerated() where firedAt == nil {
            if recognizer.feed(points, at: time) == .edgeIn { firedAt = index }
        }
        let secondLands = frames.firstIndex { $0.1.count == 2 }
        XCTAssertEqual(firedAt, secondLands, "ведущий уже проехал достаточно — ждать нечего")
    }

    func test_ведущийЗамеченЧутьДальшеКрая_второйСКрая_жест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(train(leadStart: 0.08, trailAt: 0.2), on: &recognizer).fired, 1)
    }

    func test_рядом_жестНаДесятойШирины() {
        var recognizer = EdgeSwipeRecognizer()
        var firedX: Float?
        for (time, points) in swipe(from: 0.0, dx: 0.35, steps: 35) where firedX == nil {
            if recognizer.feed(points, at: time) == .edgeIn { firedX = points.first?.x }
        }
        XCTAssertNotNil(firedX)
        XCTAssertLessThanOrEqual(firedX ?? 1, 0.12, "срабатывает рано, а не к концу движения")
    }

    func test_второйПалецЕдетНазад_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        var frames: [(TimeInterval, [TouchPoint])] = []
        for step in 0...10 {
            let k = Float(step) / 10
            frames.append((100 + 0.015 * Double(step),
                           [TouchPoint(id: 5, x: 0.0 + 0.3 * k, y: 0.5), TouchPoint(id: 4, x: 0.02 + 0.3 * k, y: 0.6)]))
        }
        // Второй палец поехал влево: это щипок или поворот, не жест.
        frames = frames.enumerated().map { index, frame in
            (frame.0, [frame.1[0], TouchPoint(id: 4, x: max(0, 0.3 - 0.03 * Float(index)), y: 0.6)])
        }
        XCTAssertEqual(run(frames, on: &recognizer).fired, 0)
    }

    func test_курсорОтКраяПотомПрокруткаДвумя_неЖестИНеДержит() {
        var recognizer = EdgeSwipeRecognizer()
        var frames: [(TimeInterval, [TouchPoint])] = []
        // Один палец ведёт курсор от края полсекунды…
        for step in 0..<50 { frames.append((100 + 0.01 * Double(step), [TouchPoint(id: 5, x: 0.006 * Float(step), y: 0.5)])) }
        // …потом рядом садится второй, и оба едут вправо — это прокрутка.
        for step in 0..<20 {
            frames.append((100.5 + 0.01 * Double(step), [TouchPoint(id: 5, x: 0.3 + 0.01 * Float(step), y: 0.5),
                                                          TouchPoint(id: 4, x: 0.35 + 0.01 * Float(step), y: 0.6)]))
        }
        let result = run(frames, on: &recognizer)
        XCTAssertEqual(result.fired, 0)
        XCTAssertFalse(result.blocked.suffix(20).contains(true), "прокрутка доходит до программы")
    }

    // MARK: - Обратно: справа налево и за левый край

    func test_дваПальцаВлевоЗаКрай_жестПриОтрыве() {
        var recognizer = EdgeSwipeRecognizer()
        let result = run(swipe(from: 0.6, dx: -0.6), on: &recognizer)
        XCTAssertEqual(result.out, 1)
        XCTAssertEqual(result.fired, 0)
        XCTAssertFalse(result.blocked.contains(true), "пока пальцы едут, программы получают всё как обычно")
    }

    func test_влевоНоНеДоКрая_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.76, dx: -0.35), on: &recognizer).out, 0, "обычное смахивание влево")
    }

    func test_одинПалецЗаКрай_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.6, dx: -0.6, fingers: 1), on: &recognizer).out, 0)
    }

    func test_триПальцаЗаКрай_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.6, dx: -0.6, fingers: 3), on: &recognizer).out, 0)
    }

    func test_вКрайНаискосокВниз_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.2, dx: -0.2, dy: -0.4), on: &recognizer).out, 0)
    }

    func test_пальцыУходятЗаКрайПоОчереди_жест() {
        var recognizer = EdgeSwipeRecognizer()
        var frames = swipe(from: 0.6, dx: -0.6)
        // Первый палец ушёл за край раньше, второй доехал один.
        let last = frames.removeLast()
        frames.append((last.0, [last.1[1]]))
        XCTAssertEqual(run(frames, on: &recognizer).out, 1)
    }

    func test_заКрайПоДуге_жест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.4, dx: -0.4, dy: -0.25), on: &recognizer).out, 1, "рука ведёт пальцы дугой")
    }

    func test_заКрайСКороткогоРазгона_жест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.12, dx: -0.12), on: &recognizer).out, 1)
    }

    func test_трекпадПотерялПальцыЧутьРаньшеКрая_жест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.5, dx: -0.43), on: &recognizer).out, 1, "последнее касание на 0,07")
    }

    func test_влевоИОтпустилиНедалекоОтКрая_неЖест() {
        var recognizer = EdgeSwipeRecognizer()
        XCTAssertEqual(run(swipe(from: 0.5, dx: -0.38), on: &recognizer).out, 0, "отпустили на 0,12")
    }

    func test_послеЖестаЗаКрай_инерцияДержится() {
        var recognizer = EdgeSwipeRecognizer()
        let frames = swipe(from: 0.6, dx: -0.6)
        _ = run(frames, on: &recognizer)
        XCTAssertTrue(recognizer.blocksEvents(at: frames.last!.0 + 0.2), "хвост прокрутки после жеста")
    }

    func test_прячетПанельПоУмолчаниюВыключено() {
        let defaults = UserDefaults(suiteName: "EdgeSwipeRecognizerTests.\(UUID().uuidString)")!
        XCTAssertFalse(DrawerSettings.edgeExitHides(defaults: defaults))
        defaults.set(true, forKey: DrawerSettings.edgeExitHidesKey)
        XCTAssertTrue(DrawerSettings.edgeExitHides(defaults: defaults))
    }

    func test_слушатьТрекпадДляЛюбогоИзЖестов() {
        XCTAssertTrue(TrackpadGestures.wanted(isDrawer: true, enabled: true, action: .none, exitHides: true))
        XCTAssertFalse(TrackpadGestures.wanted(isDrawer: true, enabled: true, action: .none, exitHides: false))
        XCTAssertFalse(TrackpadGestures.wanted(isDrawer: false, enabled: true, action: .none, exitHides: true))
    }

    func test_фильтрНуженТолькоЖестуСКрая() {
        XCTAssertTrue(TrackpadGestures.needsFilter(action: .toggleDrawer))
        XCTAssertFalse(TrackpadGestures.needsFilter(action: .none), "жесту за край фильтр не нужен")
    }

    func test_касаниеСчитаетсяТолькоВСостояниях3_5() {
        XCTAssertEqual((0...7).filter(EdgeSwipeRecognizer.isTouching(state:)), [3, 4, 5])
    }

    // MARK: - Настройки

    func test_жестПоУмолчаниюВыключен() {
        let defaults = UserDefaults(suiteName: "EdgeSwipeRecognizerTests.\(UUID().uuidString)")!
        XCTAssertEqual(DrawerSettings.edgeSwipeAction(defaults: defaults), .none)
        defaults.set(DrawerGestureAction.toggleDrawer.rawValue, forKey: DrawerSettings.edgeSwipeKey)
        XCTAssertEqual(DrawerSettings.edgeSwipeAction(defaults: defaults), .toggleDrawer)
    }

    func test_жестыСлушаютсяТолькоВПрограммеПанелиИКогдаВыбраноДействие() {
        XCTAssertTrue(TrackpadGestures.wanted(isDrawer: true, enabled: true, action: .toggleDrawer, exitHides: false))
        XCTAssertTrue(TrackpadGestures.wanted(isDrawer: true, enabled: true, action: .openCommander, exitHides: false))
        XCTAssertFalse(TrackpadGestures.wanted(isDrawer: false, enabled: true, action: .toggleDrawer, exitHides: true))
        XCTAssertFalse(TrackpadGestures.wanted(isDrawer: true, enabled: false, action: .toggleDrawer, exitHides: true))
        XCTAssertFalse(TrackpadGestures.wanted(isDrawer: true, enabled: true, action: .none, exitHides: false))
    }

    // MARK: - Вид настроек

    @MainActor
    func test_видНастроекЖестаВОбеихТемах() throws {
        let folder = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] ?? NSTemporaryDirectory()
        for (theme, name) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            let host = NSHostingView(rootView: Form { DrawerGesturesSection(status: .needsAccess) }
                .formStyle(.grouped)
                .frame(width: 560, height: 420)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.appearance = try XCTUnwrap(NSAppearance(named: name))
            host.frame.size = NSSize(width: 560, height: 420)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder + "/жесты-настройки-\(theme).png"))
        }
    }
    // MARK: - «Разрешить…»

    /// macOS принимает просьбу о «Универсальном доступе» от запущенной программы один раз: если
    /// запись из списка потом убрали, вторая просьба того же запуска ничего не добавляет
    /// (проверено на живой панели). Тогда панель просит новым запуском.
    func test_повторнаяПросьбаИдётНовымЗапуском() {
        XCTAssertFalse(TrackpadGestures.asksByRelaunch(requestedBefore: false, trusted: false))
        XCTAssertTrue(TrackpadGestures.asksByRelaunch(requestedBefore: true, trusted: false))
        XCTAssertFalse(TrackpadGestures.asksByRelaunch(requestedBefore: true, trusted: true))
    }

    /// Новый запуск получает ключ, по которому сразу просит разрешение.
    @MainActor
    func test_перезапускПередаётКлюч() throws {
        addTeardownBlock { await MainActor.run { AppLanguage.cancelRelaunch() } }
        XCTAssertTrue(AppLanguage.relaunchApp(arguments: [DrawerProgram.Command.requestAccess.argument], terminate: {}))
        let helper = try XCTUnwrap(AppLanguage.relauncher)
        XCTAssertEqual(helper.arguments?.last, "--fcxl-drawer-requestAccess")
        XCTAssertTrue(helper.arguments?[1].contains("--args") ?? false, "ключ доходит до программы через open --args")
    }
}

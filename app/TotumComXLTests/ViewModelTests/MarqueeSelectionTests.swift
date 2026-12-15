import AppKit
import XCTest
@testable import TotumComXLApp

/// Выделение рамкой, как в Проводнике: нажали на пустом месте, потянули — прямоугольник, и
/// всё, что в него попало, выделено.
final class MarqueeSelectionTests: XCTestCase {

    // MARK: - Правила

    func test_прямоугольникМеждуДвумяТочками() {
        XCTAssertEqual(MarqueeSelection.rect(from: NSPoint(x: 10, y: 20), to: NSPoint(x: 110, y: 70)),
                       NSRect(x: 10, y: 20, width: 100, height: 50))
        XCTAssertEqual(MarqueeSelection.rect(from: NSPoint(x: 110, y: 70), to: NSPoint(x: 10, y: 20)),
                       NSRect(x: 10, y: 20, width: 100, height: 50), "тянуть можно в любую сторону")
    }

    /// Дрогнувшая при щелчке мышь рамкой не считается.
    func test_рамкаНачинаетсяНеСразу() {
        let start = NSPoint(x: 100, y: 100)
        XCTAssertFalse(MarqueeSelection.isDrag(from: start, to: NSPoint(x: 102, y: 101)))
        XCTAssertTrue(MarqueeSelection.isDrag(from: start, to: NSPoint(x: 100, y: 105)))
        XCTAssertTrue(MarqueeSelection.isDrag(from: start, to: NSPoint(x: 96, y: 97)))
    }

    func test_клавишиМеняютСмыслРамки() {
        XCTAssertEqual(MarqueeSelection.mode(for: []), .replace)
        XCTAssertEqual(MarqueeSelection.mode(for: .shift), .add)
        XCTAssertEqual(MarqueeSelection.mode(for: .command), .toggle)
        XCTAssertEqual(MarqueeSelection.mode(for: [.command, .shift]), .toggle)
        XCTAssertEqual(MarqueeSelection.mode(for: .option), .replace)
    }

    func test_чтоВыделеноПослеРамки() {
        let base: Set<String> = ["/a", "/b"]
        // Просто рамка: выделено то, что в ней, прежнее снято.
        XCTAssertEqual(MarqueeSelection.result(base: base, hit: ["/b", "/c"], mode: .replace), ["/b", "/c"])
        XCTAssertEqual(MarqueeSelection.result(base: base, hit: [], mode: .replace), [])
        // ⇧ — добавить к выделенному.
        XCTAssertEqual(MarqueeSelection.result(base: base, hit: ["/b", "/c"], mode: .add), ["/a", "/b", "/c"])
        // ⌘ — переключить: выделенное в рамке снимается, невыделенное выделяется.
        XCTAssertEqual(MarqueeSelection.result(base: base, hit: ["/b", "/c"], mode: .toggle), ["/a", "/c"])
        // Рамку увели назад — всё как было до неё.
        XCTAssertEqual(MarqueeSelection.result(base: base, hit: [], mode: .toggle), base)
    }

    /// ⌘-щелчок уже переключил файл, на котором нажали; рамка его второй раз не трогает.
    func test_файлПодНажатиемПереключаетТолькоЩелчок() {
        let afterClick: Set<String> = ["/a", "/pressed"]
        XCTAssertEqual(MarqueeSelection.result(base: afterClick, hit: ["/pressed", "/c"], mode: .toggle,
                                               pressed: "/pressed"),
                       ["/a", "/pressed", "/c"])
    }

    /// У выдвижной панели, где всё делают мышью, рамка включена сразу; в самом Totum её
    /// включают в настройках. Выбор человека главнее умолчания.
    func test_умолчаниеПоПрограмме() throws {
        let name = "test.marquee.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(MarqueeSelection.isEnabled(defaults: defaults, isDrawer: true))
        XCTAssertFalse(MarqueeSelection.isEnabled(defaults: defaults, isDrawer: false))
        defaults.set(false, forKey: MarqueeSelection.enabledKey)
        XCTAssertFalse(MarqueeSelection.isEnabled(defaults: defaults, isDrawer: true))
        defaults.set(true, forKey: MarqueeSelection.enabledKey)
        XCTAssertTrue(MarqueeSelection.isEnabled(defaults: defaults, isDrawer: false))
    }

    /// За что берут файл: значок и подпись. Остальная часть ячейки — пустое место, оттуда
    /// тянется рамка.
    func test_заЧтоБерутФайл() {
        // Строка списка: значок слева, имя на 60 точек в поле шириной 200.
        let grab = MarqueeSelection.grabRect(icon: NSRect(x: 4, y: 2, width: 16, height: 16),
                                             label: NSRect(x: 24, y: 0, width: 200, height: 20),
                                             textWidth: 60, centered: false)
        XCTAssertTrue(grab.contains(NSPoint(x: 10, y: 10)), "значок")
        XCTAssertTrue(grab.contains(NSPoint(x: 70, y: 10)), "имя")
        XCTAssertFalse(grab.contains(NSPoint(x: 150, y: 10)), "пусто правее имени")
        // Плитка: значок сверху, подпись по центру под ним.
        let tile = MarqueeSelection.grabRect(icon: NSRect(x: 30, y: 30, width: 48, height: 48),
                                             label: NSRect(x: 0, y: 4, width: 108, height: 20),
                                             textWidth: 40, centered: true)
        XCTAssertTrue(tile.contains(NSPoint(x: 54, y: 50)), "значок")
        XCTAssertTrue(tile.contains(NSPoint(x: 54, y: 10)), "подпись")
        XCTAssertFalse(tile.contains(NSPoint(x: 3, y: 10)), "пусто сбоку от короткой подписи")
        XCTAssertFalse(tile.contains(NSPoint(x: 104, y: 70)), "пустой угол плитки")
        // Длинное имя обрезано полем: берут за всё поле, но не дальше.
        let long = MarqueeSelection.grabRect(icon: .zero, label: NSRect(x: 24, y: 0, width: 100, height: 20),
                                             textWidth: 400, centered: false)
        XCTAssertFalse(long.contains(NSPoint(x: 140, y: 10)))
        XCTAssertTrue(long.contains(NSPoint(x: 120, y: 10)))
    }

    // MARK: - Ведение рамки

    private var window: NSWindow!
    private var canvas: NSView!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        canvas = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = canvas
    }

    override func tearDown() {
        window.close()
        window = nil
        canvas = nil
        super.tearDown()
    }

    private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat,
                       flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: flags, timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 1)!
    }

    /// Подставные события вместо очереди окна: по одному, в конце — отпускание.
    private func feed(_ events: [NSEvent]) -> () -> MarqueeTracker.Step {
        var queue = events
        return { queue.isEmpty ? .released : .event(queue.removeFirst()) }
    }

    func test_потянули_рамкаИдётЗаМышью() {
        let tracker = MarqueeTracker()
        var rects: [NSRect] = []
        var applied: [(Set<Int>, MarqueeSelection.Mode)] = []
        var overlayWhileDragging: NSView?
        let began = tracker.track(
            in: canvas, from: mouse(.leftMouseDown, 50, 50),
            hit: { rect in rects.append(rect); return rect.width > 100 ? [1, 2] : [1] },
            apply: { [canvas] indices, mode in
                applied.append((indices, mode))
                overlayWhileDragging = canvas?.subviews.first { $0 is MarqueeOverlayView }
            },
            next: feed([mouse(.leftMouseDragged, 51, 51),      // дрогнула — ещё не рамка
                        mouse(.leftMouseDragged, 120, 90),
                        mouse(.leftMouseDragged, 200, 150),
                        mouse(.leftMouseUp, 200, 150)]))
        XCTAssertTrue(began)
        XCTAssertEqual(rects, [NSRect(x: 50, y: 50, width: 70, height: 40),
                               NSRect(x: 50, y: 50, width: 150, height: 100)])
        XCTAssertEqual(applied.map(\.0), [[1], [1, 2]])
        XCTAssertEqual(applied.map(\.1), [.replace, .replace])
        XCTAssertEqual(overlayWhileDragging?.frame, NSRect(x: 50, y: 50, width: 150, height: 100),
                       "рамка нарисована там, где тянут")
        XCTAssertFalse(canvas.subviews.contains { $0 is MarqueeOverlayView }, "отпустили — рамки нет")
    }

    func test_простойЩелчок_неРамка() {
        let tracker = MarqueeTracker()
        var applied = 0
        let began = tracker.track(in: canvas, from: mouse(.leftMouseDown, 50, 50),
                                  hit: { _ in [] }, apply: { _, _ in applied += 1 },
                                  next: feed([mouse(.leftMouseDragged, 51, 50), mouse(.leftMouseUp, 51, 50)]))
        XCTAssertFalse(began)
        XCTAssertEqual(applied, 0, "выделение не тронуто")
    }

    func test_сКлавишей_режимБерётсяПриНажатии() {
        let tracker = MarqueeTracker()
        var modes: [MarqueeSelection.Mode] = []
        tracker.track(in: canvas, from: mouse(.leftMouseDown, 50, 50, flags: .command),
                      hit: { _ in [3] }, apply: { _, mode in modes.append(mode) },
                      next: feed([mouse(.leftMouseDragged, 150, 150), mouse(.leftMouseUp, 150, 150)]))
        XCTAssertEqual(modes, [.toggle])
    }

    /// Рамка не выходит за список: тянут за край — она упирается в него.
    func test_рамкаНеВыходитЗаСписок() {
        let tracker = MarqueeTracker()
        var last = NSRect.zero
        tracker.track(in: canvas, from: mouse(.leftMouseDown, 50, 50),
                      hit: { rect in last = rect; return [] }, apply: { _, _ in },
                      next: feed([mouse(.leftMouseDragged, 900, 700), mouse(.leftMouseUp, 900, 700)]))
        XCTAssertEqual(last, NSRect(x: 50, y: 50, width: 350, height: 250))
    }
}

/// Рамка в самой панели — во всех трёх видах списка одинаково.
@MainActor
final class MarqueeInPanelTests: XCTestCase {

    @MainActor
    private struct Panel {
        let vc: PanelViewController
        let vm: PanelViewModel
        let window: NSWindow
        let folder: String
        let list: any MarqueeList

        func index(of name: String) -> Int { vm.items.firstIndex { $0.name == name } ?? -1 }
        func path(_ name: String) -> String { vm.items.first { $0.name == name }?.path ?? "" }

        /// Точка в ячейке, за которую файл НЕ берут: мимо значка и имени.
        func blankPoint(in index: Int) -> NSPoint? {
            let frame = list.marqueeFrame(ofItem: index)
            guard let grab = list.marqueeGrabArea(ofItem: index) else { return nil }
            for y in stride(from: frame.minY + 2, to: frame.maxY - 1, by: 3) {
                for x in stride(from: frame.minX + 2, to: frame.maxX - 1, by: 3)
                where !grab.contains(NSPoint(x: x, y: y)) {
                    // С запасом от значка и имени — рамке ещё надо отъехать.
                    let p = NSPoint(x: x, y: y)
                    if !grab.rects.contains(where: { $0.insetBy(dx: -6, dy: -6).contains(p) }) { return p }
                }
            }
            return nil
        }

        /// Середина значка: за неё файл берут.
        func iconPoint(in index: Int) -> NSPoint? {
            guard let icon = list.marqueeGrabArea(ofItem: index)?.rects.first(where: { !$0.isEmpty }) else { return nil }
            return NSPoint(x: icon.midX, y: icon.midY)
        }

        /// Место в списке, где нет ни одного файла.
        func emptyPoint() -> NSPoint? {
            let visible = list.visibleRect
            let p = NSPoint(x: visible.maxX - 6, y: list.isFlipped ? visible.maxY - 6 : visible.minY + 6)
            return list.marqueeItem(at: p) == nil ? p : nil
        }

        func event(_ type: NSEvent.EventType, at point: NSPoint, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: list.convert(point, to: nil), modifierFlags: flags,
                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }

        /// Нажали в `start`, протянули до `end`, отпустили.
        func drag(from start: NSPoint, to end: NSPoint, flags: NSEvent.ModifierFlags = []) {
            var queue = [event(.leftMouseDragged, at: NSPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2), flags: flags),
                         event(.leftMouseDragged, at: end, flags: flags)]
            list.marquee.events = { queue.isEmpty ? .released : .event(queue.removeFirst()) }
            list.mouseDown(with: event(.leftMouseDown, at: start, flags: flags))
        }

        func close() {
            vm.stopWatching()
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(atPath: folder)
        }
    }

    private func findList(in view: NSView) -> (any MarqueeList)? {
        if let list = view as? any MarqueeList, !view.isHiddenOrHasHiddenAncestor { return list }
        for sub in view.subviews { if let found = findList(in: sub) { return found } }
        return nil
    }

    private func panel(_ mode: ViewMode) throws -> Panel {
        let folder = NSTemporaryDirectory() + "рамка-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt", "f.txt"] {
            FileManager.default.createFile(atPath: folder + "/" + name, contents: Data("x".utf8))
        }
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                                pathDefaultsKey: "panel.path.marquee.\(id)",
                                viewModeDefaultsKey: "panel.mode.marquee.\(id)", showHiddenFiles: false)
        let vc = PanelViewController(viewModel: vm, tabsVM: PanelTabsViewModel(panelKey: "tabs.marquee.\(id)",
                                                                             initialPath: folder), side: .left)
        vc.loadViewIfNeeded()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = vc.view
        vm.loadFileSystemDirectory(at: folder, resetCursor: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        vm.viewMode = mode
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        vc.view.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(findList(in: vc.view), "список вида \(mode) на месте")
        switch mode {
        case .detailed: XCTAssertTrue(list is PanelNSTableView, "подробный вид — таблица")
        case .brief: XCTAssertTrue(list is BriefCollectionView, "краткий вид")
        case .thumbnails: XCTAssertTrue(list is ThumbnailsCollectionView, "значки")
        }
        list.marquee.isEnabled = { true }
        return Panel(vc: vc, vm: vm, window: window, folder: folder, list: list)
    }

    private let modes: [ViewMode] = [.detailed, .brief, .thumbnails]

    /// Нажали на пустой части строки, протянули через соседнюю — выделены обе.
    func test_рамкаСПустойЧастиСтроки() throws {
        for mode in modes {
            let p = try panel(mode)
            defer { p.close() }
            let b = p.index(of: "b.txt"), c = p.index(of: "c.txt")
            let start = try XCTUnwrap(p.blankPoint(in: b), "\(mode): в ячейке есть пустое место")
            let end = try XCTUnwrap(p.iconPoint(in: c), "\(mode): у ячейки есть значок")
            p.drag(from: start, to: end)
            XCTAssertEqual(p.vm.selectedPaths, [p.path("b.txt"), p.path("c.txt")], "\(mode)")
            XCTAssertFalse(p.list.subviews.contains { $0 is MarqueeOverlayView }, "\(mode): рамка убрана")
        }
    }

    /// За значок и имя файл берут и тащат; рамка оттуда не начинается.
    func test_заЗначокИИмя_неРамка() throws {
        for mode in modes {
            let p = try panel(mode)
            defer { p.close() }
            let b = p.index(of: "b.txt")
            let icon = try XCTUnwrap(p.iconPoint(in: b))
            let blank = try XCTUnwrap(p.blankPoint(in: b))
            let empty = try XCTUnwrap(p.emptyPoint(), "\(mode): в списке есть пустое место")
            XCTAssertFalse(p.list.marqueeStarts(at: icon, item: b, event: p.event(.leftMouseDown, at: icon)), "\(mode)")
            XCTAssertTrue(p.list.marqueeStarts(at: blank, item: b, event: p.event(.leftMouseDown, at: blank)), "\(mode)")
            XCTAssertTrue(p.list.marqueeStarts(at: empty, item: nil, event: p.event(.leftMouseDown, at: empty)), "\(mode)")
            // ⌃-щелчок — это меню, не рамка.
            XCTAssertFalse(p.list.marqueeStarts(at: empty, item: nil,
                                                event: p.event(.leftMouseDown, at: empty, flags: .control)), "\(mode)")
            // Настройка выключена — всё как раньше.
            p.list.marquee.isEnabled = { false }
            XCTAssertFalse(p.list.marqueeStarts(at: blank, item: b, event: p.event(.leftMouseDown, at: blank)), "\(mode)")
            XCTAssertFalse(p.list.marqueeStarts(at: empty, item: nil, event: p.event(.leftMouseDown, at: empty)), "\(mode)")
        }
    }

    /// С пустого места списка: просто рамка заменяет выделение, с ⌘ — добавляет к нему.
    func test_рамкаСПустогоМеста() throws {
        for mode in modes {
            let p = try panel(mode)
            defer { p.close() }
            let last = p.vm.items.count - 1
            let lastPath = p.vm.items[last].path
            let empty = try XCTUnwrap(p.emptyPoint(), "\(mode): в списке есть пустое место")
            let icon = try XCTUnwrap(p.iconPoint(in: last))

            p.vm.selectedPaths = [p.path("a.txt")]
            p.drag(from: empty, to: icon)
            XCTAssertEqual(p.vm.selectedPaths, [lastPath], "\(mode): прежнее выделение заменено")

            p.vm.selectedPaths = [p.path("a.txt")]
            p.drag(from: empty, to: icon, flags: .command)
            XCTAssertEqual(p.vm.selectedPaths, [p.path("a.txt"), lastPath], "\(mode): с ⌘ — добавлено")

            // ⌘ через уже выделенный файл — снимает его.
            p.drag(from: empty, to: icon, flags: .command)
            XCTAssertEqual(p.vm.selectedPaths, [p.path("a.txt")], "\(mode): с ⌘ второй раз — снято")
        }
    }

    /// Щелчок без движения на пустой части строки — обычный щелчок: курсор встал на файл.
    func test_щелчокБезДвижения_какРаньше() throws {
        for mode in modes {
            let p = try panel(mode)
            defer { p.close() }
            let c = p.index(of: "c.txt")
            let blank = try XCTUnwrap(p.blankPoint(in: c))
            p.vm.selectedPaths = [p.path("a.txt")]
            p.list.marquee.events = { .released }
            p.list.mouseDown(with: p.event(.leftMouseDown, at: blank))
            XCTAssertEqual(p.vm.cursorIndex, c, "\(mode): курсор на файле")
            XCTAssertEqual(p.vm.selectedPaths, [], "\(mode): щелчок снял выделение")
        }
    }

    /// Как рамка выглядит на списке — снимок в обеих темах (FCXL_LOOK_DIR).
    func test_видРамки_снимок() throws {
        guard let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"], !dir.isEmpty else {
            throw XCTSkip("нет FCXL_LOOK_DIR")
        }
        // Цвета списка панель берёт по теме всей программы, не окна.
        let app = NSApplication.shared
        let saved = app.appearance
        defer { app.appearance = saved }
        for (name, appearance) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
          for mode in modes {
            app.appearance = NSAppearance(named: appearance)
            let p = try panel(mode)
            defer { p.close() }
            let b = p.index(of: "b.txt"), d = p.index(of: "d.txt")
            let start = try XCTUnwrap(p.blankPoint(in: b))
            let end = try XCTUnwrap(p.iconPoint(in: d))
            // Рамку останавливаем на полпути: снимок делается, пока мышь ещё «нажата».
            var shot: NSBitmapImageRep?
            var queue = [p.event(.leftMouseDragged, at: end)]
            p.list.marquee.events = { [list = p.list, view = p.vc.view] in
                if let next = queue.first { queue.removeFirst(); return .event(next) }
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                view.layoutSubtreeIfNeeded()
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    shot = rep
                }
                XCTAssertTrue(list.subviews.contains { $0 is MarqueeOverlayView }, "рамка на экране, пока тянут")
                return .released
            }
            p.list.mouseDown(with: p.event(.leftMouseDown, at: start))
            let png = try XCTUnwrap(shot?.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("рамка-\(mode.rawValue)-\(name).png"))
            XCTAssertEqual(p.vm.selectedPaths.count, 3, "\(mode): b, c, d под рамкой")
          }
        }
    }

    /// «..» рамкой не выделяется.
    func test_папкаВверхНеВыделяется() throws {
        for mode in modes {
            let p = try panel(mode)
            defer { p.close() }
            XCTAssertEqual(p.index(of: ".."), 0, "\(mode): в папке есть «..»")
            let a = p.index(of: "a.txt")
            let start = try XCTUnwrap(p.blankPoint(in: 0), "\(mode)")
            let end = try XCTUnwrap(p.iconPoint(in: a), "\(mode)")
            p.drag(from: start, to: end)
            XCTAssertEqual(p.vm.selectedPaths, [p.path("a.txt")], "\(mode)")
        }
    }
}

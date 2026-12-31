import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Ширина туннеля мышью: сколько можно и что при этом стоит на месте.
final class TunnelWidthRulesTests: XCTestCase {

    func test_правыйКрайВправо_шире_левыйНаоборот() {
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: 30, edge: .right, room: 500), 130)
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: -30, edge: .right, room: 500), 70)
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: 30, edge: .left, room: 500), 70)
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: -30, edge: .left, room: 500), 130)
    }

    func test_неВыходитЗаПределыИНеОтнимаетУПанелиПоследнее() {
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: 900, edge: .right, room: 900), TunnelWidth.range.upperBound)
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: -900, edge: .right, room: 900), TunnelWidth.range.lowerBound)
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: 90, edge: .right, room: 40), 140, "панели остаётся её минимум")
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: 90, edge: .right, room: -20), 100)
        XCTAssertEqual(TunnelWidth.dragged(from: 100, by: 10.4, edge: .right, room: 500), 110, "целыми точками")
    }

    func test_ширеПрежнегоПредела() {
        XCTAssertGreaterThan(TunnelWidth.range.upperBound, 150, "у ползунка было до 150 — мышью тянуть было бы некуда")
        XCTAssertEqual(TunnelWidth.range.lowerBound, 20)
    }

    /// Строками — только когда имена помещаются; но не позже прежнего предела в 150.
    func test_строкамиКогдаИменаВлезают() {
        let short = TunnelWidth.rowThreshold(labels: ["Сеть", "Вид"], fontSize: 11, iconBox: 18)
        let usual = TunnelWidth.rowThreshold(labels: ["Сеть", "Рабочий стол"], fontSize: 11, iconBox: 18)
        let long = TunnelWidth.rowThreshold(labels: ["Очень длинное имя папки с проектами"], fontSize: 11, iconBox: 18)
        XCTAssertEqual(short, 100)
        XCTAssertGreaterThan(usual, 110)
        XCTAssertLessThan(usual, 140)
        XCTAssertEqual(long, 150)
    }
}

/// Строки «значок и имя» — столбиком по середине туннеля, значки друг под другом.
final class TunnelRowInsetTests: XCTestCase {
    func test_столбикПоСередине_аБезЗапасаУКрая() {
        let labels = ["Сеть", "Рабочий стол"]
        let wide = TunnelWidth.rowInset(labels: labels, width: 240, fontSize: 11, iconBox: 18)
        let longest = ("Рабочий стол" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
        XCTAssertEqual(wide * 2 + 18 + TunnelWidth.rowSpacing + longest, 240, accuracy: 2, "поровну слева и справа")
        let threshold = TunnelWidth.rowThreshold(labels: labels, fontSize: 11, iconBox: 18)
        XCTAssertEqual(TunnelWidth.rowInset(labels: labels, width: threshold, fontSize: 11, iconBox: 18),
                       TunnelWidth.rowPadding, accuracy: 4, "на пороге — почти обычные поля, без скачка")
        XCTAssertEqual(TunnelWidth.rowInset(labels: ["Очень длинное имя папки с проектами"], width: 150, fontSize: 11,
                                            iconBox: 18), TunnelWidth.rowPadding, "имя длиннее туннеля — от края")
        XCTAssertEqual(TunnelWidth.rowInset(labels: [], width: 20, fontSize: 11, iconBox: 18), TunnelWidth.rowPadding)
    }
}

/// Проценты панелей над кнопками: в самом узком туннеле — короче, а не «50.0…».
final class TunnelRatioTextTests: XCTestCase {
    func test_вУзкомКороче_вОбычномКакБыло() {
        let size = TunnelLabelFont.size(8, labelsShown: false)
        XCTAssertEqual(TunnelWidth.ratioText(0.5, width: 36, fontSize: size), "50.0 / 50.0")
        XCTAssertEqual(TunnelWidth.ratioText(0.333, width: 92, fontSize: size), "33.3 / 66.7")
        XCTAssertEqual(TunnelWidth.ratioText(0.5, width: 20, fontSize: size), "50/50")
        XCTAssertEqual(TunnelWidth.ratioText(0.335, width: 20, fontSize: size), "34/66", "в сумме всегда сто")
    }

    /// Какую строку ни выбрали, сжавшись до своего предела, она помещается целиком.
    func test_помещаетсяВЛюбойШирине() {
        for width in stride(from: TunnelWidth.range.lowerBound, through: 60, by: 1) {
            for chosen in [7.0, 8.0, 10.0] {
                let size = TunnelLabelFont.size(chosen, labelsShown: false)
                let text = TunnelWidth.ratioText(0.5, width: width, fontSize: size)
                let needed = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width
                XCTAssertLessThanOrEqual(needed * TunnelLabelFont.readoutMinimumScale(size), width, "\(width), шрифт \(chosen)")
            }
        }
    }
}

/// Порог строк — по настоящей кнопке: на нём имя помещается целиком.
@MainActor
final class TunnelRowFitTests: XCTestCase {
    func test_наПорогеИмяПомещаетсяЦеликом() {
        let saved = UserDefaults.standard.object(forKey: TunnelLabelFont.defaultsKey)
        defer { UserDefaults.standard.set(saved, forKey: TunnelLabelFont.defaultsKey) }
        for fontSize in [7.0, 8.0, 10.0] {
            UserDefaults.standard.set(fontSize, forKey: TunnelLabelFont.defaultsKey)
            for label in ["Рабочий стол", "Программы", "Перемест."] {
                let look = TunnelIconLook.standard
                let row = NSHostingView(rootView: DividerButtonView(icon: "folder", tooltip: "", subtitle: label,
                                                                    horizontal: true, look: look) {})
                let needed = TunnelWidth.rowWidth(labels: [label], fontSize: TunnelLabelFont.size(fontSize, row: true),
                                                  iconBox: look.boxSide)
                XCTAssertGreaterThanOrEqual(needed, row.fittingSize.width, "\(label), шрифт \(fontSize)")
                XCTAssertLessThan(needed, row.fittingSize.width + 6, "и не с большим запасом")
            }
        }
    }
}

/// Живое окно: тянут край туннеля настоящими событиями мыши.
@MainActor
final class TunnelWidthDragTests: XCTestCase {

    private var split: MainSplitViewController!
    private var window: NSWindow!
    private var models: [PanelViewModel] = []
    private var folder = ""
    private var saved: Any?

    /// Подключения общие на весь процесс, и каждое — кнопка в шапке обеих панелей. Тесты живых
    /// хранилищ оставляют здесь свои, и наименьшая ширина панели становилась другой.
    private func disconnectAll() {
        for session in RemoteSessionRegistry.shared.sessions { RemoteSessionRegistry.shared.replace(session, with: nil) }
    }

    private func connect(_ label: String) {
        let connection = RemoteConnection(label: label, proto: .sftp, host: "example.com")
        RemoteSessionRegistry.shared.replace(nil, with: RemoteSession(connection: connection, fileSystem: StubRemoteFileSystem()))
    }

    override func setUp() {
        super.setUp()
        disconnectAll()
        saved = UserDefaults.standard.object(forKey: TunnelWidth.defaultsKey)
        UserDefaults.standard.set(100.0, forKey: TunnelWidth.defaultsKey)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fcxl-tunnel-\(UUID().uuidString)").path
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        build()
    }

    override func tearDown() {
        close()
        disconnectAll()
        if let saved { UserDefaults.standard.set(saved, forKey: TunnelWidth.defaultsKey) }
        else { UserDefaults.standard.removeObject(forKey: TunnelWidth.defaultsKey) }
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    private func close() {
        for model in models { model.stopWatching() }
        window.contentViewController = nil
        window.close()
    }

    private func build() {
        let folder = self.folder
        func vm(_ side: String) -> PanelViewModel {
            PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                           pathDefaultsKey: "test.tunnelwidth.\(side).\(UUID().uuidString)",
                           viewModeDefaultsKey: "test.tunnelwidth.mode.\(side).\(UUID().uuidString)",
                           showHiddenFiles: false, launchPath: folder)
        }
        models = [vm("left"), vm("right")]
        split = MainSplitViewController(
            leftPanel: models[0], rightPanel: models[1],
            leftTabs: PanelTabsViewModel(panelKey: "test.tw.l.\(UUID().uuidString)", initialPath: folder),
            rightTabs: PanelTabsViewModel(panelKey: "test.tw.r.\(UUID().uuidString)", initialPath: folder))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 500),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = split
        split.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 1200, height: 500))
        settle()
    }

    private func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private var stored: Double { UserDefaults.standard.double(forKey: TunnelWidth.defaultsKey) }
    private var tunnel: NSRect { split.tunnelHostView.frame }
    private var handles: [TunnelEdgeHandle] { split.tunnelEdgeHandles.filter { !$0.isHidden } }

    private func event(_ type: NSEvent.EventType, x: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 200), modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// Нажать на краю, провести, отпустить. Окно на экран не выводится, и само оно мышь не
    /// разносит — поэтому событие получает тот вид, который окно находит под указателем.
    private var pressed: NSView?
    private func press(at x: CGFloat) {
        pressed = window.contentView?.superview?.hitTest(NSPoint(x: x, y: 200))
        XCTAssertTrue(pressed is TunnelEdgeHandle, "под мышью ручка, а не \(pressed.map { "\(type(of: $0))" } ?? "ничего")")
        pressed?.mouseDown(with: event(.leftMouseDown, x: x))
    }

    private func release(at x: CGFloat) {
        pressed?.mouseUp(with: event(.leftMouseUp, x: x))
        pressed = nil
        settle()
    }

    private func drag(from x: CGFloat, by dx: CGFloat, release: Bool = true) {
        press(at: x)
        for step in 1...4 { pressed?.mouseDragged(with: event(.leftMouseDragged, x: x + dx * CGFloat(step) / 4)) }
        settle()
        if release { self.release(at: x + dx) }
    }

    func test_туннельСлева_тянетсяЗаПравыйКрай() {
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        XCTAssertEqual(handles.map(\.edge), [.right], "у края окна тянуть нечего")
        drag(from: tunnel.maxX - 1, by: 60)
        XCTAssertEqual(tunnel.width, 160, accuracy: 1)
        XCTAssertEqual(split.leftPanelVC.view.frame.minX, tunnel.maxX, accuracy: 1, "список — вплотную")
        XCTAssertEqual(split.leftPanelVC.view.frame.maxX, split.view.bounds.width, accuracy: 1)
        XCTAssertEqual(stored, 160, "запомнилось — и ползунок в настройках покажет то же")
    }

    func test_туннельСправа_тянетсяЗаЛевыйКрай() {
        split.setLayout(singlePanel: true, tunnel: .trailing)
        settle()
        XCTAssertEqual(handles.map(\.edge), [.left])
        drag(from: tunnel.minX + 1, by: -50)
        XCTAssertEqual(tunnel.width, 150, accuracy: 1)
        XCTAssertEqual(tunnel.maxX, split.view.bounds.width, accuracy: 1)
    }

    /// Пока тянут, в настройки не пишется: на каждую запись программа пересматривает все настройки.
    func test_вНастройкиПишетсяОдинРаз_когдаОтпустили() {
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        drag(from: tunnel.maxX - 1, by: 40, release: false)
        XCTAssertEqual(tunnel.width, 140, accuracy: 1, "ширина едет за мышью сразу")
        XCTAssertEqual(stored, 100)
        release(at: tunnel.maxX)
        XCTAssertEqual(stored, 140)
        XCTAssertEqual(tunnel.width, 140, accuracy: 1)
    }

    func test_щелчокБезПротяжкиНичегоНеМеняет() {
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        press(at: tunnel.maxX - 1)
        release(at: tunnel.maxX - 1)
        XCTAssertEqual(tunnel.width, 100, accuracy: 1)
        XCTAssertEqual(stored, 100)
    }

    /// У двух панелей края два, и тот, за который не тянут, стоит на месте.
    func test_двеПанели_другойКрайНаМесте() {
        XCTAssertEqual(handles.map(\.edge), [.left, .right])
        let left = split.leftPanelVC.view.frame.width
        drag(from: tunnel.maxX - 1, by: 60)
        XCTAssertEqual(tunnel.width, 160, accuracy: 1)
        XCTAssertEqual(split.leftPanelVC.view.frame.width, left, accuracy: 1, "левая панель не тронута")
        let right = split.rightPanelVC.view.frame.width
        drag(from: tunnel.minX + 1, by: 30)
        XCTAssertEqual(tunnel.width, 130, accuracy: 1)
        XCTAssertEqual(split.rightPanelVC.view.frame.width, right, accuracy: 1, "правая панель не тронута")
        drag(from: tunnel.minX + 1, by: -80)
        XCTAssertEqual(tunnel.width, 210, accuracy: 1, "и влево расширяется — за счёт левой панели")
        XCTAssertEqual(split.rightPanelVC.view.frame.width, right, accuracy: 1)
    }

    /// За край — ширина, за середину — пропорции, как раньше. Одно нажатие оба дела не начинает.
    func test_серединаПоПрежнемуДелитПанели_аКрайНет() {
        XCTAssertTrue(split.startsRatioDrag(at: NSPoint(x: tunnel.midX, y: 200)))
        XCTAssertFalse(split.startsRatioDrag(at: NSPoint(x: tunnel.maxX - 1, y: 200)))
        XCTAssertFalse(split.startsRatioDrag(at: NSPoint(x: tunnel.minX + 1, y: 200)))
    }

    func test_безТуннеляРучекНет() {
        split.setLayout(singlePanel: true, tunnel: .hidden)
        settle()
        XCTAssertTrue(handles.isEmpty)
    }

    /// Самое узкое главное окно — 980: самый широкий туннель помещается и окно не распирает.
    func test_главноеОкноНаименьшее_широкийТуннельПомещается() {
        UserDefaults.standard.set(240.0, forKey: TunnelWidth.defaultsKey)
        window.setContentSize(NSSize(width: 980, height: 500))
        settle()
        XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1)
        XCTAssertEqual(tunnel.width, 240, accuracy: 1)
    }

    /// Главное окно ставит просмотр и правку на место неактивной панели. Туннель тянется и
    /// тогда: соседний край стоит, окно не растёт, а граница не убегает от мыши.
    func test_просмотрИПравкаНаМестеПанели_туннельТянется() throws {
        let text = folder + "/запись.txt", rich = folder + "/письмо.rtf"
        try "строка".write(toFile: text, atomically: true, encoding: .utf8)
        try #"{\rtf1\ansi text}"#.write(toFile: rich, atomically: true, encoding: .utf8)
        models[0].loadDirectory()
        settle()
        let ways: [(String, () -> Void, () -> Void)] = [
            ("просмотр", { [split, models] in split!.showEmbeddedViewer(viewModel: models[0], useNativeQL: false) },
             { [split] in split!.closeEmbeddedViewer() }),
            ("правка текста", { [split] in split!.showEmbeddedEditor(filePath: text) },
             { [split] in split!.closeEmbeddedEditor() }),
            ("правка RTF", { [split] in split!.showEmbeddedRTFEditor(filePath: rich) },
             { [split] in split!.closeEmbeddedEditor() }),
        ]
        for (name, open, shut) in ways {
            for side in [MainSplitViewController.PanelSide.left, .right] {
                UserDefaults.standard.set(100.0, forKey: TunnelWidth.defaultsKey)
                split.setSplitRatio(0.5)
                split.setActivePanel(side)
                open()
                window.setContentSize(NSSize(width: 980, height: 500))
                settle()
                let what = "\(name), активна \(side)"
                XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1, what)
                // Спрятанную под просмотром панель сперва сужают: место отдаёт она, и отдать
                // больше своего минимума не может — как и видимая.
                let covered = side == .left ? TunnelWidth.Edge.right : .left
                split.setSplitRatio(covered == .right ? 0.58 : 0.42)
                settle()
                let fixed = covered == .right ? tunnel.minX : tunnel.maxX
                let grab = covered == .right ? tunnel.maxX - 1 : tunnel.minX + 1
                drag(from: grab, by: covered == .right ? 300 : -300)
                XCTAssertEqual(covered == .right ? tunnel.minX : tunnel.maxX, fixed, accuracy: 1,
                               "\(what): другой край стоит")
                XCTAssertGreaterThan(tunnel.width, 110, what)
                XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1, "\(what): окно не выросло")
                shut()
                settle()
            }
        }
    }

    /// Пропорции мышью ставятся от 15 до 85 процентов, но край туннеля в широком окне может
    /// зайти и дальше — соседний край от этого ехать не должен.
    func test_широкоеОкно_узкаяПанель_другойКрайСтоит() {
        window.setContentSize(NSSize(width: 2600, height: 500))
        settle()
        split.setSplitRatio(0.15)
        settle()
        let right = tunnel.maxX
        drag(from: tunnel.minX + 1, by: -30)
        XCTAssertEqual(tunnel.width, 130, accuracy: 1)
        XCTAssertEqual(tunnel.maxX, right, accuracy: 1)
    }

    /// Правая кнопка на краю — меню туннеля, как везде на нём.
    func test_праваяКнопкаПроходитСквозьРучку() throws {
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        let handle = try XCTUnwrap(handles.first)
        XCTAssertTrue(TunnelEdgeHandle.takes(.leftMouseDown, modifiers: []))
        XCTAssertFalse(TunnelEdgeHandle.takes(.rightMouseDown, modifiers: []))
        XCTAssertFalse(TunnelEdgeHandle.takes(.leftMouseDown, modifiers: .control), "Control и щелчок — то же, что правая")
        XCTAssertEqual(handle.frame.height, split.view.bounds.height, accuracy: 1, "во всю высоту")
        XCTAssertGreaterThan(handle.frame.maxX, tunnel.maxX, "захватывает границу с обеих сторон")
        XCTAssertLessThanOrEqual(handle.frame.maxX - tunnel.maxX, 3, "но полосу прокрутки списка не отнимает")
    }

    /// Туннель шире, чем позволяет окно, уступает, а в широком окне возвращается к своей ширине.
    /// Без этого он распирал бы окно, и панель у правого края экрана вылезала бы за него.
    func test_узкоеОкно_туннельУступаетИВозвращается() {
        UserDefaults.standard.set(240.0, forKey: TunnelWidth.defaultsKey)
        for (single, place, narrow) in [(true, MainSplitViewController.TunnelPlace.leading, 500.0), (false, .between, 800.0)] {
            split.setLayout(singlePanel: single, tunnel: place)
            settle()
            XCTAssertEqual(tunnel.width, 240, accuracy: 1)
            window.setContentSize(NSSize(width: narrow, height: 500))
            settle()
            XCTAssertEqual(split.view.bounds.width, narrow, accuracy: 1, "окно туннель не распирает")
            XCTAssertLessThan(tunnel.width, 200)
            XCTAssertGreaterThan(tunnel.width, 40)
            XCTAssertEqual(split.tunnelWidth.shown ?? 0, tunnel.width, accuracy: 1, "и содержимое рисуется по ней")
            XCTAssertEqual(stored, 240, "выбранная ширина не забыта")
            window.setContentSize(NSSize(width: 1200, height: 500))
            settle()
            XCTAssertEqual(tunnel.width, 240, accuracy: 1)
        }
    }

    /// Подключили сервер или диск — в шапке прибавилась кнопка, и панель уже прежнего не
    /// сожмётся. Место отдаёт туннель, а не окно: оно росло само (с 980 до 1176) и потом не
    /// сужалось. Отключили — туннель снова выбранной ширины.
    func test_подключилиСервер_уступаетТуннельАНеОкно() {
        UserDefaults.standard.set(240.0, forKey: TunnelWidth.defaultsKey)
        window.setContentSize(NSSize(width: 980, height: 500))
        settle()
        XCTAssertEqual(tunnel.width, 240, accuracy: 1)
        let before = split.leftPanelVC.view.fittingSize.width
        connect("Рабочий сервер")
        settle(); settle()
        let least = split.leftPanelVC.view.fittingSize.width
        XCTAssertGreaterThan(least, before + 20, "иначе тест ничего не проверяет")
        XCTAssertLessThan(2 * least + TunnelWidth.range.lowerBound, 980, "панелям место есть")
        XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1, "окно само не растёт")
        XCTAssertEqual(tunnel.width, min(240, 980 - 2 * least), accuracy: 2)
        XCTAssertEqual(split.tunnelWidth.shown ?? 0, tunnel.width, accuracy: 1, "содержимое рисуется по ней")
        XCTAssertEqual(stored, 240, "выбранная ширина не забыта")
        disconnectAll()
        settle(); settle()
        XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1)
        XCTAssertEqual(tunnel.width, 240, accuracy: 1, "место вернулось — вернулся и туннель")
    }

    /// Ужатый туннель тянут от той ширины, что на экране, а не от выбранной когда-то: иначе он
    /// прыгал бы под мышью. Щелчок без протяжки выбранную ширину не меняет.
    func test_ужатыйТуннель_тянетсяОтВидимойШирины() {
        UserDefaults.standard.set(240.0, forKey: TunnelWidth.defaultsKey)
        connect("Рабочий сервер")
        window.setContentSize(NSSize(width: 980, height: 500))
        settle(); settle()
        let seen = tunnel.width
        XCTAssertLessThan(seen, 230)
        XCTAssertGreaterThan(seen, 60)
        press(at: tunnel.maxX - 1)
        release(at: tunnel.maxX - 1)
        XCTAssertEqual(stored, 240, "щелчок ничего не выбрал")
        drag(from: tunnel.maxX - 1, by: -30)
        settle()
        XCTAssertEqual(tunnel.width, seen - 30, accuracy: 1)
        XCTAssertEqual(stored, Double(seen - 30), accuracy: 1)
        XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1)
    }

    /// И сузить окно с подключённым сервером можно до наименьшего.
    func test_сПодключённымСервером_окноСужается() {
        UserDefaults.standard.set(240.0, forKey: TunnelWidth.defaultsKey)
        connect("Рабочий сервер")
        settle(); settle()
        for width in stride(from: 1200.0, through: 980.0, by: -20) {
            window.setContentSize(NSSize(width: width, height: 500))
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(split.view.bounds.width, width, accuracy: 1)
        }
        settle()
        XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1)
        XCTAssertEqual(split.leftPanelVC.view.frame.width, split.rightPanelVC.view.frame.width, accuracy: 2, "панели поровну")
    }

    /// Размер окна сильнее доли левой панели. Было наоборот: при сужении прежняя ширина панели
    /// держала окно (480 + 128 + 336 = 944 вместо 800), туннель возвращался к своим 240, и окно
    /// застревало на 913 — изредка, когда раскладка опережала смену размера. Здесь окно
    /// изображает правило той же силы, с какой свой размер держит настоящее.
    func test_размерОкнаСильнееДолиПанели() {
        UserDefaults.standard.set(240.0, forKey: TunnelWidth.defaultsKey)
        settle()
        for ratio in [0.5, 0.7, 0.3] {
            split.setSplitRatio(ratio)
            settle()
            let size = split.view.widthAnchor.constraint(equalToConstant: 800)
            size.priority = .windowSizeStayPut
            size.isActive = true
            XCTAssertLessThanOrEqual(split.view.fittingSize.width, 801, "доля левой \(ratio)")
            size.isActive = false
        }
    }

    /// Доля при этом соблюдается точно, пока обеим панелям хватает места.
    func test_доляПанелиТочнаяВЛюбомОкне() {
        for width in [1200.0, 1900.0, 2600.0] {
            window.setContentSize(NSSize(width: width, height: 500))
            for ratio in [0.5, 0.35, 0.65] {
                split.setSplitRatio(ratio)
                settle()
                XCTAssertEqual(split.leftPanelVC.view.frame.width, (width - 100) * ratio, accuracy: 1, "\(width), \(ratio)")
                XCTAssertEqual(tunnel.width, 100, accuracy: 1)
            }
        }
    }

    /// Пропорции из меню и мышью в небольшом окне: панель упирается в свой минимум, а окно не
    /// растёт. И сузить его потом можно, хоть левая панель и занимает большую долю.
    func test_пропорцииНеРаспираютОкно() {
        window.setContentSize(NSSize(width: 980, height: 500))
        settle()
        for ratio in [0.7, 0.85, 0.3, 0.15] {
            split.setSplitRatio(ratio)
            settle()
            XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1, "доля левой \(ratio)")
        }
        window.setContentSize(NSSize(width: 1500, height: 500))
        settle()
        split.setSplitRatio(0.7)
        settle()
        XCTAssertEqual(split.leftPanelVC.view.frame.width, 1400 * 0.7, accuracy: 1, "в широком — ровно 70 %")
        for width in stride(from: 1480.0, through: 980.0, by: -20) {
            window.setContentSize(NSSize(width: width, height: 500))
            window.contentView?.layoutSubtreeIfNeeded()
        }
        settle()
        XCTAssertEqual(split.view.bounds.width, 980, accuracy: 1)
    }

    /// Окно расширяют: заранее распирать его нельзя.
    func test_передРасширением_окноНеРастётСамо() {
        window.setContentSize(NSSize(width: 800, height: 500))
        settle()
        settle()
        XCTAssertEqual(split.view.bounds.width, 800, accuracy: 1)
    }

    /// Тянут дальше, чем список может отдать, — туннель упирается, а окно не растёт.
    func test_окноОтПротяжкиНеРастёт() {
        split.setLayout(singlePanel: true, tunnel: .trailing)
        window.setContentSize(NSSize(width: 480, height: 500))
        settle()
        let before = split.view.bounds.width
        drag(from: tunnel.minX + 1, by: -300)
        XCTAssertEqual(split.view.bounds.width, before, accuracy: 1)
        XCTAssertGreaterThan(tunnel.width, 100)
        XCTAssertLessThan(tunnel.width, 200)
    }

    /// Панель сужают мышью: замер идёт на каждом шаге и должен укладываться в кадр.
    func test_сужениеОкнаШагами_туннельУступаетИНеТормозит() {
        UserDefaults.standard.set(240.0, forKey: TunnelWidth.defaultsKey)
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        var spent = 0.0
        let widths = stride(from: 700.0, through: 440.0, by: -20)
        for width in widths {
            let started = CFAbsoluteTimeGetCurrent()
            spent += CFAbsoluteTimeGetCurrent() - started
            window.setContentSize(NSSize(width: width, height: 500))
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(split.view.bounds.width, width, accuracy: 1)
        }
        let step = spent / Double(Array(widths).count) * 1000
        print("ЗАМЕР шаг, мс:", step)
        XCTAssertLessThan(step, 16)
    }

    /// Содержимое рисуется ровно в ту ширину, которая на экране, а не в ту, что в настройках.
    func test_содержимоеПоШиринеНаЭкране() {
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        drag(from: tunnel.maxX - 1, by: 80, release: false)
        XCTAssertEqual(split.tunnelWidth.shown ?? 0, 180, accuracy: 1)
        XCTAssertEqual(split.tunnelDrop.actionSlots.first?.width ?? 0, 180, accuracy: 1, "кнопки растянулись вместе с туннелем")
        release(at: tunnel.maxX)
    }

    /// По картинке: у столбика кнопок слева и справа поровну, и значки не разъехались.
    func test_широкийТуннель_кнопкиПоСередине() throws {
        for width in [170.0, 240.0] {
            UserDefaults.standard.set(width, forKey: TunnelWidth.defaultsKey)
            settle()
            settle()
            let host = split.tunnelHostView
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / host.bounds.width
            let slots = split.tunnelDrop.folderSlots + split.tunnelDrop.actionSlots
            XCTAssertGreaterThan(slots.count, 4)
            let rows = slots.map { slot -> (left: CGFloat, right: CGFloat) in
                let background = rep.colorAt(x: Int(6 * scale), y: Int(slot.midY * scale))?.brightnessComponent ?? 0
                let drawn = (Int(4 * scale)..<rep.pixelsWide - Int(4 * scale)).filter { x in
                    stride(from: Int(slot.minY * scale) + 1, to: Int(slot.maxY * scale) - 1, by: 1).contains { y in
                        abs((rep.colorAt(x: x, y: y)?.brightnessComponent ?? background) - background) > 0.12
                    }
                }
                return (CGFloat(drawn.first ?? 0) / scale, CGFloat(drawn.last ?? 0) / scale)
            }
            let left = try XCTUnwrap(rows.map(\.left).min()), right = try XCTUnwrap(rows.map(\.right).max())
            XCTAssertEqual(left, width - right, accuracy: 5, "ширина \(width): слева \(left), справа \(width - right)")
            XCTAssertLessThan(try XCTUnwrap(rows.map(\.left).max()) - left, 6, "значки в одной колонке")
        }
    }

    /// Картинки туннеля главного окна — в FCXL_LOOK_DIR, посмотреть глазами: обе темы, вся ширина.
    func test_картинкиГлавногоОкна() throws {
        guard let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] else { return }
        for (theme, look) in [("тёмный", NSAppearance.Name.darkAqua), ("светлый", .aqua)] {
            window.appearance = NSAppearance(named: look)
            for width in [20.0, 36.0, 92.0, 150.0, 240.0] {
                UserDefaults.standard.set(width, forKey: TunnelWidth.defaultsKey)
                settle()
                settle()
                let whole = split.view
                let part = NSRect(x: tunnel.minX - 60, y: 0, width: tunnel.width + 120, height: whole.bounds.height)
                let rep = try XCTUnwrap(whole.bitmapImageRepForCachingDisplay(in: part))
                whole.cacheDisplay(in: part, to: rep)
                let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: "\(dir)/главное-\(theme)-\(Int(width)).png"))
            }
        }
    }

    /// Ползунок в настройках работает, как работал.
    func test_ползунокВНастройках() {
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        UserDefaults.standard.set(200.0, forKey: TunnelWidth.defaultsKey)
        settle()
        XCTAssertEqual(tunnel.width, 200, accuracy: 1)
        XCTAssertEqual(split.tunnelDrop.actionSlots.first?.width ?? 0, 200, accuracy: 1)
    }
}

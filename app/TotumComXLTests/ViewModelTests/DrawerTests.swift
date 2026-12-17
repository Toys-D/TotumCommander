import AppKit
import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Выдвижная панель: где она стоит у края экрана, какое сочетание её зовёт и чем её окно
/// отличается от главного.
final class DrawerGeometryTests: XCTestCase {

    /// Экран 1600×1000: сверху строка меню, снизу Dock высотой 40.
    private let visible = NSRect(x: 0, y: 40, width: 1600, height: 935)

    func test_уКраяВоВсюВысотуИлиШирину() {
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .right, visible: visible, fraction: 0.4),
                       NSRect(x: 960, y: 40, width: 640, height: 935))
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .left, visible: visible, fraction: 0.4),
                       NSRect(x: 0, y: 40, width: 640, height: 935))
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .top, visible: visible, fraction: 0.4),
                       NSRect(x: 0, y: 601, width: 1600, height: 374))
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .bottom, visible: visible, fraction: 0.4),
                       NSRect(x: 0, y: 40, width: 1600, height: 374))
    }

    /// Второй монитор левее главного: начало координат у него отрицательное.
    func test_второйМонитор() {
        let left = NSRect(x: -1440, y: 0, width: 1440, height: 875)
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .right, visible: left, fraction: 0.5),
                       NSRect(x: -720, y: 0, width: 720, height: 875))
    }

    func test_неУжеОднойПанелиИНеБольшеЭкрана() {
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .right, visible: visible, fraction: 0.01).width,
                       DrawerGeometry.minimumSize.width)
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .top, visible: visible, fraction: 0.01).height,
                       DrawerGeometry.minimumSize.height)
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .left, visible: visible, fraction: 3).width, 1600)
        let tiny = NSRect(x: 0, y: 0, width: 300, height: 200)
        XCTAssertEqual(DrawerGeometry.shownFrame(edge: .right, visible: tiny, fraction: 0.4), tiny,
                       "экран меньше панели — панель по экрану")
    }

    /// Выезжает из-за своего края.
    func test_выезжаетСоСвоегоКрая() {
        let frame = NSRect(x: 960, y: 40, width: 640, height: 935)
        XCTAssertEqual(DrawerGeometry.slideFrame(edge: .right, from: frame).minX, 960 + 160)
        XCTAssertEqual(DrawerGeometry.slideFrame(edge: .left, from: frame).minX, 960 - 160)
        XCTAssertEqual(DrawerGeometry.slideFrame(edge: .top, from: frame).minY, 40 + 160)
        XCTAssertEqual(DrawerGeometry.slideFrame(edge: .bottom, from: frame).minY, 40 - 160)
        XCTAssertEqual(DrawerGeometry.slideFrame(edge: .right, from: frame).size, frame.size)
        let narrow = NSRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(DrawerGeometry.slideFrame(edge: .left, from: narrow).minX, -100,
                       "узкая — ровно на свою ширину")
    }

    /// Растянули руками — запоминается доля экрана.
    func test_растянутаяРукамиДоля() {
        XCTAssertEqual(DrawerGeometry.fraction(of: NSRect(x: 800, y: 40, width: 800, height: 935),
                                               edge: .right, visible: visible), 0.5)
        XCTAssertEqual(DrawerGeometry.fraction(of: NSRect(x: 0, y: 40, width: 1600, height: 935 * 0.3),
                                               edge: .bottom, visible: visible), 0.3, accuracy: 0.0001)
        XCTAssertEqual(DrawerGeometry.fraction(of: NSRect(x: 0, y: 40, width: 1600, height: 935),
                                               edge: .left, visible: visible), 0.95, "во весь экран — не больше 0,95")
        XCTAssertGreaterThan(DrawerGeometry.standardFraction(for: .right), 0.2)
        XCTAssertGreaterThan(DrawerGeometry.standardFraction(for: .top), 0.2)
        XCTAssertEqual(DrawerGeometry.clamped(0.01), 0.15)
    }
}

final class DrawerHotKeyTests: XCTestCase {

    func test_поУмолчаниюКонтролОпшнТ() {
        XCTAssertEqual(DrawerHotKey.standard.text, "⌃⌥T")
        XCTAssertTrue(DrawerHotKey.standard.isAllowed)
    }

    func test_сохраняетсяИЧитается() {
        let key = DrawerHotKey(keyCode: 49, modifiers: [.command, .shift])
        XCTAssertEqual(DrawerHotKey(storage: key.storage), key)
        XCTAssertNil(DrawerHotKey(storage: ""))
        XCTAssertNil(DrawerHotKey(storage: "мусор"))
        XCTAssertNil(DrawerHotKey(storage: "17:x"))
    }

    func test_модификаторыДляСистемы() {
        // cmdKey 256, shiftKey 512, optionKey 2048, controlKey 4096.
        XCTAssertEqual(DrawerHotKey.standard.carbonModifiers, 4096 | 2048)
        XCTAssertEqual(DrawerHotKey(keyCode: 0, modifiers: [.command, .shift]).carbonModifiers, 256 | 512)
    }

    func test_голуюБуквуНеОтнимаемУВсехПрограмм() {
        XCTAssertFalse(DrawerHotKey(keyCode: 17, modifiers: []).isAllowed)
        XCTAssertFalse(DrawerHotKey(keyCode: 17, modifiers: [.shift]).isAllowed)
        XCTAssertTrue(DrawerHotKey(keyCode: 17, modifiers: [.command]).isAllowed)
        XCTAssertTrue(DrawerHotKey(keyCode: 49, modifiers: [.option]).isAllowed)
        XCTAssertTrue(DrawerHotKey(keyCode: 96, modifiers: []).isAllowed, "F5 — можно и без модификаторов")
        XCTAssertFalse(DrawerHotKey(keyCode: 53, modifiers: [.command]).isAllowed, "Esc не отдаём")
    }

    func test_названиеКлавиши() {
        XCTAssertEqual(DrawerHotKey(keyCode: 96, modifiers: []).text, "F5")
        XCTAssertEqual(DrawerHotKey(keyCode: 49, modifiers: [.control, .command]).text, "⌃⌘Space")
        XCTAssertEqual(DrawerHotKey(keyCode: 50, modifiers: [.option, .shift]).text, "⌥⇧`")
        XCTAssertEqual(DrawerHotKey(keyCode: 18, modifiers: [.command]).text, "⌘1")
    }
}

/// Прятать ли панель от щелчка мимо неё — когда так задано в настройках.
final class DrawerOutsideClickTests: XCTestCase {

    private let drawer = NSRect(x: 960, y: 40, width: 640, height: 935)

    private func hides(enabled: Bool = true, shown: Bool = true, modal: Bool = false,
                       down: NSPoint, up: NSPoint? = nil) -> Bool {
        DrawerController.hidesOnOutsideClick(enabled: enabled, isShown: shown, modalOpen: modal,
                                             down: down, up: up ?? down, drawer: drawer)
    }

    func test_щелчокМимоПрячет() {
        XCTAssertTrue(hides(down: NSPoint(x: 300, y: 500)))
        XCTAssertTrue(hides(down: NSPoint(x: 300, y: 500), up: NSPoint(x: 303, y: 502)), "рука дрогнула — всё равно щелчок")
    }

    func test_щелчокПоСамойПанелиНеПрячет() {
        XCTAssertFalse(hides(down: NSPoint(x: 1000, y: 500)))
    }

    /// Тащат файл из Finder в панель: нажали мимо неё, но это не щелчок.
    func test_перетаскиваниеВПанельНеПрячет() {
        XCTAssertFalse(hides(down: NSPoint(x: 300, y: 500), up: NSPoint(x: 1100, y: 500)))
    }

    func test_безНастройкиИлиСОкномВопросаНеПрячет() {
        XCTAssertFalse(hides(enabled: false, down: NSPoint(x: 300, y: 500)))
        XCTAssertFalse(hides(shown: false, down: NSPoint(x: 300, y: 500)))
        XCTAssertFalse(hides(modal: true, down: NSPoint(x: 300, y: 500)),
                       "открыт вопрос перед копированием — панель ждёт ответа")
    }
}

final class MainWindowRoleTests: XCTestCase {

    /// Главное окно — с прежними ключами: у людей там лежат их вкладки и папки.
    func test_главноеОкноСПрежнимиКлючами() {
        XCTAssertEqual(MainWindowRole.main.keys, MainWindowRole.Keys(
            leftTabs: "left", rightTabs: "right", leftPath: "leftPanelPath", rightPath: "rightPanelPath",
            leftViewMode: "leftViewMode", rightViewMode: "rightViewMode"))
    }

    func test_выдвижнаяПанельСоСвоими() {
        let main = MainWindowRole.main.keys, drawer = MainWindowRole.drawer.keys
        let mainSet: Set = [main.leftTabs, main.rightTabs, main.leftPath, main.rightPath,
                            main.leftViewMode, main.rightViewMode]
        let drawerSet: Set = [drawer.leftTabs, drawer.rightTabs, drawer.leftPath, drawer.rightPath,
                              drawer.leftViewMode, drawer.rightViewMode]
        XCTAssertEqual(drawerSet.count, 6, "все шесть разные")
        XCTAssertTrue(mainSet.isDisjoint(with: drawerSet), "ни одного общего с главным окном")
        XCTAssertFalse(drawerSet.contains(""))
    }
}

/// Туннель выдвижной панели: свой набор папок и операций, главного окна не касается.
@MainActor
final class DrawerTunnelTests: XCTestCase {

    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "test.drawer.tunnel.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func test_свойНаборНеТрогаетГлавный() throws {
        let folder = NSTemporaryDirectory() + "туннель-панели-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: folder) }
        let main = TunnelStore(defaults: defaults)
        let drawer = TunnelStore(defaults: defaults, foldersKey: "d.folders", actionsKey: "d.actions")
        XCTAssertTrue(drawer.addFolder(path: folder))
        drawer.removeAction(key: drawer.actions[0].key)
        XCTAssertNotNil(defaults.data(forKey: "d.folders"))
        XCTAssertNil(defaults.data(forKey: TunnelStore.foldersKey), "папки главного туннеля не тронуты")
        XCTAssertNil(defaults.data(forKey: TunnelStore.actionsKey), "операции главного — тоже")
        XCTAssertFalse(main.folders.contains { $0.path == folder })
        // И читает своё обратно.
        let again = TunnelStore(defaults: defaults, foldersKey: "d.folders", actionsKey: "d.actions")
        XCTAssertTrue(again.folders.contains { $0.path == folder })
        XCTAssertEqual(again.actions.count, main.actions.count - 1)
    }

    func test_уОкнаСвойТуннель() {
        XCTAssertTrue(MainWindowRole.main.tunnelStore === TunnelStore.shared)
        XCTAssertFalse(MainWindowRole.drawer.tunnelStore === TunnelStore.shared)
    }

    /// Одна панель — туннель с выбранной стороны, по умолчанию со стороны середины экрана;
    /// две — между ними.
    func test_гдеСтоитТуннель() {
        func place(_ two: Bool, _ shown: Bool, _ edge: DrawerEdge, _ side: DrawerTunnelSide = .center)
            -> MainSplitViewController.TunnelPlace {
            DrawerController.tunnelPlace(twoPanels: two, showTunnel: shown, edge: edge, side: side)
        }
        XCTAssertEqual(place(false, true, .right), .leading)
        XCTAssertEqual(place(false, true, .left), .trailing)
        XCTAssertEqual(place(false, true, .top), .leading)
        XCTAssertEqual(place(false, true, .right, .right), .trailing, "выбрали «справа» — справа")
        XCTAssertEqual(place(false, true, .left, .left), .leading, "выбрали «слева» — слева")
        XCTAssertEqual(place(true, true, .left, .right), .between, "у двух панелей — между ними")
        XCTAssertEqual(place(true, false, .left), .hidden)
        XCTAssertEqual(place(false, false, .right, .left), .hidden)
        XCTAssertEqual(DrawerTunnelSide(rawValue: "мусор") ?? .center, .center)
    }

    /// Просмотр у одной панели — окошко рядом с ней, со стороны середины экрана, на экране.
    func test_окошкоПросмотраРядомСПанелью() {
        let visible = NSRect(x: 0, y: 40, width: 1600, height: 935)
        let right = NSRect(x: 1000, y: 40, width: 600, height: 935)
        let a = DrawerPreviewPopup.frame(drawer: right, visible: visible, edge: .right)
        XCTAssertLessThanOrEqual(a.maxX, right.minX, "левее панели, не на ней")
        XCTAssertGreaterThanOrEqual(a.width, 400)
        XCTAssertTrue(visible.contains(a))

        let left = NSRect(x: 0, y: 40, width: 600, height: 935)
        let b = DrawerPreviewPopup.frame(drawer: left, visible: visible, edge: .left)
        XCTAssertGreaterThanOrEqual(b.minX, left.maxX)
        XCTAssertTrue(visible.contains(b))

        let top = NSRect(x: 0, y: 555, width: 1600, height: 420)
        let c = DrawerPreviewPopup.frame(drawer: top, visible: visible, edge: .top)
        XCTAssertLessThanOrEqual(c.maxY, top.minY, "ниже панели")
        XCTAssertTrue(visible.contains(c))

        // Панель на весь экран — окошку негде встать рядом: тогда поверх, но целиком на экране.
        let wide = NSRect(x: 80, y: 40, width: 1520, height: 935)
        XCTAssertTrue(visible.contains(DrawerPreviewPopup.frame(drawer: wide, visible: visible, edge: .right)))
    }
}

/// Одна панель вместо двух: правая и разделитель прячутся, Tab никуда не уводит.
@MainActor
final class SplitSinglePanelTests: XCTestCase {

    private var folder = ""
    private var split: MainSplitViewController!
    private var window: NSWindow!
    private var models: [PanelViewModel] = []

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "одна-панель-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func vm(_ side: String) -> PanelViewModel {
            PanelViewModel(service: CoreBridgeService(), initialPath: folder,
                           pathDefaultsKey: "test.single.\(side).\(UUID().uuidString)",
                           viewModeDefaultsKey: "test.single.\(side).mode.\(UUID().uuidString)",
                           showHiddenFiles: false)
        }
        models = [vm("left"), vm("right")]
        split = MainSplitViewController(
            leftPanel: models[0], rightPanel: models[1],
            leftTabs: PanelTabsViewModel(panelKey: "test.single.l.\(UUID().uuidString)", initialPath: folder),
            rightTabs: PanelTabsViewModel(panelKey: "test.single.r.\(UUID().uuidString)", initialPath: folder))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = split
        split.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 600, height: 500))
        settle()
    }

    override func tearDown() {
        for model in models { model.stopWatching() }
        window.contentViewController = nil
        window.close()
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    private func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func test_однаПанельЗанимаетВсёОкно() {
        split.setActivePanel(.right)
        split.setSinglePanel(true)
        settle()
        XCTAssertTrue(split.isSinglePanel)
        XCTAssertTrue(split.rightPanelVC.view.isHidden)
        XCTAssertEqual(split.leftPanelVC.view.frame.width, split.view.bounds.width, accuracy: 1)
        XCTAssertEqual(split.activePanel, .left, "работает видимая панель")

        split.setActivePanel(.right)
        XCTAssertEqual(split.activePanel, .left, "спрятанную не выбрать — ни Tab, ни щелчком")

        split.setSinglePanel(false)
        settle()
        XCTAssertFalse(split.rightPanelVC.view.isHidden)
        XCTAssertLessThan(split.leftPanelVC.view.frame.width, split.view.bounds.width - 100,
                          "две панели — снова пополам")
        split.setActivePanel(.right)
        XCTAssertEqual(split.activePanel, .right)
    }

    /// Туннель у одной панели: слева от неё или справа, во всю высоту, панель — остальное.
    /// Закрытый просмотр не возвращает спрятанную правую панель.
    func test_послеПросмотраОднаПанельОстаётсяОдной() {
        split.setLayout(singlePanel: true, tunnel: .trailing)
        settle()
        split.showEmbeddedViewer(viewModel: models[0], useNativeQL: false)
        settle()
        XCTAssertTrue(split.isViewerEmbedded)
        split.closeEmbeddedViewer()
        settle()
        XCTAssertTrue(split.rightPanelVC.view.isHidden, "правая панель спрятана и после просмотра")
        XCTAssertFalse(split.leftPanelVC.view.isHidden)
        XCTAssertFalse(split.tunnelHostView.isHidden)
    }

    /// У выдвижной панели просмотр — окошко рядом: туннель и список остаются на месте,
    /// Esc, F3 и щелчок по списку его закрывают.
    func test_просмотрВоВсплывающемОкне() throws {
        split.setLayout(singlePanel: true, tunnel: .trailing)
        split.viewerPopupFrame = { NSRect(x: 700, y: 100, width: 420, height: 360) }
        settle()
        window.orderFront(nil)
        split.showEmbeddedViewer(viewModel: models[0], useNativeQL: false)
        settle()
        let popup = try XCTUnwrap(split.viewerPopupWindow)
        XCTAssertTrue(popup.isVisible)
        XCTAssertFalse(popup.canBecomeKey, "клавиатура остаётся у списка: стрелки ведут курсор")
        XCTAssertTrue(window.childWindows?.contains(popup) == true, "окошко ездит вместе с панелью")
        XCTAssertEqual(popup.frame, NSRect(x: 700, y: 100, width: 420, height: 360))
        XCTAssertFalse(split.tunnelHostView.isHidden, "туннель не пропадает")
        XCTAssertFalse(split.leftPanelVC.view.isHidden)

        // Щелчок по списку закрывает окошко.
        let list = split.leftPanelVC.view
        let point = list.convert(NSPoint(x: list.bounds.midX, y: list.bounds.midY), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertTrue(split.closesViewerPopup(for: click))
        split.closeEmbeddedViewer()
        settle()
        XCTAssertNil(split.viewerPopupWindow)
        XCTAssertFalse(popup.isVisible)
        XCTAssertTrue(split.rightPanelVC.view.isHidden)
    }

    /// Главное окно с одной панелью — правке некуда встать рядом: она открывается своим окном.
    func test_правкаУОднойПанелиВОкне() {
        XCTAssertTrue(MainWindowController.editorGoesInPanel(setting: true, singlePanel: false))
        XCTAssertFalse(MainWindowController.editorGoesInPanel(setting: true, singlePanel: true))
        XCTAssertFalse(MainWindowController.editorGoesInPanel(setting: false, singlePanel: false))
    }

    /// У выдвижной панели место правки — окошко рядом. F4 слушается настройки «редактор в
    /// панели», и одна панель ему не мешает. А «Править» в самом окошке просмотра правит в
    /// нём же при любой настройке: второе окно поверх окошка человеку ни к чему.
    func test_гдеПравитьУВыдвижнойПанели() {
        func inPlace(setting: Bool, single: Bool = true, fromViewer: Bool) -> Bool {
            MainWindowController.editorGoesInPanel(setting: setting, singlePanel: single,
                                                   popup: true, fromViewerInPopup: fromViewer)
        }
        XCTAssertTrue(inPlace(setting: true, fromViewer: false), "F4, настройка включена — в окошке")
        XCTAssertTrue(inPlace(setting: true, single: false, fromViewer: false))
        XCTAssertFalse(inPlace(setting: false, fromViewer: false), "F4, настройка выключена — своим окном")
        XCTAssertTrue(inPlace(setting: false, fromViewer: true), "«Править» в окошке — в нём же")
        // В главном окне «Править» из просмотра идёт дорогой F4 — по настройке, как и было.
        XCTAssertFalse(MainWindowController.editorGoesInPanel(setting: false, singlePanel: false,
                                                              popup: false, fromViewerInPopup: false))
    }

    private func makeNote() throws -> String {
        let path = folder + "/заметка.rtf"
        let text = NSAttributedString(string: "черновик")
        let data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    /// «Править» в окошке просмотра: правка встаёт в то же окошко и может взять клавиатуру.
    /// Закрыли правку — в том же окошке снова просмотр, клавиатура опять у списка.
    func test_правкаВТомЖеОкошке() throws {
        split.setLayout(singlePanel: true, tunnel: .trailing)
        split.viewerPopupFrame = { NSRect(x: 700, y: 100, width: 420, height: 360) }
        settle()
        window.orderFront(nil)
        split.showEmbeddedViewer(viewModel: models[0], useNativeQL: false)
        settle()
        let popup = try XCTUnwrap(split.viewerPopupWindow)

        split.showEmbeddedRTFEditor(filePath: try makeNote())
        settle()
        XCTAssertTrue(split.isEditorEmbedded)
        XCTAssertFalse(split.isViewerEmbedded, "просмотр уступил место")
        XCTAssertTrue(split.slotPopupWindow === popup, "окошко то же самое")
        XCTAssertTrue(popup.isVisible)
        XCTAssertTrue(popup.canBecomeKey, "правке нужна клавиатура")
        XCTAssertNil(split.viewerPopupWindow, "просмотра в окошке сейчас нет")
        XCTAssertFalse(split.leftPanelVC.view.isHidden, "список на месте")
        XCTAssertTrue(split.rightPanelVC.view.isHidden, "вторая панель не появляется")
        XCTAssertFalse(split.tunnelHostView.isHidden)
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertFalse(split.closesViewerPopup(for: click), "щелчок по списку правку не закрывает")

        split.closeEmbeddedEditor()
        settle()
        XCTAssertFalse(split.isEditorEmbedded)
        XCTAssertTrue(split.isViewerEmbedded, "просмотр вернулся")
        XCTAssertTrue(split.viewerPopupWindow === popup, "в то же окошко")
        XCTAssertTrue(popup.isVisible)
        XCTAssertFalse(popup.canBecomeKey, "клавиатура снова у списка")

        split.closeEmbeddedViewer()
        settle()
        XCTAssertNil(split.slotPopupWindow)
        XCTAssertFalse(popup.isVisible)
    }

    /// F4 без просмотра: правка открывается окошком рядом, а закрылась — окошко уходит.
    func test_правкаОкошкомБезПросмотра() throws {
        split.setLayout(singlePanel: true, tunnel: .trailing)
        split.viewerPopupFrame = { NSRect(x: 700, y: 100, width: 420, height: 360) }
        settle()
        window.orderFront(nil)
        split.showEmbeddedRTFEditor(filePath: try makeNote())
        settle()
        let popup = try XCTUnwrap(split.slotPopupWindow)
        XCTAssertTrue(popup.isVisible)
        XCTAssertTrue(popup.canBecomeKey)
        XCTAssertEqual(popup.frame, NSRect(x: 700, y: 100, width: 420, height: 360))
        XCTAssertTrue(window.childWindows?.contains(popup) == true)
        XCTAssertFalse(split.leftPanelVC.view.isHidden)

        split.closeEmbeddedEditor()
        settle()
        XCTAssertNil(split.slotPopupWindow)
        XCTAssertFalse(popup.isVisible)
        XCTAssertTrue(split.rightPanelVC.view.isHidden)
    }

    /// Панель спрятали — окошко с правкой уходит вместе с ней, но правка не закрывается:
    /// несохранённое ждёт. Панель показали — окошко вернулось.
    func test_окошкоСПравкойПрячетсяИВозвращается() throws {
        split.setLayout(singlePanel: true, tunnel: .trailing)
        split.viewerPopupFrame = { NSRect(x: 700, y: 100, width: 420, height: 360) }
        settle()
        window.orderFront(nil)
        split.showEmbeddedRTFEditor(filePath: try makeNote())
        settle()
        let popup = try XCTUnwrap(split.slotPopupWindow)

        split.setSlotPopupShown(false)
        XCTAssertFalse(popup.isVisible)
        XCTAssertTrue(split.isEditorEmbedded, "правка жива")
        XCTAssertTrue(split.slotPopupWindow === popup)

        split.viewerPopupFrame = { NSRect(x: 650, y: 120, width: 420, height: 360) }
        split.setSlotPopupShown(true)
        XCTAssertTrue(popup.isVisible)
        XCTAssertEqual(popup.frame.origin, NSPoint(x: 650, y: 120), "встаёт туда, где панель теперь")
        XCTAssertTrue(window.childWindows?.contains(popup) == true)
        split.closeEmbeddedEditor()
        settle()
    }

    /// В главном окне всё по-прежнему: правка встаёт на место второй панели.
    func test_вГлавномОкнеПравкаНаМестеВторойПанели() throws {
        split.showEmbeddedRTFEditor(filePath: try makeNote())
        settle()
        XCTAssertTrue(split.isEditorEmbedded)
        XCTAssertNil(split.slotPopupWindow)
        XCTAssertTrue(split.rightPanelVC.view.isHidden, "редактор на месте неактивной панели")
        split.closeEmbeddedEditor()
        settle()
        XCTAssertFalse(split.rightPanelVC.view.isHidden)
    }

    func test_туннельУОднойПанели() {
        let width = split.view.bounds.width
        split.setLayout(singlePanel: true, tunnel: .leading)
        settle()
        let tunnel = split.tunnelHostView.frame, panel = split.leftPanelVC.view.frame
        XCTAssertFalse(split.tunnelHostView.isHidden)
        XCTAssertTrue(split.rightPanelVC.view.isHidden)
        XCTAssertEqual(tunnel.minX, 0, accuracy: 1, "туннель у левого края")
        XCTAssertGreaterThan(tunnel.width, 10)
        XCTAssertEqual(panel.minX, tunnel.maxX, accuracy: 1)
        XCTAssertEqual(panel.maxX, width, accuracy: 1)

        split.setLayout(singlePanel: true, tunnel: .trailing)
        settle()
        let tunnel2 = split.tunnelHostView.frame, panel2 = split.leftPanelVC.view.frame
        XCTAssertEqual(panel2.minX, 0, accuracy: 1)
        XCTAssertEqual(tunnel2.minX, panel2.maxX, accuracy: 1)
        XCTAssertEqual(tunnel2.maxX, width, accuracy: 1, "туннель у правого края")

        split.setLayout(singlePanel: false, tunnel: .hidden)
        settle()
        XCTAssertTrue(split.tunnelHostView.isHidden)
        XCTAssertFalse(split.rightPanelVC.view.isHidden)
        XCTAssertEqual(split.rightPanelVC.view.frame.minX, split.leftPanelVC.view.frame.maxX, accuracy: 1,
                       "без туннеля панели рядом")

        split.setLayout(singlePanel: false, tunnel: .between)
        settle()
        XCTAssertFalse(split.tunnelHostView.isHidden)
        XCTAssertEqual(split.tunnelHostView.frame.minX, split.leftPanelVC.view.frame.maxX, accuracy: 1)
        XCTAssertEqual(split.rightPanelVC.view.frame.minX, split.tunnelHostView.frame.maxX, accuracy: 1)
    }
}

/// Страница настроек выдвижной панели — в обеих темах. Только смотрит: ничего не нажимает
/// и в настройки не пишет.
@MainActor
final class SettingsDrawerLookTests: XCTestCase {

    func test_страницаВОбеихТемах() throws {
        let folder = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] ?? NSTemporaryDirectory()
        for (theme, name) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            let host = NSHostingView(rootView: SettingsDrawerView()
                .frame(width: 560, height: 560)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.appearance = try XCTUnwrap(NSAppearance(named: name))
            host.frame.size = NSSize(width: 560, height: 560)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder + "/выдвижная-настройки-\(theme).png"))
        }
    }
}


/// Окошко рядом с выдвижной панелью — отдельное окно. Щелчок в просмотре отдаёт ему клавиатуру:
/// ⌘C копирует выделенное там, а не файлы списка. Esc, нажатый в окошке, закрывает правку и
/// просмотр так же, как в окне панели.
@MainActor
final class DrawerPopupKeyboardTests: XCTestCase {

    private func popup() -> DrawerPreviewPopup {
        DrawerPreviewPopup(content: NSView(), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    }

    private func click(_ window: NSWindow) {
        guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 20, y: 20),
                                             modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 1) else {
            return XCTFail("нет события")
        }
        window.sendEvent(event)
    }

    func test_просмотрБезЩелчка_клавиатураУСписка() {
        XCTAssertFalse(popup().canBecomeKey, "стрелки по-прежнему водят по списку")
    }

    func test_щелчокВПросмотре_клавиатураЕму() {
        let window = popup()
        click(window)
        XCTAssertTrue(window.canBecomeKey)
    }

    func test_новоеСодержимое_сноваБезКлавиатуры() {
        let window = popup()
        click(window)
        window.setContent(NSView(), takesKeyboard: false)
        XCTAssertFalse(window.canBecomeKey)
    }

    func test_правкаБерётКлавиатуруСразу() {
        let window = popup()
        window.setContent(NSView(), takesKeyboard: true)
        XCTAssertTrue(window.canBecomeKey)
    }

    func test_EscИзОкошка_тожеНаш() {
        let main = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                            styleMask: [.titled], backing: .buffered, defer: true)
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: true)
        let side = popup()
        XCTAssertTrue(MainSplitViewController.escIsOurs(from: main, window: main, popup: side))
        XCTAssertTrue(MainSplitViewController.escIsOurs(from: side, window: main, popup: side))
        XCTAssertFalse(MainSplitViewController.escIsOurs(from: other, window: main, popup: side))
        XCTAssertFalse(MainSplitViewController.escIsOurs(from: side, window: main, popup: nil))
        XCTAssertFalse(MainSplitViewController.escIsOurs(from: nil, window: main, popup: side))
    }
}

/// Жалоба: в настройках выдвижной панели включённые переключатели серые. Система красит их
/// только в ключевом окне, а окно настроек открывалось, не выводя свою программу вперёд, — или
/// панель, прячась под ним, тут же отдавала фокус прежней программе. Теперь фокус держат
/// вместе: кто последний отпустил, тот и возвращает.
final class FocusLedgerTests: XCTestCase {

    func test_настройкиОткрылиИзДругойПрограммы_выходимВперёд_послеЗакрытияВозвращаем() {
        var ledger = FocusLedger()
        XCTAssertTrue(ledger.take(.settings, frontmost: false), "не впереди — выйти вперёд")
        XCTAssertEqual(ledger.release(.settings, frontmost: true, spaceChanged: false, ownerAlive: true),
                       .toOwner)
    }

    func test_панельСпряталасьПодНастройками_фокусОстаётсяДоЗакрытияНастроек() {
        var ledger = FocusLedger()
        XCTAssertTrue(ledger.take(.drawer, frontmost: false))
        XCTAssertFalse(ledger.take(.settings, frontmost: true), "уже впереди — брать нечего")
        XCTAssertEqual(ledger.release(.drawer, frontmost: true, spaceChanged: false, ownerAlive: true),
                       .none, "настройки ещё открыты — фокус не отдаём")
        XCTAssertEqual(ledger.release(.settings, frontmost: true, spaceChanged: false, ownerAlive: true),
                       .toOwner, "закрыли настройки — возвращаем туда, где человек был")
    }

    func test_программаИТакВпереди_ничегоНеБрали_ничегоНеВозвращаем() {
        var ledger = FocusLedger()
        XCTAssertFalse(ledger.take(.settings, frontmost: true))
        XCTAssertEqual(ledger.release(.settings, frontmost: true, spaceChanged: false, ownerAlive: true),
                       .none)
    }

    func test_повторныйЗахват_одинДержатель() {
        // Щелчок в панель, пока она позади, зовёт захват ещё раз — счёт от этого не растёт.
        var ledger = FocusLedger()
        XCTAssertTrue(ledger.take(.drawer, frontmost: false))
        XCTAssertTrue(ledger.take(.drawer, frontmost: false))
        XCTAssertEqual(ledger.release(.drawer, frontmost: true, spaceChanged: false, ownerAlive: true),
                       .toOwner)
    }

    func test_сменилиСтолПриОткрытыхНастройках_назадНеУводим() {
        var ledger = FocusLedger()
        XCTAssertTrue(ledger.take(.drawer, frontmost: false))
        XCTAssertFalse(ledger.take(.settings, frontmost: true))
        XCTAssertEqual(ledger.release(.drawer, frontmost: true, spaceChanged: true, ownerAlive: true), .none)
        XCTAssertEqual(ledger.release(.settings, frontmost: true, spaceChanged: false, ownerAlive: true),
                       .none, "прежняя программа на другом столе — система увела бы туда")
        // Следующий раз — с чистого листа.
        XCTAssertTrue(ledger.take(.settings, frontmost: false))
        XCTAssertEqual(ledger.release(.settings, frontmost: true, spaceChanged: false, ownerAlive: true),
                       .toOwner)
    }

    func test_ушлиВДругуюПрограммуСами_еёНеТрогаем() {
        var ledger = FocusLedger()
        XCTAssertTrue(ledger.take(.settings, frontmost: false))
        XCTAssertEqual(ledger.release(.settings, frontmost: false, spaceChanged: false, ownerAlive: true),
                       .none)
    }
}

/// Щипок и другие жесты трекпада macOS отдаёт только программе, которая впереди. Панель при
/// показе выходит вперёд, а при скрытии возвращает фокус туда, где он был.
final class DrawerFocusTests: XCTestCase {

    /// Окно панели не включает программу (.nonactivatingPanel): став ключевым, оно делает
    /// NSApp.isActive истинным, хотя впереди остаётся другая программа. Поэтому «впереди ли
    /// панель» решает то, кого впереди держит система.
    func test_впередиТаПрограмма_которуюДержитСистема() {
        XCTAssertFalse(DrawerController.isFrontmost(front: 100, own: 200), "впереди другая программа")
        XCTAssertFalse(DrawerController.isFrontmost(front: nil, own: 200))
        XCTAssertTrue(DrawerController.isFrontmost(front: 200, own: 200))
    }

    func test_спрятали_фокусУПанели_возвращаетсяПрежнейПрограмме() {
        XCTAssertEqual(DrawerController.focusReturn(tookFocus: true, frontmost: true,
                                                    spaceChanged: false, ownerAlive: true), .toOwner)
    }

    func test_прежнейПрограммыУжеНет_панельПростоУступает() {
        XCTAssertEqual(DrawerController.focusReturn(tookFocus: true, frontmost: true,
                                                    spaceChanged: false, ownerAlive: false), .stepDown)
    }

    func test_самиУшлиВДругуюПрограмму_еёНеТрогаем() {
        XCTAssertEqual(DrawerController.focusReturn(tookFocus: true, frontmost: false,
                                                    spaceChanged: false, ownerAlive: true), .none)
    }

    func test_сменилиРабочийСтол_назадНеУводим() {
        XCTAssertEqual(DrawerController.focusReturn(tookFocus: true, frontmost: true,
                                                    spaceChanged: true, ownerAlive: true), .none,
                       "прежняя программа может быть на другом столе — система увела бы туда")
    }

    func test_панельФокусНеЗабирала_иНеОтдаёт() {
        XCTAssertEqual(DrawerController.focusReturn(tookFocus: false, frontmost: true,
                                                    spaceChanged: false, ownerAlive: false), .none,
                       "впереди и так было её окно, например настройки, — оно остаётся активным")
    }

    func test_щелчокВПанель_когдаВпередиДругаяПрограмма_выводитЕёВперёд() {
        XCTAssertTrue(DrawerWindow.activatesOnClick(type: .leftMouseDown, frontmost: false))
        XCTAssertTrue(DrawerWindow.activatesOnClick(type: .rightMouseDown, frontmost: false))
        XCTAssertFalse(DrawerWindow.activatesOnClick(type: .leftMouseDown, frontmost: true), "уже впереди")
        XCTAssertFalse(DrawerWindow.activatesOnClick(type: .mouseMoved, frontmost: false), "движение — не щелчок")
    }
}

/// Кнопка «на другую сторону» в заголовке панели: перекидывает к противоположному краю только
/// на этот показ — спрятали, и следующий показ снова у края из настроек.
final class DrawerSideFlipTests: XCTestCase {

    func test_противоположныйКрай() {
        XCTAssertEqual(DrawerEdge.left.opposite, .right)
        XCTAssertEqual(DrawerEdge.right.opposite, .left)
        XCTAssertEqual(DrawerEdge.top.opposite, .bottom)
        XCTAssertEqual(DrawerEdge.bottom.opposite, .top)
    }

    func test_безПерекидки_крайИзНастроек() {
        let flip = DrawerSideFlip()
        for edge in DrawerEdge.allCases { XCTAssertEqual(flip.current(setting: edge), edge) }
    }

    func test_перекинули_другойКрай_второйРаз_обратно() {
        var flip = DrawerSideFlip()
        flip.flip(setting: .left)
        XCTAssertEqual(flip.current(setting: .left), .right)
        flip.flip(setting: .left)
        XCTAssertEqual(flip.current(setting: .left), .left)
        XCTAssertFalse(flip.reset(), "вернулись сами — перекидки уже нет")
    }

    /// Новый показ начинается с края из настроек; ответ — была ли перекидка (тогда туннель
    /// «со стороны середины экрана» надо поставить заново).
    func test_новыйПоказ_сноваКрайИзНастроек() {
        var flip = DrawerSideFlip()
        flip.flip(setting: .top)
        XCTAssertEqual(flip.current(setting: .top), .bottom)
        XCTAssertTrue(flip.reset())
        XCTAssertEqual(flip.current(setting: .top), .top)
        XCTAssertFalse(flip.reset())
    }

    /// Край в настройках поменяли, пока панель перекинута, — перекидка больше не действует.
    func test_крайВНастройкахПоменяли_перекидкаОтменяется() {
        var flip = DrawerSideFlip()
        flip.flip(setting: .left)
        XCTAssertEqual(flip.current(setting: .bottom), .bottom)
    }

    /// Значок кнопки: сбоку — стрелки влево-вправо, сверху и снизу — вверх-вниз.
    func test_значокКнопки() {
        XCTAssertEqual(DrawerEdge.left.flipSymbol, "arrow.left.arrow.right")
        XCTAssertEqual(DrawerEdge.right.flipSymbol, "arrow.left.arrow.right")
        XCTAssertEqual(DrawerEdge.top.flipSymbol, "arrow.up.arrow.down")
        XCTAssertEqual(DrawerEdge.bottom.flipSymbol, "arrow.up.arrow.down")
    }
}

/// Размер панели после растягивания рукой: до закрытия — всегда тот, что растянули; на
/// следующий показ — только если включено «Запоминать размер», иначе снова обычный.
final class DrawerSizesTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suite = "test.drawer.sizes"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var standardSide: CGFloat { DrawerGeometry.standardFraction(for: .left) }

    func test_поУмолчаниюНеЗапоминает() {
        XCTAssertFalse(DrawerSettings.remembersSize(defaults: defaults))
    }

    func test_выключено_растянутыйДоЗакрытия_потомОбычный() {
        var sizes = DrawerSizes()
        sizes.dragged(to: 0.6, edge: .left, defaults: defaults)
        XCTAssertEqual(sizes.fraction(for: .left, defaults: defaults), 0.6, "до закрытия — растянутый")
        sizes.newShowing()
        XCTAssertEqual(sizes.fraction(for: .left, defaults: defaults), standardSide, "новый показ — обычный")
        XCTAssertNil(defaults.object(forKey: DrawerSettings.sizeKey(for: .left)), "ничего не записано")
    }

    func test_включено_растянутыйИНаСледующийПоказ() {
        defaults.set(true, forKey: DrawerSettings.rememberSizeKey)
        var sizes = DrawerSizes()
        sizes.dragged(to: 0.6, edge: .left, defaults: defaults)
        sizes.newShowing()
        XCTAssertEqual(sizes.fraction(for: .left, defaults: defaults), 0.6)
    }

    func test_выключено_прежнийЗапомненныйНеДействует() {
        defaults.set(0.7, forKey: DrawerSettings.sizeKey(for: .left))
        XCTAssertEqual(DrawerSizes().fraction(for: .left, defaults: defaults), standardSide)
        defaults.set(true, forKey: DrawerSettings.rememberSizeKey)
        XCTAssertEqual(DrawerSizes().fraction(for: .left, defaults: defaults), 0.7)
    }

    func test_уКаждогоКраяСвой() {
        var sizes = DrawerSizes()
        sizes.dragged(to: 0.6, edge: .left, defaults: defaults)
        XCTAssertEqual(sizes.fraction(for: .right, defaults: defaults), DrawerGeometry.standardFraction(for: .right))
    }

    func test_растянутыйУпираетсяВПределы() {
        var sizes = DrawerSizes()
        sizes.dragged(to: 2, edge: .left, defaults: defaults)
        XCTAssertEqual(sizes.fraction(for: .left, defaults: defaults), DrawerGeometry.clamped(2))
    }

    func test_забытьРазмеры_убираетЗаписиВсехКраёв() {
        for edge in DrawerEdge.allCases { defaults.set(0.5, forKey: DrawerSettings.sizeKey(for: edge)) }
        DrawerSettings.forgetSizes(defaults: defaults)
        for edge in DrawerEdge.allCases {
            XCTAssertNil(defaults.object(forKey: DrawerSettings.sizeKey(for: edge)), "\(edge)")
        }
    }

    func test_флажокВСбросеРаздела() {
        XCTAssertTrue(SettingsDefaults.keys(for: .drawer, drawer: true).contains(DrawerSettings.rememberSizeKey))
    }
}

/// После обновления Totum перезапускается новой версией, а выдвижная панель — отдельная
/// программа — продолжала бы работать старой. Totum при запуске сверяет её сборку со своей.
@MainActor
final class DrawerStaleBuildTests: XCTestCase {
    func test_тойЖеСборкиНеТрогаем() {
        XCTAssertFalse(DrawerProgram.isStale(recordedBuild: 2722, ownBuild: 2722))
    }

    func test_другойСборкиПерезапускаем() {
        XCTAssertTrue(DrawerProgram.isStale(recordedBuild: 2710, ownBuild: 2722))
        // И старше, и новее: панель должна быть из той же сборки, что Totum.
        XCTAssertTrue(DrawerProgram.isStale(recordedBuild: 2730, ownBuild: 2722))
    }

    /// Панель 1.26 своей сборки не записывает — значит, она точно не новая.
    func test_безЗаписиСчитаемСтарой() {
        XCTAssertTrue(DrawerProgram.isStale(recordedBuild: nil, ownBuild: 2722))
    }

    func test_сборкаПишетсяВОбщиеНастройки() {
        let defaults = UserDefaults(suiteName: "DrawerStaleBuildTests")!
        defaults.removePersistentDomain(forName: "DrawerStaleBuildTests")
        XCTAssertNil(DrawerProgram.recordedBuild(in: defaults))
        DrawerProgram.recordRunningBuild(2722, in: defaults)
        XCTAssertEqual(DrawerProgram.recordedBuild(in: defaults), 2722)
        defaults.removePersistentDomain(forName: "DrawerStaleBuildTests")
    }
}

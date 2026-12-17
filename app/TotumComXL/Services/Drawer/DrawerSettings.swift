import AppKit

/// Край экрана, из-за которого выезжает выдвижная панель.
enum DrawerEdge: String, CaseIterable {
    case left, right, top, bottom

    /// Сбоку панель — во всю высоту, сверху и снизу — во всю ширину.
    var isSide: Bool { self == .left || self == .right }

    var titleKey: String { "drawer.edge.\(rawValue)" }

    /// Край напротив: слева ↔ справа, сверху ↔ снизу.
    var opposite: DrawerEdge {
        switch self {
        case .left: return .right
        case .right: return .left
        case .top: return .bottom
        case .bottom: return .top
        }
    }

    /// Значок кнопки «на другую сторону».
    var flipSymbol: String { isSide ? "arrow.left.arrow.right" : "arrow.up.arrow.down" }
}

/// Кнопка «на другую сторону» в заголовке выдвижной панели: панель перекидывается к
/// противоположному краю только на этот показ. Спрятали — следующий показ снова у края из
/// настроек; поменяли край в настройках — перекидка больше не действует.
struct DrawerSideFlip {
    /// Край на этот показ; nil — край из настроек.
    private var edge: DrawerEdge?
    /// Край из настроек, от которого перекинули.
    private var base: DrawerEdge?

    func current(setting: DrawerEdge) -> DrawerEdge {
        guard let edge, base == setting else { return setting }
        return edge
    }

    /// Нажали кнопку: к противоположному краю — или обратно к краю из настроек.
    mutating func flip(setting: DrawerEdge) {
        let next = current(setting: setting).opposite
        if next == setting {
            edge = nil
            base = nil
        } else {
            edge = next
            base = setting
        }
    }

    /// Новый показ. Ответ — была ли перекидка: тогда туннель «со стороны середины экрана»
    /// надо поставить заново.
    mutating func reset() -> Bool {
        defer { edge = nil; base = nil }
        return edge != nil
    }
}

/// С какой стороны одной панели стоит туннель.
enum DrawerTunnelSide: String, CaseIterable {
    /// Со стороны середины экрана: панель справа — туннель слева от списка, и наоборот.
    case center, left, right

    var titleKey: String { "drawer.tunnelSide.\(rawValue)" }
}

/// Что делает жест трекпада.
enum DrawerGestureAction: String, CaseIterable {
    case none, toggleDrawer, openCommander

    var titleKey: String { "drawer.gesture.action.\(rawValue)" }
}

/// Сочетание, которое выдвигает и прячет панель из любой программы.
///
/// Хранится кодом клавиши, а не буквой: в русской раскладке «T» — это «Е», а системе для
/// глобального сочетания нужна клавиша, а не то, что она печатает.
struct DrawerHotKey: Equatable {
    var keyCode: UInt16
    var modifiers: NSEvent.ModifierFlags

    static let relevant: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// ⌃⌥T: ни macOS, ни частые программы его не держат.
    static let standard = DrawerHotKey(keyCode: 17, modifiers: [.control, .option])

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevant)
    }

    init?(event: NSEvent) {
        self.init(keyCode: event.keyCode, modifiers: event.modifierFlags)
    }

    static func == (a: DrawerHotKey, b: DrawerHotKey) -> Bool {
        a.keyCode == b.keyCode && a.modifiers.rawValue == b.modifiers.rawValue
    }

    /// «17:786432» — код клавиши и модификаторы.
    var storage: String { "\(keyCode):\(modifiers.rawValue)" }

    init?(storage: String) {
        let parts = storage.split(separator: ":")
        guard parts.count == 2, let code = UInt16(parts[0]), let mods = UInt(parts[1]) else { return nil }
        self.init(keyCode: code, modifiers: NSEvent.ModifierFlags(rawValue: mods))
    }

    /// Модификаторы так, как их ждёт `RegisterEventHotKey` (cmdKey, shiftKey, optionKey,
    /// controlKey из Carbon).
    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= 256 }
        if modifiers.contains(.shift) { result |= 512 }
        if modifiers.contains(.option) { result |= 2048 }
        if modifiers.contains(.control) { result |= 4096 }
        return result
    }

    /// Годится ли нажатие: голая буква отняла бы её у всех программ, а Esc, Tab, Return и
    /// Delete нужны везде.
    var isAllowed: Bool {
        let reserved: Set<UInt16> = [36, 48, 51, 53, 76, 117]
        guard !reserved.contains(keyCode) else { return false }
        if Self.functionKeys[keyCode] != nil { return true }
        return modifiers.contains(.command) || modifiers.contains(.control) || modifiers.contains(.option)
    }

    /// «⌃⌥T» — теми же знаками и в том же порядке, что меню.
    var text: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (Self.functionKeys[keyCode] ?? Self.names[keyCode] ?? "#\(keyCode)")
    }

    static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
    ]

    /// Клавиши по их месту на клавиатуре — латиницей, как их пишет меню и в русской раскладке.
    private static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4",
        22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O",
        32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
        43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 49: "Space", 50: "`",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
    ]
}

/// Ключи настроек выдвижной панели.
enum DrawerSettings {
    static let enabledKey = "fcxl.drawer.enabled"
    static let edgeKey = "fcxl.drawer.edge"
    static let hotKeyKey = "fcxl.drawer.hotKey"
    /// Оставаться на месте при смене рабочего стола (а не прятаться).
    static let allSpacesKey = "fcxl.drawer.allSpaces"
    static let twoPanelsKey = "fcxl.drawer.twoPanels"
    /// Уезжать, когда щёлкнули мимо панели — в другой программе или в главном окне.
    static let hideOnOutsideClickKey = "fcxl.drawer.hideOnOutsideClick"
    /// Туннель — полоса с папками и операциями, у выдвижной панели свой.
    static let showTunnelKey = "fcxl.drawer.showTunnel"
    static let tunnelSideKey = "fcxl.drawer.tunnelSide"
    /// Полоса кнопок F внизу. По умолчанию её нет: операции есть в туннеле, клавиши F
    /// работают и так, а место в узкой панели нужнее списку.
    static let fKeyButtonsKey = "fcxl.drawer.fKeyButtons"
    /// Два пальца с корпуса на трекпад, слева направо. По умолчанию жест ничего не делает.
    static let edgeSwipeKey = "fcxl.drawer.gesture.edgeSwipe"
    /// Два пальца справа налево и за левый край — спрятать панель. По умолчанию выключено.
    static let edgeExitHidesKey = "fcxl.drawer.gesture.edgeExitHides"
    /// Предложено ли включить панель — спрашивается один раз.
    static let offeredKey = "fcxl.drawer.offered"
    /// Доля экрана, которую панель занимает у этого края.
    static func sizeKey(for edge: DrawerEdge) -> String { "fcxl.drawer.size.\(edge.rawValue)" }
    /// Запоминать ли размер, растянутый рукой, на следующие показы. По умолчанию нет:
    /// растянутая панель остаётся такой до закрытия, а потом снова выезжает обычной.
    static let rememberSizeKey = "fcxl.drawer.rememberSize"

    /// Флаг общий для Totum и программы выдвижной панели — лежит в настройках Totum.
    static var isEnabled: Bool { SharedDefaults.host.bool(forKey: enabledKey) }

    static var edge: DrawerEdge {
        DrawerEdge(rawValue: UserDefaults.standard.string(forKey: edgeKey) ?? "") ?? .right
    }

    static var hotKey: DrawerHotKey {
        UserDefaults.standard.string(forKey: hotKeyKey).flatMap(DrawerHotKey.init(storage:)) ?? .standard
    }

    static var staysOnAllSpaces: Bool { UserDefaults.standard.bool(forKey: allSpacesKey) }

    static var twoPanels: Bool { UserDefaults.standard.bool(forKey: twoPanelsKey) }

    static var hidesOnOutsideClick: Bool { UserDefaults.standard.bool(forKey: hideOnOutsideClickKey) }

    static func showsFKeyButtons(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: fKeyButtonsKey)
    }

    static func edgeSwipeAction(defaults: UserDefaults = .standard) -> DrawerGestureAction {
        DrawerGestureAction(rawValue: defaults.string(forKey: edgeSwipeKey) ?? "") ?? .none
    }

    static func edgeExitHides(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: edgeExitHidesKey)
    }

    static var showsTunnel: Bool { UserDefaults.standard.object(forKey: showTunnelKey) as? Bool ?? true }

    static var tunnelSide: DrawerTunnelSide {
        DrawerTunnelSide(rawValue: UserDefaults.standard.string(forKey: tunnelSideKey) ?? "") ?? .center
    }

    static func remembersSize(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: rememberSizeKey)
    }

    /// Размер у края на новый показ: запомненный — если запоминать включено, иначе обычный.
    static func fraction(for edge: DrawerEdge, defaults: UserDefaults = .standard) -> CGFloat {
        let stored = remembersSize(defaults: defaults) ? defaults.double(forKey: sizeKey(for: edge)) : 0
        return stored > 0 ? DrawerGeometry.clamped(stored) : DrawerGeometry.standardFraction(for: edge)
    }

    /// Забыть запомненные размеры всех краёв. Трогает только то, что записано: каждое
    /// удаление — это оповещение о перемене настроек, а на него панель зовёт себя снова.
    static func forgetSizes(defaults: UserDefaults = .standard) {
        for edge in DrawerEdge.allCases where defaults.object(forKey: sizeKey(for: edge)) != nil {
            defaults.removeObject(forKey: sizeKey(for: edge))
        }
    }
}

/// Размер панели после растягивания рукой. До закрытия она всегда такая, как растянули;
/// следующий показ — запомненный размер, если запоминать включено, иначе обычный.
struct DrawerSizes {
    private var dragged: [DrawerEdge: CGFloat] = [:]

    func fraction(for edge: DrawerEdge, defaults: UserDefaults = .standard) -> CGFloat {
        dragged[edge] ?? DrawerSettings.fraction(for: edge, defaults: defaults)
    }

    mutating func dragged(to fraction: CGFloat, edge: DrawerEdge, defaults: UserDefaults = .standard) {
        let clamped = DrawerGeometry.clamped(fraction)
        dragged[edge] = clamped
        if DrawerSettings.remembersSize(defaults: defaults) {
            defaults.set(Double(clamped), forKey: DrawerSettings.sizeKey(for: edge))
        }
    }

    /// Новый показ: растянутое на прошлый забыто.
    mutating func newShowing() { dragged.removeAll() }
}

/// Где стоит выдвижная панель. Отдельно от окна — чтобы проверять без экрана.
enum DrawerGeometry {
    /// Меньше одна панель Totum уже не помещается.
    static let minimumSize = NSSize(width: 400, height: 320)

    /// Сбоку — чуть больше трети ширины: одна панель с колонками; сверху и снизу — почти
    /// половина высоты, чтобы список был не в три строки.
    static func standardFraction(for edge: DrawerEdge) -> CGFloat { edge.isSide ? 0.38 : 0.45 }

    static func clamped(_ fraction: CGFloat) -> CGFloat { min(0.95, max(0.15, fraction)) }

    /// Место панели у края `visible` — видимой части экрана, без строки меню и Dock.
    static func shownFrame(edge: DrawerEdge, visible: NSRect, fraction: CGFloat) -> NSRect {
        if edge.isSide {
            let width = min(visible.width, max(minimumSize.width, (visible.width * fraction).rounded()))
            let x = edge == .left ? visible.minX : visible.maxX - width
            return NSRect(x: x, y: visible.minY, width: width, height: visible.height)
        }
        let height = min(visible.height, max(minimumSize.height, (visible.height * fraction).rounded()))
        let y = edge == .bottom ? visible.minY : visible.maxY - height
        return NSRect(x: visible.minX, y: y, width: visible.width, height: height)
    }

    /// Откуда панель выезжает: то же место, сдвинутое к краю. Не дальше 160 точек — за краем
    /// может стоять другой монитор, и панель не должна ехать по нему.
    static func slideFrame(edge: DrawerEdge, from frame: NSRect) -> NSRect {
        let distance = min(160, edge.isSide ? frame.width : frame.height)
        switch edge {
        case .left: return frame.offsetBy(dx: -distance, dy: 0)
        case .right: return frame.offsetBy(dx: distance, dy: 0)
        case .top: return frame.offsetBy(dx: 0, dy: distance)
        case .bottom: return frame.offsetBy(dx: 0, dy: -distance)
        }
    }

    /// Какую долю экрана заняла панель, когда её растянули руками.
    static func fraction(of frame: NSRect, edge: DrawerEdge, visible: NSRect) -> CGFloat {
        let whole = edge.isSide ? visible.width : visible.height
        guard whole > 0 else { return standardFraction(for: edge) }
        return clamped((edge.isSide ? frame.width : frame.height) / whole)
    }
}

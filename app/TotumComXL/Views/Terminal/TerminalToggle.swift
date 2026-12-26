import AppKit

/// Где стоит терминал: нижняя полоса или вкладка левой либо правой панели.
enum TerminalSpot: Equatable {
    case bottom
    case left(UUID)
    case right(UUID)
}

/// Что делают ⌘` и кнопка терминала с видимым терминалом — настройка в разделе «Терминал».
enum TerminalToggleMode: String, CaseIterable {
    /// Убрать с глаз, команды работают дальше.
    case hide
    /// Закрыть и остановить всё, что запущено, — как было раньше.
    case close

    static let defaultsKey = "terminalToggleAction"

    static func current(_ defaults: UserDefaults = .standard) -> TerminalToggleMode {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .hide
    }
}

enum TerminalToggleStep: Equatable {
    case hide(TerminalSpot)
    case close(TerminalSpot)
    case show(TerminalSpot)
    case open
}

/// Решение ⌘`, когда терминалов может быть несколько.
enum TerminalToggle {
    /// `visible` — показанные, первым тот, где клавиатура; `hidden` — спрятанные, первым тот,
    /// что спрятали последним. Видимый прячется или закрывается по настройке; спрятанный
    /// возвращается в обоих режимах — ⌘` не останавливает то, чего не видно.
    static func step(mode: TerminalToggleMode, visible: [TerminalSpot],
                     hidden: [TerminalSpot]) -> TerminalToggleStep {
        if let spot = visible.first { return mode == .hide ? .hide(spot) : .close(spot) }
        if let spot = hidden.first { return .show(spot) }
        return .open
    }

    /// Терминалы, которых касается ⌘` при размещении «в активной панели»: этой панели и нижней
    /// полосы. Терминал в соседней панели живёт своей жизнью — раньше нажатие в активной панели
    /// прятало его вместо того, чтобы открыть терминал здесь. При других размещениях — все.
    static func relevant(_ spots: [TerminalSpot], placement: String,
                         activeSide: MainSplitViewController.PanelSide) -> [TerminalSpot] {
        guard placement == "activePanel" else { return spots }
        return spots.filter { spot in
            switch spot {
            case .bottom: return true
            case .left: return activeSide == .left
            case .right: return activeSide == .right
            }
        }
    }

    /// Спрятанные по порядку: последний спрятанный первым, если он ещё жив.
    static func hiddenOrder(all: [TerminalSpot], lastHidden: TerminalSpot?) -> [TerminalSpot] {
        guard let lastHidden, all.contains(lastHidden) else { return all }
        return [lastHidden] + all.filter { $0 != lastHidden }
    }
}

/// Куда открыть терминал — настройка «Открывать терминал» и меню кнопки, когда там «Спрашивать».
enum TerminalPlacement: String, CaseIterable {
    case bottom, activePanel, leftPanel, rightPanel

    static let defaultsKey = "terminalPlacement"

    var title: String { L("settings.terminalPlacement.\(rawValue)") }

    var symbolName: String {
        switch self {
        case .bottom: return "rectangle.bottomhalf.inset.filled"
        case .activePanel: return "rectangle.inset.filled"
        case .leftPanel: return "rectangle.lefthalf.inset.filled"
        case .rightPanel: return "rectangle.righthalf.inset.filled"
        }
    }

    /// Из чего выбирать: у одной панели (выдвижной) нет левой и правой.
    static func offered(singlePanel: Bool) -> [TerminalPlacement] {
        singlePanel ? [.bottom, .activePanel] : allCases
    }

    /// Панель для этого места; nil — нижняя полоса. Панель одна — терминал всегда в ней: в
    /// спрятанной правой его никто бы не увидел.
    func side(active: MainSplitViewController.PanelSide, singlePanel: Bool) -> MainSplitViewController.PanelSide? {
        switch self {
        case .bottom: return nil
        case .activePanel: return singlePanel ? .left : active
        case .leftPanel: return .left
        case .rightPanel: return singlePanel ? .left : .right
        }
    }

    /// Меню выбора места — одно на кнопку в нижней полосе, кнопку в туннеле и ⌘`.
    @MainActor
    static func menu(singlePanel: Bool, pick: @escaping (TerminalPlacement) -> Void) -> NSMenu {
        let menu = NSMenu()
        for place in offered(singlePanel: singlePanel) {
            menu.addStyledItem(title: place.title, symbolName: place.symbolName) { pick(place) }
        }
        return menu
    }
}

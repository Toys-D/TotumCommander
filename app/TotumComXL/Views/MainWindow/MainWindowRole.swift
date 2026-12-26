import Foundation

/// Какое окно Totum: главное или выдвижная панель. У каждого свои вкладки, папки и вид —
/// иначе два окна писали бы в одни и те же ключи и затирали друг друга.
enum MainWindowRole {
    case main, drawer

    struct Keys: Equatable {
        let leftTabs: String
        let rightTabs: String
        let leftPath: String
        let rightPath: String
        let leftViewMode: String
        let rightViewMode: String
    }

    /// Папки и операции туннеля этого окна.
    @MainActor var tunnelStore: TunnelStore { self == .main ? .shared : .drawer }

    /// «Fn» и «Терминал» внизу туннеля. У главного окна они в нижней полосе, а у выдвижной
    /// панели эта полоса по умолчанию спрятана.
    var tunnelHasBottomButtons: Bool { self == .drawer }

    var keys: Keys {
        switch self {
        case .main:
            // Прежние имена: под ними у людей лежат их вкладки и папки.
            return Keys(leftTabs: "left", rightTabs: "right",
                        leftPath: "leftPanelPath", rightPath: "rightPanelPath",
                        leftViewMode: "leftViewMode", rightViewMode: "rightViewMode")
        case .drawer:
            return Keys(leftTabs: "drawerLeft", rightTabs: "drawerRight",
                        leftPath: "drawerLeftPanelPath", rightPath: "drawerRightPanelPath",
                        leftViewMode: "drawerLeftViewMode", rightViewMode: "drawerRightViewMode")
        }
    }
}

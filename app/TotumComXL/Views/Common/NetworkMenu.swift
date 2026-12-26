import AppKit

/// The network "connect to…" menu, in ONE place.
///
/// It is offered from two buttons — the drive bar's globe (PanelVolumeBar) and the centre
/// divider's "Сеть" button (CenterDividerView) — and those two used to build the item list
/// separately. They drifted apart immediately: a new entry and a changed icon landed in one
/// copy only, so the same menu showed different things depending on where it was opened.
/// Both call sites now build this menu, so adding or renaming an entry is a single edit here.
///
/// An NSMenu shown through `ContextPopupMenuController`, like every menu of the program — not
/// a popover of SwiftUI buttons, which it was: macOS 27 put keyboard focus on the first button
/// of a popover and drew a blue ring around it.
enum NetworkMenu {

    /// Подпись строки облака. Есть аккаунт — просто имя облака; нет — «подключить…». О том,
    /// стоит ли программа поставщика, меню молчит: это решают в окне подключения.
    static func cloudTitle(_ provider: CloudProvider, _ entry: CloudMenuEntry) -> String {
        switch entry {
        case .open, .accounts:  return provider.title
        case .connect:          return "\(provider.title) — \(L("cloud.menu.connect"))"
        case .systemSettings:   return "\(provider.title) — \(L("cloud.menu.systemSettings"))"
        }
    }

    /// - onLocalNetwork: browse computers discovered on the LAN.
    /// - onConnectNetworkDrive: Finder-style "Connect to Server" — mount a share by its address.
    /// - onFTPDisk: the saved-connections manager — servers (FTP/SFTP/WebDAV) AND clouds:
    ///   a new cloud or one more account of it is added there, so the item names both.
    /// - clouds: облака по аккаунтам — см. `CloudPlaces.menu`.
    /// - otherClouds: Mega, Koofr и прочие из «Другого облака…» — см. `CloudPlaces.otherClouds`.
    static func build(onLocalNetwork: (() -> Void)?,
                      onConnectNetworkDrive: (() -> Void)?,
                      onFTPDisk: (() -> Void)?,
                      clouds: [(provider: CloudProvider, entry: CloudMenuEntry)] = [],
                      otherClouds: [OtherCloudEntry] = [],
                      onCloud: ((CloudProvider, CloudMenuAction) -> Void)? = nil,
                      onOtherCloud: ((CloudAccount) -> Void)? = nil) -> NSMenu {
        let menu = NSMenu()
        // "Computers on the network" — deliberately NOT a wifi glyph, which described the
        // transport (a wired machine appears here just the same).
        menu.addStyledItem(title: L("network.localNetwork"), symbolName: "desktopcomputer",
                           id: "network.localNetwork") { onLocalNetwork?() }
        menu.addStyledItem(title: L("network.connectDrive"), symbolName: "externaldrive.badge.plus",
                           id: "network.connectDrive") { onConnectNetworkDrive?() }
        menu.addStyledItem(title: L("network.ftpDisk"), symbolName: "externaldrive.connected.to.line.below",
                           id: "network.ftpDisk") { onFTPDisk?() }
        if !clouds.isEmpty || !otherClouds.isEmpty {
            menu.addItem(.separator())
            for (provider, entry) in clouds {
                let id = "cloud." + provider.title
                switch entry {
                case .accounts(let accounts):
                    // Несколько аккаунтов — стрелка: список и «Добавить ещё аккаунт…» внизу.
                    let parent = NSMenuItem(title: cloudTitle(provider, entry), action: nil, keyEquivalent: "")
                    parent.identifier = NSUserInterfaceItemIdentifier(id)
                    parent.image = NSImage(systemSymbolName: provider.icon, accessibilityDescription: nil)
                    let list = NSMenu()
                    for (n, account) in accounts.enumerated() {
                        list.addStyledItem(title: account.title, symbolName: provider.icon,
                                           id: id + ".account.\(n)") { onCloud?(provider, .open(account)) }
                        if let logo = provider.logo { list.items.last?.image = logo }
                    }
                    list.addItem(.separator())
                    list.addStyledItem(title: L("cloud.account.addAnother"),
                                       symbolName: "person.crop.circle.badge.plus",
                                       id: id + ".add") { onCloud?(provider, .connect) }
                    parent.submenu = list
                    menu.addItem(parent)
                case .open(let account):
                    menu.addStyledItem(title: cloudTitle(provider, entry), symbolName: provider.icon,
                                       id: id) { onCloud?(provider, .open(account)) }
                case .connect:
                    menu.addStyledItem(title: cloudTitle(provider, entry), symbolName: provider.icon,
                                       id: id) { onCloud?(provider, .connect) }
                case .systemSettings:
                    menu.addStyledItem(title: cloudTitle(provider, entry), symbolName: provider.icon,
                                       id: id) { onCloud?(provider, .systemSettings) }
                }
                // Фирменный логотип вместо системного значка — своими цветами, не шаблон.
                if let logo = provider.logo { menu.items.last?.image = logo }
            }
        }
        for (row, cloud) in otherClouds.enumerated() {
            let id = "cloud.other.\(row)"
            if cloud.accounts.count == 1, let account = cloud.accounts.first {
                menu.addStyledItem(title: cloud.title, symbolName: cloud.icon, id: id) { onOtherCloud?(account) }
                continue
            }
            let parent = NSMenuItem(title: cloud.title, action: nil, keyEquivalent: "")
            parent.identifier = NSUserInterfaceItemIdentifier(id)
            parent.image = NSImage(systemSymbolName: cloud.icon, accessibilityDescription: nil)
            let list = NSMenu()
            for (n, account) in cloud.accounts.enumerated() {
                list.addStyledItem(title: account.title, symbolName: cloud.icon,
                                   id: id + ".account.\(n)") { onOtherCloud?(account) }
            }
            parent.submenu = list
            menu.addItem(parent)
        }
        return menu
    }
}

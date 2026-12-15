import Foundation
import Network

/// Кто этот компьютер — по имени, а не по адресу.
///
/// Адрес в домашней сети живёт до первой перемены: Mac перешёл с провода на Wi-Fi — и он уже
/// другой. Программа помнила вход, «гостя» и сеанс под адресом, а то и под тем, что выбирала на
/// ходу (то имя NetBIOS, то адрес), и после перемены забывала всё: вставало окно входа, хотя
/// Finder в ту же минуту заходил молча. Finder помнит компьютер по имени службы Bonjour
/// («MacBook Air — Anna._smb._tcp.local») — так теперь и здесь.
struct NetworkServerIdentity: Equatable, Sendable {
    /// Ключ памяти — вход, гость, известные папки. Не меняется, когда меняется адрес.
    let key: String
    /// Все имена, под которыми вход мог быть запомнен раньше, — ключ первым. Строчными.
    let aliases: [String]
    /// Имена, под которыми можно искать пароль. Адрес — только у компьютера без имени: адрес
    /// по DHCP переходит к другому компьютеру, и пароль, запомненный под ним, ушёл бы чужому.
    let secretAliases: [String]
    /// Как этот компьютер могла записать в связку ключей система: Finder пишет имя службы
    /// Bonjour как есть, с заглавными, а поиск в связке их различает.
    let finderServers: [String]

    init(bonjourName: String?, proto: String, localHostName: String?, netbiosName: String?, address: String?) {
        func present(_ text: String?) -> String? {
            guard let text, !text.isEmpty else { return nil }
            return text
        }
        let service = present(bonjourName).map { $0 + Self.serviceSuffix(proto: proto) }
        let local = present(localHostName.map(Self.trimmedHostName))
        let netbios = present(netbiosName)
        let address = present(address)

        key = (service ?? netbios ?? local ?? address ?? "").lowercased()
        var aliases: [String] = []
        for name in [key, local, netbios, address].compactMap({ $0?.lowercased() })
            where !name.isEmpty && !aliases.contains(name) {
            aliases.append(name)
        }
        self.aliases = aliases
        let lowAddress = address?.lowercased()
        let ownKey = key
        secretAliases = aliases.filter { $0 != lowAddress || $0 == ownKey }
        var finder: [String] = []
        for name in [service, local, netbios, netbios?.lowercased(), address].compactMap({ $0 })
            where !finder.contains(name) {
            finder.append(name)
        }
        finderServers = finder
    }

    /// Сервер, адрес которого человек набрал сам: имя — то, что набрано.
    static func forServer(_ host: String) -> NetworkServerIdentity {
        NetworkServerIdentity(bonjourName: nil, proto: "SMB", localHostName: nil, netbiosName: nil, address: host)
    }

    /// Хвост, который Bonjour и Finder приписывают к имени службы.
    static func serviceSuffix(proto: String) -> String {
        proto.uppercased() == "AFP" ? "._afpovertcp._tcp.local" : "._smb._tcp.local"
    }

    /// «MacBook-Anna.local.» → «MacBook-Anna.local»: Bonjour отвечает с точкой в конце.
    static func trimmedHostName(_ name: String) -> String {
        var name = name
        while name.hasSuffix(".") { name.removeLast() }
        return name
    }

    /// Один ли это компьютер: имя NetBIOS у Mac — его имя .local заглавными, не длиннее
    /// 15 знаков («MacBook-Anna.local» → «MACBOOK-ANNA»). По нему строка обхода узнаёт Mac,
    /// которого Bonjour знает с другого адреса.
    ///
    /// У имени длиннее 15 знаков NetBIOS хранит только начало. Если среди `among` (имена .local
    /// известных компьютеров) с таким началом не один — имя не указывает ни на один из них.
    static func sameMachine(netbios: String, hostName: String, among others: [String] = []) -> Bool {
        let label = netbiosLabel(hostName)
        guard !netbios.isEmpty, !label.isEmpty,
              String(label.uppercased().prefix(15)) == netbios.uppercased() else { return false }
        guard label.count > 15 else { return true }
        var sharing = Set([label.uppercased()])
        for other in others {
            let otherLabel = netbiosLabel(other).uppercased()
            if String(otherLabel.prefix(15)) == netbios.uppercased() { sharing.insert(otherLabel) }
        }
        return sharing.count == 1
    }

    private static func netbiosLabel(_ hostName: String) -> String {
        var label = trimmedHostName(hostName)
        if label.lowercased().hasSuffix(".local") { label = String(label.dropLast(6)) }
        return label
    }
}

extension DiscoveredHost {
    var identity: NetworkServerIdentity {
        NetworkServerIdentity(bonjourName: bonjourName, proto: proto, localHostName: localHostName,
                              netbiosName: netbiosName, address: resolvedIP ?? host)
    }

    /// Имя, по которому к компьютеру можно ходить, как бы ни менялся его адрес: имя .local,
    /// которое назвал Bonjour. У компьютера из обхода такого нет — к нему по NetBIOS или адресу.
    var stableConnectHost: String? {
        guard let localHostName else { return nil }
        let name = NetworkServerIdentity.trimmedHostName(localHostName)
        return name.isEmpty ? nil : name
    }

    /// Имя, под которым сервер знает система и Finder, — у Mac из Bonjour это имя службы: с ним
    /// Finder записал пароль в связку ключей, и с ним сервер числится у системы «знакомым»
    /// (только знакомому система отдаёт пароль, не показывая окна). У компьютера из обхода — нет.
    var systemServer: String? {
        bonjourName.map { $0 + NetworkServerIdentity.serviceSuffix(proto: proto) }
    }

    /// Компьютер переехал на другой адрес.
    mutating func move(to ip: String) {
        host = ip
        resolvedIP = ip
        endpoint = .hostPort(host: NWEndpoint.Host(ip), port: proto == "AFP" ? 548 : 445)
    }

    /// Одно и то же ли знают о компьютере эти две строки — равенство модели смотрит только на имя.
    func sameDetails(as other: DiscoveredHost) -> Bool {
        name == other.name && proto == other.proto && host == other.host && viaScan == other.viaScan
            && resolvedIP == other.resolvedIP && bonjourName == other.bonjourName
            && localHostName == other.localHostName && netbiosName == other.netbiosName
    }
}

/// Список компьютеров в сети: один компьютер — одна строка, как бы и откуда он ни пришёл.
///
/// Компьютер приходит двумя путями. Bonjour называет Mac человеческим именем («MacBook Air —
/// Anna») и его именем .local; обход подсети называет тот же Mac по NetBIOS («MACBOOK-ANNA») и
/// адресу. Раньше они сводились только по адресу — а адрес меняется, и Bonjour, ответивший
/// с прежнего, порождал вторую строку. Теперь и по имени.
enum NetworkHostList {

    static func sorted(_ hosts: [DiscoveredHost]) -> [DiscoveredHost] {
        hosts.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Обход нашёл компьютер `name` на адресе `ip`. `name` равное адресу — значит, имени нет.
    static func addingScanned(_ hosts: [DiscoveredHost], ip: String, name: String)
        -> (hosts: [DiscoveredHost], changed: Bool) {
        var hosts = hosts
        let before = hosts
        let netbios = (name.isEmpty || name == ip) ? nil : name

        func isNamed(_ host: DiscoveredHost, _ netbios: String) -> Bool {
            host.name.caseInsensitiveCompare(netbios) == .orderedSame
                || host.netbiosName?.caseInsensitiveCompare(netbios) == .orderedSame
        }

        // Его уже знает Bonjour — по адресу или по имени .local. Строка Bonjour узнаёт новый
        // адрес и имя NetBIOS; своей строки обход не заводит.
        let bonjourRows = hosts.indices.filter { index in
            let row = hosts[index]
            guard !row.viaScan else { return false }
            if row.resolvedIP == ip { return true }
            guard let netbios else { return false }
            if isNamed(row, netbios) { return true }
            return row.localHostName.map {
                NetworkServerIdentity.sameMachine(netbios: netbios, hostName: $0,
                                                  among: hosts.compactMap(\.localHostName))
            } ?? false
        }
        if !bonjourRows.isEmpty {
            for index in bonjourRows {
                if hosts[index].netbiosName == nil, let netbios { hosts[index].netbiosName = netbios }
                if hosts[index].host != ip { hosts[index].move(to: ip) }
            }
            hosts.removeAll { row in
                row.viaScan && (row.host == ip || (netbios.map { isNamed(row, $0) } ?? false))
            }
            return (hosts, !same(before, hosts))
        }

        // Тот же компьютер из прошлого обхода — на новом адресе: строка переезжает. Раньше она
        // оставалась на старом и не пускала новую — компьютер пропадал до следующего захода.
        if let netbios, let index = hosts.firstIndex(where: { $0.viaScan && isNamed($0, netbios) }) {
            if hosts[index].host != ip { hosts[index].move(to: ip) }
            if hosts[index].netbiosName == nil { hosts[index].netbiosName = netbios }
            hosts.removeAll { $0.viaScan && $0.host == ip && !isNamed($0, netbios) }
            return (sorted(hosts), !same(before, hosts))
        }

        // По этому адресу уже есть строка без имени — теперь имя известно.
        if let index = hosts.firstIndex(where: { $0.viaScan && $0.host == ip }) {
            guard let netbios, hosts[index].name == ip else { return (hosts, false) }
            hosts[index] = scannedRow(ip: ip, name: netbios)
            return (sorted(hosts), true)
        }

        hosts.append(scannedRow(ip: ip, name: name))
        return (sorted(hosts), true)
    }

    /// Bonjour назвал адрес и имя .local службы `bonjourName`.
    static func addingResolved(_ hosts: [DiscoveredHost], bonjourName: String, proto: String,
                               hostName: String?, ip: String) -> (hosts: [DiscoveredHost], changed: Bool) {
        var hosts = hosts
        let before = hosts
        // Строки обхода этого же компьютера уступают место: имя у Bonjour человеческое.
        var netbios: String?
        let knownNames = hosts.compactMap(\.localHostName)
        hosts.removeAll { row in
            guard row.viaScan else { return false }
            let byName = row.netbiosName.flatMap { name in
                hostName.map {
                    NetworkServerIdentity.sameMachine(netbios: name, hostName: $0, among: knownNames)
                }
            } ?? false
            guard row.host == ip || byName else { return false }
            netbios = netbios ?? row.netbiosName
            return true
        }

        if let index = hosts.firstIndex(where: { !$0.viaScan && $0.name == bonjourName && $0.proto == proto }) {
            if hosts[index].host != ip { hosts[index].move(to: ip) }
            if let hostName, hosts[index].localHostName != hostName { hosts[index].localHostName = hostName }
            if hosts[index].netbiosName == nil, let netbios { hosts[index].netbiosName = netbios }
        } else {
            var row = DiscoveredHost(name: bonjourName, host: ip, proto: proto,
                                     endpoint: .hostPort(host: NWEndpoint.Host(ip), port: proto == "AFP" ? 548 : 445))
            row.resolvedIP = ip
            row.bonjourName = bonjourName
            row.localHostName = hostName
            row.netbiosName = netbios
            hosts.append(row)
        }
        hosts = sorted(hosts)
        return (hosts, !same(before, hosts))
    }

    /// Компьютер по имени из пути «Сеть ▸ …». Строка могла сменить имя, пока человек был
    /// внутри («MACBOOK-ANNA» стала «MacBook Air — Anna»), — тогда находится по прежнему.
    static func host(named name: String, in hosts: [DiscoveredHost]) -> DiscoveredHost? {
        if let exact = hosts.first(where: { $0.name == name }) { return exact }
        return hosts.first { row in
            [row.name, row.netbiosName, row.bonjourName].compactMap { $0 }
                .contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    private static func scannedRow(ip: String, name: String) -> DiscoveredHost {
        DiscoveredHost(name: name, host: ip, proto: "SMB",
                       endpoint: .hostPort(host: NWEndpoint.Host(ip), port: 445),
                       viaScan: true, resolvedIP: ip,
                       netbiosName: name == ip ? nil : name)
    }

    private static func same(_ lhs: [DiscoveredHost], _ rhs: [DiscoveredHost]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.sameDetails(as: $1) }
    }
}

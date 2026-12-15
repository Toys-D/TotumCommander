import Foundation
import NetFS
import Network
import os

// MARK: - Discovered Host Model

struct DiscoveredHost: Hashable {
    let name: String
    /// Адрес, на котором компьютер найден последним. Меняется — см. `move(to:)`; помнить
    /// что-либо под ним нельзя, для этого `identity`.
    var host: String
    let proto: String // "SMB" or "AFP"
    var endpoint: NWEndpoint
    /// true = found by the subnet port-445 scan (Windows/NAS); false = Bonjour.
    /// Lets a Bonjour refresh avoid wiping scan-discovered hosts.
    var viaScan: Bool = false
    /// The numeric address, once known. Bonjour gives a ".local" name and the sweep gives an IP:
    /// the SAME machine arrives twice under two different names ("MacBook Air — Anna" and
    /// "MACBOOK-ANNA") — see `NetworkHostList`.
    var resolvedIP: String?
    /// Имя службы Bonjour — у компьютера, который объявил себя сам.
    var bonjourName: String?
    /// Имя .local, которое назвал Bonjour («MacBook-Anna.local.»): по нему компьютер находится
    /// на любом адресе.
    var localHostName: String?
    /// Имя NetBIOS — так компьютер назвался обходу.
    var netbiosName: String?

    var displayName: String { name.isEmpty ? host : name }

    /// URL for macOS native mount (same as Finder uses)
    var serverURL: String {
        let scheme = proto == "AFP" ? "afp" : "smb"
        return "\(scheme)://\(host)"
    }

    static func == (lhs: DiscoveredHost, rhs: DiscoveredHost) -> Bool {
        lhs.name == rhs.name && lhs.proto == rhs.proto
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(proto)
    }
}

/// Обзор локальной сети: компьютеры, их общие папки, подключение папок.
///
/// Как устроено (как у Finder):
/// - Компьютеры — Bonjour и обход подсети; один компьютер — одна строка (`NetworkHostList`).
/// - Компьютер помнится по имени, не по адресу (`NetworkServerIdentity`): адрес меняется.
/// - Папки сервера читает СИСТЕМА (NetAuth), как для Finder: пароль, сохранённый в Finder,
///   программе не прочесть, а системе можно — `NetworkSystemSession`.
/// - Папку подключает тоже система (NetFS) — тем же сохранённым паролем.
/// - Вход, набранный в нашем окне, и гость — через `smbutil view`.
/// - Своё окно входа — только когда система пароля не знает.
@MainActor
final class NetworkBrowserService {
    static let shared = NetworkBrowserService()
    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.fcxl.filecommander",
        category: "NetworkBrowser")
    static let networkRoot = "/NETWORK"

    /// Дата для строк, у которых её нет: компьютер в сети и общая папка не «созданы» ни
    /// когда-либо. Далёкое прошлое, а не «сейчас», — иначе возрастные правила цветов считают
    /// их только что появившимися, а колонка даты показывает время открытия панели.
    static let virtualDate = Date.distantPast

    private var smbBrowser: NWBrowser?
    private var afpBrowser: NWBrowser?
    private(set) var discoveredHosts: [DiscoveredHost] = []
    private(set) var isScanning = false
    private var lanScanInProgress = false
    /// Resolutions in flight, keyed by `serviceKey`. NetService is retained by nobody else, and
    /// an unretained one is deallocated before its delegate ever fires.
    private var resolvers: [String: NetService] = [:]
    private var resolverDelegate: BonjourResolver?
    /// Службы, которые Bonjour объявляет сейчас, — чтобы спросить их адрес снова: после неудачи
    /// и при каждом заходе в «Сеть» (компьютер мог сменить адрес).
    private var advertised: [String: (name: String, type: String, domain: String, proto: String)] = [:]
    /// Сколько раз подряд адрес службы не узнали.
    private var resolveFailures: [String: Int] = [:]

    private static func serviceKey(name: String, proto: String) -> String { "\(proto)|\(name)" }

    /// Hosts the last sweep found, kept between visits so the list is not empty for the seconds
    /// a fresh sweep takes. Same trust-then-verify shape as the folder-size cache: shown at once,
    /// replaced by whatever the running sweep actually finds.
    private static let cacheKey = "fcxl.networkHostsCache"

    /// This machine's own addresses. Finder never lists the Mac you are sitting at, and neither
    /// should we — it answers its own port 445 like any other host.
    private lazy var ownAddresses: Set<String> = Set(LANScanner.localAddresses())

    /// This machine's own network name, e.g. "Office-MBP (2)". Bonjour advertises the Mac's
    /// SMB service under exactly this string, so the self-check has to work on names too — the
    /// address is not known until the .local name has been resolved, which happens later.
    private lazy var ownName: String = Host.current().localizedName ?? ""

    /// Is this discovery us? Two independent signals, because they arrive at different moments:
    /// the name comes with the Bonjour advertisement, the address only after resolving it.
    nonisolated static func isSelf(name: String, address: String?,
                                   ownName: String, ownAddresses: Set<String>) -> Bool {
        if !ownName.isEmpty, name.localizedCaseInsensitiveCompare(ownName) == .orderedSame {
            return true
        }
        if let address, ownAddresses.contains(address) { return true }
        return false
    }

    // MARK: - Scanning

    func startScanning() {
        guard !isScanning else { return }
        isScanning = true

        let smbParams = NWParameters()
        smbParams.includePeerToPeer = true
        smbBrowser = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: smbParams)
        smbBrowser?.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async { self?.handleResults(results, proto: "SMB") }
        }
        smbBrowser?.start(queue: .main)

        let afpParams = NWParameters()
        afpParams.includePeerToPeer = true
        afpBrowser = NWBrowser(for: .bonjour(type: "_afpovertcp._tcp", domain: nil), using: afpParams)
        afpBrowser?.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async { self?.handleResults(results, proto: "AFP") }
        }
        afpBrowser?.start(queue: .main)

        // Bonjour misses Windows PCs (they don't advertise over mDNS) — also
        // run a direct subnet SMB port-445 scan to catch them, like Finder.
        startLANScan()
    }

    func stopScanning() {
        smbBrowser?.cancel(); afpBrowser?.cancel()
        smbBrowser = nil; afpBrowser = nil
        isScanning = false
    }

    /// True while the one-shot subnet sweep is running. Bonjour answers instantly, so it is
    /// this sweep that leaves "Local network" looking empty for the first few seconds.
    var isLANScanning: Bool { lanScanInProgress }

    /// Kick a (re)scan and wait until the subnet sweep is done. Both calls are self-guarded, so
    /// this is safe to call on every visit — a revisit refreshes the list. Returns immediately
    /// when nothing is scanning. Used to drive the per-tab spinner without blocking anything.
    func refreshAndWaitForLANScan() async {
        startScanning()   // idempotent — sets up the Bonjour browsers once
        reresolveAdvertised()
        startLANScan()    // self-guarded — re-sweeps unless a sweep is already running
        while lanScanInProgress {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    /// One-shot subnet SMB scan. Adds Windows/NAS hosts that Bonjour can't see.
    func startLANScan() {
        guard !lanScanInProgress else { return }
        lanScanInProgress = true
        // What THIS sweep answers for. Cached entries not confirmed by it are dropped at the
        // end, so a machine that has left the network stops being listed forever.
        var confirmed = Set<String>()
        // ВНЕ главного потока: обход блокирует вызывающего на всё время опроса, а служба
        // живёт на главном акторе — раньше это и было «программа думает пять секунд».
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scope = LANScanner.scanScope()
            let gateway = LANDiscovery.defaultGateway()
            let found = LANDiscovery.discover(prefixes: scope.prefixes, selfIPs: scope.selfIPs,
                                              gateway: gateway,
                                              directPrefixes: scope.directPrefixes) { host in
                // Каждый найденный — сразу в список, не дожидаясь конца обхода.
                DispatchQueue.main.async { [weak self] in
                    self?.addScannedHost(ip: host.ip, name: host.name)
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                for host in found {
                    confirmed.insert(host.ip)
                    self.addScannedHost(ip: host.ip, name: host.name)
                }
                self.lanScanInProgress = false
                // Панель ждёт этого, чтобы отличить «ещё не спросили» от «спросили и никого»:
                // пустой список до конца обхода — не повод говорить, что сети нет.
                NotificationCenter.default.post(name: .networkBrowserScanDidFinish, object: nil)

                // Не подтверждённые обходом — ещё не мёртвые: живой хост за Wi-Fi иногда
                // не успевает ответить, и раньше один промах вычёркивал компьютер до
                // следующего захода. Сначала второе мнение — неспешная проба каждого
                // поодиночке; чьи папки смонтированы, те живы и без пробы.
                let mounted = NetworkMountInfo.mountedHosts()
                let suspects = self.discoveredHosts.filter {
                    $0.viaScan && !confirmed.contains($0.host)
                        && mounted.isDisjoint(with: $0.identity.aliases)
                }.map(\.host)
                LANScanner.recheck(ips: suspects) { alive in
                    DispatchQueue.main.async {
                        let drop = Self.hostsToDrop(self.discoveredHosts, confirmed: confirmed,
                                                    mounted: mounted, aliveOnRecheck: alive)
                        guard !drop.isEmpty else { return }
                        self.discoveredHosts.removeAll { drop.contains($0.host) }
                        self.saveCache()
                        NotificationCenter.default.post(name: .networkBrowserDidUpdate, object: nil)
                    }
                }
            }
        }
    }

    /// Кого вычеркнуть после развёртки: найденных развёрткой, кого она не подтвердила, кто не
    /// ответил и на повторную пробу и чьи папки не смонтированы. Найденные по Bonjour живут
    /// своей жизнью — их ведёт сам Bonjour.
    nonisolated static func hostsToDrop(_ hosts: [DiscoveredHost], confirmed: Set<String>,
                                        mounted: Set<String>, aliveOnRecheck: Set<String>) -> Set<String> {
        Set(hosts.filter {
            $0.viaScan && !confirmed.contains($0.host) && !aliveOnRecheck.contains($0.host)
                && mounted.isDisjoint(with: $0.identity.aliases)
        }.map(\.host))
    }

    /// Обход нашёл компьютер: в список — одной строкой на компьютер (см. `NetworkHostList`).
    private func addScannedHost(ip: String, name: String) {
        // Never list the machine the user is sitting at — it answers its own port 445, and
        // Finder does not show it either.
        if ownAddresses.contains(ip) { return }
        let result = NetworkHostList.addingScanned(discoveredHosts, ip: ip, name: name)
        // Адрес → имя, под которым компьютер виден в списке: подключённая папка покажет его же.
        if let row = result.hosts.first(where: { $0.host == ip }) {
            NetworkMountInfo.record(host: ip, name: row.name)
        }
        guard result.changed else { return }
        discoveredHosts = result.hosts
        saveCache()
        NotificationCenter.default.post(name: .networkBrowserDidUpdate, object: nil)
    }

    private func handleResults(_ results: Set<NWBrowser.Result>, proto: String) {
        // Names currently advertised. A host is listed ONLY once its address is known — see
        // adoptResolved — so this is what may exist, not what is shown.
        var names = Set<String>()
        for result in results {
            guard case .service(let name, let type, let domain, _) = result.endpoint else { continue }
            // The Mac we are sitting at advertises its own SMB service; Finder does not list it
            // and neither do we. Reaching your own files never needs the network.
            if Self.isSelf(name: name, address: nil,
                           ownName: ownName, ownAddresses: ownAddresses) { continue }
            names.insert(name)
            let key = Self.serviceKey(name: name, proto: proto)
            advertised[key] = (name, type, domain, proto)
            let listed = discoveredHosts.contains { $0.name == name && $0.proto == proto && !$0.viaScan }
            guard !listed, resolvers[key] == nil else { continue }
            startResolving(key: key)
        }
        for (key, service) in advertised where service.proto == proto && !names.contains(service.name) {
            advertised[key] = nil
            resolveFailures[key] = nil
        }
        // A service that stopped advertising goes; one still resolving is left alone.
        let before = discoveredHosts.count
        discoveredHosts.removeAll {
            $0.proto == proto && !$0.viaScan && !names.contains($0.name)
        }
        if discoveredHosts.count != before {
            NotificationCenter.default.post(name: .networkBrowserDidUpdate, object: nil)
        }
    }

    /// Спросить снова адрес каждой объявленной службы — и тех, что уже в списке: компьютер мог
    /// перейти с провода на Wi-Fi, и адрес у него другой.
    private func reresolveAdvertised() {
        for key in advertised.keys where resolvers[key] == nil {
            resolveFailures[key] = nil
            startResolving(key: key)
        }
    }

    /// Ask mDNS for the service's REAL address and .local name.
    ///
    /// What this replaces: the hostname used to be INVENTED from the advertised label — "MacBook
    /// Air — Anna" run through a sanitiser gave "MacBook-Air-Anna.local", while the machine
    /// actually answers to "MacBook-Anna.local". No such host existed, so opening that row failed
    /// with "server not found".
    ///
    /// NetService needs a live run loop. An app has one; that is why this works here and why the
    /// same call in a blocking command-line helper returned nothing at all.
    private func startResolving(key: String) {
        guard let service = advertised[key] else { return }
        if resolverDelegate == nil {
            resolverDelegate = BonjourResolver { [weak self] key, hostName, ip in
                self?.adoptResolved(key: key, hostName: hostName, ip: ip)
            }
        }
        let resolver = NetService(domain: service.domain, type: service.type, name: service.name)
        resolver.delegate = resolverDelegate
        resolverDelegate?.keys[ObjectIdentifier(resolver)] = key
        resolvers[key] = resolver
        resolver.schedule(in: .main, forMode: .common)
        resolver.resolve(withTimeout: 5)
        Self.log.info("resolve start: \(service.name, privacy: .public)")
    }

    /// A resolution came back. `ip` nil means it failed — the row is then NOT listed yet: a row
    /// that cannot be opened is worse than no row. Но и не забыт: раньше одна неудача (Mac как
    /// раз переходил на Wi-Fi) оставляла компьютер без строки до перезапуска программы — теперь
    /// адрес спрашивается снова, через 2, 4 и 6 секунд, и при каждом заходе в «Сеть».
    private func adoptResolved(key: String, hostName: String?, ip: String?) {
        resolvers[key] = nil
        guard let service = advertised[key] else { return }
        guard let ip else {
            let failures = (resolveFailures[key] ?? 0) + 1
            resolveFailures[key] = failures
            Self.log.error("resolve failed (\(failures, privacy: .public)): \(service.name, privacy: .public)")
            guard failures < 4 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2 * failures)) { [weak self] in
                guard let self, self.advertised[key] != nil, self.resolvers[key] == nil else { return }
                self.startResolving(key: key)
            }
            return
        }
        resolveFailures[key] = nil
        Self.log.info("resolve ok: \(service.name, privacy: .public) -> \(ip, privacy: .public)")
        guard !ownAddresses.contains(ip) else { return }

        NetworkMountInfo.record(host: ip, name: service.name)
        if let hostName { NetworkMountInfo.record(host: NetworkServerIdentity.trimmedHostName(hostName), name: service.name) }
        let result = NetworkHostList.addingResolved(discoveredHosts, bonjourName: service.name,
                                                    proto: service.proto, hostName: hostName, ip: ip)
        guard result.changed else { return }
        discoveredHosts = result.hosts
        saveCache()
        NotificationCenter.default.post(name: .networkBrowserDidUpdate, object: nil)
    }

    // MARK: - List Computers

    /// Remembered hosts (name + address), so the next visit is not an empty list for the
    /// seconds a sweep takes. Only sweep-found hosts are cached: Bonjour answers instantly by
    /// itself, and a stale ".local" name would just be noise.
    private func saveCache() {
        let payload = discoveredHosts.filter { $0.viaScan }.map { ["name": $0.name, "ip": $0.host] }
        UserDefaults.standard.set(payload, forKey: Self.cacheKey)
    }

    private func loadCache() {
        guard discoveredHosts.isEmpty,
              let stored = UserDefaults.standard.array(forKey: Self.cacheKey) as? [[String: String]]
        else { return }
        for entry in stored {
            guard let name = entry["name"], let ip = entry["ip"], !ownAddresses.contains(ip)
            else { continue }
            NetworkMountInfo.record(host: ip, name: name)
            discoveredHosts.append(DiscoveredHost(
                name: name, host: ip, proto: "SMB",
                endpoint: .hostPort(host: NWEndpoint.Host(ip), port: 445),
                viaScan: true, resolvedIP: ip, netbiosName: name == ip ? nil : name))
        }
        discoveredHosts = NetworkHostList.sorted(discoveredHosts)
    }

    func listComputers() -> [FileItem] {
        loadCache()
        if !isScanning { startScanning() }
        return discoveredHosts.map { host in
            FileItem(
                path: "\(Self.networkRoot)/\(host.name)",
                name: host.name,
                fileExtension: "", size: 0, isDirectory: true,
                isHidden: false, isSymlink: false, symlinkTarget: nil,
                hardlinkCount: 1, permissions: "",
                // НЕ Date(): у компьютера и у общей папки нет своей даты, а «сейчас» делало
                // их вечно свежими — правило «новые файлы» красило всю сеть в свой цвет.
                dateModified: Self.virtualDate, dateCreated: nil, dateAdded: nil,
                owner: host.proto
            )
        }
    }

    // MARK: - The name to connect by

    /// Имя, по которому к компьютеру идут подключения и запросы общих папок, — вместо адреса.
    ///
    /// Finder ходит к Windows по имени, и сервер отвечает ему за полсекунды; та же просьба
    /// по адресу у того же сервера занимает три с лишним (замерено `smbutil view`). Имя
    /// годится только то, которое NetBIOS сам возвращает на этот же адрес: выдуманное —
    /// от Bonjour или обратного DNS без домена — не разрешится, и подключение ждало бы
    /// впустую. Ответ запоминается на сеанс: NetBIOS спрашивают один раз.
    ///
    /// Ключ — адрес вместе с именем: адрес по DHCP переходит к другому компьютеру, и по
    /// одному адресу ответ вёл бы к прежнему — под его именем.
    private var connectHosts: [String: String] = [:]

    nonisolated static func connectCacheKey(address: String, netbiosName: String?) -> String {
        address + "\u{0}" + (netbiosName ?? "")
    }

    func connectHost(for host: DiscoveredHost) async -> String {
        // Mac из Bonjour — по имени .local: адрес сменится (провод, Wi-Fi), имя — нет.
        if let stable = host.stableConnectHost { return stable }
        let address = host.host
        let key = Self.connectCacheKey(address: address, netbiosName: host.netbiosName)
        if let known = connectHosts[key] { return known }
        guard Self.looksLikeIPv4(address), let name = host.netbiosName, !name.isEmpty, name != address
        else { return address }
        let resolved = await Task.detached(priority: .userInitiated) { Self.netBIOSAddress(of: name) }.value
        let chosen = resolved == address ? name : address
        connectHosts[key] = chosen
        if chosen != address { Self.log.notice("К \(address, privacy: .public) — по имени \(name, privacy: .public)") }
        return chosen
    }

    nonisolated static func looksLikeIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) }
    }

    /// `smbutil lookup NAME` → адрес, который NetBIOS даёт этому имени; nil, если никто
    /// не отозвался. Полторы секунды — тот же предел, что у обратного вопроса «как зовут».
    nonisolated static func netBIOSAddress(of name: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/smbutil")
        proc.arguments = ["lookup", name]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do { try proc.run() } catch { return nil }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 1.5)
        timer.setEventHandler { [weak proc] in if proc?.isRunning == true { proc?.terminate() } }
        timer.resume()
        let output = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        proc.waitUntilExit()
        timer.cancel()
        guard proc.terminationStatus == 0 else { return nil }
        return parseNetBIOSLookup(output)
    }

    /// "IP address of server_fs: 192.168.77.169" → "192.168.77.169".
    nonisolated static func parseNetBIOSLookup(_ output: String) -> String? {
        for line in output.components(separatedBy: "\n") {
            guard let colon = line.range(of: ":", options: .backwards),
                  line.lowercased().hasPrefix("ip address of") else { continue }
            let address = line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
            if looksLikeIPv4(address) { return address }
        }
        return nil
    }

    // MARK: - List Shares

    /// Папки компьютера.
    ///
    /// Молча, как Finder: вход, который программа уже знает (набранный за эту работу, сохранённый
    /// ею), потом система (паролем, сохранённым в Finder), потом гость. Сервер ответил, но папок не показал — папки, которые
    /// он показывал раньше, без окна (подключит их система тем входом, что сохранён в Finder).
    /// Окно входа — только когда показать нечего. Всё это помнится под постоянным именем
    /// компьютера, не под адресом (см. `NetworkServerIdentity`).
    func listShares(computerName: String) async -> SharesResult {
        guard let host = NetworkHostList.host(named: computerName, in: discoveredHosts) else {
            return SharesResult(shares: [], cancelled: false)
        }
        let identity = host.identity
        let started = Date()

        // Уснувший или ушедший компьютер Bonjour ещё какое-то время показывает, а каждая попытка
        // к нему ждёт до конца (утилита — 5 с, вход системой — 8 с, и всё это дважды: по имени и
        // по адресу). Полторы секунды на стук в дверь общих папок — и сразу ответ.
        guard await Self.answers(host.host) else {
            MountTrace.log("Папки \(host.name) (\(host.host)): не отвечает", since: started)
            return SharesResult(shares: [], cancelled: false)
        }

        let guestFirst = NetworkLoginMemory.isGuest(identity)
        let sessionLogin = guestFirst ? nil : NetworkLoginMemory.sessionLogin(identity)
        let saved = guestFirst ? nil : await Task.detached(priority: .userInitiated) {
            NetworkLoginMemory.savedLogin(identity, scheme: "smb")
        }.value
        let attempts = Self.listingAttempts(guestFirst: guestFirst, sessionLogin: sessionLogin, saved: saved)

        var listing = SmbListing(shares: [], failure: nil)
        var how = ""
        let byName = await connectHost(for: host)
        var hostname = byName
        // По имени не дозвались (mDNS на Wi-Fi бывает нем) — тем же порядком по адресу.
        for target in byName == host.host ? [byName] : [byName, host.host] {
            if target != byName {
                MountTrace.log("Папки \(byName): не отвечает, снова по адресу \(target)")
            }
            hostname = target
            var guestAnswered = false
            for attempt in attempts {
                if attempt == .guest && guestAnswered { continue }
                if attempt == .system {
                    // Папки читает система — как для Finder: паролем из связки ключей, без окна.
                    let server = Self.systemHost(for: host, target: target, byName: byName)
                    guard let url = Self.serverURL(scheme: "smb", host: server) else { continue }
                    let asked = Date()
                    let outcome = await NetworkSystemSession.list(url: url)
                    MountTrace.log("Система \(host.name) (\(server)): \(outcome.traceText)", since: asked)
                    guard let step = Self.systemStep(outcome) else { continue }
                    listing = step.listing
                    guestAnswered = step.guestAnswered
                    how = step.guestAnswered ? "система, гость" : attempt.traceName
                    if Self.stopsTrying(after: listing) { break }
                    continue
                }
                listing = await Task.detached(priority: .userInitiated) {
                    Self.runSmbutil(host: target, attempt: attempt)
                }.value
                how = attempt.traceName
                if case .login(let account, let password) = attempt {
                    if !listing.shares.isEmpty {
                        // Тем же входом подключится и папка — второй раз пароль не нужен.
                        NetworkLoginMemory.rememberSession(identity, account: account, password: password)
                    } else if listing.failure == .authentication,
                              sessionLogin == NetworkSessionLogin.Login(account: account, password: password) {
                        NetworkLoginMemory.forgetSession(identity)
                    }
                }
                if Self.stopsTrying(after: listing) { break }
            }
            if listing.failure != .other { break }
        }

        // A login window when the server answered but showed nothing: turned the guest down, or
        // let the guest in and showed it no folders (a Mac does exactly that). A server that is
        // silent or gone is not worth one.
        var cancelled = false
        var fromMemory = false
        let shareCache = NetworkShareCache()
        if Self.asksForLogin(afterGuest: listing) {
            if guestFirst { NetworkLoginMemory.forgetGuest(identity) }
            if let remembered = Self.rememberedShares(after: listing, cached: shareCache.shares(for: identity)) {
                listing.shares = remembered
                fromMemory = true
                how = "запомненные"
            } else {
                let answered = await Self.listSharesWithOwnAuth(host: hostname, identity: identity,
                                                                displayName: host.name)
                listing.shares = answered.shares
                cancelled = answered.cancelled
                how = "окно входа"
            }
        }
        let shares = listing.shares
        if !fromMemory { shareCache.store(shares, for: identity) }
        MountTrace.log("Папки \(host.name) (\(hostname)): \(shares.count) (\(cancelled ? "отмена" : how))", since: started)

        let items = shares.map { name in
            FileItem(
                path: "\(Self.networkRoot)/\(computerName)/\(name)",
                name: name,
                fileExtension: "", size: 0, isDirectory: true,
                isHidden: false, isSymlink: false, symlinkTarget: nil,
                hardlinkCount: 1, permissions: "",
                // НЕ Date(): у компьютера и у общей папки нет своей даты, а «сейчас» делало
                // их вечно свежими — правило «новые файлы» красило всю сеть в свой цвет.
                dateModified: Self.virtualDate, dateCreated: nil, dateAdded: nil,
                owner: host.proto
            )
        }
        return SharesResult(shares: items, cancelled: cancelled)
    }

    /// Папки компьютера и то, отказался ли человек входить. «Отмена» — не «папок нет»:
    /// панель по ней возвращается к списку компьютеров, а не остаётся в пустой папке.
    struct SharesResult {
        var shares: [FileItem]
        var cancelled: Bool
    }

    /// Открыта ли у компьютера дверь общих папок (445 или 139). Не адрес — не проверяем.
    nonisolated static func answers(_ address: String) async -> Bool {
        guard looksLikeIPv4(address) else { return true }
        return await Task.detached(priority: .userInitiated) {
            !LANDiscovery.openPorts([(ip: address, port: 445), (ip: address, port: 139)], timeout: 1.5).open.isEmpty
        }.value
    }

    /// Сервер ответил, но без входа папок не показал — показать те, что он показывал раньше.
    /// Сервер молчит — нет: его нет, и запомненные папки были бы неправдой.
    nonisolated static func rememberedShares(after listing: SmbListing, cached: [String]?) -> [String]? {
        guard asksForLogin(afterGuest: listing), let cached, !cached.isEmpty else { return nil }
        return cached
    }

    /// Up to three logins typed in our window, each tried at once; the one that works is saved
    /// when asked. Cancel ends it — no second sheet, no spinner, no loop.
    static func listSharesWithOwnAuth(host: String, identity: NetworkServerIdentity? = nil,
                                      displayName: String? = nil) async -> (shares: [String], cancelled: Bool) {
        let identity = identity ?? .forServer(host)
        var suggested = NetworkLoginMemory.knownAccount(identity, scheme: "smb") ?? NetworkAuthDialog.defaultAccount
        var rejection = NetworkAuthDialog.Rejection.none
        for _ in 0..<3 {
            guard let answer = NetworkAuthDialog.ask(server: displayName ?? host, share: nil,
                                                     suggestedAccount: suggested,
                                                     rejection: rejection)
            else { return ([], true) }
            let listing = await Task.detached(priority: .userInitiated) {
                answer.asGuest
                    ? runSmbutil(host: host, asGuest: true)
                    : runSmbutil(host: host, account: answer.account, password: answer.password)
            }.value
            switch authStep(after: listing, asGuest: answer.asGuest) {
            case .done(let shares):
                if !shares.isEmpty {
                    if answer.asGuest {
                        NetworkLoginMemory.rememberGuest(identity)
                    } else {
                        NetworkLoginMemory.rememberSession(identity, account: answer.account, password: answer.password)
                        if answer.remember {
                            NetworkLoginMemory.save(identity, scheme: "smb",
                                                    account: answer.account, password: answer.password)
                        }
                    }
                }
                return (shares, false)
            case .askAgain(let reason):
                suggested = answer.asGuest ? suggested : answer.account
                rejection = reason
            }
        }
        return ([], false)
    }

    /// Чем пробовать прочитать папки компьютера, по порядку.
    enum SmbAttempt: Equatable {
        /// Имя и пароль — утилите прямо в адресе: в связку ключей она сама не ходит.
        case login(account: String, password: String)
        /// Папки читает система (`NetworkSystemSession`) — паролем из связки ключей, как Finder.
        case system
        case guest

        /// Для журнала — без секретов.
        var traceName: String {
            switch self {
            case .login: return "вход"
            case .system: return "система"
            case .guest: return "гость"
            }
        }
    }

    /// Порядок попыток — молча, как Finder берёт сохранённый вход: набранный за эту работу
    /// программы, сохранённый ею в связке ключей, система (пароль Finder), гость. Где входили
    /// гостем — сразу гость. Окно входа — после всех, и только если сервер отозвался.
    nonisolated static func listingAttempts(guestFirst: Bool, sessionLogin: NetworkSessionLogin.Login?,
                                            saved: NetworkCredentialStore.Credentials?) -> [SmbAttempt] {
        guard !guestFirst else { return [.guest] }
        var attempts: [SmbAttempt] = []
        if let sessionLogin {
            attempts.append(.login(account: sessionLogin.account, password: sessionLogin.password))
        }
        if let saved {
            let login = SmbAttempt.login(account: saved.account, password: saved.password)
            if !attempts.contains(login) { attempts.append(login) }
        }
        return attempts + [.system, .guest]
    }

    /// Дальше не пробовать: папки уже есть — или сервер не ответил (гостю он не ответит так же,
    /// а каждая попытка — до пяти секунд).
    nonisolated static func stopsTrying(after listing: SmbListing) -> Bool {
        !listing.shares.isEmpty || listing.failure == .other
    }

    /// После гостя: просить ли имя и пароль. Да — если сервер отозвался, но папок не показал:
    /// отказал гостю или пустил и ничего не дал (так отвечает Mac: гостю — один служебный IPC$).
    /// Нет — если папки есть или сервер молчит.
    nonisolated static func asksForLogin(afterGuest listing: SmbListing) -> Bool {
        listing.shares.isEmpty && listing.failure != .other
    }

    /// Ответ системы среди попыток. Папки — ответ. Вошла гостем — гостю уже ответили, утилитой
    /// его не повторять. Не смогла (или вызова нет) — шаг пропускается, дальше гость, как было.
    nonisolated static func systemStep(_ outcome: NetworkSystemSession.Outcome)
        -> (listing: SmbListing, guestAnswered: Bool)? {
        guard case .listed(let listed) = outcome else { return nil }
        return (SmbListing(shares: listed.shares, failure: nil), listed.asGuest)
    }

    /// Под каким именем спрашивать систему. Mac из Bonjour — под именем службы: под ним Finder
    /// записал пароль, и под ним сервер системе «знаком» (знакомому она отдаёт пароль без окна;
    /// по имени .local или адресу входит гостем). Когда по имени не дозвались — по адресу.
    nonisolated static func systemHost(for host: DiscoveredHost, target: String, byName: String) -> String {
        guard target == byName, host.proto != "AFP", let server = host.systemServer else { return target }
        return server
    }

    enum AuthStep: Equatable {
        case done([String])
        case askAgain(NetworkAuthDialog.Rejection)
    }

    /// Что делать после ответа, данного в нашем окне входа. Гость, который ничего не увидел, —
    /// не конец: окно спросит имя и пароль. Вошедший под именем без папок — так и есть.
    nonisolated static func authStep(after listing: SmbListing, asGuest: Bool) -> AuthStep {
        if !listing.shares.isEmpty || listing.failure == .other { return .done(listing.shares) }
        if asGuest { return .askAgain(.guest) }
        return listing.failure == .authentication ? .askAgain(.credentials) : .done([])
    }

    // MARK: - Mount Share (NetFS)

    /// Mount a specific share via NetFS — молча, как Finder (см. `mountAttempts`), окно входа —
    /// только если сервер отказал всему, что известно.
    func mountShare(computerName: String, shareName: String) async -> String? {
        guard let host = NetworkHostList.host(named: computerName, in: discoveredHosts) else { return nil }
        let scheme = host.proto == "AFP" ? "afp" : "smb"
        let identity = host.identity
        let hostname = await connectHost(for: host)

        guard let shareURL = Self.shareURL(scheme: scheme, host: hostname, share: shareName) else {
            NSLog("[NetworkBrowser] Invalid URL for %@/%@", hostname, shareName)
            return nil
        }
        // Пароль, сохранённый в Finder, система находит по тому имени, под которым Finder его
        // записал, — по имени службы Bonjour. Попытка «из связки ключей» идёт по нему.
        let keychainURL = host.systemServer.flatMap { Self.shareURL(scheme: scheme, host: $0, share: shareName) }

        NSLog("[NetworkBrowser] Mounting %@", shareURL.absoluteString)

        var result = await Self.mountWithOwnAuth(url: shareURL, shareName: shareName, identity: identity,
                                                 keychainURL: keychainURL, displayName: host.name)
        // The name did not get through (not a login problem — the server was not found by it):
        // once more by the address.
        if result.path == nil, result.status != 0, !Self.isAuthFailure(result.status),
           result.status != Int32(ECANCELED), hostname != host.host,
           let byAddress = Self.shareURL(scheme: scheme, host: host.host, share: shareName) {
            if host.stableConnectHost == nil {
                connectHosts[Self.connectCacheKey(address: host.host, netbiosName: host.netbiosName)] = host.host
            }
            MountTrace.log("Подключение \(hostname): не вышло (\(result.status)), снова по адресу \(host.host)")
            result = await Self.mountWithOwnAuth(url: byAddress, shareName: shareName, identity: identity,
                                                 keychainURL: nil, displayName: host.name)
        }
        if let mp = result.path {
            NSLog("[NetworkBrowser] Mounted at %@", mp)
            return mp
        }
        // NetFS can report success without naming the mount point: look it up in the mount
        // table by server and share. "/Volumes/<share>" was a guess — a local disk or another
        // server's share of the same name sits there just as well.
        if result.status == 0,
           let mp = Self.mountPoint(of: shareName, hosts: [hostname, host.host]) {
            return mp
        }
        NSLog("[NetworkBrowser] Mount failed: %d", result.status)
        return nil
    }

    /// Где подключена папка `share` одного из `hosts` (имя, адрес) — по таблице подключений.
    nonisolated static func mountPoint(of share: String, hosts: [String],
                                       among entries: [MountTable.Entry] = MountTable.entries()) -> String? {
        for host in hosts {
            if let path = MountTable.existingMount(host: host, share: share, among: entries) { return path }
        }
        return nil
    }

    /// Адрес папки на сервере. Имя службы Bonjour — с пробелами, тире и неразрывным пробелом:
    /// оно кодируется, а не ломает адрес (так подключает и Finder).
    /// Адрес самого сервера, без папки.
    nonisolated static func serverURL(scheme: String, host: String) -> URL? {
        guard let encodedHost = host.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) else { return nil }
        return URL(string: "\(scheme)://\(encodedHost)")
    }

    /// URLComponents такое имя не принимает вовсе, поэтому адрес собирается строкой.
    nonisolated static func shareURL(scheme: String, host: String, share: String) -> URL? {
        guard let encodedHost = host.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed),
              let encodedShare = share.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else { return nil }
        return URL(string: "\(scheme)://\(encodedHost)/\(encodedShare)")
    }

    // MARK: - Logging in through our own window

    /// Statuses that mean "the server wants a different login", as opposed to "there is no such
    /// server". Only these are worth putting a login dialog up for.
    nonisolated static func isAuthFailure(_ status: Int32) -> Bool {
        switch status {
        case Int32(EACCES), Int32(EPERM), Int32(EAUTH):     return true
        case ENETFSPWDNEEDSCHANGE, ENETFSPWDPOLICY,
             ENETFSACCOUNTRESTRICTED, ENETFSNOAUTHMECHSUPP: return true
        default:                                            return false
        }
    }

    /// One NetFS attempt with the system's own auth window suppressed.
    ///
    /// `kNAUIOptionNoUI` is what keeps macOS from putting up its own sheet — that sheet belongs to
    /// another process and cannot be restyled, so the only way to not see it is to never need it.
    /// A nil account means "use whatever the Keychain already holds", which silently reuses a
    /// share the user saved through Finder.
    nonisolated static func mountAttempt(url: URL,
                                         account: String?,
                                         password: String?,
                                         asGuest: Bool) -> (path: String?, status: Int32) {
        let openOptions = NSMutableDictionary()
        openOptions[kNAUIOptionKey] = kNAUIOptionNoUI
        if asGuest { openOptions[kNetFSUseGuestKey] = true }

        var mountPoints: Unmanaged<CFArray>?
        let started = Date()
        let who = asGuest ? "гость" : (account == nil ? "из связки ключей" : "с логином")
        MountTrace.log("Подключение \(url.host ?? "")\(url.path) (\(who)): NetFS запущен")
        let status = NetFSMountURLSync(url as CFURL, nil,
                                       account as CFString?, password as CFString?,
                                       openOptions as CFMutableDictionary, nil, &mountPoints)
        MountTrace.log("Подключение \(url.host ?? "")\(url.path): NetFS ответил \(status)", since: started)
        // «Уже есть»: папка подключена раньше, а точки система при этом не называет. Раньше это
        // шло как отказ — щелчок по подключённой папке не делал ничего, сколько ни нажимай.
        if status == EEXIST, let host = url.host,
           let share = url.pathComponents.first(where: { $0 != "/" }),
           let existing = MountTable.existingMount(host: host, share: share) {
            MountTrace.log("Подключение \(host)\(url.path): уже подключена, том \(existing)", since: started)
            return (existing, 0)
        }
        guard status == 0 else { return (nil, status) }
        if let pts = mountPoints?.takeRetainedValue() as? [String], let mp = pts.first {
            waitUntilReadable(mp)
            MountTrace.log("Подключение \(url.host ?? "")\(url.path): том \(mp) читается", since: started)
            return (mp, 0)
        }
        return (nil, 0)
    }

    /// Mount, asking for the login in OUR window when one is needed.
    ///
    /// First a silent try with whatever the Keychain holds — that covers everything already saved,
    /// here or in Finder. Only if the server turns that down does the dialog appear, and what the
    /// user types goes straight into the next attempt. A login that works is saved (if asked for);
    /// a saved login that the server rejects is deleted, so a stale password cannot go on failing
    /// silently every time the share is opened.
    static func mountWithOwnAuth(url: URL, shareName: String?, identity: NetworkServerIdentity? = nil,
                                 keychainURL: URL? = nil, displayName: String? = nil) async -> (path: String?, status: Int32) {
        let server = url.host ?? ""
        let scheme = url.scheme ?? "smb"
        let identity = identity ?? .forServer(server)

        // Гостем сразу, если сюда входили гостем: иначе первая попытка (по связке ключей)
        // уходит впустую, а человек каждый раз снова нажимает «Гость». Вход, набранный в нашем
        // окне ради списка папок, — им же и подключать: иначе пароль спрашивался второй раз.
        let guestFirst = NetworkLoginMemory.isGuest(identity)
        let sessionLogin = guestFirst ? nil : NetworkLoginMemory.sessionLogin(identity)
        let saved = guestFirst ? nil : await Task.detached(priority: .userInitiated) {
            NetworkLoginMemory.savedLogin(identity, scheme: scheme)
        }.value

        var result: (path: String?, status: Int32) = (nil, Int32(EAUTH))
        for attempt in mountAttempts(guestFirst: guestFirst, sessionLogin: sessionLogin, saved: saved) {
            switch attempt {
            case .guest:
                result = await Task.detached(priority: .userInitiated) {
                    mountAttempt(url: url, account: nil, password: nil, asGuest: true)
                }.value
            case .login(let account, let password):
                result = await Task.detached(priority: .userInitiated) {
                    mountAttempt(url: url, account: account, password: password, asGuest: false)
                }.value
            case .keychain:
                // Сначала по имени, под которым пароль записал Finder; не нашлось такого
                // сервера — по обычному адресу.
                if let keychainURL {
                    result = await Task.detached(priority: .userInitiated) {
                        mountAttempt(url: keychainURL, account: nil, password: nil, asGuest: false)
                    }.value
                }
                if keychainURL == nil || (result.status != 0 && !isAuthFailure(result.status)) {
                    result = await Task.detached(priority: .userInitiated) {
                        mountAttempt(url: url, account: nil, password: nil, asGuest: false)
                    }.value
                }
            }
            if result.status == 0 {
                if case .login(let account, let password) = attempt {
                    NetworkLoginMemory.rememberSession(identity, account: account, password: password)
                }
                return result
            }
            guard isAuthFailure(result.status) else { return result }
            if case .login(let account, let password) = attempt,
               sessionLogin == NetworkSessionLogin.Login(account: account, password: password) {
                NetworkLoginMemory.forgetSession(identity)
            }
            // Гостя не пустили в ЭТУ папку — память о сервере остаётся: в остальные его папки
            // гость по-прежнему входит.
        }
        guard !server.isEmpty else { return result }

        var suggested = NetworkLoginMemory.knownAccount(identity, scheme: scheme) ?? NetworkAuthDialog.defaultAccount
        var rejection = NetworkAuthDialog.Rejection.none

        // Three goes at it: the usual typo, a second thought, then out of the way.
        for _ in 0..<3 {
            guard let answer = NetworkAuthDialog.ask(server: displayName ?? server, share: shareName,
                                                     suggestedAccount: suggested,
                                                     rejection: rejection)
            else { return (nil, Int32(ECANCELED)) }

            let account = answer.asGuest ? nil : answer.account
            let password = answer.asGuest ? nil : answer.password
            result = await Task.detached(priority: .userInitiated) {
                mountAttempt(url: url, account: account, password: password, asGuest: answer.asGuest)
            }.value

            if result.status == 0 {
                if answer.asGuest {
                    NetworkLoginMemory.rememberGuest(identity)
                } else {
                    // Вошли под логином — дальше первым пробуется он, а не гость.
                    NetworkLoginMemory.forgetGuest(identity)
                    NetworkLoginMemory.rememberSession(identity, account: answer.account, password: answer.password)
                    if answer.remember {
                        NetworkLoginMemory.save(identity, scheme: scheme,
                                                account: answer.account, password: answer.password)
                    }
                }
                return result
            }
            guard isAuthFailure(result.status) else { return result }

            // What we had stored is wrong — drop it rather than let it fail forever.
            if let saved, saved.account == answer.account {
                NetworkLoginMemory.removeSaved(identity, scheme: scheme, account: saved.account)
            }
            suggested = answer.asGuest ? suggested : answer.account
            rejection = answer.asGuest ? .guest : .credentials
        }
        return result
    }

    /// Чем пробовать подключить папку, по порядку.
    enum MountAttempt: Equatable {
        case login(account: String, password: String)
        /// Без имени и пароля: система сама ищет сохранённый вход — и тот, что в Finder.
        case keychain
        case guest
    }

    /// Порядок попыток подключить папку — молча: вход, набранный за эту работу, сохранённый
    /// программой, потом связка ключей системы (там пароль из Finder). Где входили гостем —
    /// сразу гость. Окно входа — после всех.
    nonisolated static func mountAttempts(guestFirst: Bool, sessionLogin: NetworkSessionLogin.Login?,
                                          saved: NetworkCredentialStore.Credentials?) -> [MountAttempt] {
        guard !guestFirst else { return [.guest] }
        var attempts: [MountAttempt] = []
        if let sessionLogin {
            attempts.append(.login(account: sessionLogin.account, password: sessionLogin.password))
        }
        if let saved {
            let login = MountAttempt.login(account: saved.account, password: saved.password)
            if !attempts.contains(login) { attempts.append(login) }
        }
        return attempts + [.keychain]
    }

    /// Mount an arbitrary server address the user typed (smb://, afp://, nfs://…).
    /// Returns the mount point, or nil plus the NetFS status code on failure.
    nonisolated static func mountServerURL(_ url: URL) async -> (path: String?, status: Int32) {
        await mountWithOwnAuth(url: url, shareName: nil)
    }

    /// The raw NetFS mount, with macOS free to put up its own sheet. Kept for the paths that have
    /// no window of their own to ask from.
    nonisolated static func mountServerURLSystemAuth(_ url: URL) async -> (path: String?, status: Int32) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var mountPoints: Unmanaged<CFArray>?
                let status = NetFSMountURLSync(url as CFURL, nil, nil, nil, nil, nil, &mountPoints)
                if status == 0,
                   let pts = mountPoints?.takeRetainedValue() as? [String],
                   let mp = pts.first {
                    waitUntilReadable(mp)
                    continuation.resume(returning: (mp, 0))
                    return
                }
                NSLog("[NetworkBrowser] Mount of %@ failed: %d", url.absoluteString, status)
                continuation.resume(returning: (nil, status))
            }
        }
    }

    /// Poll until `path` is a readable directory (up to ~2s). Runs on a background
    /// queue during mount, so a short blocking sleep is fine.
    private nonisolated static func waitUntilReadable(_ path: String, tries: Int = 20) {
        var isDir: ObjCBool = false
        for _ in 0..<tries {
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    // MARK: - Path Helpers

    static func isNetworkPath(_ path: String) -> Bool {
        path == networkRoot || path.hasPrefix(networkRoot + "/")
    }

    // Both parsers blindly chopped off networkRoot.count + 1 characters without checking the
    // path actually starts with /NETWORK. Handed a local path they returned confident garbage —
    // shareInfo("/Users/test/Documents") answered ("st", "Documents") — which was enough to
    // send the panel off mounting a share that does not exist.

    static func computerName(from path: String) -> String? {
        guard isNetworkPath(path) else { return nil }
        let rest = path.dropFirst(networkRoot.count + 1)
        guard !rest.isEmpty else { return nil }
        return rest.split(separator: "/", maxSplits: 1).first.map(String.init)
    }

    static func shareInfo(from path: String) -> (computer: String, share: String)? {
        guard isNetworkPath(path) else { return nil }
        let rest = path.dropFirst(networkRoot.count + 1)
        let components = rest.split(separator: "/", maxSplits: 1)
        guard components.count == 2 else { return nil }
        return (String(components[0]), String(components[1]))
    }

    // MARK: - Private: smbutil

    /// What `smbutil view` came back with, and why it may have come back empty.
    struct SmbListing: Equatable {
        enum Failure: Equatable { case authentication, other }
        var shares: [String]
        var failure: Failure?
    }

    /// The server turned the login down — as opposed to being silent, gone or empty.
    nonisolated static func smbutilFailure(status: Int32, stderr: String) -> SmbListing.Failure? {
        guard status != 0 else { return nil }
        let text = stderr.lowercased()
        let refused = ["authentication", "permission denied", "logon failure", "access denied",
                       "password", "eauth"]
        return refused.contains { text.contains($0) } ? .authentication : .other
    }

    private nonisolated static func runSmbutil(host: String, attempt: SmbAttempt) -> SmbListing {
        switch attempt {
        case .login(let account, let password): return runSmbutil(host: host, account: account, password: password)
        case .system: return SmbListing(shares: [], failure: nil)   // читает не утилита, см. listShares
        case .guest: return runSmbutil(host: host, asGuest: true)
        }
    }

    private nonisolated static func runSmbutil(host: String, asGuest: Bool) -> SmbListing {
        runSmbutil(target: asGuest ? "//guest@\(host)" : "//\(host)")
    }

    /// Логин из нашего окна. Пароль — не в адресе (`//логин:пароль@сервер` в строке запуска
    /// видит `ps` любого пользователя этого Mac), а в терминал утилиты, на её же вопрос.
    private nonisolated static func runSmbutil(host: String, account: String, password: String) -> SmbListing {
        let user = account.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? account
        guard let result = TTYPasswordRunner.run("/usr/bin/smbutil", arguments: ["view", "//\(user)@\(host)"],
                                                 password: password)
        else { return SmbListing(shares: [], failure: .other) }
        return smbutilListing(status: result.status, terminalOutput: result.output)
    }

    /// Что ответила утилита в терминал. Её вопрос («Password for сервер:») — не ответ: по слову
    /// «password» в нём любой сбой (сервер пропал, папок нет) сошёл бы за неверный пароль.
    nonisolated static func smbutilListing(status: Int32, terminalOutput: String) -> SmbListing {
        let answer = terminalOutput.components(separatedBy: "\n")
            .filter { !$0.hasPrefix("Password for ") }
            .joined(separator: "\n")
        if let failure = smbutilFailure(status: status, stderr: answer) {
            return SmbListing(shares: [], failure: failure)
        }
        return SmbListing(shares: parseSmbutilShares(answer), failure: nil)
    }

    private nonisolated static func runSmbutil(target: String) -> SmbListing {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/smbutil")
        proc.arguments = ["view", "-N", target]
        let outPipe = Pipe(), errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do { try proc.run() } catch { return SmbListing(shares: [], failure: .other) }

        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 5)
        timer.setEventHandler { [weak proc] in if proc?.isRunning == true { proc?.terminate() } }
        timer.resume()
        let output = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let errors = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        proc.waitUntilExit()
        timer.cancel()

        if let failure = smbutilFailure(status: proc.terminationStatus, stderr: errors) {
            return SmbListing(shares: [], failure: failure)
        }
        return SmbListing(shares: parseSmbutilShares(output), failure: nil)
    }

    /// The "Disk" shares out of `smbutil view` output, hidden ones (name$) left out.
    nonisolated static func parseSmbutilShares(_ output: String) -> [String] {
        var shares: [String] = []
        var inSection = false
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Share") && trimmed.contains("Type") { inSection = true; continue }
            if trimmed.hasPrefix("---") || trimmed.hasPrefix("===") { continue }
            if inSection && !trimmed.isEmpty {
                // Столбцы разделены несколькими пробелами, а в имени папки пробел бывает и
                // одиночный («Macintosh HD»).
                var columns = trimmed.components(separatedBy: "  ")
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if columns.count < 2 {
                    columns = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
                }
                if columns.count >= 2, columns[1].lowercased() == "disk", !columns[0].hasSuffix("$") {
                    shares.append(columns[0])
                }
            }
        }
        return shares
    }

    // MARK: - Private: Helpers

}

extension Notification.Name {
    static let networkBrowserDidUpdate = Notification.Name("com.fcxl.networkBrowserDidUpdate")
    static let networkBrowserScanDidFinish = Notification.Name("com.fcxl.networkBrowserScanDidFinish")
}

// MARK: - Bonjour resolution

/// Turns NetService's delegate callbacks into one closure: (service key, .local name, IPv4 or nil).
/// A single shared delegate for every resolution — NetService keeps only an unowned reference,
/// so one long-lived object is safer than one per service.
@MainActor
final class BonjourResolver: NSObject, NetServiceDelegate {
    /// Чья это служба: одно и то же имя бывает у SMB и AFP одного компьютера.
    var keys: [ObjectIdentifier: String] = [:]
    private let onResolved: (String, String?, String?) -> Void

    init(onResolved: @escaping (String, String?, String?) -> Void) {
        self.onResolved = onResolved
    }

    /// Адреса приходят порциями: первым бывает один IPv6 — тогда ждать дальше, а не считать
    /// неудачей. Не пришёл IPv4 до конца отведённого времени — см. `netServiceDidStop`.
    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        guard let ip = Self.firstIPv4(in: sender.addresses ?? []) else { return }
        let hostName = sender.hostName
        let id = ObjectIdentifier(sender)
        Task { @MainActor in
            guard let key = self.keys.removeValue(forKey: id) else { return }
            self.onResolved(key, hostName, ip)
        }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        fail(sender)
    }

    nonisolated func netServiceDidStop(_ sender: NetService) {
        fail(sender)
    }

    private nonisolated func fail(_ sender: NetService) {
        let id = ObjectIdentifier(sender)
        Task { @MainActor in
            guard let key = self.keys.removeValue(forKey: id) else { return }
            self.onResolved(key, nil, nil)
        }
    }

    /// IPv4 only: the subnet sweep speaks IPv4, and an address the two paths cannot compare is
    /// an address that cannot merge the duplicate.
    nonisolated private static func firstIPv4(in addresses: [Data]) -> String? {
        for data in addresses {
            let ip: String? = data.withUnsafeBytes { raw in
                guard let sa = raw.bindMemory(to: sockaddr.self).baseAddress,
                      sa.pointee.sa_family == UInt8(AF_INET) else { return nil }
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard getnameinfo(sa, socklen_t(sa.pointee.sa_len),
                                  &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0
                else { return nil }
                return String(cString: buffer)
            }
            if let ip { return ip }
        }
        return nil
    }
}

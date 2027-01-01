import CoreServices
import Foundation

/// Когда автоматике нужна фоновая программа и как о правилах узнают обе программы.
enum FolderRuleBackground {
    /// Про запуск при входе ради правил уже спрашивали (после отказа ради панели — один раз).
    static let loginAskedKey = "fcxl.folderRules.loginAsked"

    /// «Правила для папок работают в фоне». Нет записи — включено.
    static func isOn(_ defaults: UserDefaults = SharedDefaults.host) -> Bool {
        defaults.object(forKey: FolderRuleStore.backgroundKey) as? Bool ?? true
    }

    /// Есть ли за чем следить: фон включён и хоть одно включённое автоматическое правило с папкой.
    static func needed(rules: [FolderRule], backgroundOn: Bool) -> Bool {
        backgroundOn && rules.contains { $0.isEnabled && $0.isAutomatic && $0.automaticBlocker == nil }
    }

    /// Программе выдвижной панели жить: ради панели или ради правил.
    nonisolated static func programShouldRun(drawerEnabled: Bool, rulesNeeded: Bool) -> Bool {
        drawerEnabled || rulesNeeded
    }

    static var neededNow: Bool { needed(rules: FolderRuleStore.shared.all(), backgroundOn: isOn()) }

    static var programShouldRunNow: Bool {
        programShouldRun(drawerEnabled: DrawerSettings.isEnabled, rulesNeeded: neededNow)
    }

    /// Фон включили снова: автоматика начинается с этой минуты, как в первый раз. Что пришло,
    /// пока она была выключена, без спроса не трогается.
    static func restartedSince(_ rules: [FolderRule], now: Date) -> [FolderRule] {
        rules.map { rule in
            var rule = rule
            if rule.isAutomatic { rule.automaticSince = now }
            return rule
        }
    }

    enum Route: Equatable { case reloadHere, tellProgram, launchProgram, nothing }

    /// Куда нести весть «правила изменились». Выключатель есть и в настройках самой панели —
    /// там перечитать на месте: посылать команду себе же некому.
    nonisolated static func route(isDrawer: Bool, installed: Bool, running: Bool, needed: Bool) -> Route {
        if isDrawer { return .reloadHere }
        guard installed else { return .nothing }
        if running { return .tellProgram }
        return needed ? .launchProgram : .nothing
    }

    /// Правила или выключатель изменились. Программа панели перечитает их — а если её нет, а
    /// следить надо, будет запущена.
    @MainActor
    static func rulesChanged() {
        switch route(isDrawer: AppMode.isDrawer, installed: DrawerProgram.isInstalled,
                     running: !AppMode.isDrawer && DrawerProgram.isRunning, needed: neededNow) {
        case .reloadHere:
            FolderRuleWatcher.shared.reload()
            // Панель выключена, а следить больше не за чем — программа выйдет, как по команде.
            DrawerController.shared.applySettings()
        case .tellProgram:   DrawerProgram.send(.rulesChanged)
        case .launchProgram: DrawerProgram.launch()
        case .nothing:       break
        }
    }
}

/// Слежение за папками автоматических правил — в программе выдвижной панели, чтобы работало
/// и при закрытом Totum. Журнал изменений диска (FSEvents) будит разбор папки; разбирается
/// только устоявшееся новое, тихим исполнителем, с записью в журнал.
@MainActor
final class FolderRuleWatcher {
    static let shared = FolderRuleWatcher()

    private var rules: [FolderRule] = []
    private var folders: [String] = []
    private var stream: FSEventStreamRef?
    private var tracker = FolderRuleWatch.StabilityTracker()
    private var seen = FolderRuleWatch.SeenFiles()
    private var scanning = false
    private var rescanWanted = false
    private var generation = 0
    private lazy var ops = FileOperationsService(bridgeService: CoreBridgeService())

    private var seenURL: URL {
        FolderRuleJournal.folderURL.appendingPathComponent("folder-rules-seen.json")
    }

    /// Перечитать правила и выключатель и следить за тем, что нужно сейчас.
    func reload() {
        guard AppMode.isDrawer else { return }
        if let data = try? Data(contentsOf: seenURL),
           let read = try? JSONDecoder().decode(FolderRuleWatch.SeenFiles.self, from: data) {
            seen = read
        }
        let all = FolderRuleBackground.isOn() ? FolderRuleStore.shared.all() : []
        rules = all.filter { $0.isEnabled && $0.isAutomatic && $0.automaticBlocker == nil }
        let wanted = Array(Set(rules.map { FolderRule.standardized($0.folder) })).sorted()
        if wanted != folders {
            folders = wanted
            restartStream()
        }
        // Сразу разобрать: пока программы не было, в папки могло прийти новое.
        scheduleScan(after: 0)
    }

    // MARK: - Журнал изменений диска

    private func restartStream() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        let existing = folders.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault, Self.callback, &context, existing as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(created, .main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }

    private nonisolated static let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
        guard let info else { return }
        let watcher = Unmanaged<FolderRuleWatcher>.fromOpaque(info).takeUnretainedValue()
        // Поток отдаёт события на главную очередь (FSEventStreamSetDispatchQueue выше).
        MainActor.assumeIsolated { watcher.scheduleScan(after: 0) }
    }

    // MARK: - Разбор

    private func scheduleScan(after delay: TimeInterval) {
        generation += 1
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine else { return }
                Task { @MainActor in await self.scan() }
            }
        }
    }

    private func scan() async {
        guard !scanning else { rescanWanted = true; return }
        scanning = true
        var unsettled = false, busy = false
        for folder in folders {
            // Чтение папки — не на главном потоке: в «Загрузках» тысячи файлов, а пока что-то
            // качается, разбор идёт каждую секунду — панель не должна от этого подтормаживать.
            let (listing, ids) = await Task.detached(priority: .utility) {
                let listing = FolderRuleDisk.listing(of: folder)
                var ids: [String: String] = [:]
                for item in listing.items { ids[item.path] = FolderRuleWatch.fileID(path: item.path) }
                return (listing, ids)
            }.value
            let now = Date()
            let planned = rules
            let steps = FolderRuleWatch.automaticPlan(items: listing.items, rules: rules, folder: folder,
                                                      seen: seen, fileIDs: ids, now: now, tags: listing.tags)
            // Ещё пишется — подождать: возьмём, когда всё постоит спокойно и никто не держит его
            // открытым. У папки смотрится вся глубина — тоже не на главном потоке.
            let states = await Task.detached(priority: .utility) {
                steps.map { DarwinFileOperations.TreeState.of($0.source) }
            }.value
            let settled = zip(steps, states).compactMap { step, state -> RuleStep? in
                guard let state else { return nil }
                if tracker.isSettled(path: step.source, state: state, now: now) { return step }
                unsettled = true
                return nil
            }
            guard !settled.isEmpty else { continue }
            let (free, held) = await Task.detached(priority: .utility) { () -> ([RuleStep], Bool) in
                // Недокачанное внутри папки разбудит журнал диска, когда получит своё имя.
                let whole = settled.filter { !FolderRuleDisk.holdsPartial($0.source, now: now) }
                guard !whole.isEmpty else { return ([], false) }
                // Процессы обходятся один раз на всю папку, а не на каждый файл.
                let open = FolderRuleDisk.openForWriting()
                let free = whole.filter { !open.holds($0.source) }
                return (free, free.count < whole.count)
            }.value
            if held { busy = true }
            // Пока шли проверки, правила могли выключить, а файл — переименовать или подменить.
            // Что уже не в силе, не исполняется; папка разбирается заново.
            let ready = FolderRuleWatch.stillWanted(free, planned: planned, rules: rules, listed: ids)
            if ready.count < free.count { unsettled = true }
            guard !ready.isEmpty else { continue }
            // И перед каждым шагом ещё раз: пачка на внешний диск идёт минуты.
            let done = await FolderRuleRunner.run(ready, ops: ops, mode: .quiet) { [weak self] step in
                guard let self else { return false }
                return !FolderRuleWatch.stillWanted([step], planned: planned, rules: self.rules,
                                                    listed: ids).isEmpty
            }
            // Взятое — один раз, удачно или нет: ошибка уже в журнале, а повтор каждую секунду
            // только забил бы его одной и той же строкой.
            let taken = Set(done.outcomes.map(\.source))
            let failed = Set(done.outcomes.filter { $0.error != nil }.map(\.source))
            for step in ready {
                tracker.forget(step.source)
                // Без строки — в файл писали прямо во время переноса: вернуться к нему ещё раз.
                guard taken.contains(step.source) else { unsettled = true; continue }
                // Не оказалось на месте — его унесли или переименовали в последний миг. Запомнить
                // такой как разобранный нельзя: под новым именем он ещё придёт.
                if failed.contains(step.source), FolderRuleWatch.fileID(path: step.source) != ids[step.source] {
                    continue
                }
                if let id = ids[step.source] { seen.insert(folder: folder, fileID: id) }
            }
            // Распакованная папка пришла в эту же папку новой — её не разбирать.
            for outcome in done.outcomes where outcome.kind == .unpack && outcome.error == nil {
                if let id = FolderRuleWatch.fileID(path: outcome.result) { seen.insert(folder: folder, fileID: id) }
            }
            FolderRuleJournal.shared.append(done.outcomes)
            saveSeen()
        }
        scanning = false
        if rescanWanted || unsettled {
            rescanWanted = false
            scheduleScan(after: 1)
        } else if busy {
            // Закрытие файла журнал диска не отмечает — заглядывать самим, но не каждую секунду:
            // образ диска или база бывают открыты часами.
            scheduleScan(after: 5)
        }
    }

    private func saveSeen() {
        try? FileManager.default.createDirectory(at: seenURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(seen) { try? data.write(to: seenURL, options: .atomic) }
    }
}

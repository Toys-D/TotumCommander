import Foundation

/// Подсчёт размеров папок для панелей. Одну и ту же папку две панели (или два окна) считают
/// вместе: обход один, ответ — всем. Ушли все, кто ждал, — обход останавливается.
final class FolderSizeWalks: @unchecked Sendable {

    static let shared = FolderSizeWalks()

    struct Measured: Sendable {
        let size: UInt64
        /// Секунды процессора: по ним решается, как скоро папку можно считать снова.
        let cost: TimeInterval
        let startedAt: Date
    }

    /// Путь, «просьба человека», «пора ли остановиться» → размер.
    typealias Walk = @Sendable (String, Bool, () -> Bool) -> UInt64

    /// Обход по просьбе человека — отдельный: он заходит и в невыгруженное, и идёт в полную силу.
    private struct Key: Hashable {
        let path: String
        let byRequest: Bool
    }

    private struct Running {
        let id: UUID
        let task: Task<Measured?, Never>
        var waiting: Int
    }

    private let lock = NSLock()
    private var running: [Key: Running] = [:]
    private let walk: Walk

    init(walk: @escaping Walk = FolderSizeWalks.contentsSize) {
        self.walk = walk
    }

    /// Всё, что лежит в папке, — тем же обходом, что и окно «Свойства»: числа совпадают. Чужие
    /// тома, подключённые внутри, — не её содержимое. В папки облаков, которых нет на диске, и в
    /// медиатеку «Фото» сам собой подсчёт не заходит, по просьбе человека — заходит.
    static let contentsSize: Walk = { path, byRequest, isCancelled in
        UInt64(max(0, FileOperationsService.directoryStats(
            path: path, staysOnVolume: true, quietly: !byRequest,
            isCancelled: isCancelled).totalBytes))
    }

    /// Размер папки. nil — ждать перестали раньше, чем обход закончился.
    func measure(_ path: String, byRequest: Bool = false, priority: TaskPriority) async -> Measured? {
        let key = Key(path: path, byRequest: byRequest)
        let (id, task) = join(key, priority: priority)
        return await withTaskCancellationHandler {
            let measured = await task.value
            return Task.isCancelled ? nil : measured
        } onCancel: {
            leave(key, id: id)
        }
    }

    /// Сколько панелей ждёт эту папку.
    func waiting(for path: String) -> Int {
        lock.withLock { running.filter { $0.key.path == path }.reduce(0) { $0 + $1.value.waiting } }
    }

    private func join(_ key: Key, priority: TaskPriority) -> (UUID, Task<Measured?, Never>) {
        lock.lock()
        defer { lock.unlock() }
        if let current = running[key] {
            running[key]?.waiting += 1
            return (current.id, current.task)
        }
        let id = UUID()
        let task = Task.detached(priority: priority) { [walk, weak self] () -> Measured? in
            let startedAt = Date(), before = Self.threadSeconds()
            let size = walk(key.path, key.byRequest) { Task.isCancelled }
            let cost = Self.threadSeconds() - before
            let stopped = Task.isCancelled
            self?.finish(key, id: id)
            // Остановленный обход знает лишь часть размера — это не ответ.
            return stopped ? nil : Measured(size: size, cost: cost, startedAt: startedAt)
        }
        running[key] = Running(id: id, task: task, waiting: 1)
        return (id, task)
    }

    private func leave(_ key: Key, id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard let current = running[key], current.id == id else { return }
        running[key]?.waiting -= 1
        guard current.waiting <= 1 else { return }
        running[key] = nil
        current.task.cancel()
    }

    private func finish(_ key: Key, id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if running[key]?.id == id { running[key] = nil }
    }

    /// Обход идёт в одном потоке без остановок, поэтому его цена — время процессора этого потока.
    private static func threadSeconds() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9
    }
}

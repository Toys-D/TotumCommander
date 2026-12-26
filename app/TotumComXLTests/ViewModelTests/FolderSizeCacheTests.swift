import XCTest

@testable import TotumComXLApp

/// The folder-size cache and the adaptive walker's arithmetic. The cache is trusted-then-verified
/// by design, so what these pin down is the machinery: remembering survives a relaunch, forgetting
/// takes subtrees with it, and the slider maths never produces zero workers or a wrong order.
final class FolderSizeCacheTests: XCTestCase {

    private var tmp: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fcxl-sizecache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tmp { try? FileManager.default.removeItem(at: tmp) }
        try super.tearDownWithError()
    }

    private func cacheFile() -> URL { tmp.appendingPathComponent("sizes.json") }

    // MARK: - Remembering

    /// Подтверждённый размер свеж пять минут: перечитка папки его не обходит заново.
    func testAFreshSizeIsNotWalkedAgain() {
        let cache = FolderSizeCache(fileURL: cacheFile())
        cache.store(size: 10, for: "/a/b")
        XCTAssertTrue(cache.isFresh(path: "/a/b"))
        XCTAssertFalse(cache.isFresh(path: "/a/c"), "неизвестная папка — обходить")
        XCTAssertFalse(cache.isFresh(path: "/a/b", now: Date().addingTimeInterval(FolderSizeCache.verifyInterval + 1)),
                       "залежалась — обходить")
        XCTAssertEqual(cache.foldersToWalk(["/a/b", "/a/c"], fullSpeed: false), ["/a/c"])
        XCTAssertEqual(cache.foldersToWalk(["/a/b", "/a/c"], fullSpeed: true), ["/a/b", "/a/c"],
                       "по просьбе человека — все")
    }

    /// Событие в глубине помечает все папки, внутри которых оно случилось, но не соседей.
    /// Прежнее число остаётся на экране, пока обход не принесёт новое.
    func testAChangeInsideMarksAncestorsOnly() {
        let cache = FolderSizeCache(fileURL: cacheFile(), minimumRest: 0)
        let paths = ["/a", "/a/b", "/a/b/c", "/a/d", "/x"]
        for path in paths { cache.store(size: 1, for: path) }
        XCTAssertTrue(cache.noteChange(inside: "/a/b/c/file.txt"))
        XCTAssertEqual(cache.foldersToWalk(paths, fullSpeed: false), ["/a", "/a/b", "/a/b/c"])
        XCTAssertEqual(cache.size(for: "/a/b"), 1, "число не пропадает с экрана")
        XCTAssertFalse(cache.noteChange(inside: "/ab/file"), "«/ab» — не внутри «/a»")
        XCTAssertFalse(cache.noteChange(inside: "/нет/такой"))
        XCTAssertTrue(cache.noteChange(inside: "/a/d/"), "косая в конце — та же папка")
        XCTAssertFalse(cache.isFresh(path: "/a/d"))
    }

    /// Чем дороже обход, тем реже он повторяется: папка, которую считали 10 секунд, при
    /// постоянных изменениях внутри пересчитывается раз в пять минут, а не на каждое событие.
    func testAnExpensiveFolderRestsLonger() {
        let cache = FolderSizeCache(fileURL: cacheFile())
        let start = Date()
        cache.store(size: 1, for: "/лёгкая", cost: 0.01, startedAt: start, now: start)
        cache.store(size: 1, for: "/тяжёлая", cost: 10, startedAt: start, now: start)
        for path in ["/лёгкая/x", "/тяжёлая/x"] { cache.noteChange(inside: path, now: start.addingTimeInterval(1)) }
        let both = ["/лёгкая", "/тяжёлая"]
        XCTAssertEqual(cache.foldersToWalk(both, fullSpeed: false, now: start.addingTimeInterval(2)), [])
        XCTAssertEqual(cache.foldersToWalk(both, fullSpeed: false, now: start.addingTimeInterval(4)), ["/лёгкая"])
        XCTAssertEqual(cache.foldersToWalk(both, fullSpeed: false, now: start.addingTimeInterval(299)), ["/лёгкая"])
        XCTAssertEqual(cache.foldersToWalk(both, fullSpeed: false, now: start.addingTimeInterval(301)), both)
        XCTAssertEqual(cache.foldersToWalk(both, fullSpeed: true, now: start.addingTimeInterval(2)), both,
                       "по просьбе человека — сразу")
    }

    /// Без единого изменения тяжёлая папка перепроверяется ещё реже, лёгкая — раз в пять минут.
    func testAnUnchangedExpensiveFolderIsReverifiedRarely() {
        let cache = FolderSizeCache(fileURL: cacheFile())
        let start = Date()
        cache.store(size: 1, for: "/лёгкая", cost: 0.01, startedAt: start, now: start)
        cache.store(size: 1, for: "/тяжёлая", cost: 10, startedAt: start, now: start)
        let both = ["/лёгкая", "/тяжёлая"]
        XCTAssertEqual(cache.foldersToWalk(both, fullSpeed: false, now: start.addingTimeInterval(301)), ["/лёгкая"])
        XCTAssertEqual(cache.foldersToWalk(both, fullSpeed: false, now: start.addingTimeInterval(3001)), both)
    }

    /// Отложенную папку надо когда-то пересчитать и без нового события — вот когда.
    func testTheNextCheckIsWhenTheFirstChangedFolderHasRested() throws {
        let cache = FolderSizeCache(fileURL: cacheFile())
        let start = Date()
        cache.store(size: 1, for: "/a", cost: 1, startedAt: start, now: start)
        cache.store(size: 1, for: "/b", cost: 2, startedAt: start, now: start)
        XCTAssertNil(cache.nextCheck(for: ["/a", "/b"]), "ничего не менялось — ждать нечего")
        cache.noteChange(inside: "/b/x", now: start.addingTimeInterval(1))
        XCTAssertEqual(try XCTUnwrap(cache.nextCheck(for: ["/a", "/b"])).timeIntervalSince(start), 60, accuracy: 0.01)
        cache.noteChange(inside: "/a/x", now: start.addingTimeInterval(1))
        XCTAssertEqual(try XCTUnwrap(cache.nextCheck(for: ["/a", "/b"])).timeIntervalSince(start), 30, accuracy: 0.01)
    }

    /// Файл записали, пока шёл обход: обход мог пройти это место раньше — папка остаётся изменённой.
    func testAChangeDuringTheWalkIsNotLost() {
        let cache = FolderSizeCache(fileURL: cacheFile(), minimumRest: 0)
        let start = Date()
        cache.store(size: 1, for: "/a", startedAt: start, now: start)
        cache.noteChange(inside: "/a/x", now: start.addingTimeInterval(5))
        cache.store(size: 2, for: "/a", startedAt: start.addingTimeInterval(4), now: start.addingTimeInterval(6))
        XCTAssertNotNil(cache.nextCheck(for: ["/a"]), "изменение во время обхода потеряно")
        cache.store(size: 3, for: "/a", startedAt: start.addingTimeInterval(7), now: start.addingTimeInterval(8))
        XCTAssertNil(cache.nextCheck(for: ["/a"]))
    }

    /// Файл размеров от прежних версий: стоимости и пометок в нём нет, числа читаются.
    func testAnOldFileIsStillRead() throws {
        try Data(#"{"/a":{"size":7,"verifiedAt":0}}"#.utf8).write(to: cacheFile())
        let cache = FolderSizeCache(fileURL: cacheFile())
        XCTAssertEqual(cache.size(for: "/a"), 7)
        XCTAssertFalse(cache.isFresh(path: "/a"))
    }

    func testARememberedSizeComesBack() {
        let cache = FolderSizeCache(fileURL: cacheFile())
        cache.store(size: 123_456, for: "/Users/test/Documents/АВТО")
        XCTAssertEqual(cache.size(for: "/Users/test/Documents/АВТО"), 123_456)
        XCTAssertNil(cache.size(for: "/Users/test/Documents/другая"))
    }

    /// The whole point of persistence: a NEW instance reading the same file knows the answer.
    func testTheCacheSurvivesARelaunch() {
        let first = FolderSizeCache(fileURL: cacheFile())
        first.store(size: 42_000_000, for: "/some/deep/папка")
        first.flush()

        let second = FolderSizeCache(fileURL: cacheFile())
        XCTAssertEqual(second.size(for: "/some/deep/папка"), 42_000_000)
    }

    func testStoringAgainOverwrites() {
        let cache = FolderSizeCache(fileURL: cacheFile())
        cache.store(size: 100, for: "/f")
        cache.store(size: 200, for: "/f")
        XCTAssertEqual(cache.size(for: "/f"), 200)
    }

    /// A deleted folder must not haunt the panel — and everything UNDER it goes too.
    func testForgettingTakesTheSubtree() {
        let cache = FolderSizeCache(fileURL: cacheFile())
        cache.store(size: 1, for: "/gone")
        cache.store(size: 2, for: "/gone/child")
        cache.store(size: 3, for: "/gone-but-different")

        cache.forget(path: "/gone")

        XCTAssertNil(cache.size(for: "/gone"))
        XCTAssertNil(cache.size(for: "/gone/child"))
        XCTAssertEqual(cache.size(for: "/gone-but-different"), 3,
                       "a PREFIX match is not a subtree: /gone-but-different is unrelated")
    }

    /// Many threads hammering one cache: the lock either holds or this crashes.
    func testConcurrentStoresDoNotCorrupt() {
        let cache = FolderSizeCache(fileURL: cacheFile())
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            cache.store(size: UInt64(i), for: "/dir\(i % 20)")
            _ = cache.size(for: "/dir\(i % 20)")
        }
        for i in 0..<20 {
            XCTAssertNotNil(cache.size(for: "/dir\(i)"))
        }
    }

    // MARK: - The slider's arithmetic

    func testHundredPercentIsEveryCore() {
        XCTAssertEqual(FolderSizeCache.workerCount(loadPercent: 100, coreCount: 10), 10)
    }

    func testAQuarterOfTenCoresIsTwoOrThreeQuietWorkers() {
        XCTAssertEqual(FolderSizeCache.workerCount(loadPercent: 25, coreCount: 10), 3)
    }

    /// The floor: even 10% on a two-core machine must leave ONE worker, or the feature is
    /// silently a no-op.
    func testTinyMachinesStillGetOneWorker() {
        XCTAssertEqual(FolderSizeCache.workerCount(loadPercent: 10, coreCount: 2), 1)
        XCTAssertEqual(FolderSizeCache.workerCount(loadPercent: 10, coreCount: 1), 1)
    }

    func testGarbagePercentsAreClamped() {
        XCTAssertEqual(FolderSizeCache.workerCount(loadPercent: 0, coreCount: 8), 1)
        XCTAssertEqual(FolderSizeCache.workerCount(loadPercent: 500, coreCount: 8), 8)
    }

    func testLowLoadRunsInTheBackground() {
        XCTAssertEqual(FolderSizeCache.workerPriority(loadPercent: 10), .background)
        XCTAssertEqual(FolderSizeCache.workerPriority(loadPercent: 25), .background)
        XCTAssertEqual(FolderSizeCache.workerPriority(loadPercent: 50), .utility)
        XCTAssertEqual(FolderSizeCache.workerPriority(loadPercent: 100), .userInitiated)
    }

    // MARK: - Walk order

    /// The user is looking at the cursor; that row's answer must come first.
    func testWalkStartsAtTheCursor() {
        XCTAssertEqual(FolderSizeCache.walkOrder(count: 5, cursorIndex: 2).first, 2)
    }

    func testWalkSpreadsOutwardBelowFirst() {
        // Cursor at 2 of 0..4: reading direction wins ties — below, then above.
        XCTAssertEqual(FolderSizeCache.walkOrder(count: 5, cursorIndex: 2), [2, 3, 1, 4, 0])
    }

    func testEveryFolderAppearsExactlyOnce() {
        let order = FolderSizeCache.walkOrder(count: 100, cursorIndex: 37)
        XCTAssertEqual(Set(order).count, 100)
        XCTAssertEqual(order.count, 100)
    }

    func testCursorOutOfRangeIsClampedNotCrashed() {
        XCTAssertEqual(FolderSizeCache.walkOrder(count: 3, cursorIndex: 99), [2, 1, 0])
        XCTAssertEqual(FolderSizeCache.walkOrder(count: 3, cursorIndex: -5), [0, 1, 2])
        XCTAssertEqual(FolderSizeCache.walkOrder(count: 0, cursorIndex: 0), [])
    }
}

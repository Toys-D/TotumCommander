import AVKit
import XCTest
@testable import TotumComXLApp

/// Щелчок по картинке встроенного плеера ставит на паузу и пускает дальше — без вызова
/// островка с кнопками. Ролик образца без звука: проверка ничего не играет вслух.
@MainActor
final class VideoClickToPauseTests: XCTestCase {

    private var cleanup: [() -> Void] = []

    override func tearDown() async throws {
        for step in cleanup.reversed() { step() }
        cleanup = []
        try await super.tearDown()
    }

    private var clipURL: URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath
            + "/app/TotumComXLTests/Fixtures/Video/clip.mp4")
    }

    private func wait(_ condition: () -> Bool, timeout: TimeInterval = 10) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
    }

    /// Плеер просмотрщика в прозрачном окне в углу экрана: человек его не видит.
    private func playerView(with player: AVPlayer) -> (NSWindow, SizedAVPlayerView) {
        let view = SizedAVPlayerView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        view.controlsStyle = .floating
        view.player = player
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.setFrameOrigin(.zero)
        window.orderFrontRegardless()
        cleanup.append {
            player.pause()
            view.player = nil
            window.contentView = nil
            window.close()
        }
        wait { view.layoutSubtreeIfNeeded(); return view.clickCatcher.frame.width > 0 }
        return (window, view)
    }

    private func readyPlayer() throws -> AVPlayer {
        XCTAssertTrue(FileManager.default.fileExists(atPath: clipURL.path), "нет образца \(clipURL.path)")
        let player = AVPlayer(url: clipURL)
        player.isMuted = true
        wait { player.currentItem?.status == .readyToPlay }
        XCTAssertEqual(player.currentItem?.status, .readyToPlay)
        return player
    }

    /// Короткий щелчок, как от мыши: нажатие и отпускание через само окно — так их видят и
    /// распознаватели жестов плеера, которые забирали себе короткий щелчок.
    private func click(_ window: NSWindow, at point: NSPoint, clickCount: Int = 1,
                       hold: TimeInterval = 0) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if type == .leftMouseUp, hold > 0 {
                RunLoop.main.run(until: Date().addingTimeInterval(hold))
            }
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: clickCount,
                                           pressure: type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testClickOnPictureReachesCatcher() throws {
        let (window, view) = playerView(with: try readyPlayer())
        let center = NSPoint(x: 320, y: 240)
        XCTAssertTrue(window.contentView?.hitTest(center) === view.clickCatcher,
                      "щелчок по картинке должен попасть в ловушку щелчка")
    }

    func testClickPausesThenResumes() throws {
        let player = try readyPlayer()
        let (window, _) = playerView(with: player)
        player.play()
        wait { player.timeControlStatus == .playing }

        click(window, at: NSPoint(x: 320, y: 240))
        XCTAssertEqual(player.rate, 0, "первый щелчок — пауза")
        XCTAssertEqual(player.timeControlStatus, .paused)

        click(window, at: NSPoint(x: 320, y: 240))
        XCTAssertNotEqual(player.rate, 0, "второй щелчок — играть дальше")
    }

    /// Долгое нажатие — тоже щелчок: пауза, а не ничего.
    func testLongPressAlsoToggles() throws {
        let player = try readyPlayer()
        let (window, _) = playerView(with: player)
        player.play()
        wait { player.timeControlStatus == .playing }

        click(window, at: NSPoint(x: 320, y: 240), hold: 0.6)
        XCTAssertEqual(player.rate, 0, "долгое нажатие ставит на паузу один раз")
    }

    /// Быстрые щелчки подряд считаются каждый: второй — уже двойной щелчок.
    func testQuickSecondClickCountsToo() throws {
        let player = try readyPlayer()
        let (window, _) = playerView(with: player)
        player.play()
        wait { player.timeControlStatus == .playing }

        click(window, at: NSPoint(x: 320, y: 240), clickCount: 1)
        click(window, at: NSPoint(x: 320, y: 240), clickCount: 2)
        XCTAssertNotEqual(player.rate, 0, "пауза и снова пуск")
    }

    func testPausedClipResumesFromSamePlace() throws {
        let player = try readyPlayer()
        let (window, _) = playerView(with: player)
        let middle = CMTime(seconds: 1.5, preferredTimescale: 600)
        var sought = false
        player.seek(to: middle, toleranceBefore: .zero, toleranceAfter: .zero) { _ in sought = true }
        wait { sought }

        click(window, at: NSPoint(x: 320, y: 240))
        XCTAssertNotEqual(player.rate, 0)
        XCTAssertGreaterThanOrEqual(player.currentTime().seconds, 1.4, "пауза не отматывает в начало")
    }

    func testFinishedClipStartsOver() throws {
        let player = try readyPlayer()
        let (window, _) = playerView(with: player)
        let end = try XCTUnwrap(player.currentItem?.duration)
        var sought = false
        player.seek(to: end, toleranceBefore: .zero, toleranceAfter: .zero) { _ in sought = true }
        wait { sought }

        click(window, at: NSPoint(x: 320, y: 240))
        XCTAssertNotEqual(player.rate, 0, "досмотренный ролик щелчок пускает снова")
        wait { player.currentTime().seconds < 1 }
        XCTAssertLessThan(player.currentTime().seconds, 1, "и с начала")
    }
}

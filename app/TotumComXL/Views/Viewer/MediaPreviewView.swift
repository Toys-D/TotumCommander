import AVKit
import SwiftUI

struct MediaPreviewView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> SizedAVPlayerView {
        let view = SizedAVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        return view
    }

    func updateNSView(_ nsView: SizedAVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

/// AVPlayerView with fixed intrinsic size to prevent SwiftUI layout loops
final class SizedAVPlayerView: AVPlayerView {
    /// Ловит щелчок по самой картинке. Лежит в `contentOverlayView` — между видео и
    /// кнопками плеера, — так что кнопки, ползунок и громкость получают свои щелчки сами.
    let clickCatcher = PlaybackClickCatcher()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        installClickCatcher()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installClickCatcher()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 400, height: 300)
    }

    private func installClickCatcher() {
        guard let overlay = contentOverlayView else { return }
        clickCatcher.frame = overlay.bounds
        clickCatcher.autoresizingMask = [.width, .height]
        clickCatcher.onClick = { [weak self] in
            guard let player = self?.player else { return }
            MediaPlayback.toggle(player)
        }
        overlay.addSubview(clickCatcher)
    }
}

/// Прозрачный слой над видео: щелчок — пауза, ещё щелчок — дальше.
///
/// Короткий щелчок ловит свой распознаватель, а не `mouseDown`: у самого плеера Apple на
/// картинке висит распознаватель одиночного щелчка, который придерживает нажатие у себя.
/// Короткий щелчок он забирает целиком, и до `mouseDown` доходило только долгое нажатие.
/// Свой распознаватель работает с ним одновременно — их действия друг другу не мешают.
/// Долгое нажатие оба распознавателя отпускают — его ловит `mouseDown`.
final class PlaybackClickCatcher: NSView, NSGestureRecognizerDelegate {
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked(_:)))
        click.delegate = self
        addGestureRecognizer(click)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        guard let onClick else { return super.mouseDown(with: event) }
        onClick()
    }

    @objc private func clicked(_ recognizer: NSClickGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onClick?()
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: NSGestureRecognizer) -> Bool {
        true
    }
}

enum MediaPlayback {
    /// Играет — пауза; стоит — дальше с того же места. Досмотренное до конца начинается
    /// сначала, как у кнопки «Пуск» самого плеера: иначе щелчок ничего бы не сделал.
    @MainActor
    static func toggle(_ player: AVPlayer) {
        if player.timeControlStatus != .paused || player.rate != 0 {
            player.pause()
            return
        }
        if let item = player.currentItem, item.duration.isNumeric,
           CMTimeCompare(item.currentTime(), item.duration) >= 0 {
            player.seek(to: .zero)
        }
        player.play()
    }
}

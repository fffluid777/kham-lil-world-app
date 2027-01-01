import AVFoundation
import SwiftUI

/// Your video, looping without sound behind the song screen.
struct VideoBackdrop: UIViewRepresentable {
    let playing: Bool

    static let url = Bundle.main.url(forResource: "clip", withExtension: "mp4")

    func makeUIView(context: Context) -> VideoLoopView { VideoLoopView(url: Self.url) }
    func updateUIView(_ view: VideoLoopView, context: Context) { view.setPlaying(playing) }
    static func dismantleUIView(_ view: VideoLoopView, coordinator: ()) { view.setPlaying(false) }
}

final class VideoLoopView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    private let video = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(url: URL?) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        guard let url else { return }
        video.isMuted = true
        // It's only a picture: it must never keep the screen on or show up on a TV.
        video.preventsDisplaySleepDuringVideoPlayback = false
        video.allowsExternalPlayback = false
        video.audiovisualBackgroundPlaybackPolicy = .pauses
        looper = AVPlayerLooper(player: video, templateItem: AVPlayerItem(url: url))
        let screen = self.layer as? AVPlayerLayer
        screen?.player = video
        screen?.videoGravity = .resizeAspectFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func setPlaying(_ on: Bool) { on ? video.play() : video.pause() }
}

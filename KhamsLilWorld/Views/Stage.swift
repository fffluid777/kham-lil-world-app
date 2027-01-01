import Observation
import SwiftUI

/// Runs the flight between home and the song screen: which cover takes off, and where it lands.
@MainActor
@Observable
final class Stage {
    struct Cover {
        var rect: CGRect
        var disc: Bool
        var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    }
    enum Source { case home, mini }

    /// The song screen is on its way in, or open.
    private(set) var wanted = false
    /// The song screen exists, even if it's still flying out.
    private(set) var mounted = false
    /// The record is in the air, so its resting spots at both ends stay empty.
    var flying = false
    /// Home is completely hidden and can rest.
    var covered = false
    private(set) var source = Source.mini
    /// The song whose cover on home is in the air.
    private(set) var liftedID: UUID?
    /// Where the purple spreads from, and shrinks back to.
    private(set) var anchor = CGPoint(x: 195, y: 780)

    // Updated all the time while things float, so these don't redraw anything by themselves.
    @ObservationIgnored var covers: [UUID: Cover] = [:]
    @ObservationIgnored var mini: CGRect?
    @ObservationIgnored var record = CGRect.zero
    @ObservationIgnored private var takeoff: Cover?
    /// Goes up with every open and close, so an interrupted flight can't finish a newer one.
    @ObservationIgnored private(set) var turn = 0
    /// Tests slow things down to film them.
    @ObservationIgnored var slow = 1.0
    /// How many steps of the last takeoff were really drawn.
    @ObservationIgnored private(set) var frames = 0
    @ObservationIgnored private var lastStep: CGFloat = 0
    func drew(_ p: CGFloat) {
        guard p > 0.02, p < 0.95, abs(p - lastStep) > 0.004 else { return }
        lastStep = p
        frames += 1
    }

    func open(_ song: UUID? = nil) {
        guard !wanted else { return }
        turn += 1
        if let song, let cover = covers[song] {
            source = .home
            liftedID = song
            takeoff = cover
        } else {
            source = .mini
            liftedID = nil
            takeoff = miniCover
        }
        anchor = takeoff?.center ?? anchor
        frames = 0
        wanted = true
        mounted = true
    }

    func close(_ song: UUID?) {
        guard wanted else { return }
        turn += 1
        takeoff = nil
        // Back to the cover on home if this song has one there, otherwise into the mini player.
        if let song, covers[song] != nil {
            source = .home
            liftedID = song
        } else {
            source = .mini
            liftedID = nil
        }
        anchor = perch.center
        covered = false
        wanted = false
    }

    func landedOnHome(_ turn: Int) {
        guard turn == self.turn, !wanted else { return }
        mounted = false
        flying = false
        liftedID = nil
    }

    /// The end of the flight that isn't the song screen. Covers keep floating, so ask again every frame.
    var perch: Cover {
        if let takeoff { return takeoff }
        if source == .home, let liftedID, let cover = covers[liftedID] { return cover }
        return miniCover
    }

    private var miniCover: Cover { Cover(rect: mini ?? CGRect(x: 22, y: 754, width: 44, height: 44), disc: true) }
}

/// A circle that grows from one spot until it covers everything.
struct Reveal: Shape {
    var progress: CGFloat
    let center: CGPoint
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let far = max(hypot(center.x, center.y), hypot(rect.width - center.x, center.y),
                      hypot(center.x, rect.height - center.y), hypot(rect.width - center.x, rect.height - center.y))
        let radius = far * max(0, progress) * 1.02
        return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// The cover in mid-air. It swings out, spins, and turns from a square cover into a record on the way.
struct FlyingRecord: View, Animatable {
    /// 0 on home, 1 on the song screen. Springs can push it a little past 1.
    var progress: CGFloat
    let song: Song
    let stage: Stage
    let playing: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            GeometryReader { geo in
                let origin = geo.frame(in: .global).origin
                let _ = stage.drew(progress)
                let spin = playing ? timeline.date.timeIntervalSinceReferenceDate * 40 : 0
                ZStack {
                    ForEach([3, 2, 1], id: \.self) { echo in ghost(echo, origin: origin, width: geo.size.width) }
                    cover(spin: spin)
                        .rotationEffect(.degrees(Double(1 - progress) * -360))
                        .shadow(color: Theme.accent.opacity(0.5 * Double(lift)), radius: 30)
                        .position(spot(progress, origin: origin, width: geo.size.width))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 0 at both ends, 1 halfway.
    private var lift: CGFloat { sin(min(1, max(0, progress)) * .pi) }

    private func size(_ p: CGFloat) -> CGFloat {
        let from = stage.perch.rect.width, to = stage.record.width
        return max(1, from + (to - from) * p)
    }

    private func spot(_ p: CGFloat, origin: CGPoint, width: CGFloat) -> CGPoint {
        let from = stage.perch.center
        let to = CGPoint(x: stage.record.midX, y: stage.record.midY)
        let swing = sin(min(1, max(0, p)) * .pi)
        // Swings in towards the middle, so it never leaves the screen.
        let side: CGFloat = from.x < width / 2 ? 1 : -1
        let x = from.x + (to.x - from.x) * p + swing * 46 * side
        let y = from.y + (to.y - from.y) * p - swing * 34
        return CGPoint(x: x - origin.x, y: y - origin.y)
    }

    @ViewBuilder private func cover(spin: Double) -> some View {
        let size = size(progress)
        if stage.perch.disc {
            ArtworkView(song: song, size: size, disc: true, spin: spin)
        } else {
            let x = min(1, max(0, (progress - 0.12) / 0.45))
            let melt = x * x * (3 - 2 * x)
            ZStack {
                ArtworkView(song: song, size: size, disc: true, spin: spin).opacity(Double(min(1, melt * 1.6)))
                ArtworkView(song: song, size: size, disc: false)
                    .clipShape(RoundedRectangle(cornerRadius: size * (0.15 + 0.35 * melt), style: .continuous))
                    .scaleEffect(1 - 0.6 * melt)
                    .opacity(Double(1 - melt))
            }
        }
    }

    /// Rings that trail behind.
    private func ghost(_ echo: Int, origin: CGPoint, width: CGFloat) -> some View {
        let p = progress - CGFloat(echo) * 0.07
        let size = size(max(0, p))
        return Circle()
            .stroke(Theme.cover(for: song).0, lineWidth: 2)
            .frame(width: size, height: size)
            .opacity(Double(lift) * (0.5 - Double(echo) * 0.12))
            .position(spot(max(0, p), origin: origin, width: width))
    }
}

/// How a record leaves and arrives when you change songs.
struct Throw: ViewModifier {
    let x: CGFloat
    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(Double(x) * 0.6))
            .scaleEffect(x == 0 ? 1 : 0.7)
            .offset(x: x, y: abs(x) * 0.12)
    }
}

import SwiftUI

/// One song circling the sun.
struct Planet: Identifiable {
    let song: Song
    let size: CGFloat
    let disc: Bool
    let note: String
    /// How bright its glow is, 0 to 1.
    let shine: Double
    var id: UUID { song.id }
}

/// Where everything in the galaxy is. It remembers the last frame, so songs glide to a new spot instead of jumping.
@MainActor
final class GalaxyMotion {
    struct Spot {
        var x: CGFloat
        var y: CGFloat
        var size: CGFloat
        var scale: CGFloat = 1
        var front = false
    }

    private(set) var angle = -0.5
    private(set) var spots: [UUID: Spot] = [:]
    private var speed = 0.0
    private var last: Double?
    private var dragging = false
    private var dragAngle: Double?
    private var dragTime = Date.distantPast

    nonisolated static func center(in size: CGSize) -> CGPoint { CGPoint(x: size.width / 2, y: size.height / 2 - 10) }
    nonisolated static func radius(in size: CGSize) -> CGSize {
        CGSize(width: max(60, size.width / 2 - 57), height: max(60, size.height / 2 - 75))
    }

    func step(_ time: Double, sun: Planet, planets: [Planet], in field: CGSize, lifted: UUID?, still: Bool) {
        let dt = min(0.1, max(0, time - (last ?? time)))
        last = time
        if !dragging {
            speed *= pow(0.12, dt)
            angle += (speed + (still ? 0 : 0.045)) * dt
        }
        let middle = Self.center(in: field), radius = Self.radius(in: field)
        var goals: [UUID: Spot] = [sun.id: Spot(x: middle.x, y: middle.y, size: sun.size)]
        let reach: [Double] = [1, 0.94, 1.04, 0.95, 1.03, 0.93, 1.02]
        for (i, planet) in planets.enumerated() {
            let turn = angle + Double(i) / Double(planets.count) * 2 * Double.pi
            let far = reach[i % reach.count]
            let x = middle.x + CGFloat(cos(turn) * far) * radius.width
            let y = middle.y + CGFloat(sin(turn) * far) * radius.height
            goals[planet.id] = Spot(x: x, y: y, size: planet.size, scale: CGFloat(0.97 + sin(turn) * 0.09), front: sin(turn) > 0)
        }
        // When a cover takes off, the others get shoved out of its way.
        if let lifted, let from = goals[lifted], !still {
            for (id, goal) in goals where id != lifted {
                let dx = goal.x - from.x, dy = goal.y - from.y
                let distance = max(40, hypot(dx, dy))
                let force = 9000 / distance
                goals[id]?.x += dx / distance * force
                goals[id]?.y += dy / distance * force
            }
        }
        let follow = still ? CGFloat(1) : CGFloat(1 - exp(-dt * 12))
        var next: [UUID: Spot] = [:]
        for (id, goal) in goals {
            guard let old = spots[id] else { next[id] = goal; continue }
            next[id] = Spot(x: old.x + (goal.x - old.x) * follow,
                            y: old.y + (goal.y - old.y) * follow,
                            size: old.size + (goal.size - old.size) * follow,
                            scale: old.scale + (goal.scale - old.scale) * follow,
                            front: goal.front)
        }
        spots = next
    }

    func drag(to point: CGPoint, in field: CGSize) {
        let middle = Self.center(in: field), radius = Self.radius(in: field)
        let now = Date()
        let at = atan2(Double((point.y - middle.y) / radius.height), Double((point.x - middle.x) / radius.width))
        if let before = dragAngle {
            // The short way round, also when the finger crosses the far left.
            let move = atan2(sin(at - before), cos(at - before))
            let dt = max(0.004, now.timeIntervalSince(dragTime))
            angle += move
            speed = max(-7, min(7, speed * 0.6 + move / dt * 0.4))
        } else {
            speed = 0
        }
        dragging = true
        dragAngle = at
        dragTime = now
    }

    func letGo() {
        // Held still before letting go, so it shouldn't fly off.
        if Date().timeIntervalSince(dragTime) > 0.09 { speed = 0 }
        dragging = false
        dragAngle = nil
        dragTime = Date()
    }

    /// A spin that ends on a song must not also play it.
    var justSpun: Bool { dragging || Date().timeIntervalSince(dragTime) < 0.15 }
}

/// Home's galaxy: the song that's playing is the sun, and the others circle it through stardust.
struct GalaxyField: View {
    let sun: Planet
    let planets: [Planet]
    let stage: Stage
    let appeared: Bool
    let play: (Song) -> Void

    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = GalaxyMotion()
    @State private var spinning = false

    /// How far the sky reaches past the field, so it fills the whole screen.
    private let spill: CGFloat = 350

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 60, paused: stage.covered || (reduceMotion && !spinning))) { timeline in
                scene(timeline.date.timeIntervalSinceReferenceDate, in: geo.size)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        spinning = true
                        motion.drag(to: value.location, in: geo.size)
                    }
                    .onEnded { _ in
                        motion.letGo()
                        spinning = false
                    }
            )
        }
    }

    private func scene(_ time: Double, in size: CGSize) -> some View {
        motion.step(time, sun: sun, planets: planets, in: size, lifted: stage.wanted ? stage.liftedID : nil, still: reduceMotion)
        let kick = beatKick()
        let spots = motion.spots
        return ZStack(alignment: .topLeading) {
            ForEach([sun] + planets) { planet in
                cover(planet, spots[planet.id] ?? GalaxyMotion.Spot(x: 0, y: 0, size: planet.size), time: time, kick: kick)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background {
            GalaxySky(time: reduceMotion ? 0 : time, angle: motion.angle, kick: kick, spill: spill,
                      field: size, glows: glows(spots), still: reduceMotion,
                      core: ArtworkCache.tint(for: sun.song))
                .frame(width: size.width, height: size.height + spill * 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func cover(_ planet: Planet, _ spot: GalaxyMotion.Spot, time: Double, kick: Double) -> some View {
        let isSun = planet.id == sun.id
        let isCurrent = player.current?.id == planet.id
        let turning = isCurrent && player.isPlaying && !reduceMotion
        let width = max(spot.size, 90)
        let scale: CGFloat = isSun ? 1 + CGFloat(kick) * 0.045 : spot.scale
        let index = planets.firstIndex { $0.id == planet.id } ?? 0
        return FloatingSong(
            song: planet.song, size: spot.size, disc: planet.disc, note: planet.note,
            spin: turning ? time * 60 : 0, isCurrent: isCurrent, appeared: appeared, delay: Double(index) * 0.07
        ) {
            if !motion.justSpun { play(planet.song) }
        }
        .environment(stage)
        .scaleEffect(scale, anchor: .top)
        .offset(x: spot.x - width / 2, y: spot.y - spot.size / 2 * scale)
        .zIndex(isSun ? 2 : (spot.front ? 3 : 1))
        .transition(.opacity)
    }

    private func glows(_ spots: [UUID: GalaxyMotion.Spot]) -> [GalaxySky.Glow] {
        planets.compactMap { planet in
            guard let spot = spots[planet.id] else { return nil }
            return GalaxySky.Glow(center: CGPoint(x: spot.x, y: spot.y), radius: spot.size * 0.95 * spot.scale,
                                  color: ArtworkCache.tint(for: planet.song), strength: planet.shine)
        }
    }

    /// 1 right on a beat, then quickly down. Only once the app knows where this song's beats are.
    private func beatKick() -> Double {
        guard !reduceMotion, player.isPlaying, let grid = player.dj.grid, grid.beat > 0 else { return 0 }
        return exp(-grid.into(player.position()) / grid.beat * 4.5)
    }
}

/// Stars, clouds, stardust and the sun's glow.
struct GalaxySky: View {
    struct Glow {
        let center: CGPoint
        let radius: CGFloat
        let color: Color
        let strength: Double
    }

    let time: Double
    let angle: Double
    let kick: Double
    let spill: CGFloat
    let field: CGSize
    let glows: [Glow]
    let still: Bool
    /// The light around the sun: the color of the cover in the middle.
    var core = Theme.accent

    private struct Star { let x: Double, y: Double, size: Double, group: Int }
    private struct Dust { let far: Double, turn: Double, size: Double, color: Int, level: Int }
    private static let colors = [Theme.accent, Color(hex: 0xC9B6FF), Color(hex: 0xF2A7C3), Theme.warm, Theme.text]

    private static let stars: [Star] = {
        var rng = SeededRNG(seed: 7)
        return (0..<150).map { i in
            let big = Double.random(in: 0...1, using: &rng)
            return Star(x: Double.random(in: 0...1, using: &rng), y: Double.random(in: 0...1, using: &rng),
                        size: 0.8 + big * big * 2.6, group: i % 5)
        }
    }()

    private static let dust: [Dust] = {
        var rng = SeededRNG(seed: 11)
        return (0..<460).map { i in
            let far = 0.3 + pow(Double.random(in: 0...1, using: &rng), 0.8)
            let arm = Double(i % 2) * Double.pi
            let loose = Double.random(in: -0.5...0.5, using: &rng) * Double.random(in: 0.5...1.4, using: &rng)
            return Dust(far: far, turn: arm + far * 3.4 + loose, size: Double.random(in: 0.8...2.6, using: &rng),
                        color: Int.random(in: 0..<5, using: &rng), level: Int.random(in: 0..<3, using: &rng))
        }
    }()

    var body: some View {
        Canvas { context, size in
            let inside = GalaxyMotion.center(in: field)
            let middle = CGPoint(x: inside.x, y: inside.y + spill)
            let radius = GalaxyMotion.radius(in: field)
            clouds(context, size, middle)
            starlight(context, size)
            stardust(context, middle, radius)
            let orbit = CGRect(x: middle.x - radius.width, y: middle.y - radius.height, width: radius.width * 2, height: radius.height * 2)
            context.stroke(Path(ellipseIn: orbit), with: .color(Color(hex: 0xC9B6FF).opacity(0.16)), lineWidth: 1)
            let breath = still ? 0 : sin(time * 0.9) * 5
            glow(context, middle, CGFloat(138 + breath + kick * 34), core, 0.62 + kick * 0.3)
            for g in glows { glow(context, CGPoint(x: g.center.x, y: g.center.y + spill), g.radius, g.color, g.strength) }
            if !still { shootingStar(context, middle) }
        }
    }

    private func glow(_ context: GraphicsContext, _ center: CGPoint, _ radius: CGFloat, _ color: Color, _ strength: Double) {
        let box = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let fade = Gradient(colors: [color.opacity(strength), color.opacity(0)])
        context.fill(Path(ellipseIn: box), with: .radialGradient(fade, center: center, startRadius: 0, endRadius: radius))
    }

    private func clouds(_ context: GraphicsContext, _ size: CGSize, _ middle: CGPoint) {
        let a = CGPoint(x: size.width * 0.15 + CGFloat(sin(time / 9)) * 22, y: middle.y - 165)
        let b = CGPoint(x: size.width * 0.88 + CGFloat(cos(time / 11)) * 20, y: middle.y + 160)
        let c = CGPoint(x: size.width * 0.85, y: middle.y - 340 + CGFloat(sin(time / 8)) * 14)
        glow(context, a, 230, Color(hex: 0x703ED6), 0.34)
        glow(context, b, 240, Color(hex: 0xBA408E), 0.26)
        glow(context, c, 190, Color(hex: 0x3E54CE), 0.24)
    }

    /// Stars twinkle in five groups, so each group is one quick drawing.
    private func starlight(_ context: GraphicsContext, _ size: CGSize) {
        var groups = [Path](repeating: Path(), count: 5)
        for s in Self.stars {
            groups[s.group].addEllipse(in: CGRect(x: s.x * size.width, y: s.y * size.height, width: s.size, height: s.size))
        }
        for (i, path) in groups.enumerated() {
            let wave = 0.5 + 0.5 * sin(time * (0.6 + Double(i) * 0.37) + Double(i) * 1.7)
            context.fill(path, with: .color(Theme.text.opacity(0.3 + 0.5 * wave)))
        }
    }

    private func stardust(_ context: GraphicsContext, _ middle: CGPoint, _ radius: CGSize) {
        var groups = [Path](repeating: Path(), count: 15)
        for p in Self.dust {
            let turn = p.turn + angle * 1.5
            let x = middle.x + CGFloat(cos(turn) * p.far * 1.28) * radius.width
            let y = middle.y + CGFloat(sin(turn) * p.far * 1.2) * radius.height
            groups[p.color * 3 + p.level].addRect(CGRect(x: x, y: y, width: p.size, height: p.size))
        }
        for (i, path) in groups.enumerated() {
            context.fill(path, with: .color(Self.colors[i / 3].opacity(0.22 + Double(i % 3) * 0.24)))
        }
    }

    /// One every seven seconds.
    private func shootingStar(_ context: GraphicsContext, _ middle: CGPoint) {
        let turn = (time / 7).rounded(.down)
        let part = (time - turn * 7) / 0.9
        guard part < 1 else { return }
        let x = 40 + (turn * 97).truncatingRemainder(dividingBy: 230) + part * 170
        let y = Double(middle.y) - 225 + (turn * 61).truncatingRemainder(dividingBy: 120) + part * 85
        let head = CGPoint(x: x, y: y), tail = CGPoint(x: x - 62, y: y - 31)
        var line = Path()
        line.move(to: tail)
        line.addLine(to: head)
        let fade = Gradient(colors: [Theme.text.opacity(0), Theme.text.opacity(sin(part * Double.pi))])
        context.stroke(line, with: .linearGradient(fade, startPoint: tail, endPoint: head), lineWidth: 1.8)
    }
}

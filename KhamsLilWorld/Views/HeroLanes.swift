import SwiftUI

/// Guitar Hero mode: chords slide toward you, and you change when one reaches the line.
struct HeroLanes: View {
    struct Block: Equatable {
        let start: Double
        let end: Double
        let chord: Int
    }

    let blocks: [Block]
    /// Every chord in the song, in the order they first show up.
    let chords: [Int]

    @Environment(Player.self) private var player
    private static let colors = [Theme.accent, Theme.warm, Color(hex: 0x7CE0C3), Color(hex: 0xF2A7C3), Color(hex: 0x8FD3FF), Color(hex: 0xE9E2FF)]

    private var lanes: Int { max(1, min(6, chords.count)) }
    private func lane(_ chord: Int) -> Int { (chords.firstIndex(of: chord) ?? 0) % lanes }

    var body: some View {
        TimelineView(.animation(paused: !player.isPlaying)) { _ in
            let now = player.position()
            let beat = max(0.2, player.dj.grid?.beat ?? player.beatSeconds)
            let first = player.dj.grid?.first
            Canvas { context, size in
                draw(context, Road(size: size, lanes: lanes, now: now, ahead: beat * 12), beat: beat, first: first)
            }
        }
        .background(Color(hex: 0x130B23))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chords sliding toward you. Change when one reaches the line.")
    }

    /// Turns a moment in the song into a place on the road. Far away things are small and slow.
    private struct Road {
        let size: CGSize
        let lanes: Int
        let now: Double
        let ahead: Double
        var line: CGFloat { size.height - 46 }

        func depth(_ time: Double) -> CGFloat {
            let z = max(-0.06, min(1, (time - now) / ahead))
            return CGFloat((1 - 1 / (1 + 2.4 * z)) / (1 - 1 / 3.4))
        }
        func y(_ k: CGFloat) -> CGFloat { line - (line - 8) * k }
        func x(_ lane: Int, _ k: CGFloat) -> CGFloat {
            let wide = size.width / CGFloat(lanes)
            return size.width / 2 + (CGFloat(lane) - CGFloat(lanes) / 2) * wide * (1 - 0.62 * k)
        }
        func slab(_ lane: Int, _ a: CGFloat, _ b: CGFloat) -> Path {
            let pad: CGFloat = 5
            var p = Path()
            p.move(to: CGPoint(x: x(lane, a) + pad, y: y(a)))
            p.addLine(to: CGPoint(x: x(lane + 1, a) - pad, y: y(a)))
            p.addLine(to: CGPoint(x: x(lane + 1, b) - pad * 0.4, y: y(b)))
            p.addLine(to: CGPoint(x: x(lane, b) + pad * 0.4, y: y(b)))
            p.closeSubpath()
            return p
        }
    }

    private func draw(_ context: GraphicsContext, _ road: Road, beat: Double, first: Double?) {
        for i in 0...road.lanes {
            var edge = Path()
            edge.move(to: CGPoint(x: road.x(i, 0), y: road.y(0)))
            edge.addLine(to: CGPoint(x: road.x(i, 1), y: road.y(1)))
            context.stroke(edge, with: .color(Color(hex: 0x3A2A5C)), lineWidth: 1)
        }
        if let first { beatLines(context, road, beat: beat, first: first) }

        let seen = blocks.filter { $0.end > road.now && $0.start < road.now + road.ahead }
        // Far ones first, so close ones end up on top.
        for block in seen.reversed() { draw(block, context, road) }

        context.fill(Path(CGRect(x: 0, y: road.line - 1.5, width: road.size.width, height: 3)), with: .color(Theme.text))
        feet(context, road, seen: seen)
    }

    private func beatLines(_ context: GraphicsContext, _ road: Road, beat: Double, first: Double) {
        var time = first + ((road.now - first) / beat).rounded(.up) * beat
        while time < road.now + road.ahead {
            let k = road.depth(time)
            var line = Path()
            line.move(to: CGPoint(x: road.x(0, k), y: road.y(k)))
            line.addLine(to: CGPoint(x: road.x(road.lanes, k), y: road.y(k)))
            context.stroke(line, with: .color(Theme.text.opacity(0.14)), lineWidth: 1)
            time += beat
        }
    }

    private func draw(_ block: Block, _ context: GraphicsContext, _ road: Road) {
        let on = block.start <= road.now
        let a = road.depth(max(block.start, road.now))
        let b = road.depth(min(block.end - 0.08, road.now + road.ahead))
        guard b > a else { return }
        let spot = lane(block.chord), color = Self.colors[spot]
        context.fill(road.slab(spot, a, b), with: .color(color.opacity(on ? 0.95 : 0.42)))
        guard !on else { return }
        // The front edge carries the name.
        let front = min(b, a + 0.035)
        context.fill(road.slab(spot, a, front), with: .color(color))
        let size = (road.lanes > 4 ? 22 : 30) * (1 - 0.62 * a)
        let middle = (road.x(spot, a) + road.x(spot + 1, a)) / 2
        let at = CGPoint(x: middle, y: max(size * 1.2, road.y(front) - 2))
        var shaded = context
        shaded.addFilter(.shadow(color: Color(hex: 0x130B23), radius: 3))
        shaded.draw(Text(GuitarShape.name(block.chord)).font(Theme.figure(size)).foregroundStyle(Theme.text), at: at, anchor: .bottom)
    }

    /// The names under the line. With more chords than lanes, each lane shows the one it needs next.
    private func feet(_ context: GraphicsContext, _ road: Road, seen: [Block]) {
        let current = seen.first { $0.start <= road.now }
        for i in 0..<road.lanes {
            let coming = seen.first { lane($0.chord) == i }
            let chord: Int? = coming?.chord ?? (i < chords.count ? chords[i] : nil)
            let on = current.map { lane($0.chord) == i } ?? false
            if on, let current {
                let flash = max(0, 1 - (road.now - current.start) / 0.35)
                let box = CGRect(x: road.x(i, 0) + 4, y: road.line + 3, width: road.size.width / CGFloat(road.lanes) - 8, height: 43)
                context.fill(Path(box), with: .color(Self.colors[i].opacity(0.28 + 0.6 * flash)))
            }
            guard let chord else { continue }
            let name = Text(GuitarShape.name(chord)).font(Theme.figure(road.lanes > 4 ? 18 : 24))
                .foregroundStyle(on ? Color.white : Theme.secondary)
            context.draw(name, at: CGPoint(x: (road.x(i, 0) + road.x(i + 1, 0)) / 2, y: road.line + 24))
        }
    }
}

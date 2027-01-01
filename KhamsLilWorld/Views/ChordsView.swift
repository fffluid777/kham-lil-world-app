import SwiftUI

/// Play along on guitar: the chord to hold now, the one coming up, and every chord in the song.
struct ChordsView: View {
    let song: Song
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("useCapo") private var useCapo = true
    @AppStorage("guitarHero") private var hero = false

    private enum Phase: Equatable { case listening, ready(SongChords), none }
    @State private var phase: Phase = .listening

    var body: some View {
        Group {
            switch phase {
            case .listening:
                VStack(spacing: 14) {
                    ProgressView().tint(Theme.accent)
                    Text("Listening for the chords…").font(.subheadline).foregroundStyle(Theme.secondary)
                }
            case .ready(let chords):
                GeometryReader { geo in ready(chords, size: geo.size) }
            case .none:
                VStack(spacing: 8) {
                    Text("No clear chords").font(Theme.display(22)).foregroundStyle(Theme.text)
                    Text("This one doesn't have enough notes ringing to tell.")
                        .font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: song.id) { await load() }
    }

    private func load() async {
        if let saved = ChordStore.saved(song.id) { phase = .ready(saved); return }
        phase = .listening
        let url = song.fileURL, id = song.id
        let found = await Task.detached(priority: .userInitiated) { ChordFinder.find(in: url) }.value
        if let found { ChordStore.save(found, id: id) }
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) { phase = found.map { .ready($0) } ?? .none }
    }

    private func ready(_ chords: SongChords, size: CGSize) -> some View {
        let pitch = Int(player.pitch.rounded())
        let best = GuitarShape.bestCapo(for: chords.spans, end: song.duration, pitch: pitch)
        let capo = useCapo ? best : 0
        let shift = pitch - capo
        let index = chords.spans.lastIndex { $0.start <= player.currentTime + 0.1 } ?? 0
        let now = GuitarShape.move(chords.spans[index].chord, by: shift)
        let coming = chords.spans.dropFirst(index + 1).first { $0.chord >= 0 }
        let all = inOrder(chords, shift: shift)
        // The picture takes whatever the strip and the capo row leave.
        let height = max(120, min(size.height - 216, 250))

        return VStack(spacing: 14) {
            if hero {
                HeroLanes(blocks: blocks(chords, shift: shift), chords: all)
                    .frame(height: height + 46)
                    .transition(.opacity)
            } else {
                HStack(alignment: .center, spacing: 18) {
                    VStack(spacing: 6) {
                        Text(GuitarShape.name(now))
                            .font(Theme.figure(40)).foregroundStyle(Theme.text)
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: now)
                        ChordPicture(shape: now < 0 ? nil : GuitarShape.easiest(now), big: true)
                            .frame(width: height * 0.72, height: height - 54)
                    }
                    next(coming, shift: shift)
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)

                countdown(from: chords.spans[index].start, to: coming?.start)
            }

            capoRow(best: best, capo: capo, tuning: chords.tuning)

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(all, id: \.self) { chord in
                            Button { jump(to: chord, chords, shift: shift) } label: { card(chord, on: chord == now) }
                                .buttonStyle(BounceStyle(scale: 0.86))
                                .accessibilityLabel("\(GuitarShape.name(chord)), jump to it")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: now) { _, chord in
                    withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.85)) { proxy.scrollTo(chord, anchor: .center) }
                }
            }
            .frame(height: 96)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func blocks(_ chords: SongChords, shift: Int) -> [HeroLanes.Block] {
        let spans = chords.spans
        return spans.indices.compactMap { i in
            guard spans[i].chord >= 0 else { return nil }
            let end = i + 1 < spans.count ? spans[i + 1].start : max(song.duration, spans[i].start + 1)
            return HeroLanes.Block(start: spans[i].start, end: end, chord: GuitarShape.move(spans[i].chord, by: shift))
        }
    }

    private var heroButton: some View {
        Button {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { hero.toggle() }
        } label: {
            Text("Guitar Hero")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).frame(height: 40)
                .foregroundStyle(hero ? Theme.background : Theme.text)
                .background(Capsule().fill(hero ? Theme.accent : Color(hex: 0x2B1D48)))
        }
        .buttonStyle(BounceStyle())
        .accessibilityAddTraits(hero ? .isSelected : [])
        .accessibilityHint("Chords slide toward you in time with the song")
    }

    private func next(_ span: ChordSpan?, shift: Int) -> some View {
        let chord = span.map { GuitarShape.move($0.chord, by: shift) }
        return VStack(spacing: 6) {
            Text("Next").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
            Text(chord.map(GuitarShape.name) ?? "–").font(Theme.figure(32)).foregroundStyle(Theme.accent)
            ChordPicture(shape: chord.map(GuitarShape.easiest), big: false).frame(width: 78, height: 88)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next chord \(chord.map(GuitarShape.name) ?? "none")")
    }

    /// Fills up until it's time to change chords, with the beats counted down. No need to read the clock.
    private func countdown(from start: Double, to end: Double?) -> some View {
        let beat = player.dj.grid?.beat ?? player.beatSeconds
        let left = max(0, (end ?? player.duration) - player.currentTime)
        let whole = max(0.1, (end ?? player.duration) - start)
        let full = max(0, min(1, 1 - left / whole))
        let beats = max(1, Int((left / beat - 0.05).rounded(.up)))
        let soon = end != nil && left <= beat
        return HStack(spacing: 12) {
            GeometryReader { geo in
                Capsule().fill(Color(hex: 0x2B1D48))
                    .overlay(alignment: .leading) {
                        Capsule().fill(soon ? Theme.warm : Theme.accent)
                            .frame(width: max(geo.size.height, geo.size.width * full))
                            .animation(full < 0.05 ? nil : .linear(duration: 0.12), value: full)
                    }
                    .clipShape(Capsule())
            }
            .frame(height: 22)
            Text(end == nil ? "–" : "\(beats)")
                .font(Theme.figure(26)).monospacedDigit()
                .foregroundStyle(soon ? Theme.warm : Theme.text)
                .contentTransition(.numericText(countsDown: true))
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: beats)
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(end == nil ? "Last chord" : "Change in \(beats) beats")
    }

    private func capoRow(best: Int, capo: Int, tuning: Double) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                heroButton
                if best > 0 {
                    Button {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { useCapo.toggle() }
                    } label: {
                        Text(useCapo ? "Capo on fret \(best)" : "No capo")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18).frame(height: 40)
                            .foregroundStyle(useCapo ? Theme.background : Theme.text)
                            .background(Capsule().fill(useCapo ? Theme.warm : Color(hex: 0x2B1D48)))
                    }
                    .buttonStyle(BounceStyle())
                    .accessibilityHint("Switches between the easiest chords with a capo and the chords without one")
                } else {
                    Text("No capo needed").font(.subheadline).foregroundStyle(Theme.secondary).frame(height: 40)
                }
            }
            if abs(tuning) > 0.2 {
                Text("This recording is tuned a little \(tuning > 0 ? "high" : "low"), so your guitar may sound slightly off.")
                    .font(.caption2).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            }
        }
    }

    private func card(_ chord: Int, on: Bool) -> some View {
        VStack(spacing: 4) {
            Text(GuitarShape.name(chord)).font(.subheadline.weight(.heavy)).foregroundStyle(on ? Theme.background : Theme.text)
            ChordPicture(shape: GuitarShape.easiest(chord), big: false, ink: on ? Theme.background : Theme.text,
                         dot: on ? Theme.background : Theme.accent)
                .frame(width: 50, height: 56)
        }
        .frame(width: 74, height: 92)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? Theme.accent : Color(hex: 0x2B1D48)))
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: on)
    }

    private func inOrder(_ chords: SongChords, shift: Int) -> [Int] {
        var seen: [Int] = []
        for span in chords.spans where span.chord >= 0 {
            let chord = GuitarShape.move(span.chord, by: shift)
            if !seen.contains(chord) { seen.append(chord) }
        }
        return seen
    }

    /// The next time this chord comes around, or the first time if it's behind us.
    private func jump(to chord: Int, _ chords: SongChords, shift: Int) {
        let hits = chords.spans.filter { $0.chord >= 0 && GuitarShape.move($0.chord, by: shift) == chord }
        if let hit = hits.first(where: { $0.start > player.currentTime + 0.5 }) ?? hits.first { player.seek(to: hit.start) }
    }
}

/// A chord box: strings, frets, and where each finger goes. Fingers slide to their new spots when the chord changes.
struct ChordPicture: View {
    let shape: GuitarShape?
    let big: Bool
    var ink: Color = Theme.text
    var dot: Color = Theme.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let rows = 4

    var body: some View {
        GeometryReader { geo in
            let top: CGFloat = big ? 24 : 11
            let side: CGFloat = big ? 16 : 6
            let gap = (geo.size.width - side * 2) / 5
            let fret = (geo.size.height - top - 2) / CGFloat(rows)
            ZStack(alignment: .topLeading) {
                grid(top: top, side: side, gap: gap, fret: fret)
                if let shape {
                    marks(shape, top: top, side: side, gap: gap)
                    ForEach(1...4, id: \.self) { finger in
                        fingerDot(finger, shape, top: top, side: side, gap: gap, fret: fret)
                    }
                    if shape.firstFret > 1 {
                        Text("\(shape.firstFret)").font(.system(size: big ? 14 : 8, weight: .bold)).foregroundStyle(ink)
                            .position(x: side / 2 - (big ? 2 : 1), y: top + fret / 2)
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.68), value: shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func grid(top: CGFloat, side: CGFloat, gap: CGFloat, fret: CGFloat) -> some View {
        let nut = (shape?.firstFret ?? 1) == 1
        return ZStack(alignment: .topLeading) {
            Path { p in
                for s in 0..<6 {
                    let x = side + CGFloat(s) * gap
                    p.move(to: CGPoint(x: x, y: top))
                    p.addLine(to: CGPoint(x: x, y: top + fret * CGFloat(rows)))
                }
                for r in 0...rows {
                    let y = top + fret * CGFloat(r)
                    p.move(to: CGPoint(x: side, y: y))
                    p.addLine(to: CGPoint(x: side + gap * 5, y: y))
                }
            }
            .stroke(ink.opacity(0.4), lineWidth: big ? 1.5 : 0.8)
            Capsule().fill(ink.opacity(nut ? 1 : 0))
                .frame(width: gap * 5 + (big ? 6 : 2), height: big ? 6 : 3)
                .position(x: side + gap * 2.5, y: top)
        }
    }

    /// Open and unplayed strings, above the box.
    private func marks(_ shape: GuitarShape, top: CGFloat, side: CGFloat, gap: CGFloat) -> some View {
        ForEach(0..<6, id: \.self) { s in
            let f = shape.frets[s]
            Group {
                if f == 0 {
                    Circle().stroke(ink, lineWidth: big ? 2 : 1).frame(width: big ? 11 : 4.5, height: big ? 11 : 4.5)
                } else if f < 0 {
                    Image(systemName: "xmark").font(.system(size: big ? 11 : 5, weight: .bold)).foregroundStyle(ink.opacity(0.6))
                }
            }
            .position(x: side + CGFloat(s) * gap, y: big ? 9 : 4)
        }
    }

    private func fingerDot(_ finger: Int, _ shape: GuitarShape, top: CGFloat, side: CGFloat, gap: CGFloat, fret: CGFloat) -> some View {
        let strings = (0..<6).filter { shape.fingers[$0] == finger }
        let used = !strings.isEmpty
        let first = CGFloat(strings.first ?? finger), last = CGFloat(strings.last ?? finger)
        let row = CGFloat(strings.first.map { shape.frets[$0] - shape.firstFret } ?? 0)
        let size: CGFloat = min(gap * 0.92, fret * 0.82)
        let width: CGFloat = size + (last - first) * gap
        let x: CGFloat = side + (first + last) / 2 * gap
        let y: CGFloat = top + (row + 0.5) * fret
        // One finger across several strings is drawn as one long bar.
        return Capsule().fill(dot)
            .overlay {
                if big { Text("\(finger)").font(.system(size: size * 0.6, weight: .heavy, design: .rounded)).foregroundStyle(Theme.background) }
            }
            .frame(width: width, height: size)
            .scaleEffect(used ? 1 : 0.1)
            .opacity(used ? 1 : 0)
            .position(x: x, y: y)
    }

    private var spoken: String {
        guard let shape else { return "No chord" }
        let names = ["low E", "A", "D", "G", "B", "high E"]
        let parts = (0..<6).map { s -> String in
            switch shape.frets[s] {
            case ..<0: return "\(names[s]) not played"
            case 0: return "\(names[s]) open"
            default: return "\(names[s]) fret \(shape.frets[s]) finger \(shape.fingers[s])"
            }
        }
        return "\(shape.name): " + parts.joined(separator: ", ")
    }
}

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct HomeView: View {
    let stage: Stage
    var openLibrary: () -> Void
    var openWrapped: () -> Void
    var openDJ: () -> Void

    @Environment(Player.self) private var player
    @Environment(DJ.self) private var dj
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Song.addedAt, order: .reverse) private var songs: [Song]

    @State private var filter: Filter = .forYou
    @State private var showImporter = false
    @State private var appeared = false
    @State private var shuffleSeed = 0
    @State private var opens = 0
    @Namespace private var space

    enum Filter: String, CaseIterable {
        case forYou = "For you", mostPlayed = "Most played", new = "New"
    }

    /// Where each floating song sits, as fractions of the field, plus its size and shape.
    private struct Slot { let x: CGFloat; let y: CGFloat; let size: CGFloat; let disc: Bool; let period: Double; let phase: Double }
    private let slots: [Slot] = [
        Slot(x: 0.05, y: 0.02, size: 140, disc: true, period: 7, phase: 0),
        Slot(x: 0.53, y: 0.00, size: 98, disc: false, period: 8, phase: 1.2),
        Slot(x: 0.75, y: 0.35, size: 82, disc: false, period: 6.5, phase: 2.1),
        Slot(x: 0.45, y: 0.34, size: 92, disc: true, period: 9, phase: 0.6),
        Slot(x: 0.06, y: 0.43, size: 112, disc: false, period: 8.5, phase: 3.0),
        Slot(x: 0.75, y: 0.65, size: 76, disc: true, period: 7.5, phase: 1.7),
        Slot(x: 0.41, y: 0.63, size: 96, disc: false, period: 10, phase: 2.6),
        Slot(x: 0.10, y: 0.77, size: 70, disc: true, period: 6, phase: 0.9)
    ]

    /// Everything in the order this filter plays it. The first few float.
    private var ordered: [Song] {
        let list: [Song]
        switch filter {
        case .forYou:
            var rng = SeededRNG(seed: UInt64(shuffleSeed + songs.count))
            list = songs.shuffled(using: &rng)
        case .mostPlayed:
            list = songs.sorted { $0.secondsListened > $1.secondsListened }
        case .new:
            list = songs
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            chips
            if songs.isEmpty {
                emptyState
            } else {
                floatingField
                askDJ
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, player.current == nil ? 8 : 84)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task {
                    await MusicImporter.importPicked(urls, into: context)
                    await dj.studyLibrary()
                }
            }
        }
        .onAppear { appeared = true }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("kham's lil world")
                    .font(Theme.display(28))
                    .foregroundStyle(Theme.text)
                Text(songs.isEmpty ? "Your world is empty. Add some songs." : "Tap anything floating to play it")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            }
            Spacer()
            Button { showImporter = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Theme.surface))
                    .overlay(Circle().stroke(Theme.accent, lineWidth: 1.5))
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Add songs")
            Button(action: openLibrary) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Theme.surface))
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Library")
        }
        .foregroundStyle(Theme.text)
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            chipRow.padding(.vertical, 1)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var chipRow: some View {
        HStack(spacing: 8) {
            ForEach(Filter.allCases, id: \.self) { f in
                Button {
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) {
                        filter = f
                        if f == .forYou { shuffleSeed += 1 }
                    }
                } label: {
                    Text(f.rawValue)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .foregroundStyle(filter == f ? Theme.background : Theme.text)
                        .background {
                            // One purple pill that slides between the choices.
                            if filter == f { Capsule().fill(Theme.accent).matchedGeometryEffect(id: "chip", in: space) }
                        }
                        .overlay(Capsule().stroke(filter == f ? Theme.accent : Theme.line, lineWidth: 1))
                }
                .buttonStyle(BounceStyle())
            }
            Button { opens += 1; openWrapped() } label: {
                Label("Wrapped", systemImage: "sparkles")
                    .symbolEffect(.bounce, value: opens)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .foregroundStyle(Theme.background)
                    .background(Capsule().fill(Theme.warm))
            }
            .buttonStyle(BounceStyle())
        }
    }

    private var askDJ: some View {
        Button(action: openDJ) {
            HStack(spacing: 12) {
                DJBlob(color: dj.persona.color, talking: dj.isTalking).frame(width: 46, height: 46)
                Text(dj.isOn ? "\(dj.persona.name) is on the decks" : "Ask \(dj.persona.name) for a vibe")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 8)
            .frame(height: 58)
            .background(Capsule().fill(Theme.surface))
            .contentShape(Capsule())
        }
        .buttonStyle(BounceStyle(scale: 0.95))
        .accessibilityLabel("Open your DJ")
    }

    private var floatingField: some View {
        GeometryReader { geo in
            let all = ordered
            let list = Array(all.prefix(slots.count))
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || stage.covered)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack(alignment: .topLeading) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, song in
                        let slot = slots[i]
                        FloatingSong(
                            song: song,
                            size: slot.size,
                            disc: slot.disc,
                            drift: reduceMotion ? .zero : CGSize(
                                width: sin(t * 2 * .pi / slot.period + slot.phase) * 7,
                                height: cos(t * 2 * .pi / slot.period + slot.phase) * 11
                            ),
                            spin: (reduceMotion || player.current?.id != song.id || !player.isPlaying) ? 0 : t * 60,
                            isCurrent: player.current?.id == song.id,
                            appeared: appeared,
                            delay: Double(i) * 0.07
                        ) {
                            stage.open(song.id)
                            player.play(song, in: all)
                        }
                        .environment(stage)
                        .offset(push(i, of: list, in: geo.size))
                        .animation(.spring(response: 0.6, dampingFraction: 0.6), value: stage.wanted)
                        .offset(x: slot.x * geo.size.width, y: slot.y * geo.size.height)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if songs.count > slots.count {
                Button(action: openLibrary) {
                    Text("+\(songs.count - slots.count) more")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Capsule().fill(Theme.surface))
                        .foregroundStyle(Theme.text)
                }
                .buttonStyle(BounceStyle())
            }
        }
    }

    /// When a cover takes off, the others get shoved out of its way.
    private func push(_ i: Int, of shown: [Song], in field: CGSize) -> CGSize {
        guard !reduceMotion, stage.wanted, stage.source == .home, let lifted = stage.liftedID,
              let from = shown.firstIndex(where: { $0.id == lifted }), from != i, slots.indices.contains(from) else { return .zero }
        func middle(_ s: Slot) -> CGPoint { CGPoint(x: s.x * field.width + s.size / 2, y: s.y * field.height + s.size / 2) }
        let a = middle(slots[from]), b = middle(slots[i])
        let dx = b.x - a.x, dy = b.y - a.y
        let distance = max(40, hypot(dx, dy))
        let force = 9000 / distance
        return CGSize(width: dx / distance * force, height: dy / distance * force)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("Start your lil world")
                .font(Theme.display(30))
                .foregroundStyle(Theme.text)
            Text("Add songs from Files, or from your PC: plug in your iPhone, open the Apple Devices app, go to Files, and drop songs on kham's lil world.")
                .font(.body)
                .foregroundStyle(Theme.secondary)
            Button { showImporter = true } label: {
                Text("Add songs")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Theme.accent))
                    .foregroundStyle(Theme.background)
            }
            .buttonStyle(BounceStyle(scale: 0.95))
            Spacer()
        }
    }
}

/// One record or cover drifting in the home field.
struct FloatingSong: View {
    let song: Song
    let size: CGFloat
    let disc: Bool
    let drift: CGSize
    let spin: Double
    let isCurrent: Bool
    let appeared: Bool
    let delay: Double
    let action: () -> Void
    @Environment(Stage.self) private var stage

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ArtworkView(song: song, size: size, disc: disc, spin: spin)
                    .overlay { ring }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        stage.covers[song.id] = Stage.Cover(rect: $0, disc: disc)
                    }
                    // While it's in the air, its spot stays empty.
                    .opacity(stage.flying && stage.liftedID == song.id ? 0 : 1)
                Text(song.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.caption2)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            .frame(width: max(size, 90))
        }
        .buttonStyle(BounceStyle(scale: 0.86, ripple: false))
        .accessibilityLabel("Play \(song.title) by \(song.artist)")
        .scaleEffect(appeared ? 1 : 0.3)
        .opacity(appeared ? 1 : 0)
        .rotationEffect(.degrees(appeared ? 0 : -25))
        .animation(.spring(response: 0.7, dampingFraction: 0.6).delay(delay), value: appeared)
        .offset(drift)
        .onDisappear { stage.covers[song.id] = nil }
    }

    @ViewBuilder private var ring: some View {
        if isCurrent {
            if disc {
                Circle().stroke(Theme.accent, lineWidth: 2).padding(-5)
            } else {
                RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                    .stroke(Theme.accent, lineWidth: 2)
                    .padding(-5)
            }
        }
    }
}

/// Repeatable shuffle so "For you" doesn't reshuffle on every redraw.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

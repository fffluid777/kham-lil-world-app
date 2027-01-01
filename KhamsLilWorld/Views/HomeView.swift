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

    private static let shown = 8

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
            if !songs.isEmpty { chips }
            if songs.isEmpty {
                emptyState
            } else {
                galaxy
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
        HStack(alignment: .center, spacing: 10) {
            Button { opens += 1; openWrapped() } label: {
                MyPicture(place: .profile)
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Theme.accent, lineWidth: 1.5))
                    .shadow(color: Theme.accent.opacity(0.55), radius: 8)
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("You. Opens your Wrapped")
            VStack(alignment: .leading, spacing: 2) {
                // On two lines, because the letters are wide.
                Text("kham's\nlil world")
                    .font(Theme.display(22))
                    .lineSpacing(-3)
                    .lineLimit(2)
                    .foregroundStyle(Theme.text)
                    .accessibilityLabel("kham's lil world")
                Text(greeting)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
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

    @ViewBuilder private var galaxy: some View {
        let all = ordered
        if let sun = songs.first(where: { $0.id == player.current?.id }) ?? all.first {
            let others = Array(all.filter { $0.id != sun.id }.prefix(Self.shown - 1))
            GalaxyField(
                sun: Planet(song: sun, size: 124, disc: true, note: note(sun), shine: 1),
                planets: planets(others),
                stage: stage,
                appeared: appeared
            ) { song in
                stage.open(song.id)
                player.play(song, in: all)
            }
            .overlay(alignment: .bottomTrailing) {
                if songs.count > Self.shown { more.padding(.trailing, 20) }
            }
            // Edge to edge, with the sky behind the buttons.
            .padding(.horizontal, -20)
            .zIndex(-1)
        }
    }

    private func planets(_ list: [Song]) -> [Planet] {
        let most = list.map(\.secondsListened).max() ?? 0
        return list.enumerated().map { i, song in planet(song, at: i, most: most) }
    }

    private var more: some View {
        Button(action: openLibrary) {
            Text("+\(songs.count - Self.shown) more")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(Theme.surface))
                .foregroundStyle(Theme.text)
        }
        .buttonStyle(BounceStyle())
    }

    /// Songs you play more are bigger and brighter in Most played. New ones lead in New.
    private func planet(_ song: Song, at i: Int, most: Double) -> Planet {
        let mixed: [CGFloat] = [70, 62, 72, 66, 60, 68, 58]
        var size = mixed[i % mixed.count], shine = 0.42
        switch filter {
        case .forYou: break
        case .mostPlayed:
            let share = most > 0 ? song.secondsListened / most : 0
            size = 52 + CGFloat(share) * 30
            shine = 0.15 + share * 0.6
        case .new:
            size = 78 - CGFloat(i) * 3.5
            shine = 0.6 - Double(i) * 0.06
        }
        // A song keeps its shape wherever it floats.
        let disc = (songs.firstIndex { $0.id == song.id } ?? i) % 2 == 1
        return Planet(song: song, size: size, disc: disc, note: note(song), shine: shine)
    }

    private func note(_ song: Song) -> String {
        guard filter == .mostPlayed else { return song.artist }
        return "\(song.playCount) \(song.playCount == 1 ? "play" : "plays")"
    }

    private var greeting: String {
        if songs.isEmpty { return "Nothing here yet." }
        switch Calendar.current.component(.hour, from: Date()) {
        case ..<5, 23...: return "Up late, Kham?"
        case ..<12: return "Morning, Kham."
        case ..<18: return "Hey, Kham."
        default: return "Evening, Kham."
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            EmptyWorld(covered: stage.covered) { showImporter = true }
                // Edge to edge, with the sky behind the words.
                .padding(.horizontal, -20)
                .zIndex(-1)
            Text("Start your lil world")
                .font(Theme.display(24))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text("Pick songs from Files. Or plug into your PC, open Apple Devices or iTunes, and drop them on kham's lil world.")
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { showImporter = true } label: {
                Text("Add songs")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Theme.accent))
                    .foregroundStyle(Theme.background)
            }
            .buttonStyle(BounceStyle(scale: 0.95))
        }
    }
}

/// Home before there are any songs: you in the middle, and blank records waiting for a label.
private struct EmptyWorld: View {
    let covered: Bool
    let add: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let sizes: [CGFloat] = [66, 54, 72, 58, 62]
    private let spill: CGFloat = 350

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: covered || reduceMotion)) { timeline in
                scene(reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate, in: geo.size)
            }
        }
        .frame(minHeight: 220)
    }

    private func scene(_ time: Double, in size: CGSize) -> some View {
        let middle = GalaxyMotion.center(in: size), reach = GalaxyMotion.radius(in: size)
        let angle = (time * 0.06).truncatingRemainder(dividingBy: 2 * Double.pi)
        return ZStack {
            ForEach(0..<sizes.count, id: \.self) { i in
                let turn = angle + Double(i) / Double(sizes.count) * 2 * Double.pi
                record(i, spin: time * 14)
                    .position(x: middle.x + CGFloat(cos(turn)) * reach.width, y: middle.y + CGFloat(sin(turn)) * reach.height)
            }
            Button(action: add) {
                MyPicture(place: .profile)
                    .frame(width: 118, height: 118)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Add songs")
            .position(middle)
        }
        .frame(width: size.width, height: size.height)
        .background {
            GalaxySky(time: time, angle: angle, kick: 0, spill: spill, field: size, glows: [], still: reduceMotion)
                .frame(width: size.width, height: size.height + spill * 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func record(_ i: Int, spin: Double) -> some View {
        let size = sizes[i], label = Theme.covers[i].0
        return ZStack {
            Circle().fill(Color(hex: 0x14101C))
            Circle().stroke(Theme.line, lineWidth: 1.5)
            Circle().stroke(Color(hex: 0x241E31), lineWidth: 1).padding(size * 0.14)
            Circle().fill(label).frame(width: size * 0.4, height: size * 0.4)
                .overlay { Circle().fill(Color(hex: 0x14101C)).frame(width: 4, height: 4).offset(y: -size * 0.12) }
                .rotationEffect(.degrees(spin))
            Circle().fill(Theme.background).frame(width: size * 0.07, height: size * 0.07)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One record or cover in home's galaxy.
struct FloatingSong: View {
    let song: Song
    let size: CGFloat
    let disc: Bool
    let note: String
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
                Text(note)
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

import SwiftData
import SwiftUI

/// The DJ deck. Swipe up on the song screen to open it.
struct DeckView: View {
    @Environment(Player.self) private var player
    @State private var page = Page.warp
    @State private var choosing = false

    private enum Page: String, CaseIterable, Identifiable {
        case warp = "Warp", loops = "Loops", effects = "Effects", beats = "Beats", mix = "Mix", sound = "Sound"
        var id: String { rawValue }
    }
    private let four = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        let dj = player.dj
        VStack(spacing: 14) {
            header
            tabs
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch page {
                    case .warp: warpPage
                    case .loops: loopPage
                    case .effects: effectPage
                    case .beats: beatPage
                    case .mix: mixPage
                    case .sound: soundPage
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .background(Theme.background)
        .overlay(alignment: .bottom) { tip(dj.tip) }
        .task(id: player.current?.id) { await dj.prepare() }
        .sheet(isPresented: $choosing) { SecondSongPicker() }
        .interactiveDismissDisabled(dj.scratching)
        .sensoryFeedback(.impact(weight: .heavy), trigger: player.runningEffect) { _, new in new != nil }
        .sensoryFeedback(.impact(weight: .medium), trigger: dj.warping) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: player.loopBeats)
        .sensoryFeedback(.selection, trigger: player.pitch)
    }

    // MARK: Top

    private var header: some View {
        HStack(spacing: 16) {
            Platter().frame(width: 132, height: 132)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button(action: player.togglePlayPause) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold)).contentTransition(.symbolEffect(.replace))
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Theme.text)).foregroundStyle(Theme.nowPlaying)
                    }
                    .buttonStyle(BounceStyle())
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                    VStack(alignment: .leading, spacing: 0) {
                        Text(tempo).font(Theme.figure(22)).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                        Text(status).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
                Text("Drag the record to scratch").font(.caption).foregroundStyle(Theme.secondary)
                HStack(spacing: 8) {
                    small(player.dj.onBeat ? "On beat" : "Free", on: player.dj.onBeat) { player.dj.onBeat.toggle() }
                        .accessibilityHint("Makes everything wait for the beat")
                    small("Reset all", on: false) { player.dj.reset() }
                }
            }
        }
    }

    private var tempo: String {
        guard let bpm = player.dj.grid?.bpm ?? player.current?.bpm else { return "No beat yet" }
        return "\(Int((bpm * Double(player.speed)).rounded())) BPM"
    }

    private var status: String {
        switch player.dj.ready {
        case .loading: return "Getting the song ready…"
        case .tooLong: return "Too long for warps"
        case .failed: return "Couldn't read this song"
        default: return player.current?.title ?? "Nothing playing"
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Page.allCases) { p in
                Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { page = p } } label: {
                    Text(p.rawValue).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(page == p ? Theme.background : Theme.text)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(page == p ? Theme.text : .clear))
                }
                .buttonStyle(BounceStyle(ripple: false))
                .accessibilityAddTraits(page == p ? .isSelected : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
    }

    @ViewBuilder
    private func tip(_ text: String?) -> some View {
        if let text {
            Text(text).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(Capsule().fill(Theme.warm)).foregroundStyle(Theme.background)
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Pages

    private var warpPage: some View {
        Group {
            section("Warp the song", "lands back on the beat") {
                LazyVGrid(columns: four, spacing: 8) {
                    ForEach(Warp.moves) { w in pad(w.name, on: player.dj.warping == w) { player.dj.warp(w) } }
                    pad("Drop", on: player.runningEffect == "Drop", color: Theme.warm, action: player.drop)
                    pad("Brake", on: player.runningEffect == "Brake", color: Theme.warm, action: player.brake)
                }
            }
            section("Scratch for me", "four beats each") {
                LazyVGrid(columns: four, spacing: 8) {
                    ForEach(Warp.scratches) { w in pad(w.name, on: player.dj.warping == w) { player.dj.warp(w) } }
                }
            }
            section("Touch pad", "slide your finger around") { TouchPad().frame(height: 130) }
        }
    }

    private var loopPage: some View {
        Group {
            section("Loop", "tap again to let go") {
                LazyVGrid(columns: four, spacing: 8) {
                    ForEach([0.125, 0.25, 0.5, 1, 2, 4, 8, 16], id: \.self) { (b: Double) in
                        pad(beatLabel(b), on: player.loopBeats == b) { player.toggleLoop(beats: b) }
                            .accessibilityLabel("Loop \(beatLabel(b)) beats")
                    }
                }
            }
            section("Hold to repeat", "let go to catch up") {
                HStack(spacing: 8) {
                    ForEach([0.125, 0.25, 0.5, 1], id: \.self) { (b: Double) in HoldPad(beats: b) }
                }
            }
            section("Jump", "in beats") {
                HStack(spacing: 8) {
                    ForEach([-16.0, -4, 4, 16], id: \.self) { (b: Double) in
                        pad(b < 0 ? "− \(Int(-b))" : "+ \(Int(b))", on: false) { player.dj.jump(b) }
                    }
                }
            }
            section("Saved spots", player.dj.wiping ? "tap one to clear it" : "tap to save, tap again to jump") {
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { i in
                        pad(player.dj.cues[i].map(formatTime) ?? "Save", on: player.dj.cues[i] != nil) { player.dj.cue(i) }
                    }
                    pad("Clear", on: player.dj.wiping, color: Theme.warm) { player.dj.wiping.toggle() }
                }
            }
        }
    }

    private var effectPage: some View {
        @Bindable var player = player
        @Bindable var dj = player.dj
        return Group {
            section("Effects", "stack as many as you like") {
                LazyVGrid(columns: four, spacing: 8) {
                    ForEach(DeckEffect.allCases) { e in pad(e.rawValue, on: dj.effects.contains(e)) { dj.toggle(e) } }
                    pad("Echo out", on: dj.echoingOut, color: Theme.warm) { dj.echoOut() }
                }
            }
            section("Echo speed", "in beats") {
                HStack(spacing: 8) {
                    ForEach([0.25, 0.5, 0.75, 1], id: \.self) { (b: Double) in
                        pad(beatLabel(b), on: player.echoBeats == b) { player.echoBeats = b }
                    }
                }
            }
            knob("How much", value: $dj.amount, range: 0...1, neutral: 0.6, label: "\(Int((dj.amount * 100).rounded()))%")
            knob("Filter", value: $player.filter, range: -1...1, neutral: 0,
                 label: abs(player.filter) < 0.03 ? "Off" : (player.filter < 0 ? "Muffled" : "Thin"))
        }
    }

    private var beatPage: some View {
        Group {
            section("Drum beats", "play along in time") {
                HStack(spacing: 8) {
                    ForEach(DrumBeat.allCases) { b in pad(b.rawValue, on: player.dj.drums == b) { player.dj.toggleDrums(b) } }
                }
            }
            section("Sounds", "drums wait for the beat") {
                LazyVGrid(columns: four, spacing: 8) {
                    ForEach(Pad.buttons) { p in pad(p.name, on: false, tall: true) { player.dj.play(p) } }
                }
            }
        }
    }

    private var mixPage: some View {
        @Bindable var player = player
        @Bindable var dj = player.dj
        return Group {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Second song").font(.subheadline.weight(.semibold))
                        Text(dj.secondTitle ?? "Pick any song from your library")
                            .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer()
                    if dj.secondLoading {
                        ProgressView().tint(Theme.accent).frame(height: 44)
                    } else if dj.secondTitle == nil {
                        small("Add a song", on: true) { choosing = true }
                    } else {
                        small("Take out", on: false) { dj.dropSecond() }
                    }
                }
                HStack(spacing: 8) {
                    pad("Blend", on: dj.blending, color: Theme.warm) { dj.blend() }
                    pad(dj.secondPlaying ? "Stop song 2" : "Play song 2", on: dj.secondPlaying) {
                        dj.secondPlaying ? dj.stopSecond() : dj.playSecond()
                    }
                }
                .disabled(dj.secondTitle == nil || dj.secondLoading)
                .opacity(dj.secondTitle == nil || dj.secondLoading ? 0.45 : 1)
                Text("A blend takes 16 beats and swaps the bass halfway.").font(.caption).foregroundStyle(Theme.secondary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
            knob("Song 1 to song 2", value: $dj.cross, range: 0...1, neutral: 0,
                 label: dj.cross < 0.02 ? "Only song 1" : (dj.cross > 0.98 ? "Only song 2" : "Both"))
                .disabled(!dj.secondPlaying || dj.blending)
            knob("Bass", value: $player.bass, range: -24...12, neutral: 0, step: 1, label: String(format: "%+.0f dB", player.bass))
            knob("Mids", value: $player.mids, range: -24...12, neutral: 0, step: 1, label: String(format: "%+.0f dB", player.mids))
            knob("Highs", value: $player.highs, range: -24...12, neutral: 0, step: 1, label: String(format: "%+.0f dB", player.highs))
        }
    }

    private var soundPage: some View {
        @Bindable var player = player
        let dj = player.dj
        return Group {
            section("Vibes", "one tap") {
                HStack(spacing: 8) {
                    pad("Slowed", on: player.speed == 0.85 && player.pitch == -2) { dj.vibe(speed: 0.85, pitch: -2, reverb: 0.5) }
                    pad("Sped up", on: player.speed == 1.2 && player.pitch == 3) { dj.vibe(speed: 1.2, pitch: 3, reverb: 0) }
                    pad("Underwater", on: player.speed == 0.9 && dj.effects.contains(.water)) {
                        dj.vibe(speed: 0.9, pitch: -1, reverb: 0.35, effect: .water)
                    }
                    pad("Normal", on: player.speed == 1 && player.pitch == 0 && player.reverb == 0 && dj.effects.isEmpty) {
                        dj.vibe(speed: 1, pitch: 0, reverb: 0)
                    }
                }
            }
            knob("Speed", value: $player.speed, range: 0.5...1.5, neutral: 1, label: String(format: "%.2fx", player.speed))
            knob("Pitch", value: $player.pitch, range: -6...6, neutral: 0, step: 1,
                 label: player.pitch == 0 ? "Original key" : String(format: "%+.0f semitones", player.pitch))
            knob("Boost", value: $player.boostDB, range: 0...12, neutral: 0, step: 1,
                 label: player.boostDB == 0 ? "Off" : "+\(Int(player.boostDB)) dB" + (player.boostDB > 6 ? ", protect your ears" : ""))
            Toggle("Clear vocals", isOn: $player.clearVocals).font(.subheadline.weight(.semibold)).tint(Theme.accent)
            Toggle("Karaoke, no singer", isOn: $player.karaoke).font(.subheadline.weight(.semibold)).tint(Theme.accent)
        }
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, _ hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(hint).font(.caption).foregroundStyle(Theme.secondary)
            }
            content()
        }
    }

    private func small(_ name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.footnote.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(on ? Theme.background : Theme.text)
                .background(Capsule().fill(on ? Theme.accent : Theme.surface))
        }
        .buttonStyle(BounceStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pad(_ name: String, on: Bool, color: Color = Theme.accent, tall: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { PadFace(name: name, on: on, color: color, height: tall ? 68 : 52) }
            .buttonStyle(BounceStyle(scale: 0.86))
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func knob(_ name: String, value: Binding<Float>, range: ClosedRange<Float>, neutral: Float,
                      step: Float = 0.01, label: String) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(label).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
            }
            Slider(value: value, in: range, step: step) { Text(name) }
                .tint(value.wrappedValue == neutral ? Theme.secondary : Theme.accent)
        }
    }
}

/// "1/4" for a quarter of a beat.
func beatLabel(_ beats: Double) -> String {
    switch beats {
    case 0.125: return "1/8"
    case 0.25: return "1/4"
    case 0.5: return "1/2"
    case 0.75: return "3/4"
    default: return "\(Int(beats))"
    }
}

/// How every pad on the deck looks. It lights up and pulses with the beat while it's on.
private struct PadFace: View {
    let name: String
    let on: Bool
    var color = Theme.accent
    var height: CGFloat = 52
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(name).font(.footnote.weight(.bold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(on ? Theme.background : Theme.text)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? color : Theme.surface))
            .scaleEffect(on && !reduceMotion ? 1.04 : 1)
            .animation(on && !reduceMotion && player.isPlaying
                       ? .easeInOut(duration: player.beatSeconds / 2).repeatForever(autoreverses: true)
                       : .spring(response: 0.3, dampingFraction: 0.6), value: on)
    }
}

/// Repeats a piece for as long as your finger is on it.
private struct HoldPad: View {
    let beats: Double
    @Environment(Player.self) private var player
    @GestureState private var down = false

    var body: some View {
        PadFace(name: beatLabel(beats), on: player.dj.holding == beats, color: Theme.warm)
            .contentShape(Rectangle())
            // Unlike a button, this also notices when the system takes the touch away.
            .highPriorityGesture(DragGesture(minimumDistance: 0).updating($down) { _, state, _ in state = true })
            .onChange(of: down) { _, now in now ? player.dj.hold(beats) : player.dj.letGo() }
            .sensoryFeedback(.impact(weight: .medium), trigger: down)
            .accessibilityLabel("Repeat \(beatLabel(beats)) beat")
            .accessibilityAddTraits(.isButton)
    }
}

/// The record you can grab. One turn is 1.8 seconds of song.
private struct Platter: View {
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touch: CGPoint?
    @State private var last: Double?

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.isPlaying && !player.dj.scratching)) { _ in
                let spin = reduceMotion && !player.dj.scratching ? 0 : player.position() / 1.8 * 360
                Group {
                    if let song = player.current {
                        ArtworkView(song: song, size: size, disc: true, spin: spin.truncatingRemainder(dividingBy: 360))
                    } else {
                        Circle().fill(Theme.surface)
                    }
                }
            }
            .overlay { Circle().stroke(Theme.accent, lineWidth: player.dj.scratching ? 4 : 0) }
            .scaleEffect(player.dj.scratching ? 1.05 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: player.dj.scratching)
            .contentShape(Circle())
            .highPriorityGesture(DragGesture(minimumDistance: 0).updating($touch) { value, state, _ in state = value.location })
            .onChange(of: touch) { _, now in
                guard let now else {
                    last = nil
                    player.dj.letGoOfRecord()
                    return
                }
                let angle = atan2(Double(now.y - size / 2), Double(now.x - size / 2)) / (2 * .pi)
                if let last {
                    var moved = angle - last
                    if moved > 0.5 { moved -= 1 }
                    if moved < -0.5 { moved += 1 }
                    player.dj.turn(by: moved)
                } else {
                    player.dj.grab()
                }
                last = angle
            }
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: player.dj.scratching)
        .accessibilityLabel("Record")
        .accessibilityHint("Drag in circles to scratch")
    }
}

/// Left is muffled, right is thin, up adds echo and space. Everything goes back when you let go.
private struct TouchPad: View {
    @Environment(Player.self) private var player
    @GestureState private var touch: CGPoint?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface)
                Path { p in
                    p.move(to: CGPoint(x: geo.size.width / 2, y: 14))
                    p.addLine(to: CGPoint(x: geo.size.width / 2, y: geo.size.height - 14))
                }
                .stroke(Theme.line, lineWidth: 1)
                HStack {
                    Text("Muffled")
                    Spacer()
                    Text("Thin")
                }
                .font(.caption).foregroundStyle(Theme.secondary).padding(16)
                Text("Echo").font(.caption).foregroundStyle(Theme.secondary).frame(maxHeight: .infinity, alignment: .top).padding(12)
                if let touch {
                    Circle().fill(Theme.accent).frame(width: 46, height: 46).blur(radius: 1)
                        .shadow(color: Theme.accent, radius: 24)
                        .position(x: max(0, min(touch.x, geo.size.width)), y: max(0, min(touch.y, geo.size.height)))
                }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0).updating($touch) { value, state, _ in state = value.location })
            .onChange(of: touch) { _, now in
                guard let now else { player.dj.endTouch(); return }
                player.dj.touch(x: Float(now.x / geo.size.width * 2 - 1), y: Float(1 - now.y / geo.size.height))
            }
        }
        .accessibilityLabel("Touch pad")
        .accessibilityHint("Slide left for muffled, right for thin, up for echo")
    }
}

/// Chooses the song to blend in.
private struct SecondSongPicker: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Song.title) private var songs: [Song]
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List(songs.filter { $0.id != player.current?.id && (search.isEmpty || LibraryKeeper.matches($0, search)) }) { song in
                Button {
                    Task { await player.dj.addSecond(song) }
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(song: song, size: 44, disc: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let bpm = song.bpm { Text("\(Int(bpm.rounded())) BPM").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .listRowBackground(Theme.background)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Songs and artists")
            .navigationTitle("Second song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .tint(Theme.accent)
    }
}

extension Player {
    /// What's happening with karaoke, in words.
    var karaokeNote: String {
        guard karaoke else { return "Turns the singer down so you can take over" }
        switch karaokeState {
        case .working, nil: return "Taking the singer out…"
        case .ready: return "The singer's out. Your turn"
        case .mono: return "This song is the same in both ears, so the singer can't be taken out"
        case .failed: return "That didn't work for this song"
        }
    }
}

/// Loudness and vocals.
struct SoundView: View {
    @Environment(Player.self) private var player

    var body: some View {
        @Bindable var player = player
        VStack(alignment: .leading, spacing: 22) {
            Text("Sound").font(Theme.display(24))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Boost").font(.headline)
                    Spacer()
                    Text(boostLabel).font(.caption)
                        .foregroundStyle(player.boostDB > 6 ? Theme.warm : Theme.secondary)
                }
                Slider(value: $player.boostDB, in: 0...12, step: 1) { Text("Boost") }
                    .tint(player.boostDB > 6 ? Theme.warm : Theme.accent)
            }
            Toggle(isOn: $player.clearVocals) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clear vocals").font(.headline)
                    Text("Brings voices forward and cuts the mud").font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .tint(Theme.accent)
            Toggle(isOn: $player.karaoke) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Karaoke").font(.headline)
                    Text(player.karaokeNote).font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .tint(Theme.accent)
            Toggle(isOn: $player.smoothMixing) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Smooth mixing").font(.headline)
                    Text("Blends each song into the next, on the beat").font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .tint(Theme.accent)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.text)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }

    private var boostLabel: String {
        let db = Int(player.boostDB)
        if db == 0 { return "Off" }
        return db > 6 ? "+\(db) dB, loud, protect your ears" : "+\(db) dB"
    }
}

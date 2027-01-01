import Observation
import SwiftUI

/// What's open on the song screen.
@MainActor
@Observable
final class NowPlayingState {
    enum Panel: String, Identifiable {
        case deck, sound, queue
        var id: String { rawValue }
    }
    var lyrics = false { didSet { if lyrics { chords = false; video = false } } }
    var chords = false { didSet { if chords { lyrics = false; video = false } } }
    /// Nothing but the video. Lyrics or chords come back when you leave it.
    var video = false
    var panel: Panel?
    var sheet: SongSheet?
    /// 1 when moving on to the next song, -1 when going back.
    var direction: CGFloat = 1
}

struct NowPlayingView: View {
    @Bindable var state: NowPlayingState
    let stage: Stage
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var videoHint = false

    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var entered = false
    @State private var started = false
    /// 0 on home, 1 here.
    @State private var flight: CGFloat = 0
    @State private var dragY: CGFloat = 0
    @Namespace private var space

    var body: some View {
        ZStack {
            backdrop
                .clipShape(Reveal(progress: flight, center: stage.anchor))
                .ignoresSafeArea()
            if let song = player.current {
                GeometryReader { geo in
                    // Everything except the record needs about 445 points; the record takes what's left.
                    content(song, discSize: min(300, max(140, geo.size.height - 445)))
                        // Kept in place, so the record still knows where to fly back to.
                        .opacity(state.video ? 0 : 1)
                        .allowsHitTesting(!state.video)
                        .accessibilityHidden(state.video)
                }
            } else {
                VStack(spacing: 16) {
                    Text("Nothing playing").foregroundStyle(Theme.secondary)
                    Button("Close") { close() }.foregroundStyle(Theme.accent).frame(minHeight: 44)
                }
                .opacity(entered ? 1 : 0)
                .onAppear { if !started { started = true; flyIn() } }
            }
            if state.video { videoOnly }
            if stage.flying, let song = player.current {
                FlyingRecord(progress: flight, song: song, stage: stage, playing: player.isPlaying)
            }
        }
        .offset(y: max(0, dragY))
        .opacity(reduceMotion && !entered ? 0 : 1)
        .contentShape(Rectangle())
        .allowsHitTesting(stage.wanted)
        .gesture(
            DragGesture()
                .onChanged { dragY = $0.translation.height }
                .onEnded { value in
                    if value.translation.height > 140 { close() }
                    if value.translation.height < -80, player.current != nil, !state.video { state.panel = .deck }
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { dragY = 0 }
                }
        )
        .sheet(item: $state.panel) { panel in
            switch panel {
            case .deck:
                DeckView().presentationDetents([.large]).presentationDragIndicator(.visible)
            case .sound:
                SoundView().presentationDetents([.height(430)]).presentationDragIndicator(.visible)
            case .queue:
                QueueView().presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
        }
        .songSheets($state.sheet)
        .onChange(of: stage.wanted) { _, wanted in wanted ? flyIn() : flyOut() }
    }

    private func close() { stage.close(player.current?.id) }

    private var backdrop: some View {
        ZStack {
            Theme.nowPlaying
            if VideoBackdrop.url != nil {
                // Takes no room of its own, so it can't stretch the screen.
                Color.clear
                    .overlay { VideoBackdrop(playing: player.isPlaying && stage.wanted && scenePhase == .active && (!reduceMotion || state.video)) }
                    .clipped()
                // Dark enough to read on, gone when you only want the video.
                LinearGradient(colors: [Theme.nowPlaying.opacity(0.62), Theme.nowPlaying.opacity(state.lyrics || state.chords ? 0.9 : 0.8)],
                               startPoint: .top, endPoint: .bottom)
                    .opacity(state.video ? 0 : 1)
            }
            if let song = player.current {
                // Light from the cover, behind the record. Softer when there are words to read.
                RadialGradient(colors: [ArtworkCache.tint(for: song).opacity(state.lyrics || state.chords ? 0.14 : 0.42), .clear],
                               center: UnitPoint(x: 0.5, y: 0.32), startRadius: 0, endRadius: 380)
                    .opacity(state.video ? 0 : 1)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: state.video)
        .animation(.easeInOut(duration: 0.8), value: player.current?.id)
    }

    /// Only the video. Tap anywhere to bring everything back.
    private var videoOnly: some View {
        Button {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { state.video = false }
        } label: {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .ignoresSafeArea()
        .overlay(alignment: .bottom) {
            Text("Tap to bring everything back").font(.footnote.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Theme.background.opacity(0.7))).foregroundStyle(Theme.text)
                .padding(.bottom, 24)
                .opacity(videoHint ? 1 : 0)
                .allowsHitTesting(false)
        }
        .accessibilityLabel("Show the controls")
        .task {
            videoHint = true
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.easeOut(duration: 0.6)) { videoHint = false }
        }
        .transition(.opacity)
    }

    /// Starting a song keeps the app busy for a moment. The cover waits that out, or half its flight would be skipped.
    private func takeOff() {
        let turn = stage.turn
        stage.flying = !reduceMotion && player.current != nil
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            if turn == stage.turn { flyIn() }
        }
    }

    private func flyIn() {
        let turn = stage.turn
        if reduceMotion {
            flight = 1
            withAnimation(.easeInOut(duration: 0.3)) { entered = true } completion: {
                if turn == stage.turn { stage.covered = true }
            }
            return
        }
        stage.flying = player.current != nil
        withAnimation(.spring(response: 0.62 * stage.slow, dampingFraction: 0.76), completionCriteria: .removed) {
            flight = 1
        } completion: {
            guard turn == stage.turn else { return }
            stage.flying = false
            stage.covered = true
        }
        entered = true
    }

    private func flyOut() {
        let turn = stage.turn
        state.panel = nil
        state.sheet = nil
        state.video = false
        stage.flying = !reduceMotion && player.current != nil
        if !reduceMotion { entered = false }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.5 * stage.slow, dampingFraction: 0.88),
                      completionCriteria: .logicallyComplete) {
            if reduceMotion { entered = false } else { flight = 0 }
            dragY = 0
        } completion: {
            stage.landedOnHome(turn)
        }
    }

    private func content(_ song: Song, discSize: CGFloat) -> some View {
        VStack(spacing: 20) {
            topBar.rise(entered, delay: 0.1)
            if state.lyrics || state.chords {
                HStack(spacing: 12) {
                    record(song, size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).opacity(entered ? 1 : 0).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
                        Text(song.artist).opacity(entered ? 1 : 0).font(.subheadline).foregroundStyle(Color(hex: 0xC9C1DD)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if state.lyrics { karaokeButton }
                }
                .rise(entered, delay: 0.1, hides: false)
                if state.lyrics {
                    LyricsView(song: song)
                        .opacity(entered ? 1 : 0)
                        .animation(.easeOut(duration: 0.25), value: entered)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    ChordsView(song: song)
                        .opacity(entered ? 1 : 0)
                        .animation(.easeOut(duration: 0.25), value: entered)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            } else {
                record(song, size: discSize)
                HStack(spacing: 8) {
                    moreButton(song)
                    VStack(spacing: 6) {
                        Text(song.title)
                            .font(Theme.display(24))
                            .foregroundStyle(Theme.text)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .multilineTextAlignment(.center)
                        Text(song.artist)
                            .font(.body)
                            .foregroundStyle(Color(hex: 0xC9C1DD))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    LikeButton(song: song).id(song.id)
                }
                .rise(entered, delay: 0.15)
                .transition(.opacity)
                Spacer(minLength: 0)
            }
            scrubber.rise(entered, delay: 0.25)
            transport.rise(entered, delay: 0.35)
            panelButtons.rise(entered, delay: 0.45)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private var topBar: some View {
        HStack {
            Button { close() } label: {
                Image(systemName: "chevron.down").font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Close")
            Spacer()
            Text(status).font(.footnote).foregroundStyle(player.mixingInto == nil ? Theme.secondary : Theme.accent).lineLimit(1)
            Spacer()
            Button { state.panel = .queue } label: {
                Image(systemName: "list.bullet").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Queue")
        }
        .foregroundStyle(Theme.text)
    }

    private func moreButton(_ song: Song) -> some View {
        Menu {
            SongMenu(song: song, sheet: $state.sheet)
            Menu {
                ForEach([15, 30, 60], id: \.self) { m in
                    Button("In \(m) minutes") { player.sleep = .at(Date().addingTimeInterval(Double(m) * 60)) }
                }
                Button("When this song ends") { player.sleep = .endOfSong }
                if player.sleep != nil { Button("Turn off", role: .destructive) { player.sleep = nil } }
            } label: {
                Label("Sleep timer", systemImage: "moon.zzz")
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }

    private var karaokeButton: some View {
        Button { player.karaoke.toggle() } label: {
            Image(systemName: "music.mic").font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(player.karaoke ? Theme.background : Theme.text)
                .background(Circle().fill(player.karaoke ? Theme.warm : Color(hex: 0x2B1D48)))
                .symbolEffect(.pulse, isActive: player.karaoke && player.karaokeState == .working)
        }
        .buttonStyle(BounceStyle(scale: 0.8))
        .accessibilityLabel("Karaoke")
        .accessibilityAddTraits(player.karaoke ? .isSelected : [])
    }

    private var status: String {
        if let next = player.mixingInto { return "Mixing into \(next)" }
        if player.karaoke, state.lyrics { return player.karaokeState == .mono ? "Can't take this singer out" : player.karaokeNote }
        if let beats = player.loopBeats { return "Looping \(beatLabel(beats)) \(beats <= 1 ? "beat" : "beats")" }
        if player.speed != 1 { return String(format: "Playing at %.2fx", player.speed) }
        switch player.sleep {
        case .at(let when)?: return "Stops at \(when.formatted(date: .omitted, time: .shortened))"
        case .endOfSong?: return "Stops after this song"
        case nil: return "Now playing"
        }
    }

    private func record(_ song: Song, size: CGFloat) -> some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !player.isPlaying)) { tl in
                let spin = (reduceMotion || !player.isPlaying) ? 0 : tl.date.timeIntervalSinceReferenceDate * 40
                ArtworkView(song: song, size: size, disc: true, spin: spin)
            }
            .id(song.id)
            .transition(reduceMotion ? .opacity : .asymmetric(
                insertion: .modifier(active: Throw(x: 420 * state.direction), identity: Throw(x: 0)),
                removal: .modifier(active: Throw(x: -420 * state.direction), identity: Throw(x: 0))))
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.55, dampingFraction: 0.72), value: song.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rect in
            guard rect.width > 1 else { return }
            stage.record = rect
            // The flight can start once we know where it lands.
            if !started { started = true; takeOff() }
        }
        .matchedGeometryEffect(id: "record", in: space, properties: .position)
        .opacity(stage.flying || flight == 0 ? 0 : 1)
    }

    private var scrubber: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubValue : min(player.currentTime, max(player.duration, 1)) },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(player.duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = player.currentTime
                    } else {
                        player.seek(to: scrubValue)
                    }
                    scrubbing = editing
                }
            )
            .tint(player.current.map { ArtworkCache.tint(for: $0) } ?? Theme.text)
            .accessibilityLabel("Song position")
            HStack {
                Text(formatTime(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color(hex: 0xC9C1DD))
        }
    }

    private func mode(_ icon: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(on ? Theme.accent : Theme.secondary)
                .frame(width: 44, height: 44)
                .overlay(alignment: .bottom) {
                    Circle().fill(Theme.accent).frame(width: 5, height: 5).scaleEffect(on ? 1 : 0)
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.5), value: on)
        }
        .buttonStyle(BounceStyle(scale: 0.75))
        .accessibilityLabel(label)
    }

    private func nextRepeat() {
        switch player.repeatMode {
        case .off: player.repeatMode = .all
        case .all: player.repeatMode = .one
        case .one: player.repeatMode = .off
        }
    }

    private var repeatLabel: String {
        switch player.repeatMode {
        case .off: return "Repeat is off"
        case .all: return "Repeating the list"
        case .one: return "Repeating this song"
        }
    }

    private var transport: some View {
        HStack {
            mode("shuffle", on: player.shuffle, label: player.shuffle ? "Shuffle is on" : "Shuffle is off") { player.shuffle.toggle() }
            Spacer()
            Button { change(-1) } label: {
                Image(systemName: "backward.fill").font(.system(size: 28)).frame(width: 60, height: 60)
            }
            .buttonStyle(BounceStyle(scale: 0.8))
            .accessibilityLabel("Previous")
            Spacer()
            Button(action: player.togglePlayPause) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 76, height: 76)
                    .background(Circle().fill(Theme.text))
                    .foregroundStyle(Theme.nowPlaying)
            }
            .buttonStyle(BounceStyle(scale: 0.82))
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Spacer()
            Button { change(1) } label: {
                Image(systemName: "forward.fill").font(.system(size: 28)).frame(width: 60, height: 60)
            }
            .buttonStyle(BounceStyle(scale: 0.8))
            .accessibilityLabel("Next")
            Spacer()
            mode(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off, label: repeatLabel, action: nextRepeat)
        }
        .foregroundStyle(Theme.text)
    }

    private func change(_ direction: CGFloat) {
        state.direction = direction
        // One beat later, so the record that's leaving already knows which way to go.
        Task { direction > 0 ? player.next() : player.previous() }
    }

    private var panelButtons: some View {
        HStack(spacing: 6) {
            pill("Lyrics", icon: "quote.bubble.fill", on: state.lyrics) {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { state.lyrics.toggle() }
            }
            pill("Chords", icon: "guitars.fill", on: state.chords) {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { state.chords.toggle() }
            }
            pill("Video", icon: "play.rectangle.fill", on: false) {
                withAnimation(.easeInOut(duration: 0.45)) { state.video = true }
            }
            .accessibilityHint("Hides everything except the video")
            pill("DJ deck", icon: "chevron.up", on: false) { state.panel = .deck }
            pill("Sound", icon: "slider.horizontal.3", on: player.boostDB > 0 || player.clearVocals || player.karaoke) { state.panel = .sound }
        }
    }

    private func pill(_ name: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(height: 18)
                    .symbolEffect(.bounce, value: on)
                Text(name).font(.caption2.weight(.semibold)).lineLimit(1)
            }
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(on ? Theme.background : Theme.text)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(on ? Theme.accent : Color(hex: 0x2B1D48)))
        }
        .buttonStyle(BounceStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private extension View {
    /// Slides up into place when the screen opens.
    func rise(_ on: Bool, delay: Double, hides: Bool = true) -> some View {
        self
            .opacity(on || !hides ? 1 : 0)
            .offset(y: on || !hides ? 0 : 34)
            // Leaves faster than it comes in.
            .animation(on ? .spring(response: 0.6, dampingFraction: 0.75).delay(delay) : .easeIn(duration: 0.16), value: on)
    }
}

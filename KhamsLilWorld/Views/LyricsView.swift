import SwiftUI

/// Big scrolling lyrics. The line being sung lights up; tap a line to jump to it.
struct LyricsView: View {
    let song: Song
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Phase: Equatable { case loading, ready([LyricLine]), missing, offline }
    @State private var phase: Phase = .loading
    @State private var attempt = 0
    /// Seconds the lines are moved by.
    @State private var shift = 0.0
    @State private var picking = false

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().tint(Theme.accent)
            case .ready(let lines):
                scroller(lines).overlay(alignment: .topTrailing) { fixer(lines) }
            case .missing:
                message("No lyrics found", "You can add your own: drop a .lrc file with the same name as the song.", pick: true)
            case .offline:
                message("Couldn't reach the lyrics site", "Connect to the internet once. After that they're saved on your phone.", pick: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(song.id)-\(attempt)-\(song.title)-\(song.artist)") { await load() }
        .sheet(isPresented: $picking) {
            LyricsPicker(song: song) { attempt += 1 }
                .presentationDetents([.medium, .large])
        }
    }

    /// For when the words run ahead or behind, or belong to another song.
    private func fixer(_ lines: [LyricLine]) -> some View {
        Menu {
            if lines.contains(where: { $0.time != nil }) {
                // These keep the menu open, because one step is rarely enough.
                Button("Show words sooner", systemImage: "backward") { move(-0.25) }.menuActionDismissBehavior(.disabled)
                Button("Show words later", systemImage: "forward") { move(0.25) }.menuActionDismissBehavior(.disabled)
                if shift != 0 { Button("Back to normal timing", systemImage: "arrow.uturn.backward") { move(-shift) } }
            }
            Button("Wrong words? Pick or paste others", systemImage: "text.magnifyingglass") { picking = true }
        } label: {
            Text(shift == 0 ? "Fix" : String(format: "%+.2f s", shift))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(Color(hex: 0x2B1D48)))
                .foregroundStyle(Theme.text)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Fix these lyrics")
    }

    private func move(_ by: Double) {
        shift += by
        LyricsStore.setShift(shift, id: song.id)
    }

    private func scroller(_ lines: [LyricLine]) -> some View {
        let active = activeLine(lines)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(lines) { line in
                        row(line, active: active)
                    }
                }
                .padding(.vertical, 120)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                .init(color: .black, location: 0.85), .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom))
            .onChange(of: active, initial: true) { _, now in
                guard let now else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85)) {
                    proxy.scrollTo(now, anchor: UnitPoint(x: 0, y: 0.35))
                }
            }
        }
    }

    private func row(_ line: LyricLine, active: Int?) -> some View {
        let isActive = line.time == nil || line.id == active
        let isPast = active.map { line.id < $0 } ?? false
        return Button {
            if let time = line.time { player.seek(to: max(0, time + shift)) }
        } label: {
            Text(line.text)
                .font(.system(size: 26, weight: .bold))
                .multilineTextAlignment(.leading)
                .foregroundStyle(isActive ? Theme.text : Theme.secondary.opacity(isPast ? 0.45 : 0.7))
                .scaleEffect(isActive || reduceMotion ? 1 : 0.94, anchor: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: isActive)
        }
        .buttonStyle(BounceStyle(scale: 0.96, ripple: false))
        .disabled(line.time == nil)
        .id(line.id)
    }

    private func message(_ title: String, _ detail: String, pick: Bool = false) -> some View {
        VStack(spacing: 10) {
            Text(title).font(Theme.display(20)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            Button("Try again") { attempt += 1 }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).frame(height: 44)
                .background(Capsule().fill(Theme.accent))
                .foregroundStyle(Theme.background)
                .buttonStyle(BounceStyle())
            if pick {
                Button("Find or paste them myself") { picking = true }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 20)
    }

    private func activeLine(_ lines: [LyricLine]) -> Int? {
        // A touch early, so the line lights up as it's sung rather than after.
        let now = player.currentTime + 0.15 - shift
        return lines.last { ($0.time ?? .infinity) <= now }?.id
    }

    private func load() async {
        shift = LyricsStore.shift(song.id)
        if let lines = LyricsStore.saved(sourceName: song.sourceName, id: song.id) {
            phase = .ready(lines)
            return
        }
        phase = .loading
        let id = song.id
        do {
            let text = try await LyricsStore.download(title: song.title, artist: song.artist, duration: song.duration)
            guard !Task.isCancelled else { return }
            let lines = text.map(LyricsStore.parse) ?? []
            if let text, !lines.isEmpty {
                LyricsStore.save(text, id: id)
                phase = .ready(lines)
            } else {
                phase = .missing
            }
        } catch {
            guard !Task.isCancelled else { return }
            Log.write("Lyrics lookup failed: \(error.localizedDescription)")
            phase = .offline
        }
    }
}

/// Every set of lyrics that could belong to a song, to choose from by hand.
struct LyricsPicker: View {
    let song: Song
    let picked: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var found: [LyricsStore.Choice] = []
    @State private var searching = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Song", text: $title)
                    TextField("Artist", text: $artist)
                    Button(searching ? "Looking…" : "Search") { Task { await look() } }
                        .disabled(searching || title.isEmpty)
                }
                .listRowBackground(Theme.surface)
                Section {
                    HStack {
                        Text("Copied them already?").foregroundStyle(Theme.text)
                        Spacer()
                        PasteButton(payloadType: String.self) { texts in
                            Task { @MainActor in paste(texts.first ?? "") }
                        }
                        .buttonBorderShape(.capsule)
                    }
                } footer: {
                    Text("Synced lyrics, with times like [00:12.42], follow the song.").foregroundStyle(Theme.secondary)
                }
                .listRowBackground(Theme.surface)
                Section {
                    if let note { Text(note).foregroundStyle(Theme.secondary) }
                    ForEach(found) { choice in
                        Button { use(choice.text) } label: { row(choice) }
                    }
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Pick the lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .tint(Theme.accent)
        .task {
            title = song.title
            artist = song.artist == "Unknown artist" ? "" : song.artist
            await look()
        }
    }

    private func row(_ c: LyricsStore.Choice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(c.title).font(.headline).foregroundStyle(Theme.text)
            Text("\(c.artist) · \(formatTime(c.duration)) · \(c.timed ? "follows the song" : "words only")")
                .font(.caption).foregroundStyle(Theme.secondary)
            Text(LyricsStore.parse(c.text).map(\.text).first { $0 != "♪" } ?? "")
                .font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func look() async {
        guard !searching else { return }
        searching = true
        note = nil
        defer { searching = false }
        do {
            found = try await LyricsStore.choices(title: title, artist: artist.nonEmpty ?? "Unknown artist", duration: song.duration)
            if found.isEmpty { note = "Nothing found. Try a simpler song name." }
        } catch {
            if !Task.isCancelled { note = "Couldn't reach the lyrics site. Check your internet." }
        }
    }

    private func paste(_ text: String) {
        guard LyricsStore.parse(text).count > 1 else {
            note = "That doesn't look like lyrics. Copy them again and tap Paste."
            return
        }
        use(text)
    }

    private func use(_ text: String) {
        LyricsStore.removeOwn(sourceName: song.sourceName)
        LyricsStore.save(text, id: song.id)
        LyricsStore.setShift(0, id: song.id)
        picked()
        dismiss()
    }
}

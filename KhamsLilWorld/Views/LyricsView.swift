import SwiftUI

/// Big scrolling lyrics. The line being sung lights up; tap a line to jump to it.
struct LyricsView: View {
    let song: Song
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Phase: Equatable { case loading, ready([LyricLine]), missing, offline }
    @State private var phase: Phase = .loading
    @State private var attempt = 0

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().tint(Theme.accent)
            case .ready(let lines):
                scroller(lines)
            case .missing:
                message("No lyrics found", "You can add your own: drop a .lrc file with the same name as the song.")
            case .offline:
                message("Couldn't reach the lyrics site", "Connect to the internet once. After that they're saved on your phone.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(song.id)-\(attempt)-\(song.title)-\(song.artist)") { await load() }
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
            if let time = line.time { player.seek(to: time) }
        } label: {
            Text(line.text)
                .font(Theme.display(26))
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

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 10) {
            Text(title).font(Theme.display(22)).foregroundStyle(Theme.text)
            Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            Button("Try again") { attempt += 1 }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).frame(height: 44)
                .background(Capsule().fill(Theme.accent))
                .foregroundStyle(Theme.background)
                .buttonStyle(BounceStyle())
        }
        .padding(.horizontal, 20)
    }

    private func activeLine(_ lines: [LyricLine]) -> Int? {
        // A touch early, so the line lights up as it's sung rather than after.
        let now = player.currentTime + 0.15
        return lines.last { ($0.time ?? .infinity) <= now }?.id
    }

    private func load() async {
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

import SwiftUI

struct MiniPlayer: View {
    let stage: Stage
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let song = player.current {
            HStack(spacing: 12) {
                Button { stage.open() } label: {
                    HStack(spacing: 12) {
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || stage.covered || !player.isPlaying)) { tl in
                            ArtworkView(song: song, size: 44, disc: true,
                                        spin: reduceMotion || !player.isPlaying ? 0 : tl.date.timeIntervalSinceReferenceDate * 40)
                        }
                        .frame(width: 44, height: 44)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.mini = $0 }
                        .onDisappear { stage.mini = nil }
                        .opacity(stage.flying && stage.source == .mini ? 0 : 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(BounceStyle(scale: 0.97, ripple: false))
                .accessibilityLabel("Open now playing: \(song.title)")

                Button(action: player.togglePlayPause) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Theme.accent))
                        .foregroundStyle(Theme.background)
                }
                .buttonStyle(BounceStyle(scale: 0.8))
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(height: 64)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface)
                // The bar picks up the color of the cover.
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [ArtworkCache.tint(for: song).opacity(0.34), ArtworkCache.tint(for: song).opacity(0.04)],
                                         startPoint: .leading, endPoint: .trailing))
            }
            .animation(.easeInOut(duration: 0.6), value: song.id)
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    Capsule().fill(ArtworkCache.tint(for: song))
                        .frame(width: geo.size.width * progress, height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 16)
            }
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line, lineWidth: 1))
        }
    }

    private var progress: CGFloat {
        guard player.duration > 0 else { return 0 }
        return CGFloat(min(1, player.currentTime / player.duration))
    }
}

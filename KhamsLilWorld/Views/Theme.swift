import SwiftUI
import UIKit

enum Theme {
    static let background = Color(hex: 0x0D0A14)
    static let nowPlaying = Color(hex: 0x1B1030)
    static let surface = Color(hex: 0x1A1526)
    static let line = Color(hex: 0x2A2338)
    static let text = Color(hex: 0xF4F0FF)
    static let secondary = Color(hex: 0xA79FBF)
    static let accent = Color(hex: 0xA98BFF)
    static let warm = Color(hex: 0xFFB86B)

    /// Cover colors for songs that have no artwork.
    static let covers: [(Color, Color)] = [
        (Color(hex: 0xA98BFF), Color(hex: 0x140A2B)),
        (Color(hex: 0xFFB86B), Color(hex: 0x3A1E00)),
        (Color(hex: 0x7CE0C3), Color(hex: 0x03332A)),
        (Color(hex: 0xF2A7C3), Color(hex: 0x4B1528)),
        (Color(hex: 0x8FD3FF), Color(hex: 0x042C53)),
        (Color(hex: 0x2B2142), Color(hex: 0xC9B6FF)),
        (Color(hex: 0xE9E2FF), Color(hex: 0x2B2142))
    ]

    static func cover(for song: Song) -> (Color, Color) {
        let sum = song.title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return covers[sum % covers.count]
    }

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy, design: .rounded) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Decoded cover art, kept in memory so floating songs don't re-decode every frame.
enum ArtworkCache {
    private static let cache = NSCache<NSUUID, UIImage>()

    static func image(for song: Song) -> UIImage? {
        _ = song.artVersion
        let key = song.id as NSUUID
        if let hit = cache.object(forKey: key) { return hit }
        guard let data = song.artwork, let full = UIImage(data: data) else { return nil }
        let image = shrink(full)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Covers can be huge photos; nothing on screen needs more than this.
    static func shrink(_ image: UIImage, to side: CGFloat = 900) -> UIImage {
        let w = image.size.width * image.scale, h = image.size.height * image.scale
        guard max(w, h) > side else { return image.preparingForDisplay() ?? image }
        let k = side / max(w, h)
        return image.preparingThumbnail(of: CGSize(width: w * k, height: h * k)) ?? image
    }

    static func forget(_ song: Song) {
        cache.removeObject(forKey: song.id as NSUUID)
        song.artVersion += 1
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds)
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// Press feel used on every tappable thing: it squishes, sends out a ripple, and taps your finger back.
struct BounceStyle: ButtonStyle {
    var scale: CGFloat = 0.9
    var ripple = true
    func makeBody(configuration: Configuration) -> some View {
        BounceBody(configuration: configuration, scale: scale, ripple: ripple)
    }
}

private struct BounceBody: View {
    let configuration: ButtonStyleConfiguration
    let scale: CGFloat
    let ripple: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presses = 0

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.5), value: configuration.isPressed)
            .background { if ripple, !reduceMotion { rings } }
            .sensoryFeedback(.impact(weight: .light), trigger: presses)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { presses += 1 } }
    }

    private var rings: some View {
        GeometryReader { geo in
            let short = min(geo.size.width, geo.size.height)
            let round = abs(geo.size.width - geo.size.height) < 4
            KeyframeAnimator(initialValue: CGFloat(1), trigger: presses) { p in
                RoundedRectangle(cornerRadius: (round ? short / 2 : min(short / 2, 22)) + p * 16, style: .continuous)
                    .stroke(Theme.accent, lineWidth: 3 * (1 - p))
                    .padding(-16 * p)
                    .opacity(Double(1 - p))
            } keyframes: { _ in
                MoveKeyframe(CGFloat(0))
                CubicKeyframe(CGFloat(1), duration: 0.55)
            }
        }
        .allowsHitTesting(false)
    }
}

import SwiftUI

/// A song's art, drawn as a vinyl record or a square cover.
struct ArtworkView: View {
    let song: Song
    let size: CGFloat
    var disc: Bool
    /// Degrees the record label is turned (for spinning).
    var spin: Double = 0

    var body: some View {
        let (fill, ink) = Theme.cover(for: song)
        let image = ArtworkCache.image(for: song)

        if disc {
            ZStack {
                Circle().fill(Color(hex: 0x14101C))
                Circle().stroke(Theme.line, lineWidth: 1.5)
                Circle().stroke(Color(hex: 0x241E31), lineWidth: 1).padding(size * 0.11)
                Circle().stroke(Color(hex: 0x241E31), lineWidth: 1).padding(size * 0.20)
                ZStack {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        fill
                    }
                    Circle().fill(Color(hex: 0x14101C))
                        .frame(width: size * 0.05, height: size * 0.05)
                        .offset(y: -size * 0.13)
                }
                .frame(width: size * 0.40, height: size * 0.40)
                .clipShape(Circle())
                .rotationEffect(.degrees(spin))
                Circle().fill(Theme.background).frame(width: size * 0.06, height: size * 0.06)
            }
            .frame(width: size, height: size)
        } else {
            ZStack(alignment: .bottomLeading) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    fill
                    Circle().stroke(ink, lineWidth: 2)
                        .frame(width: size * 0.56, height: size * 0.56)
                        .offset(x: size * 0.56, y: -size * 0.56)
                    Text(String(song.title.prefix(1)).uppercased())
                        .font(Theme.display(size * 0.72))
                        .foregroundStyle(ink)
                        .offset(x: size * 0.08, y: size * 0.12)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.15, style: .continuous))
        }
    }
}

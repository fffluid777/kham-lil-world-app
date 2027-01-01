import SwiftUI
import UIKit

/// Your own pictures, each with its place in the app.
struct MyPicture: View {
    enum Place: String { case profile = "me1.jpg", lateNight = "me2.jpg", wrapped = "me3.jpg" }
    let place: Place

    var body: some View {
        // The color keeps the room it's given, however the picture is shaped.
        Theme.accent
            .overlay {
                if let image = UIImage(named: place.rawValue) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    /// A playlist with "late night" in its name gets the hazy blue picture as its cover.
    static func cover(for playlist: String) -> Place? {
        playlist.localizedStandardContains("late night") ? .lateNight : nil
    }
}

import SwiftUI
import SwiftData

@main
struct KhamsLilWorldApp: App {
    let container: ModelContainer
    @State private var player: Player
    @State private var dj: DJ

    init() {
        let player = Player()
        _player = State(initialValue: player)
        _dj = State(initialValue: DJ(player: player))
        do {
            container = try ModelContainer(for: Song.self, PlayEvent.self, Playlist.self)
        } catch {
            Log.write("Library could not open, starting fresh: \(error)")
            container = try! ModelContainer(
                for: Song.self, PlayEvent.self, Playlist.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(player)
                .environment(dj)
                .preferredColorScheme(.dark)
                .onAppear {
                    player.attach(container.mainContext)
                    dj.attach(container.mainContext)
                }
        }
        .modelContainer(container)
    }
}

import SwiftData
import SwiftUI

/// Get every song ready for offline, and keep your history safe.
struct CareView: View {
    let ready: GetReady
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Song.title) private var songs: [Song]
    @AppStorage("lastBackup") private var lastBackup = 0.0
    @State private var file: BackupFile?
    @State private var saving = false
    @State private var opening = false
    @State private var message: String?

    var body: some View {
        List {
            readySection
            backupSection
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Look after my songs")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !ready.running { ready.count(songs) } }
        .fileExporter(isPresented: $saving, document: file, contentType: .json, defaultFilename: fileName) { result in
            saved(result)
        }
        .background {
            // Two file windows on one view don't work, so this one gets its own.
            Color.clear.fileImporter(isPresented: $opening, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { open(url) }
            }
        }
        .alert(message ?? "", isPresented: hasMessage) {
            Button("OK") {}
        }
    }

    private var hasMessage: Binding<Bool> { Binding { message != nil } set: { if !$0 { message = nil } } }

    // MARK: - Getting ready

    private var readySection: some View {
        Section {
            record
            readyButton
        } header: {
            Text("Ready for offline").textCase(nil)
        } footer: {
            Text("Do this on Wi-Fi. It looks up lyrics and genres, and only sends song titles and artists. After that, everything works with no internet.")
                .foregroundStyle(Theme.secondary)
        }
        .listRowBackground(Theme.surface)
    }

    private var share: Double { ready.total == 0 ? 0 : Double(ready.done) / Double(ready.total) }
    private var allSet: Bool { ready.missingLyrics == 0 && ready.missingGenres == 0 && !songs.isEmpty }
    private var nothingToDo: Bool { !ready.running && (songs.isEmpty || allSet) }

    private var record: some View {
        let filled: Double = ready.running ? share : (allSet ? 1 : 0)
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Theme.line, lineWidth: 5)
                Circle().trim(from: 0, to: filled)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.6, dampingFraction: 0.8), value: filled)
                middle
            }
            .frame(width: 84, height: 84)
            .animation(.spring(response: 0.5, dampingFraction: 0.65), value: ready.current?.id)
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(.headline).foregroundStyle(Theme.text).lineLimit(2)
                Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var middle: some View {
        if let song = ready.current {
            ArtworkView(song: song, size: 68, disc: true)
                .id(song.id)
                .transition(swap)
        } else {
            Image(systemName: allSet ? "checkmark" : "wand.and.stars")
                .font(.title.weight(.bold)).foregroundStyle(Theme.accent)
        }
    }

    private var swap: AnyTransition {
        if reduceMotion { return .opacity }
        let into = AnyTransition.scale(scale: 0.3).combined(with: .opacity)
        let out = AnyTransition.scale(scale: 1.4).combined(with: .opacity)
        return .asymmetric(insertion: into, removal: out)
    }

    private var headline: String {
        if let song = ready.current { return song.title }
        if songs.isEmpty { return "Add some songs first" }
        return allSet ? "Every song is ready" : "Find what's missing"
    }

    private var detail: String {
        if ready.running { return "\(ready.done) of \(ready.total) songs" }
        if let note = ready.note { return note }
        var bits: [String] = []
        if let n = ready.missingLyrics, n > 0 { bits.append("\(n) without lyrics") }
        if let n = ready.missingGenres, n > 0 { bits.append("\(n) without a genre") }
        let left = bits.joined(separator: ", ")
        guard ready.total > 0 else { return left }
        let lyrics = "lyrics for \(ready.foundLyrics) \(ready.foundLyrics == 1 ? "song" : "songs")"
        let genres = "\(ready.foundGenres) \(ready.foundGenres == 1 ? "genre" : "genres")"
        let found = "Found \(lyrics) and \(genres)."
        return left.isEmpty ? found : "\(found) Still \(left)."
    }

    private var readyButton: some View {
        Button {
            if ready.running { ready.stop() } else { ready.start(songs, context: context) }
        } label: {
            Text(ready.running ? "Stop" : "Get my songs ready")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(ready.running ? Theme.text : Theme.background)
                .background(Capsule().fill(ready.running ? Theme.line : Theme.accent))
        }
        .buttonStyle(BounceStyle(scale: 0.95))
        .disabled(nothingToDo)
        .opacity(nothingToDo ? 0.45 : 1)
        .listRowSeparator(.hidden)
    }

    // MARK: - Backup

    private var backupSection: some View {
        Section {
            Button(action: save) { line("Save a backup", "square.and.arrow.up", lastText) }
            Button { opening = true } label: { line("Bring back a backup", "arrow.counterclockwise", "Adds to what you have. Nothing gets erased.") }
        } header: {
            Text("Backup").textCase(nil)
        } footer: {
            Text("Keeps your listening history, likes, playlists, song names and lyrics. The songs and any covers you picked aren't in it, so keep your music on your PC. Save the backup to iCloud Drive, because deleting the app deletes everything inside it.")
                .foregroundStyle(Theme.secondary)
        }
        .listRowBackground(Theme.surface)
    }

    private func line(_ title: String, _ icon: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                Text(detail).font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        .frame(minHeight: 48)
    }

    private var lastText: String {
        guard lastBackup > 0 else { return "You haven't saved one yet" }
        let date = Date(timeIntervalSince1970: lastBackup)
        return "Last one: " + date.formatted(date: .abbreviated, time: .shortened)
    }

    private var fileName: String { "kham backup " + Date().formatted(.iso8601.year().month().day()) }

    private func save() {
        do {
            file = BackupFile(data: try Backup.make(context))
            saving = true
        } catch {
            Log.write("Couldn't make a backup: \(error)")
            message = "Couldn't make the backup."
        }
    }

    private func saved(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            lastBackup = Date().timeIntervalSince1970
            message = "Your backup is saved."
        case .failure(let error):
            Log.write("Backup not saved: \(error)")
            message = "The backup wasn't saved. Try another place."
        }
    }

    private func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let summary = try Backup.restore(try Data(contentsOf: url), into: context)
            message = Self.describe(summary)
            ready.count(songs)
        } catch Backup.Trouble.notABackup {
            message = "That file isn't a backup from this app."
        } catch Backup.Trouble.tooNew {
            message = "That backup is from a newer version of the app. Update the app first."
        } catch {
            Log.write("Couldn't bring back a backup: \(error)")
            message = "Couldn't read that backup."
        }
    }

    static func describe(_ s: Backup.Summary) -> String {
        let listens = "\(s.listens) \(s.listens == 1 ? "listen" : "listens")"
        let playlists = "\(s.playlists) \(s.playlists == 1 ? "playlist" : "playlists")"
        let text = "Brought back \(listens) and \(playlists)."
        guard s.waiting > 0 else { return text }
        let songs = s.waiting == 1 ? "1 song isn't" : "\(s.waiting) songs aren't"
        return "\(text) \(songs) on this phone yet. Add the same files again and they'll remember everything."
    }
}

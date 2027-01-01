import Foundation
import SwiftData

/// A list of songs you put together, in your order.
@Model
final class Playlist {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var songIDs: [UUID]

    init(name: String, songIDs: [UUID] = []) {
        self.id = UUID()
        self.name = name
        self.createdAt = Date()
        self.songIDs = songIDs
    }

    func songs(from library: [Song]) -> [Song] {
        let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return songIDs.compactMap { byID[$0] }
    }

    /// Adds the song, or takes it out if it's already there.
    func toggle(_ song: Song) {
        if let i = songIDs.firstIndex(of: song.id) { songIDs.remove(at: i) } else { songIDs.append(song.id) }
    }
}

/// Changes to the library that touch more than one place.
@MainActor
enum LibraryKeeper {
    /// Deletes a song and everything made from it. Your listening stats stay.
    static func delete(_ song: Song, player: Player, context: ModelContext) {
        // Deleting the song that's playing moves on to the next one instead of going quiet.
        let follow = player.current?.id == song.id && player.isPlaying ? player.upcoming.first : nil
        player.forget(song)
        let id = song.id
        try? FileManager.default.removeItem(at: song.fileURL)
        try? FileManager.default.removeItem(at: VocalRemover.url(for: id))
        try? FileManager.default.removeItem(at: LyricsStore.folder.appendingPathComponent(id.uuidString + ".lrc"))
        ChordStore.delete(id)
        let playlists = (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
        for p in playlists where p.songIDs.contains(id) { p.songIDs.removeAll { $0 == id } }
        context.delete(song)
        save(context)
        if let follow { player.jump(to: follow) }
    }

    /// Renames a song, and its past listens too, so Wrapped counts them under the right artist and genre.
    static func edit(_ song: Song, title: String, artist: String, album: String, genre: String, context: ModelContext) {
        song.title = title.nonEmpty ?? song.title
        song.artist = artist.nonEmpty ?? "Unknown artist"
        song.album = album.nonEmpty ?? ""
        song.genre = genre.nonEmpty ?? "Unknown"
        let id = song.id
        let listens = (try? context.fetch(FetchDescriptor<PlayEvent>(predicate: #Predicate { $0.songID == id }))) ?? []
        for e in listens {
            e.title = song.title
            e.artist = song.artist
            e.genre = song.genre
        }
        save(context)
    }

    /// "Artist - Title" file names, split in two.
    nonisolated static func split(_ title: String) -> (artist: String, title: String)? {
        guard let dash = title.range(of: " - "),
              let artist = String(title[..<dash.lowerBound]).nonEmpty,
              let rest = String(title[dash.upperBound...]).nonEmpty else { return nil }
        return (artist, rest)
    }

    static func matches(_ song: Song, _ search: String) -> Bool {
        // Every word has to show up somewhere, in any order. Accents and capitals don't matter.
        let words = search.split(separator: " ")
        let fields = [song.title, song.artist, song.album, song.genre]
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
    }

    static func save(_ context: ModelContext) {
        do { try context.save() } catch { Log.write("Couldn't save the library: \(error)") }
    }
}

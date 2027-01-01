import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Everything that's yours except the music files: listens, likes, playlists, names and lyrics.
struct Backup: Codable {
    struct SavedSong: Codable {
        var id: UUID
        var sourceName: String
        var title: String
        var artist: String
        var album: String
        var genre: String
        var addedAt: Date
        var likedAt: Date?
        var playCount: Int
        var secondsListened: Double
        var lastPlayedAt: Date?
        var lyrics: String?
    }
    struct SavedListen: Codable {
        var songID: UUID
        var title: String
        var artist: String
        var genre: String
        var startedAt: Date
        var seconds: Double
        var skipped: Bool
    }
    struct SavedPlaylist: Codable {
        var id: UUID
        var name: String
        var createdAt: Date
        var songIDs: [UUID]
    }
    struct Summary: Equatable { var listens = 0; var playlists = 0; var waiting = 0 }
    enum Trouble: Error { case notABackup, tooNew }

    var version: Int
    var made: Date
    var songs: [SavedSong]
    var listens: [SavedListen]
    var playlists: [SavedPlaylist]

    @MainActor
    static func make(_ context: ModelContext) throws -> Data {
        let songs = try context.fetch(FetchDescriptor<Song>())
        let listens = try context.fetch(FetchDescriptor<PlayEvent>())
        let playlists = try context.fetch(FetchDescriptor<Playlist>())
        var saved: [SavedSong] = songs.map { (s: Song) -> SavedSong in
            let file = LyricsStore.folder.appendingPathComponent(s.id.uuidString + ".lrc")
            let lyrics = try? String(contentsOf: file, encoding: .utf8)
            return SavedSong(id: s.id, sourceName: s.sourceName, title: s.title, artist: s.artist, album: s.album, genre: s.genre,
                             addedAt: s.addedAt, likedAt: s.likedAt, playCount: s.playCount, secondsListened: s.secondsListened,
                             lastPlayedAt: s.lastPlayedAt, lyrics: lyrics)
        }
        // Songs from an earlier backup that haven't been added back yet still count.
        let here = Set(songs.map(\.sourceName))
        saved += waiting().filter { !here.contains($0.sourceName) }
        let events: [SavedListen] = listens.map { (e: PlayEvent) -> SavedListen in
            SavedListen(songID: e.songID, title: e.title, artist: e.artist, genre: e.genre, startedAt: e.startedAt, seconds: e.seconds, skipped: e.skipped)
        }
        let lists: [SavedPlaylist] = playlists.map { (p: Playlist) -> SavedPlaylist in
            SavedPlaylist(id: p.id, name: p.name, createdAt: p.createdAt, songIDs: p.songIDs)
        }
        return try JSONEncoder().encode(Backup(version: 1, made: Date(), songs: saved, listens: events, playlists: lists))
    }

    /// Adds a backup to what's already here. Doing it twice changes nothing.
    @MainActor
    static func restore(_ data: Data, into context: ModelContext) throws -> Summary {
        struct Version: Decodable { let version: Int }
        guard let v = try? JSONDecoder().decode(Version.self, from: data) else { throw Trouble.notABackup }
        guard v.version <= 1 else { throw Trouble.tooNew }
        guard let backup = try? JSONDecoder().decode(Backup.self, from: data) else { throw Trouble.notABackup }

        let songs = try context.fetch(FetchDescriptor<Song>())
        let byFile = Dictionary(songs.map { ($0.sourceName, $0) }, uniquingKeysWith: { a, _ in a })
        var summary = Summary()
        // Songs you added again have a new id. This leads from the old one to the new one.
        var now: [UUID: UUID] = [:]
        var later = waiting()
        for s in backup.songs {
            if let song = byFile[s.sourceName] {
                now[s.id] = song.id
                fill(song, from: s, isNewer: song.addedAt > backup.made, context: context)
            } else if !later.contains(where: { $0.sourceName == s.sourceName }) {
                later.append(s)
            }
        }
        summary.waiting = later.count
        setWaiting(later)

        func stamp(_ id: UUID, _ date: Date) -> String {
            let ms = Int((date.timeIntervalSince1970 * 1000).rounded())
            return "\(id)|\(ms)"
        }
        let old = try context.fetch(FetchDescriptor<PlayEvent>())
        var known = Set(old.map { stamp($0.songID, $0.startedAt) })
        for l in backup.listens {
            let id = now[l.songID] ?? l.songID
            guard known.insert(stamp(id, l.startedAt)).inserted else { continue }
            context.insert(PlayEvent(songID: id, title: l.title, artist: l.artist, genre: l.genre,
                                     startedAt: l.startedAt, seconds: l.seconds, skipped: l.skipped))
            summary.listens += 1
        }

        let mine = try context.fetch(FetchDescriptor<Playlist>())
        for p in backup.playlists {
            let ids = p.songIDs.map { now[$0] ?? $0 }
            if let match = mine.first(where: { $0.id == p.id }) ?? mine.first(where: { $0.name == p.name }) {
                let have = Set(match.songIDs)
                let extra = ids.filter { !have.contains($0) }
                if !extra.isEmpty { match.songIDs += extra }
            } else {
                let list = Playlist(name: p.name, songIDs: ids)
                list.id = p.id
                list.createdAt = p.createdAt
                context.insert(list)
                summary.playlists += 1
            }
        }
        try context.save()
        return summary
    }

    @MainActor
    private static func fill(_ song: Song, from s: SavedSong, isNewer: Bool, context: ModelContext) {
        if song.likedAt == nil { song.likedAt = s.likedAt }
        if let text = s.lyrics, GetReady.needsLyrics(song) { LyricsStore.save(text, id: song.id) }
        if isNewer {
            // Added again after the backup was made, so the backup knows this song better.
            song.playCount += s.playCount
            song.secondsListened += s.secondsListened
            song.addedAt = s.addedAt
            LibraryKeeper.edit(song, title: s.title, artist: s.artist, album: s.album, genre: s.genre, context: context)
        } else {
            song.playCount = max(song.playCount, s.playCount)
            song.secondsListened = max(song.secondsListened, s.secondsListened)
        }
        if let last = s.lastPlayedAt { song.lastPlayedAt = max(song.lastPlayedAt ?? last, last) }
    }

    // MARK: - Songs that aren't back yet

    private static var waitingFile: URL {
        let folder = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("waiting-songs.json")
    }

    static func waiting() -> [SavedSong] {
        guard let data = try? Data(contentsOf: waitingFile) else { return [] }
        return (try? JSONDecoder().decode([SavedSong].self, from: data)) ?? []
    }

    private static func setWaiting(_ list: [SavedSong]) {
        guard !list.isEmpty else { try? FileManager.default.removeItem(at: waitingFile); return }
        do { try JSONEncoder().encode(list).write(to: waitingFile, options: .atomic) } catch { Log.write("Couldn't keep the waiting songs: \(error)") }
    }

    /// Called when a file comes in. Gives the song its old identity back, so playlists and Wrapped find it.
    @MainActor
    static func welcomeBack(_ song: Song) {
        var list = waiting()
        guard let i = list.firstIndex(where: { $0.sourceName == song.sourceName }) else { return }
        let s = list.remove(at: i)
        song.id = s.id
        song.title = s.title
        song.artist = s.artist
        song.album = s.album
        song.genre = s.genre
        song.addedAt = s.addedAt
        song.likedAt = s.likedAt
        song.playCount = s.playCount
        song.secondsListened = s.secondsListened
        song.lastPlayedAt = s.lastPlayedAt
        if let text = s.lyrics { LyricsStore.save(text, id: s.id) }
        setWaiting(list)
    }
}

/// Lets the Files app save a backup.
struct BackupFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

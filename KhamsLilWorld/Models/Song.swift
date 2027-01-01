import Foundation
import SwiftData

/// One song in your library. The audio file lives in Documents/Music.
@Model
final class Song {
    @Attribute(.unique) var id: UUID
    var title: String
    var artist: String
    var album: String
    var genre: String
    var duration: Double
    /// File name inside Documents/Music.
    var fileName: String
    /// The name the file had when you imported it, used to skip duplicates.
    var sourceName: String
    @Attribute(.externalStorage) var artwork: Data?
    var addedAt: Date

    // Measured on the phone by BeatAnalyzer.
    var bpm: Double?
    /// Roughly 0 (calm) to 1 (intense).
    var energy: Double?
    // Filled in later by the PC companion (Phase 2).
    var musicalKey: String?

    // Listening stats.
    var playCount: Int
    var secondsListened: Double
    var lastPlayedAt: Date?
    /// When you tapped the heart, or nil.
    var likedAt: Date?
    /// Goes up when you change the cover, so screens know to redraw it.
    var artVersion: Int = 0

    init(title: String, artist: String, album: String, genre: String,
         duration: Double, fileName: String, sourceName: String, artwork: Data?) {
        self.id = UUID()
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.duration = duration
        self.fileName = fileName
        self.sourceName = sourceName
        self.artwork = artwork
        self.addedAt = Date()
        self.playCount = 0
        self.secondsListened = 0
    }

    var fileURL: URL { MusicFolders.music.appendingPathComponent(fileName) }
}

/// One listen, saved for your stats and Wrapped.
@Model
final class PlayEvent {
    var songID: UUID
    var title: String
    var artist: String
    var genre: String
    var startedAt: Date
    var seconds: Double
    var skipped: Bool

    init(song: Song, startedAt: Date, seconds: Double, skipped: Bool) {
        self.songID = song.id
        self.title = song.title
        self.artist = song.artist
        self.genre = song.genre
        self.startedAt = startedAt
        self.seconds = seconds
        self.skipped = skipped
    }

    /// For bringing back a backup.
    init(songID: UUID, title: String, artist: String, genre: String, startedAt: Date, seconds: Double, skipped: Bool) {
        self.songID = songID
        self.title = title
        self.artist = artist
        self.genre = genre
        self.startedAt = startedAt
        self.seconds = seconds
        self.skipped = skipped
    }
}

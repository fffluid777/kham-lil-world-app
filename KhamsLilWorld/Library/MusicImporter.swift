import AVFoundation
import Foundation
import SwiftData

/// Brings audio files into the library.
/// Two ways in: the Files picker inside the app, or dropping files on the app
/// from your PC with Apple Devices (File Sharing), which lands them in Documents.
@MainActor
enum MusicImporter {
    private static var isScanning = false
    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "alac", "caf"]

    /// Files chosen in the Files picker. They're copied, the originals stay put.
    @discardableResult
    static func importPicked(_ urls: [URL], into context: ModelContext) async -> Int {
        var added = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if await add(url, move: false, context: context) { added += 1 }
        }
        save(context)
        return added
    }

    /// Songs dropped into the app's Documents folder from a PC. They're moved into Music.
    @discardableResult
    static func scanDocuments(into context: ModelContext) async -> Int {
        // Opening the app can ask for two scans at once; one is enough.
        guard !isScanning else { return 0 }
        isScanning = true
        defer { isScanning = false }
        let fm = FileManager.default
        var candidates: [URL] = []
        let roots = [MusicFolders.documents, MusicFolders.documents.appendingPathComponent("Inbox")]
        for root in roots {
            let items = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            candidates += items.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
            // Lyrics files that came along with the songs.
            for lrc in items where lrc.pathExtension.lowercased() == "lrc" {
                let name = lrc.deletingPathExtension().lastPathComponent + ".lrc"
                let dest = LyricsStore.folder.appendingPathComponent(name)
                try? fm.removeItem(at: dest)
                do { try fm.moveItem(at: lrc, to: dest) } catch { Log.write("Couldn't bring in lyrics \(name): \(error.localizedDescription)") }
            }
        }
        var added = 0
        for url in candidates {
            if await add(url, move: true, context: context) { added += 1 }
        }
        if added > 0 { Log.write("Imported \(added) song(s) from File Sharing") }
        save(context)
        return added
    }

    private static func add(_ source: URL, move: Bool, context: ModelContext) async -> Bool {
        guard audioExtensions.contains(source.pathExtension.lowercased()) else { return false }
        let fm = FileManager.default
        let original = source.lastPathComponent

        let existing = (try? context.fetch(FetchDescriptor<Song>())) ?? []
        if existing.contains(where: { $0.sourceName == original }) {
            if move { try? fm.removeItem(at: source) }
            return false
        }

        let name = uniqueName(for: original)
        let dest = MusicFolders.music.appendingPathComponent(name)
        do {
            if move { try fm.moveItem(at: source, to: dest) } else { try fm.copyItem(at: source, to: dest) }
        } catch {
            Log.write("Couldn't bring in \(original): \(error.localizedDescription)")
            return false
        }

        let meta = await readMetadata(dest)
        let names = SongCleaner.tidy(title: meta.title, artist: meta.artist, album: meta.album, genre: meta.genre, fileName: original)
        var cover = meta.artwork
        if let picture = cover {
            cover = await Task.detached { SongCleaner.trimBars(picture) }.value ?? picture
        }
        let song = Song(
            title: names.title,
            artist: names.artist ?? "Unknown artist",
            album: names.album,
            genre: names.genre ?? "Unknown",
            duration: meta.duration,
            fileName: name,
            sourceName: original,
            artwork: cover
        )
        Backup.welcomeBack(song)
        context.insert(song)
        return true
    }

    private static func uniqueName(for name: String) -> String {
        let fm = FileManager.default
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var n = 2
        while fm.fileExists(atPath: MusicFolders.music.appendingPathComponent(candidate).path) {
            candidate = "\(base) \(n).\(ext)"
            n += 1
        }
        return candidate
    }

    private static func save(_ context: ModelContext) {
        do { try context.save() } catch { Log.write("Save failed: \(error)") }
    }

    struct Metadata {
        var title: String?
        var artist: String?
        var album: String?
        var genre: String?
        var artwork: Data?
        var duration: Double = 0
    }

    static func readMetadata(_ url: URL) async -> Metadata {
        var meta = Metadata()
        let asset = AVURLAsset(url: url)

        if let time = try? await asset.load(.duration), time.seconds.isFinite {
            meta.duration = time.seconds
        }

        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                switch item.commonKey {
                case .commonKeyTitle?: meta.title = try? await item.load(.stringValue)
                case .commonKeyArtist?: meta.artist = try? await item.load(.stringValue)
                case .commonKeyAlbumName?: meta.album = try? await item.load(.stringValue)
                case .commonKeyArtwork?: meta.artwork = try? await item.load(.dataValue)
                default: break
                }
            }
        }

        let genreIDs: [AVMetadataIdentifier] = [.id3MetadataContentType, .iTunesMetadataUserGenre, .quickTimeMetadataGenre]
        if let items = try? await asset.load(.metadata) {
            for item in items where meta.genre == nil {
                if let id = item.identifier, genreIDs.contains(id) {
                    meta.genre = try? await item.load(.stringValue)
                }
            }
        }

        return meta
    }
}

extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

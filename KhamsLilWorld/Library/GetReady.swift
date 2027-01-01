import Foundation
import SwiftData

/// Looks up a song's genre and album with Apple's free music search. Only the title and artist are sent.
enum SongFinder {
    struct Found: Equatable { let genre: String; let album: String? }
    enum Trouble: Error { case busy }

    private struct Reply: Decodable { let results: [Match] }
    private struct Match: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let primaryGenreName: String?
        let trackTimeMillis: Double?
    }

    static func find(title: String, artist: String, duration: Double) async throws -> Found? {
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [URLQueryItem(name: "term", value: "\(artist) \(bare(title))"),
                            URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "15")]
        // "+" would otherwise be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!, timeoutInterval: 15)
        request.setValue("lil-music-player/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 403 || status == 429 { throw Trouble.busy }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return pick(data, title: title, artist: artist, duration: duration)
    }

    static func pick(_ data: Data, title: String, artist: String, duration: Double) -> Found? {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        let wantTitle = SongCleaner.key(bare(title)), wantArtist = SongCleaner.key(artist)
        guard !wantTitle.isEmpty, !wantArtist.isEmpty else { return nil }
        // Both names have to fit. A wrong genre is worse than none.
        let fits = reply.results.filter { (m: Match) -> Bool in
            let t = SongCleaner.key(bare(m.trackName ?? "")), a = SongCleaner.key(m.artistName ?? "")
            return t == wantTitle && !a.isEmpty && (a.contains(wantArtist) || wantArtist.contains(a))
        }
        func gap(_ m: Match) -> Double { abs((m.trackTimeMillis ?? 0) / 1000 - duration) }
        guard let best = fits.min(by: { gap($0) < gap($1) }),
              let genre = SongCleaner.realGenre(best.primaryGenreName) else { return nil }
        var album: String?
        if gap(best) <= 4, let name = best.collectionName {
            album = name.replacing(#/ - (?:Single|EP)$/#, with: "").nonEmpty
        }
        return Found(genre: genre, album: album)
    }

    /// The title without brackets, so "Song (feat. X)" still matches "Song".
    private static func bare(_ title: String) -> String {
        title.replacing(#/\s*[\(\[][^\)\]]*[\)\]]/#, with: "").nonEmpty ?? title
    }
}

/// Fetches what your songs are missing while you have internet, so everything works offline later.
@MainActor
@Observable
final class GetReady {
    private(set) var running = false
    private(set) var done = 0
    private(set) var total = 0
    private(set) var current: Song?
    private(set) var foundLyrics = 0
    private(set) var foundGenres = 0
    private(set) var note: String?
    /// Songs still without lyrics or a genre. Nil until counted.
    private(set) var missingLyrics: Int?
    private(set) var missingGenres: Int?
    @ObservationIgnored private var task: Task<Void, Never>?

    static func needsGenre(_ s: Song) -> Bool { s.genre == "Unknown" && s.artist != "Unknown artist" }
    static func needsLyrics(_ s: Song) -> Bool { LyricsStore.saved(sourceName: s.sourceName, id: s.id) == nil }

    func count(_ songs: [Song]) {
        missingLyrics = songs.filter { Self.needsLyrics($0) }.count
        missingGenres = songs.filter { Self.needsGenre($0) }.count
    }

    func start(_ songs: [Song], context: ModelContext) {
        guard !running else { return }
        let todo = songs.filter { Self.needsGenre($0) || Self.needsLyrics($0) }
        running = true
        done = 0; total = todo.count; foundLyrics = 0; foundGenres = 0; note = nil
        task = Task {
            await run(todo, context: context)
            current = nil
            running = false
            count((try? context.fetch(FetchDescriptor<Song>())) ?? [])
        }
    }

    func stop() { task?.cancel() }

    private static func isHere(_ song: Song) -> Bool { !song.isDeleted && song.modelContext != nil }

    private func run(_ todo: [Song], context: ModelContext) async {
        for (i, song) in todo.enumerated() {
            guard !Task.isCancelled else { note = "Stopped. What was found is saved."; return }
            guard Self.isHere(song) else { done += 1; continue }
            current = song
            do {
                if Self.needsLyrics(song) {
                    let text = try await LyricsStore.download(title: song.title, artist: song.artist, duration: song.duration)
                    if let text, Self.isHere(song) {
                        LyricsStore.save(text, id: song.id)
                        foundLyrics += 1
                    }
                }
                if Self.isHere(song), Self.needsGenre(song) {
                    let began = Date()
                    let found = try await SongFinder.find(title: song.title, artist: song.artist, duration: song.duration)
                    if let found, Self.isHere(song) {
                        let album = song.album.nonEmpty ?? found.album ?? ""
                        LibraryKeeper.edit(song, title: song.title, artist: song.artist, album: album, genre: found.genre, context: context)
                        foundGenres += 1
                    }
                    // Apple allows about 20 of these a minute.
                    let rest = 3.2 - Date().timeIntervalSince(began)
                    if rest > 0, i + 1 < todo.count { try await Task.sleep(for: .seconds(rest)) }
                }
            } catch is SongFinder.Trouble {
                note = "The music search needs a break. Try again in a few minutes."
                return
            } catch {
                if Task.isCancelled { note = "Stopped. What was found is saved."; return }
                Log.write("Getting ready stopped at \(done) of \(total): \(error.localizedDescription)")
                note = "Couldn't reach the internet. What was found is saved, so you can carry on later."
                return
            }
            done += 1
        }
    }
}

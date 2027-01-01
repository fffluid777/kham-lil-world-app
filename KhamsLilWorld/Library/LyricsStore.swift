import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    /// Nil when the lyrics have no timing.
    let time: Double?
    let text: String
}

/// Lyrics live in Documents/Lyrics as .lrc files, so they work offline once saved.
/// They come from a .lrc file you drop in with the song, or from LRCLIB, a free lyrics database.
enum LyricsStore {
    static var folder: URL {
        let url = MusicFolders.documents.appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Your own file wins over a downloaded one.
    static func saved(sourceName: String, id: UUID) -> [LyricLine]? {
        let base = (sourceName as NSString).deletingPathExtension
        for name in [base, id.uuidString] {
            let url = folder.appendingPathComponent(name + ".lrc")
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let lines = parse(text)
                if !lines.isEmpty { return lines }
            }
        }
        return nil
    }

    /// Sets aside a .lrc file you dropped in, so lyrics you pick by hand win over it. It's renamed, not deleted.
    static func removeOwn(sourceName: String) {
        let url = folder.appendingPathComponent((sourceName as NSString).deletingPathExtension + ".lrc")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let aside = url.appendingPathExtension("old")
        try? FileManager.default.removeItem(at: aside)
        do { try FileManager.default.moveItem(at: url, to: aside) } catch { Log.write("Couldn't set aside \(url.lastPathComponent): \(error)") }
    }

    static func save(_ text: String, id: UUID) {
        let url = folder.appendingPathComponent(id.uuidString + ".lrc")
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { Log.write("Couldn't save lyrics: \(error)") }
    }

    static func parse(_ text: String) -> [LyricLine] {
        let stamp = #/\[(\d+):(\d+(?:\.\d+)?)\]/#
        var timed: [(Double, String)] = []
        var plain: [String] = []
        // Some lyrics also time every word, like <00:12.42>. Only the lines' times are used.
        let wordStamp = #/<\d+:\d+(?:\.\d+)?>\s*/#
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.replacing(wordStamp, with: "").trimmingCharacters(in: .whitespaces)
            let matches = line.matches(of: stamp)
            if matches.isEmpty {
                // Skip headers like [ar:Artist].
                if line.hasPrefix("["), line.hasSuffix("]"), line.contains(":") { continue }
                plain.append(line)
            } else {
                let words = line.replacing(stamp, with: "").trimmingCharacters(in: .whitespaces)
                for m in matches {
                    let time = (Double(m.output.1) ?? 0) * 60 + (Double(m.output.2) ?? 0)
                    timed.append((time, words.isEmpty ? "♪" : words))
                }
            }
        }
        if !timed.isEmpty {
            return timed.sorted { $0.0 < $1.0 }.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
        }
        return plain.filter { !$0.isEmpty }.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) }
    }

    // MARK: - Finding the right lyrics

    /// One set of lyrics from the database.
    struct Choice: Identifiable, Equatable {
        let id: Int
        let title: String
        let artist: String
        let duration: Double
        let text: String
        /// Has a time for every line.
        let timed: Bool
        /// How sure we are. Above 0 is good enough to use without asking.
        let score: Double
    }

    private struct Match: Decodable {
        let id: Int?
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// The best lyrics for a song, or nil when nothing really fits. Only the title and artist are sent.
    static func download(title: String, artist: String, duration: Double) async throws -> String? {
        try await choices(title: title, artist: artist, duration: duration).first { $0.score > 0 }?.text
    }

    /// Everything that could be this song, best first.
    static func choices(title: String, artist: String, duration: Double) async throws -> [Choice] {
        var title = SongCleaner.dropJunk(title)
        var artist: String? = artist == "Unknown artist" ? nil : artist
        // Files without tags are often named "Artist - Title".
        if artist == nil, let parts = LibraryKeeper.split(title) {
            artist = parts.artist
            title = parts.title
        }
        let short = bare(title)
        // From exact to loose. Stops as soon as one fits with timing.
        var tries: [[URLQueryItem]] = []
        if let artist {
            tries.append([.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)])
            let lead = leadArtist(artist)
            if short != title || lead != artist {
                tries.append([.init(name: "track_name", value: short), .init(name: "artist_name", value: lead)])
            }
            tries.append([.init(name: "q", value: "\(lead) \(short)")])
        }
        tries.append([.init(name: "track_name", value: short)])

        var all: [Choice] = []
        for items in tries {
            for match in try await search(items) {
                guard let c = judge(match, title: title, artist: artist, duration: duration, id: all.count),
                      !all.contains(where: { $0.text == c.text }) else { continue }
                all.append(c)
            }
            if all.contains(where: { $0.score > 0 && $0.timed }) { break }
        }
        return all.sorted { $0.score > $1.score }
    }

    private static func search(_ items: [URLQueryItem]) async throws -> [Match] {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = items
        // "+" would otherwise be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!, timeoutInterval: 15)
        request.setValue("lil-music-player/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode([Match].self, from: data)
    }

    /// Compares names and length, because the wrong song's words are worse than none.
    private static func judge(_ m: Match, title: String, artist: String?, duration: Double, id: Int) -> Choice? {
        let synced = m.syncedLyrics?.nonEmpty
        guard let text = synced ?? m.plainLyrics?.nonEmpty else { return nil }
        let theirTitle = m.trackName ?? "", theirArtist = m.artistName ?? ""
        let gap = abs((m.duration ?? 100_000) - duration)

        let a = SongCleaner.key(bare(title)), b = SongCleaner.key(bare(theirTitle))
        let sameTitle = !a.isEmpty && a == b
        let nearTitle = min(a.count, b.count) >= 4 && (a.contains(b) || b.contains(a))
        let sameArtist = artist.map { share($0, theirArtist) } ?? false

        // Remixes and live versions have other timing, and often other words.
        let versions = ["remix", "live", "acoustic", "sped up", "slowed", "instrumental"]
        let otherVersion = versions.contains { title.lowercased().contains($0) != theirTitle.lowercased().contains($0) }

        // A different version of the song would drift out of time, so timed lyrics need the same length.
        let timed = synced != nil && gap <= 4
        var score = sameTitle ? 4.0 : (nearTitle ? 2 : -14)
        score += sameArtist ? 4 : (artist == nil ? (gap <= 2 ? 0 : -8) : -12)
        score += gap <= 1.5 ? 3 : (gap <= 4 ? 2 : (gap <= 15 ? -1 : -3))
        score += timed ? 3 : 0
        score -= otherVersion ? 4 : 0
        let words = timed ? text : (m.plainLyrics?.nonEmpty ?? text)
        return Choice(id: id, title: theirTitle, artist: theirArtist, duration: m.duration ?? 0, text: words,
                      timed: timed, score: score)
    }

    /// The title without brackets, so "Song (feat. X)" still matches "Song".
    private static func bare(_ title: String) -> String {
        let cut = title.replacing(#/\s*[\(\[][^\)\]]*[\)\]]/#, with: "")
            .replacing(#/(?i)\s+(?:feat|ft)\.?\s+.*$/#, with: "")
        return cut.nonEmpty ?? title
    }

    private static func names(_ artist: String) -> [String] {
        artist.split(separator: #/(?i)\s*(?:,|&|;|/|\sx\s|\sand\s|\bfeat\.?\s|\bft\.?\s|\bfeaturing\s|\bwith\s)\s*/#).map { String($0) }
    }
    private static func leadArtist(_ artist: String) -> String { names(artist).first?.nonEmpty ?? artist }

    /// True when at least one artist is in both.
    private static func share(_ a: String, _ b: String) -> Bool {
        let one = SongCleaner.key(a), two = SongCleaner.key(b)
        if !one.isEmpty, one == two { return true }
        let left = Set(names(a).map(SongCleaner.key)), right = Set(names(b).map(SongCleaner.key))
        return !left.intersection(right).subtracting([""]).isEmpty
    }

    // MARK: - Moving lyrics a little earlier or later

    /// Seconds to add to every line. Your recording may start later than the one the lyrics were made for.
    static func shift(_ id: UUID) -> Double {
        (UserDefaults.standard.dictionary(forKey: "lyricShift")?[id.uuidString] as? Double) ?? 0
    }
    static func setShift(_ seconds: Double, id: UUID) {
        var all = UserDefaults.standard.dictionary(forKey: "lyricShift") ?? [:]
        if abs(seconds) < 0.01 { all.removeValue(forKey: id.uuidString) } else { all[id.uuidString] = seconds }
        UserDefaults.standard.set(all, forKey: "lyricShift")
    }
}

/// Finds lyrics for every song by itself, whenever there's internet, so they're there when you press play.
@MainActor
enum LyricsFinder {
    private static var running = false

    static func catchUp(_ songs: [Song]) async {
        guard !running else { return }
        running = true
        defer { running = false }
        // Songs that had no lyrics are tried again after two weeks.
        var tried = UserDefaults.standard.dictionary(forKey: "lyricsTried") as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        let todo = songs.filter { now - (tried["\($0.id)"] ?? 0) > 14 * 86_400 && GetReady.needsLyrics($0) }
        for song in todo {
            guard !song.isDeleted, song.modelContext != nil else { continue }
            let id = song.id
            do {
                let text = try await LyricsStore.download(title: song.title, artist: song.artist, duration: song.duration)
                if let text, !song.isDeleted, song.modelContext != nil, GetReady.needsLyrics(song) { LyricsStore.save(text, id: id) }
                tried["\(id)"] = now
                UserDefaults.standard.set(tried, forKey: "lyricsTried")
                // One at a time with a breath in between, because the lyrics site is free for everyone.
                try await Task.sleep(for: .seconds(0.7))
            } catch {
                Log.write("Lyrics catch-up stopped: \(error.localizedDescription)")
                return
            }
        }
    }
}

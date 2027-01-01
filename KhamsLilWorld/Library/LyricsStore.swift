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

    static func save(_ text: String, id: UUID) {
        let url = folder.appendingPathComponent(id.uuidString + ".lrc")
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { Log.write("Couldn't save lyrics: \(error)") }
    }

    static func parse(_ text: String) -> [LyricLine] {
        let stamp = #/\[(\d+):(\d+(?:\.\d+)?)\]/#
        var timed: [(Double, String)] = []
        var plain: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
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

    private struct Match: Decodable {
        let duration: Double?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// Looks the song up online. Only the title and artist are sent. Returns nil when nothing fits.
    static func download(title: String, artist: String, duration: Double) async throws -> String? {
        var title = title
        var artist: String? = artist == "Unknown artist" ? nil : artist
        // Files without tags are often named "Artist - Title".
        if artist == nil, let dash = title.range(of: " - ") {
            artist = String(title[..<dash.lowerBound])
            title = String(title[dash.upperBound...])
        }
        title = title.replacing(#/(?i)\s*[\(\[][^\)\]]*(official|lyric|audio|video|visuali[sz]er|remaster)[^\)\]]*[\)\]]/#, with: "")

        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = [URLQueryItem(name: "track_name", value: title)]
        if let artist { parts.queryItems?.append(URLQueryItem(name: "artist_name", value: artist)) }
        // "+" would otherwise be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!, timeoutInterval: 15)
        request.setValue("lil-music-player/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let matches = try JSONDecoder().decode([Match].self, from: data)

        // A different version of the song would drift out of time, so the length has to match.
        func gap(_ m: Match) -> Double { abs((m.duration ?? .infinity) - duration) }
        let close = matches.filter { gap($0) <= 4 }.sorted { gap($0) < gap($1) }
        if let synced = close.lazy.compactMap({ $0.syncedLyrics?.nonEmpty }).first { return synced }
        if let plain = close.lazy.compactMap({ $0.plainLyrics?.nonEmpty }).first { return plain }
        // Words are still useful without timing, but only if we know who the artist is.
        return artist == nil ? nil : matches.lazy.compactMap { $0.plainLyrics?.nonEmpty }.first
    }
}

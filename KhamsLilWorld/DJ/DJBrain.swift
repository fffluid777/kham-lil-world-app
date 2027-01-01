import Foundation

/// Turns "late night drive, no rap" into a set of songs. Runs entirely on the phone.
/// It works from keywords plus each song's genre, tempo, energy and your listening history.
enum DJBrain {
    struct Track {
        let id: UUID
        let title: String
        let artist: String
        let genre: String
        let bpm: Double?
        /// 0 is the calmest song in the library, 1 the most intense. Nil until it has been measured.
        let energy: Double?
        let plays: Int
    }

    struct Pick {
        var ids: [UUID] = []
        /// How the DJ names the set, as in "a late night set".
        var label = "mixed"
        /// Something you asked for that isn't in the library.
        var missing: String?
        /// False when nothing in the request made sense to the DJ.
        var understood = true
    }

    private struct Mood { let label: String; let words: [String]; let energy: Double; var genres: [String] = [] }

    // Checked in order, so the more specific phrases come first.
    private static let moods: [Mood] = [
        Mood(label: "sleepy", words: ["sleep", "sleepy", "asleep", "bedtime", "nap"], energy: 0.02, genres: ["ambient", "classical"]),
        Mood(label: "focus", words: ["focus", "study", "studying", "homework", "concentrate", "reading", "work"], energy: 0.25, genres: ["lo fi", "lofi", "ambient", "jazz"]),
        Mood(label: "hype", words: ["hype", "hyped", "gym", "workout", "work out", "lift", "running", "pump", "rage", "lit", "turn up", "energy", "energetic", "intense", "go crazy"], energy: 0.97),
        Mood(label: "party", words: ["party", "dance", "dancing", "club", "pregame", "bounce"], energy: 0.82, genres: ["dance", "house", "pop"]),
        Mood(label: "heartbreak", words: ["heartbreak", "heartbroken", "sad", "cry", "crying", "hurt", "lonely", "depressed", "miss her", "miss him", "miss them", "breakup"], energy: 0.12),
        Mood(label: "romantic", words: ["romantic", "love", "date", "crush", "slow dance", "sexy"], energy: 0.32, genres: ["r&b", "soul"]),
        Mood(label: "feel-good", words: ["happy", "feel good", "good mood", "sunny", "summer", "smile", "upbeat", "fun"], energy: 0.68),
        Mood(label: "late night", words: ["late night", "night", "midnight", "2am", "3am", "after dark"], energy: 0.3),
        Mood(label: "driving", words: ["drive", "driving", "road trip", "cruise", "cruising", "car"], energy: 0.58),
        Mood(label: "chill", words: ["chill", "chilling", "relax", "relaxing", "calm", "mellow", "easy", "soft", "vibe out", "laid back", "rain", "rainy", "quiet"], energy: 0.18, genres: ["lo fi", "lofi"])
    ]

    /// First entry is how the DJ says it; all of them match what you type and what the file's genre tag says.
    private static let genres: [[String]] = [
        ["hip hop", "hiphop", "rap", "trap", "drill"],
        ["R&B", "r&b", "rnb", "r and b", "soul"],
        ["K-pop", "k pop", "kpop"],
        ["indie", "alternative", "alt"],
        ["pop"],
        ["rock", "punk", "grunge"],
        ["metal"],
        ["electronic", "edm", "house", "techno", "dubstep", "dance", "drum and bass", "trance"],
        ["lo-fi", "lo fi", "lofi"],
        ["jazz"], ["blues"], ["classical"], ["country"], ["folk", "acoustic"],
        ["reggae", "dancehall"], ["latin", "reggaeton", "salsa"], ["afrobeats", "afrobeat", "afro"],
        ["gospel", "worship"], ["Bollywood", "bollywood", "hindi"], ["ambient"]
    ]

    static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        let kept = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "&" ? Character(scalar) : " "
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// Whole-word search, so "rap" doesn't match "therapy".
    private static func has(_ phrase: String, in text: String) -> Bool {
        let p = normalize(phrase)
        return !p.isEmpty && " \(text) ".contains(" \(p) ")
    }

    private static func genre(_ names: [String], matches track: Track) -> Bool {
        let g = normalize(track.genre)
        return names.contains { has($0, in: g) }
    }

    /// `jitter` is how much luck plays in; tests set it to 0.
    static func pick(_ request: String, from all: [Track], current: Track? = nil,
                     excluding used: Set<UUID> = [], limit: Int = 15, jitter: Double = 0.25) -> Pick {
        var result = Pick()
        let text = normalize(request)

        // What was asked for.
        var wanted: [[String]] = []
        var banned: [[String]] = []
        for names in genres {
            guard let hit = names.first(where: { has($0, in: text) }) else { continue }
            let negated = ["no", "not", "without", "no more", "except"].contains { has("\($0) \(hit)", in: text) }
            if negated { banned.append(names) } else { wanted.append(names) }
        }
        let artists = Set(all.map(\.artist)).filter { $0 != "Unknown artist" && $0.count > 1 && has($0, in: text) }
        let artist = artists.max { $0.count < $1.count }
        // A song title only counts as "play <title>" or on its own, because plenty of titles are everyday words.
        var titleText = text
        for lead in ["play me ", "play ", "put on "] where titleText.hasPrefix(lead) {
            titleText = String(titleText.dropFirst(lead.count))
            break
        }
        let asked = all.first { track in
            let t = normalize(track.title)
            return !t.isEmpty && (titleText == t || titleText == "\(t) by \(normalize(track.artist))")
        }
        let mood = moods.first { m in m.words.contains { has($0, in: text) } }
        let favorites = ["favorite", "favorites", "favourite", "favourites", "most played", "on repeat", "best songs"].contains { has($0, in: text) }
        let fresh = ["never played", "haven t heard", "haven t played", "fresh", "something new", "new songs", "forgot about"].contains { has($0, in: text) }
        let similar = ["like this", "similar", "more of this", "same vibe"].contains { has($0, in: text) }
        let up = ["faster", "harder", "louder", "more energy", "turn it up", "speed it up"].contains { has($0, in: text) }
        let down = ["slower", "calmer", "softer", "less energy", "slow it down", "calm it down"].contains { has($0, in: text) }
        let surprise = ["surprise me", "anything", "whatever", "shuffle", "random", "you pick"].contains { has($0, in: text) }

        var targetBPM: Double?
        let words = text.split(separator: " ")
        for (i, w) in words.enumerated() where i + 1 < words.count && words[i + 1] == "bpm" { targetBPM = Double(w) }

        var energy = mood?.energy
        let here = current?.energy ?? 0.5
        if up { energy = min(1, here + 0.35) }
        if down { energy = max(0, here - 0.35) }
        if similar, energy == nil { energy = here }

        result.understood = mood != nil || !wanted.isEmpty || !banned.isEmpty || artist != nil || asked != nil
            || favorites || fresh || similar || up || down || surprise || targetBPM != nil

        // Name the set.
        if let asked { result.label = asked.title }
        else if let artist { result.label = artist }
        else if let mood { result.label = mood.label }
        else if let names = wanted.first { result.label = names[0] }
        else if favorites { result.label = "favorites" }
        else if fresh { result.label = "fresh" }
        else if up { result.label = "faster" }
        else if down { result.label = "slower" }
        else if let targetBPM { result.label = "\(Int(targetBPM)) BPM" }

        let pool = all.filter { t in !used.contains(t.id) && !banned.contains { genre($0, matches: t) } }
        if let names = wanted.first, !all.contains(where: { t in wanted.contains { genre($0, matches: t) } }) {
            result.missing = names[0]
        }

        let mostPlays = Double(max(1, pool.map(\.plays).max() ?? 1))
        func score(_ t: Track) -> Double {
            var s = Double.random(in: 0...1) * jitter
            if t.id == asked?.id { s += 100 }
            if let artist, t.artist == artist { s += 6 }
            if wanted.contains(where: { genre($0, matches: t) }) { s += 4 }
            // Songs that haven't been measured yet sit in the middle.
            if let energy { s += 2.2 * (1 - abs((t.energy ?? 0.5) - energy)) }
            if let mood, mood.genres.contains(where: { has($0, in: normalize(t.genre)) }) { s += 0.6 }
            if let targetBPM, let bpm = t.bpm { s += 3 * max(0, 1 - abs(bpm - targetBPM) / 25) }
            if favorites { s += 3 * Double(t.plays) / mostPlays }
            if fresh { s += 3 * (1 - Double(t.plays) / mostPlays) }
            if similar, let current {
                if t.genre == current.genre, t.genre != "Unknown" { s += 1.5 }
                if t.artist == current.artist, t.artist != "Unknown artist" { s += 0.8 }
            }
            // Don't start with the song that's already on.
            if t.id == current?.id, asked?.id != t.id { s -= 1.5 }
            return s
        }
        // Small libraries get a smaller set, so a "sad" set doesn't end in party songs.
        let count = min(limit, pool.count, max(5, pool.count * 2 / 3))
        var ranked = pool.map { ($0, score($0)) }.sorted { $0.1 > $1.1 }.prefix(count).map(\.0)

        // Keep the same artist from coming up twice in a row, unless you asked for them.
        if artist == nil, ranked.count > 2 {
            for i in 1..<(ranked.count - 1) where ranked[i].artist == ranked[i - 1].artist && ranked[i].artist != "Unknown artist" {
                // Never trade away a genre you asked for just to mix up the artists.
                let fits = wanted.contains { genre($0, matches: ranked[i]) }
                if let j = ranked[(i + 1)...].firstIndex(where: { other in
                    other.artist != ranked[i].artist && (!fits || wanted.contains { genre($0, matches: other) })
                }) { ranked.swapAt(i, j) }
            }
        }
        result.ids = ranked.map(\.id)
        return result
    }

    /// Spreads energies evenly over 0...1, because loudness differs a lot between libraries.
    static func tracks(from songs: [Song]) -> [Track] {
        let sorted = songs.compactMap(\.energy).sorted()
        return songs.map { s in
            var rank: Double?
            if let e = s.energy, let i = sorted.firstIndex(where: { $0 >= e }) {
                rank = sorted.count > 1 ? Double(i) / Double(sorted.count - 1) : 0.5
            }
            return Track(id: s.id, title: s.title, artist: s.artist, genre: s.genre, bpm: s.bpm, energy: rank, plays: s.playCount)
        }
    }
}

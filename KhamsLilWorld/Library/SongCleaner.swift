import CoreGraphics
import Foundation
import UIKit

/// Songs off the internet often arrive as "Artist - Title (Official Audio)" with the genre "Music".
/// This turns them into proper names when they come in.
enum SongCleaner {
    struct Names: Equatable {
        var title: String
        /// Nil when nobody knows.
        var artist: String?
        var album: String
        var genre: String?
    }

    static func tidy(title: String?, artist: String?, album: String?, genre: String?, fileName: String) -> Names {
        let raw: String
        if let tagged = title?.nonEmpty {
            raw = tagged
        } else {
            raw = fromFile(fileName)
        }
        var name = dropJunk(raw)

        var who = artist?.nonEmpty
        var isChannel = false
        if let found = who {
            let plain = found.replacing(#/(?i)\s+-\s+topic$/#, with: "")
            if plain.lowercased().hasSuffix("vevo") {
                isChannel = true
                who = String(plain.dropLast(4)).nonEmpty
            } else {
                who = plain.nonEmpty
            }
            if let w = who, ["unknown", "unknownartist", "variousartists"].contains(key(w)) { who = nil }
        }

        if let parts = LibraryKeeper.split(name) {
            let left = key(parts.artist)
            if let w = who {
                let mine = key(w)
                if !mine.isEmpty, left == mine {
                    // "LunaParkVEVO" has no spaces, so the title's spelling is nicer.
                    if isChannel { who = parts.artist }
                    name = parts.title
                } else if !mine.isEmpty, startsWithName(parts.artist, w) {
                    // "Luna Park & Friends - Song" by Luna Park.
                    name = parts.title
                } else if !mine.isEmpty, key(parts.title) == mine {
                    name = parts.artist
                }
            } else {
                who = parts.artist
                name = parts.title
            }
        }

        var record = album?.nonEmpty ?? ""
        // Downloaders put the whole video title here, which isn't an album.
        if !record.isEmpty, title?.nonEmpty != nil, record != name, key(record) == key(raw) { record = "" }
        return Names(title: name.nonEmpty ?? raw, artist: who, album: record, genre: realGenre(genre))
    }

    /// Lowercase letters and digits only, for comparing names.
    static func key(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        return String(folded.filter { $0.isLetter || $0.isNumber })
    }

    private static func startsWithName(_ whole: String, _ start: String) -> Bool {
        guard whole.lowercased().hasPrefix(start.lowercased()) else { return false }
        let next = whole.dropFirst(start.count).first
        return next == " " || next == ","
    }

    private static func fromFile(_ fileName: String) -> String {
        var name = (fileName as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        name = name.replacing(#/^\s*\d{1,2}\s*[.\-]\s+/#, with: "")
        // File names lose their brackets: "Song Official Audio".
        let bare = name.replacing(#/(?i)\s+(?:official\s+)?(?:music\s+|lyrics?\s+)?(?:audio|video|lyrics)\s*$/#, with: "")
        return bare.nonEmpty ?? name
    }

    /// Takes out "(Official Video)", "[Lyrics]" and friends. Keeps "(feat. X)", "(Remix)" and "(Live)".
    static func dropJunk(_ title: String) -> String {
        let junk = #/(?i)\b(?:official|lyrics?|audio|video|visuali[sz]er|mv|m/v|hd|hq|4k|explicit)\b/#
        let keep = #/(?i)\b(?:remix|live|acoustic|version|feat|ft|featuring|edit|cover|instrumental|remaster|remastered)\b/#
        var s = title.replacing(#/\s*[\(\[]([^\)\]]*)[\)\]]/#) { (m: Regex<(Substring, Substring)>.Match) -> String in
            let inside = String(m.output.1)
            let isJunk = inside.firstMatch(of: junk) != nil && inside.firstMatch(of: keep) == nil
            return isJunk ? "" : String(m.output.0)
        }
        s = s.replacing(#/(?i)\s*[\-|]\s*(?:official\s+)?(?:music\s+|lyrics?\s+)?(?:audio|video|lyrics?|visuali[sz]er)\s*$/#, with: "")
        s = s.replacing(#/(?i)\s+official\s+(?:music\s+|lyrics?\s+)?(?:audio|video)\s*$/#, with: "")
        return s.nonEmpty ?? title
    }

    // MARK: - Genres

    private static let notGenres: Set<String> = ["music", "other", "unknown", "misc", "miscellaneous", "entertainment",
                                                 "peopleblogs", "none", "general", "youtube", "genre", "default", "undefined"]

    /// Nil for things that aren't really a genre. Old MP3s store a number, like "(13)" for Pop.
    static func realGenre(_ genre: String?) -> String? {
        guard var g = genre?.nonEmpty else { return nil }
        if let m = g.wholeMatch(of: #/\(?(\d{1,3})\)?\s*(.*)/#) {
            let number = Int(String(m.output.1)) ?? -1
            let words = String(m.output.2).nonEmpty
            if let words {
                if g.hasPrefix("(") { g = words }
            } else {
                guard numbered.indices.contains(number) else { return nil }
                g = numbered[number]
            }
        }
        return notGenres.contains(key(g)) ? nil : g
    }

    private static let numbered: [String] = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal",
        "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial",
        "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk",
        "Fusion", "Trance", "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise",
        "Alternative Rock", "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic",
        "Darkwave", "Techno-Industrial", "Electronic", "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta Rap",
        "Top 40", "Christian Rap", "Pop/Funk", "Jungle", "Native American", "Cabaret", "New Wave", "Psychedelic", "Rave", "Showtunes",
        "Trailer", "Lo-Fi", "Tribal", "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock"
    ]

    // MARK: - Covers

    /// Cuts off plain bars, like the ones around a video thumbnail. Nil when there are none.
    static func trimBars(_ data: Data) -> Data? {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        let n = 200
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = px.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        let top = bars(px, n, rows: true, from: 0, to: n)
        let side = bars(px, n, rows: false, from: top, to: n - top)
        guard top > 0 || side > 0 else { return nil }
        let w = CGFloat(image.width) / CGFloat(n)
        let h = CGFloat(image.height) / CGFloat(n)
        let rect = CGRect(x: CGFloat(side) * w, y: CGFloat(top) * h, width: CGFloat(n - 2 * side) * w, height: CGFloat(n - 2 * top) * h)
        guard let cut = image.cropping(to: rect.integral) else { return nil }
        return UIImage(cgImage: cut).jpegData(compressionQuality: 0.9)
    }

    /// How thick the matching bars on both ends are, or 0.
    private static func bars(_ px: [UInt8], _ n: Int, rows: Bool, from: Int, to: Int) -> Int {
        func spot(_ line: Int, _ i: Int) -> Int { (rows ? line * n + i : i * n + line) * 4 }
        // How much of a line looks different from the corner's color.
        func different(_ line: Int, _ corner: Int) -> Double {
            var off = 0
            for i in from..<to {
                let p = spot(line, i)
                for c in 0..<3 where abs(Int(px[p + c]) - Int(px[corner + c])) > 14 {
                    off += 1
                    break
                }
            }
            return Double(off) / Double(to - from)
        }
        let first = spot(0, from), last = spot(n - 1, from)
        var a = 0, b = 0
        while a < n / 2, different(a, first) < 0.01 { a += 1 }
        while b < n / 2, different(n - 1 - b, last) < 0.01 { b += 1 }
        // Bars come in pairs and stop at a sharp edge. A logo on a plain background doesn't.
        guard a >= 4, b >= 4, abs(a - b) <= 3, a < n * 3 / 10, b < n * 3 / 10 else { return 0 }
        // One of the two edges can be soft, when the photo is dark there.
        let edges = [different(a + 1, first), different(n - 2 - b, last)]
        guard edges.max() ?? 0 > 0.25, edges.min() ?? 0 > 0.1 else { return 0 }
        // One more line each side, so no sliver is left.
        return max(a, b) + 1
    }
}

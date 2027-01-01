import Foundation

/// How to hold one chord. Strings go from the thick low E to the thin high E.
struct GuitarShape: Equatable {
    /// 0...11 for C to B major, 12...23 for C to B minor.
    let chord: Int
    /// 0 is an open string, -1 is a string you don't play.
    let frets: [Int]
    /// 1 is your index finger, 4 your pinky, 0 is no finger.
    let fingers: [Int]
    /// 0 is the easiest.
    let effort: Double

    var name: String { Self.name(chord) }
    /// The fret the picture starts at.
    var firstFret: Int { (frets.max() ?? 0) <= 4 ? 1 : (frets.filter { $0 > 0 }.min() ?? 1) }

    static let noteNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    static func name(_ chord: Int) -> String { chord < 0 ? "–" : noteNames[chord % 12] + (chord >= 12 ? "m" : "") }

    private static let open: [Int: GuitarShape] = [
        7: GuitarShape(chord: 7, frets: [3, 2, 0, 0, 0, 3], fingers: [2, 1, 0, 0, 0, 3], effort: 0),
        0: GuitarShape(chord: 0, frets: [-1, 3, 2, 0, 1, 0], fingers: [0, 3, 2, 0, 1, 0], effort: 0.1),
        2: GuitarShape(chord: 2, frets: [-1, -1, 0, 2, 3, 2], fingers: [0, 0, 0, 1, 3, 2], effort: 0),
        4: GuitarShape(chord: 4, frets: [0, 2, 2, 1, 0, 0], fingers: [0, 2, 3, 1, 0, 0], effort: 0.1),
        9: GuitarShape(chord: 9, frets: [-1, 0, 2, 2, 2, 0], fingers: [0, 0, 1, 2, 3, 0], effort: 0.1),
        16: GuitarShape(chord: 16, frets: [0, 2, 2, 0, 0, 0], fingers: [0, 2, 3, 0, 0, 0], effort: 0),
        21: GuitarShape(chord: 21, frets: [-1, 0, 2, 2, 1, 0], fingers: [0, 0, 2, 3, 1, 0], effort: 0),
        14: GuitarShape(chord: 14, frets: [-1, -1, 0, 2, 3, 1], fingers: [0, 0, 0, 2, 3, 1], effort: 0.3)
    ]

    /// The easiest way to hold a chord. Chords with no open shape use four strings instead of a full barre.
    static func easiest(_ chord: Int) -> GuitarShape {
        if let shape = open[chord] { return shape }
        let root = chord % 12, minor = chord >= 12
        let e = (root + 8) % 12, a = (root + 3) % 12
        let effort = 1.2 + 0.05 * Double(min(e, a))
        if e <= a {
            return minor
                ? GuitarShape(chord: chord, frets: [-1, -1, e + 2, e, e, e], fingers: [0, 0, 3, 1, 1, 1], effort: effort)
                : GuitarShape(chord: chord, frets: [-1, -1, e + 2, e + 1, e, e], fingers: [0, 0, 3, 2, 1, 1], effort: effort - 0.2)
        }
        return minor
            ? GuitarShape(chord: chord, frets: [-1, -1, a + 2, a + 2, a + 1, a], fingers: [0, 0, 3, 4, 2, 1], effort: effort)
            : GuitarShape(chord: chord, frets: [-1, -1, a + 2, a + 2, a + 2, a], fingers: [0, 0, 2, 3, 4, 1], effort: effort)
    }

    /// The same chord moved by some semitones, up or down.
    static func move(_ chord: Int, by steps: Int) -> Int {
        guard chord >= 0 else { return chord }
        return ((chord % 12 + steps) % 12 + 12) % 12 + (chord >= 12 ? 12 : 0)
    }

    /// The capo fret that makes the whole song easiest to play.
    static func bestCapo(for spans: [ChordSpan], end: Double, pitch: Int) -> Int {
        var time = [Int: Double]()
        for (i, span) in spans.enumerated() where span.chord >= 0 {
            let until: Double = i + 1 < spans.count ? spans[i + 1].start : end
            time[span.chord, default: 0] += max(0, until - span.start)
        }
        let all = max(time.values.reduce(0, +), 0.001)
        func cost(_ capo: Int) -> Double {
            // A capo far up the neck is cramped, so it has to earn its place.
            var total = 0.02 * Double(capo)
            for (chord, seconds) in time {
                let effort: Double = easiest(move(chord, by: pitch - capo)).effort
                total += effort * seconds / all
            }
            return total
        }
        return (0...7).min { cost($0) < cost($1) } ?? 0
    }
}

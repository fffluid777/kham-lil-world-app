import Foundation

// This file uses nothing but Foundation, so the sound maths can be tested without an iPhone or a Mac.

/// Sound held in memory: a whole song, or one short clip.
final class Reel: @unchecked Sendable {
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    let count: Int
    let rate: Double

    init(count: Int, rate: Double) {
        self.count = max(count, 1)
        self.rate = rate
        left = .allocate(capacity: self.count)
        right = .allocate(capacity: self.count)
        left.initialize(repeating: 0, count: self.count)
        right.initialize(repeating: 0, count: self.count)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    var seconds: Double { Double(count) / rate }

    /// The sound between two samples, so it can be read at any speed and in any direction.
    @inline(__always)
    func read(_ x: Double) -> (Float, Float) {
        guard x >= 0, x < Double(count - 1) else { return (0, 0) }
        let k = Int(x)
        let f = Float(x - Double(k))
        return (left[k] + (left[k + 1] - left[k]) * f, right[k] + (right[k + 1] - right[k]) * f)
    }

    /// Draws a piece of the song along any path through time. `path` and `level` take seconds since the start.
    func draw(seconds: Double, path: (Double) -> Double, level: ((Double) -> Double)? = nil) -> Reel {
        let out = Reel(count: Int((seconds * rate).rounded()), rate: rate)
        let edge = Float(0.004 * rate)
        for i in 0..<out.count {
            let t = Double(i) / rate
            let (l, r) = read(path(t) * rate)
            let ends = min(1, min(Float(i), Float(out.count - i)) / edge)
            let v = Float(level?(t) ?? 1) * ends
            out.left[i] = l * v
            out.right[i] = r * v
        }
        return out
    }
}

/// Where the beats of a whole song fall.
struct BeatGrid: Equatable, Sendable {
    /// Seconds between beats.
    var beat: Double
    /// When one of the beats hits.
    var first: Double
    var bpm: Double { 60 / beat }

    /// The closest point on the grid, where `part` is a number of beats.
    func snap(_ time: Double, part: Double = 1) -> Double {
        let step = beat * part
        return first + ((time - first) / step).rounded() * step
    }

    /// How far into a step this moment is, in seconds.
    func into(_ time: Double, part: Double = 1) -> Double {
        let step = beat * part
        let x = (time - first).truncatingRemainder(dividingBy: step)
        return x < 0 ? x + step : x
    }

    static func find(in reel: Reel) -> BeatGrid? {
        let hop = Int((reel.rate * 0.005).rounded())
        let dt = Double(hop) / reel.rate
        let n = min(reel.count / hop, Int(240 / dt))
        guard Double(n) * dt > 8 else { return nil }

        // Smoothed first, so drums count more than hiss. Then only sudden rises matter.
        let soft = 1 - exp(-2 * Double.pi * 3500 / reel.rate)
        var hits = [Double](repeating: 0, count: n)
        var low = 0.0, lower = 0.0, last = 0.0, mean = 0.0
        for i in 0..<n {
            var sum = 0.0
            for j in (i * hop)..<((i + 1) * hop) {
                low += (Double(reel.left[j] + reel.right[j]) - low) * soft
                lower += (low - lower) * soft
                sum += lower * lower
            }
            let level = log((sum / Double(hop)).squareRoot() / 2 + 1e-3)
            hits[i] = i == 0 ? 0 : max(0, level - last)
            last = level
            mean += hits[i]
        }
        mean /= Double(n)
        guard mean > 1e-6 else { return nil }

        // How strongly the hits repeat at one tempo, and where in the cycle they land.
        func spin(_ bpm: Double, _ range: Range<Int>) -> (size: Double, angle: Double) {
            let w = -2 * Double.pi * bpm / 60 * dt
            let cr = cos(w), ci = sin(w)
            var a = 1.0, b = 0.0, x = 0.0, y = 0.0
            for i in range {
                let v = hits[i] - mean
                x += v * a
                y += v * b
                let z = a * cr - b * ci
                b = a * ci + b * cr
                a = z
            }
            return ((x * x + y * y).squareRoot(), atan2(y, x))
        }
        func score(_ bpm: Double, _ range: Range<Int>) -> Double {
            spin(bpm, range).size + spin(bpm * 2, range).size + spin(bpm * 4, range).size
        }

        // A rough look at four 20-second pieces, then an exact one over the whole song.
        let part = min(n, Int(20 / dt))
        let pieces = [0.15, 0.35, 0.55, 0.75].map { (f: Double) -> Range<Int> in
            let at = max(0, min(n - part, Int(Double(n) * f)))
            return at..<(at + part)
        }
        var best = 0.0, rough = 120.0
        for bpm in stride(from: 70.0, to: 170.0, by: 0.25) {
            let octaves = log2(bpm / 115) / 0.5
            let total = pieces.reduce(0.0) { $0 + score(bpm, $1) }
            let s = total * exp(-0.5 * octaves * octaves)
            if s > best { best = s; rough = bpm }
        }
        var top = 0.0, fine = rough
        for bpm in stride(from: rough - 0.5, through: rough + 0.5, by: 0.02) {
            let s = score(bpm, 0..<n)
            if s > top { top = s; fine = bpm }
        }

        // Which of the beat's four parts is the beat? The one where the most hits land.
        let period = 60 / fine, quarter = period / 4
        var shift = (-spin(fine * 4, 0..<n).angle / (2 * Double.pi) * quarter).truncatingRemainder(dividingBy: quarter)
        if shift < 0 { shift += quarter }
        var most = -1.0, first = shift
        for k in 0..<4 {
            let start = shift + Double(k) * quarter
            var sum = 0.0, times = 0.0, t = start
            while t < Double(n) * dt {
                let i = Int((t / dt).rounded())
                for j in (i - 2)...(i + 2) where j >= 0 && j < n { sum += hits[j] }
                times += 1
                t += period
            }
            if sum / times > most { most = sum / times; first = start }
        }
        return BeatGrid(beat: period, first: first)
    }
}

/// The moves that bend the song for a few beats. Each one ends where the song would have been.
enum Warp: String, CaseIterable, Identifiable, Sendable {
    case stutter, reverse, half, double, tape, shuffle, spin, dive
    case baby, chirp, transform, flare

    static let moves: [Warp] = [.stutter, .reverse, .half, .double, .tape, .shuffle, .spin, .dive]
    static let scratches: [Warp] = [.baby, .chirp, .transform, .flare]

    var id: String { rawValue }
    var name: String {
        switch self {
        case .half: return "Half speed"
        case .double: return "Double"
        case .tape: return "Tape stop"
        case .spin: return "Spin back"
        case .baby: return "Baby"
        default: return rawValue.capitalized
        }
    }
    var beats: Double {
        switch self {
        case .shuffle: return 8
        case .spin: return 2
        default: return 4
        }
    }

    /// Draws the move. `p` is where the song is when it starts and `b` is one beat, both in seconds.
    func draw(_ reel: Reel, at p: Double, beat b: Double) -> Reel {
        let d = beats * b
        let turn = 2 * Double.pi
        func frac(_ x: Double) -> Double { x - x.rounded(.down) }
        // Glides from one speed to another.
        func ease(_ from: Double, _ to: Double, _ secs: Double, _ t: Double) -> Double {
            from * t + (to - from) * t * t / (2 * secs)
        }
        func soft(_ x: Double, _ size: Double) -> Double { min(1, x / 0.003, (size - x) / 0.003) }

        switch self {
        case .stutter:
            // Half beats, then quarters, then eighths.
            func size(_ t: Double) -> Double { t < 2 * b ? b / 2 : (t < 3 * b ? b / 4 : b / 8) }
            return reel.draw(seconds: d, path: { p + $0.truncatingRemainder(dividingBy: size($0)) },
                             level: { soft($0.truncatingRemainder(dividingBy: size($0)), size($0)) })
        case .reverse:
            return reel.draw(seconds: d, path: { p + d * 0.5 - $0 })
        case .half:
            return reel.draw(seconds: d, path: { p + $0 / 2 })
        case .double:
            return reel.draw(seconds: d, path: { p + $0 * 2 })
        case .tape:
            let fall = d * 0.6
            let low = ease(1, 0, fall, fall)
            return reel.draw(seconds: d, path: { (t: Double) -> Double in
                t < fall ? p + ease(1, 0, fall, t) : p + low + ease(0, 1, d - fall, t - fall)
            })
        case .shuffle:
            // Half-beat slices in a new order every time. The first stays put.
            let h = b / 2
            let order = [0] + Array(1..<16).shuffled()
            return reel.draw(seconds: d, path: { (t: Double) -> Double in
                let slice = min(15, Int(t / h))
                return p + Double(order[slice]) * h + t.truncatingRemainder(dividingBy: h)
            }, level: { soft($0.truncatingRemainder(dividingBy: h), h) })
        case .spin:
            return reel.draw(seconds: d, path: { p - 9 * ($0 - $0 * $0 / (2 * d)) }, level: { 1 - 0.5 * $0 / d })
        case .dive:
            return reel.draw(seconds: d, path: { p + ease(1, 0.25, d, $0) })
        case .baby:
            return reel.draw(seconds: d, path: { p + 0.13 * (1 - cos(turn * $0 / (b / 2))) })
        case .chirp:
            let c = b / 2
            return reel.draw(seconds: d, path: { p + 0.17 * (1 - cos(turn * $0 / c)) }, level: { (t: Double) -> Double in
                let f = frac(t / c)
                return f < 0.36 || f > 0.64 ? 1 : 0
            })
        case .transform:
            return reel.draw(seconds: d, path: { p + 0.3 * (1 - cos(turn * $0 / (b * 2))) },
                             level: { frac($0 / (b / 4)) < 0.55 ? 1 : 0 })
        case .flare:
            return reel.draw(seconds: d, path: { p + 0.2 * (1 - cos(turn * $0 / b)) }, level: { (t: Double) -> Double in
                let f = frac(t / b * 2) * 3
                return f > 1 && frac(f) < 0.22 ? 0 : 1
            })
        }
    }
}

/// Drums and noises, all made from scratch.
enum Pad: Int, CaseIterable, Identifiable, Sendable {
    case kick, clap, horn, siren, laser, riser, roll, deep
    // Only used inside the drum beats.
    case snare, hat, open

    static let buttons: [Pad] = [.kick, .clap, .horn, .siren, .laser, .riser, .roll, .deep]
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .kick: return "Kick"
        case .clap: return "Clap"
        case .horn: return "Air horn"
        case .siren: return "Siren"
        case .laser: return "Laser"
        case .riser: return "Riser"
        case .roll: return "Snare roll"
        case .deep: return "808"
        case .snare: return "Snare"
        case .hat: return "Hat"
        case .open: return "Open hat"
        }
    }
    /// Waits for the beat before it plays.
    var onBeat: Bool { self != .horn && self != .siren && self != .laser }
}

enum DrumBeat: String, CaseIterable, Identifiable, Sendable {
    case house = "House", trap = "Trap", dembow = "Dembow", boom = "Boom bap"
    var id: String { rawValue }

    /// Which of the bar's 16 steps each drum plays on.
    var steps: [(pad: Pad, on: [Int])] {
        switch self {
        case .house: return [(.kick, [0, 4, 8, 12]), (.clap, [4, 12]), (.open, [2, 6, 10, 14]),
                             (.hat, [0, 1, 3, 4, 5, 7, 8, 9, 11, 12, 13, 15])]
        case .trap: return [(.deep, [0, 6, 10]), (.clap, [8]), (.hat, [0, 2, 4, 6, 7, 8, 10, 12, 13, 14, 15])]
        case .dembow: return [(.kick, [0, 4, 8, 12]), (.snare, [3, 6, 11, 14]), (.hat, [0, 2, 4, 6, 8, 10, 12, 14])]
        case .boom: return [(.kick, [0, 7, 10]), (.snare, [4, 12]), (.hat, [0, 2, 4, 6, 8, 10, 12, 14])]
        }
    }
}

/// Every drum and noise, drawn once for one sample rate and one tempo.
final class DrumKit: @unchecked Sendable {
    let sounds: [Reel]

    init(rate: Double, beat: Double) {
        sounds = Pad.allCases.map { DrumKit.make($0, rate: rate, beat: beat) }
    }

    private static func make(_ pad: Pad, rate: Double, beat: Double) -> Reel {
        let seconds: Double
        switch pad {
        case .siren: seconds = 1.6
        case .horn: seconds = 1.1
        case .riser: seconds = beat * 4 + 0.06
        case .roll: seconds = beat * 4 + 0.25
        case .deep: seconds = 0.72
        case .laser: seconds = 0.4
        default: seconds = 0.35
        }
        let out = Reel(count: Int(seconds * rate), rate: rate)
        var seed: UInt32 = 22_222 &+ UInt32(pad.rawValue)
        func hiss() -> Double {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Double(seed) / Double(UInt32.max) * 2 - 1
        }
        func add(_ i: Int, _ v: Double) {
            guard i >= 0, i < out.count else { return }
            out.left[i] += Float(v)
        }
        /// A note that can slide, fading away.
        func hum(_ shape: (Double) -> Double, at: Double, _ secs: Double, _ level: Double, _ from: Double, _ to: Double, fades: Bool = true) {
            var turn = 0.0
            let n = Int(secs * rate), start = Int(at * rate)
            for i in 0..<n {
                let x = Double(i) / Double(n)
                turn += from * pow(to / from, x) / rate
                let fade = fades ? pow(0.001 / level, x) : min(1, Double(i) / 90, (1 - x) * 4)
                add(start + i, shape(turn - turn.rounded(.down)) * level * fade)
            }
        }
        /// A burst of noise. Above `low` and, if given, below `high`.
        func puff(at: Double, _ secs: Double, _ level: Double, low: Double, high: Double? = nil) {
            let n = Int(secs * rate), start = Int(at * rate)
            let a = 1 - exp(-2 * Double.pi * low / rate), b = 1 - exp(-2 * Double.pi * (high ?? rate) / rate)
            var rumble = 0.0, smooth = 0.0
            for i in 0..<n {
                let v = hiss()
                rumble += (v - rumble) * a
                smooth += (v - rumble - smooth) * (high == nil ? 1 : b)
                add(start + i, smooth * level * pow(0.001 / level, Double(i) / Double(n)))
            }
        }
        let sine: (Double) -> Double = { sin(2 * Double.pi * $0) }
        let saw: (Double) -> Double = { 2 * $0 - 1 }
        let triangle: (Double) -> Double = { 1 - 4 * abs($0 - 0.5) }
        func snare(at: Double, _ v: Double) {
            hum(triangle, at: at, 0.14, 0.4 * v, 220, 150)
            puff(at: at, 0.2, 0.6 * v, low: 1500)
        }

        switch pad {
        case .kick:
            hum(sine, at: 0, 0.32, 0.95, 150, 42)
            puff(at: 0, 0.02, 0.3, low: 2000)
        case .deep:
            hum(sine, at: 0, 0.7, 0.9, 90, 38)
        case .snare:
            snare(at: 0, 1)
        case .clap:
            puff(at: 0, 0.02, 0.75, low: 900, high: 2600)
            puff(at: 0.011, 0.02, 0.75, low: 900, high: 2600)
            puff(at: 0.023, 0.22, 0.75, low: 900, high: 2600)
        case .hat:
            puff(at: 0, 0.045, 0.28, low: 7500)
        case .open:
            puff(at: 0, 0.22, 0.25, low: 7000)
        case .horn:
            for (at, secs) in [(0.0, 0.13), (0.16, 0.13), (0.32, 0.75)] {
                for hz in [440.0, 554, 659] { hum(saw, at: at, secs, 0.16, hz * 0.97, hz, fades: false) }
            }
        case .siren:
            var turn = 0.0
            for i in 0..<out.count {
                let t = Double(i) / rate
                turn += (700 + 320 * sin(2 * Double.pi * 2.5 * t)) / rate
                let on = turn - turn.rounded(.down) < 0.5 ? 1.0 : -1.0
                add(i, on * 0.14 * min(1, t / 0.01, (seconds - t) / 0.2))
            }
        case .laser:
            for at in [0.0, 0.12, 0.24] { hum(saw, at: at, 0.14, 0.22, 2600, 180) }
        case .riser:
            let n = Int(beat * 4 * rate)
            var low = 0.0, band = 0.0, turn = 0.0
            for i in 0..<min(n, out.count) {
                let x = Double(i) / Double(n)
                // Noise through a band that climbs from 300 to 7000 Hz.
                let f = 2 * sin(Double.pi * min(300 * pow(7000 / 300, x), rate / 7) / rate)
                low += f * band
                band += f * (hiss() - low - 0.9 * band)
                turn += 110 * pow(8, x) / rate
                let end = min(1, Double(n - i) / (0.02 * rate))
                let wind: Double = band * 0.45 * pow(50, x - 1)
                let tone: Double = saw(turn - turn.rounded(.down)) * 0.09 * x
                add(i, (wind + tone) * end)
            }
        case .roll:
            for i in 0..<16 { snare(at: Double(i) * beat / 4, 0.25 + Double(i) * 0.05) }
        }
        // The same in both ears, with no click at the end.
        let tail = Int(0.003 * rate)
        for i in 0..<out.count {
            out.left[i] *= min(1, Float(out.count - 1 - i) / Float(max(tail, 1)))
            out.right[i] = out.left[i]
        }
        return out
    }
}

/// Effects that can be stacked.
enum DeckEffect: String, CaseIterable, Identifiable, Sendable {
    case echo = "Echo", space = "Space", jet = "Jet", swirl = "Swirl", chop = "Chopper", wobble = "Wobble"
    case crush = "Crush", radio = "Radio", water = "Water", around = "8D", vinyl = "Vinyl"
    var id: String { rawValue }
    /// Echo and space come from Apple's own units. The rest are drawn below.
    var drawn: Bool { self != .echo && self != .space }
}

/// The drawn effects, one sample at a time.
struct EffectRack {
    /// 0 is off.
    var jet: Float = 0, swirl: Float = 0, chop: Float = 0, wobble: Float = 0
    var crush: Float = 0, radio: Float = 0, water: Float = 0, around: Float = 0, vinyl: Float = 0

    subscript(_ effect: DeckEffect) -> Float {
        get {
            switch effect {
            case .jet: return jet
            case .swirl: return swirl
            case .chop: return chop
            case .wobble: return wobble
            case .crush: return crush
            case .radio: return radio
            case .water: return water
            case .around: return around
            case .vinyl: return vinyl
            case .echo, .space: return 0
            }
        }
        set {
            switch effect {
            case .jet: jet = newValue
            case .swirl: swirl = newValue
            case .chop: chop = newValue
            case .wobble: wobble = newValue
            case .crush: crush = newValue
            case .radio: radio = newValue
            case .water: water = newValue
            case .around: around = newValue
            case .vinyl: vinyl = newValue
            case .echo, .space: break
            }
        }
    }
    var silent: Bool {
        jet + swirl + chop + wobble + crush + radio + water + around + vinyl < 0.0005
    }

    /// Slides towards other settings, so switching never clicks.
    mutating func ease(to goal: EffectRack, by k: Float) {
        jet += (goal.jet - jet) * k
        swirl += (goal.swirl - swirl) * k
        chop += (goal.chop - chop) * k
        wobble += (goal.wobble - wobble) * k
        crush += (goal.crush - crush) * k
        radio += (goal.radio - radio) * k
        water += (goal.water - water) * k
        around += (goal.around - around) * k
        vinyl += (goal.vinyl - vinyl) * k
    }
}

/// A filter that stays steady even while its pitch is moving.
struct Sweep {
    private var a1: Float = 0, a2: Float = 0, a3: Float = 0, k: Float = 1
    private var l1: Float = 0, l2: Float = 0, r1: Float = 0, r2: Float = 0

    mutating func set(hz: Double, q: Double, rate: Double) {
        let g = Float(tan(Double.pi * min(max(hz, 10), rate * 0.45) / rate))
        k = Float(1 / q)
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    /// Low and high part of both ears.
    mutating func run(_ l: Float, _ r: Float) -> (low: (Float, Float), high: (Float, Float)) {
        var v3 = l - l2
        var v1 = a1 * l1 + a2 * v3
        var v2 = l2 + a2 * l1 + a3 * v3
        l1 = 2 * v1 - l1
        l2 = 2 * v2 - l2
        let low = v2, high = l - k * v1 - v2
        v3 = r - r2
        v1 = a1 * r1 + a2 * v3
        v2 = r2 + a2 * r1 + a3 * v3
        r1 = 2 * v1 - r1
        r2 = 2 * v2 - r2
        return ((low, v2), (high, r - k * v1 - v2))
    }
}

/// One deck's song, played from memory. Unlike a file player it can loop, scratch, jump and warp
/// to the exact sample, and the beat keeps counting underneath all of it.
final class Tape: @unchecked Sendable {
    /// Held for moments only: by the screen to change something, by the sound thread while it draws one slice.
    private let lock = NSLock()
    private let rate: Double
    private var reel: Reel
    private var kit: DrumKit?

    private var playing = false
    private var playGain: Float = 0
    /// Where the song is, in samples.
    private var head: Double
    /// The same, but a loop doesn't pull it back, so drums keep steady time.
    private var flow: Double
    /// Samples played since the start, whatever the song was doing.
    private var clock = 0
    private var endedOnce = false

    /// The spot that was just left, fading out so a jump doesn't click.
    private var ghost = 0.0
    private var ghostGain: Float = 0

    private var loopStart = 0.0
    private var loopLength = 0.0

    private struct Over {
        var clip: Reel
        var from: Int
        var loops: Bool
        var leaving = false
    }
    /// A warp or a held repeat, playing instead of the song.
    private var over: Over?
    private var overGain: Float = 0
    private var mainGain: Float = 1

    private var hand = false
    private var handWant = 0.0
    private var handSpeed = 0.0

    /// While the clock is in here, the song is silent but its echo rings on.
    private var hush: Range<Int>?
    private var hushGain: Float = 1

    private var grid = BeatGrid(beat: 0.5, first: 0)
    private var pattern: [UInt16] = []
    private var nextStep = 0.0
    private var stepNumber = 0

    private struct Voice {
        var pad = 0
        /// Negative while it waits.
        var at = 0
        var gain: Float = 0
        var on = false
    }
    private var voices = [Voice](repeating: Voice(), count: 32)

    private var rack = EffectRack()
    private var goal = EffectRack()
    private var radioLow = Sweep(), radioHigh = Sweep(), crushTone = Sweep(), waterTone = Sweep(), wobbleTone = Sweep()
    private var lines: UnsafeMutablePointer<Float>
    private let lineSize = 4096
    private var linePosition = 0
    private var phaser = [Float](repeating: 0, count: 16)
    private var phaserAmount = [Float](repeating: 0, count: 4)
    private var swing = 0.0
    private var dustSeed: UInt32 = 7
    private var crackle: Float = 0

    private let slew: Float

    init(_ reel: Reel, at seconds: Double, playing: Bool) {
        self.reel = reel
        rate = reel.rate
        head = max(0, min(seconds * reel.rate, Double(reel.count - 1)))
        flow = head
        self.playing = playing
        slew = Float(1 / (0.004 * reel.rate))
        lines = .allocate(capacity: lineSize * 2)
        lines.initialize(repeating: 0, count: lineSize * 2)
        radioHigh.set(hz: 480, q: 0.9, rate: rate)
        radioLow.set(hz: 2900, q: 0.9, rate: rate)
        crushTone.set(hz: 5200, q: 0.7, rate: rate)
        waterTone.set(hz: 520, q: 3, rate: rate)
        wobbleTone.set(hz: 1500, q: 5, rate: rate)
    }

    deinit { lines.deallocate() }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    // MARK: What the screen reads

    /// Song position in seconds.
    var time: Double { locked { head / rate } }
    /// Seconds played since the start. Never jumps.
    var played: Double { locked { Double(clock) / rate } }
    var ended: Bool { locked { endedOnce } }
    var busy: Bool { locked { over != nil || hand } }

    // MARK: What the screen changes

    func setPlaying(_ on: Bool) { locked { playing = on } }

    func useBeat(_ grid: BeatGrid, kit: DrumKit) {
        locked {
            self.grid = grid
            self.kit = kit
            lineUpSteps()
        }
    }

    func setDrums(_ beat: DrumBeat?) {
        var bits = [UInt16](repeating: 0, count: Pad.allCases.count)
        for part in beat?.steps ?? [] { for step in part.on { bits[part.pad.rawValue] |= 1 << UInt16(step) } }
        locked {
            pattern = beat == nil ? [] : bits
            lineUpSteps()
        }
    }

    func setEffects(_ goal: EffectRack) { locked { self.goal = goal } }

    /// Jumps. Forgets any warp and puts the drums back on the song's own beat.
    func seek(to seconds: Double, keepLoop: Bool = false) {
        locked {
            if !keepLoop { loopLength = 0 }
            over?.leaving = true
            hush = nil
            move(to: seconds * rate)
            flow = head
            lineUpSteps()
        }
    }

    /// A small push to line up with another song.
    func shift(by seconds: Double) {
        locked {
            move(to: head + seconds * rate)
            flow += seconds * rate
            lineUpSteps()
        }
    }

    func setLoop(from start: Double, length: Double) {
        locked {
            let size = min(max(64, (length * rate).rounded()), Double(reel.count - 2))
            loopStart = max(0, min((start * rate).rounded(), Double(reel.count - 1) - size))
            loopLength = size
            if head >= loopStart + loopLength {
                move(to: loopStart + (head - loopStart).truncatingRemainder(dividingBy: loopLength))
            }
        }
    }

    func clearLoop() {
        locked {
            loopLength = 0
            flow = head
            lineUpSteps()
        }
    }

    /// Plays a move and drops back in on the beat. Returns how long it takes from now, or nil if one is running.
    func warp(_ kind: Warp, onBeat: Bool) -> Double? {
        guard let (song, start, p, beat) = locked({ () -> (Reel, Int, Double, Double)? in
            guard over == nil, !hand, playing else { return nil }
            let wait = waitForBeat(onBeat)
            return (reel, clock + wait, place(after: wait) / rate, grid.beat)
        }) else { return nil }
        // Drawn outside the lock. If that takes too long, it simply joins in a little later, still in time.
        let clip = kind.draw(song, at: p, beat: beat)
        return locked {
            guard over == nil, !hand else { return nil }
            over = Over(clip: clip, from: start, loops: false)
            overGain = 0
            return Double(start + clip.count - clock) / rate
        }
    }

    /// Repeats a short piece until `letGo`. The song keeps counting underneath.
    func hold(beats: Double, onBeat: Bool) -> Bool {
        guard let (song, start, p, beat) = locked({ () -> (Reel, Int, Double, Double)? in
            guard over == nil, !hand, playing else { return nil }
            let wait = waitForBeat(onBeat)
            return (reel, clock + wait, place(after: wait) / rate, grid.beat)
        }) else { return false }
        let clip = song.draw(seconds: beats * beat, path: { p + $0 })
        return locked {
            guard over == nil, !hand else { return false }
            over = Over(clip: clip, from: start, loops: true)
            overGain = 0
            return true
        }
    }

    func letGo() { locked { over?.leaving = true } }

    /// Your hand lands on the record.
    func grab() {
        locked {
            over = nil
            overGain = 0
            loopLength = 0
            hand = true
            handWant = head
            handSpeed = 0
        }
    }

    /// Moves the record under your hand by this many seconds of song.
    func push(_ seconds: Double) {
        locked { handWant = max(0, min(handWant + seconds * rate, Double(reel.count - 2))) }
    }

    func release() {
        locked {
            guard hand else { return }
            hand = false
            flow = head
            lineUpSteps()
        }
    }

    /// One beat more, then four beats of silence, so only the echo is left.
    func echoOut(onBeat: Bool) -> Double {
        locked {
            let wait = waitForBeat(onBeat), beat = Int(grid.beat * rate)
            hush = (clock + wait + beat)..<(clock + wait + beat * 5)
            return Double(wait + beat * 5) / rate
        }
    }

    func play(_ pad: Pad, onBeat: Bool) {
        locked { start(pad.rawValue, after: pad.onBeat && playing ? waitForBeat(onBeat) : 0, gain: 1) }
    }

    /// Where a spot on the grid comes next, in seconds from now. For starting something else in time.
    func nextBeat() -> Double {
        locked { (grid.beat - grid.into(flow / rate)).truncatingRemainder(dividingBy: grid.beat) }
    }

    // MARK: Inside the lock

    /// Samples until the next half beat, or none when it's close enough or "on beat" is off.
    private func waitForBeat(_ onBeat: Bool) -> Int {
        guard onBeat, playing else { return 0 }
        let half = grid.beat / 2, passed = grid.into(flow / rate, part: 0.5)
        return passed < 0.03 ? 0 : Int((half - passed) * rate)
    }

    private func place(after wait: Int) -> Double {
        let x = head + Double(wait)
        guard loopLength > 0, x >= loopStart + loopLength else { return x }
        return loopStart + (x - loopStart).truncatingRemainder(dividingBy: loopLength)
    }

    private func move(to sample: Double) {
        ghost = head
        ghostGain = 1
        head = max(0, min(sample, Double(reel.count - 1)))
        endedOnce = false
    }

    private func lineUpSteps() {
        let step = grid.beat * rate / 4, first = grid.first * rate
        stepNumber = Int(((flow - first) / step - 0.001).rounded(.up))
        nextStep = first + Double(stepNumber) * step
    }

    private func start(_ pad: Int, after wait: Int, gain: Float) {
        guard kit != nil else { return }
        // Takes a free voice, or the one that's furthest along.
        var pick = 0, furthest = -1
        for i in voices.indices {
            if !voices[i].on { pick = i; break }
            if voices[i].at > furthest { furthest = voices[i].at; pick = i }
        }
        voices[pick] = Voice(pad: pad, at: -wait, gain: gain, on: true)
    }

    // MARK: Drawing the sound

    /// Fills one slice. Called by the sound thread, so it must never wait for anything slow.
    func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ count: Int) {
        lock.lock()
        defer { lock.unlock() }
        var i = 0
        while i < count {
            // Slow-moving things change every 32 samples.
            let n = min(32, count - i)
            glide(n)
            for j in i..<(i + n) {
                let (l, r) = song()
                outL[j] = l
                outR[j] = r
            }
            drums(outL + i, outR + i, n)
            i += n
        }
    }

    @inline(__always)
    private func toward(_ value: inout Float, _ want: Float) {
        if value < want { value = min(want, value + slew) } else if value > want { value = max(want, value - slew) }
    }

    /// One sample of the song, with whatever is bending it.
    @inline(__always)
    private func song() -> (Float, Float) {
        if hand {
            // The record has some weight: it follows the hand a little late.
            handSpeed += ((handWant - head) / 1100 - handSpeed) * 0.004
            head = max(0, min(head + handSpeed, Double(reel.count - 1)))
            clock += 1
            let (l, r) = reel.read(head)
            let g = Float(min(1, abs(handSpeed) * 6))
            return dress(l * g, r * g)
        }
        toward(&playGain, playing ? 1 : 0)
        guard playing || playGain > 0 else { return (0, 0) }

        var covered = false
        var l: Float = 0, r: Float = 0
        if let o = over {
            let at = clock - o.from
            let past = !o.loops && at >= o.clip.count
            covered = at >= 0 && !o.leaving && !past
            toward(&overGain, covered ? 1 : 0)
            if at >= 0, !past {
                let k = at % o.clip.count
                l = o.clip.left[k] * overGain
                r = o.clip.right[k] * overGain
            }
            if past || (o.leaving && overGain <= 0) { over = nil; overGain = 0 }
        }
        toward(&mainGain, covered ? 0 : 1)
        if mainGain > 0 {
            let (a, b) = reel.read(head)
            var x = a, y = b
            if ghostGain > 0 {
                let (c, d) = reel.read(ghost)
                x = a * (1 - ghostGain) + c * ghostGain
                y = b * (1 - ghostGain) + d * ghostGain
            }
            l += x * mainGain
            r += y * mainGain
        }
        if ghostGain > 0 {
            ghost += 1
            ghostGain = max(0, ghostGain - slew)
        }

        head += 1
        flow += 1
        clock += 1
        if loopLength > 0, head >= loopStart + loopLength {
            ghost = head
            ghostGain = 1
            head -= loopLength
        } else if head >= Double(reel.count - 1) {
            head = Double(reel.count - 1)
            endedOnce = true
        }
        if let h = hush {
            toward(&hushGain, h.contains(clock) ? 0 : 1)
            if clock >= h.upperBound { hush = nil }
        } else {
            toward(&hushGain, 1)
        }
        let g = playGain * hushGain
        return dress(l * g, r * g)
    }

    /// Settings that move slowly: the sweeps inside effects.
    private func glide(_ n: Int) {
        rack.ease(to: goal, by: 0.02)
        guard !rack.silent else { return }
        swing += Double(n) / rate
        let turn = 2 * Double.pi * swing
        if rack.water > 0.001 { waterTone.set(hz: 520 + 260 * sin(turn * 0.45), q: 3, rate: rate) }
        if rack.wobble > 0.001 { wobbleTone.set(hz: 1500 + 1150 * sin(turn * 1.9), q: 5, rate: rate) }
        if rack.swirl > 0.001 {
            for (i, hz) in [350.0, 700, 1300, 2400].enumerated() {
                let w = tan(Double.pi * hz * (1 + 0.6 * sin(turn * 0.35)) / rate)
                phaserAmount[i] = Float((w - 1) / (w + 1))
            }
        }
    }

    /// Puts the effects on one sample.
    @inline(__always)
    private func dress(_ inL: Float, _ inR: Float) -> (Float, Float) {
        guard !rack.silent else { return (inL, inR) }
        var l = inL, r = inR
        if rack.crush > 0.001 {
            let a = crushTone.run((l * 7).rounded() / 7, (r * 7).rounded() / 7).low
            l += (a.0 - l) * rack.crush
            r += (a.1 - r) * rack.crush
        }
        if rack.radio > 0.001 {
            let h = radioHigh.run(l, r).high
            let a = radioLow.run(h.0, h.1).low
            l += (tanh(a.0 * 3) * 0.75 - l) * rack.radio
            r += (tanh(a.1 * 3) * 0.75 - r) * rack.radio
        }
        if rack.water > 0.001 {
            let a = waterTone.run(l, r).low
            l += (a.0 - l) * rack.water
            r += (a.1 - r) * rack.water
        }
        if rack.wobble > 0.001 {
            let a = wobbleTone.run(l, r).low
            l += (a.0 * 0.7 - l) * rack.wobble
            r += (a.1 * 0.7 - r) * rack.wobble
        }
        let dryL = l, dryR = r
        if rack.jet > 0.001 {
            // A copy that's a few thousandths of a second late, by an amount that keeps moving.
            let late = (0.004 + 0.003 * sin(2 * Double.pi * swing * 0.22)) * rate
            let x = Double(linePosition) - late + Double(lineSize)
            let k = Int(x), f = Float(x - Double(k)), a = k % lineSize, b = (k + 1) % lineSize
            let wetL = lines[a] + (lines[b] - lines[a]) * f
            let wetR = lines[lineSize + a] + (lines[lineSize + b] - lines[lineSize + a]) * f
            lines[linePosition] = dryL + wetL * 0.6
            lines[lineSize + linePosition] = dryR + wetR * 0.6
            linePosition = (linePosition + 1) % lineSize
            l += wetL * rack.jet
            r += wetR * rack.jet
        }
        if rack.swirl > 0.001 {
            var a = dryL, b = dryR
            for i in 0..<4 {
                let c = phaserAmount[i], at = i * 4
                let x = c * a + phaser[at] - c * phaser[at + 1]
                phaser[at] = a
                phaser[at + 1] = x
                let y = c * b + phaser[at + 2] - c * phaser[at + 3]
                phaser[at + 2] = b
                phaser[at + 3] = y
                a = x
                b = y
            }
            l += a * rack.swirl
            r += b * rack.swirl
        }
        if rack.chop > 0.001 {
            // On and off four times a beat. More means shorter bursts.
            let quarter = grid.beat / 4
            let x = grid.into(flow / rate, part: 0.25)
            let keep = quarter * Double(0.85 - rack.chop * 0.5)
            let open = Float(max(0, min(1, min(x, keep - x) / 0.003)))
            // Fully on well before the knob is, so it's a chop and not a wobble in loudness.
            let much = min(1, rack.chop * 4)
            l *= 1 - much + much * open
            r *= 1 - much + much * open
        }
        if rack.around > 0.001 {
            let side = Float(sin(2 * Double.pi * swing * 0.13)) * rack.around
            let a = (side + 1) * Float.pi / 4
            l *= cos(a) * 1.4142
            r *= sin(a) * 1.4142
        }
        if rack.vinyl > 0.001 {
            dustSeed = dustSeed &* 1_664_525 &+ 1_013_904_223
            let hiss = Float(dustSeed >> 8) / Float(1 << 23) - 1
            if dustSeed % 2205 == 0 { crackle = 0.1 + abs(hiss) * 0.4 }
            crackle *= 0.9
            let dust = (hiss * 0.012 + hiss * crackle) * rack.vinyl
            l += dust
            r += dust
        }
        return (l, r)
    }

    /// Starts the drums that fall in this slice, and adds everything that's ringing.
    private func drums(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int) {
        guard let kit else { return }
        if playing, !hand, !pattern.isEmpty {
            // `flow` is already past this slice.
            let began = flow - Double(n), step = grid.beat * rate / 4
            while nextStep < flow {
                let k = ((stepNumber % 16) + 16) % 16
                for pad in pattern.indices where pattern[pad] & (1 << UInt16(k)) != 0 {
                    start(pad, after: max(0, Int(nextStep - began)), gain: 0.8)
                }
                stepNumber += 1
                nextStep = grid.first * rate + Double(stepNumber) * step
            }
        }
        for v in voices.indices where voices[v].on {
            let sound = kit.sounds[voices[v].pad], gain = voices[v].gain
            var at = voices[v].at
            for j in 0..<n {
                if at >= sound.count { break }
                if at >= 0 {
                    outL[j] += sound.left[at] * gain
                    outR[j] += sound.right[at] * gain
                }
                at += 1
            }
            voices[v].at = at
            if at >= sound.count { voices[v].on = false }
        }
    }
}

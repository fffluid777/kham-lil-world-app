import Accelerate
import AVFoundation

/// A stretch of a song with one chord.
struct ChordSpan: Codable, Equatable {
    var start: Double
    /// 0...11 for C to B major, 12...23 for C to B minor, -1 for no chord.
    var chord: Int
}

struct SongChords: Codable, Equatable {
    var spans: [ChordSpan]
    /// How far the recording is from standard tuning, in semitones.
    var tuning: Double
}

/// Works out a song's chords on the phone: which notes are ringing at each moment, and which
/// major or minor chord fits them best without jumping around.
enum ChordFinder {
    private struct Frame {
        /// Pitch (as a MIDI note with decimals) and strength of every clear tone.
        var tones: [(pitch: Double, weight: Double)] = []
        var loudness = 0.0
    }

    /// Takes a few seconds, so call it off the main thread.
    static func find(in url: URL) -> SongChords? {
        guard let (samples, rate) = load(url) else { return nil }
        let n = 8192, hop = 2048
        guard samples.count > n * 3 else { return nil }
        let frames = listen(samples, rate: rate, n: n, hop: hop)
        guard !frames.isEmpty else { return nil }

        // Average how far tones sit from the nearest note, going around a circle so +0.5 and -0.5 match.
        var s = 0.0, c = 0.0
        for f in frames {
            for t in f.tones {
                s += t.weight * sin(2 * .pi * t.pitch)
                c += t.weight * cos(2 * .pi * t.pitch)
            }
        }
        let tuning = atan2(s, c) / (2 * .pi)

        let path = bestPath(frames.map { scores($0, tuning: tuning) })
        let typical = frames.map(\.loudness).sorted()[frames.count / 2]
        var spans: [ChordSpan] = []
        for (i, chord) in path.enumerated() {
            let now = frames[i].loudness < typical * 0.05 ? -1 : chord
            if spans.last?.chord == now { continue }
            let middle: Double = Double(i * hop) + Double(n - hop) / 2
            let time: Double = i == 0 ? 0 : middle / rate
            // A flicker shorter than a third of a second is a mistake, not a chord.
            if let last = spans.last, time - last.start < 0.35 {
                spans.removeLast()
                if spans.last?.chord == now { continue }
                spans.append(ChordSpan(start: last.start, chord: now))
            } else {
                spans.append(ChordSpan(start: time, chord: now))
            }
        }
        guard spans.contains(where: { $0.chord >= 0 }) else { return nil }
        return SongChords(spans: spans, tuning: tuning)
    }

    /// Mono, at half the usual sample rate: chords live in the lower notes.
    private static func load(_ url: URL) -> ([Float], Double)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let step = format.sampleRate > 30_000 ? 2 : 1
        let channels = min(2, Int(format.channelCount))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { return nil }
        var out: [Float] = []
        out.reserveCapacity(Int(file.length) / step + 1)
        while file.framePosition < file.length {
            do { try file.read(into: buffer) } catch { break }
            let count = Int(buffer.frameLength)
            guard count > 0, let data = buffer.floatChannelData else { break }
            var i = 0
            while i + step <= count {
                var sum: Float = 0
                for c in 0..<channels { for j in 0..<step { sum += data[c][i + j] } }
                out.append(sum / Float(channels * step))
                i += step
            }
        }
        return (out, format.sampleRate / Double(step))
    }

    private static func listen(_ samples: [Float], rate: Double, n: Int, hop: Int) -> [Frame] {
        let fft = RealFFT(size: n)
        let window: [Float] = (0..<n).map { (i: Int) -> Float in
            let turn: Double = 2 * Double.pi * Double(i) / Double(n)
            return Float(0.5 - 0.5 * cos(turn))
        }
        let low = Int((55 * Double(n) / rate).rounded(.up)), high = Int(1800 * Double(n) / rate)
        var x = [Float](repeating: 0, count: n)
        var frames: [Frame] = []
        var at = 0
        while at + n <= samples.count {
            samples.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + at, 1, window, 1, &x, 1, vDSP_Length(n)) }
            fft.forward(x)
            let mags: [Double] = ((low - 1)...(high + 1)).map { k in
                let re = Double(fft.re[k]), im = Double(fft.im[k])
                return (re * re + im * im).squareRoot()
            }
            var frame = Frame()
            let top = mags.max() ?? 0
            frame.loudness = top
            for i in 1..<(mags.count - 1) {
                let m = mags[i]
                guard m > mags[i - 1], m >= mags[i + 1], m > top * 0.01 else { continue }
                // Parabola through the peak, so the pitch is finer than one FFT step.
                let a = log(mags[i - 1] + 1e-9), b = log(m + 1e-9), d = log(mags[i + 1] + 1e-9)
                let bend: Double = a - 2 * b + d - 1e-12
                let offset: Double = 0.5 * (a - d) / bend
                let hz: Double = (Double(i + low - 1) + offset) * rate / Double(n)
                let pitch: Double = 69 + 12 * log2(hz / 440)
                frame.tones.append((pitch, m.squareRoot()))
            }
            frames.append(frame)
            at += hop
        }
        return frames
    }

    /// How well each of the 24 chords fits one moment.
    private static func scores(_ frame: Frame, tuning: Double) -> [Double] {
        var notes = [Double](repeating: 0, count: 12), bass = notes
        for tone in frame.tones {
            let pitch = tone.pitch - tuning
            let near = pitch.rounded()
            let weight = tone.weight * max(0, 1 - 2 * abs(pitch - near))
            let name = ((Int(near) % 12) + 12) % 12
            notes[name] += weight * (pitch < 76 ? 1 : 0.5)
            if pitch < 52 { bass[name] += weight }
        }
        let a = notes.reduce(0) { $0 + $1 * $1 }.squareRoot() + 1e-9
        let b = bass.reduce(0) { $0 + $1 * $1 }.squareRoot() + 1e-9
        return (0..<24).map { (chord: Int) -> Double in
            let root = chord % 12
            let third = (root + (chord < 12 ? 4 : 3)) % 12, fifth = (root + 7) % 12
            let sum: Double = notes[root] + notes[third] + notes[fifth]
            let fit: Double = sum / a / 1.7320508
            let low: Double = 0.35 * bass[root] / b
            return 7 * (fit + low)
        }
    }

    /// The most likely run of chords, where changing has to be worth it.
    private static func bestPath(_ scores: [[Double]]) -> [Int] {
        let change = 5.0
        var total = scores[0]
        var back: [[Int]] = []
        for now in scores.dropFirst() {
            let best = total.indices.max { total[$0] < total[$1] } ?? 0
            let jump = total[best] - change
            var from = Array(0..<24)
            for c in 0..<24 {
                if total[c] < jump { from[c] = best }
            }
            let before = total
            for c in 0..<24 { total[c] = max(before[c], jump) + now[c] }
            back.append(from)
        }
        var path = [total.indices.max { total[$0] < total[$1] } ?? 0]
        for from in back.reversed() { path.append(from[path[path.count - 1]]) }
        return path.reversed()
    }
}

/// Found chords are kept in Documents/Chords, so each song is only worked out once.
enum ChordStore {
    private static var folder: URL {
        let url = MusicFolders.documents.appendingPathComponent("Chords", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    static func saved(_ id: UUID) -> SongChords? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode(SongChords.self, from: data)
    }
    static func save(_ chords: SongChords, id: UUID) {
        do { try JSONEncoder().encode(chords).write(to: file(id), options: .atomic) } catch { Log.write("Couldn't save chords: \(error)") }
    }
    static func delete(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }
}

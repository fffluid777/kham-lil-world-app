import Accelerate
import AVFoundation

/// Where a song's music really starts and ends, and where its beats fall near both.
struct SongShape {
    struct Grid {
        /// Seconds between beats.
        var period: Double
        /// When one of the beats hits, in song time.
        var beat: Double
    }
    var start: Double
    var end: Double
    var intro: Grid?
    var outro: Grid?
}

/// How to get from one song into the next.
struct MixPlan {
    /// True when the beats can be lined up.
    var matched: Bool
    /// When the mix begins in the song that's ending, and how long it lasts.
    var outStart: Double
    var length: Double
    /// The spot in the next song that belongs on `outStart`.
    var inStart: Double
    /// Where to start reading the next song's file.
    var inFileStart: Double
    /// How much the next song is sped up or slowed down to fit.
    var ratio: Double

    static func make(from out: SongShape, outDuration: Double, to next: SongShape, inDuration: Double) -> MixPlan {
        let longest = min(outDuration, inDuration) / 4

        if let a = out.outro, let b = next.intro {
            // A 70 BPM song also fits a 140 BPM one: every other beat lands together.
            let ratio = [0.5, 1, 2].map { b.period * $0 / a.period }.min { abs(log($0)) < abs(log($1)) } ?? 1
            let beats = 16 * a.period <= 10 ? 16.0 : 8.0
            let length = beats * a.period
            if abs(ratio - 1) <= 0.08, length <= longest {
                let outStart = a.beat + floor((out.end - length - a.beat) / a.period) * a.period
                let inStart = b.beat + ceil((next.start - b.beat - 0.03) / b.period) * b.period
                return MixPlan(matched: true, outStart: outStart, length: length, inStart: max(0, inStart),
                               inFileStart: max(0, min(next.start, inStart)), ratio: ratio)
            }
        }
        let length = min(6, longest)
        return MixPlan(matched: false, outStart: out.end - length, length: length,
                       inStart: next.start, inFileStart: next.start, ratio: 1)
    }
}

extension BeatAnalyzer {
    /// Reads the whole song once. Takes about a second, so call it off the main thread.
    static func shape(of url: URL) -> SongShape? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let hop = 256
        let step = Double(hop) / format.sampleRate
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(hop * 512)) else { return nil }

        var rms: [Float] = []
        rms.reserveCapacity(Int(file.length) / hop + 1)
        while file.framePosition < file.length {
            do { try file.read(into: buffer) } catch { break }
            guard buffer.frameLength > 0, let data = buffer.floatChannelData?[0] else { break }
            var i = 0
            while i + hop <= Int(buffer.frameLength) {
                var value: Float = 0
                vDSP_rmsqv(data + i, 1, &value, vDSP_Length(hop))
                rms.append(value)
                i += hop
            }
        }
        let duration = Double(rms.count) * step
        guard duration > 10 else { return nil }

        // Loudness averaged over about half a second, to tell music from silence and fade-outs.
        let half = max(1, Int(0.25 / step))
        var sums: [Double] = [0]
        sums.reserveCapacity(rms.count + 1)
        for v in rms { sums.append(sums[sums.count - 1] + Double(v)) }
        let smooth = rms.indices.map { i -> Double in
            let lo = max(0, i - half), hi = min(rms.count, i + half + 1)
            return (sums[hi] - sums[lo]) / Double(hi - lo)
        }
        let typical = smooth.sorted()[smooth.count / 2]
        guard typical > 1e-5 else { return nil }

        let firstLoud = rms.firstIndex { Double($0) > typical * 0.1 } ?? 0
        let lastLoud = smooth.lastIndex { $0 > typical * 0.25 } ?? smooth.count - 1
        var shape = SongShape(start: min(Double(firstLoud) * step, 15),
                              end: max(Double(lastLoud + 1) * step, duration - 30))

        let onsets = onsetStrength(rms.map { log(1 + 100 * $0) })
        shape.intro = grid(onsets, from: shape.start, to: shape.start + 30, step: step)
        shape.outro = grid(onsets, from: shape.end - 30, to: shape.end, step: step)
        return shape
    }

    private static func onsetStrength(_ levels: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: levels.count)
        for i in 1..<max(levels.count, 1) { out[i] = max(0, levels[i] - levels[i - 1]) }
        return out
    }

    /// Finds the exact beat spacing and position in one stretch of a song.
    private static func grid(_ all: [Float], from: Double, to: Double, step: Double) -> SongShape.Grid? {
        let lo = max(0, Int(from / step)), hi = min(all.count, Int(to / step))
        guard Double(hi - lo) * step > 8 else { return nil }
        let raw = Array(all[lo..<hi])
        guard let bpm = tempo(raw, envelopeRate: 1 / step) else { return nil }

        // A little blur, so beats that fall between two steps still count.
        var hits = raw
        for i in 1..<(raw.count - 1) { hits[i] = 0.5 * raw[i - 1] + raw[i] + 0.5 * raw[i + 1] }
        let average = Double(hits.reduce(0, +)) / Double(hits.count)
        guard average > 0 else { return nil }

        let guess = 60 / bpm / step
        var best = (score: 0.0, period: guess, phase: 0.0)
        for percent in stride(from: -1.5, through: 1.5, by: 0.05) {
            let period = guess * (1 + percent / 100)
            for phase in 0..<Int(period) {
                var sum = 0.0
                var count = 0.0
                var x = Double(phase)
                while Int(x) + 1 < hits.count {
                    let i = Int(x)
                    let f = x - Double(i)
                    sum += Double(hits[i]) * (1 - f) + Double(hits[i + 1]) * f
                    count += 1
                    x += period
                }
                let score = sum / count
                if score > best.score { best = (score, period, Double(phase)) }
            }
        }
        // If the "beats" aren't clearly stronger than the rest, a plain fade sounds better.
        guard best.score > average * 1.7 else { return nil }
        return SongShape.Grid(period: best.period * step, beat: (Double(lo) + best.phase) * step)
    }
}

import Accelerate
import AVFoundation

/// Finds a song's tempo on the phone: measure how the loudness jumps over time,
/// then look for the spacing at which those jumps repeat.
enum BeatAnalyzer {
    struct Result {
        /// Nil when there's no clear beat.
        var bpm: Double?
        /// Roughly 0 (calm) to 1 (intense).
        var energy: Double
    }

    static func analyze(_ url: URL) -> Result? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        let hop = 512

        // Skip the intro and use up to 80 seconds.
        file.framePosition = file.length / 7
        let framesWanted = min(file.length - file.framePosition, AVAudioFramePosition(80 * rate))
        guard Double(framesWanted) > 8 * rate,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(hop * 256)) else { return nil }

        var levels: [Float] = []
        var power = 0.0
        var left = framesWanted
        while left > 0 {
            let count = AVAudioFrameCount(min(left, AVAudioFramePosition(buffer.frameCapacity)))
            do { try file.read(into: buffer, frameCount: count) } catch { break }
            guard buffer.frameLength > 0, let data = buffer.floatChannelData?[0] else { break }
            var i = 0
            while i + hop <= Int(buffer.frameLength) {
                var rms: Float = 0
                vDSP_rmsqv(data + i, 1, &rms, vDSP_Length(hop))
                levels.append(log(1 + 100 * rms))
                power += Double(rms * rms)
                i += hop
            }
            left -= AVAudioFramePosition(buffer.frameLength)
        }
        guard levels.count > 400 else { return nil }

        // Only sudden rises matter: that's where the hits are.
        var onsets = [Float](repeating: 0, count: levels.count)
        for i in 1..<levels.count { onsets[i] = max(0, levels[i] - levels[i - 1]) }
        let mean = onsets.reduce(0, +) / Float(onsets.count)

        // Intense songs are loud and full of hits.
        let loudness = 10 * log10(max(power / Double(levels.count), 1e-10))
        let loud = max(0, min(1, (loudness + 26) / 18))
        let hits = max(0, min(1, Double(mean) / 0.12))
        var result = Result(bpm: nil, energy: 0.6 * loud + 0.4 * hits)

        result.bpm = tempo(onsets, envelopeRate: rate / Double(hop))
        return result
    }

    /// The tempo at which the hits repeat, or nil when there's no real beat.
    static func tempo(_ strengths: [Float], envelopeRate: Double) -> Double? {
        var onsets = strengths
        let mean = onsets.reduce(0, +) / Float(max(onsets.count, 1))
        for i in onsets.indices { onsets[i] -= mean }

        let repeats = 8
        let maxLag = min(onsets.count / 2, Int(Double(repeats) * 60 / 70 * envelopeRate) + 3)
        var match = [Float](repeating: 0, count: maxLag)
        onsets.withUnsafeBufferPointer { p in
            for lag in 0..<maxLag {
                var sum: Float = 0
                let n = p.count - lag
                vDSP_dotpr(p.baseAddress!, 1, p.baseAddress! + lag, 1, &sum, vDSP_Length(n))
                match[lag] = sum / Float(n)
            }
        }
        // No hits at all, like a steady tone or silence.
        guard maxLag > 1, match[0] > 1e-6 else { return nil }

        var best = (bpm: 0.0, score: -Double.infinity)
        for tempo in stride(from: 70.0, through: 180.0, by: 0.25) {
            let lag = 60 / tempo * envelopeRate
            var total = 0.0
            var used = 0.0
            for k in 1...repeats {
                let x = lag * Double(k)
                let i = Int(x)
                guard i >= 1, i + 2 < maxLag else { break }
                // Hits rarely fall exactly on a step, so look at the neighbours too.
                let f = x - Double(i)
                total += Double(match[i]) * (1 - f) + Double(match[i + 1]) * f
                used += 1
            }
            guard used > 0 else { continue }
            // Gently prefer everyday tempos over half or double time.
            let octaves = log2(tempo / 115)
            let score = total / used * exp(-0.5 * octaves * octaves / 0.5)
            if score > best.score { best = (tempo, score) }
        }
        // The repeat has to be clear, otherwise there's no real beat.
        guard best.score > Double(match[0]) * 0.04 else { return nil }
        return best.bpm
    }
}

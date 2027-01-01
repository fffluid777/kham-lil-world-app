import Accelerate
import AVFoundation

/// Makes a karaoke version of a song on the phone.
/// Singers are almost always mixed dead center, while most instruments sit to one side. So for every
/// frequency, whatever is identical left and right gets taken out, except the bass and kick drum.
enum VocalRemover {
    enum Outcome { case done, mono, failed }

    static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Karaoke", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(for id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".caf") }

    /// Karaoke versions are big (about 10 MB a minute), so only the newest few stay. They can always be made again.
    static func tidy(keep: Int = 6) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(keep) { try? fm.removeItem(at: url) }
    }

    /// Takes several seconds, so call it off the main thread.
    static func make(from source: URL, to target: URL) -> Outcome {
        let temp = target.deletingPathExtension().appendingPathExtension("part.caf")
        let fm = FileManager.default
        try? fm.removeItem(at: temp)
        do {
            let outcome = try write(from: source, to: temp)
            guard outcome == .done else { try? fm.removeItem(at: temp); return outcome }
            try? fm.removeItem(at: target)
            try fm.moveItem(at: temp, to: target)
            return .done
        } catch {
            Log.write("Karaoke failed for \(source.lastPathComponent): \(error.localizedDescription)")
            try? fm.removeItem(at: temp)
            return .failed
        }
    }

    private static func write(from source: URL, to temp: URL) throws -> Outcome {
        let file = try AVAudioFile(forReading: source)
        let format = file.processingFormat
        guard format.channelCount == 2 else { return .mono }
        let rate = format.sampleRate
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let out = try AVAudioFile(forWriting: temp, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        let n = 4096, hop = 1024
        let fftL = RealFFT(size: n), fftR = RealFFT(size: n)
        // Used going in and coming out; four overlapping squared windows add up to 2.
        let window: [Float] = (0..<n).map { (i: Int) -> Float in
            let turn: Double = Double.pi * Double(i) / Double(n)
            return Float(sin(turn))
        }
        // Leaves the low end alone, so the bass line and kick survive.
        let reach: [Float] = (0..<(n / 2)).map { (k: Int) -> Float in
            let hz: Double = Double(k) * rate / Double(n)
            let part: Double = (hz - 140) / 40
            return Float(max(0.0, min(part, 1.0)))
        }

        var inL = [Float](repeating: 0, count: n), inR = inL
        var outL = inL, outR = inL, x = inL
        var middle = 0.0, sides = 0.0
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(hop * 32)),
              let done = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: AVAudioFrameCount(hop)) else { return .failed }

        // The first (n - hop) samples that come out are only the run-up.
        var toSkip = n - hop
        var left = Int(file.length)

        func step(_ newL: UnsafePointer<Float>?, _ newR: UnsafePointer<Float>?, _ count: Int) throws {
            inL.removeFirst(hop); inR.removeFirst(hop)
            for i in 0..<hop {
                let l = i < count ? (newL?[i] ?? 0) : 0, r = i < count ? (newR?[i] ?? 0) : 0
                inL.append(l); inR.append(r)
                middle += Double((l + r) * (l + r)); sides += Double((l - r) * (l - r))
            }
            vDSP_vmul(inL, 1, window, 1, &x, 1, vDSP_Length(n)); fftL.forward(x)
            vDSP_vmul(inR, 1, window, 1, &x, 1, vDSP_Length(n)); fftR.forward(x)
            fftL.re.withUnsafeMutableBufferPointer { a in
                fftL.im.withUnsafeMutableBufferPointer { b in
                    fftR.re.withUnsafeMutableBufferPointer { c in
                        fftR.im.withUnsafeMutableBufferPointer { d in
                            for k in 1..<(n / 2) where reach[k] > 0 {
                                let leftPower: Float = a[k] * a[k] + b[k] * b[k]
                                let rightPower: Float = c[k] * c[k] + d[k] * d[k]
                                let power: Float = leftPower + rightPower
                                guard power > 1e-12 else { continue }
                                // 1 when both sides are the same, 0 or less when they have nothing in common.
                                let shared: Float = a[k] * c[k] + b[k] * d[k]
                                let same: Float = 2 * shared / power
                                let amount: Float = max(0, min((same - 0.55) / 0.35, 1))
                                let cut: Float = amount * reach[k] * 0.5
                                let re: Float = cut * (a[k] + c[k])
                                let im: Float = cut * (b[k] + d[k])
                                a[k] -= re; c[k] -= re
                                b[k] -= im; d[k] -= im
                            }
                        }
                    }
                }
            }
            fftL.inverse(into: &x)
            for i in 0..<n { outL[i] += x[i] * window[i] * 0.5 }
            fftR.inverse(into: &x)
            for i in 0..<n { outR[i] += x[i] * window[i] * 0.5 }

            if toSkip > 0 {
                toSkip -= hop
            } else if left > 0, let data = done.floatChannelData {
                let keep = min(hop, left)
                for i in 0..<keep {
                    data[0][i] = max(-1, min(outL[i], 1))
                    data[1][i] = max(-1, min(outR[i], 1))
                }
                done.frameLength = AVAudioFrameCount(keep)
                try out.write(from: done)
                left -= keep
            }
            outL.removeFirst(hop); outR.removeFirst(hop)
            outL.append(contentsOf: repeatElement(0, count: hop)); outR.append(contentsOf: repeatElement(0, count: hop))
        }

        while file.framePosition < file.length {
            try file.read(into: block)
            let count = Int(block.frameLength)
            guard count > 0, let data = block.floatChannelData else { break }
            var i = 0
            while i < count {
                try step(data[0] + i, data[1] + i, min(hop, count - i))
                i += hop
            }
        }
        var flushes = 0
        while left > 0, flushes < 8 { try step(nil, nil, 0); flushes += 1 }

        // The same sound in both ears means there's no "center" to take out.
        return sides < middle * 0.0005 ? .mono : .done
    }
}

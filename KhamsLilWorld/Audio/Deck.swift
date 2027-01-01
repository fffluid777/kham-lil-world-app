import AVFoundation

/// One turntable. The player has two, so the next song can start while this one ends.
/// Chain: file -> node -> pre (volume, makes everything 48 kHz stereo) -> time/pitch -> EQ -> shared bus.
@MainActor
final class Deck {
    let node = AVAudioPlayerNode()
    let pre = AVAudioMixerNode()
    private(set) var timePitch = AVAudioUnitTimePitch()
    let eq = AVAudioUnitEQ(numberOfBands: 2)

    private(set) var file: AVAudioFile?
    /// The file that's open: the song itself, or its karaoke version.
    private(set) var url: URL?
    var seekFrame: AVAudioFramePosition = 0
    /// Goes up whenever the schedule changes, so callbacks from older schedules can be ignored.
    var generation = 0
    /// Seconds of silence put in front of the song.
    private(set) var lead: Double = 0
    /// Extra speed to fit the other deck's tempo.
    var match: Double = 1
    private var format: AVAudioFormat?
    /// The song played from memory, while the DJ tools need it. See Tape.
    private(set) var tape: Tape?
    private var tapeNode: AVAudioSourceNode?

    var volume: Float {
        get { pre.outputVolume }
        set { pre.outputVolume = newValue }
    }
    /// 0 is untouched, 1 has no bass left.
    var bassCut: Float = 0 { didSet { eq.bands[0].gain = -26 * max(0, min(bassCut, 1)) } }
    /// 0 is off, 1 leaves only the top end.
    var thin: Float = 0 {
        didSet {
            eq.bands[1].bypass = thin < 0.01
            eq.bands[1].frequency = 30 * pow(30, max(0, min(thin, 1)))
        }
    }

    func install(in engine: AVAudioEngine, bus: AVAudioMixerNode, input: Int, format: AVAudioFormat) {
        let parts: [AVAudioNode] = [node, pre, timePitch, eq]
        parts.forEach(engine.attach)
        engine.connect(pre, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: bus, fromBus: 0, toBus: input, format: format)
        eq.bands[0].filterType = .lowShelf
        eq.bands[0].frequency = 180
        eq.bands[0].gain = 0
        eq.bands[0].bypass = false
        eq.bands[1].filterType = .highPass
        eq.bands[1].bypass = true
    }

    /// Swaps in a fresh tempo unit. Only while the engine is stopped: on a running one, the deck goes silent.
    func replaceTempoUnit(in engine: AVAudioEngine, format: AVAudioFormat) {
        let fresh = AVAudioUnitTimePitch()
        fresh.rate = timePitch.rate
        fresh.pitch = timePitch.pitch
        engine.attach(fresh)
        engine.detach(timePitch)
        engine.connect(pre, to: fresh, format: format)
        engine.connect(fresh, to: eq, format: format)
        timePitch = fresh
    }

    func open(_ url: URL, in engine: AVAudioEngine) throws {
        let new = try AVAudioFile(forReading: url)
        if new.processingFormat != format {
            engine.connect(node, to: pre, format: new.processingFormat)
            format = new.processingFormat
        }
        file = new
        self.url = url
    }

    func schedule(from frame: AVAudioFramePosition, lead: Double = 0, finished: @escaping @MainActor (Int) -> Void) {
        guard let file else { return }
        let start = max(0, min(frame, file.length))
        seekFrame = start
        self.lead = 0
        let rate = file.processingFormat.sampleRate
        let quiet = AVAudioFrameCount(max(0, lead) * rate)
        if quiet > 0, let silence = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: quiet),
           let channels = silence.floatChannelData {
            silence.frameLength = quiet
            for c in 0..<Int(file.processingFormat.channelCount) { channels[c].update(repeating: 0, count: Int(quiet)) }
            node.scheduleBuffer(silence, at: nil)
            self.lead = Double(quiet) / rate
        }
        let remaining = file.length - start
        guard remaining > 0 else { return }
        let gen = generation
        node.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(remaining), at: nil,
                             completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor in finished(gen) }
        }
    }

    /// Switches from the file to the same song in memory, at the same spot.
    func putOnTape(_ reel: Reel, at seconds: Double, playing: Bool, in engine: AVAudioEngine) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: reel.rate, channels: 2) else { return }
        halt()
        let tape = Tape(reel, at: seconds, playing: playing)
        let source = Self.source(for: tape, format: format)
        engine.attach(source)
        engine.connect(source, to: pre, fromBus: 0, toBus: 1, format: format)
        self.tape = tape
        tapeNode = source
    }

    /// Made outside the main actor, because the sound thread is what calls it.
    nonisolated private static func source(for tape: Tape, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { (_, _, count, list) -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count == 2, let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            tape.render(l, r, Int(count))
            return noErr
        }
    }

    private func dropTape() {
        tape?.setPlaying(false)
        tape = nil
        if let source = tapeNode { source.engine?.detach(source) }
        tapeNode = nil
    }

    var isRunning: Bool { tape != nil || node.isPlaying }

    func start() {
        if let tape { tape.setPlaying(true) } else { node.play() }
    }

    func pause() {
        if let tape { tape.setPlaying(false) } else { node.pause() }
    }

    /// Seconds of audio used since the last schedule, or nil when the deck isn't running.
    var played: Double? {
        if let tape { return tape.played }
        guard let nodeTime = node.lastRenderTime, let time = node.playerTime(forNodeTime: nodeTime) else { return nil }
        return Double(time.sampleTime) / time.sampleRate
    }

    /// Where the song is. Negative-going during the silent lead-in.
    var songTime: Double? {
        if let tape { return tape.time }
        guard let file, let played else { return nil }
        return Double(seekFrame) / file.processingFormat.sampleRate + played - lead
    }

    /// Forgets anything scheduled. The file stays open.
    func halt() {
        generation += 1
        dropTape()
        node.stop()
        lead = 0
    }

    func flatten() {
        volume = 1
        bassCut = 0
        thin = 0
    }

    /// Empty and silent, ready for another song.
    func clear() {
        halt()
        file = nil
        url = nil
        match = 1
        flatten()
    }
}

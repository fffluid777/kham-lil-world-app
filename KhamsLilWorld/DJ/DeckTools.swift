import AVFoundation
import Observation

extension Reel {
    /// Decodes a song into memory. Takes a second or so, so call it off the main thread.
    static func load(_ url: URL) -> Reel? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { return nil }
        let reel = Reel(count: Int(file.length), rate: format.sampleRate)
        var at = 0
        while at < reel.count {
            do { try file.read(into: buffer) } catch { break }
            let n = min(Int(buffer.frameLength), reel.count - at)
            guard n > 0, let data = buffer.floatChannelData else { break }
            (reel.left + at).update(from: data[0], count: n)
            (reel.right + at).update(from: data[format.channelCount > 1 ? 1 : 0], count: n)
            at += n
        }
        return at > 0 ? reel : nil
    }
}

/// Everything on the DJ deck that needs the song in memory: warps, scratching, held repeats, drums,
/// effects, saved spots and the second song.
@MainActor
@Observable
final class DeckTools {
    enum Ready { case idle, loading, ready, tooLong, failed }

    /// A song with everything the deck needs to know about it.
    private struct Record: Sendable {
        var url: URL
        var reel: Reel
        var grid: BeatGrid
        var kit: DrumKit
    }

    private(set) var ready: Ready = .idle
    /// Everything lands on the beat.
    var onBeat = true
    private(set) var warping: Warp?
    /// Length of the held repeat, in beats.
    private(set) var holding: Double?
    private(set) var scratching = false
    private(set) var echoingOut = false
    private(set) var effects: Set<DeckEffect> = []
    var amount: Float = 0.6 { didSet { applyEffects() } }
    private(set) var drums: DrumBeat?
    private(set) var cues: [Double?] = [nil, nil, nil, nil]
    var wiping = false
    /// A short message for the screen.
    private(set) var tip: String?

    /// The second song.
    private(set) var secondTitle: String?
    private(set) var secondLoading = false
    private(set) var secondPlaying = false
    private(set) var blending = false
    /// 0 is only this song, 1 is only the second one.
    var cross: Float = 0 { didSet { applyCross() } }

    @ObservationIgnored private unowned let player: Player
    @ObservationIgnored private var record: Record?
    @ObservationIgnored private var loadingURL: URL?
    @ObservationIgnored private var second: (song: Song, record: Record)?
    @ObservationIgnored private var secondTask: Task<Void, Never>?
    @ObservationIgnored private var warpTask: Task<Void, Never>?
    @ObservationIgnored private var tipTask: Task<Void, Never>?
    @ObservationIgnored private var playingBeforeScratch = false
    @ObservationIgnored private var beforeTouch: (filter: Float, echo: Float, reverb: Float)?

    /// How far apart the two songs' beats are, in seconds. For tests.
    @ObservationIgnored private(set) var beatError = 0.0
    @ObservationIgnored private var syncSteps = 0
    @ObservationIgnored private var blendFrom: Float = 0
    @ObservationIgnored private var blendTo: Float = 1
    @ObservationIgnored private var blendDone = 0.0

    init(_ player: Player) { self.player = player }

    /// True while something is going on that an automatic mix would ruin.
    var busy: Bool { scratching || secondTitle != nil || player.deck.tape?.busy == true }
    var grid: BeatGrid? { record?.grid }
    private var other: Deck { player.decks[1 - player.active] }

    func say(_ text: String) {
        tip = text
        tipTask?.cancel()
        tipTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { self?.tip = nil }
        }
    }

    // MARK: - Getting a song ready

    /// Songs longer than this would take too much memory.
    private static let longest = 900.0

    private static func study(_ url: URL) async -> Record? {
        await Task.detached(priority: .userInitiated) { () -> Record? in
            guard let reel = Reel.load(url) else { return nil }
            // Without a clear beat the tools still work, at an everyday tempo.
            let grid = BeatGrid.find(in: reel) ?? BeatGrid(beat: 0.5, first: 0)
            return Record(url: url, reel: reel, grid: grid, kit: DrumKit(rate: reel.rate, beat: grid.beat))
        }.value
    }

    /// Reads the current song into memory, so the tools answer right away.
    func prepare() async {
        guard let song = player.current, let url = player.deck.url else { ready = .idle; return }
        if record?.url == url { ready = .ready; return }
        guard loadingURL != url else { return }
        guard song.duration < Self.longest else { ready = .tooLong; return }
        record = nil
        ready = .loading
        loadingURL = url
        let found = await Self.study(url)
        // Another song may have started meanwhile.
        guard loadingURL == url else { return }
        loadingURL = nil
        guard player.deck.url == url else { ready = .idle; return }
        record = found
        ready = found == nil ? .failed : .ready
        loadCues()
    }

    /// The song playing from memory, switching over to it the first time.
    private func tape(quiet: Bool = false) -> Tape? {
        if let tape = player.deck.tape { return tape }
        guard player.current != nil else { if !quiet { say("Play a song first") }; return nil }
        guard let record, record.url == player.deck.url else {
            if !quiet {
                switch ready {
                case .tooLong: say("This one's too long for the deck")
                case .failed: say("Couldn't read this song for the deck")
                default:
                    say("Still getting the song ready…")
                    Task { await prepare() }
                }
            }
            return nil
        }
        guard player.mixingInto == nil else { if !quiet { say("Let the mix finish first") }; return nil }
        let spot = player.position()
        player.loopBeats = nil
        player.deck.putOnTape(record.reel, at: spot, playing: player.isPlaying, in: player.engine)
        guard let tape = player.deck.tape else { return nil }
        dress(tape, record)
        return tape
    }

    private func dress(_ tape: Tape, _ record: Record) {
        tape.useBeat(record.grid, kit: record.kit)
        tape.setDrums(drums)
        tape.setEffects(rack)
    }

    /// Called about ten times a second. Keeps drums and effects going when the next song starts.
    func keepUp() {
        guard ready != .failed, ready != .tooLong, drums != nil || effects.contains(where: { $0.drawn }), player.deck.tape == nil, player.mixingInto == nil else { return }
        if record?.url == player.deck.url { _ = tape(quiet: true) } else { Task { await prepare() } }
    }

    /// The song is changing, or already has.
    func songLeft() {
        warpTask?.cancel()
        warping = nil
        holding = nil
        scratching = false
        echoingOut = false
        wiping = false
        dropSecond()
        record = nil
        loadingURL = nil
        ready = .idle
        cues = [nil, nil, nil, nil]
    }

    func playingChanged(_ on: Bool) {
        if secondPlaying { other.tape?.setPlaying(on) }
        if !on {
            holding = nil
            player.deck.tape?.letGo()
        }
    }

    // MARK: - Warps and scratching

    func warp(_ kind: Warp) {
        guard player.isPlaying else { say("Press play first"); return }
        guard let tape = self.tape(), let secs = tape.warp(kind, onBeat: onBeat) else { return }
        warping = kind
        warpTask?.cancel()
        warpTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(secs / Double(max(0.5, self?.player.speed ?? 1))))
            if !Task.isCancelled { self?.warping = nil }
        }
    }

    func grab() {
        guard !scratching, let tape = self.tape() else { return }
        warpTask?.cancel()
        warping = nil
        holding = nil
        player.loopBeats = nil
        playingBeforeScratch = player.isPlaying
        if !player.isPlaying { player.wake() }
        scratching = true
        tape.grab()
    }

    /// One full turn is 1.8 seconds of song, like real vinyl.
    func turn(by turns: Double) {
        guard scratching else { return }
        player.deck.tape?.push(turns * 1.8)
    }

    func letGoOfRecord() {
        guard scratching else { return }
        scratching = false
        player.deck.tape?.release()
        if !playingBeforeScratch { player.seek(to: player.position()) }
    }

    /// A finger on the touch pad: left is muffled, right is thin, up adds echo and space. -1...1 and 0...1.
    func touch(x: Float, y: Float) {
        if beforeTouch == nil { beforeTouch = (player.filter, player.echo, player.reverb) }
        player.filter = max(-1, min(x, 1))
        player.echo = max(beforeTouch?.echo ?? 0, min(y, 1) * 0.8)
        player.reverb = max(beforeTouch?.reverb ?? 0, min(y, 1) * 0.5)
    }

    func endTouch() {
        guard let b = beforeTouch else { return }
        beforeTouch = nil
        player.filter = b.filter
        player.echo = b.echo
        player.reverb = b.reverb
    }

    // MARK: - Loops, repeats and jumps

    /// True when the deck took care of it. Otherwise the player loops from the file.
    func toggleLoop(beats: Double) -> Bool {
        guard record != nil, let tape = self.tape(quiet: true), let record else { return false }
        if player.loopBeats == beats {
            tape.clearLoop()
            player.loopBeats = nil
            return true
        }
        let now = tape.time, length = beats * record.grid.beat
        // A new length keeps the loop you're in and only moves its end.
        let start = player.loopBeats != nil ? loopStart : (onBeat ? record.grid.snap(now, part: min(1, beats)) : now)
        loopStart = max(0, start)
        tape.setLoop(from: loopStart, length: length)
        player.loopBeats = beats
        return true
    }
    @ObservationIgnored private var loopStart = 0.0

    func hold(_ beats: Double) {
        guard holding == nil, player.isPlaying, let tape = self.tape(), tape.hold(beats: beats, onBeat: onBeat) else { return }
        holding = beats
    }

    func letGo() {
        guard holding != nil else { return }
        holding = nil
        player.deck.tape?.letGo()
    }

    func jump(_ beats: Double) {
        guard let tape = self.tape(), let grid else { return }
        let to = max(0, min(tape.time + beats * grid.beat, player.duration - 1))
        player.loopBeats = nil
        tape.seek(to: to)
    }

    /// Saves this spot, or goes to it if there's one saved.
    func cue(_ i: Int) {
        guard cues.indices.contains(i) else { return }
        if wiping {
            cues[i] = nil
            wiping = false
        } else if let spot = cues[i] {
            player.seek(to: spot)
            return
        } else {
            guard player.current != nil else { return }
            let now = player.position()
            cues[i] = max(0, onBeat ? grid?.snap(now) ?? now : now)
        }
        guard let id = player.current?.id.uuidString else { return }
        var all = UserDefaults.standard.dictionary(forKey: "cues") ?? [:]
        if cues.contains(where: { $0 != nil }) {
            all[id] = cues.map { $0 ?? -1 }
        } else {
            all.removeValue(forKey: id)
        }
        UserDefaults.standard.set(all, forKey: "cues")
    }

    private func loadCues() {
        let all = UserDefaults.standard.dictionary(forKey: "cues")
        let saved = player.current.flatMap { all?[$0.id.uuidString] as? [Double] } ?? []
        cues = (0..<4).map { saved.indices.contains($0) && saved[$0] >= 0 ? saved[$0] : nil }
    }

    // MARK: - Effects, drums and sounds

    private var rack: EffectRack {
        var r = EffectRack()
        for e in effects where e.drawn {
            switch e {
            case .crush, .radio, .water, .wobble: r[e] = min(1, 0.35 + amount * 0.75)
            default: r[e] = 0.35 + amount * 0.6
            }
        }
        return r
    }

    private func applyEffects() {
        player.deck.tape?.setEffects(rack)
        if effects.contains(.echo) { player.echo = 0.3 + amount * 0.6 }
        if effects.contains(.space) { player.reverb = 0.2 + amount * 0.6 }
    }

    func toggle(_ effect: DeckEffect) {
        if effects.contains(effect) {
            effects.remove(effect)
            if effect == .echo { player.echo = 0 }
            if effect == .space { player.reverb = 0 }
        } else {
            if effect.drawn, tape() == nil { return }
            effects.insert(effect)
        }
        applyEffects()
    }

    /// Cuts the song and leaves its echo ringing, then brings it back.
    func echoOut() {
        guard !echoingOut, player.isPlaying, let tape = self.tape() else { return }
        let before = player.echo
        echoingOut = true
        player.echo = 1
        let secs = tape.echoOut(onBeat: onBeat) / Double(max(0.5, player.speed))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(secs))
            guard let self else { return }
            self.player.echo = before
            self.echoingOut = false
        }
    }

    func toggleDrums(_ beat: DrumBeat) {
        guard let tape = self.tape() else { return }
        drums = drums == beat ? nil : beat
        tape.setDrums(drums)
    }

    func play(_ pad: Pad) {
        guard let tape = self.tape() else { return }
        if !player.isPlaying { player.wake() }
        tape.play(pad, onBeat: onBeat)
    }

    func vibe(speed: Float, pitch: Float, reverb: Float, effect: DeckEffect? = nil) {
        player.speed = speed
        player.pitch = pitch
        effects = []
        player.echo = 0
        player.reverb = reverb
        if let effect { toggle(effect) } else { applyEffects() }
    }

    func reset() {
        warpTask?.cancel()
        warping = nil
        letGo()
        effects = []
        drums = nil
        amount = 0.6
        player.deck.tape?.setDrums(nil)
        player.resetDeck()
        applyEffects()
    }

    // MARK: - The second song

    /// Gets another song from your library ready to blend in.
    func addSecond(_ song: Song) async {
        guard song.id != player.current?.id else { say("That one's already playing"); return }
        guard song.duration < Self.longest else { say("That one's too long for the deck"); return }
        guard tape() != nil else { return }
        dropSecond()
        secondLoading = true
        secondTitle = song.title
        let id = player.current?.id
        let found = await Self.study(song.fileURL)
        guard id == player.current?.id, secondTitle == song.title else { return }
        secondLoading = false
        guard let found else {
            secondTitle = nil
            say("Couldn't open that song")
            return
        }
        second = (song, found)
    }

    func dropSecond() {
        guard secondTitle != nil else { return }
        secondTask?.cancel()
        secondTask = nil
        if second != nil { other.clear() }
        second = nil
        secondTitle = nil
        secondLoading = false
        secondPlaying = false
        blending = false
        cross = 0
        player.deck.flatten()
    }

    func playSecond() {
        guard let second, !secondPlaying else { return }
        let deck = other, record = second.record
        deck.clear()
        do {
            try deck.open(record.url, in: player.engine)
        } catch {
            say("Couldn't open that song")
            return
        }
        // Start on the first beat that can be heard.
        let reel = record.reel
        var loud = 0
        while loud < reel.count - 1, abs(reel.left[loud]) < 0.02 { loud += 1 }
        let start = max(0, record.grid.snap(Double(loud) / reel.rate))
        deck.volume = 0
        deck.match = onBeat ? ratio(record.grid) : 1
        player.applyTempo()
        if !player.isPlaying { player.wake() }
        deck.putOnTape(reel, at: start, playing: true, in: player.engine)
        if let tape = deck.tape { tape.useBeat(record.grid, kit: record.kit) }
        beatError = 0
        syncSteps = 0
        secondPlaying = true
        secondTask?.cancel()
        secondTask = Task { [weak self] in
            var last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(15))
                guard let self, self.secondPlaying, !Task.isCancelled else { return }
                let now = Date()
                self.stepSecond(now.timeIntervalSince(last))
                last = now
            }
        }
    }

    func stopSecond() {
        guard secondPlaying else { return }
        secondTask?.cancel()
        secondTask = nil
        secondPlaying = false
        blending = false
        other.clear()
        player.deck.flatten()
        cross = 0
    }

    /// A 70 BPM song also fits a 140 BPM one: every other beat lands together.
    private func fold(_ b: BeatGrid) -> Double {
        guard let a = record?.grid else { return 1 }
        return [0.5, 1, 2].min { abs(log($0 * b.beat / a.beat)) < abs(log($1 * b.beat / a.beat)) } ?? 1
    }
    private func ratio(_ b: BeatGrid) -> Double {
        guard let a = record?.grid else { return 1 }
        return fold(b) * b.beat / a.beat
    }

    /// Keeps the beats together, like a DJ nudging the record, and moves the blend along.
    private func stepSecond(_ passed: Double) {
        guard let second, let a = player.deck.tape, let b = other.tape, let grid = record?.grid else { return }
        if b.ended { stopSecond(); return }
        syncSteps += 1
        if onBeat, player.isPlaying, !scratching, !a.busy {
            let fold = self.fold(second.record.grid), ratio = self.ratio(second.record.grid)
            let beatsA = (a.time - grid.first) / grid.beat
            let beatsB = (b.time - second.record.grid.first) / second.record.grid.beat / fold
            var apart = beatsA - beatsB
            apart -= apart.rounded()
            beatError += (apart * grid.beat - beatError) * 0.15
            if syncSteps % 25 == 0, abs(beatError) > 0.02 {
                b.shift(by: beatError * ratio)
                beatError = 0
            } else if syncSteps > 25 {
                other.match = ratio * (1 + max(-0.012, min(beatError * 0.5, 0.012)))
                player.applyTempo()
            }
        }
        // The first moments are silent, while the beats find each other.
        if syncSteps >= 30 {
            if syncSteps == 30 { applyCross() }
            if blending, player.isPlaying {
                blendDone += passed / (16 * grid.beat / Double(max(0.5, player.speed)))
                let p = Float(min(1, blendDone))
                cross = blendFrom + (blendTo - blendFrom) * p
                // The bass swaps halfway, so two basslines never fight.
                let swap = max(0, min((p - 0.47) / 0.06, 1))
                other.bassCut = blendTo == 1 ? 1 - swap : swap
                player.deck.bassCut = blendTo == 1 ? swap : 1 - swap
                if p >= 1 { blendTo == 1 ? takeOver() : stopSecond() }
            }
        }
    }

    private func applyCross() {
        guard secondPlaying, syncSteps >= 30 else { return }
        let x = max(0, min(cross, 1)) * .pi / 2
        player.deck.volume = cos(x)
        other.volume = sin(x)
    }

    /// A 16-beat blend into the second song, or back to the first.
    func blend() {
        guard !blending else { return }
        guard second != nil else { say(secondLoading ? "Still getting it ready…" : "Add a second song first"); return }
        guard player.isPlaying else { say("Press play first"); return }
        blendFrom = cross
        blendTo = cross < 0.5 ? 1 : 0
        blendDone = 0
        playSecond()
        guard secondPlaying else { return }
        blending = true
    }

    /// The second song becomes the one on screen.
    private func takeOver() {
        guard let now = second else { return }
        secondTask?.cancel()
        secondTask = nil
        warpTask?.cancel()
        warping = nil
        holding = nil
        second = nil
        secondTitle = nil
        secondPlaying = false
        blending = false
        record = now.record
        ready = .ready
        player.adoptSecond(now.song)
        cross = 0
        if let tape = player.deck.tape { dress(tape, now.record) }
        loadCues()
    }

    /// The first song ran out while the second was playing.
    func secondTakesOver() -> Bool {
        guard secondPlaying, second != nil else { return false }
        takeOver()
        return true
    }
}

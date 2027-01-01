import AVFoundation
import MediaPlayer
import Observation
import SwiftData
import SwiftUI
import UIKit

/// The music engine.
/// Two decks (see Deck) play into one bus: bus -> EQ (filter, vocals, bass) -> echo -> reverb
/// -> limiter (boost) -> speaker/earphones. Normally one deck plays; during a mix, both do.
@MainActor
@Observable
final class Player {
    private(set) var current: Song?
    private(set) var queue: [Song] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0

    /// Extra loudness on top of the iPhone's volume, 0...12 dB. A limiter stops it from clipping.
    var boostDB: Float = 0 { didSet { applyBoost() } }

    /// Lifts the range where voices live and cuts the mud under them.
    var clearVocals = false { didSet { applyClarity() } }

    // MARK: DJ deck controls
    /// 0.5...1.5, where 1 is normal.
    var speed: Float = 1 { didSet { applyTempo(); applySpace(); updateNowPlaying() } }
    /// Semitones, -6...6. Doesn't change the speed.
    var pitch: Float = 0 { didSet { applyTempo() } }
    /// -1 muffled, 0 off, 1 thin.
    var filter: Float = 0 { didSet { applyFilter() } }
    /// 0...1
    var echo: Float = 0 { didSet { applySpace() } }
    /// 0...1
    var reverb: Float = 0 { didSet { applySpace() } }
    /// Time between echoes, in beats.
    var echoBeats: Double = 0.75 { didSet { applySpace() } }
    /// -24...12 dB each.
    var bass: Float = 0 { didSet { applyTone() } }
    var mids: Float = 0 { didSet { applyTone() } }
    var highs: Float = 0 { didSet { applyTone() } }
    /// Length of the running loop in beats, or nil.
    var loopBeats: Double?
    /// "Drop" or "Brake" while one is running.
    private(set) var runningEffect: String?

    /// Mix songs into each other instead of stopping between them.
    var smoothMixing: Bool {
        didSet {
            UserDefaults.standard.set(!smoothMixing, forKey: "noMixing")
            if !smoothMixing { settleMix() }
        }
    }
    /// Plays the list in a random order.
    var shuffle: Bool {
        didSet {
            guard shuffle != oldValue else { return }
            UserDefaults.standard.set(shuffle, forKey: "shuffle")
            reorder()
        }
    }
    enum RepeatMode: String { case off, all, one }
    var repeatMode: RepeatMode {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode")
            queueChanged()
        }
    }
    enum Sleep: Equatable { case at(Date), endOfSong }
    /// When to stop by itself.
    var sleep: Sleep? { didSet { queueChanged() } }
    /// Songs you added to the queue by hand.
    @ObservationIgnored private(set) var guests: Set<UUID> = []
    /// The list before it was shuffled.
    @ObservationIgnored private var original: [Song] = []

    /// Title of the song being mixed in right now.
    private(set) var mixingInto: String?

    enum KaraokeState { case working, ready, mono, failed }
    /// Plays songs without the singer, as soon as that version is ready.
    var karaoke = false {
        didSet {
            guard karaoke != oldValue else { return }
            prepareKaraoke()
            switchSource()
        }
    }
    private var karaokeStates: [UUID: KaraokeState] = [:]
    /// How karaoke is going for the current song.
    var karaokeState: KaraokeState? { current.flatMap { karaokeStates[$0.id] } }

    var duration: Double { current?.duration ?? 0 }
    var beatSeconds: Double { 60 / (current?.bpm ?? 120) }

    /// Called for every song that starts; true when the one before it was skipped.
    @ObservationIgnored var onSongStarted: ((Song, Bool) -> Void)?
    @ObservationIgnored var onPaused: (() -> Void)?
    @ObservationIgnored private var duckTask: Task<Void, Never>?
    /// How loud the music is under the DJ's voice. 1 is normal.
    @ObservationIgnored private(set) var duckLevel: Float = 1

    @ObservationIgnored let engine = AVAudioEngine()
    @ObservationIgnored let decks = [Deck(), Deck()]
    /// Which deck has the current song.
    @ObservationIgnored private(set) var active = 0
    var deck: Deck { decks[active] }
    @ObservationIgnored private let bus = AVAudioMixerNode()
    @ObservationIgnored private var mix: Mix?
    /// Everything on the DJ deck that plays from memory.
    @ObservationIgnored private(set) lazy var dj = DeckTools(self)
    /// Counts pauses, so a pace check never spans one.
    @ObservationIgnored private var pauses = 0
    private struct PaceMark {
        var generation: Int, pauses: Int
        var played: Double, want: Double
        var at: Date
        /// Seconds in a row at the wrong pace.
        var wrong = 0
        /// How fast it was really going.
        var pace = 1.0
    }
    @ObservationIgnored private var marks: [PaceMark?] = [nil, nil]
    /// How many times a stuck tempo unit had to be replaced.
    @ObservationIgnored private(set) var tempoFixes = 0
    @ObservationIgnored private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    @ObservationIgnored private var mixTask: Task<Void, Never>?
    @ObservationIgnored private var glideTask: Task<Void, Never>?
    @ObservationIgnored private var shapes: [UUID: SongShape] = [:]
    @ObservationIgnored private var studying: Set<UUID> = []
    /// Songs that couldn't be read for mixing; they just play one after the other.
    @ObservationIgnored private var unmixable: Set<UUID> = []
    /// How far apart the beats were at the end of the last matched mix, in seconds.
    @ObservationIgnored private(set) var lastBeatError: Double?
    @ObservationIgnored private(set) var lastMixMatched = false
    @ObservationIgnored private let eq = AVAudioUnitEQ(numberOfBands: 8)
    @ObservationIgnored private let delay = AVAudioUnitDelay()
    @ObservationIgnored private let reverbUnit = AVAudioUnitReverb()
    @ObservationIgnored private let limiter: AVAudioUnitEffect
    @ObservationIgnored private var loopSeconds: Double = 0
    @ObservationIgnored private var effectTask: Task<Void, Never>?
    @ObservationIgnored private let tickInterval = 0.1
    @ObservationIgnored private var interruptedWhilePlaying = false
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var listened: Double = 0
    @ObservationIgnored private var listenStart = Date()
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        limiter = AVAudioUnitEffect(audioComponentDescription: desc)
        smoothMixing = !UserDefaults.standard.bool(forKey: "noMixing")
        shuffle = UserDefaults.standard.bool(forKey: "shuffle")
        repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "repeatMode") ?? "") ?? .all

        configureSession()

        // Everything after a deck's own mixer runs in one format, so any song fits.
        let chain: [AVAudioNode] = [bus, eq, delay, reverbUnit, limiter]
        chain.forEach(engine.attach)
        for (from, to) in zip(chain, chain.dropFirst()) { engine.connect(from, to: to, format: format) }
        engine.connect(limiter, to: engine.mainMixerNode, format: format)
        for (i, d) in decks.enumerated() { d.install(in: engine, bus: bus, input: i, format: format) }
        reverbUnit.loadFactoryPreset(.largeHall)
        configureEQ()

        configureRemoteCommands()
        observeSession()
        applyBoost()
        applyClarity()
        applyTempo()
        applyFilter()
        applySpace()
    }

    func attach(_ context: ModelContext) {
        self.context = context
    }

    // MARK: - Playback

    func play(_ song: Song, in list: [Song], keepOrder: Bool = false) {
        var seen = Set<UUID>()
        var clean = list.filter { seen.insert($0.id).inserted }
        if !seen.contains(song.id) { clean.insert(song, at: 0) }
        settleMix()
        original = clean
        guests = []
        if shuffle, !keepOrder {
            queue = [song] + clean.filter { $0.id != song.id }.shuffled()
            index = 0
        } else {
            queue = clean
            index = clean.firstIndex { $0.id == song.id } ?? 0
        }
        load(queue[index], autoplay: true, previousWasSkipped: current != nil)
    }

    func playAll(_ list: [Song], shuffled: Bool) {
        shuffle = shuffled
        if let song = shuffled ? list.randomElement() : list.first { play(song, in: list) }
    }

    // MARK: - The queue

    var upcoming: [Song] { Array(queue.dropFirst(index + 1)) }

    /// The song that follows by itself, or nil when this one repeats or the music stops after it.
    private var upNext: Song? {
        guard repeatMode != .one, sleep != .endOfSong else { return nil }
        if queue.indices.contains(index + 1) { return queue[index + 1] }
        return repeatMode == .all && queue.count > 1 ? queue[0] : nil
    }

    func playNext(_ song: Song) { enqueue(song, next: true) }
    func addToQueue(_ song: Song) { enqueue(song, next: false) }

    /// Each song is in the queue once, so adding one that's already there moves it.
    private func enqueue(_ song: Song, next: Bool) {
        guard current != nil else { play(song, in: [song]); return }
        guard song.id != current?.id else { return }
        if let i = queue.firstIndex(where: { $0.id == song.id }) {
            queue.remove(at: i)
            if i < index { index -= 1 }
        }
        queue.insert(song, at: next ? min(index + 1, queue.count) : queue.count)
        guests.insert(song.id)
        queueChanged()
    }

    func jump(to song: Song) {
        guard let i = queue.firstIndex(where: { $0.id == song.id }) else { return }
        settleMix()
        index = i
        load(queue[i], autoplay: true, previousWasSkipped: true)
    }

    func moveUpcoming(from: IndexSet, to: Int) {
        var rest = upcoming
        rest.move(fromOffsets: from, toOffset: to)
        queue = Array(queue.prefix(index + 1)) + rest
        queueChanged()
    }

    func removeUpcoming(at offsets: IndexSet) {
        var rest = upcoming
        rest.remove(atOffsets: offsets)
        queue = Array(queue.prefix(index + 1)) + rest
        queueChanged()
    }

    private func reorder() {
        guard queue.indices.contains(index) else { return }
        let now = queue[index]
        if shuffle {
            original = queue
            queue = [now] + queue.filter { $0.id != now.id }.shuffled()
            index = 0
        } else {
            let alive = Set(queue.map(\.id))
            let back = original.filter { alive.contains($0.id) }
            let known = Set(back.map(\.id))
            queue = back + queue.filter { !known.contains($0.id) }
            index = queue.firstIndex { $0.id == now.id } ?? 0
        }
        queueChanged()
    }

    /// If the song being mixed in is no longer the next one, call that mix off.
    private func queueChanged() {
        if let m = mix, !m.handedOver, upNext?.id != m.next.id { settleMix() }
    }

    // MARK: - Picking up where you left off

    func saveSpot() {
        guard current != nil else { return }
        let spot: [String: Any] = ["ids": queue.map(\.id.uuidString), "index": index, "time": currentTime]
        UserDefaults.standard.set(spot, forKey: "spot")
    }

    /// Lines up the last song, paused, at the second where you stopped.
    func restoreSpot(from library: [Song]) {
        guard current == nil, let spot = UserDefaults.standard.dictionary(forKey: "spot"),
              let ids = spot["ids"] as? [String], let i = spot["index"] as? Int, ids.indices.contains(i) else { return }
        let byID = Dictionary(library.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
        guard let song = byID[ids[i]] else { return }
        queue = ids.compactMap { byID[$0] }
        original = queue
        index = queue.firstIndex { $0.id == song.id } ?? 0
        load(song, autoplay: false, previousWasSkipped: false)
        let time = spot["time"] as? Double ?? 0
        if time > 1, time < song.duration - 3 { seek(to: time) }
    }

    /// Call after a song's name or cover changed.
    func infoChanged(_ song: Song) {
        if song.id == current?.id { updateNowPlaying() }
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        guard deck.file != nil else { return }
        do {
            // Only take over audio when music really starts, so opening the app doesn't stop other apps.
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
            deck.start()
            dj.playingChanged(true)
            isPlaying = true
            startTicker()
            updateNowPlaying()
        } catch {
            Log.write("Engine failed to start: \(error)")
            isPlaying = false
            updateNowPlaying()
        }
    }

    /// Call before deleting a song, so the player never touches a deleted one.
    func forget(_ song: Song) {
        settleMix()
        dj.dropSecond()
        if current?.id == song.id { dj.songLeft() }
        original.removeAll { $0.id == song.id }
        guests.remove(song.id)
        if current?.id == song.id {
            finishListening(skipped: false)
            cancelEffect()
            loopBeats = nil
            deck.clear()
            current = nil
            isPlaying = false
            currentTime = 0
            updateNowPlaying()
        }
        if let i = queue.firstIndex(where: { $0.id == song.id }) {
            queue.remove(at: i)
            if i <= index { index = max(0, index - 1) }
        }
    }

    func pause() {
        settleMix()
        pauses += 1
        deck.pause()
        dj.playingChanged(false)
        isPlaying = false
        updateNowPlaying()
        saveSpot()
        onPaused?()
    }

    /// Adds songs to the end of what's lined up.
    func append(_ songs: [Song]) {
        let here = Set(queue.map(\.id))
        queue += songs.filter { !here.contains($0.id) }
        queueChanged()
    }

    /// Turns the music down while the DJ talks, then back up.
    func duck(_ on: Bool) {
        duckTask?.cancel()
        let target: Float = on ? 0.22 : 1
        duckTask = Task { [weak self] in
            for _ in 0..<40 {
                guard let self, !Task.isCancelled else { return }
                let step: Float = on ? 0.08 : 0.04
                let gap = target - self.duckLevel
                self.duckLevel = abs(gap) <= step ? target : self.duckLevel + (gap > 0 ? step : -step)
                self.engine.mainMixerNode.outputVolume = self.duckLevel
                if self.duckLevel == target { return }
                try? await Task.sleep(for: .seconds(0.03))
            }
        }
    }

    func next() { advance(auto: false) }

    func previous() {
        if currentTime > 3 || queue.count < 2 {
            seek(to: 0)
        } else {
            index = (index - 1 + queue.count) % queue.count
            load(queue[index], autoplay: true, previousWasSkipped: true)
        }
    }

    func seek(to seconds: Double) {
        settleMix()
        guard let file = deck.file else { return }
        let rate = file.processingFormat.sampleRate
        let frame = AVAudioFramePosition(max(0, min(seconds, duration)) * rate)
        // Dragged to the very end: treat it as the song finishing.
        if frame >= file.length {
            advance(auto: true)
            return
        }
        loopBeats = nil
        let wasPlaying = isPlaying
        if let tape = deck.tape {
            let time = Double(frame) / rate
            tape.seek(to: time)
            currentTime = time
            if wasPlaying { resume() } else { updateNowPlaying() }
            return
        }
        deck.halt()
        schedule(from: frame)
        currentTime = Double(frame) / rate
        if wasPlaying { resume() } else { updateNowPlaying() }
    }

    // MARK: - Loops

    /// Loops the next few beats from where you are. Same length again lets the song go on.
    func toggleLoop(beats: Double) {
        settleMix()
        if dj.toggleLoop(beats: beats) { return }
        guard let song = current, let file = deck.file else { return }
        if loopBeats == beats {
            seek(to: position())
            return
        }
        let rate = file.processingFormat.sampleRate
        let frames = min(AVAudioFramePosition(beats * beatSeconds * rate), file.length)
        let wanted = loopBeats == nil ? AVAudioFramePosition(position() * rate) : deck.seekFrame
        let start = max(0, min(wanted, file.length - frames))
        do {
            // A separate reader, because the player may still be reading from `file`.
            let reader = try AVAudioFile(forReading: deck.url ?? song.fileURL)
            reader.framePosition = start
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: reader.processingFormat,
                                                            frameCapacity: AVAudioFrameCount(frames)) else { return }
            try reader.read(into: buffer, frameCount: AVAudioFrameCount(frames))
            guard buffer.frameLength > 0 else { return }
            deck.halt()
            deck.node.scheduleBuffer(buffer, at: nil, options: .loops)
            deck.seekFrame = start
            loopSeconds = Double(buffer.frameLength) / rate
            loopBeats = beats
            currentTime = Double(start) / rate
            if isPlaying { resume() }
        } catch {
            Log.write("Couldn't loop \(song.fileName): \(error.localizedDescription)")
        }
    }

    // MARK: - One-tap effects

    /// Build-up, a beat of silence, then everything slams back with extra bass.
    func drop() {
        guard isPlaying, runningEffect == nil else { return }
        runningEffect = "Drop"
        let beat = beatSeconds / Double(speed)
        effectTask = Task { [weak self] in
            let steps = 60
            for i in 0..<steps {
                guard let self, !Task.isCancelled else { return }
                let x = Float(i) / Float(steps)
                self.eq.bands[0].bypass = false
                self.eq.bands[0].frequency = 40 * pow(100, x)
                try? await Task.sleep(for: .seconds(beat * 4 / Double(steps)))
            }
            guard let self, !Task.isCancelled else { return }
            self.bus.outputVolume = 0
            try? await Task.sleep(for: .seconds(beat / 2))
            guard !Task.isCancelled else { return }
            self.bus.outputVolume = 1
            self.applyFilter()
            self.eq.bands[4].gain = 7
            try? await Task.sleep(for: .seconds(beat * 8))
            guard !Task.isCancelled else { return }
            self.cancelEffect()
        }
    }

    /// Like a hand on the record: slows to a stop, then pauses.
    func brake() {
        guard isPlaying, runningEffect == nil else { return }
        settleMix()
        glideTask?.cancel()
        runningEffect = "Brake"
        let timePitch = deck.timePitch
        let startRate = timePitch.rate, startPitch = pitch * 100
        effectTask = Task { [weak self] in
            for i in 1...30 {
                guard let self, !Task.isCancelled else { return }
                let x = Float(i) / 30
                timePitch.rate = max(0.1, startRate * (1 - x * 0.9))
                timePitch.pitch = startPitch + (-2400 - startPitch) * x
                try? await Task.sleep(for: .seconds(0.03))
            }
            guard let self, !Task.isCancelled else { return }
            self.pause()
            self.cancelEffect()
        }
    }

    /// Stops a running effect and puts every knob back where you set it.
    private func cancelEffect() {
        effectTask?.cancel()
        effectTask = nil
        runningEffect = nil
        bus.outputVolume = 1
        eq.bands[4].gain = 0
        applyTempo()
        applyFilter()
    }

    func resetDeck() {
        cancelEffect()
        speed = 1
        pitch = 0
        filter = 0
        echo = 0
        reverb = 0
        echoBeats = 0.75
        bass = 0
        mids = 0
        highs = 0
        if loopBeats != nil { seek(to: position()) }
    }

    /// Where the song is right now, in seconds.
    func position() -> Double {
        if let tape = deck.tape { return max(0, min(tape.time, duration)) }
        guard isPlaying, let file = deck.file, let raw = deck.played else { return currentTime }
        if loopBeats != nil, loopSeconds > 0 {
            let inLoop = max(0, raw).truncatingRemainder(dividingBy: loopSeconds)
            return min(Double(deck.seekFrame) / file.processingFormat.sampleRate + inLoop, duration)
        }
        return max(0, min(deck.songTime ?? currentTime, duration))
    }

    private func advance(auto: Bool) {
        guard !queue.isEmpty else { return }
        // The second song is already playing, so it simply takes over.
        if auto, dj.secondTakesOver() { return }
        let last = index >= queue.count - 1
        if auto, sleep == .endOfSong {
            sleep = nil
            if repeatMode != .one { index = last ? 0 : index + 1 }
            lineUp()
            return
        }
        if auto, repeatMode == .off, last {
            index = 0
            lineUp()
            return
        }
        if !(auto && repeatMode == .one) { index = last ? 0 : index + 1 }
        load(queue[index], autoplay: true, previousWasSkipped: !auto)
    }

    /// Stops, with the song at `index` ready to go.
    private func lineUp() {
        pauses += 1
        isPlaying = false
        load(queue[index], autoplay: false, previousWasSkipped: false)
        onPaused?()
    }

    /// The sleep timer ran out: get quieter, then stop.
    private func fadeToPause() {
        Task { [weak self] in
            for i in 1...50 {
                guard let self, self.isPlaying else { break }
                self.engine.mainMixerNode.outputVolume = self.duckLevel * (1 - Float(i) / 50)
                try? await Task.sleep(for: .seconds(0.1))
            }
            guard let self else { return }
            if self.isPlaying { self.pause() }
            self.engine.mainMixerNode.outputVolume = self.duckLevel
        }
    }

    private func load(_ song: Song, autoplay: Bool, previousWasSkipped: Bool) {
        settleMix()
        glideTask?.cancel()
        dj.songLeft()
        finishListening(skipped: previousWasSkipped)
        loopBeats = nil
        deck.clear()
        cancelEffect()

        do {
            try open(song, on: deck)
            fillDuration(of: song, from: deck)
        } catch {
            Log.write("Couldn't open \(song.fileName): \(error.localizedDescription)")
            deck.clear()
            current = nil
            isPlaying = false
            return
        }

        current = song
        currentTime = 0
        listened = 0
        listenStart = Date()
        schedule(from: 0)
        if autoplay { resume() } else { updateNowPlaying() }
        findTempo(of: song)
        saveSpot()
        if autoplay { onSongStarted?(song, previousWasSkipped) }
    }

    /// Works out the tempo once per song, in the background, so loops and drops land on the beat.
    private func findTempo(of song: Song) {
        applySpace()
        guard song.bpm == nil else { return }
        let url = song.fileURL
        let id = song.id
        Task { [weak self] in
            let bpm = await Task.detached(priority: .utility) { BeatAnalyzer.analyze(url)?.bpm }.value
            // Only store it if that song is still playing; it may have been deleted meanwhile.
            guard let self, let bpm, let now = self.current, now.id == id else { return }
            now.bpm = bpm
            self.applySpace()
        }
    }

    private func fillDuration(of song: Song, from deck: Deck) {
        guard song.duration <= 0, let file = deck.file else { return }
        song.duration = Double(file.length) / file.processingFormat.sampleRate
    }

    private func schedule(from frame: AVAudioFramePosition) {
        let d = active
        deck.schedule(from: frame) { [weak self] gen in self?.segmentFinished(deck: d, gen) }
    }

    private func segmentFinished(deck d: Int, _ gen: Int) {
        // A stop() from seeking or switching songs also lands here; ignore those.
        // The outgoing song of a mix may end too; the mix takes care of that.
        guard d == active, gen == decks[d].generation, mix == nil || mix?.handedOver == true else { return }
        advance(auto: true)
    }

    // MARK: - Karaoke

    private func source(for song: Song) -> URL {
        karaoke && karaokeStates[song.id] == .ready ? VocalRemover.url(for: song.id) : song.fileURL
    }

    private func open(_ song: Song, on deck: Deck) throws {
        let url = source(for: song)
        do {
            try deck.open(url, in: engine)
        } catch {
            // The iPhone may clear karaoke versions when it's short on space. Make it again later.
            guard url != song.fileURL else { throw error }
            karaokeStates[song.id] = nil
            try deck.open(song.fileURL, in: engine)
        }
    }

    /// Makes the karaoke version of this song, then of the next one, one at a time.
    private func prepareKaraoke() {
        guard karaoke, !karaokeStates.values.contains(.working) else { return }
        guard let song = [current, upNext].compactMap({ $0 }).first(where: { karaokeStates[$0.id] == nil }) else { return }
        let id = song.id, from = song.fileURL, to = VocalRemover.url(for: id)
        if FileManager.default.fileExists(atPath: to.path) {
            karaokeStates[id] = .ready
            return
        }
        karaokeStates[id] = .working
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                let outcome = VocalRemover.make(from: from, to: to)
                VocalRemover.tidy()
                return outcome
            }.value
            guard let self else { return }
            switch outcome {
            case .done: self.karaokeStates[id] = .ready
            case .mono: self.karaokeStates[id] = .mono
            case .failed: self.karaokeStates[id] = .failed
            }
            self.switchSource()
        }
    }

    /// Swaps between the song and its karaoke version without losing the spot.
    private func switchSource() {
        guard let song = current, mix == nil, loopBeats == nil, runningEffect == nil, !dj.busy,
              let open = deck.url, open != source(for: song) else { return }
        let spot = position()
        deck.halt()
        do {
            try self.open(song, on: deck)
        } catch {
            Log.write("Couldn't switch \(song.fileName): \(error.localizedDescription)")
            return
        }
        schedule(from: AVAudioFramePosition(spot * (deck.file?.processingFormat.sampleRate ?? 44_100)))
        currentTime = spot
        if isPlaying { resume() }
    }

    // MARK: - Mixing one song into the next

    private struct Mix {
        let out: Int
        let next: Song
        let plan: MixPlan
        let started = Date()
        let lead: Double
        /// True once the next song counts as the current one.
        var handedOver = false
        /// Smoothed distance between the beats, in seconds.
        var error = 0.0
    }

    /// Called on every tick: prepares the next mix, and starts it when it's time.
    private func considerMix() {
        guard smoothMixing, mix == nil, isPlaying, loopBeats == nil, runningEffect == nil, !dj.busy,
              let next = upNext, let song = current, let now = deck.songTime, duration - now < 50 else { return }
        guard next.id != song.id, !unmixable.contains(song.id), !unmixable.contains(next.id),
              duration >= 20, next.duration >= 20 else { return }
        // Album tracks often run into each other on purpose, so leave those alone.
        if !song.album.isEmpty, song.album == next.album { return }

        guard let a = shapes[song.id], let b = shapes[next.id] else {
            study(song)
            study(next)
            return
        }
        var plan = MixPlan.make(from: a, outDuration: duration, to: b, inDuration: next.duration)
        var lead = 0.0
        if plan.matched {
            // Start the next song silently a little early, so its beats can be lined up before you hear it.
            lead = (plan.outStart - now) * plan.ratio - (plan.inStart - plan.inFileStart)
            if lead > 2.5 { return }
            if lead < 1 { plan.matched = false }
        } else if now < plan.outStart {
            return
        }
        if !plan.matched {
            // Also the way out when you skipped close to the end: fade with whatever time is left.
            lead = 0
            plan.ratio = 1
            plan.outStart = now
            plan.length = min(6, plan.length, a.end - now)
            plan.inFileStart = b.start
            plan.inStart = b.start
            if plan.length < 1.5 { return }
        }
        startMix(into: next, plan: plan, lead: lead)
    }

    private func study(_ song: Song) {
        let id = song.id, url = song.fileURL
        guard shapes[id] == nil, !studying.contains(id) else { return }
        studying.insert(id)
        Task { [weak self] in
            let shape = await Task.detached(priority: .userInitiated) { BeatAnalyzer.shape(of: url) }.value
            guard let self else { return }
            self.studying.remove(id)
            if let shape { self.shapes[id] = shape } else { self.unmixable.insert(id) }
        }
    }

    private func startMix(into next: Song, plan: MixPlan, lead: Double) {
        let incoming = 1 - active
        let d = decks[incoming]
        d.clear()
        do {
            try open(next, on: d)
        } catch {
            Log.write("Couldn't mix in \(next.fileName): \(error.localizedDescription)")
            unmixable.insert(next.id)
            return
        }
        fillDuration(of: next, from: d)
        d.volume = 0
        d.bassCut = plan.matched ? 1 : 0.5
        d.match = plan.ratio
        applyTempo()
        let rate = d.file?.processingFormat.sampleRate ?? 44_100
        d.schedule(from: AVAudioFramePosition(plan.inFileStart * rate), lead: lead) { [weak self] gen in
            self?.segmentFinished(deck: incoming, gen)
        }
        mix = Mix(out: active, next: next, plan: plan, lead: lead)
        mixingInto = next.title
        d.node.play()
        mixTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.mix != nil else { return }
                self.stepMix()
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
    }

    private func stepMix() {
        guard var m = mix else { return }
        let out = decks[m.out], into = decks[1 - m.out]
        let plan = m.plan
        let elapsed = Date().timeIntervalSince(m.started) * Double(speed)
        // Follow the outgoing song itself; the clock is only a backup.
        let clock = plan.outStart - m.lead / plan.ratio + elapsed
        let now = out.songTime ?? clock
        let x = max((now - plan.outStart) / plan.length, clock > plan.outStart + plan.length + 3 ? 1 : -.infinity)

        if plan.matched, let there = into.songTime {
            // Like a DJ nudging the record: steer until both beats land together.
            let wanted = plan.inStart + (now - plan.outStart) * plan.ratio
            m.error += (wanted - there - m.error) * 0.12
            let nudge = x < 0 ? max(-0.25, min(m.error * 2, 0.25)) : max(-0.012, min(m.error * 0.5, 0.012))
            let match = plan.ratio * (1 + nudge)
            if abs(match - into.match) > 0.0004 {
                into.match = match
                applyTempo()
            }
        }

        let p = Float(max(0, min(x, 1)))
        func part(_ from: Float, _ to: Float) -> Float { max(0, min((p - from) / (to - from), 1)) }
        // Two songs at once are louder than one, so dip both a little in the middle.
        let dip = 1 - 0.15 * sin(p * .pi)
        if plan.matched {
            into.volume = sin(part(0, 0.35) * .pi / 2) * dip
            out.volume = cos(part(0.6, 1) * .pi / 2) * dip
            // Trade the bass over about a beat, so there's only ever one bassline.
            into.bassCut = 1 - part(0.47, 0.53)
            out.bassCut = part(0.47, 0.53)
            out.thin = part(0.6, 1) * 0.85
        } else {
            into.volume = sin(p * .pi / 2)
            out.volume = cos(p * .pi / 2)
            into.bassCut = 0.5 * (1 - part(0.4, 0.6))
            out.bassCut = part(0.35, 0.65)
            out.thin = part(0.5, 1) * 0.5
        }

        mix = m
        if x >= 0.5, !m.handedOver { handOver() }
        if x >= 1 {
            if plan.matched { lastBeatError = m.error }
            Log.write("Mixed into \(m.next.title): \(plan.matched ? String(format: "on the beat, %.0f ms apart, tempo x%.3f", m.error * 1000, plan.ratio) : "fade")")
            settleMix()
        }
    }

    /// Halfway through, the next song becomes the one on screen.
    private func handOver() {
        guard let m = mix else { return }
        finishListening(skipped: false)
        mix?.handedOver = true
        lastMixMatched = m.plan.matched
        active = 1 - m.out
        dj.songLeft()
        // The list may have changed since the mix began.
        index = queue.firstIndex { $0.id == m.next.id } ?? index
        current = m.next
        currentTime = position()
        listened = 0
        listenStart = Date()
        updateNowPlaying()
        findTempo(of: m.next)
        onSongStarted?(m.next, false)
    }

    /// Ends a mix right away, finished or not, leaving only the current song playing.
    private func settleMix() {
        guard let m = mix else { return }
        mixTask?.cancel()
        mixTask = nil
        mix = nil
        mixingInto = nil
        decks[1 - active].clear()
        deck.flatten()
        if m.handedOver { easeTempo() }
    }

    /// Makes the song on the other deck the current one, after a blend by hand.
    func adoptSecond(_ song: Song) {
        finishListening(skipped: false)
        loopBeats = nil
        decks[active].clear()
        active = 1 - active
        deck.flatten()
        if let i = queue.firstIndex(where: { $0.id == song.id }) {
            index = i
        } else {
            queue.insert(song, at: min(index + 1, queue.count))
            index = min(index + 1, queue.count - 1)
        }
        current = song
        currentTime = position()
        listened = 0
        listenStart = Date()
        updateNowPlaying()
        findTempo(of: song)
        easeTempo()
        saveSpot()
        onSongStarted?(song, false)
    }

    /// Gets the sound system going without starting the song, for drum pads.
    func wake() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
        } catch {
            Log.write("Engine failed to start: \(error)")
        }
    }

    /// After a matched mix, drift back to the song's own tempo too slowly to notice.
    private func easeTempo() {
        glideTask?.cancel()
        let d = deck
        let start = d.match
        guard start != 1 else { return }
        glideTask = Task { [weak self] in
            for i in 1...100 {
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, !Task.isCancelled else { return }
                d.match = start + (1 - start) * Double(i) / 100
                self.applyTempo()
            }
        }
    }

    /// Once in a while the iPhone's tempo unit gets stuck at an old speed and pitch while claiming to be
    /// normal. So compare how fast each deck really runs with its settings, and replace a unit that's stuck.
    private func checkPace() {
        for (i, d) in decks.enumerated() {
            let want = Double(speed) * d.match
            guard runningEffect != "Brake", d.isRunning, let played = d.played, played > 0.3 else {
                marks[i] = nil
                continue
            }
            let now = Date()
            var wrong = 0
            var seen = want
            if let m = marks[i], m.generation == d.generation, m.pauses == pauses, abs(m.want - want) < 0.03 {
                let passed = now.timeIntervalSince(m.at)
                if passed < 1 { continue }
                let pace = (played - m.played) / passed
                seen = pace
                // A stutter is slow once and then catches up. A stuck unit stays wrong by the same amount.
                if passed < 2, abs(pace - want) > 0.1 { wrong = m.wrong > 0 && abs(pace - m.pace) < 0.08 ? m.wrong + 1 : 1 }
                if wrong >= 2, tempoFixes < 20 {
                    tempoFixes += 1
                    Log.write("Deck \(i) stuck at \(String(format: "%.3f instead of %.3f", pace, want)), replacing its tempo unit. \(tempoState)")
                    marks = [nil, nil]
                    settleMix()
                    let spot = position()
                    engine.stop()
                    d.replaceTempoUnit(in: engine, format: format)
                    // Stopping the engine empties the decks; this lines the song up again and starts it.
                    seek(to: spot)
                    return
                }
            }
            marks[i] = PaceMark(generation: d.generation, pauses: pauses, played: played, want: want, at: now, wrong: wrong, pace: seen)
        }
    }

    /// What each deck's tempo unit is told to do, and what it says it's really doing.
    var tempoState: String {
        decks.enumerated().map { i, d in
            var rate: Float = -1, pitch: Float = -1
            AudioUnitGetParameter(d.timePitch.audioUnit, kNewTimePitchParam_Rate, kAudioUnitScope_Global, 0, &rate)
            AudioUnitGetParameter(d.timePitch.audioUnit, kNewTimePitchParam_Pitch, kAudioUnitScope_Global, 0, &pitch)
            return String(format: "deck%d%@ told %.3f/%.0f really %.3f/%.0f", i, i == active ? "*" : "",
                          d.timePitch.rate, d.timePitch.pitch, rate, pitch)
        }.joined(separator: "  ")
    }

    #if DEBUG
    /// Like closing the app, without closing it.
    func forgetForTest() {
        deck.clear()
        current = nil
        queue = []
        index = 0
        isPlaying = false
        currentTime = 0
    }

    /// Puts the current deck in the stuck state seen in testing: 0.8 speed, 4 semitones down, behind the app's back.
    func jamTempoUnit() {
        AudioUnitSetParameter(deck.timePitch.audioUnit, kNewTimePitchParam_Rate, kAudioUnitScope_Global, 0, 0.8, 0)
        AudioUnitSetParameter(deck.timePitch.audioUnit, kNewTimePitchParam_Pitch, kAudioUnitScope_Global, 0, -400, 0)
    }

    /// How loud the last second of a recording is, 0...1.
    static func endLevel(of url: URL) -> Float {
        guard let file = try? AVAudioFile(forReading: url) else { return -1 }
        let count = AVAudioFrameCount(min(file.length, AVAudioFramePosition(file.processingFormat.sampleRate)))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { return -1 }
        file.framePosition = file.length - AVAudioFramePosition(count)
        guard (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData?[0] else { return -1 }
        let sum = (0..<Int(buffer.frameLength)).reduce(Float(0)) { $0 + data[$1] * data[$1] }
        return (sum / Float(max(buffer.frameLength, 1))).squareRoot()
    }

    var playingKaraoke: Bool { deck.url.map { $0.pathExtension == "caf" } ?? false }

    /// Pace of the current deck over a short stretch. 1 is normal.
    func measurePace(_ seconds: Double) async -> Double {
        guard let a = deck.played else { return -1 }
        let t = Date()
        try? await Task.sleep(for: .seconds(seconds))
        guard let b = deck.played else { return -1 }
        return (b - a) / Date().timeIntervalSince(t)
    }

    /// Records what comes out of the speaker, so tests can check a mix by ear, so to speak.
    func record(to url: URL?) {
        let mixer = engine.mainMixerNode
        mixer.removeTap(onBus: 0)
        guard let url else { return }
        let format = mixer.outputFormat(forBus: 0)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                                       AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false]
        guard let file = try? AVAudioFile(forWriting: url, settings: settings) else { return }
        mixer.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in try? file.write(from: buffer) }
    }
    #endif

    // MARK: - Boost

    private func applyBoost() {
        let gain = max(0, min(boostDB, 12))
        AudioUnitSetParameter(limiter.audioUnit, AudioUnitParameterID(kLimiterParam_PreGain),
                              kAudioUnitScope_Global, 0, gain, 0)
    }

    // MARK: - Sound shaping

    private func configureEQ() {
        func set(_ i: Int, _ type: AVAudioUnitEQFilterType, _ hz: Float, _ width: Float) {
            let band = eq.bands[i]
            band.filterType = type
            band.frequency = hz
            band.bandwidth = width
            band.gain = 0
            band.bypass = false
        }
        set(0, .highPass, 40, 0.5)
        set(1, .lowPass, 18_000, 0.5)
        set(2, .parametric, 3_000, 1.4)
        set(3, .parametric, 280, 1.0)
        set(4, .lowShelf, 90, 0.5)
        set(5, .lowShelf, 220, 0.5)
        set(6, .parametric, 1_000, 1.6)
        set(7, .highShelf, 3_800, 0.5)
        eq.bands[0].bypass = true
        eq.bands[1].bypass = true
    }

    private func applyClarity() {
        eq.bands[2].gain = clearVocals ? 4.5 : 0
        eq.bands[3].gain = clearVocals ? -3 : 0
    }

    private func applyTone() {
        for (band, gain) in zip(eq.bands[5...7], [bass, mids, highs]) { band.gain = max(-24, min(gain, 12)) }
    }

    func applyTempo() {
        for d in decks {
            d.timePitch.rate = max(0.5, min(speed, 1.5)) * Float(d.match)
            d.timePitch.pitch = max(-6, min(pitch, 6)) * 100
        }
    }

    private func applyFilter() {
        let x = max(-1, min(filter, 1))
        eq.bands[0].bypass = x < 0.03
        eq.bands[1].bypass = x > -0.03
        if x > 0 { eq.bands[0].frequency = 40 * pow(100, x) }
        if x < 0 { eq.bands[1].frequency = 18_000 * pow(0.015, -x) }
    }

    private func applySpace() {
        delay.delayTime = min(1.5, beatSeconds * echoBeats / Double(max(0.5, speed)))
        delay.feedback = 38
        delay.wetDryMix = max(0, min(echo, 1)) * 45
        reverbUnit.wetDryMix = max(0, min(reverb, 1)) * 55
    }

    // MARK: - Stats

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard isPlaying else { return }
        currentTime = position()
        if deck.tape?.ended == true {
            advance(auto: true)
            return
        }
        listened += tickInterval
        if case .at(let when)? = sleep, Date() >= when {
            sleep = nil
            fadeToPause()
        }
        checkPace()
        prepareKaraoke()
        dj.keepUp()
        switchSource()
        considerMix()
    }

    private func finishListening(skipped: Bool) {
        guard let song = current, let context, listened >= 1 else { return }
        let counted = listened >= 30
        context.insert(PlayEvent(song: song, startedAt: listenStart, seconds: listened, skipped: skipped && !counted))
        song.secondsListened += listened
        if counted {
            song.playCount += 1
            song.lastPlayedAt = Date()
        }
        do { try context.save() } catch { Log.write("Couldn't save listen: \(error)") }
        listened = 0
    }

    // MARK: - Audio session, interruptions, earphones

    private func configureSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        } catch {
            Log.write("Audio session error: \(error)")
        }
    }

    private func observeSession() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if type == .began {
                    self.interruptedWhilePlaying = self.isPlaying
                    self.pause()
                } else {
                    // Only start again if a call or alarm is what stopped it.
                    let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
                    if shouldResume && self.interruptedWhilePlaying { self.resume() }
                    self.interruptedWhilePlaying = false
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                // Earphones unplugged: pause instead of blasting the speaker.
                if let raw, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable {
                    self?.pause()
                }
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                // Earphones or speaker changed: pick up from the same spot.
                self.seek(to: self.currentTime)
            }
        })
    }

    // MARK: - Lock screen and Control Center

    private func configureRemoteCommands() {
        let rc = MPRemoteCommandCenter.shared()
        rc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        rc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        rc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        rc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        rc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        rc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: song.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0.0
        ]
        if let image = ArtworkCache.image(for: song) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

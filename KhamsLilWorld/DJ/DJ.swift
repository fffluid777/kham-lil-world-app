import AVFoundation
import Observation
import SwiftData
import SwiftUI

/// Runs the show: takes your request, queues the songs and talks over them.
@MainActor
@Observable
final class DJ {
    private(set) var persona: DJPersona
    /// The line being said, or the last one.
    private(set) var caption = ""
    /// How many characters of the caption have been spoken.
    private(set) var spoken = 0
    private(set) var isTalking = false
    /// True while the DJ's own set is playing.
    private(set) var isOn = false
    var voiceOn: Bool {
        didSet {
            UserDefaults.standard.set(!voiceOn, forKey: "djMuted")
            if !voiceOn { hush() }
        }
    }

    @ObservationIgnored private let player: Player
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var request = ""
    @ObservationIgnored private var setIDs: Set<UUID> = []
    @ObservationIgnored private var startingSet = false
    @ObservationIgnored private var songsSinceTalk = 0
    @ObservationIgnored private var skips = 0
    @ObservationIgnored private var lineTurn: [String: Int] = [:]
    @ObservationIgnored private var pendingTalk: Task<Void, Never>?
    @ObservationIgnored private var analyzing = false

    init(player: Player) {
        self.player = player
        let saved = UserDefaults.standard.string(forKey: "djPersona")
        persona = DJPersona.all.first { $0.id == saved } ?? .dre
        voiceOn = !UserDefaults.standard.bool(forKey: "djMuted")
        player.onSongStarted = { [weak self] song, skipped in self?.songStarted(song, skipped: skipped) }
        player.onPaused = { [weak self] in self?.hush() }
        speaker.onProgress = { [weak self] upTo in self?.spoken = upTo }
        speaker.onDone = { [weak self] in self?.finishedTalking() }
    }

    func attach(_ context: ModelContext) { self.context = context }

    // MARK: - What you can do

    func choose(_ new: DJPersona) {
        guard new != persona else { return }
        persona = new
        UserDefaults.standard.set(new.id, forKey: "djPersona")
        say(.hello)
    }

    func greet() {
        if caption.isEmpty { say(.hello) }
    }

    /// The main event: "something for a late night drive".
    func ask(_ text: String) {
        let songs = library()
        guard !songs.isEmpty else { say(.empty); return }
        let tracks = DJBrain.tracks(from: songs)
        let pick = DJBrain.pick(text, from: tracks, current: tracks.first { $0.id == player.current?.id })
        let byID = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        let set = pick.ids.compactMap { byID[$0] }
        guard let first = set.first else { say(.unsure); return }

        request = text
        setIDs = Set(pick.ids)
        songsSinceTalk = 0
        skips = 0
        isOn = true
        startingSet = true
        player.play(first, in: set, keepOrder: true)
        startingSet = false
        guard player.current?.id == first.id else { isOn = false; return }

        let moment: DJMoment = pick.missing != nil ? .missing : (pick.understood ? .set : .unsure)
        say(moment, song: first, mood: pick.label, count: set.count, genre: pick.missing)
    }

    func hush() {
        pendingTalk?.cancel()
        pendingTalk = nil
        speaker.stop()
        finishedTalking()
    }

    // MARK: - Following the music

    private func songStarted(_ song: Song, skipped: Bool) {
        guard isOn, !startingSet else { return }
        // You picked something yourself, so the DJ steps back.
        // Songs you slipped into the queue are fine.
        guard !player.queue.isEmpty, Set(player.queue.map(\.id)).subtracting(player.guests).isSubset(of: setIDs) else {
            isOn = false
            hush()
            return
        }
        hush()
        keepGoing()
        songsSinceTalk += 1
        if skipped {
            skips += 1
            // Comment on the first skip, then only now and then.
            if skips % 4 == 1 { say(.skip, song: song) }
        } else if songsSinceTalk >= 3 {
            say(song.playCount >= 3 ? .favorite : (song.playCount == 0 ? .firstPlay : .next), song: song)
        }
    }

    /// On the last song of the set, line up more of the same.
    private func keepGoing() {
        guard player.index == player.queue.count - 1 else { return }
        let songs = library()
        let tracks = DJBrain.tracks(from: songs)
        let more = DJBrain.pick(request, from: tracks, excluding: setIDs, limit: 10).ids
        guard !more.isEmpty else { return }
        let byID = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        setIDs.formUnion(more)
        player.append(more.compactMap { byID[$0] })
    }

    // MARK: - Talking

    func line(_ moment: DJMoment, song: Song?, mood: String = "mixed", count: Int = 0, genre: String? = nil) -> String {
        Self.fill(nextLine(moment), song: song, mood: mood, count: count, genre: genre)
    }

    static func fill(_ template: String, song: Song?, mood: String, count: Int, genre: String?) -> String {
        var s = template
        let artist = song?.artist ?? "Unknown artist"
        if artist == "Unknown artist" {
            s = s.replacingOccurrences(of: " by {artist}", with: "").replacingOccurrences(of: "{artist}, ", with: "")
        }
        // "(Official Video)" sounds silly out loud.
        var title = song?.title ?? "this one"
        title = title.replacing(#/\s*[\(\[][^\)\]]*[\)\]]/#, with: "").nonEmpty ?? title
        let plays = song?.playCount ?? 0
        s = s.replacingOccurrences(of: "{count}", with: "\(count)")
            .replacingOccurrences(of: "{mood}", with: mood)
            .replacingOccurrences(of: "{genre}", with: genre ?? "that")
            .replacingOccurrences(of: "{plays}th", with: ordinal(plays))
            .replacingOccurrences(of: "{plays}", with: "\(plays)")
            .replacingOccurrences(of: "{artist}", with: artist)
            .replacingOccurrences(of: "{title}", with: title)
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .ordinal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: n as NSNumber) ?? "\(n)"
    }

    /// Goes through the lines in turn, so you don't hear the same one twice in a row.
    private func nextLine(_ moment: DJMoment) -> String {
        let lines = persona.lines[moment] ?? ["{title}"]
        let key = "\(persona.id)-\(moment)"
        let turn = lineTurn[key] ?? Int.random(in: 0..<lines.count)
        lineTurn[key] = turn + 1
        return lines[turn % lines.count]
    }

    private func say(_ moment: DJMoment, song: Song? = nil, mood: String = "mixed", count: Int = 0, genre: String? = nil) {
        hush()
        songsSinceTalk = 0
        caption = line(moment, song: song, mood: mood, count: count, genre: genre)
        // Muted DJs still show their line on screen.
        guard voiceOn else { spoken = caption.utf16.count; return }
        spoken = 0
        isTalking = true
        player.duck(true)
        let text = caption, persona = persona
        pendingTalk = Task { [weak self] in
            // Let the song come in for a moment first, like on the radio.
            try? await Task.sleep(for: .seconds(0.7))
            guard let self, !Task.isCancelled else { return }
            self.speaker.say(text, as: persona)
        }
    }

    private func finishedTalking() {
        guard isTalking else { return }
        isTalking = false
        spoken = caption.utf16.count
        player.duck(false)
    }

    // MARK: - Library

    private func library() -> [Song] {
        (try? context?.fetch(FetchDescriptor<Song>())) ?? []
    }

    /// Measures tempo and energy for songs that don't have them yet, one at a time.
    func studyLibrary() async {
        guard !analyzing else { return }
        analyzing = true
        defer { analyzing = false }
        for song in library() where song.energy == nil {
            let url = song.fileURL
            let found = await Task.detached(priority: .utility) { BeatAnalyzer.analyze(url) }.value
            // It may have been deleted while we were listening.
            guard !song.isDeleted, song.modelContext != nil else { continue }
            song.energy = found?.energy ?? 0.5
            if song.bpm == nil { song.bpm = found?.bpm }
        }
        do { try context?.save() } catch { Log.write("Couldn't save song analysis: \(error)") }
    }
}

/// Wraps the iPhone's built-in voices.
@MainActor
private final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    var onProgress: ((Int) -> Void)?
    var onDone: (() -> Void)?
    private let synth = AVSpeechSynthesizer()
    private var current: ObjectIdentifier?
    private var currentUtterance: AVSpeechUtterance?
    private var watchdog: Task<Void, Never>?

    override init() {
        super.init()
        synth.delegate = self
    }

    func say(_ text: String, as persona: DJPersona) {
        stop()
        let u = AVSpeechUtterance(string: text)
        u.voice = persona.voice
        u.rate = persona.rate
        u.pitchMultiplier = persona.pitch
        currentUtterance = u
        current = ObjectIdentifier(u)
        synth.speak(u)
        // If the voice never reports back, don't leave the music turned down.
        let limit = 6 + Double(text.count) / 8
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled, let self, self.current != nil else { return }
            Log.write("DJ voice didn't finish in time")
            self.stop()
            self.onDone?()
        }
    }

    func stop() {
        watchdog?.cancel()
        current = nil
        currentUtterance = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    private func finished(_ id: ObjectIdentifier) {
        // A line that was cut off also reports in; only the current one counts.
        guard id == current else { return }
        watchdog?.cancel()
        current = nil
        currentUtterance = nil
        onDone?()
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let end = range.location + range.length
        Task { @MainActor in if id == self.current { self.onProgress?(end) } }
    }
}

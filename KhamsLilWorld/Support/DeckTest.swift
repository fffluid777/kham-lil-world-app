#if DEBUG
import Foundation

/// Checks the DJ deck: first the sound maths on a made-up song, then the real thing in the player.
@MainActor
enum DeckTest {
    static func run(player: Player, songs: [Song]) async {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            Log.write("SMOKE \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        maths(check)

        guard let pulse = songs.first(where: { $0.title.hasPrefix("Pulse") }), let tick = songs.first(where: { $0.title.hasPrefix("Tick") }) else {
            Log.write("SMOKE FAIL no songs"); Log.write("SMOKE DONE"); return
        }
        let dj = player.dj
        player.smoothMixing = false
        player.play(pulse, in: [pulse, tick])
        await dj.prepare()
        check("deck ready", dj.ready == .ready && abs((dj.grid?.bpm ?? 0) - 120) < 0.1, "\(dj.grid?.bpm ?? 0)")
        player.seek(to: 10)
        await pause(1)

        // Every move has to come back to where the song would have been.
        for move in Warp.allCases {
            let from = player.position(), began = Date()
            dj.warp(move)
            let ran = dj.warping == move
            for _ in 0..<60 where dj.warping != nil { await pause(0.1) }
            let off = player.position() - from - Date().timeIntervalSince(began)
            check("warp \(move.rawValue)", ran && abs(off) < 0.08 && player.isPlaying, String(format: "%.0f ms", off * 1000))
            if player.position() > 60 { player.seek(to: 10); await pause(0.3) }
        }

        player.seek(to: 10)
        await pause(0.5)
        player.toggleLoop(beats: 4)
        await pause(5)
        check("loop stays", player.loopBeats == 4 && player.position() > 9.9 && player.position() < 12.6, "\(player.position())")
        player.toggleLoop(beats: 4)
        await pause(2.5)
        check("loop lets go", player.loopBeats == nil && player.position() > 12, "\(player.position())")

        let before = player.position()
        dj.hold(0.25)
        await pause(1)
        check("held repeat", dj.holding == 0.25)
        dj.letGo()
        await pause(0.3)
        check("repeat catches up", dj.holding == nil && abs(player.position() - before - 1.3) < 0.2, "\(player.position() - before)")

        let here = player.position()
        dj.jump(4)
        check("jump", abs(player.position() - here - 2) < 0.1, "\(player.position() - here)")

        dj.grab()
        let held = player.position()
        await pause(0.4)
        check("hand stops the record", dj.scratching && abs(player.position() - held) < 0.05)
        for _ in 0..<10 { dj.turn(by: 0.05); await pause(0.03) }
        await pause(0.4)
        check("scratch follows the hand", abs(player.position() - held - 0.9) < 0.15, "\(player.position() - held)")
        dj.letGoOfRecord()
        await pause(0.5)
        check("plays on after a scratch", player.isPlaying && player.position() > held + 1.1)

        for effect in DeckEffect.allCases { dj.toggle(effect) }
        dj.toggleDrums(.house)
        for pad in Pad.buttons { dj.play(pad) }
        await pause(2)
        check("all effects at once", player.isPlaying && dj.effects.count == DeckEffect.allCases.count)
        player.next()
        for _ in 0..<60 where player.deck.tape == nil { await pause(0.1) }
        check("effects carry over", player.current?.id == tick.id && player.deck.tape != nil && dj.drums == .house)
        dj.reset()
        check("reset", dj.effects.isEmpty && dj.drums == nil && player.speed == 1 && player.echo == 0)

        // Blend 126 into 120 and measure how far apart the beats are.
        await dj.prepare()
        player.seek(to: 5)
        await dj.addSecond(pulse)
        dj.blend()
        check("blend starts", dj.blending && dj.secondPlaying)
        await pause(4)
        check("beats together", abs(dj.beatError) < 0.015, "\(dj.beatError * 1000) ms")
        for _ in 0..<80 where dj.blending { await pause(0.1) }
        check("second song takes over", player.current?.id == pulse.id && player.isPlaying && !dj.busy, player.current?.title ?? "none")

        player.pause()
        await pause(0.3)
        let stopped = player.position()
        await pause(0.6)
        check("pause holds", player.position() == stopped && !player.isPlaying)
        player.resume()
        player.seek(to: pulse.duration - 1.5)
        await pause(3)
        check("next song from the deck", player.current?.id == tick.id && player.isPlaying, player.current?.title ?? "none")
        player.smoothMixing = true
        player.pause()
        Log.write("SMOKE failures=\(failures)")
        Log.write("SMOKE DONE")
    }

    /// No player needed: draws sound into memory and looks at the numbers.
    private static func maths(_ check: (String, Bool, String) -> Void) {
        let rate = 44_100.0
        // A hit every half second, starting at 0.2 s.
        let reel = Reel(count: Int(rate * 40), rate: rate)
        for i in 0..<reel.count {
            let t = (Double(i) / rate - 0.2).truncatingRemainder(dividingBy: 0.5)
            let v = t < 0 ? 0 : Float(0.6 * exp(-t * 30) * sin(2 * .pi * 110 * t))
            reel.left[i] = v
            reel.right[i] = v
        }
        let grid = BeatGrid.find(in: reel)
        let off = grid.map { abs($0.snap(10.2) - 10.2) } ?? 1
        check("finds the beat", abs((grid?.bpm ?? 0) - 120) < 0.05 && off < 0.02, "\(grid?.bpm ?? 0) bpm, \(off * 1000) ms off")

        let tape = Tape(reel, at: 5, playing: true)
        tape.useBeat(BeatGrid(beat: 0.5, first: 0.2), kit: DrumKit(rate: rate, beat: 0.5))
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        var loudest: Float = 0, bad = false
        func roll(_ seconds: Double) {
            for _ in 0..<Int(seconds * rate / 512) {
                tape.render(l, r, 512)
                for i in 0..<512 {
                    if !l[i].isFinite || !r[i].isFinite { bad = true }
                    loudest = max(loudest, abs(l[i]), abs(r[i]))
                }
            }
        }
        roll(1)
        for move in Warp.allCases {
            let from = tape.time - tape.played
            _ = tape.warp(move, onBeat: true)
            roll(move.beats * 0.5 + 0.4)
            check("no drift \(move.rawValue)", abs(tape.time - tape.played - from) < 0.00001 && !tape.busy, "")
            tape.seek(to: 5)
        }
        var all = EffectRack()
        for e in DeckEffect.allCases where e.drawn { all[e] = 1 }
        tape.setEffects(all)
        tape.setDrums(.trap)
        roll(6)
        check("clean sound", !bad && loudest > 0.1 && loudest < 12, "peak \(loudest)")
    }
}
#endif

import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(Player.self) private var player
    @Environment(DJ.self) private var dj
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = Stage()
    @State private var showLibrary = false
    @State private var showWrapped = false
    @State private var showDJ = false
    @State private var nowPlaying = NowPlayingState()
    @State private var library = LibraryState()

    private var showNowPlaying: Bool {
        get { stage.wanted }
        nonmutating set { newValue ? stage.open(player.current?.id) : stage.close(player.current?.id) }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            home
            if stage.mounted {
                NowPlayingView(state: nowPlaying, stage: stage)
                    .transition(.identity)
            }
        }
        .fullScreenCover(isPresented: $showWrapped) {
            WrappedView()
        }
        .fullScreenCover(isPresented: $showDJ) {
            DJView()
        }
        .sheet(isPresented: $showLibrary) {
            LibraryView(state: library)
        }
        // Pick up songs dropped in from the PC whenever the app comes back to the front.
        .task {
            await MusicImporter.scanDocuments(into: context)
            player.restoreSpot(from: (try? context.fetch(FetchDescriptor<Song>())) ?? [])
            await dj.studyLibrary()
            if ProcessInfo.processInfo.environment["KHAM_SMOKE"] == nil { Task { await findLyrics() } }
            #if DEBUG
            switch ProcessInfo.processInfo.environment["KHAM_SMOKE"] {
            case "1": await smokeTest()
            case "tempo": await tempoTest()
            case "band": await bandTest()
            case "motion": await motionTest()
            case "library": await libraryTest()
            case "formats": await formatTest()
            case "care": await careTest()
            case "deck": await DeckTest.run(player: player, songs: (try? context.fetch(FetchDescriptor<Song>())) ?? [])
            default: break
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player.saveSpot() }
            if phase == .active {
                Task {
                    await MusicImporter.scanDocuments(into: context)
                    await dj.studyLibrary()
                    await findLyrics()
                }
            }
        }
    }

    private func findLyrics() async {
        await LyricsFinder.catchUp((try? context.fetch(FetchDescriptor<Song>())) ?? [])
    }

    private var home: some View {
        ZStack(alignment: .bottom) {
            HomeView(
                stage: stage,
                openLibrary: { showLibrary = true },
                openWrapped: { showWrapped = true },
                openDJ: { showDJ = true }
            )

            if player.current != nil {
                MiniPlayer(stage: stage)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: player.current?.id)
        // Home steps back while a song is open.
        .scaleEffect(stage.wanted && !reduceMotion ? 0.93 : 1)
        .animation(.spring(response: 0.55, dampingFraction: 0.8), value: stage.wanted)
        .allowsHitTesting(!stage.wanted)
        .accessibilityHidden(stage.wanted)
    }

    #if DEBUG
    /// Repeats every way of changing speed, and checks the song really goes back to normal each time.
    private func tempoTest() async {
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        var failures = 0
        func normal(_ step: String) async {
            await pause(0.4)
            let t0 = player.currentTime, d0 = Date()
            await pause(1.5)
            let pace = (player.currentTime - t0) / Date().timeIntervalSince(d0)
            let ok = abs(pace - 1) < 0.1
            if !ok { failures += 1 }
            Log.write("SMOKE \(ok ? "PASS" : "FAIL") \(step) pace \(String(format: "%.3f", pace)) \(player.tempoState)")
        }
        await pause(5)
        let songs = (try? context.fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.title)]))) ?? []
        guard let first = songs.first, let pulse = songs.first(where: { $0.title.hasPrefix("Pulse") }) else {
            Log.write("SMOKE FAIL no songs"); Log.write("SMOKE DONE"); return
        }
        player.smoothMixing = false
        for round in 1...6 {
            player.play(pulse, in: songs)
            await normal("\(round) play")
            player.speed = 1.5; await pause(0.5); player.speed = 1
            player.pitch = 4; await pause(0.5); player.pitch = 0
            await normal("\(round) knobs")
            player.brake(); await pause(1.6); player.resume()
            await normal("\(round) brake")
            showNowPlaying = true
            await pause(0.8)
            if round % 2 == 0 { nowPlaying.panel = .deck }
            player.speed = 1.2; player.pitch = 3
            await pause(1)
            player.toggleLoop(beats: 4)
            await pause(2)
            Log.write("SMOKE \(round) looping \(player.tempoState)")
            nowPlaying.panel = nil
            player.resetDeck()
            await normal("\(round) reset")
            player.play(first, in: songs)
            player.seek(to: 13)
            await normal("\(round) next song")
            player.pause(); await pause(0.5); player.resume(); player.seek(to: 20)
            await normal("\(round) seek")
            showNowPlaying = false
            await pause(0.5)
        }
        Log.write("SMOKE failures=\(failures)")
        Log.write("SMOKE DONE")
    }

    /// Hops between every kind of file as fast as possible, and checks each one plays at the right pace.
    private func formatTest() async {
        try? await Task.sleep(for: .seconds(5))
        let songs = (try? context.fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.title)]))) ?? []
        guard songs.count > 4 else { Log.write("SMOKE FAIL no songs"); Log.write("SMOKE DONE"); return }
        player.smoothMixing = false
        var failures = 0, tries = 0
        var last = "nothing"
        let until = Date().addingTimeInterval(240)
        while Date() < until {
            guard let song = songs.filter({ $0.title != last }).randomElement() else { break }
            // Sometimes with the tempo unit busy, sometimes after a seek or a natural song change.
            let way = tries % 4
            if way == 1 { player.speed = 1.2; player.pitch = 3 }
            if way == 2 { player.seek(to: 5) }
            player.play(song, in: songs)
            if way == 1 { player.resetDeck() }
            tries += 1
            try? await Task.sleep(for: .seconds(0.35))
            var pace = await player.measurePace(0.6)
            if abs(pace - 1) > 0.12 {
                // Look again for longer, to tell a hiccup from being stuck.
                let first = pace
                pace = await player.measurePace(2)
                let stuck = abs(pace - 1) > 0.08
                if stuck { failures += 1 }
                Log.write("SMOKE \(stuck ? "FAIL stuck" : "hiccup") try \(tries) way \(way) \(last) -> \(song.title) pace \(String(format: "%.3f then %.3f", first, pace)) \(player.tempoState)")
            }
            last = song.title
        }
        Log.write("SMOKE tried \(tries) song changes")
        Log.write("SMOKE failures=\(failures)")
        Log.write("SMOKE DONE")
    }

    /// Chords and karaoke, on a made-up band whose chords are known.
    private func bandTest() async {
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) async { Log.write("SMOKE SHOT \(name)"); await pause(4) }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            Log.write("SMOKE \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        await pause(5)
        let songs = (try? context.fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.title)]))) ?? []
        guard let band = songs.first(where: { $0.title.hasPrefix("Velvet") }), let mono = songs.first(where: { $0.title.hasPrefix("Blue") }),
              let twin = songs.first(where: { $0.title.hasPrefix("Amber") }) else {
            Log.write("SMOKE FAIL no songs"); Log.write("SMOKE DONE"); return
        }

        // Every shape has to contain exactly its chord's three notes.
        let strings = [4, 9, 2, 7, 11, 4]
        var wrong: [String] = []
        for chord in 0..<24 {
            let shape = GuitarShape.easiest(chord), root = chord % 12
            let heard = Set(zip(strings, shape.frets).filter { $0.1 >= 0 }.map { ($0.0 + $0.1) % 12 })
            let fingersFit = zip(shape.frets, shape.fingers).allSatisfy { ($0 > 0) == ($1 > 0) }
            let reach = shape.frets.allSatisfy { $0 <= 0 || ($0 >= shape.firstFret && $0 < shape.firstFret + 4) }
            if heard != Set([root, (root + (chord < 12 ? 4 : 3)) % 12, (root + 7) % 12]) || !fingersFit || !reach { wrong.append(shape.name) }
        }
        check("every chord shape", wrong.isEmpty, wrong.joined(separator: " "))

        // The band plays A♭ E♭ Fm D♭, 2.4 seconds each.
        let began = Date()
        let url = band.fileURL
        let found = await Task.detached { ChordFinder.find(in: url) }.value
        let truth = [8, 3, 17, 1]
        var right = 0, asked = 0
        if let found {
            for i in 0..<380 {
                let t = Double(i) / 10 + 0.05
                asked += 1
                if found.spans.last(where: { $0.start <= t })?.chord == truth[Int(t / 2.4) % 4] { right += 1 }
            }
            Log.write("SMOKE chords \(found.spans.map { "\(String(format: "%.1f", $0.start)) \(GuitarShape.name($0.chord))" }.joined(separator: ", ")) tuning \(found.tuning) in \(Date().timeIntervalSince(began))s")
            let capo = GuitarShape.bestCapo(for: found.spans, end: band.duration, pitch: 0)
            check("easiest capo", capo == 1, "\(capo)")
            check("capo follows pitch", GuitarShape.bestCapo(for: found.spans, end: band.duration, pitch: 2) == 3)
        }
        check("chords right", asked > 0 && Double(right) / Double(asked) > 0.88, "\(right) of \(asked)")
        let tone = mono.fileURL
        _ = await Task.detached { ChordFinder.find(in: tone) }.value

        player.smoothMixing = false
        player.play(band, in: [band, mono])
        showNowPlaying = true
        await pause(1)
        await shot("song-buttons")
        nowPlaying.chords = true
        await pause(3)
        player.seek(to: 5.5)
        await shot("chords")
        player.pitch = 2
        await pause(1)
        await shot("chords-pitch")
        player.pitch = 0

        // Karaoke: gets made, takes over in place, and goes back.
        nowPlaying.lyrics = true
        check("one view at a time", !nowPlaying.chords)
        player.seek(to: 3)
        let before = player.currentTime, asking = Date()
        player.karaoke = true
        await pause(0.3)
        await shot("karaoke")
        for _ in 0..<200 where player.karaokeState == .working { await pause(0.2) }
        Log.write("SMOKE karaoke took up to \(Date().timeIntervalSince(asking))s")
        check("karaoke ready", player.karaokeState == .ready && player.playingKaraoke, "\(String(describing: player.karaokeState))")
        await pause(1)
        let drift = (player.currentTime - before) - Date().timeIntervalSince(asking)
        check("karaoke keeps the spot", abs(drift) < 0.5 && player.isPlaying, "\(drift)")
        let pace = await player.measurePace(1.5)
        check("karaoke pace", abs(pace - 1) < 0.08, "\(pace)")
        let tape = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("karaoke.wav")
        player.record(to: tape)
        await pause(5)
        player.record(to: nil)
        await pause(0.4)
        let level = Player.endLevel(of: tape)
        check("karaoke has sound", level > 0.02, "\(level)")
        player.toggleLoop(beats: 4)
        await pause(1)
        check("loop in karaoke", player.loopBeats == 4 && player.playingKaraoke)
        player.toggleLoop(beats: 4)
        player.pause()
        player.karaoke = false
        check("karaoke off while paused", !player.playingKaraoke && !player.isPlaying)
        player.resume()
        await pause(1)
        check("plays on after", player.isPlaying && player.current?.id == band.id)
        player.karaoke = true
        await pause(0.3)
        check("second time is instant", player.playingKaraoke)

        // Songs that are the same in both ears say so, and keep playing.
        for song in [mono, twin] {
            player.play(song, in: [song])
            for _ in 0..<200 where player.karaokeState == .working || player.karaokeState == nil { await pause(0.2) }
            check("mono song \(song.title)", player.karaokeState == .mono && player.isPlaying && !player.playingKaraoke, "\(String(describing: player.karaokeState))")
        }
        nowPlaying.panel = .sound
        await pause(1)
        await shot("sound-karaoke")
        nowPlaying.panel = nil
        await pause(1)
        // With mixing on, the next song should come in without its singer too.
        player.smoothMixing = true
        player.play(twin, in: [twin, band])
        player.seek(to: 31)
        for _ in 0..<60 where player.current?.id == twin.id { await pause(0.2) }
        await pause(4)
        check("karaoke through a mix", player.current?.id == band.id && player.playingKaraoke && player.isPlaying, player.current?.title ?? "none")
        player.karaoke = false
        player.pause()
        Log.write("SMOKE failures=\(failures)")
        Log.write("SMOKE DONE")
    }

    /// Queue, shuffle, repeat, sleep, playlists, likes, search, editing, and picking up where you left off.
    /// Tidying names, looking things up, and bringing a backup home.
    private func careTest() async {
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) async { Log.write("SMOKE SHOT \(name)"); await pause(4) }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            Log.write("SMOKE \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        func finish() { Log.write("SMOKE failures=\(failures)"); Log.write("SMOKE DONE") }
        func all() -> [Song] { (try? context.fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.title)]))) ?? [] }
        func events() -> [PlayEvent] { (try? context.fetch(FetchDescriptor<PlayEvent>())) ?? [] }
        await pause(4)

        struct Row { let title: String?, artist: String?, album: String?, genre: String?, file: String, want: SongCleaner.Names }
        func want(_ title: String, _ artist: String?, _ album: String, _ genre: String?) -> SongCleaner.Names {
            SongCleaner.Names(title: title, artist: artist, album: album, genre: genre)
        }
        var rows: [Row] = []
        rows.append(Row(title: "Luna Park - I'll Wait (Audio)", artist: "Luna Park", album: "Luna Park - I'll Wait (Audio)", genre: "Music", file: "x.mp3", want: want("I'll Wait", "Luna Park", "", nil)))
        rows.append(Row(title: "Good Days", artist: "SZA", album: "SOS", genre: "R&B", file: "x.mp3", want: want("Good Days", "SZA", "SOS", "R&B")))
        rows.append(Row(title: "Luna Park - Rain [Official Music Video] (feat. Kai)", artist: "LunaParkVEVO", album: nil, genre: "(13)", file: "x.mp3", want: want("Rain (feat. Kai)", "Luna Park", "", "Pop")))
        rows.append(Row(title: "Rain (Official Remix)", artist: "Luna Park - Topic", album: "Rain", genre: "17", file: "x.mp3", want: want("Rain (Official Remix)", "Luna Park", "Rain", "Rock")))
        rows.append(Row(title: nil, artist: nil, album: nil, genre: nil, file: "Luna Park - Rain Official Audio.mp3", want: want("Rain", "Luna Park", "", nil)))
        rows.append(Row(title: nil, artist: nil, album: nil, genre: nil, file: "03 - Night_Drive.mp3", want: want("Night Drive", nil, "", nil)))
        rows.append(Row(title: nil, artist: nil, album: nil, genre: nil, file: "99 Problems.mp3", want: want("99 Problems", nil, "", nil)))
        rows.append(Row(title: "Stay - Live", artist: "Luna Park", album: nil, genre: "Other", file: "x.mp3", want: want("Stay - Live", "Luna Park", "", nil)))
        rows.append(Row(title: "Rain - Luna Park", artist: "Luna Park", album: nil, genre: "(9)Metal", file: "x.mp3", want: want("Rain", "Luna Park", "", "Metal")))
        rows.append(Row(title: "Luna Park & Kai - Rain | Official Video", artist: "Luna Park", album: nil, genre: "90s Pop", file: "x.mp3", want: want("Rain", "Luna Park", "", "90s Pop")))
        rows.append(Row(title: "Video Games", artist: "Lana", album: "Video Games", genre: nil, file: "x.mp3", want: want("Video Games", "Lana", "Video Games", nil)))
        rows.append(Row(title: "(Official Video)", artist: nil, album: nil, genre: nil, file: "x.mp3", want: want("(Official Video)", nil, "", nil)))
        rows.append(Row(title: "Lunatic - Rain", artist: "Luna", album: nil, genre: nil, file: "x.mp3", want: want("Lunatic - Rain", "Luna", "", nil)))
        for (i, r) in rows.enumerated() {
            let got = SongCleaner.tidy(title: r.title, artist: r.artist, album: r.album, genre: r.genre, fileName: r.file)
            check("names \(i + 1)", got == r.want, got == r.want ? "" : "\(got)")
        }

        // A real MP3, tagged the way downloaded songs are.
        guard let song = all().first(where: { $0.sourceName.hasPrefix("Luna Park") }), let other = all().first(where: { $0.title.hasPrefix("Blue") }) else {
            check("test song came in", false); finish(); return
        }
        let names = "\(song.title) | \(song.artist) | \(song.album) | \(song.genre)"
        check("tidy MP3", names == "Rainfall | Luna Park |  | Unknown", names)
        let art = song.artwork.flatMap { UIImage(data: $0) }?.cgImage
        let wide = art?.width ?? 0, high = art?.height ?? 0
        check("bars cut off the cover", wide == 500 && high > 290 && high < 325, "\(wide)x\(high)")
        let logo = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400)).image { g in
            UIColor.black.setFill(); g.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
            UIColor.white.setFill(); g.cgContext.fillEllipse(in: CGRect(x: 100, y: 100, width: 200, height: 200))
        }
        check("logo covers left alone", logo.pngData().map { SongCleaner.trimBars($0) == nil } ?? false)

        // The music search: only a real match counts.
        let reply = #"{"results":[{"trackName":"Rain","artistName":"Somebody Else","primaryGenreName":"Country","trackTimeMillis":30000},{"trackName":"Rain (feat. Kai)","artistName":"Luna Park","collectionName":"Rain - Single","primaryGenreName":"R&B/Soul","trackTimeMillis":31000}]}"#
        let hit = SongFinder.pick(Data(reply.utf8), title: "Rain", artist: "Luna Park", duration: 30)
        check("picks the right song", hit == SongFinder.Found(genre: "R&B/Soul", album: "Rain"), "\(String(describing: hit))")
        check("no match, no guess", SongFinder.pick(Data(reply.utf8), title: "Snow", artist: "Luna Park", duration: 30) == nil)

        // The real thing, on two songs.
        LibraryKeeper.edit(other, title: "Good Days", artist: "SZA", album: "", genre: "", context: context)
        other.duration = 279
        let ready = library.ready
        showLibrary = true
        library.path = [.care]
        await pause(2)
        check("counts what's missing", (ready.missingLyrics ?? 0) >= 2 && ready.missingGenres == 2, "\(ready.missingLyrics ?? -1) \(ready.missingGenres ?? -1)")
        await shot("care")
        ready.start([song, other], context: context)
        check("starts", ready.running && ready.total == 2)
        await pause(1)
        for _ in 0..<400 where ready.running { await pause(0.1) }
        check("finds a real genre", other.genre.contains("R&B") && ready.foundGenres >= 1, "\(other.genre) \(ready.note ?? "")")
        check("finds real lyrics", !GetReady.needsLyrics(other) && ready.foundLyrics >= 1, "\(ready.foundLyrics)")
        check("finishes", !ready.running && ready.done == 2 && ready.note == nil, "\(ready.done) \(ready.note ?? "")")
        await shot("care-done")
        library.path = []
        showLibrary = false
        await pause(1.5)

        // Backup: listen a bit, save, lose everything, bring it back.
        player.smoothMixing = false
        player.play(song, in: [song, other]); await pause(3)
        player.play(other, in: [song, other]); await pause(3)
        player.play(song, in: [song]); player.pause()
        song.likedAt = Date()
        LibraryKeeper.edit(song, title: "Rainfall (mine)", artist: "Luna Park", album: "", genre: "Pop", context: context)
        let mix = Playlist(name: "Late nights", songIDs: [other.id, song.id])
        context.insert(mix)
        LibraryKeeper.save(context)
        func heard() -> Int { Int(events().reduce(0.0) { $0 + $1.seconds } * 10) }
        let before = events().count, heardBefore = heard(), mixID = mix.id, count = all().count
        let songID = song.id, otherID = other.id, songFile = song.sourceName, otherFile = other.sourceName
        guard before >= 2, let saved = try? Backup.make(context) else { check("makes a backup", false, "\(before) listens"); finish(); return }
        check("makes a backup", saved.count > 500, "\(saved.count) bytes, \(before) listens")
        let same = try? Backup.restore(saved, into: context)
        check("nothing doubles", same == Backup.Summary() && events().count == before, "\(String(describing: same))")

        // Keep copies of the two files to add again, then wipe.
        let box = FileManager.default.temporaryDirectory.appendingPathComponent("again", isDirectory: true)
        try? FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let songCopy = box.appendingPathComponent(songFile), otherCopy = box.appendingPathComponent(otherFile)
        try? FileManager.default.copyItem(at: song.fileURL, to: songCopy)
        try? FileManager.default.copyItem(at: other.fileURL, to: otherCopy)
        LibraryKeeper.delete(song, player: player, context: context)
        LibraryKeeper.delete(other, player: player, context: context)
        for e in events() { context.delete(e) }
        context.delete(mix)
        LibraryKeeper.save(context)
        check("wiped", events().isEmpty && all().count == count - 2, "\(all().count)")

        // One song is added before the restore, one after.
        await MusicImporter.importPicked([songCopy], into: context)
        let back = try? Backup.restore(saved, into: context)
        check("brings it back", back == Backup.Summary(listens: before, playlists: 1, waiting: 1), "\(String(describing: back))")
        await MusicImporter.importPicked([otherCopy], into: context)
        guard let one = all().first(where: { $0.sourceName == songFile }), let two = all().first(where: { $0.sourceName == otherFile }) else {
            check("songs added again", false); finish(); return
        }
        check("names and likes return", one.title == "Rainfall (mine)" && one.genre == "Pop" && one.likedAt != nil, one.title)
        check("late song remembers", two.id == otherID && two.title == "Good Days" && !GetReady.needsLyrics(two) && Backup.waiting().isEmpty, two.title)
        let lists = (try? context.fetch(FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == mixID }))) ?? []
        let inside = lists.first?.songs(from: all()).map(\.sourceName) ?? []
        check("playlist whole again", inside == [otherFile, songFile], inside.joined(separator: ", "))
        let ids = Set(events().map(\.songID))
        check("listens point at the songs", one.id != songID && ids == Set([one.id, two.id]), "\(ids.count)")
        check("Wrapped is the same", heard() == heardBefore, "\(heard()) \(heardBefore)")
        let twice = try? Backup.restore(saved, into: context)
        check("twice changes nothing", twice == Backup.Summary() && events().count == before && one.title == "Rainfall (mine)", "\(String(describing: twice))")
        var refused = false
        do { _ = try Backup.restore(Data("{}".utf8), into: context) } catch { refused = true }
        check("refuses other files", refused)
        showLibrary = true
        await pause(1.5)
        await shot("library-tidy")
        showLibrary = false
        finish()
    }

    private func libraryTest() async {
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) async { Log.write("SMOKE SHOT \(name)"); await pause(4) }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            Log.write("SMOKE \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        func order() -> String { player.queue.map { String($0.title.prefix(1)) }.joined() + "@\(player.index)" }
        func ids(_ list: [Song]) -> [UUID] { list.map(\.id) }
        await pause(5)
        let songs = (try? context.fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.title)]))) ?? []
        guard songs.count == 8 else { Log.write("SMOKE FAIL songs \(songs.count)"); Log.write("SMOKE DONE"); return }
        let (a, b, c, d) = (songs[0], songs[1], songs[2], songs[3])
        check("starts with repeat on and shuffle off", player.repeatMode == .all && !player.shuffle)

        // Queue
        player.play(a, in: [a, b, c])
        player.playNext(d)
        check("play next", ids(player.queue) == ids([a, d, b, c]), order())
        player.playNext(c)
        check("play next moves instead of doubling", ids(player.queue) == ids([a, c, d, b]), order())
        player.addToQueue(c)
        check("add to queue", ids(player.queue) == ids([a, d, b, c]), order())
        player.playNext(a)
        check("current song stays put", ids(player.queue) == ids([a, d, b, c]) && player.index == 0, order())
        player.moveUpcoming(from: IndexSet(integer: 2), to: 0)
        check("drag up", ids(player.upcoming) == ids([c, d, b]), order())
        player.removeUpcoming(at: IndexSet(integer: 1))
        check("swipe away", ids(player.upcoming) == ids([c, b]), order())
        player.jump(to: b)
        await pause(1)
        check("jump", player.current?.id == b.id && player.isPlaying && player.index == 2, order())
        player.playNext(a)
        check("play next pulls from behind", ids(player.queue) == ids([c, b, a]) && player.index == 1, order())

        // Shuffle
        player.play(c, in: songs)
        player.shuffle = true
        check("shuffle keeps the song first", player.queue.first?.id == c.id && player.index == 0 && Set(ids(player.queue)) == Set(ids(songs)) && ids(player.queue) != ids(songs), order())
        player.removeUpcoming(at: IndexSet(integer: 0))
        player.shuffle = false
        check("unshuffle restores the order", ids(player.queue) == ids(songs).filter { Set(ids(player.queue)).contains($0) } && player.queue.count == 7 && player.queue[player.index].id == c.id, order())
        player.playAll(songs, shuffled: true)
        check("shuffle all", player.shuffle && player.queue.count == 8 && player.current?.id == player.queue[0].id, order())
        player.playAll(songs, shuffled: false)
        check("play all", !player.shuffle && ids(player.queue) == ids(songs) && player.current?.id == a.id, order())

        // Repeat and the end of the list
        player.smoothMixing = false
        player.repeatMode = .one
        player.play(a, in: [a, b])
        player.seek(to: a.duration - 1)
        await pause(2.5)
        check("repeat one", player.current?.id == a.id && player.isPlaying && player.currentTime < 3, "\(player.currentTime)")
        player.next()
        check("skip still works on repeat one", player.current?.id == b.id)
        player.repeatMode = .off
        player.seek(to: b.duration - 1)
        await pause(2.5)
        check("stops at the end", player.current?.id == a.id && !player.isPlaying && player.currentTime == 0, "\(player.currentTime) \(order())")
        player.resume()
        await pause(1.5)
        check("plays again after the end", player.isPlaying && player.currentTime > 0.8, "\(player.currentTime)")
        player.repeatMode = .all
        player.seek(to: a.duration - 1); await pause(2)
        player.seek(to: b.duration - 1); await pause(2.5)
        check("repeat all goes round", player.current?.id == a.id && player.isPlaying, order())

        // Sleep timer
        player.sleep = .endOfSong
        player.seek(to: a.duration - 1)
        await pause(2.5)
        check("sleep after the song", !player.isPlaying && player.current?.id == b.id && player.sleep == nil)
        player.resume()
        player.sleep = .at(Date().addingTimeInterval(1))
        await pause(3)
        check("sleep timer fades first", player.isPlaying && player.sleep == nil)
        await pause(6)
        check("sleep timer stops", !player.isPlaying && player.current?.id == b.id && player.currentTime > 5, "\(player.currentTime)")

        // Changing the queue in the middle of a mix
        player.smoothMixing = true
        player.play(a, in: [a, c, b])
        player.seek(to: 31)
        for _ in 0..<60 where player.mixingInto == nil { await pause(0.1) }
        check("mix is on", player.mixingInto == c.title)
        player.playNext(d)
        check("mix called off", player.mixingInto == nil && player.isPlaying && player.current?.id == a.id)
        for _ in 0..<150 where player.current?.id == a.id { await pause(0.1) }
        check("new song comes next", player.current?.id == d.id && player.isPlaying, player.current?.title ?? "none")

        // The DJ keeps going when you slip in a song, and steps back when you pick your own.
        dj.voiceOn = false
        dj.ask("surprise me")
        if let guest = songs.first(where: { $0.id != player.current?.id }) {
            player.playNext(guest)
            player.next()
            check("dj welcomes queued songs", dj.isOn && player.current?.id == guest.id)
        }
        dj.voiceOn = true

        // Picking up where you left off
        player.play(c, in: [a, c, d])
        player.seek(to: 17)
        await pause(1)
        player.pause()
        let spot = player.currentTime
        player.forgetForTest()
        check("player emptied", player.current == nil)
        player.restoreSpot(from: songs)
        check("restores the spot", player.current?.id == c.id && !player.isPlaying && abs(player.currentTime - spot) < 0.2 && ids(player.queue) == ids([a, c, d]), "\(spot) \(player.currentTime) \(order())")
        player.resume(); await pause(1.5)
        check("plays from the spot", player.isPlaying && player.currentTime > spot + 0.8 && player.currentTime < spot + 3, "\(player.currentTime)")

        // Search and editing
        LibraryKeeper.edit(a, title: "Purple Rainfall", artist: "Luna Park", album: "Lil World", genre: "R&B", context: context)
        LibraryKeeper.edit(b, title: "Café Nights", artist: "Luna Park", album: "", genre: "Indie", context: context)
        func find(_ q: String) -> Int { songs.filter { LibraryKeeper.matches($0, q) }.count }
        check("search", find("luna") == 2 && find("rainfall park") == 1 && find("cafe") == 1 && find("r&b") == 1 && find("zzz") == 0 && find(" ") == 8)
        let aID = a.id
        let listens = (try? context.fetch(FetchDescriptor<PlayEvent>(predicate: #Predicate { $0.songID == aID }))) ?? []
        check("old listens renamed", !listens.isEmpty && listens.allSatisfy { $0.title == "Purple Rainfall" && $0.genre == "R&B" }, "\(listens.count)")
        let parts = LibraryKeeper.split("SZA - Good Days - Live")
        check("split file names", parts?.artist == "SZA" && parts?.title == "Good Days - Live" && LibraryKeeper.split("No dash") == nil)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 1000)).image { g in
            UIColor.systemPink.setFill(); g.fill(CGRect(x: 0, y: 0, width: 1500, height: 1000))
            UIColor.systemPurple.setFill(); g.cgContext.fillEllipse(in: CGRect(x: 450, y: 200, width: 600, height: 600))
        }
        a.artwork = picture.jpegData(compressionQuality: 0.8)
        ArtworkCache.forget(a)
        let art = ArtworkCache.image(for: a)
        check("big covers get shrunk", (art?.size.width ?? 0) * (art?.scale ?? 0) == 900, "\(art?.size ?? .zero)")

        // Playlists and likes
        a.likedAt = Date(); d.likedAt = Date()
        let mix = Playlist(name: "Late nights", songIDs: ids([c, a, b, d]))
        context.insert(mix)
        context.insert(Playlist(name: "Gym"))
        LibraryKeeper.save(context)
        check("playlist keeps your order", ids(mix.songs(from: songs)) == ids([c, a, b, d]))
        mix.toggle(b); mix.toggle(songs[5])
        check("playlist toggle", mix.songIDs == ids([c, a, d, songs[5]]))

        showLibrary = true
        await pause(1.5)
        await shot("library")
        library.tab = .playlists; await pause(1)
        await shot("playlists")
        library.path = [.playlist(mix.id)]; await pause(1.5)
        await shot("playlist")
        library.path = [.liked]; await pause(1.5)
        await shot("liked")
        library.path = []; library.tab = .artists; await pause(1)
        await shot("artists")
        library.search = "luna"; await pause(1.5)
        await shot("search")
        library.search = ""; library.tab = .songs
        player.play(d, in: [c, d, a])
        await pause(1)
        let gone = d.id, file = d.fileURL
        LibraryKeeper.delete(d, player: player, context: context)
        await pause(1)
        check("delete cleans up", !mix.songIDs.contains(gone) && !player.queue.contains { $0.id == gone } && !FileManager.default.fileExists(atPath: file.path))
        check("deleting the playing song moves on", player.current?.id == a.id && player.isPlaying && ids(player.queue) == ids([c, a]), order())
        showLibrary = false
        await pause(1.5)
        player.play(a, in: songs.filter { $0.id != gone })
        showNowPlaying = true
        await pause(2.5)
        player.sleep = .endOfSong
        await shot("song-new")
        player.sleep = nil
        nowPlaying.panel = .queue; await pause(1.5)
        await shot("queue")
        nowPlaying.panel = nil; await pause(1.2)
        nowPlaying.sheet = .edit(b); await pause(1.5)
        await shot("edit")
        nowPlaying.sheet = .addTo(a); await pause(2)
        await shot("add-to")
        nowPlaying.sheet = nil
        player.pause()
        await pause(1.5)
        Log.write("SMOKE failures=\(failures)")
        Log.write("SMOKE DONE")
    }

    /// Plays every big animation for the camera, and checks that nothing gets left behind.
    private func motionTest() async {
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            Log.write("SMOKE \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        func where_() -> String { "wanted \(stage.wanted) mounted \(stage.mounted) flying \(stage.flying) covered \(stage.covered) source \(stage.source) record \(stage.record) perch \(stage.perch.rect)" }
        func open() -> Bool { stage.wanted && stage.mounted && !stage.flying && stage.covered }
        func shut() -> Bool { !stage.wanted && !stage.mounted && !stage.flying && !stage.covered && stage.liftedID == nil }
        await pause(5)
        let songs = (try? context.fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.title)]))) ?? []
        let square = songs.first { stage.covers[$0.id]?.disc == false }, disc = songs.first { stage.covers[$0.id]?.disc == true }
        guard let square, let disc else { Log.write("SMOKE FAIL no covers on home"); Log.write("SMOKE DONE"); return }
        check("covers know where they are", stage.covers.count == min(8, songs.count), "\(stage.covers.count)")

        Log.write("SMOKE FILM start")
        await pause(3)
        for (slow, song) in [(1.0, square), (4.0, square), (4.0, disc)] {
            stage.slow = slow
            // The same two calls a tap makes.
            stage.open(song.id)
            player.play(song, in: songs)
            await pause(0.1)
            check("takes off x\(slow)", stage.flying && stage.source == .home && stage.liftedID == song.id, where_())
            await pause(2.5 * max(1, slow * 0.8))
            check("lands x\(slow)", open() && stage.record.width > 200, where_())
            stage.close(player.current?.id)
            await pause(2 * max(1, slow * 0.8))
            check("flies home x\(slow)", shut(), where_())
        }
        stage.slow = 1
        // Again at full speed, counting how many different positions the eye gets to see.
        for song in [square, disc] {
            stage.open(song.id)
            player.play(song, in: songs)
            await pause(1.8)
            check("full speed flight is smooth", stage.frames >= 8, "\(stage.frames) frames")
            stage.close(player.current?.id)
            await pause(1.8)
        }
        stage.open()
        await pause(2.5)
        check("opens from the mini player", open() && stage.source == .mini, where_())
        nowPlaying.direction = 1
        await pause(0.1)
        player.next(); await pause(1.2)
        nowPlaying.direction = -1
        await pause(0.1)
        player.previous(); await pause(1.2)
        withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { nowPlaying.lyrics = true }
        await pause(1.5)
        stage.close(player.current?.id)
        await pause(2)
        check("closes from lyrics", shut(), where_())
        stage.open(square.id)
        await pause(2.5)
        check("opens into lyrics", open() && stage.record.width < 80, where_())
        nowPlaying.lyrics = false
        stage.close(player.current?.id)
        await pause(2)

        // Impatient fingers: interrupt it in every way.
        for gap in [0.05, 0.15, 0.3, 0.5] {
            stage.open(disc.id); await pause(gap)
            stage.close(player.current?.id); await pause(gap)
            stage.open(disc.id); await pause(gap)
            stage.close(player.current?.id); await pause(2)
            check("survives quick taps \(gap)", shut(), where_())
            stage.open(disc.id); await pause(gap); stage.close(player.current?.id); await pause(gap); stage.open(disc.id)
            await pause(2.5)
            check("stays open after quick taps \(gap)", open(), where_())
            stage.close(player.current?.id); await pause(2)
        }
        // The song playing gets deleted while its screen is open.
        stage.open(disc.id); await pause(2)
        if let now = player.current { player.forget(now) }
        await pause(0.5)
        stage.close(nil); await pause(2)
        check("closes with nothing playing", shut(), where_())
        Log.write("SMOKE SHOT after")
        await pause(4)
        Log.write("SMOKE failures=\(failures)")
        Log.write("SMOKE DONE")
    }

    /// Drives the app on the cloud simulator. Never part of the app you install.
    private func smokeTest() async {
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func report(_ step: String) {
            Log.write("SMOKE \(step) song=\(player.current?.title ?? "none") playing=\(player.isPlaying) time=\(String(format: "%.2f", player.currentTime)) queue=\(player.queue.count)")
        }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            Log.write("SMOKE \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        // The test script takes a screenshot whenever it sees one of these.
        func shot(_ name: String) async { Log.write("SMOKE SHOT \(name)"); await pause(4) }
        /// How far the song moves in two real seconds.
        func progress() async -> Double {
            await pause(0.5)
            let t0 = player.currentTime, d0 = Date()
            await pause(2)
            return (player.currentTime - t0) / Date().timeIntervalSince(d0) * 2
        }

        await pause(6)
        let songs = (try? context.fetch(FetchDescriptor<Song>(sortBy: [SortDescriptor(\.title)]))) ?? []
        for s in songs { Log.write("SMOKE library \(s.title) | \(String(format: "%.1f", s.duration))s") }
        guard let first = songs.first, let pulse = songs.first(where: { $0.title.hasPrefix("Pulse") }) else {
            Log.write("SMOKE FAIL no songs"); Log.write("SMOKE DONE"); return
        }
        for song in songs {
            player.play(song, in: songs)
            await pause(2)
            report("play")
            check("plays \(song.title)", player.isPlaying && player.currentTime > 1)
        }
        await shot("home")

        // Tempo detection: the test track clicks at exactly 120.
        player.play(pulse, in: songs)
        await pause(6)
        check("bpm", abs((pulse.bpm ?? 0) - 120) < 1, "\(pulse.bpm ?? 0)")

        // Speed, pitch, loop.
        var p = await progress()
        check("normal speed", abs(p - 2) < 0.4, "\(p)")
        player.speed = 1.5
        p = await progress()
        check("speed 1.5", abs(p - 3) < 0.5, "\(p)")
        player.speed = 1
        player.pitch = 4
        p = await progress()
        check("pitch keeps speed", abs(p - 2) < 0.4, "\(p)")
        player.pitch = 0
        let before = player.currentTime
        player.toggleLoop(beats: 4)
        var low = Double.infinity, high = 0.0
        for _ in 0..<45 { await pause(0.1); low = min(low, player.currentTime); high = max(high, player.currentTime) }
        check("loop stays put", player.loopBeats == 4 && low >= before - 0.3 && high <= before + 2.4 && high - low > 1.4, "from \(before): \(low)...\(high)")
        player.toggleLoop(beats: 4)
        await pause(3)
        check("loop lets go", player.loopBeats == nil && player.currentTime > high, "\(player.currentTime)")

        // Effects.
        player.drop()
        await pause(1)
        check("drop runs", player.runningEffect == "Drop")
        await pause(7)
        check("drop ends", player.runningEffect == nil && player.isPlaying)
        player.brake()
        await pause(2.5)
        check("brake pauses", player.runningEffect == nil && !player.isPlaying)
        player.resume()
        await pause(1)
        p = await progress()
        check("normal after brake", abs(p - 2) < 0.4, "\(p)")

        // Song screen, sound, deck, lyrics.
        player.play(first, in: songs)
        showNowPlaying = true
        await pause(2)
        await shot("song")
        nowPlaying.panel = .sound
        player.boostDB = 8
        player.clearVocals = true
        await pause(1)
        await shot("sound")
        nowPlaying.panel = nil
        await pause(1.5)
        player.play(pulse, in: songs)
        nowPlaying.panel = .deck
        player.speed = 1.2; player.pitch = 3
        await pause(1.5)
        player.toggleLoop(beats: 4)
        await shot("deck")
        nowPlaying.panel = nil
        player.resetDeck()
        check("reset", player.speed == 1 && player.pitch == 0 && player.loopBeats == nil)
        await pause(1.5)
        player.play(first, in: songs)
        let lines = LyricsStore.saved(sourceName: first.sourceName, id: first.id) ?? []
        check("lyrics file", lines.count == 8 && lines[1].time == 4.5, "\(lines.count) lines")
        nowPlaying.lyrics = true
        player.seek(to: 13)
        await pause(1.5)
        await shot("lyrics")
        do {
            let found = try await LyricsStore.download(title: "Bohemian Rhapsody (Official Video)", artist: "Queen", duration: 355)
            let parsed = found.map(LyricsStore.parse) ?? []
            check("online lyrics", parsed.contains { $0.time != nil }, "\(parsed.count) lines")
        } catch { check("online lyrics", false, "\(error.localizedDescription)") }

        // Player basics again, through the new chain.
        player.pause(); await pause(1); let held = player.currentTime; await pause(1)
        check("pause holds", player.currentTime == held && !player.isPlaying)
        player.resume()
        player.seek(to: first.duration - 1)
        await pause(4)
        report("autoNext")
        check("auto next", player.current?.id == songs[1].id && player.isPlaying)
        showNowPlaying = false
        await pause(1.5)
        if let now = player.current { player.forget(now) }
        check("forget", player.current == nil && !player.isPlaying)

        // The DJ's song picking, on a made-up library.
        func track(_ t: String, _ a: String, _ g: String, _ e: Double, plays: Int = 0, bpm: Double? = nil) -> DJBrain.Track {
            DJBrain.Track(id: UUID(), title: t, artist: a, genre: g, bpm: bpm, energy: e, plays: plays)
        }
        let shelf = [track("Soft Rain", "Luna Park", "R&B", 0.0), track("Slow Moon", "Luna Park", "R&B", 0.1, bpm: 72),
                     track("Therapy", "Velvet Bus", "Indie", 0.3), track("Happy", "Mango Static", "Pop", 0.5, plays: 40),
                     track("Road", "Velvet Bus", "Indie", 0.6), track("Fast Lane", "Big Tone", "Hip-Hop/Rap", 0.8),
                     track("Riot", "Big Tone", "Hip-Hop/Rap", 1.0, bpm: 150), track("Jump", "Mango Static", "Pop", 0.9)]
        func top(_ q: String) -> DJBrain.Pick { DJBrain.pick(q, from: shelf, jitter: 0) }
        func title(_ p: DJBrain.Pick) -> String { shelf.first { $0.id == p.ids.first }?.title ?? "none" }
        check("dj hype", title(top("gym music, go hard")) == "Riot", title(top("gym music, go hard")))
        check("dj calm", title(top("help me sleep")) == "Soft Rain", title(top("help me sleep")))
        check("dj artist", title(top("some velvet bus please")).isEmpty == false && top("some velvet bus please").label == "Velvet Bus"
              && Set(top("some velvet bus please").ids.prefix(2)) == Set([shelf[2].id, shelf[4].id]))
        let noRap = top("hype but no rap")
        check("dj no rap", title(noRap) == "Jump" && !noRap.ids.contains(shelf[5].id) && !noRap.ids.contains(shelf[6].id), title(noRap))
        check("dj genre", Set(top("play some rap").ids.prefix(2)) == Set([shelf[5].id, shelf[6].id]))
        check("dj missing genre", top("jazz").missing == "jazz" && !top("jazz").ids.isEmpty)
        check("dj title", title(top("play Happy")) == "Happy")
        check("dj favorites", title(top("my favorites")) == "Happy")
        check("dj bpm", title(top("something around 150 bpm")) == "Riot", title(top("something around 150 bpm")))
        check("dj unsure", !top("asdf qwerty").understood && !top("asdf qwerty").ids.isEmpty)

        // Every line of every DJ, filled in.
        var leftovers = 0, spokenLines = 0
        for p in DJPersona.all {
            let v = p.voice
            Log.write("SMOKE voice \(p.name): \(v?.name ?? "none") \(v?.language ?? "") quality \(v?.quality.rawValue ?? 0)")
            check("voice \(p.name)", v?.language == p.language, v?.language ?? "none")
            for moment in DJMoment.allCases {
                for l in p.lines[moment] ?? [] {
                    let filled = DJ.fill(l, song: first, mood: "chill", count: 5, genre: "jazz")
                    spokenLines += 1
                    if filled.contains("{") || filled.contains("}") || filled.contains("Unknown artist") { leftovers += 1; Log.write("SMOKE bad line: \(filled)") }
                }
                if (p.lines[moment] ?? []).isEmpty { leftovers += 1 }
            }
        }
        check("dj lines", leftovers == 0 && spokenLines > 80, "\(spokenLines) lines")
        check("songs measured", songs.allSatisfy { $0.energy != nil }, songs.map { String(format: "%.2f", $0.energy ?? -1) }.joined(separator: " "))

        // The DJ for real: talks, turns the music down, brings it back, reacts to a skip.
        showDJ = true
        await pause(2)
        dj.choose(.oliver)
        dj.choose(.dre)
        dj.ask("late night drive")
        await pause(1.6)
        check("dj talks", dj.isOn && dj.isTalking && player.isPlaying, dj.caption)
        check("music turned down", player.duckLevel < 0.3, "\(player.duckLevel)")
        await shot("dj")
        for _ in 0..<60 where dj.isTalking { await pause(0.25) }
        await pause(1.5)
        check("music back up", !dj.isTalking && player.duckLevel == 1, "\(player.duckLevel)")
        let set = player.queue.count
        player.next()
        await pause(1)
        check("dj reacts to skip", dj.isTalking && dj.isOn && set >= 5, dj.caption)
        player.pause()
        await pause(1.5)
        check("pause hushes dj", !dj.isTalking && player.duckLevel == 1)
        dj.choose(.mia)
        await pause(1.5)
        await shot("dj-mia")
        dj.voiceOn = false
        dj.ask("gym")
        await pause(1)
        check("muted dj still plays", !dj.isTalking && player.isPlaying && !dj.caption.isEmpty && player.duckLevel == 1, dj.caption)
        dj.voiceOn = true
        player.play(first, in: songs.reversed() + [first])
        showDJ = false
        await pause(1.5)
        player.pause()

        // Mixing: 120 BPM into 126 BPM, recorded so the beats can be measured from the sound itself.
        if let tick = songs.first(where: { $0.title.hasPrefix("Tick") }) {
            player.resetDeck()
            player.boostDB = 0
            player.clearVocals = false
            showNowPlaying = true
            nowPlaying.lyrics = false
            player.play(pulse, in: [pulse, tick])
            player.seek(to: 70)
            await pause(1)
            player.record(to: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mix.wav"))
            for _ in 0..<80 where player.mixingInto == nil { await pause(0.2) }
            check("mix starts", player.mixingInto == tick.title && player.current?.id == pulse.id, "\(player.currentTime)")
            await pause(2.6)
            await shot("mixing")
            for _ in 0..<60 where player.mixingInto != nil { await pause(0.2) }
            check("mix on the beat", player.lastMixMatched && abs(player.lastBeatError ?? 1) < 0.02, "\((player.lastBeatError ?? 1) * 1000) ms")
            check("mix hands over", player.current?.id == tick.id && player.isPlaying && player.index == 1 && player.currentTime > 6 && player.currentTime < 12, "\(player.currentTime)")
            await pause(9)
            player.record(to: nil)
            p = await progress()
            check("tempo back to normal", abs(p - 2) < 0.15, "\(p)")

            // No beat to match: a fade. Then interrupt mixes in both halves.
            player.play(first, in: [first, songs[2]])
            player.seek(to: 31)
            for _ in 0..<40 where player.mixingInto == nil { await pause(0.2) }
            check("fade starts", player.mixingInto == songs[2].title, "\(player.currentTime)")
            await pause(0.8)
            player.pause()
            await pause(0.5)
            check("pause during mix", player.mixingInto == nil && player.current?.id == first.id && !player.isPlaying)
            player.resume()
            for _ in 0..<50 where player.current?.id == first.id { await pause(0.2) }
            check("fade after pause", player.current?.id == songs[2].id && player.isPlaying && !player.lastMixMatched, "\(player.currentTime)")
            player.next()
            await pause(1.5)
            check("skip during mix", player.current?.id == first.id && player.mixingInto == nil && player.currentTime > 0.8 && player.currentTime < 3, "\(player.currentTime)")
            player.smoothMixing = false
            player.seek(to: first.duration - 4)
            await pause(2.5)
            check("mixing off", player.mixingInto == nil && player.current?.id == first.id)
            await pause(3)
            check("plain next when off", player.current?.id == songs[2].id && player.isPlaying, "\(player.currentTime)")
            player.smoothMixing = true
            player.pause()
            showNowPlaying = false
            await pause(1.5)
        }

        let natural = player.tempoFixes
        Log.write("SMOKE tempo units replaced on their own: \(natural)")

        // Jam the tempo unit on purpose: the player should notice and recover by itself.
        for (round, song) in [pulse, first].enumerated() {
            player.smoothMixing = false
            player.play(song, in: songs)
            player.seek(to: 5)
            await pause(1)
            let tape = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("heal\(round).wav")
            player.record(to: tape)
            await pause(1)
            player.jamTempoUnit()
            let jammed = await player.measurePace(0.8)
            check("jam works", abs(jammed - 0.8) < 0.1, "\(jammed) \(player.tempoState)")
            await pause(3)
            p = await player.measurePace(2)
            player.record(to: nil)
            check("jam healed", abs(p - 1) < 0.06 && player.tempoFixes == natural + round + 1, "\(p) fixes \(player.tempoFixes) \(player.tempoState)")
            await pause(0.5)
            let level = Player.endLevel(of: tape)
            check("sound after healing", level > 0.02, "\(level)")
            check("same spot after healing", player.current?.id == song.id && player.currentTime > 10 && player.currentTime < 16, "\(player.currentTime)")
            player.speed = 1.2
            p = await player.measurePace(1.5)
            check("speed works after healing", abs(p - 1.2) < 0.08, "\(p)")
            player.speed = 1
        }
        player.smoothMixing = true
        player.pause()

        // Wrapped, from made-up listens with a known answer.
        try? context.delete(model: PlayEvent.self)
        let noon = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date()) ?? Date()
        var fakes: [PlayEvent] = []
        for (i, song) in songs.enumerated() {
            for day in 0..<3 {
                let when = Calendar.current.date(byAdding: .day, value: -day, to: noon) ?? noon
                let e = PlayEvent(song: song, startedAt: when, seconds: Double(600 - i * 60), skipped: false)
                e.artist = ["Luna Park", "Mango Static", "Velvet Bus"][i % 3]
                e.genre = ["R&B", "Indie"][i % 2]
                context.insert(e)
                fakes.append(e)
            }
        }
        try? context.save()
        let stats = WrappedStats(events: fakes, period: .all)
        let total = songs.indices.reduce(0) { $0 + 3 * (600 - $1 * 60) }
        check("wrapped", stats.minutes == Int((Double(total) / 60).rounded()) && stats.songs.first?.name == first.title
              && stats.plays == songs.count * 3 && stats.streak == 3 && stats.busiestHour == 23,
              "minutes=\(stats.minutes) plays=\(stats.plays) streak=\(stats.streak)")
        showWrapped = true
        await pause(1.5)
        await shot("wrapped-minutes")
        await pause(10)
        await shot("wrapped-songs")
        Log.write("SMOKE failures=\(failures)")
        Log.write("SMOKE DONE")
    }
    #endif
}

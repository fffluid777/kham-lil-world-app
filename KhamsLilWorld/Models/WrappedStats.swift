import Foundation

/// Everything Wrapped shows, worked out from your listens.
struct WrappedStats {
    struct Entry: Identifiable {
        let name: String
        var detail = ""
        var seconds: Double = 0
        var plays = 0
        var id: String { name + "|" + detail }
        var minutes: Int { Int((seconds / 60).rounded()) }
    }

    enum Period: String, CaseIterable, Identifiable {
        case month = "This month", year = "This year", all = "All time"
        var id: String { rawValue }

        func start(now: Date = Date()) -> Date {
            let cal = Calendar.current
            switch self {
            case .month: return cal.dateInterval(of: .month, for: now)?.start ?? .distantPast
            case .year: return cal.dateInterval(of: .year, for: now)?.start ?? .distantPast
            case .all: return .distantPast
            }
        }
    }

    var minutes = 0
    var plays = 0
    var songs: [Entry] = []
    var artists: [Entry] = []
    var genres: [Entry] = []
    /// 0...23
    var busiestHour: Int?
    /// Most days in a row with music.
    var streak = 0

    var isEmpty: Bool { songs.isEmpty }

    init(events: [PlayEvent], period: Period) {
        let start = period.start()
        let cal = Calendar.current
        var bySong: [UUID: Entry] = [:]
        var byArtist: [String: Entry] = [:]
        var byGenre: [String: Entry] = [:]
        var byHour: [Int: Double] = [:]
        var days: Set<Date> = []
        var total = 0.0

        for e in events where e.startedAt >= start {
            let play = e.seconds >= 30 ? 1 : 0
            total += e.seconds
            plays += play
            func add(_ entry: inout Entry) {
                entry.seconds += e.seconds
                entry.plays += play
            }
            add(&bySong[e.songID, default: Entry(name: e.title, detail: e.artist)])
            if e.artist != "Unknown artist" { add(&byArtist[e.artist, default: Entry(name: e.artist)]) }
            if e.genre != "Unknown" { add(&byGenre[e.genre, default: Entry(name: e.genre)]) }
            byHour[cal.component(.hour, from: e.startedAt), default: 0] += e.seconds
            days.insert(cal.startOfDay(for: e.startedAt))
        }

        func ranked<C: Collection>(_ c: C) -> [Entry] where C.Element == Entry {
            c.sorted { ($0.seconds, $1.name) > ($1.seconds, $0.name) }
        }
        minutes = Int((total / 60).rounded())
        songs = ranked(bySong.values)
        artists = ranked(byArtist.values)
        genres = ranked(byGenre.values)
        busiestHour = byHour.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key

        var run = 0
        var previous: Date?
        for day in days.sorted() {
            if let previous, cal.date(byAdding: .day, value: 1, to: previous) == day { run += 1 } else { run = 1 }
            streak = max(streak, run)
            previous = day
        }
    }

    var listenerType: (title: String, line: String) {
        switch busiestHour ?? 12 {
        case 5..<11: return ("Early bird", "Your music wakes up before everyone else.")
        case 11..<17: return ("Daydreamer", "Afternoons sound best in your world.")
        case 17..<22: return ("Golden hour", "You press play when the sun goes down.")
        default: return ("Night owl", "Your world comes alive after dark.")
        }
    }
}

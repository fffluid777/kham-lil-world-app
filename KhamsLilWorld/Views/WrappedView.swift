import SwiftData
import SwiftUI

/// Your own Wrapped, any day you like. Tap right for the next card, left to go back.
struct WrappedView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var events: [PlayEvent]

    @State private var period: WrappedStats.Period = .all
    @State private var page = 0
    @State private var progress: CGFloat = 0
    @State private var shown = false

    private enum Card { case minutes, topSong, songs, artists, genres, type, recap }

    private func cards(_ s: WrappedStats) -> [Card] {
        var list: [Card] = [.minutes, .topSong]
        if s.songs.count > 1 { list.append(.songs) }
        if !s.artists.isEmpty { list.append(.artists) }
        if !s.genres.isEmpty { list.append(.genres) }
        return list + [.type, .recap]
    }

    private func colors(_ card: Card) -> (Color, Color) {
        switch card {
        case .minutes: return Theme.covers[0]
        case .topSong: return Theme.covers[1]
        case .songs: return Theme.covers[5]
        case .artists: return Theme.covers[2]
        case .genres: return Theme.covers[3]
        case .type: return Theme.covers[4]
        case .recap: return Theme.covers[0]
        }
    }

    var body: some View {
        let stats = WrappedStats(events: events, period: period)
        let list = cards(stats)
        let index = min(page, list.count - 1)
        let (fill, ink) = stats.isEmpty ? (Theme.nowPlaying, Theme.text) : colors(list[index])

        ZStack {
            fill.ignoresSafeArea()
            if !stats.isEmpty {
                shapes(ink, index: index)
                tapZones(count: list.count)
            }
            VStack(alignment: .leading, spacing: 14) {
                if !stats.isEmpty { bars(count: list.count, index: index, ink: ink) }
                topBar(ink)
                Spacer(minLength: 0)
                Group {
                    if stats.isEmpty { empty } else { cardView(list[index], stats, ink: ink, fill: fill) }
                }
                .opacity(shown ? 1 : 0)
                .offset(y: shown || reduceMotion ? 0 : 50)
                .allowsHitTesting(false)
                Spacer(minLength: 0)
            }
            .padding(20)
        }
        .foregroundStyle(ink)
        .animation(.easeInOut(duration: 0.35), value: index)
        .task(id: "\(page)-\(period.rawValue)") { await run(isLast: index == list.count - 1) }
    }

    // MARK: - Story mechanics

    private func run(isLast: Bool) async {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            shown = false
            progress = 0
        }
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { shown = true }
        withAnimation(.linear(duration: 7)) { progress = 1 }
        guard !isLast else { return }
        try? await Task.sleep(for: .seconds(7))
        guard !Task.isCancelled else { return }
        page += 1
    }

    private func tapZones(count: Int) -> some View {
        HStack(spacing: 0) {
            Button { page = max(0, min(page, count - 1) - 1) } label: { Color.clear.contentShape(Rectangle()) }
                .accessibilityLabel("Previous card")
            Button { if page < count - 1 { page += 1 } } label: { Color.clear.contentShape(Rectangle()) }
                .accessibilityLabel("Next card")
        }
        .buttonStyle(.plain)
    }

    private func bars(count: Int, index: Int, ink: Color) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(ink.opacity(0.25))
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule().fill(ink)
                                .frame(width: geo.size.width * (i < index ? 1 : (i == index ? progress : 0)))
                        }
                    }
                    .frame(height: 4)
            }
        }
        .accessibilityHidden(true)
    }

    private func topBar(_ ink: Color) -> some View {
        HStack {
            Menu {
                ForEach(WrappedStats.Period.allCases) { p in
                    Button(p.rawValue) { page = 0; period = p }
                }
            } label: {
                Label(period.rawValue, systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(Capsule().stroke(ink.opacity(0.4), lineWidth: 1.5))
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 18, weight: .bold)).frame(width: 44, height: 44)
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Close")
        }
        .foregroundStyle(ink)
    }

    /// Big record grooves that swing to a new spot on every card.
    private func shapes(_ ink: Color, index: Int) -> some View {
        let spots: [UnitPoint] = [.topTrailing, .bottomLeading, .bottomTrailing, .topLeading]
        let spot = spots[index % spots.count]
        return GeometryReader { geo in
            ZStack {
                ForEach(0..<5, id: \.self) { i in
                    Circle().stroke(ink.opacity(0.16), lineWidth: 10)
                        .frame(width: 130 + CGFloat(i) * 95)
                }
            }
            .position(x: spot.x * geo.size.width, y: spot.y * geo.size.height)
            .animation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.7), value: index)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Cards

    @ViewBuilder
    private func cardView(_ card: Card, _ s: WrappedStats, ink: Color, fill: Color) -> some View {
        switch card {
        case .minutes:
            VStack(alignment: .leading, spacing: 24) {
                record.frame(maxWidth: .infinity)
                headline("You spent", big: s.minutes.formatted(), s.minutes == 1 ? "minute in your lil world" : "minutes in your lil world")
            }
        case .topSong:
            let top = s.songs[0]
            headline("Your number one song", big: top.name,
                     "\(top.detail == "Unknown artist" ? "" : "by \(top.detail), ")\(amount(top))")
        case .songs:
            ranking("Songs on repeat", s.songs, ink: ink, fill: fill)
        case .artists:
            ranking("Your artists", s.artists, ink: ink, fill: fill)
        case .genres:
            ranking("Your sound", s.genres, ink: ink, fill: fill)
        case .type:
            headline("You're a", big: s.listenerType.title, s.listenerType.line)
        case .recap:
            recap(s)
        }
    }

    /// You, on a record. The shine turns and the picture stays upright.
    private var record: some View {
        let shine = Gradient(stops: [
            .init(color: .clear, location: 0.08), .init(color: .white.opacity(0.16), location: 0.13), .init(color: .clear, location: 0.18),
            .init(color: .clear, location: 0.58), .init(color: .white.opacity(0.16), location: 0.63), .init(color: .clear, location: 0.68)
        ])
        return ZStack {
            Circle().fill(Color(hex: 0x14101C))
            Circle().stroke(Theme.line, lineWidth: 1).padding(13)
            Circle().stroke(Theme.line, lineWidth: 1).padding(24)
            MyPicture(place: .wrapped).clipShape(Circle()).padding(38)
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                Circle().fill(AngularGradient(gradient: shine, center: .center))
                    .rotationEffect(.degrees(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) * 60))
            }
        }
        .frame(width: 224, height: 224)
        .shadow(color: Theme.background.opacity(0.35), radius: 24, y: 10)
        .accessibilityHidden(true)
    }

    private func amount(_ e: WrappedStats.Entry) -> String {
        "\(e.minutes) \(e.minutes == 1 ? "minute" : "minutes")"
    }

    private func headline(_ top: String, big: String, _ bottom: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(top).font(.title3.weight(.semibold))
            Text(big).font(Theme.display(56)).lineLimit(3).minimumScaleFactor(0.4)
            Text(bottom).font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ranking(_ title: String, _ entries: [WrappedStats.Entry], ink: Color, fill: Color) -> some View {
        let top = Array(entries.prefix(5))
        let most = max(top.first?.seconds ?? 1, 1)
        return VStack(alignment: .leading, spacing: 16) {
            Text(title).font(Theme.display(32))
            ForEach(Array(top.enumerated()), id: \.element.id) { i, e in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(i + 1)").font(Theme.display(22)).frame(width: 28, alignment: .leading)
                        Text(e.name).font(.title3.weight(.bold)).lineLimit(1)
                        Spacer()
                        Text(amount(e)).font(.footnote.weight(.semibold).monospacedDigit())
                    }
                    GeometryReader { geo in
                        Capsule().fill(ink)
                            .frame(width: shown ? max(8, geo.size.width * e.seconds / most) : 8)
                            .animation(.spring(response: 0.8, dampingFraction: 0.75).delay(0.15 + Double(i) * 0.1), value: shown)
                    }
                    .frame(height: 8)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func recap(_ s: WrappedStats) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                MyPicture(place: .wrapped)
                    .frame(width: 72, height: 72).clipShape(Circle())
                    .overlay(Circle().stroke(Theme.background, lineWidth: 3))
                Text("kham's lil world").font(Theme.display(30)).lineLimit(1).minimumScaleFactor(0.6)
            }
            fact("Minutes", s.minutes.formatted())
            fact("Songs played", s.plays.formatted())
            fact("Top song", s.songs[0].name)
            if let artist = s.artists.first { fact("Top artist", artist.name) }
            if let genre = s.genres.first { fact("Top genre", genre.name) }
            fact("Longest streak", "\(s.streak) \(s.streak == 1 ? "day" : "days")")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.footnote.weight(.semibold)).opacity(0.75)
            Text(value).font(Theme.display(22)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nothing to wrap yet").font(Theme.display(32))
            Text("Play some songs and your stats show up here. You can come back any day.")
                .font(.title3).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

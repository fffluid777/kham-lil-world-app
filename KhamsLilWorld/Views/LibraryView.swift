import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Where you are in the library.
@MainActor
@Observable
final class LibraryState {
    enum Tab: String, CaseIterable { case songs = "Songs", playlists = "Playlists", artists = "Artists" }
    enum Route: Hashable { case liked, playlist(UUID), artist(String), care }
    var tab = Tab.songs
    var path: [Route] = []
    var search = ""
    /// Lives here so it keeps going when you close the page.
    let ready = GetReady()
}

enum SongSort: String, CaseIterable {
    case title = "Title", artist = "Artist", added = "Newest first", played = "Most played"

    func apply(_ songs: [Song]) -> [Song] {
        func before(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        switch self {
        case .title: return songs.sorted { before($0.title, $1.title) }
        case .artist: return songs.sorted { $0.artist == $1.artist ? before($0.title, $1.title) : before($0.artist, $1.artist) }
        case .added: return songs.sorted { $0.addedAt > $1.addedAt }
        case .played: return songs.sorted { $0.secondsListened > $1.secondsListened }
        }
    }
}

struct LibraryView: View {
    @Bindable var state: LibraryState
    @Environment(Player.self) private var player
    @Environment(DJ.self) private var dj
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Song.title) private var songs: [Song]
    @Query(sort: \Playlist.createdAt, order: .reverse) private var playlists: [Playlist]
    @AppStorage("songSort") private var sort = SongSort.title
    @State private var showImporter = false
    @State private var sheet: SongSheet?
    @State private var doomed: Song?
    @State private var naming = false
    @State private var newName = ""
    @Namespace private var space

    var body: some View {
        NavigationStack(path: $state.path) {
            List {
                if state.search.nonEmpty != nil {
                    results
                } else {
                    tabs
                    switch state.tab {
                    case .songs: songSections
                    case .playlists: playlistSection
                    case .artists: artistSection
                    }
                }
            }
            .contentMargins(.top, 4, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $state.search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Songs, artists, genres")
            .autocorrectionDisabled()
            .toolbar { toolbar }
            .navigationDestination(for: LibraryState.Route.self) { route in
                if route == .care {
                    CareView(ready: state.ready)
                } else {
                    SongListPage(route: route, sheet: $sheet) { dismiss() }
                }
            }
        }
        .tint(Theme.accent)
        .songSheets($sheet)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                await MusicImporter.importPicked(urls, into: context)
                await dj.studyLibrary()
            }
        }
        .alert("New playlist", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create", action: createPlaylist)
            Button("Cancel", role: .cancel) { newName = "" }
        }
        .confirmationDialog("Delete \"\(doomed?.title ?? "")\"?", isPresented: deleting, titleVisibility: .visible, presenting: doomed) { song in
            Button("Delete from this app", role: .destructive) { LibraryKeeper.delete(song, player: player, context: context) }
        } message: { _ in
            Text("This removes the song file from the app. It can't be undone, but you can add the song again later.")
        }
    }

    private var deleting: Binding<Bool> { Binding { doomed != nil } set: { if !$0 { doomed = nil } } }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
        ToolbarItem(placement: .topBarTrailing) {
            Button { state.path = [.care] } label: { Image(systemName: "wand.and.stars") }.accessibilityLabel("Look after my songs")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { showImporter = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add songs")
        }
    }

    // MARK: - Tabs

    private var tabs: some View {
        HStack(spacing: 8) {
            ForEach(LibraryState.Tab.allCases, id: \.self) { t in tabButton(t) }
            Spacer(minLength: 0)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
        .listRowSeparator(.hidden)
    }

    private func tabButton(_ t: LibraryState.Tab) -> some View {
        let on = state.tab == t
        return Button {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { state.tab = t }
        } label: {
            Text(t.rawValue)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).frame(height: 36)
                .foregroundStyle(on ? Theme.background : Theme.text)
                .background { if on { Capsule().fill(Theme.accent).matchedGeometryEffect(id: "tab", in: space) } }
                .overlay(Capsule().stroke(on ? Theme.accent : Theme.line, lineWidth: 1))
        }
        .buttonStyle(BounceStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - Songs

    @ViewBuilder private var songSections: some View {
        let list = sort.apply(songs)
        if !list.isEmpty {
            PlayButtons(songs: list) { dismiss() }
        }
        Section {
            ForEach(list) { song in row(song, in: list) }
        } header: {
            HStack {
                Text("\(songs.count) \(songs.count == 1 ? "song" : "songs")")
                Spacer()
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(SongSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label(sort.rawValue, systemImage: "arrow.up.arrow.down").font(.caption.weight(.semibold))
                }
            }
            .textCase(nil)
        } footer: {
            Text("From your PC: plug in your iPhone, open the Apple Devices app, choose Files, then drag songs onto kham's lil world. They show up here next time you open the app.")
                .foregroundStyle(Theme.secondary)
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder private var results: some View {
        let found = sort.apply(songs.filter { LibraryKeeper.matches($0, state.search) })
        let lists = playlists.filter { $0.name.localizedStandardContains(state.search.nonEmpty ?? "") }
        if found.isEmpty, lists.isEmpty {
            ContentUnavailableView.search(text: state.search).listRowBackground(Color.clear)
        }
        if !lists.isEmpty {
            Section("Playlists") { ForEach(lists) { p in playlistLink(p) } }.listRowBackground(Theme.surface)
        }
        if !found.isEmpty {
            Section("Songs") { ForEach(found) { song in row(song, in: found) } }.listRowBackground(Theme.surface)
        }
    }

    private func row(_ song: Song, in list: [Song]) -> some View {
        SongRow(song: song, sheet: $sheet) {
            player.play(song, in: list)
            dismiss()
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button { doomed = song } label: { Label("Delete", systemImage: "trash") }.tint(.red)
        }
        .swipeActions(edge: .leading) {
            Button { player.playNext(song) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .tint(Theme.accent)
        }
    }

    // MARK: - Playlists and artists

    private var playlistSection: some View {
        Section {
            NavigationLink(value: LibraryState.Route.liked) {
                HStack(spacing: 12) {
                    Image(systemName: "heart.fill").font(.title3).foregroundStyle(Theme.background)
                        .frame(width: 52, height: 52)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.warm))
                    titles("Liked songs", songs.filter { $0.likedAt != nil }.count)
                }
            }
            ForEach(playlists) { p in playlistLink(p) }
            Button { naming = true } label: {
                Label("New playlist", systemImage: "plus").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44)
            }
        }
        .listRowBackground(Theme.surface)
    }

    private func playlistLink(_ p: Playlist) -> some View {
        let inside = p.songs(from: songs)
        return NavigationLink(value: LibraryState.Route.playlist(p.id)) {
            HStack(spacing: 12) {
                if let place = MyPicture.cover(for: p.name) {
                    MyPicture(place: place).frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    CoverStack(songs: inside, size: 52)
                }
                titles(p.name, inside.count)
            }
        }
    }

    private var artistSection: some View {
        let groups = Dictionary(grouping: songs, by: \.artist)
        let names = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return Section {
            ForEach(names, id: \.self) { name in
                NavigationLink(value: LibraryState.Route.artist(name)) {
                    HStack(spacing: 12) {
                        if let first = groups[name]?.first { ArtworkView(song: first, size: 52, disc: true) }
                        titles(name, groups[name]?.count ?? 0)
                    }
                }
            }
        }
        .listRowBackground(Theme.surface)
    }

    private func titles(_ name: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text("\(count) \(count == 1 ? "song" : "songs")").font(.caption).foregroundStyle(Theme.secondary)
        }
    }

    private func createPlaylist() {
        guard let name = newName.nonEmpty else { return }
        let p = Playlist(name: name)
        context.insert(p)
        LibraryKeeper.save(context)
        newName = ""
        state.path = [.playlist(p.id)]
    }
}

/// One song in a list, with its menu.
struct SongRow: View {
    let song: Song
    @Binding var sheet: SongSheet?
    let play: () -> Void
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isCurrent = player.current?.id == song.id
        HStack(spacing: 8) {
            Button(action: play) {
                HStack(spacing: 12) {
                    ArtworkView(song: song, size: 48, disc: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.body.weight(.semibold)).foregroundStyle(isCurrent ? Theme.accent : Theme.text).lineLimit(1)
                        Text(detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if isCurrent {
                        Image(systemName: "waveform").foregroundStyle(Theme.accent)
                            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying && !reduceMotion)
                            .accessibilityLabel("Playing now")
                    }
                    if song.likedAt != nil {
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.warm).accessibilityLabel("Liked")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(BounceStyle(scale: 0.97, ripple: false))
            Menu {
                SongMenu(song: song, sheet: $sheet)
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.secondary).frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("More for \(song.title)")
        }
    }

    private var detail: String {
        song.genre == "Unknown" ? song.artist : "\(song.artist) · \(song.genre)"
    }
}

/// Play and Shuffle, side by side.
struct PlayButtons: View {
    let songs: [Song]
    let done: () -> Void
    @Environment(Player.self) private var player

    var body: some View {
        HStack(spacing: 10) {
            button("Play", "play.fill", fill: Theme.accent, ink: Theme.background) { player.playAll(songs, shuffled: false); done() }
            button("Shuffle", "shuffle", fill: Theme.surface, ink: Theme.text) { player.playAll(songs, shuffled: true); done() }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }

    private func button(_ name: String, _ icon: String, fill: Color, ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(ink)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(BounceStyle(scale: 0.94))
    }
}

/// Up to three covers, fanned out like a hand of cards.
struct CoverStack: View {
    let songs: [Song]
    let size: CGFloat

    var body: some View {
        let top = Array(songs.prefix(3))
        ZStack {
            if top.isEmpty {
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).fill(Theme.line)
                Image(systemName: "music.note").font(.system(size: size * 0.35)).foregroundStyle(Theme.secondary)
            }
            ForEach(Array(top.enumerated().reversed()), id: \.element.id) { i, song in
                let side: CGFloat = i == 0 ? 0 : (i == 1 ? 1 : -1)
                ArtworkView(song: song, size: size * 0.74, disc: false)
                    .scaleEffect(i == 0 ? 1 : 0.88)
                    .rotationEffect(.degrees(Double(side) * 14))
                    .offset(x: side * size * 0.17)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Liked songs, one playlist, or one artist.
struct SongListPage: View {
    let route: LibraryState.Route
    @Binding var sheet: SongSheet?
    let close: () -> Void
    @Environment(Player.self) private var player
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Song.title) private var library: [Song]
    @Query private var playlists: [Playlist]
    @State private var renaming = false
    @State private var name = ""
    @State private var confirmDelete = false
    @State private var adding = false
    @State private var fanned = false

    private var playlist: Playlist? {
        guard case .playlist(let id) = route else { return nil }
        return playlists.first { $0.id == id }
    }

    private var songs: [Song] {
        switch route {
        case .liked: return library.filter { $0.likedAt != nil }.sorted { ($0.likedAt ?? .distantPast) > ($1.likedAt ?? .distantPast) }
        case .playlist: return playlist?.songs(from: library) ?? []
        case .artist(let name): return library.filter { $0.artist == name }
        case .care: return []
        }
    }

    private var title: String {
        switch route {
        case .liked: return "Liked songs"
        case .playlist: return playlist?.name ?? "Playlist"
        case .artist(let name): return name
        case .care: return ""
        }
    }

    var body: some View {
        let list = songs
        List {
            header(list)
            if !list.isEmpty { PlayButtons(songs: list, done: close) }
            Section {
                rows(list)
                if playlist != nil {
                    Button { adding = true } label: {
                        Label("Add songs", systemImage: "plus").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44)
                    }
                }
            } footer: {
                if let hint = hint(list) { Text(hint).foregroundStyle(Theme.secondary) }
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let playlist {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { name = playlist.name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete playlist", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Playlist options")
                }
            }
        }
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") {
                if let new = name.nonEmpty { playlist?.name = new; LibraryKeeper.save(context) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this playlist?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete playlist", role: .destructive, action: deletePlaylist)
        } message: {
            Text("The songs stay in your library.")
        }
        .sheet(isPresented: $adding) {
            if let playlist { AddSongsView(playlist: playlist) }
        }
        .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.6).delay(0.15)) { fanned = true } }
    }

    private func header(_ list: [Song]) -> some View {
        let minutes = Int((list.reduce(0) { $0 + $1.duration } / 60).rounded())
        return VStack(spacing: 8) {
            Group {
                if let place = playlist.flatMap({ MyPicture.cover(for: $0.name) }) {
                    MyPicture(place: place).frame(width: 150, height: 150).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                } else {
                    CoverStack(songs: list, size: 150)
                }
            }
            .scaleEffect(fanned ? 1 : 0.6)
            .rotationEffect(.degrees(fanned ? 0 : -20))
            Text(title).font(Theme.display(26)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            Text("\(list.count) \(list.count == 1 ? "song" : "songs") · \(minutes) min").font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private func rows(_ list: [Song]) -> some View {
        if playlist != nil {
            ForEach(list) { song in row(song, list) }
                .onMove { from, to in
                    var ids = list.map(\.id)
                    ids.move(fromOffsets: from, toOffset: to)
                    playlist?.songIDs = ids
                    LibraryKeeper.save(context)
                }
                .onDelete { offsets in
                    let gone = Set(offsets.map { list[$0].id })
                    playlist?.songIDs.removeAll { gone.contains($0) }
                    LibraryKeeper.save(context)
                }
        } else {
            ForEach(list) { song in row(song, list) }
        }
    }

    private func row(_ song: Song, _ list: [Song]) -> some View {
        SongRow(song: song, sheet: $sheet) {
            player.play(song, in: list)
            close()
        }
    }

    private func hint(_ list: [Song]) -> String? {
        switch route {
        case .liked: return list.isEmpty ? "Tap the heart on a song and it shows up here." : nil
        case .playlist: return list.isEmpty ? "Nothing in here yet." : "Hold and drag to change the order. Swipe left to take a song out."
        case .artist, .care: return nil
        }
    }

    private func deletePlaylist() {
        guard let playlist else { return }
        dismiss()
        context.delete(playlist)
        LibraryKeeper.save(context)
    }
}

/// Tick the songs you want in a playlist.
struct AddSongsView: View {
    let playlist: Playlist
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Song.title) private var songs: [Song]
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(songs.filter { LibraryKeeper.matches($0, search) }) { song in row(song) }
                    .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Add to \(playlist.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.accent)
    }

    private func row(_ song: Song) -> some View {
        let on = playlist.songIDs.contains(song.id)
        return Button {
            playlist.toggle(song)
            LibraryKeeper.save(context)
        } label: {
            HStack(spacing: 12) {
                ArtworkView(song: song, size: 44, disc: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title3)
                    .foregroundStyle(on ? Theme.accent : Theme.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BounceStyle(scale: 0.97, ripple: false))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

import PhotosUI
import SwiftData
import SwiftUI

/// Screens that open from a song's menu.
enum SongSheet: Identifiable {
    case addTo(Song), edit(Song)
    var id: String {
        switch self {
        case .addTo(let s): return "add-\(s.id)"
        case .edit(let s): return "edit-\(s.id)"
        }
    }
}

extension View {
    func songSheets(_ sheet: Binding<SongSheet?>) -> some View {
        self.sheet(item: sheet) { which in
            switch which {
            case .addTo(let song): PlaylistPicker(song: song).presentationDetents([.medium, .large])
            case .edit(let song): EditSongView(song: song)
            }
        }
    }
}

/// Everything you can do with a song, for menus.
struct SongMenu: View {
    let song: Song
    @Binding var sheet: SongSheet?
    @Environment(Player.self) private var player
    @Environment(\.modelContext) private var context

    var body: some View {
        Button {
            song.likedAt = song.likedAt == nil ? Date() : nil
            LibraryKeeper.save(context)
        } label: {
            Label(song.likedAt == nil ? "Like" : "Unlike", systemImage: song.likedAt == nil ? "heart" : "heart.slash")
        }
        if player.current?.id != song.id {
            Button { player.playNext(song) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { player.addToQueue(song) } label: { Label("Add to queue", systemImage: "text.append") }
        }
        Button { sheet = .addTo(song) } label: { Label("Add to playlist", systemImage: "plus.square.on.square") }
        Button { sheet = .edit(song) } label: { Label("Edit song info", systemImage: "pencil") }
    }
}

/// A heart that bursts when you like something.
struct LikeButton: View {
    let song: Song
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bursts = 0

    private var liked: Bool { song.likedAt != nil }

    var body: some View {
        Button {
            song.likedAt = liked ? nil : Date()
            if liked { bursts += 1 }
            LibraryKeeper.save(context)
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(liked ? Theme.warm : Theme.text)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: bursts)
                .frame(width: 44, height: 44)
                .background { if !reduceMotion { sparks } }
        }
        .buttonStyle(BounceStyle(scale: 0.7, ripple: false))
        .accessibilityLabel(liked ? "Unlike" : "Like")
    }

    private var sparks: some View {
        KeyframeAnimator(initialValue: CGFloat(1), trigger: bursts) { p in
            ZStack {
                ForEach(0..<10, id: \.self) { i in spark(i, p) }
            }
        } keyframes: { _ in
            MoveKeyframe(CGFloat(0))
            CubicKeyframe(CGFloat(1), duration: 0.7)
        }
        .allowsHitTesting(false)
    }

    private func spark(_ i: Int, _ p: CGFloat) -> some View {
        let angle = Double(i) / 10 * 2 * .pi
        let reach = (i.isMultiple(of: 2) ? 38 : 26) * p
        let size = 7 * (1 - p)
        return Circle()
            .fill(i.isMultiple(of: 2) ? Theme.warm : Theme.accent)
            .frame(width: size, height: size)
            .offset(x: CGFloat(cos(angle)) * reach, y: CGFloat(sin(angle)) * reach)
    }
}

/// Pick which playlists a song belongs to.
struct PlaylistPicker: View {
    let song: Song
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Playlist.createdAt, order: .reverse) private var playlists: [Playlist]
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New playlist", text: $name).submitLabel(.done).onSubmit(create)
                        Button("Create", action: create).disabled(name.nonEmpty == nil).foregroundStyle(Theme.accent)
                    }
                }
                .listRowBackground(Theme.surface)
                Section {
                    ForEach(playlists) { p in row(p) }
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.accent)
    }

    private func row(_ p: Playlist) -> some View {
        let on = p.songIDs.contains(song.id)
        return Button {
            p.toggle(song)
            LibraryKeeper.save(context)
        } label: {
            HStack {
                Text(p.name).foregroundStyle(Theme.text)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? Theme.accent : Theme.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func create() {
        guard let name = name.nonEmpty else { return }
        context.insert(Playlist(name: name, songIDs: [song.id]))
        LibraryKeeper.save(context)
        self.name = ""
    }
}

/// Fix a song's name, artist, genre or cover.
struct EditSongView: View {
    let song: Song
    @Environment(Player.self) private var player
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var songs: [Song]
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var genre = ""
    @State private var photo: PhotosPickerItem?
    @State private var cover: UIImage?
    @State private var photoFailed = false

    private var genres: [String] {
        let mine = Set(songs.map(\.genre)).subtracting(["Unknown"])
        let common = ["Pop", "Hip-Hop", "R&B", "Rock", "Indie", "Electronic", "K-Pop", "Country"]
        return mine.sorted() + common.filter { !mine.contains($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { coverRow }.listRowBackground(Color.clear)
                Section {
                    field("Title", $title)
                    field("Artist", $artist)
                    field("Album", $album)
                    if artist.nonEmpty == nil, let parts = LibraryKeeper.split(title) {
                        Button("Use \"\(parts.artist)\" as the artist") {
                            artist = parts.artist
                            title = parts.title
                        }
                        .foregroundStyle(Theme.accent)
                    }
                }
                .listRowBackground(Theme.surface)
                Section {
                    field("Genre", $genre)
                    genreRow
                } footer: {
                    Text("Your DJ and your Wrapped both use the genre.").foregroundStyle(Theme.secondary)
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Edit song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(title.nonEmpty == nil) }
            }
        }
        .tint(Theme.accent)
        .onAppear(perform: fill)
        .onChange(of: photo) { _, item in
            Task { await load(item) }
        }
    }

    private func fill() {
        title = song.title
        artist = song.artist == "Unknown artist" ? "" : song.artist
        album = song.album
        genre = song.genre == "Unknown" ? "" : song.genre
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(name).foregroundStyle(Theme.secondary).frame(width: 60, alignment: .leading)
            TextField(name, text: text).foregroundStyle(Theme.text)
        }
    }

    private var coverRow: some View {
        VStack(spacing: 10) {
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill()
                    .frame(width: 150, height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            } else {
                ArtworkView(song: song, size: 150, disc: false)
            }
            PhotosPicker(selection: $photo, matching: .images) {
                Text("Choose a cover").font(.subheadline.weight(.semibold)).frame(minHeight: 36)
            }
            if photoFailed { Text("Couldn't open that photo").font(.caption).foregroundStyle(Theme.warm) }
        }
        .frame(maxWidth: .infinity)
    }

    private var genreRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(genres, id: \.self) { g in
                    Button { genre = g } label: {
                        Text(g).font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).frame(height: 34)
                            .foregroundStyle(genre == g ? Theme.background : Theme.text)
                            .background(Capsule().fill(genre == g ? Theme.accent : Theme.line))
                    }
                    .buttonStyle(BounceStyle(ripple: false))
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        let data = try? await item.loadTransferable(type: Data.self)
        let image = data.flatMap { UIImage(data: $0) }.map { ArtworkCache.shrink($0) }
        photoFailed = image == nil
        if let image { cover = image }
    }

    private func save() {
        LibraryKeeper.edit(song, title: title, artist: artist, album: album, genre: genre, context: context)
        if let cover, let data = cover.jpegData(compressionQuality: 0.85) {
            song.artwork = data
            ArtworkCache.forget(song)
            LibraryKeeper.save(context)
        }
        player.infoChanged(song)
        dismiss()
    }
}

/// What's playing next. Drag to reorder, swipe to remove.
struct QueueView: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let song = player.current {
                    Section("Now playing") { label(song, now: true) }.listRowBackground(Theme.surface)
                }
                Section {
                    ForEach(player.upcoming) { song in
                        Button { player.jump(to: song) } label: { label(song, now: false) }
                            .buttonStyle(BounceStyle(scale: 0.97, ripple: false))
                    }
                    .onMove { player.moveUpcoming(from: $0, to: $1) }
                    .onDelete { player.removeUpcoming(at: $0) }
                } header: {
                    Text("Up next")
                } footer: {
                    Text(hint).foregroundStyle(Theme.secondary)
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.accent)
    }

    private var hint: String {
        if !player.upcoming.isEmpty { return "Hold and drag a song to move it. Swipe left to take it out." }
        switch player.repeatMode {
        case .all: return "That's the last song. After it, the list starts over."
        case .one: return "This song repeats until you skip it."
        case .off: return "That's the last song. After it, the music stops."
        }
    }

    private func label(_ song: Song, now: Bool) -> some View {
        HStack(spacing: 12) {
            ArtworkView(song: song, size: 44, disc: now)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.body.weight(.semibold)).foregroundStyle(now ? Theme.accent : Theme.text).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

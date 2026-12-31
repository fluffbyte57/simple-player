import SwiftUI
import UniformTypeIdentifiers

struct SongList: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var explicit = Explicit.shared
    let list: Playlist?                             // nil = all songs, or one of the lists that make themselves
    var smart: Smart?
    @State private var plays: [String: Int] = [:]
    private var everything: Bool { list == nil && smart == nil }
    @State private var search = ""
    @State private var sung: [Song] = []              // songs with the searched words in their lyrics
    @State private var picking = false
    @State private var naming: Song?
    @State private var name = ""
    @State private var removing: Song?

    private var live: Playlist? { list.flatMap { l in player.playlists.first { $0.id == l.id } } }

    private var songs: [Song] {
        var all: [Song]
        if let live { all = live.songs.compactMap { player.library[$0] } } else if let smart { all = smart.songs(player, plays: plays) } else {
            all = player.everySong
        }
        for word in search.split(separator: " ") { all = all.filter { s in [s.title, s.artist, s.album].contains { $0.localizedStandardContains(word) } } }
        return all
    }

    var body: some View {
        // Pins go on top in Songs; a playlist keeps the order you gave it
        let sorted = everything ? marks.sort(songs) : ([], songs), shown = sorted.0 + sorted.1
        let big = search.isEmpty ? Array(sorted.0.prefix(Marks.most)) : []
        List {
            if !big.isEmpty { PinGrid(songs: big, play: { player.start($0, from: shown) }) { menu($0) }.listRowBackground(Color.clear).listRowSeparator(.hidden) }
            ForEach(Array(shown.dropFirst(big.count))) { s in
                Button { player.start(s, from: shown) } label: { row(s) }.listRowBackground(Color.clear)
                    .contextMenu { menu(s) }
                    .swipeActions(edge: .leading) {
                        Button { player.playNext([s]) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }.tint(.indigo)
                        Button { player.playLast([s]) } label: { Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") }.tint(.orange)
                    }
                    .swipeActions(edge: .trailing) {
                        Button { withAnimation { marks.like(s, !marks.liked(s)) } } label: { Label(marks.liked(s) ? "Unlike" : "Like", systemImage: marks.liked(s) ? "heart.slash.fill" : "heart.fill") }.tint(Color(0xE5484D))
                        if everything { Button { player.togglePin(s) } label: { Label(marks.pinned(s) ? "Unpin" : "Pin", systemImage: marks.pinned(s) ? "pin.slash.fill" : "pin.fill") }.tint(.accent) }
                        if let live { Button("Remove") { player.update(live) { $0.songs.removeAll { $0 == s.id } } }.tint(.red) }
                    }
            }
            .onMove(perform: list == nil || !search.isEmpty ? nil : { from, to in move(shown, from, to) })
            if everything, !search.isEmpty {
                let more = sung.filter { s in !shown.contains(s) }
                if !more.isEmpty {
                    Section { ForEach(more) { s in Button { player.start(s, from: more) } label: { row(s) }.listRowBackground(Color.clear).contextMenu { menu(s) } } }
                        header: { Label("In the lyrics", systemImage: "quote.bubble").font(.subheadline.weight(.semibold)).foregroundColor(.accent) }
                }
            }
        }
        .listStyle(.plain)
        .background(Color(0x17191D))
        .scrollContentBackground(.hidden)
        .searchable(text: $search, prompt: everything ? "Songs, artists or lyrics" : "Search")
        .task(id: search) {
            let words = Words.split(search)
            guard everything, words.count >= 2, search.count >= 6 else { sung = []; return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let hits = await Finder.shared.sung(words, player, plays: History.shared.plays)
            if !Task.isCancelled { sung = hits.prefix(12).compactMap { if case .song(let s) = $0.found { return s }; return nil } }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.look)) { n in if everything { search = n.object as? String ?? "" } }
        #endif
        .navigationTitle(list?.name ?? smart?.title ?? "Songs")
        .toolbar {
            if !everything, !shown.isEmpty {
                Menu {
                    Button("Play Next") { player.playNext(shown) }
                    Button("Play Last") { player.playLast(shown) }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Queue this playlist")
            }
            if everything { Button { picking = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add music") } else if list != nil { EditButton() }
        }
        .refreshable { await player.refresh() }
        .onAppear { if smart == .mostPlayed { plays = History.shared.plays } }
        .overlay { if shown.isEmpty && (search.isEmpty || sung.isEmpty) { empty } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio, .folder, .mpeg4Movie, .data], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await player.bringIn(urls) } }
        }
        .alert("New playlist", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let n = name.trimmingCharacters(in: .whitespaces)
                if let p = player.problem(withName: n) { player.notice = p } else if let s = naming { _ = player.create(n, [s]) }
                name = ""
            }
        }
        .confirmationDialog("Delete \"\(removing?.title ?? "")\" from this iPhone?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Delete song", role: .destructive) { if let s = removing { player.deleteSong(s) } }
        } message: { Text("This can't be undone.") }
    }

    private func row(_ s: Song) -> some View {
        HStack(spacing: 12) {
            Thumb(song: s)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if everything && marks.pinned(s) { Image(systemName: "pin.fill").font(.caption2).foregroundColor(.accent).accessibilityLabel("Pinned") }
                    Text(s.title).foregroundColor(s == player.current ? .accent : .primary)
                    if smart != .liked && marks.liked(s) { Image(systemName: "heart.fill").font(.caption2).foregroundColor(Color(0xFF5A5F)).accessibilityLabel("Liked") }
                }
                HStack(spacing: 5) { if explicit.has(s) { EMark() }; Text(s.artist).font(.subheadline).foregroundColor(.secondary) }
            }.lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(s.atmos == true ? "Atmos" : s.hiRes ? "Hi-Res" : s.losslessText).foregroundColor(s.atmos == true || s.lossless ? .accent : .secondary)
                if smart == .mostPlayed, let n = plays[Playlist.short(s.id)] { Text(n == 1 ? "1 play" : "\(n) plays").foregroundColor(.secondary) } else { Text(s.timeText).foregroundColor(.secondary) }
            }.font(.caption)
        }.contentShape(Rectangle())
    }

    @ViewBuilder private func menu(_ s: Song) -> some View {
        Section(s.fullQualityText) {
            Button { player.playNext([s]) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { player.playLast([s]) } label: { Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") }
            Button { withAnimation { marks.like(s, !marks.liked(s)) } } label: { Label(marks.liked(s) ? "Unlike" : "Like", systemImage: marks.liked(s) ? "heart.slash" : "heart") }
            Button { player.togglePin(s) } label: { Label(marks.pinned(s) ? "Unpin" : "Pin to top", systemImage: marks.pinned(s) ? "pin.slash" : "pin") }
            Menu("Add to playlist") {
                ForEach(player.playlists.filter { $0.id != list?.id }) { p in Button(p.name) { player.add([s], to: p) } }
                Button("New playlist...") { naming = s }
            }
            if let live { Button("Remove from playlist") { player.update(live) { $0.songs.removeAll { $0 == s.id } } } } else { Button("Delete from iPhone", role: .destructive) { removing = s } }
        }
    }

    @ViewBuilder private var empty: some View {
        VStack(spacing: 14) {
            if player.scanning { ProgressView(); Text("Reading your music...") } else if !search.isEmpty { Text("No songs match your search.") } else if let smart { Text(smart.empty) } else if list != nil {
                Text("This playlist is empty.\nHold a song in Songs to add it.")
            } else {
                Text("No music yet").font(.title3.weight(.semibold)).foregroundColor(.primary)
                Text("Copy songs into the Simple Player folder from your computer, or add them from the Files app.")
                Button { picking = true } label: { Text("Add music").font(.headline).foregroundColor(.accent).padding(.horizontal, 22).frame(height: 46).contentShape(Capsule()) }.buttonStyle(.plain).glass()
            }
        }.multilineTextAlignment(.center).foregroundColor(.secondary).padding(40)
    }

    private func move(_ shown: [Song], _ from: IndexSet, _ to: Int) {
        guard let live else { return }
        var ids = shown.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        player.update(live) { p in let missing = p.songs.filter { !ids.contains($0) }; p.songs = ids + missing }
    }
}

struct Playlists: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var marks = Marks.shared
    @State private var asking = false
    @State private var renaming: Playlist?
    @State private var styling: Playlist?
    @State private var name = ""

    var body: some View {
        List {
            ForEach(Smart.shown, id: \.self) { s in
                NavigationLink(value: s) {
                    HStack(spacing: 14) {
                        SmartIcon(list: s)
                        VStack(alignment: .leading, spacing: 2) { Text(s.title).font(.headline); Text(note(s)).font(.subheadline).foregroundColor(.secondary) }.lineLimit(1)
                    }
                }.listRowBackground(Color.clear)
            }
            ForEach(player.playlists) { p in
                NavigationLink(value: p) {
                    HStack(spacing: 14) {
                        PlaylistIcon(list: p)
                        VStack(alignment: .leading, spacing: 2) { Text(p.name).font(.headline); Text(p.songs.count == 1 ? "1 song" : "\(p.songs.count) songs").font(.subheadline).foregroundColor(.secondary) }.lineLimit(1)
                    }
                }.listRowBackground(Color.clear)
                    .contextMenu { Button { styling = p } label: { Label("Change icon", systemImage: "paintpalette") }; Button { name = p.name; renaming = p } label: { Label("Rename", systemImage: "pencil") } }
                    .swipeActions { Button("Delete", role: .destructive) { player.delete(p) } }
            }
        }
        .listStyle(.plain).background(Color(0x17191D)).scrollContentBackground(.hidden)
        .navigationTitle("Playlists")
        .navigationDestination(for: Playlist.self) { SongList(list: $0) }
        .navigationDestination(for: Smart.self) { SongList(list: nil, smart: $0) }
        .toolbar { Button { name = ""; asking = true } label: { Image(systemName: "plus") }.accessibilityLabel("New playlist") }
        .sheet(item: $styling) { IconPicker(list: $0) }
        .alert("New playlist", isPresented: $asking) { TextField("Name", text: $name); Button("Cancel", role: .cancel) {}; Button("Save") { save(nil) } }
        .alert("Rename playlist", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in TextField("Name", text: $name); Button("Cancel", role: .cancel) {}; Button("Save") { save(p) } }
    }

    private func note(_ s: Smart) -> String {
        func songs(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }
        switch s {
        case .liked: return songs(marks.likes(player.library).count)
        case .atmos: return songs(player.library.values.reduce(0) { $0 + ($1.atmos == true ? 1 : 0) })
        default: return "Your top \(Smart.most)"
        }
    }
    private func save(_ p: Playlist?) {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let wrong = player.problem(withName: n, renaming: p) { player.notice = wrong } else if let p { if player.rename(p, to: n) != nil { Marks.shared.renamed(p.name, n) } } else { _ = player.create(n, []) }
    }
}

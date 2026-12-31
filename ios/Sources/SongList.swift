import SwiftUI
import UniformTypeIdentifiers

struct SongList: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var marks = Marks.shared
    let list: Playlist?                             // nil = all songs
    @State private var search = ""
    @State private var picking = false
    @State private var naming: Song?
    @State private var name = ""
    @State private var removing: Song?

    private var live: Playlist? { list.flatMap { l in player.playlists.first { $0.id == l.id } } }

    private var songs: [Song] {
        var all: [Song]
        if let live { all = live.songs.compactMap { player.library[$0] } } else {
            all = player.library.values.sorted {
                for (a, b) in [($0.artist, $1.artist), ($0.album, $1.album)] { let c = a.localizedStandardCompare(b); if c != .orderedSame { return c == .orderedAscending } }
                return $0.trackNo != $1.trackNo ? $0.trackNo < $1.trackNo : $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
        for word in search.split(separator: " ") { all = all.filter { s in [s.title, s.artist, s.album].contains { $0.localizedStandardContains(word) } } }
        return all
    }

    var body: some View {
        // Pins go on top in Songs; a playlist keeps the order you gave it
        let sorted = list == nil ? marks.sort(songs) : ([], songs), shown = sorted.0 + sorted.1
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
                        if list == nil { Button { player.togglePin(s) } label: { Label(marks.pinned(s) ? "Unpin" : "Pin", systemImage: marks.pinned(s) ? "pin.slash.fill" : "pin.fill") }.tint(.accent) }
                        if let live { Button("Remove") { player.update(live) { $0.songs.removeAll { $0 == s.id } } }.tint(.red) }
                    }
            }
            .onMove(perform: list == nil || !search.isEmpty ? nil : { from, to in move(shown, from, to) })
        }
        .listStyle(.plain)
        .background(Color(0x17191D))
        .scrollContentBackground(.hidden)
        .searchable(text: $search, prompt: "Search")
        .navigationTitle(list?.name ?? "Songs")
        .toolbar {
            if let live, !live.songs.isEmpty {
                Menu {
                    Button("Play Next") { player.playNext(live.songs.compactMap { player.library[$0] }) }
                    Button("Play Last") { player.playLast(live.songs.compactMap { player.library[$0] }) }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Queue this playlist")
            }
            if list == nil { Button { picking = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add music") } else { EditButton() }
        }
        .refreshable { await player.refresh() }
        .overlay { if shown.isEmpty { empty } }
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
                    if list == nil && marks.pinned(s) { Image(systemName: "pin.fill").font(.caption2).foregroundColor(.accent).accessibilityLabel("Pinned") }
                    Text(s.title).foregroundColor(s == player.current ? .accent : .primary)
                }
                Text(s.artist).font(.subheadline).foregroundColor(.secondary)
            }.lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(s.atmos == true ? "Atmos" : s.hiRes ? "Hi-Res" : s.losslessText).foregroundColor(s.atmos == true || s.lossless ? .accent : .secondary)
                Text(s.timeText).foregroundColor(.secondary)
            }.font(.caption)
        }.contentShape(Rectangle())
    }

    @ViewBuilder private func menu(_ s: Song) -> some View {
        Section(s.fullQualityText) {
            Button { player.playNext([s]) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { player.playLast([s]) } label: { Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") }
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
            if player.scanning { ProgressView(); Text("Reading your music...") } else if !search.isEmpty { Text("No songs match your search.") } else if list != nil {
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
    @State private var asking = false
    @State private var renaming: Playlist?
    @State private var styling: Playlist?
    @State private var name = ""

    var body: some View {
        List {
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
        .toolbar { Button { name = ""; asking = true } label: { Image(systemName: "plus") }.accessibilityLabel("New playlist") }
        .overlay { if player.playlists.isEmpty { Text("No playlists yet.\nTap + to make one.").multilineTextAlignment(.center).foregroundColor(.secondary) } }
        .sheet(item: $styling) { IconPicker(list: $0) }
        .alert("New playlist", isPresented: $asking) { TextField("Name", text: $name); Button("Cancel", role: .cancel) {}; Button("Save") { save(nil) } }
        .alert("Rename playlist", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in TextField("Name", text: $name); Button("Cancel", role: .cancel) {}; Button("Save") { save(p) } }
    }

    private func save(_ p: Playlist?) {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let wrong = player.problem(withName: n, renaming: p) { player.notice = wrong } else if let p { if player.rename(p, to: n) != nil { Marks.shared.renamed(p.name, n) } } else { _ = player.create(n, []) }
    }
}

import SwiftUI

struct ContentView: View {
    @EnvironmentObject var player: Player
    @AppStorage("lyrics") private var showLyrics = true
    @AppStorage("room") private var showRoom = false
    @State private var open: String? = ""                    // a playlist's id, or "" for all songs
    @State private var search = ""
    @State private var picked = Set<Song.ID>()
    @State private var order: [KeyPathComparator<Song>] = []
    @State private var naming: Naming?
    @State private var styling: Playlist?
    @ObservedObject private var marks = Marks.shared

    struct Naming: Identifiable { let id = UUID(); var songs: [Song] = []; var renaming: Playlist? }

    private var list: Playlist? { player.playlists.first { $0.id == open } }

    private var songs: [Song] {
        var all: [Song]
        if let list { all = list.songs.compactMap { player.library[$0] } } else {
            all = player.library.values.sorted {
                for (a, b) in [($0.artist, $1.artist), ($0.album, $1.album)] { let c = a.localizedStandardCompare(b); if c != .orderedSame { return c == .orderedAscending } }
                return $0.trackNo != $1.trackNo ? $0.trackNo < $1.trackNo : $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
        for word in search.split(separator: " ") { all = all.filter { s in [s.title, s.artist, s.album].contains { $0.localizedStandardContains(word) } } }
        return order.isEmpty ? all : all.sorted(using: order)
    }

    var body: some View {
        let shown = songs
        ZStack {
            VStack(spacing: 0) {
                NavigationSplitView {
                    sidebar
                } detail: {
                    HStack(spacing: 0) {
                        table(shown)
                        if sidePanel { Divider(); panel.frame(width: 340) }
                    }
                }
                Divider()
                BottomBar(showLyrics: $showLyrics, showRoom: $showRoom, startFirst: { if let s = shown.first(where: { picked.contains($0.id) }) ?? shown.first { player.start(s, from: shown) } })
            }
            .opacity(player.fancy ? 0 : 1)
            if player.fancy { FancyView(showLyrics: $showLyrics, showRoom: $showRoom) }
        }
        .frame(minWidth: 980, minHeight: 520)
        .toolbar(player.fancy ? .hidden : .visible, for: .windowToolbar)
        .preferredColorScheme(.dark)
        .tint(.accent)
        .sheet(item: $naming) { n in
            NameSheet(renaming: n.renaming) { name in
                if let p = n.renaming { let wasOpen = open == p.id; if let new = player.rename(p, to: name) { marks.renamed(p.name, name); if wasOpen { open = new.id } } } else {
                    let new = player.create(name, n.songs)
                    if n.songs.isEmpty { open = new.id }
                }
            }
        }
        .sheet(item: $styling) { IconPicker(list: $0) }
        .task { await player.scan() }
    }

    private var sidebar: some View {
        List(selection: $open) {
            Label("All songs", systemImage: "music.note.list").tag("")
            Section("Playlists") {
                ForEach(player.playlists) { p in
                    HStack(spacing: 8) { PlaylistIcon(list: p, size: 26); Text(p.name).lineLimit(1) }.tag(p.id).contextMenu {
                        Button("Play Next") { player.playNext(p.songs.compactMap { player.library[$0] }) }
                        Button("Play Last") { player.playLast(p.songs.compactMap { player.library[$0] }) }
                        Divider()
                        Button("Change icon...") { styling = p }
                        Button("Rename...") { naming = Naming(renaming: p) }
                        Button("Move to Trash") { if open == p.id { open = "" }; player.delete(p) }
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Button("New playlist", systemImage: "plus") { naming = Naming() }
                Button("Change music folder", systemImage: "folder") { player.chooseFolder() }
                Button("Rescan", systemImage: "arrow.clockwise") { Task { await player.scan() } }
            }.buttonStyle(.plain).padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func table(_ shown: [Song]) -> some View {
        VStack(spacing: 0) {
            if list == nil && search.isEmpty {
                let pins = Array(marks.sort(shown).pinned.prefix(Marks.most))
                if !pins.isEmpty {
                    PinGrid(songs: pins, play: { player.start($0, from: shown) }) { menu([$0], shown) }.padding(.horizontal, 16).padding(.vertical, 6)
                    Divider()
                }
            }
            GeometryReader { geo in
                // Tight: keep the quality columns and leave out the rest
                if geo.size.width < 700 { narrow(shown) } else { wide(shown) }
            }
        }
        .contextMenu(forSelectionType: Song.ID.self) { ids in
            menu(shown.filter { ids.contains($0.id) }, shown)
        } primaryAction: { ids in
            if let s = shown.first(where: { ids.contains($0.id) }) { player.start(s, from: shown) }
        }
        .onDeleteCommand { remove(picked) }
        .searchable(text: $search, prompt: "Search")
        .navigationTitle(list?.name ?? "All songs")
        .navigationSubtitle(player.scanning ? "Reading your music..." : shown.count == 1 ? "1 song" : "\(shown.count) songs")
        .overlay {
            if shown.isEmpty {
                Text(player.scanning ? "Reading your music..." : !search.isEmpty ? "No songs match your search." : list != nil ? "This playlist is empty.\nRight-click songs in All songs to add them."
                    : "No music found in\n\(player.folder.path)\nUse Change music folder to pick another one.").multilineTextAlignment(.center).foregroundColor(.secondary).allowsHitTesting(false)
            }
        }
    }

    private func title(_ s: Song) -> some View { Text(s.title).foregroundColor(s == player.current ? .accent : .primary) }
    private func quiet(_ text: String) -> some View { Text(text).foregroundColor(.secondary) }

    private func wide(_ shown: [Song]) -> some View {
        Table(shown, selection: $picked, sortOrder: $order) {
            TableColumn("Title", value: \.title) { title($0) }.width(min: 110, ideal: 200)
            TableColumn("Artist", value: \.artist) { quiet($0.artist) }.width(min: 70, ideal: 120)
            TableColumn("Album", value: \.album) { quiet($0.album) }.width(min: 60, ideal: 120)
            TableColumn("Quality", value: \.qualityRank) { quiet($0.qualityText) }.width(min: 145, ideal: 150)
            TableColumn("Lossless", value: \.losslessRank) { quiet($0.losslessText) }.width(min: 96, ideal: 100)
            TableColumn("Atmos", value: \.atmosText) { quiet($0.atmosText) }.width(min: 44, ideal: 48)
            TableColumn("Time", value: \.duration) { quiet($0.timeText) }.width(min: 38, ideal: 42)
        }
    }

    private func narrow(_ shown: [Song]) -> some View {
        Table(shown, selection: $picked, sortOrder: $order) {
            TableColumn("Title", value: \.title) { title($0) }.width(min: 80, ideal: 120)
            TableColumn("Quality", value: \.qualityRank) { quiet($0.qualityText) }.width(min: 145, ideal: 146)
            TableColumn("Lossless", value: \.losslessRank) { quiet($0.losslessText) }.width(min: 96, ideal: 97)
            TableColumn("Atmos", value: \.atmosText) { quiet($0.atmosText) }.width(min: 44, ideal: 45)
        }
    }

    @ViewBuilder private func menu(_ songs: [Song], _ shown: [Song]) -> some View {
        if let first = songs.first {
            Button("Play") { player.start(first, from: shown) }
            Button("Play Next") { player.playNext(songs) }
            Button("Play Last") { player.playLast(songs) }
            Divider()
            if songs.count == 1 { Button(marks.pinned(first) ? "Unpin" : "Pin to top") { player.togglePin(first) } }
            Menu("Add to playlist") {
                ForEach(player.playlists.filter { $0.id != open }) { p in Button(p.name) { player.add(songs, to: p) } }
                Divider()
                Button("New playlist...") { naming = Naming(songs: songs) }
            }
            if let list {
                let fixed = songs.count == 1 && order.isEmpty && search.isEmpty
                Button("Move up") { move(first, -1, list, shown) }.disabled(!fixed)
                Button("Move down") { move(first, 1, list, shown) }.disabled(!fixed)
                Button("Remove from playlist") { remove(Set(songs.map(\.id))) }
            }
            if !order.isEmpty { Button("Back to normal order") { order = [] } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(songs.map(\.url)) }
        }
    }

    private func remove(_ ids: Set<Song.ID>) { if let list { player.update(list) { $0.songs.removeAll { ids.contains($0) } } } }

    // Swap with the neighbour on screen; the file may also hold songs that are missing right now.
    private func move(_ s: Song, _ by: Int, _ list: Playlist, _ shown: [Song]) {
        guard let i = shown.firstIndex(of: s), shown.indices.contains(i + by) else { return }
        let other = shown[i + by].id
        player.update(list) { p in if let a = p.songs.firstIndex(of: s.id), let b = p.songs.firstIndex(of: other) { p.songs.swapAt(a, b) } }
    }

    private var words: Bool { player.lyrics != nil && showLyrics }
    private var roomOn: Bool { player.canRoom && showRoom && !player.fancy }
    private var sidePanel: Bool { words || roomOn }

    private var panel: some View {
        VStack(spacing: 0) {
            if roomOn { RoomView(model: player.room, fancy: false).frame(height: words ? 260 : nil).frame(maxHeight: words ? 260 : .infinity) }
            if roomOn && words { Divider() }
            if words { SingAlong(size: 25).padding(.horizontal, 18) }
        }.background(CoverGlow())
    }
}

struct NameSheet: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    let renaming: Playlist?
    let save: (String) -> Void
    @State private var name = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(renaming == nil ? "New playlist" : "Rename playlist").font(.headline)
            TextField("Playlist name", text: $name).frame(width: 280).onSubmit(done)
            Text(problem ?? " ").foregroundColor(.accent).font(.callout)
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("Save", action: done).keyboardShortcut(.defaultAction) }
        }.padding(20).onAppear { name = renaming?.name ?? "" }
    }
    private func done() {
        let n = name.trimmingCharacters(in: .whitespaces)
        problem = player.problem(withName: n, renaming: renaming)
        if problem == nil { dismiss(); if n != renaming?.name { save(n) } }
    }
}

struct BottomBar: View {
    @EnvironmentObject var player: Player
    @Binding var showLyrics: Bool
    @Binding var showRoom: Bool
    var startFirst: () -> Void = {}
    @State private var queue = false

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let c = player.cover { Image(picture: c).resizable().aspectRatio(contentMode: .fill) } else { Image(systemName: "music.note").font(.system(size: 26)).foregroundColor(.secondary) }
            }.frame(width: 84, height: 84).background(Color.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(player.current?.title ?? "Nothing playing").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if let p = player.problem { Text(p).foregroundColor(.accent).lineLimit(1) } else {
                    Text(player.current.map { $0.album.isEmpty ? $0.artist : "\($0.artist)  ·  \($0.album)" } ?? "Double-click a song to start").foregroundColor(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if let s = player.current {
                        chip(s.lossless ? s.losslessText : s.unreadable ? "Lossless: unknown" : "Not lossless", s.lossless)
                        chip(s.atmos == nil ? "Dolby Atmos: unknown" : s.atmos! ? "Dolby Atmos" : "No Dolby Atmos", s.atmos == true)
                        Text(s.fullQualityText).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if player.canRoom && !player.fancy { pill("3D room", showRoom) { showRoom.toggle() } }
                    if player.canRoom || player.fancy { pill(player.fancy ? "Exit fancy" : "Fancy Atmos", player.fancy) { player.setFancy(!player.fancy) } }
                    if player.lyrics != nil { pill("Lyrics", showLyrics) { showLyrics.toggle() } }
                    pill("Up Next", queue) { queue.toggle() }.popover(isPresented: $queue, arrowEdge: .top) { UpNextList() }
                }.frame(height: 26)
                Ticking(clock: player.clock) { HStack {
                    Text(Song.time(player.position)).monospacedDigit().frame(width: 46, alignment: .leading)
                    Slider(value: Binding(get: { player.position }, set: { player.position = $0 }), in: 0...max(1, player.length)) { held in player.dragging = held; if !held { player.seek(player.position) } }
                        .disabled(player.current == nil || player.problem != nil).accessibilityLabel("Position in song")
                    Text(Song.time(player.length)).monospacedDigit().frame(width: 46, alignment: .trailing)
                } }.foregroundColor(.secondary).controlSize(.small)
            }
            VStack(spacing: 8) {
                HStack(spacing: 7) {
                    button("shuffle", player.shuffle ? "Shuffle: on" : "Shuffle: off", player.shuffle ? .accent : .secondary) { player.shuffle.toggle() }
                    button("backward.fill", "Previous") { player.previous() }
                    button(player.playing ? "pause.fill" : "play.fill", player.playing ? "Pause (Space)" : "Play (Space)", size: 20, room: 46) { if player.current == nil { startFirst() } else { player.toggle() } }
                    button("forward.fill", "Next") { player.step(1) }
                    button(player.repeats == .one ? "repeat.1" : "repeat", ["Repeat: off", "Repeat: all", "Repeat: this song"][player.repeats.rawValue], player.repeats == .off ? .secondary : .accent) {
                        player.repeats = Player.Repeat(rawValue: (player.repeats.rawValue + 1) % 3)!
                    }
                }.glassGroup(6)
                HStack {
                    Image(systemName: "speaker.wave.2.fill").foregroundColor(.secondary)
                    Slider(value: $player.volume).controlSize(.small).accessibilityLabel("Volume")
                    Menu {
                        Picker("Between songs", selection: $player.fade) { FadeChoices() }.pickerStyle(.inline)
                    } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Transition between songs").accessibilityLabel("Transition between songs")
                }
            }.frame(width: 220)
        }.padding(.horizontal, 14).padding(.vertical, 10).background { if player.fancy { Color.black.opacity(0.35) } else { BarGlow() } }
    }

    private func chip(_ text: String, _ good: Bool) -> some View {
        Text(text).font(.system(size: 12)).foregroundColor(good ? .accent : .secondary).padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(good ? Color.accent : Color.secondary.opacity(0.5))).fixedSize()
    }
    private func button(_ icon: String, _ name: String, _ color: Color = .primary, size: CGFloat = 14, room: CGFloat = 36, _ action: @escaping () -> Void) -> some View {
        GlassButton(icon: icon, name: name, size: size, room: room, color: color, action: action)
    }
    private func pill(_ text: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).font(.system(size: 12, weight: .medium)).foregroundColor(on ? .accent : .primary).padding(.horizontal, 11).frame(height: 24).contentShape(Capsule()) }.buttonStyle(.plain).glass().fixedSize()
    }
}

struct FadeChoices: View {
    var body: some View { Text("No crossfade").tag(0.0); Text("Crossfade, 3 seconds").tag(3.0); Text("Crossfade, 6 seconds").tag(6.0); Text("Crossfade, 10 seconds").tag(10.0) }
}

// A hint of the cover's colours behind the controls, for the glass to pick up
private struct BarGlow: View {
    @EnvironmentObject var player: Player
    var body: some View {
        let p = Palette.of(player.current?.id ?? "", player.cover)
        ZStack {
            Color(0x1E2126)
            if player.cover != nil { LinearGradient(colors: [Color(platform: p.main).opacity(0.5), Color(platform: p.deep).opacity(0.5), Color(platform: p.main).opacity(0.3)], startPoint: .leading, endPoint: .trailing) }
        }.animation(.easeInOut(duration: 0.6), value: player.cover)
    }
}

// What plays after this song. Drag to reorder, double-click to jump.
struct UpNextList: View {
    @EnvironmentObject var player: Player
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Up Next").font(.headline).padding(14)
            Divider()
            List {
                ForEach(player.upNext) { q in
                    HStack(spacing: 10) {
                        Thumb(song: q.song, size: 34)
                        VStack(alignment: .leading, spacing: 1) { Text(q.song.title); Text(q.song.artist).font(.caption).foregroundColor(.secondary) }.lineLimit(1)
                        Spacer(minLength: 4)
                        if q.kind != .list { Text(q.kind == .next ? "Next" : "Last").font(.caption).foregroundColor(.accent) }
                        Button { remove(q) } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain).foregroundColor(.secondary).help("Remove").accessibilityLabel("Remove \(q.song.title)")
                    }.contentShape(Rectangle()).onTapGesture(count: 2) { player.jump(to: q) }
                        .contextMenu { Button("Play now") { player.jump(to: q) }; Button("Remove") { remove(q) } }
                }.onMove { player.moveUpNext($0, $1) }
            }
            .scrollContentBackground(.hidden)
            .overlay { if player.upNext.isEmpty { Text("Nothing queued.\nRight-click a song and choose Play Next or Play Last.").multilineTextAlignment(.center).foregroundColor(.secondary).padding() } }
        }.frame(width: 340, height: 420)
    }
    private func remove(_ q: QueueItem) { if let i = player.upNext.firstIndex(where: { $0.id == q.id }) { player.removeUpNext(IndexSet(integer: i)) } }
}

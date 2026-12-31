import SwiftUI

struct Artist: Identifiable, Hashable {
    let name: String
    var songs: [Song] = []
    var id: String { name }
    static func == (a: Artist, b: Artist) -> Bool { a.name == b.name && a.songs.count == b.songs.count }
    func hash(into h: inout Hasher) { h.combine(name) }

    // Songs by two artists count for both, if they also appear on their own
    static func all(_ library: [String: Song]) -> [Artist] {
        let known = Set(library.values.map(\.artist))
        var out: [String: Artist] = [:]
        for s in library.values { for n in Stats.split(s.artist, known) { out[n, default: Artist(name: n)].songs.append(s) } }
        return out.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func named(_ name: String, _ library: [String: Song]) -> Artist {
        let known = Set(library.values.map(\.artist))
        return Artist(name: name, songs: library.values.filter { Stats.split($0.artist, known).contains(name) })
    }
    // The first artist of a song, for "Go to artist"
    static func first(_ s: Song, _ library: [String: Song]) -> String { Stats.split(s.artist, Set(library.values.map(\.artist))).first ?? s.artist }

    var albums: [(title: String, songs: [Song])] {
        Dictionary(grouping: songs.filter { !$0.album.isEmpty }, by: \.album).map { ($0.key, $0.value.sorted { ($0.trackNo, $0.id) < ($1.trackNo, $1.id) }) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

struct ArtistList: View {
    @EnvironmentObject var player: Player
    @State private var artists: [Artist] = []
    @State private var search = ""

    var body: some View {
        let shown = search.isEmpty ? artists : artists.filter { $0.name.localizedStandardContains(search) }
        List {
            ForEach(shown) { a in
                NavigationLink(value: a) {
                    HStack(spacing: 14) {
                        Face(artist: a, size: 52)
                        VStack(alignment: .leading, spacing: 2) { Text(a.name).font(.headline); Text(a.songs.count == 1 ? "1 song" : "\(a.songs.count) songs").font(.subheadline).foregroundColor(.secondary) }.lineLimit(1)
                    }
                }.listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain).background(Color(0x17191D)).scrollContentBackground(.hidden)
        .searchable(text: $search, prompt: "Search artists").navigationTitle("Artists")
        .navigationDestination(for: Artist.self) { ArtistPage(name: $0.name) }
        .navigationDestination(for: Smart.self) { SongList(list: nil, smart: $0) }
        .overlay { if shown.isEmpty { Text(search.isEmpty ? "Your artists show up here\nonce you've added music." : "No artists match your search.").multilineTextAlignment(.center).foregroundColor(.secondary) } }
        .onAppear { artists = Artist.all(player.library) }.onChange(of: player.library.count) { _ in artists = Artist.all(player.library) }
    }
}

// There are no photos of artists in music files, so the cover of a song stands in
private struct Face: View {
    let artist: Artist
    let size: Double
    var body: some View { if let s = artist.songs.min(by: { $0.id < $1.id }) { Thumb(song: s, size: size, corner: size / 2, large: size > 80) } }
}

struct ArtistPage: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var explicit = Explicit.shared
    let name: String
    @State private var artist: Artist?
    @State private var plays: [String: Int] = [:]
    @State private var heard = 0.0

    var body: some View {
        ScrollView {
            if let artist, !artist.songs.isEmpty {
                let albums = artist.albums, songs = albums.flatMap(\.songs) + artist.songs.filter { $0.album.isEmpty }.sorted { $0.title < $1.title }
                let top = Array(artist.songs.filter { plays[Playlist.short($0.id)] != nil }.sorted { (plays[Playlist.short($0.id)]!, $1.id) > (plays[Playlist.short($1.id)]!, $0.id) }.prefix(5))
                VStack(alignment: .leading, spacing: 22) {
                    VStack(spacing: 10) {
                        Face(artist: artist, size: 150).shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                        Text(artist.name).font(.largeTitle.weight(.bold)).multilineTextAlignment(.center)
                        Text((songs.count == 1 ? "1 song" : "\(songs.count) songs") + (heard >= 60 ? "  ·  \(Stats.time(heard)) listened" : "")).foregroundColor(.secondary)
                        HStack(spacing: 12) {
                            big("Play", "play.fill") { player.shuffle = false; player.start(songs[0], from: songs) }
                            big("Shuffle", "shuffle") { player.shuffle = true; player.start(songs.randomElement()!, from: songs) }
                        }.padding(.top, 4)
                    }.frame(maxWidth: .infinity)
                    if top.count > 1 { heading("Top songs"); rows(top, top) }
                    if !albums.isEmpty {
                        heading(albums.count == 1 ? "Album" : "Albums")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(albums, id: \.title) { a in
                                    NavigationLink(value: Smart.album(a.title, name)) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Thumb(song: a.songs[0], size: 144, corner: 12, large: true)
                                            Text(a.title).font(.subheadline.weight(.semibold)).foregroundColor(.primary); Text(a.songs.count == 1 ? "1 song" : "\(a.songs.count) songs").font(.caption).foregroundColor(.secondary)
                                        }.lineLimit(1).frame(width: 144, alignment: .leading)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.horizontal, 20)
                        }.padding(.horizontal, -20)
                    }
                    heading("All songs"); rows(songs, songs)
                }.padding(.horizontal, 20).padding(.vertical, 12)
            } else { Text("No songs by \(name) on this iPhone.").foregroundColor(.secondary).padding(.top, 80) }
        }
        .frame(maxWidth: .infinity).background(Color(0x17191D)).navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: read).onChange(of: player.library.count) { _ in read() }
    }

    private func read() {
        artist = Artist.named(name, player.library)
        let mine = Set(artist!.songs.map { Playlist.short($0.id) }), all = History.shared.all.filter { mine.contains($0.path) }
        plays = all.reduce(into: [:]) { if $1.counts { $0[$1.path, default: 0] += 1 } }
        heard = all.reduce(0) { $0 + $1.seconds }
    }
    private func heading(_ t: String) -> some View { Text(t).font(.title3.weight(.bold)).padding(.bottom, -10) }
    private func big(_ t: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(t, systemImage: icon).font(.headline).foregroundColor(.accent).frame(width: 130, height: 46).contentShape(Capsule()) }.buttonStyle(.plain).glass()
    }
    private func rows(_ songs: [Song], _ from: [Song]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(songs) { s in
                Button { player.start(s, from: from) } label: {
                    HStack(spacing: 12) {
                        Thumb(song: s, size: 44)
                        VStack(alignment: .leading, spacing: 1) { Text(s.title).foregroundColor(s == player.current ? .accent : .primary); HStack(spacing: 5) { if explicit.has(s) { EMark() }; Text(s.album.isEmpty ? s.artist : s.album).font(.subheadline).foregroundColor(.secondary) } }.lineLimit(1)
                        Spacer(minLength: 8)
                        if marks.liked(s) { Image(systemName: "heart.fill").font(.caption).foregroundColor(Color(0xFF5A5F)).accessibilityLabel("Liked") }
                        Text(s.timeText).font(.caption).foregroundColor(.secondary)
                    }.padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .contextMenu {
                        Button { player.playNext([s]) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                        Button { player.playLast([s]) } label: { Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") }
                        Button { marks.like(s, !marks.liked(s)) } label: { Label(marks.liked(s) ? "Unlike" : "Like", systemImage: marks.liked(s) ? "heart.slash" : "heart") }
                        Button { player.togglePin(s) } label: { Label(marks.pinned(s) ? "Unpin" : "Pin to top", systemImage: marks.pinned(s) ? "pin.slash" : "pin") }
                    }
            }
        }
    }
}

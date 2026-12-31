import SwiftUI

// Pinned songs and playlist icons. Kept in one small file next to the playlists, so it's part of a backup too.
@MainActor
final class Marks: ObservableObject {
    static let shared = Marks()
    struct Icon: Codable, Equatable { var symbol: String, color: Int }
    private struct Saved: Codable { var pins: [String] = []; var icons: [String: Icon] = [:]; var likes: [String]? }     // likes came later, so older files don't have them
    @Published private var saved = Saved() { didSet { try? JSONEncoder().encode(saved).write(to: file, options: .atomic) } }
    private let file = Playlist.folder.appendingPathComponent("pins-and-icons.json")

    init() { if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) { _saved = Published(initialValue: s) } }

    private func short(_ s: Song) -> String { Playlist.short(s.id) }
    static let most = 6
    func pinned(_ s: Song) -> Bool { saved.pins.contains(short(s)) }
    func pin(_ s: Song, _ on: Bool) { saved.pins.removeAll { $0 == short(s) }; if on { saved.pins.insert(short(s), at: 0) } }

    func liked(_ s: Song) -> Bool { saved.likes?.contains(short(s)) == true }
    func like(_ s: Song, _ on: Bool) { var l = saved.likes ?? []; l.removeAll { $0 == short(s) }; if on { l.insert(short(s), at: 0) }; saved.likes = l }
    // Newest first
    func likes(_ library: [String: Song]) -> [Song] {
        guard let l = saved.likes, !l.isEmpty else { return [] }
        let place = Dictionary(l.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return library.values.filter { place[short($0)] != nil }.sorted { place[short($0)]! < place[short($1)]! }
    }

    // Pinned songs first, the newest pin on top; everything else keeps its order.
    func sort(_ songs: [Song]) -> (pinned: [Song], rest: [Song]) {
        guard !saved.pins.isEmpty else { return ([], songs) }
        let place = Dictionary(saved.pins.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return (songs.filter { place[short($0)] != nil }.sorted { place[short($0)]! < place[short($1)]! }, songs.filter { place[short($0)] == nil })
    }

    func icon(_ p: Playlist) -> Icon? { saved.icons[p.name] }
    func set(_ icon: Icon?, for p: Playlist) { saved.icons[p.name] = icon }
    func renamed(_ old: String, _ new: String) { if let i = saved.icons.removeValue(forKey: old) { saved.icons[new] = i } }

    static let symbols = ["heart.fill", "star.fill", "flame.fill", "bolt.fill", "moon.stars.fill", "sun.max.fill", "cloud.rain.fill", "leaf.fill", "car.fill", "airplane", "figure.run", "dumbbell.fill",
                          "gamecontroller.fill", "book.fill", "cup.and.saucer.fill", "party.popper.fill", "guitars.fill", "pianokeys", "headphones", "mic.fill", "music.note", "waveform", "sparkles", "crown.fill"]
    static let colors = [0xE5484D, 0xF2784B, 0xEDB24C, 0x46A758, 0x2EB5A8, 0x3E8EF7, 0x7C66DC, 0xD6409F, 0x7D8596]
}

extension Player {
    func togglePin(_ s: Song) {
        let marks = Marks.shared
        if !marks.pinned(s) && marks.sort(Array(library.values)).pinned.count >= Marks.most { alert("You can pin up to \(Marks.most) songs.", "Unpin one first."); return }
        withAnimation { marks.pin(s, !marks.pinned(s)) }
    }
}

// The pinned songs as big covers. Tap to play, hold for the menu.
struct PinGrid<Choices: View>: View {
    @EnvironmentObject var player: Player
    let songs: [Song]
    let play: (Song) -> Void
    @ViewBuilder let choices: (Song) -> Choices
    #if os(macOS)
    private let least = 56.0, most = 112.0          // six fit in one row, even in a small window
    #else
    private let least = 98.0, most = 180.0
    #endif

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: least, maximum: most), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(songs) { s in
                #if os(macOS)
                Button { play(s) } label: { tile(s) }.contextMenu { choices(s) }.help(s.title)
                    .buttonStyle(.plain).accessibilityLabel("\(s.title), \(s.artist), pinned")
                #else
                Menu { choices(s) } label: { tile(s) } primaryAction: { play(s) }
                    .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("\(s.title), \(s.artist), pinned")
                #endif
            }
        }.padding(.vertical, 6)
    }

    private func tile(_ s: Song) -> some View {
        VStack(spacing: 6) {
            Color.clear.aspectRatio(1, contentMode: .fit).overlay { GeometryReader { g in Thumb(song: s, size: g.size.width, corner: 12, large: true) } }
            Text(s.title).font(.subheadline.weight(.semibold)).foregroundColor(s == player.current ? .accent : .primary).lineLimit(1)
        }.contentShape(Rectangle())
    }
}

// A playlist's picture: the chosen symbol, or a mosaic of its first covers.
struct PlaylistIcon: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var marks = Marks.shared
    let list: Playlist
    var size = 56.0

    var body: some View {
        let songs = list.songs.lazy.compactMap { player.library[$0] }
        Group {
            if let i = marks.icon(list) {
                ZStack {
                    LinearGradient(colors: [Color(i.color), Color(i.color).opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: i.symbol).font(.system(size: size * 0.42, weight: .semibold)).foregroundColor(.white)
                }
            } else {
                let four = Array(different(Array(songs.prefix(40))).prefix(4))
                if four.count == 4 {
                    let h = size / 2
                    VStack(spacing: 0) { ForEach(0..<2, id: \.self) { r in HStack(spacing: 0) { ForEach(0..<2, id: \.self) { c in Thumb(song: four[r * 2 + c], size: h, corner: 0) } } } }
                } else if let one = four.first { Thumb(song: one, size: size, corner: 0) } else {
                    ZStack { Color(0x2A2E36); Image(systemName: "music.note.list").font(.system(size: size * 0.36)).foregroundColor(.secondary) }
                }
            }
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.18)).accessibilityHidden(true)
    }

    // One song per album, so the mosaic isn't four times the same cover
    private func different(_ songs: [Song]) -> [Song] { var seen = Set<String>(); return songs.filter { seen.insert($0.album.isEmpty ? $0.id : $0.album).inserted } }
}

struct IconPicker: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var marks = Marks.shared
    let list: Playlist

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            choices
            Divider()
            HStack { Text(list.name).font(.headline).lineLimit(1); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(14)
        }.frame(width: 460, height: 560)
        #else
        NavigationStack { choices.navigationTitle(list.name).navigationBarTitleDisplayMode(.inline).toolbar { Button("Done") { dismiss() } } }.presentationDetents([.large])
        #endif
    }

    private var choices: some View {
        let now = marks.icon(list), color = now?.color ?? Marks.colors[5]
        return ScrollView {
                VStack(spacing: 24) {
                    PlaylistIcon(list: list, size: 130).padding(.top, 12)
                    HStack(spacing: 10) { ForEach(Marks.colors, id: \.self) { c in
                        Button { marks.set(.init(symbol: now?.symbol ?? "music.note", color: c), for: list) } label: { Circle().fill(Color(c)).frame(width: 28, height: 28).overlay { if now?.color == c { Circle().stroke(.white, lineWidth: 3) } }.frame(maxWidth: .infinity, minHeight: 44) }
                            .buttonStyle(.plain).accessibilityLabel("Color \((Marks.colors.firstIndex(of: c) ?? 0) + 1)")
                    } }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) { ForEach(Marks.symbols, id: \.self) { s in
                        Button { marks.set(.init(symbol: s, color: color), for: list) } label: {
                            Image(systemName: s).font(.system(size: 20, weight: .semibold)).foregroundColor(now?.symbol == s ? .white : .primary).frame(maxWidth: .infinity, minHeight: 48)
                                .background(now?.symbol == s ? Color(color) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).accessibilityLabel(s.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "))
                    } }
                    if now != nil { Button("Use the covers instead") { marks.set(nil, for: list) } }
                }.padding(20)
        }
    }
}

import SwiftUI

// Lists that make themselves.
enum Smart: Hashable {
    case liked, mostPlayed, atmos, album(String, String)     // an album's title and artist
    static let shown: [Smart] = [.liked, .mostPlayed, .atmos]
    static let most = 50

    var title: String {
        switch self { case .liked: return "Liked"; case .mostPlayed: return "Most Played"; case .atmos: return "Dolby Atmos"; case .album(let t, _): return t }
    }
    var symbol: String { switch self { case .liked: return "heart.fill"; case .mostPlayed: return "chart.line.uptrend.xyaxis"; case .atmos: return "hifispeaker.2.fill"; case .album: return "square.stack" } }
    var color: Int { switch self { case .liked: return 0xE5484D; case .mostPlayed: return 0x7C66DC; case .atmos: return 0x3E8EF7; case .album: return 0x7D8596 } }
    var empty: String {
        switch self {
        case .liked: return "Nothing here yet.\nTap the heart on a song you like."
        case .mostPlayed: return "Listen to a few songs first.\nThe ones you play most show up here."
        case .atmos: return "No Dolby Atmos songs on this iPhone."
        case .album: return "This album is empty."
        }
    }

    @MainActor func songs(_ p: Player, plays: [String: Int]) -> [Song] {
        switch self {
        case .liked: return Marks.shared.likes(p.library)
        case .mostPlayed: return Array(p.library.values.filter { plays[Playlist.short($0.id)] != nil }.sorted { let a = plays[Playlist.short($0.id)]!, b = plays[Playlist.short($1.id)]!; return a != b ? a > b : $0.id < $1.id }.prefix(Smart.most))
        case .atmos: return p.library.values.filter { $0.atmos == true }.sorted { ($0.artist.lowercased(), $0.album.lowercased(), $0.trackNo, $0.id) < ($1.artist.lowercased(), $1.album.lowercased(), $1.trackNo, $1.id) }
        case .album(let title, let artist):
            let known = Set(p.library.values.map(\.artist))
            return p.library.values.filter { $0.album == title && Stats.split($0.artist, known).contains(artist) }.sorted { ($0.trackNo, $0.id) < ($1.trackNo, $1.id) }
        }
    }
}

struct SmartIcon: View {
    let list: Smart
    var size = 56.0
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(list.color), Color(list.color).opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: list.symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundColor(.white)
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.18)).accessibilityHidden(true)
    }
}

extension History {
    // How often each song was really played
    var plays: [String: Int] { all.reduce(into: [:]) { if $1.counts { $0[$1.path, default: 0] += 1 } } }
}

struct HeartButton: View {
    @ObservedObject private var marks = Marks.shared
    let song: Song
    var body: some View {
        let on = marks.liked(song)
        Button { UIImpactFeedbackGenerator(style: on ? .light : .medium).impactOccurred(); withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { marks.like(song, !on) } } label: {
            Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 19, weight: .semibold)).foregroundColor(on ? Color(0xFF5A5F) : .primary).scaleEffect(on ? 1.12 : 1).frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).glass(Circle()).accessibilityLabel(on ? "Liked. Tap to unlike" : "Like")
    }
}

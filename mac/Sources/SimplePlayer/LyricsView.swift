import SwiftUI

struct LyricsView: View {
    @EnvironmentObject var player: Player
    var size = 15.0
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(player.lyrics ?? []) { l in
                        Text(l.text.isEmpty ? "♪" : l.text).font(.system(size: size, weight: size > 18 ? .semibold : .regular))
                            .foregroundColor(l.id == player.lyricIndex ? .accent : l.time == nil ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            .onTapGesture { if let t = l.time { player.seek(t) } }.id(l.id)
                    }
                }.padding(18)
            }
            .onAppear { if player.lyricIndex >= 0 { DispatchQueue.main.async { scroll.scrollTo(player.lyricIndex, anchor: .center) } } }      // opened halfway through a song
            .onChange(of: player.lyricIndex) { i in if i >= 0 { withAnimation(.easeOut(duration: 0.25)) { scroll.scrollTo(i, anchor: .center) } } }
            .onChange(of: player.current) { _ in scroll.scrollTo(0, anchor: .top) }
        }
    }
}

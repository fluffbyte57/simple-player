import SwiftUI

@main
struct SimplePlayerApp: App {
    @StateObject private var player = Player()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(player).preferredColorScheme(.dark).tint(.accent)
                .task {
                    await player.refresh()
                    #if DEBUG
                    PhoneTest.runIfAsked(player)
                    #endif
                }
                .onChange(of: phase) { p in if p == .active && !player.library.isEmpty { Task { await player.refresh() } } }      // songs may have been added from the PC
        }
    }
}

struct RootView: View {
    @EnvironmentObject var player: Player
    @State private var open = false

    var body: some View {
        TabView {
            tab(NavigationStack { SongList(list: nil) }).tabItem { Label("Songs", systemImage: "music.note") }
            tab(NavigationStack { Playlists() }).tabItem { Label("Playlists", systemImage: "music.note.list") }
        }
        .fullScreenCover(isPresented: $open) { NowPlaying() }
        .alert("Simple Player", isPresented: Binding(get: { player.notice != nil }, set: { if !$0 { player.notice = nil } })) { Button("OK") {} } message: { Text(player.notice ?? "") }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.openPlayer)) { _ in open = true }
        #endif
    }

    private func tab(_ v: some View) -> some View { v.safeAreaInset(edge: .bottom, spacing: 0) { if player.current != nil { MiniPlayer { open = true } } } }
}

struct Cover: View {
    @EnvironmentObject var player: Player
    var corner = 6.0
    var body: some View {
        ZStack {
            Color(0x2A2E36)
            Image(systemName: "music.note").font(.system(size: 30)).foregroundColor(.secondary)
            if let c = player.cover { Image(picture: c).resizable().aspectRatio(contentMode: .fill) }
        }.aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: corner)).accessibilityHidden(true)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    let open: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Cover().frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.current?.title ?? "").font(.subheadline.weight(.semibold)).foregroundColor(.primary)
                        Text(player.problem ?? player.current?.artist ?? "").font(.caption).foregroundColor(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Opens the player")
            Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44) }.accessibilityLabel(player.playing ? "Pause" : "Play")
            Button { player.step(1) } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 44, height: 44) }.accessibilityLabel("Next")
        }.foregroundColor(.primary).padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 6).background(Color(0x1E2126))
    }
}

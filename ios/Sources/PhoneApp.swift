import SwiftUI

@main
struct SimplePlayerApp: App {
    @StateObject private var player = Player.shared
    @Environment(\.scenePhase) private var phase
    init() { Night.shared.sign() }

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(player).preferredColorScheme(.dark).tint(.accent)
                .task {
                    await player.refresh()
                    Indexing.shared.watch(player)
                    #if DEBUG
                    PhoneTest.runIfAsked(player)
                    #endif
                }
                .onChange(of: phase) { p in if p == .active && !player.library.isEmpty { LockArt.prepare(player); player.tellMac(); Task { await player.refresh(); Indexing.shared.look(player) } } else if p == .background && !player.playing { History.shared.finish() } }      // songs may have been added from the PC
        }
    }
}

struct RootView: View {
    @EnvironmentObject var player: Player
    @State private var open = false
    @State private var tabNumber = 0
    @State private var news: News?
    @State private var opened: TimeCapsule.Item?
    private struct News: Identifiable { let id = UUID(), entries: [WhatsNew.Entry], first: Bool }
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $tabNumber) {
            tab(NavigationStack { SongList(list: nil) }).tabItem { Label("Songs", systemImage: "music.note") }.tag(0)
            tab(NavigationStack { ArtistList() }).tabItem { Label("Artists", systemImage: "music.mic") }.tag(3)
            tab(NavigationStack { Playlists() }).tabItem { Label("Playlists", systemImage: "music.note.list") }.tag(1)
            tab(NavigationStack { ReplayHome() }).tabItem { Label("Replay", systemImage: "chart.bar.fill") }.tag(2)
        }
        .overlay { if !open { Confetti() } }
        .fullScreenCover(isPresented: $open) { NowPlaying() }
        .sheet(item: $opened) { CapsuleCard(item: $0) }
        .sheet(item: $news) { WhatsNew(entries: $0.entries, first: $0.first).overlay { Confetti() } }
        .task {
            // Not over a party, and not in the self test
            guard !CommandLine.arguments.contains("--selftest") else { return }
            let old = UserDefaults.standard.string(forKey: "seen version"), new = old == nil && History.shared.listens.isEmpty, list = WhatsNew.since(old)
            WhatsNew.seen()
            try? await Task.sleep(nanoseconds: 700_000_000)
            while NewYear.shared.year != nil { try? await Task.sleep(nanoseconds: 500_000_000) }
            if !list.isEmpty { news = News(entries: list, first: new) } else if let c = TimeCapsule.shared.ready { TimeCapsule.shared.open(c); opened = c }
        }
        .task { if !CommandLine.arguments.contains("--selftest") { NewYear.shared.check(); for _ in 0..<300 where player.library.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }; Drop.shared.arm(player) } }
        .onChange(of: phase) { p in if p == .active, !CommandLine.arguments.contains("--selftest") { NewYear.shared.check() } }
        .onChange(of: player.current) { _ in
            LockArt.prepare(player)                          // only possible while the app is open, so the next few are made ahead
        }
        .alert("Simple Player", isPresented: Binding(get: { player.notice != nil && !open }, set: { if !$0 { player.notice = nil } })) { Button("OK") {} } message: { Text(player.notice ?? "") }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.openPlayer)) { _ in open = true }
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.closePlayer)) { _ in open = false }
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.show)) { n in if n.object as? String == "news" { news = News(entries: WhatsNew.since(nil), first: false) } else if n.object as? String == "no news" { news = nil } else if let c = n.object as? TimeCapsule.Item { opened = c } else if n.object as? String == "no capsule" { opened = nil } }
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.tab)) { n in tabNumber = n.object as? Int ?? 0 }
        #endif
    }

    private func tab(_ v: some View) -> some View { v.safeAreaInset(edge: .bottom, spacing: 0) { VStack(spacing: 0) { IndexingNote(); if player.current != nil { MiniPlayer { open = true } } } } }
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
                    Cover(corner: 15).frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.current?.title ?? "").font(.subheadline.weight(.semibold)).foregroundColor(.primary)
                        Text(player.problem ?? player.current?.artist ?? "").font(.caption).foregroundColor(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Opens the player")
            Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44) }.accessibilityLabel(player.playing ? "Pause" : "Play")
            Button { player.step(1) } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 44, height: 44) }.accessibilityLabel("Next")
        }.foregroundColor(.primary).padding(.leading, 9).padding(.trailing, 8).padding(.vertical, 7).glass(RoundedRectangle(cornerRadius: 24, style: .continuous)).padding(.horizontal, 12).padding(.bottom, 8)
    }
}

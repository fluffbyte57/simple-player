import SwiftUI

extension Player {
    func setFancy(_ on: Bool) {
        guard on != fancy else { return }
        fancy = on
        if let w = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }), w.styleMask.contains(.fullScreen) != on { w.toggleFullScreen(nil) }
    }
}

// Fancy Atmos: the room in full screen.
struct FancyView: View {
    @EnvironmentObject var player: Player
    @Binding var showLyrics: Bool
    @Binding var showRoom: Bool
    @State private var moved = Date()
    @State private var awake = true
    @State private var overBar = false
    @State private var activity: NSObjectProtocol?
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(nsColor: HeadModel.color(0x262A33)), Color(nsColor: HeadModel.color(0x0E0F12))], center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: 1100)
            RoomView(model: player.room, fancy: true)
            VStack {
                HStack(alignment: .top, spacing: 16) {
                    if let c = player.cover { Image(nsImage: c).resizable().aspectRatio(contentMode: .fill).frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: 6)) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.current?.title ?? "").font(.system(size: 24, weight: .semibold)).lineLimit(1)
                        Text(player.problem ?? player.current.map { $0.album.isEmpty ? $0.artist : "\($0.artist)  ·  \($0.album)" } ?? "").font(.system(size: 15)).foregroundColor(.secondary).lineLimit(1)
                    }.frame(height: 76)
                    Spacer()
                    Button("Exit (Esc)") { player.setFancy(false) }.buttonStyle(.plain).padding(8).opacity(awake ? 1 : 0)
                }.padding(28)
                Spacer()
                Text(line).font(.system(size: 28, weight: .semibold)).multilineTextAlignment(.center).shadow(color: .black, radius: 7).padding(.horizontal, 40).padding(.bottom, 160).allowsHitTesting(false)
            }
            VStack { Spacer(); BottomBar(showLyrics: $showLyrics, showRoom: $showRoom).onHover { overBar = $0 }.opacity(awake ? 1 : 0).allowsHitTesting(awake) }
        }
        .ignoresSafeArea()
        .onContinuousHover { _ in moved = Date(); if !awake { withAnimation(.easeOut(duration: 0.2)) { awake = true } } }
        .onReceive(clock) { _ in
            if awake && !overBar && !player.dragging && Date().timeIntervalSince(moved) > 2.5 { withAnimation(.easeIn(duration: 0.6)) { awake = false }; NSCursor.setHiddenUntilMouseMoves(true) }
        }
        .onAppear { activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Showing the 3D room") }
        .onDisappear { if let a = activity { ProcessInfo.processInfo.endActivity(a) } }
    }

    private var line: String {
        guard player.current?.atmos == true else { return "This song isn't in Dolby Atmos" }
        guard showLyrics, player.singing, let l = player.lyrics else { return "" }
        return l[player.lyricIndex].text
    }
}

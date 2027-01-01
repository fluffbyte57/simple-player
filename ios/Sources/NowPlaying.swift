import AVKit
import SwiftUI

struct NowPlaying: View {
    enum Page: String, CaseIterable { case cover = "Cover", lyrics = "Lyrics", room = "3D room" }
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("page") private var page = Page.cover
    @State private var fancy = false
    @State private var queue = false
    @AppStorage("cat") private var cat = true
    @ObservedObject private var bed = Bedtime.shared
    @ObservedObject private var karaoke = Karaoke.shared
    @ObservedObject private var explicit = Explicit.shared
    @ObservedObject private var clean = Clean.shared
    @State private var card: LyricSheet.Start?
    @State private var artist: Artist?
    @State private var place: Song?
    @State private var dropping: DropStart?
    private struct DropStart: Identifiable { let id = UUID(), song: Song, lyrics: [LyricLine]?, at: Double }
    @ObservedObject private var drop = Drop.shared

    // Only what this song has; the choice itself is remembered for songs that have it
    private var pages: [Page] { Page.allCases.filter { $0 == .cover || ($0 == .lyrics && player.lyrics != nil) || ($0 == .room && player.canRoom) } }
    private var now: Page { pages.contains(page) ? page : .cover }

    #if DEBUG
    static var drawn = 0
    #endif
    var body: some View {
        #if DEBUG
        let _ = NowPlaying.drawn += 1
        #endif
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 18))
            let words = now == .lyrics && !wide              // the words get most of the screen
            VStack(spacing: 10) {
                HStack {
                    GlassButton(icon: "chevron.down", name: "Close player", size: 18, room: 44) { dismiss() }
                    Spacer()
                    if pages.count > 1 { Picker("Show", selection: Binding(get: { now }, set: { page = $0 })) { ForEach(pages, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).frame(maxWidth: 260) }
                    Spacer()
                    RouteButton().frame(width: 44, height: 44).glass(Circle())
                }
                if words {
                    HStack(spacing: 14) {
                        Cover(corner: 9).frame(width: 60, height: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.current?.title ?? "").font(.headline)
                            HStack(spacing: 5) { if let s = player.current, explicit.has(s) { EMark() }; Text(player.problem ?? player.current?.artist ?? "").foregroundColor(player.problem == nil ? .secondary : .accent) }
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                        if let s = player.current { HeartButton(song: s) }
                        KaraokeButton()
                    }.padding(.top, 4)
                    KaraokeBar()
                }
                layout {
                    Group {
                        switch now {
                        case .cover: Record().frame(maxWidth: .infinity, maxHeight: .infinity)
                        case .lyrics: SingAlong(size: max(26, min(40, geo.size.width * (wide ? 0.034 : 0.079))), held: share)
                        case .room: RoomView(model: player.room, fancy: false).onAppear { player.roomShown = true }.onDisappear { if !fancy { player.roomShown = false } }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    controls(words, cat: cat && now == .cover && !wide).frame(maxWidth: wide ? geo.size.width * 0.46 : .infinity)
                }
            }.padding(.horizontal, 20).padding(.bottom, 14)
        }
        .foregroundColor(.primary)
        .overlay { Confetti() }
        .background(CoverGlow())
        .sheet(item: $artist) { a in NavigationStack { ArtistPage(name: a.name).navigationDestination(for: Smart.self) { SongList(list: nil, smart: $0) }.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { artist = nil } } } } }
        .sheet(item: $card) { LyricSheet($0) }
        .sheet(item: $dropping) { DropSheet($0.song, $0.lyrics, $0.at) }
        .sheet(item: $place) { s in NavigationStack { PlacesPage(song: s).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { place = nil } } } }.preferredColorScheme(.dark) }
        .sheet(isPresented: $queue) { UpNext(player: player) { queue = false }.ignoresSafeArea().presentationDetents([.medium, .large]) }
        // Messages show up here while the player is open; from the page below they would close it
        .alert("Simple Player", isPresented: Binding(get: { player.notice != nil }, set: { if !$0 { player.notice = nil } })) { Button("OK") {} } message: { Text(player.notice ?? "") }
        .fullScreenCover(isPresented: $fancy) { PhoneFancy(keepRoom: now == .room) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.show)) { n in if let p = n.object as? String { if p == "fancy" { fancy = true } else if p == "queue" { queue.toggle() } else if p == "card" { share(2) } else if p == "artist" { showArtist() } else if p == "no artist" { artist = nil } else if p == "no card" { card = nil } else if p == "drop", let s = player.current { dropping = DropStart(song: s, lyrics: player.lyrics, at: 7) } else if p == "no drop" { dropping = nil } else { page = Page(rawValue: p) ?? .cover } } }
        #endif
    }

    private func controls(_ words: Bool, cat withCat: Bool) -> some View {
        VStack(spacing: 14) {
            if !words { HStack(alignment: .top, spacing: 12) { VStack(alignment: .leading, spacing: 4) {
                Text(player.current?.title ?? "").font(.title2.weight(.semibold)).lineLimit(2)
                Text(player.problem ?? player.current.map { $0.album.isEmpty ? $0.artist : "\($0.artist)  ·  \($0.album)" } ?? "").foregroundColor(player.problem == nil ? .secondary : .accent).lineLimit(2)
                    .contentShape(Rectangle()).onTapGesture(perform: showArtist).accessibilityAddTraits(.isButton).accessibilityHint("Opens the artist")
                if let s = player.current {
                    HStack(spacing: 6) { if explicit.has(s) { EMark(size: 11) }; chip(s.lossless ? s.losslessText : s.unreadable ? "Lossless: unknown" : "Not lossless", s.lossless); if s.atmos == true { chip("Dolby Atmos", true) } }.padding(.top, 4)
                    Text(s.fullQualityText).font(.caption).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }.frame(maxWidth: .infinity, alignment: .leading); if let s = player.current { HeartButton(song: s) } } }
            VStack(spacing: 2) {
                if withCat { Cat().frame(height: 50).padding(.bottom, -13).zIndex(1) }
                Ticking(clock: player.clock) { Slider(value: Binding(get: { player.position }, set: { player.position = $0 }), in: 0...max(1, player.length)) { held in player.dragging = held; if !held { player.seek(player.position) } }.accessibilityLabel("Position in song") }
                HStack { Ticking(clock: player.clock) { Text(Song.time(player.position)) }; Spacer(); if words, let s = player.current { Text(s.atmos == true ? "Dolby Atmos" : s.losslessText); Spacer() }; Text(Song.time(player.length)) }.font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            HStack {
                GlassButton(icon: "shuffle", name: player.shuffle ? "Shuffle: on" : "Shuffle: off", size: 17, room: 46, color: player.shuffle ? .accent : .secondary) { player.shuffle.toggle() }
                Spacer(minLength: 4); GlassButton(icon: "backward.fill", name: "Previous", size: 22, room: 58) { player.previous() }
                Spacer(minLength: 4); GlassButton(icon: player.playing ? "pause.fill" : "play.fill", name: player.playing ? "Pause" : "Play", size: 32, room: 78) { player.toggle() }
                Spacer(minLength: 4); GlassButton(icon: "forward.fill", name: "Next", size: 22, room: 58) { player.step(1) }
                Spacer(minLength: 4); GlassButton(icon: player.repeats == .one ? "repeat.1" : "repeat", name: ["Repeat: off", "Repeat: all", "Repeat: this song"][player.repeats.rawValue], size: 17, room: 46, color: player.repeats == .off ? .secondary : .accent) { player.repeats = Player.Repeat(rawValue: (player.repeats.rawValue + 1) % 3)! }
            }.glassGroup()
            HStack {
                if player.canRoom { pill("Fancy Atmos", "sparkles", .accent) { fancy = true } }
                Spacer()
                Menu {
                    if Drop.tonight, let s = player.current { Button { dropping = DropStart(song: s, lyrics: player.lyrics, at: player.position) } label: { Label(drop.plan == nil ? "Drop at midnight" : "Drop at midnight: set", systemImage: "sparkles") } }
                    if player.lyrics != nil { Button { share(max(0, player.lyricIndex)) } label: { Label("Lyric card", systemImage: "quote.bubble") } }
                    if let s = player.current, player.lyrics?.first?.time != nil { TimingMenu(song: s) }
                    Menu {
                        Button(karaoke.on ? "Turn off" : "Turn on") { karaoke.toggle(player) }
                        Picker("Voice taken out by", selection: $karaoke.maker) { ForEach(Karaoke.Maker.allCases, id: \.self) { Text($0.rawValue) } }
                    } label: { Label("Karaoke", systemImage: "music.mic") }
                    Menu {
                        Picker("Crossfade", selection: $player.fade) { Text("Off").tag(0.0); Text("3 seconds").tag(3.0); Text("6 seconds").tag(6.0); Text("10 seconds").tag(10.0) }
                    } label: { Label(player.fade > 0 ? "Crossfade: \(Int(player.fade)) s" : "Crossfade", systemImage: "arrow.triangle.merge") }
                    BedtimeMenu()
                    Button { showArtist() } label: { Label("Go to artist", systemImage: "person.crop.circle") }
                    Button { place = player.current } label: { Label("Places", systemImage: "map") }
                    Toggle(isOn: $clean.on) { Label("Bleep swears", systemImage: "speaker.slash") }
                    Toggle(isOn: $cat) { Label("Cat", systemImage: "pawprint") }
                } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundColor(player.fade > 0 || bed.on || karaoke.on ? .accent : .primary).frame(width: 44, height: 44).contentShape(Circle()) }
                    .buttonStyle(.plain).glass(Circle()).accessibilityLabel("More")
                pill("Up Next", "list.bullet", .primary) { queue = true }
            }.glassGroup()
        }
    }

    private func showArtist() { if let s = player.current, !s.artist.isEmpty { artist = Artist(name: Artist.first(s, player.library)) } }
    private func share(_ line: Int) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if let s = player.current, let l = player.lyrics { card = .init(song: s, cover: player.cover, lyrics: l, line: line) }
    }
    private func chip(_ text: String, _ good: Bool) -> some View {
        Text(text).font(.caption).foregroundColor(good ? .accent : .secondary).padding(.horizontal, 7).padding(.vertical, 2).overlay(RoundedRectangle(cornerRadius: 4).stroke(good ? Color.accent : Color.secondary.opacity(0.5)))
    }
    private func pill(_ text: String, _ icon: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(text, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundColor(color).padding(.horizontal, 16).frame(height: 44).contentShape(Capsule()) }.buttonStyle(.plain).glass()
    }
}

// The AirPlay and headphones picker
struct RouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.tintColor = .label; v.activeTintColor = HeadModel.color(0xEDB24C); return v }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

// Fancy Atmos on a phone. Turn the phone sideways for the big view.
struct PhoneFancy: View {
    let keepRoom: Bool                              // the small room is still open underneath
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var buttons = true
    @State private var touched = Date()
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            let small = geo.size.height < 480
            ZStack {
                RadialGradient(colors: [Color(0x262A33), Color(0x0E0F12)], center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: max(geo.size.width, geo.size.height) * 0.7).ignoresSafeArea()
                RoomView(model: player.room, fancy: true).ignoresSafeArea()
                VStack {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.current?.title ?? "").font(small ? .headline : .title2.weight(.semibold))
                            Text(player.current?.artist ?? "").font(.subheadline).foregroundColor(.secondary)
                        }.lineLimit(1)
                        Spacer()
                        if buttons { GlassButton(icon: "xmark", name: "Close Fancy Atmos", size: 17, room: 44) { dismiss() } }
                    }
                    Spacer()
                    Ticking(clock: player.clock) { Text(line) }.font(.system(size: small ? 18 : 24, weight: .semibold)).multilineTextAlignment(.center).shadow(color: .black, radius: 6).padding(.bottom, small ? 26 : 90)
                    if buttons {
                        HStack(spacing: 40) {
                            Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title2).frame(width: 50, height: 50) }.accessibilityLabel("Previous")
                            Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.largeTitle).frame(width: 60, height: 50) }.accessibilityLabel(player.playing ? "Pause" : "Play")
                            Button { player.step(1) } label: { Image(systemName: "forward.fill").font(.title2).frame(width: 50, height: 50) }.accessibilityLabel("Next")
                        }.padding(.horizontal, 24).glass()
                    }
                }.padding(18)
            }
        }
        .foregroundColor(.primary)
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in touched = Date(); if !buttons { withAnimation { buttons = true } } })
        .onReceive(clock) { _ in if buttons && Date().timeIntervalSince(touched) > 3 { withAnimation(.easeIn(duration: 0.5)) { buttons = false } } }
        .statusBarHidden(!buttons).persistentSystemOverlays(buttons ? .automatic : .hidden)
        .onAppear { player.roomShown = true; UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { player.roomShown = keepRoom; UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var line: String {
        guard player.current?.atmos == true else { return "This song isn't in Dolby Atmos" }
        guard player.singing, let l = player.lyrics else { return "" }
        return l[player.lyricIndex].text
    }
}

// What plays after this song. Drag to reorder, swipe to remove, tap to jump.
// It's a screen of its own, so that when the player behind it is drawn again this one is left alone. SwiftUI would start
// the animation of the rows over each time, and then the red buttons of Edit never arrive.
struct UpNext: UIViewControllerRepresentable {
    let player: Player
    let close: () -> Void
    func makeUIViewController(context: Context) -> UIHostingController<AnyView> {
        let c = UIHostingController(rootView: AnyView(NavigationStack { QueueList(player: player, close: close) }.tint(.accent).preferredColorScheme(.dark)))
        c.view.backgroundColor = .clear
        return c
    }
    func updateUIViewController(_ c: UIHostingController<AnyView>, context: Context) {}
}

struct QueueList: View {
    let player: Player
    let close: () -> Void
    @State private var items: [QueueItem] = []
    @State private var known = false
    @State private var editing = EditMode.inactive

    var body: some View {
        #if DEBUG
        let _ = QueueList.drawn += 1
        #endif
        List {
            ForEach(items) { q in
                Button { player.jump(to: q) } label: {
                    HStack(spacing: 12) {
                        Thumb(song: q.song, size: 42)
                        VStack(alignment: .leading, spacing: 1) { Text(q.song.title).foregroundColor(.primary); Text(q.song.artist).font(.subheadline).foregroundColor(.secondary) }.lineLimit(1)
                        Spacer()
                        if q.kind != .list { Text(q.kind == .next ? "Next" : "Last").font(.caption).foregroundColor(.accent) }
                    }
                }.listRowBackground(Color.clear).disabled(editing.isEditing)
            }
            .onDelete { at in let gone = Set(at.map { items[$0].id }); items.remove(atOffsets: at); player.removeQueued(gone) }
            .onMove { from, to in items.move(fromOffsets: from, toOffset: to); player.reorderUpNext(items.map(\.id)) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .environment(\.editMode, $editing)
        .overlay { if known && items.isEmpty { Text("Nothing queued.\nHold a song and choose Play Next or Play Last.").multilineTextAlignment(.center).foregroundColor(.secondary) } }
        .navigationTitle("Up Next").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button { withAnimation { editing = editing.isEditing ? .inactive : .active } } label: { if editing.isEditing { Image(systemName: "checkmark") } else { Text("Edit") } }.accessibilityLabel(editing.isEditing ? "Finish editing" : "Edit") }
            ToolbarItem(placement: .topBarTrailing) { Button("Done", action: close) }
        }
        .onAppear { items = player.upNext; known = true }
        .task { for await now in player.queueChanged.values where now.map(\.id) != items.map(\.id) { withAnimation { items = now } } }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.show)) { n in if n.object as? String == "edit" { withAnimation { editing = editing.isEditing ? .inactive : .active } } }
        #endif
    }
    #if DEBUG
    static var drawn = 0
    #endif
}

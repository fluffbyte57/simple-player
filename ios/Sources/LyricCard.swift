import SwiftUI

// A few lines of a song as a picture to share.
struct LyricCard: View {
    enum Look: String, CaseIterable { case colors = "Colors", cover = "Cover", paper = "Paper", photo = "Photo" }
    static let size = CGSize(width: 390, height: 487.5)     // 4 to 5, which fits in most apps
    let lines: [String]
    let title: String, artist: String
    let cover: UIImage?
    let palette: Palette
    let look: Look
    let cat: Bool
    var photo: UIImage?                     // already blurred and graded

    @MainActor func picture() -> UIImage? {
        let r = ImageRenderer(content: self)
        r.scale = 1080 / LyricCard.size.width
        r.isOpaque = true
        return r.uiImage
    }

    private var ink: Color { look == .paper ? Color(0x24201D) : .white }
    // Big for a short line, smaller when there's more to fit
    private var letters: CGFloat {
        let n = lines.reduce(0) { $0 + max(14, $1.count) }
        return n <= 30 ? 44 : n <= 60 ? 36 : n <= 110 ? 30 : n <= 170 ? 25 : 21
    }

    var body: some View {
        ZStack {
            background
            if look == .photo { overPhoto } else { VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Group { if let cover { Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill) } else { ZStack { Color(0x2A2E36); Image(systemName: "music.note").foregroundColor(.white.opacity(0.6)) } } }
                        .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 18, weight: .bold)); Text(artist).font(.system(size: 15, weight: .medium)).opacity(0.75) }.lineLimit(1)
                }
                Spacer(minLength: 14)
                VStack(alignment: .leading, spacing: letters * 0.36) { ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(.system(size: letters, weight: .heavy)).fixedSize(horizontal: false, vertical: true) } }
                    .frame(maxWidth: .infinity, alignment: .leading).minimumScaleFactor(0.6)
                Spacer(minLength: 14)
                HStack(alignment: .bottom) {
                    Label("Simple Player", systemImage: "music.note").font(.system(size: 13, weight: .semibold)).opacity(0.65)
                    Spacer()
                    if cat { Canvas { c, _ in c.scaleBy(x: 1.25, y: 1.25); Cat.draw(c, .awake, 1, 0, asleep: false) }.frame(width: 80, height: 72).padding(.bottom, -4) }
                }.frame(height: 40, alignment: .bottom)
            }.padding(28) }
        }
        .foregroundColor(ink).frame(width: LyricCard.size.width, height: LyricCard.size.height).clipped().environment(\.colorScheme, .dark)
    }

    // The picture gets the space, the words sit at the bottom
    private var overPhoto: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 60)
            VStack(alignment: .leading, spacing: letters * 0.3) { ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(.system(size: letters * 0.94, weight: .heavy)).fixedSize(horizontal: false, vertical: true) } }
                .frame(maxWidth: .infinity, alignment: .leading).minimumScaleFactor(0.6).shadow(color: .black.opacity(0.35), radius: 9, y: 1)
            HStack(alignment: .center, spacing: 10) {
                if let cover { Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill).frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 7)) }
                VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 14, weight: .bold)); Text(artist).font(.system(size: 12, weight: .medium)).opacity(0.8) }.lineLimit(1)
                Spacer(minLength: 8)
                if cat { Canvas { c, _ in Cat.draw(c, .awake, 1, 0, asleep: false) }.frame(width: 64, height: 58).padding(.vertical, -10) } else { Label("Simple Player", systemImage: "music.note").font(.system(size: 11, weight: .semibold)).opacity(0.65) }
            }.padding(.top, 18)
        }.padding(26)
    }

    @ViewBuilder private var background: some View {
        switch look {
        case .colors:
            Color(uiColor: palette.deep)
            RadialGradient(colors: [Color(uiColor: palette.main), Color(uiColor: palette.main).opacity(0)], center: UnitPoint(x: 0.1, y: 0.05), startRadius: 0, endRadius: 430)
            RadialGradient(colors: [Color(uiColor: palette.light).opacity(0.55), Color(uiColor: palette.light).opacity(0)], center: UnitPoint(x: 1, y: 0.95), startRadius: 0, endRadius: 330)
            Color.black.opacity(0.16)
        case .cover:
            Color(uiColor: palette.deep)
            if let cover { Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill).frame(width: LyricCard.size.width, height: LyricCard.size.height).scaleEffect(1.25).blur(radius: 26, opaque: true) }
            Color.black.opacity(0.42)
        case .paper:
            Color(0xF4EDE2)
            RadialGradient(colors: [Color(uiColor: palette.light).opacity(0.3), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 360)
        case .photo:
            Color(uiColor: palette.deep)
            if let photo { Image(uiImage: photo).resizable().aspectRatio(contentMode: .fill).frame(width: LyricCard.size.width, height: LyricCard.size.height) }
            else { RadialGradient(colors: [Color(uiColor: palette.main).opacity(0.8), .clear], center: .top, startRadius: 0, endRadius: 420); Image(systemName: "camera").font(.system(size: 54, weight: .light)).opacity(0.6).offset(y: -70) }
            // Dark enough for white words on any picture
            LinearGradient(stops: [.init(color: .clear, location: 0.36), .init(color: Color(uiColor: palette.deep).opacity(0.42), location: 0.66), .init(color: Color(uiColor: palette.deep).opacity(0.86), location: 1)], startPoint: .top, endPoint: .bottom)
        }
    }
}

// Pick the lines and the look, then share.
struct LyricSheet: View {
    struct Start: Identifiable { let id = UUID(); let song: Song, cover: UIImage?, lyrics: [LyricLine], line: Int }      // kept as it was, also when the next song starts
    static let most = 5
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("card look") private var look = LyricCard.Look.colors
    @AppStorage("card cat") private var cat = true
    @AppStorage("photo blur") private var blur = 0.6
    @AppStorage("photo colors") private var match = 0.5
    @State private var photo: UIImage?
    @State private var ready: UIImage?
    private struct Work: Equatable { let photo: UIImage?, blur: Double, match: Double }
    @State private var first: Int
    @State private var last: Int
    @State private var sharing: ReplayStory.Shared?
    private let lines: [String]
    private let song: Song, cover: UIImage?

    // `line` is the id of the line that was held
    init(_ s: Start) {
        song = s.song; cover = s.cover
        let sung = s.lyrics.filter { !$0.text.isEmpty }
        lines = sung.map(\.text)
        let at = max(0, sung.lastIndex { $0.id <= s.line } ?? 0)
        _first = State(initialValue: at); _last = State(initialValue: at)
    }

    private var card: LyricCard { LyricCard(lines: lines.isEmpty ? [] : Array(lines[first...last]), title: song.title, artist: song.artist, cover: cover, palette: Palette.of(song.id, cover), look: look, cat: cat, photo: ready) }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                let k = min((g.size.width - 40) / LyricCard.size.width, g.size.height * (look == .photo && photo != nil ? 0.47 : 0.52) / LyricCard.size.height)
                VStack(spacing: 14) {
                    card.scaleEffect(k).frame(width: LyricCard.size.width * k, height: LyricCard.size.height * k).clipShape(RoundedRectangle(cornerRadius: 18)).shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                        .accessibilityElement(children: .ignore).accessibilityLabel("Preview of the picture")
                    HStack(spacing: 12) {
                        Picker("Look", selection: $look) { ForEach(LyricCard.Look.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                        GlassButton(icon: "pawprint.fill", name: cat ? "Cat: on" : "Cat: off", size: 16, room: 40, color: cat ? .accent : .secondary) { cat.toggle() }
                    }.padding(.horizontal, 20)
                    if look == .photo { PhotoTools(photo: $photo, blur: $blur, match: $match).padding(.horizontal, 20) }
                    ScrollViewReader { s in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(lines.indices, id: \.self) { i in
                                    let on = (first...last).contains(i)
                                    Button { pick(i) } label: {
                                        Text(lines[i]).font(.body.weight(on ? .bold : .regular)).foregroundColor(on ? .primary : .secondary).frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 12).padding(.vertical, 9).background(on ? Color.accent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }.padding(.horizontal, 12).padding(.bottom, 20)
                        }.onAppear { s.scrollTo(first, anchor: .center) }
                    }
                }.frame(maxWidth: .infinity)
            }
            .background(Color(0x17191D)).navigationTitle("Lyric card").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button { if let p = card.picture() { sharing = .init(pictures: [p]) } } label: { Label("Share", systemImage: "square.and.arrow.up") }.disabled(look == .photo && ready == nil) }
            }
            .sheet(item: $sharing) { ShareSheet(items: $0.pictures) }
            .task(id: Work(photo: photo, blur: blur, match: match)) {
                guard let photo else { return }
                let p = Palette.of(song.id, cover), b = blur, m = match
                let new = await Task.detached(priority: .userInitiated) { PhotoLook.make(photo, p, blur: b, match: m) }.value
                if !Task.isCancelled { ready = new }
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: PhoneTest.photo)) { n in look = .photo; photo = (n.object as? UIImage).map(PhotoLook.prepare) }
            #endif
        }.preferredColorScheme(.dark)
    }

    // Tapping next to the choice makes it longer, tapping an end makes it shorter, anything else starts over.
    private func pick(_ i: Int) {
        if i == first - 1 && last - i < LyricSheet.most { first = i } else if i == last + 1 && i - first < LyricSheet.most { last = i }
        else if i == first && first < last { first += 1 } else if i == last && first < last { last -= 1 } else { first = i; last = i }
    }
}

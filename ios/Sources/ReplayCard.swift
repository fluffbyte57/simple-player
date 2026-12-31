import SwiftUI

// One Replay slide. The same view is shown in the story and turned into a picture for sharing.
struct ReplayCard: View {
    let story: Story
    let slide: Story.Slide
    let art: [String: UIImage]
    var map: MapArt?
    let moving: Bool
    private let palette: Palette
    @State private var started = Date()
    private var s: Stats { story.stats }

    init(story: Story, slide: Story.Slide, art: [String: UIImage], map: MapArt? = nil, moving: Bool) {
        self.story = story; self.slide = slide; self.art = art; self.map = map; self.moving = moving
        palette = Palette.of(story.track(slide), art[story.track(slide)])
    }

    @MainActor static func picture(_ story: Story, _ slide: Story.Slide, _ art: [String: UIImage], _ map: MapArt? = nil) -> UIImage? {
        let r = ImageRenderer(content: ReplayCard(story: story, slide: slide, art: art, map: map, moving: false).frame(width: 390, height: 693.4).foregroundColor(.white).environment(\.colorScheme, .dark))
        r.scale = 1080 / 390
        r.isOpaque = true
        return r.uiImage
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 28).padding(.top, moving ? 104 : 52).padding(.bottom, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // Slow blobs of the cover's own colours
    @ViewBuilder private var background: some View {
        if moving { TimelineView(.animation(minimumInterval: 1 / 30)) { blobs($0.date.timeIntervalSince(started)) } } else { blobs(2) }
    }
    private func blobs(_ t: Double) -> some View {
        Canvas { c, size in
            let w = size.width, h = size.height
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(uiColor: palette.deep)))
            for (i, colour) in [palette.main, palette.light, palette.main].enumerated() {
                let k = Double(i), p = CGPoint(x: w * (0.5 + 0.48 * sin(t * 0.21 + k * 2.4)), y: h * (0.45 + 0.45 * cos(t * 0.17 + k * 1.9))), r = max(w, h) * (0.55 - k * 0.07)
                c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .radialGradient(Gradient(colors: [Color(uiColor: colour).opacity(i == 1 ? 0.5 : 0.8), Color(uiColor: colour).opacity(0)]), center: p, startRadius: 0, endRadius: r))
            }
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [.black.opacity(0.22), .black.opacity(0.12), .black.opacity(0.42)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        }
    }

    @ViewBuilder private var content: some View {
        switch slide {
        case .hello:
            Spacer()
            stack(s.songs.prefix(3).map(\.path)).frame(maxWidth: .infinity)
            Spacer()
            Text("Your year\nin music").font(.system(size: 54, weight: .heavy, design: .rounded)).lineSpacing(-4)
            Text("Simple Player Replay \(String(story.year))").font(.title3.weight(.medium)).opacity(0.85).padding(.top, 8)
        case .minutes:
            Spacer()
            title("You listened for")
            count(Int(s.seconds / 60)).padding(.top, 6)
            Text("minutes").font(.system(size: 34, weight: .bold, design: .rounded))
            Text("That's \(Int(s.seconds / 3600).formatted()) hours\(s.seconds >= 172_800 ? ", or \((s.seconds / 86400).formatted(.number.precision(.fractionLength(0...1)))) days without stopping" : "").").font(.title3).opacity(0.9).padding(.top, 14)
            Spacer()
            HStack { fact("\(s.plays.formatted())", "plays"); fact("\(s.songs.count.formatted())", s.songs.count == 1 ? "song" : "songs"); fact("\(s.artists.count.formatted())", s.artists.count == 1 ? "artist" : "artists") }
            mark
        case .song:
            title("Your top song")
            cover(s.songs.first?.path).padding(.top, 20)
            big(s.songs.first?.name ?? "").padding(.top, 22)
            Text(s.songs.first?.detail ?? "").font(.title3).opacity(0.85)
            Spacer(minLength: 12)
            HStack { fact("\((s.songs.first?.plays ?? 0).formatted())", "plays"); fact(Stats.time(s.songs.first?.seconds ?? 0), "listened") }
            mark
        case .songs: ranking("Your top songs", s.songs, round: false) { "\($0.plays.formatted()) plays" }
        case .artist:
            title("Your top artist")
            cover(s.artists.first?.path, round: true).padding(.top, 20)
            big(s.artists.first?.name ?? "").padding(.top, 22)
            if let l = s.loyal, l.name == s.artists.first?.name { Text("You came back on \(l.days) different days.").font(.title3).opacity(0.85) }
            Spacer(minLength: 12)
            HStack { fact("\((s.artists.first?.plays ?? 0).formatted())", "plays"); fact(Stats.time(s.artists.first?.seconds ?? 0), "listened") }
            mark
        case .artists: ranking("Your top artists", s.artists, round: true) { Stats.time($0.seconds) }
        case .album:
            title("Your top album")
            cover(s.albums.first?.path).padding(.top, 20)
            big(s.albums.first?.name ?? "").padding(.top, 22)
            Text(s.albums.first?.detail ?? "").font(.title3).opacity(0.85)
            Spacer(minLength: 12)
            HStack { fact("\((s.albums.first?.plays ?? 0).formatted())", "plays"); fact(Stats.time(s.albums.first?.seconds ?? 0), "listened") }
            mark
        case .genre:
            Spacer()
            title("Your sound was")
            big(s.genres.first?.name ?? "", 58).padding(.top, 4)
            Spacer()
            let most = max(1, s.genres.first?.seconds ?? 1)
            ForEach(s.genres.prefix(5)) { g in
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text(g.name).font(.headline); Spacer(); Text(Stats.time(g.seconds)).opacity(0.8) }
                    GeometryReader { b in Capsule().fill(.white.opacity(0.2)).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(8, b.size.width * g.seconds / most)) } }.frame(height: 8)
                }.padding(.vertical, 7)
            }
            mark
        case .atmos:
            Spacer()
            title("Music all around you")
            big(Stats.time(s.atmos), 54).padding(.top, 6)
            Text("in Dolby Atmos").font(.system(size: 28, weight: .bold, design: .rounded))
            if s.lossless > 60 { Text("And \(Stats.time(s.lossless)) in lossless.").font(.title3).opacity(0.9).padding(.top, 12) }
            Spacer()
            if let t = s.topAtmos {
                Text("Most played in Atmos").font(.subheadline.weight(.semibold)).opacity(0.8)
                row(nil, t, "\(t.plays.formatted()) plays", round: false).padding(.top, 8)
            }
            mark
        case .places:
            let towns = Set(story.spots.compactMap { Places.shared.name($0) }).count, first = story.spots.first
            title("Your music went places")
            big(towns > 1 ? "\(towns) towns" : story.spots.count == 1 ? "One place" : "\(story.spots.count) places").padding(.top, 6)
            MapPicture(map: map, spots: story.spots, moving: moving).padding(.top, 18)
            if let f = first {
                Text("Most of all\(Places.shared.name(f).map { " in \($0)" } ?? " in one spot"), for \(Stats.time(f.seconds)).").font(.title3.weight(.semibold)).padding(.top, 18)
                Text("The song of that place: \(f.top).").font(.title3).opacity(0.85).lineLimit(2)
            }
            Spacer(minLength: 0)
            mark
        case .months:
            title("Your year, month by month")
            if let m = s.months.indices.max(by: { s.months[$0] < s.months[$1] }) {
                big(Calendar.current.monthSymbols[m]).padding(.top, 14)
                Text("was your biggest month, with \(Stats.time(s.months[m])).").font(.title3).opacity(0.9)
            }
            Spacer(minLength: 20)
            BarRow(values: s.months.enumerated().map { (Calendar.current.veryShortMonthSymbols[$0.offset], $0.element) }, color: .white).frame(height: 220)
            Spacer(minLength: 20)
            if let h = s.hours.indices.max(by: { s.hours[$0] < s.hours[$1] }) { HStack { fact(hour(h), "your favorite time"); if let b = s.busiest { fact(b.day.formatted(.dateTime.month(.abbreviated).day()), "your biggest day") } } }
            mark
        case .streak:
            Spacer()
            title("Your longest streak")
            count(s.streak).padding(.top, 6)
            Text("days in a row").font(.system(size: 34, weight: .bold, design: .rounded))
            Text("You listened on \(s.days.count) days this year.").font(.title3).opacity(0.9).padding(.top, 14)
            Spacer()
            stack(s.songs.prefix(3).map(\.path)).frame(maxWidth: .infinity)
            Spacer()
            mark
        case .summary:
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) { Text("Replay").font(.system(size: 40, weight: .heavy, design: .rounded)); Text(String(story.year)).font(.system(size: 40, weight: .heavy, design: .rounded)).opacity(0.6) }
                Spacer()
                cover(s.songs.first?.path).frame(width: 104)
            }
            HStack { fact(Int(s.seconds / 60).formatted(), "minutes"); fact("\(s.streak)", "day streak") }.padding(.top, 20)
            HStack(alignment: .top, spacing: 18) { short("Top songs", s.songs); short("Top artists", s.artists) }.padding(.top, 22)
            if let a = s.albums.first { Text("Top album").font(.subheadline.weight(.semibold)).opacity(0.7).padding(.top, 20); Text(a.name).font(.headline).lineLimit(1) }
            Spacer(minLength: 8)
            if moving { Text("Use the share button to save all your cards.").font(.footnote).opacity(0.75) }
            mark
        }
    }

    private func title(_ t: String) -> some View { Text(t).font(.system(size: 24, weight: .bold, design: .rounded)).opacity(0.9) }
    private func big(_ t: String, _ size: CGFloat = 40) -> some View { Text(t).font(.system(size: size, weight: .heavy, design: .rounded)).lineLimit(2).minimumScaleFactor(0.5) }
    private var mark: some View { HStack { Spacer(); Label("Simple Player", systemImage: "play.fill").font(.caption.weight(.semibold)).opacity(0.65); Spacer() }.padding(.top, 18) }
    private func fact(_ n: String, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 0) { Text(n).font(.system(size: 28, weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5); Text(what).font(.subheadline).opacity(0.8) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func count(_ n: Int) -> some View {
        let font = Font.system(size: 92, weight: .black, design: .rounded)
        if moving {
            TimelineView(.animation) { t in
                let k = min(1, max(0, t.date.timeIntervalSince(started) / 1.8)), eased = 1 - pow(1 - k, 4)
                Text(Int(Double(n) * eased).formatted()).font(font).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
            }.accessibilityLabel(n.formatted())
        } else { Text(n.formatted()).font(font).lineLimit(1).minimumScaleFactor(0.4) }
    }
    private func hour(_ h: Int) -> String { (Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()).formatted(.dateTime.hour()) }

    private func cover(_ path: String?, round: Bool = false) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay {
            if let i = art[path ?? ""] { Image(uiImage: i).resizable().aspectRatio(contentMode: .fill) } else { ZStack { Color(uiColor: palette.main); Color.black.opacity(0.2); Image(systemName: "music.note").font(.system(size: 34)).opacity(0.7) } }
        }.clipShape(RoundedRectangle(cornerRadius: round ? 400 : 16)).shadow(color: .black.opacity(0.35), radius: 18, y: 8).frame(maxWidth: 330).frame(maxWidth: .infinity)
    }
    private func stack(_ paths: [String]) -> some View {
        ZStack { ForEach(Array(paths.enumerated().reversed()), id: \.offset) { i, p in cover(p).frame(width: 190).rotationEffect(.degrees([0, -11, 11][i])).offset(x: [0, -58, 58][i], y: i == 0 ? 0 : 10).scaleEffect(i == 0 ? 1 : 0.86) } }.frame(height: 220)
    }
    private func row(_ n: Int?, _ t: Top, _ value: String, round: Bool) -> some View {
        HStack(spacing: 13) {
            if let n { Text("\(n)").font(.system(size: 26, weight: .black, design: .rounded)).frame(width: 26) }
            cover(t.path, round: round).frame(width: 62, height: 62)
            VStack(alignment: .leading, spacing: 1) { Text(t.name).font(.headline).lineLimit(1); if !t.detail.isEmpty { Text(t.detail).font(.subheadline).opacity(0.75).lineLimit(1) }; Text(value).font(.subheadline).opacity(0.75) }
            Spacer(minLength: 0)
        }
    }
    @ViewBuilder private func ranking(_ name: String, _ tops: [Top], round: Bool, _ value: @escaping (Top) -> String) -> some View {
        title(name)
        VStack(spacing: 16) { ForEach(Array(tops.prefix(5).enumerated()), id: \.element.id) { i, t in row(i + 1, t, value(t), round: round) } }.padding(.top, 26)
        Spacer(minLength: 0)
        mark
    }
    private func short(_ name: String, _ tops: [Top]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.subheadline.weight(.semibold)).opacity(0.7)
            ForEach(Array(tops.prefix(5).enumerated()), id: \.element.id) { i, t in Text("\(i + 1)  \(t.name)").font(.subheadline.weight(.semibold)).lineLimit(1) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

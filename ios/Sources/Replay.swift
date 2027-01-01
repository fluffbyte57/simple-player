import AVFoundation
import SwiftUI

// The Replay tab: listening time now, and the way into the year's story.
struct ReplayHome: View {
    enum Span: String, CaseIterable { case week = "Week", month = "Month", year = "Year"
        var unit: Calendar.Component { self == .week ? .weekOfYear : self == .month ? .month : .year } }
    @EnvironmentObject var player: Player
    @ObservedObject private var history = History.shared
    @ObservedObject private var capsule = TimeCapsule.shared
    @State private var span = Span.week
    @State private var story: Story?
    @State private var made: [Listen]?               // for the self test
    @State private var boxed = false
    @State private var tick = Date()
    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()
    private var year: Int { Calendar.current.component(.year, from: tick) }

    var body: some View {
        let stats = Stats(history.all, Stats.range(span.unit, tick)), today = Stats(history.all, Stats.range(.day, tick)).seconds, whole = Stats(history.all, Stats.range(.year, tick))
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero(whole)
                Picker("Show", selection: $span) { ForEach(Span.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Stats.time(stats.seconds)).font(.system(size: 44, weight: .bold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
                    Text("\(stats.plays) \(stats.plays == 1 ? "play" : "plays")  ·  \(Stats.time(today)) today").foregroundColor(.secondary)
                }
                if stats.seconds > 0 {
                    bars(stats)
                    list("Top songs", stats.songs.prefix(5).map { ($0, "\($0.plays) \($0.plays == 1 ? "play" : "plays")") })
                    list("Top artists", stats.artists.prefix(5).map { ($0, Stats.time($0.seconds)) })
                } else { Text("Play some music and your listening time shows up here.").foregroundColor(.secondary) }
                NavigationLink { PlacesPage() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "map.fill").font(.system(size: 22, weight: .semibold)).foregroundColor(.white).frame(width: 52, height: 52).background(LinearGradient(colors: [Color(0x2EB5A8), Color(0x3E8EF7)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) { Text("Places").font(.headline); Text(Places.shared.on ? "Where you listen the most" : "Off. Tap to put your songs on a map").font(.subheadline).foregroundColor(.secondary) }.lineLimit(1)
                        Spacer(); Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundColor(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { CapsulePage() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "shippingbox.fill").font(.system(size: 22, weight: .semibold)).foregroundColor(.white).frame(width: 52, height: 52).background(LinearGradient(colors: [Color(0xCFA174), Color(0x9A6B42)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) { Text("Time capsule").font(.headline); Text(capsule.ready != nil ? "It's time. Open it!" : capsule.closed.map { "Opens \($0.opens.formatted(date: .long, time: .omitted))" } ?? "A song and a note for next year").font(.subheadline).foregroundColor(capsule.ready != nil ? .accent : .secondary) }.lineLimit(1)
                        Spacer(); Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundColor(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Text("Your listening history stays on this iPhone. To back it up, copy \"Listening history.jsonl\" from the Simple Player folder in Files.").font(.footnote).foregroundColor(.secondary)
            }.padding(20)
        }
        .background(Color(0x17191D)).navigationTitle("Replay")
        .onReceive(clock) { if !Steady.away { tick = $0 } }
        .fullScreenCover(item: $story) { ReplayStory(story: $0) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.story)) { n in story = n.object as? Story }
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.page)) { n in made = n.object as? [Listen]; boxed = n.object as? String == "capsule" }
        .navigationDestination(isPresented: $boxed) { CapsulePage() }
        .navigationDestination(isPresented: Binding(get: { made != nil }, set: { if !$0 { made = nil } })) { PlacesPage(listens: made ?? []) }
        #endif
    }

    private func hero(_ s: Stats) -> some View {
        let ready = s.songs.count >= 3 && s.seconds > 600
        return VStack(alignment: .leading, spacing: 10) {
            Text("Your \(String(year)) Replay").font(.title.weight(.bold))
            Text(ready ? "\(Stats.time(s.seconds)) of music so far. Top songs, artists and albums, with sound." : "It fills up as you listen. Ten minutes and three different songs are enough to start.").foregroundColor(.white.opacity(0.85))
            HStack(spacing: 12) {
                if ready { Button { open(false) } label: { Label("Play", systemImage: "play.fill").font(.headline).padding(.horizontal, 18).frame(height: 44).contentShape(Capsule()) }.buttonStyle(.plain).foregroundColor(.black).glass(tint: .white.opacity(0.85)) }
                Button { open(true) } label: { Text("Try it with a made-up year").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44).contentShape(Capsule()) }.buttonStyle(.plain).glass().disabled(player.library.isEmpty)
            }.padding(.top, 6)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(0x5B2A86), Color(0xC2436B), Color(0xF08A4B)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
        .foregroundColor(.white)
    }

    private func open(_ sample: Bool) {
        let listens = sample ? Sample.year(Array(player.library.values), year) : history.all
        story = Story(year: year, stats: Stats(listens, Stats.range(.year, tick)), sample: sample, spots: Spot.wide(listens, Stats.range(.year, tick)))
    }

    // One bar per day (week and month) or per month
    private func bars(_ s: Stats) -> some View {
        let cal = Calendar.current, range = Stats.range(span.unit, tick)
        let values: [(String, Double)] = span == .year ? s.months.enumerated().map { (String(cal.veryShortMonthSymbols[$0.offset]), $0.element) }
            : (0..<(cal.dateComponents([.day], from: range.start, to: range.end).day ?? 7)).map { d in
                let day = cal.date(byAdding: .day, value: d, to: range.start)!, n = cal.component(.day, from: day)
                return (span == .week ? cal.veryShortWeekdaySymbols[cal.component(.weekday, from: day) - 1] : (n == 1 || n % 5 == 0) ? "\(n)" : " ", s.days[day] ?? 0) }
        return BarRow(values: values, color: .accent).frame(height: 130)
    }

    private func list(_ title: String, _ rows: [(Top, String)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.semibold))
            ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, r in
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(.headline.monospacedDigit()).foregroundColor(.secondary).frame(width: 22)
                    Thumb(song: player.library[Playlist.music.path + "/" + r.0.path] ?? Song(url: Playlist.music.appendingPathComponent(r.0.path)))
                    VStack(alignment: .leading, spacing: 1) { Text(r.0.name); if !r.0.detail.isEmpty { Text(r.0.detail).font(.subheadline).foregroundColor(.secondary) } }.lineLimit(1)
                    Spacer()
                    Text(r.1).font(.subheadline).foregroundColor(.secondary)
                }
            }
        }
    }
}

struct BarRow: View {
    let values: [(String, Double)]
    let color: Color
    var body: some View {
        let most = max(1, values.map(\.1).max() ?? 1), best = values.map(\.1).firstIndex(of: most)
        GeometryReader { g in
            HStack(alignment: .bottom, spacing: values.count > 14 ? 2 : 6) {
                ForEach(values.indices, id: \.self) { i in
                    VStack(spacing: 5) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: values.count > 14 ? 2 : 4).fill(color.opacity(i == best ? 1 : 0.5)).frame(height: max(3, (g.size.height - 22) * values[i].1 / most))
                        Text(values[i].0).font(.caption2).opacity(0.7).fixedSize().frame(width: 8)
                    }.frame(maxWidth: .infinity).accessibilityElement().accessibilityLabel("\(values[i].0): \(Stats.time(values[i].1))")
                }
            }
        }
    }
}

struct Story: Identifiable {
    let id = UUID()
    let year: Int
    let stats: Stats
    let sample: Bool
    var spots: [Spot] = []              // wider than on the Places page, so a shared picture doesn't give away an address
    enum Slide: String, CaseIterable { case hello, minutes, song, songs, artist, artists, album, genre, atmos, places, months, streak, summary }

    var slides: [Slide] {
        Slide.allCases.filter {
            switch $0 {
            case .songs: return stats.songs.count > 1
            case .artists: return stats.artists.count > 1
            case .album: return !stats.albums.isEmpty
            case .genre: return stats.genres.count > 1
            case .atmos: return stats.atmos > 60
            case .streak: return stats.streak > 1
            case .places: return !spots.isEmpty
            default: return true
            }
        }
    }

    // The song that plays with a slide: always the top one of that category
    func track(_ s: Slide) -> String {
        switch s {
        case .hello: return stats.songs.dropFirst(2).first?.path ?? stats.songs.first?.path ?? ""
        case .minutes, .song: return stats.songs.first?.path ?? ""
        case .songs: return stats.songs.dropFirst().first?.path ?? ""
        case .artist, .artists: return stats.artists.first?.path ?? ""
        case .album: return stats.albums.first?.path ?? ""
        case .genre: return stats.genres.first?.path ?? ""
        case .atmos: return stats.topAtmos?.path ?? stats.songs.first?.path ?? ""
        case .places: return spots.first?.path ?? ""
        case .months, .streak: return stats.songs.dropFirst(3).first?.path ?? stats.songs.last?.path ?? ""
        case .summary: return stats.songs.first?.path ?? ""
        }
    }
    var wanted: [String] { Array(Set(slides.map(track) + stats.songs.prefix(5).map(\.path) + stats.artists.prefix(5).map(\.path) + stats.albums.prefix(1).map(\.path))) }
}

// Two players, so one song can fade into the next.
@MainActor
final class ReplayMusic: ObservableObject {
    private var one = AVPlayer(), two = AVPlayer(), path = "", timer: Timer?
    @Published var muted = false { didSet { one.isMuted = muted; two.isMuted = muted } }

    func play(_ new: String) {
        guard new != path else { one.play(); return }
        path = new
        swap(&one, &two)
        timer?.invalidate()
        let url = Playlist.music.appendingPathComponent(new)
        guard !new.isEmpty, FileManager.default.fileExists(atPath: url.path) else { two.pause(); return }
        let item = AVPlayerItem(url: url)
        item.allowedAudioSpatializationFormats = .multichannel
        one.volume = 0
        one.isMuted = muted
        one.replaceCurrentItem(with: item)
        Task {
            // Skip the intro: about a third of the way in is usually the good part
            let length = (try? await item.asset.load(.duration).seconds) ?? 0
            if length > 40 { await item.seek(to: CMTime(seconds: min(75, length * 0.3), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            guard self.path == new else { return }
            self.one.play()
            self.fade()
        }
    }
    private func fade() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                self.one.volume = min(1, self.one.volume + 0.045); self.two.volume = max(0, self.two.volume - 0.06)
                if self.one.volume >= 1 && self.two.volume <= 0 { self.two.pause(); t.invalidate() }
            }
        }
    }
    func hold(_ on: Bool) { if on { one.pause(); two.pause() } else { one.play() } }
    func stop() { timer?.invalidate(); one.pause(); two.pause(); path = "" }
    var playing: Bool { one.timeControlStatus != .paused }
}

struct ReplayStory: View {
    let story: Story
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @StateObject private var music = ReplayMusic()
    @State private var at = 0
    @State private var passed = 0.0
    @State private var held = false
    @State private var art: [String: UIImage]?
    @State private var map: MapArt?
    @State private var resume = false
    @State private var sharing: Shared?
    struct Shared: Identifiable { let id = UUID(); let pictures: [UIImage] }
    private let clock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private let length = 8.0

    var body: some View {
        let slides = story.slides, slide = slides[at]
        GeometryReader { g in
            ZStack {
                if let art {
                    ReplayCard(story: story, slide: slide, art: art, map: map, moving: true).id(slide).transition(.opacity)
                    HStack(spacing: 0) {
                        Color.clear.contentShape(Rectangle()).frame(width: g.size.width * 0.32).onTapGesture { go(-1) }.accessibilityLabel("Back").accessibilityAddTraits(.isButton)
                        Color.clear.contentShape(Rectangle()).onTapGesture { go(1) }.accessibilityLabel("Next").accessibilityAddTraits(.isButton)
                    }.onLongPressGesture(minimumDuration: 0.25, perform: {}, onPressingChanged: { hold($0) })
                    VStack(spacing: 10) {
                        HStack(spacing: 4) { ForEach(slides.indices, id: \.self) { i in
                            GeometryReader { b in Capsule().fill(.white.opacity(0.3)).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: b.size.width * (i < at ? 1 : i == at ? min(1, passed / length) : 0)) } }.frame(height: 3)
                        } }
                        HStack(spacing: 8) {
                            if story.sample { Text("Made-up numbers").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5).glass() }
                            Spacer()
                            icon("square.and.arrow.up", "Share") { share(slide == .summary ? slides.filter { $0 != .hello } : [slide]) }
                            icon(music.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", music.muted ? "Sound on" : "Sound off") { music.muted.toggle() }
                            icon("xmark", "Close") { dismiss() }
                        }
                        Spacer()
                    }.padding(.horizontal, 14).padding(.top, 8)
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }
        .background(Color.black.ignoresSafeArea()).foregroundColor(.white).statusBarHidden()
        .task {
            var found: [String: UIImage] = [:]
            for path in story.wanted { if let big = await Library.cover(Playlist.music.appendingPathComponent(path)) { found[path] = await big.byPreparingThumbnail(ofSize: CGSize(width: 900, height: 900)) ?? big } }
            if !story.spots.isEmpty { Places.shared.learn(story.spots); map = await MapArt.make(story.spots) }
            resume = player.playing
            player.halt()
            art = found
            music.play(story.track(slides[0]))
        }
        .onReceive(clock) { _ in
            guard art != nil, !held, sharing == nil else { return }
            passed += 0.05
            if passed >= length { if at < slides.count - 1 { go(1) } else { passed = length } }
        }
        .onDisappear { music.stop(); UIApplication.shared.isIdleTimerDisabled = false; if resume { player.av.play() } }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        #if DEBUG
        .onAppear { PhoneTest.stories += 1; PhoneTest.say("story opens") }.onDisappear { PhoneTest.stories -= 1; PhoneTest.say("story closes") }
        #endif
        .sheet(item: $sharing) { ShareSheet(items: $0.pictures) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: PhoneTest.slide)) { n in if let i = n.object as? Int { at = min(i, slides.count - 1); passed = 0; music.play(story.track(slides[at])) } }
        #endif
    }

    private func go(_ by: Int) {
        let slides = story.slides
        if at + by < 0 { passed = 0; return }
        guard at + by < slides.count else { return }
        withAnimation(.easeInOut(duration: 0.35)) { at += by }
        passed = 0
        music.play(story.track(slides[at]))
    }
    private func hold(_ on: Bool) { held = on; music.hold(on) }
    private func share(_ slides: [Story.Slide]) { sharing = Shared(pictures: slides.compactMap { ReplayCard.picture(story, $0, art ?? [:], map) }) }
    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View { GlassButton(icon: name, name: label, size: 16, room: 42, color: .white, action: action) }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

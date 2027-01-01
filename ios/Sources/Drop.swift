import AVFoundation
import SwiftUI

// A song that starts just in time for one moment in it to land on midnight, when the year begins.
@MainActor
final class Drop: ObservableObject {
    static let shared = Drop()
    struct Plan: Codable, Equatable { var path: String, title: String, moment: Double, midnight: Date }
    @Published private(set) var plan: Plan? { didSet { UserDefaults.standard.set(plan.flatMap { try? JSONEncoder().encode($0) }, forKey: "midnight drop") } }
    private var waiting: Task<Void, Never>?
    private(set) var missed = 9.0                            // how far off it was, for the self test

    init() { if let d = UserDefaults.standard.data(forKey: "midnight drop"), let p = try? JSONDecoder().decode(Plan.self, from: d), p.midnight > Date() { _plan = Published(initialValue: p) } }

    nonisolated static var tonight: Bool { let d = Calendar.current.dateComponents([.month, .day], from: Date()); return d.month == 12 && d.day == 31 }
    nonisolated static func midnight(_ now: Date = Date(), _ cal: Calendar = .current) -> Date { NewYear.due(now, done: 0, cal).next }
    // When the song has to start, and where in it. With less time left than the song needs, it starts further in.
    nonisolated static func start(_ moment: Double, _ midnight: Date, now: Date) -> (when: Date, at: Double) {
        let when = midnight.addingTimeInterval(-moment)
        return when > now ? (when, 0) : (now, moment - midnight.timeIntervalSince(now))
    }

    func set(_ s: Song, _ moment: Double, _ p: Player, midnight: Date = Drop.midnight()) { plan = Plan(path: Playlist.short(s.id), title: s.title, moment: moment, midnight: midnight); arm(p) }
    func forget() { waiting?.cancel(); plan = nil }

    func arm(_ p: Player) {
        waiting?.cancel()
        guard let x = plan else { return }
        guard x.midnight > Date() else { plan = nil; return }
        waiting = Task { [weak self] in
            // Be there a little early: the music before it fades out and the song gets ready
            let lead = 4.0
            while true {
                let left = Drop.start(x.moment, x.midnight, now: Date()).when.timeIntervalSinceNow - lead
                if left <= 0 { break }
                try? await Task.sleep(nanoseconds: UInt64(min(15, max(0.02, left)) * 1e9))
                if Task.isCancelled { return }
            }
            guard x.midnight > Date(), let song = p.library[Playlist.music.path + "/" + x.path] else { self?.plan = nil; return }
            if p.playing, x.midnight.timeIntervalSinceNow > 3 { for i in 1...10 { p.drowsy = 1 - Double(i) / 10; try? await Task.sleep(nanoseconds: 120_000_000) } }
            let off = await p.startSharp(song, then: p.upNext.map(\.song)) { Drop.start(x.moment, x.midnight, now: $0) }
            self?.missed = off; self?.plan = nil
        }
    }
}

struct DropSheet: View {
    let song: Song, lyrics: [LyricLine]
    @EnvironmentObject var player: Player
    @ObservedObject private var drop = Drop.shared
    @Environment(\.dismiss) private var dismiss
    @State private var moment: Double

    init(_ s: Song, _ l: [LyricLine]?, _ now: Double) {
        song = s; lyrics = (l ?? []).filter { $0.time != nil && !$0.text.isEmpty }
        let p = Drop.shared.plan; _moment = State(initialValue: p?.path == Playlist.short(s.id) ? p!.moment : now)
    }

    var body: some View {
        let long = max(1, player.current == song ? player.length : song.duration), begins = Drop.start(moment, Drop.midnight(), now: Date())
        NavigationStack {
            VStack(spacing: 16) {
                HStack(spacing: 14) {
                    Thumb(song: song, size: 62)
                    VStack(alignment: .leading, spacing: 2) { Text(song.title).font(.headline); Text(song.artist).foregroundColor(.secondary) }.lineLimit(1)
                    Spacer(minLength: 0)
                    Text(Song.time(moment)).font(.system(size: 34, weight: .heavy, design: .rounded)).monospacedDigit()
                }
                Slider(value: $moment, in: 0...long).accessibilityLabel("Moment that lands on midnight")
                HStack(spacing: 10) {
                    small("Back a bit", "minus") { moment = max(0, moment - 0.25) }
                    small("On a bit", "plus") { moment = min(long, moment + 0.25) }
                    Spacer()
                    if player.current == song {
                        small("Listen", "play.fill", "Listen") { player.seek(max(0, moment - 3)); player.av.play() }
                        small("Use this second", "scope", "Now") { let t = player.av.currentTime().seconds; if t.isFinite { moment = min(long, max(0, t)) } }
                    }
                }
                if lyrics.isEmpty { Spacer(minLength: 0) } else {
                    Text("Or tap the line that should hit at midnight").font(.subheadline).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(lyrics) { l in
                                let on = abs((l.time ?? -9) - moment) < 0.06
                                Button { moment = l.time ?? 0 } label: {
                                    HStack(alignment: .top, spacing: 12) { Text(Song.time(l.time ?? 0)).monospacedDigit().foregroundColor(.secondary); Text(l.text).fontWeight(on ? .bold : .regular).multilineTextAlignment(.leading); Spacer(minLength: 0) }
                                        .padding(.horizontal, 12).padding(.vertical, 9).background(on ? Color.accent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Text(begins.at > 0 ? "It starts right away, at \(Song.time(begins.at))." : "It starts at \(begins.when.formatted(date: .omitted, time: .standard)). Keep the app open.").font(.footnote).foregroundColor(.secondary)
                Button { drop.set(song, moment, player); UINotificationFeedbackGenerator().notificationOccurred(.success); dismiss() } label: { Text(drop.plan == nil ? "Set for midnight" : "Use this one").font(.headline).foregroundColor(.black).frame(maxWidth: .infinity).frame(height: 52).contentShape(Capsule()) }.buttonStyle(.plain).glass(tint: .accent)
                if let p = drop.plan { Button("Remove \(p.title)", role: .destructive) { drop.forget(); dismiss() }.font(.subheadline) }
            }
            .padding(20).background(Color(0x17191D)).navigationTitle("Drop at midnight").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.preferredColorScheme(.dark)
    }
    private func small(_ name: String, _ icon: String, _ text: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Group { if let text { Label(text, systemImage: icon) } else { Image(systemName: icon) } }.font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 42).contentShape(Capsule()) }.buttonStyle(.plain).glass().accessibilityLabel(name)
    }
}

// The last minute of the year
struct Countdown: View {
    let left: Int
    var body: some View {
        if left > 10 {
            VStack {
                HStack(spacing: 10) {
                    Canvas { c, _ in c.scaleBy(x: 0.62, y: 0.62); c.translateBy(x: 0, y: 8); Cat.draw(c, .awake, Date().timeIntervalSinceReferenceDate, 0, asleep: false, party: true) }.frame(width: 40, height: 42)
                    Text("0:\(left)").font(.system(size: 24, weight: .heavy, design: .rounded)).monospacedDigit()
                }.padding(.horizontal, 18).padding(.vertical, 7).glass().foregroundColor(.white)
                Spacer()
            }.padding(.top, 2).allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel("\(left) seconds until the new year")
        } else {
            ZStack {
                Color.black.opacity(0.55)
                VStack(spacing: 4) {
                    Text("\(left)").font(.system(size: 190, weight: .black, design: .rounded)).monospacedDigit().id(left).transition(.scale(scale: 1.6).combined(with: .opacity))
                    TimelineView(.animation(minimumInterval: 1 / 30)) { t in let s = t.date.timeIntervalSinceReferenceDate; Canvas { c, _ in c.scaleBy(x: 2, y: 2); c.translateBy(x: 0, y: 12); Cat.draw(c, left < 4 ? .shocked : .awake, s, abs(sin(s * .pi)), asleep: false, party: true) }.frame(width: 126, height: 140) }
                }.foregroundColor(.white).shadow(color: .black.opacity(0.5), radius: 12)
            }.ignoresSafeArea().allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel("\(left)")
        }
    }
}

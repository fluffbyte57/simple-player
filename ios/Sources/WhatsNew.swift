import SwiftUI

// A card after an update, with what's new since the version you had. And one evening a year, confetti.
struct WhatsNew: View {
    struct Entry: Identifiable { let version: String, icon: String, color: Int, title: String, text: String; var id: String { title } }
    // Newest first. Only things you'd notice.
    static let all: [Entry] = [
        .init(version: "1.9.12", icon: "cube.transparent.fill", color: 0xD6409F, title: "3D covers", text: "The picture moves as if there was space in it. Tilt your iPhone. There's an experiment for the lock screen in Settings, too."),
        .init(version: "1.9.11", icon: "leaf.fill", color: 0x46A758, title: "Light as a feather", text: "With the iPhone locked, the app only plays music. Lyrics are fine-tuned while it's open, or at night on the charger."),
        .init(version: "1.9.8", icon: "ear.fill", color: 0x3E8EF7, title: "Swears get scratched", text: "A record scratch instead of the beep. And lyrics are on time from the first line and stay put while you scroll."),
        .init(version: "1.9.7", icon: "sparkles", color: 0xE5484D, title: "Drop at midnight", text: "On December 31, pick a moment in a song under ... and it hits exactly when the new year begins."),
        .init(version: "1.9.7", icon: "shippingbox.fill", color: 0xB98A5E, title: "Time capsule", text: "A song and a note for yourself, in Replay. The cat guards it for a year."),
        .init(version: "1.9.5", icon: "music.mic", color: 0xEDB24C, title: "Lyrics follow the singer", text: "The app listens to each song once, so words light up and get bleeped when they're really sung."),
        .init(version: "1.9.4", icon: "speaker.slash.fill", color: 0xD6409F, title: "Hidden swears get the beep", text: "Lyrics that already say **** are bleeped now, too."),
        .init(version: "1.9.3", icon: "metronome.fill", color: 0x7C66DC, title: "Dolby Atmos lyrics on time", text: "Longer intro? The lyrics wait for it now. You can also move them yourself under ... > Lyric timing."),
        .init(version: "1.9.2", icon: "list.bullet", color: 0x46A758, title: "Up Next behaves", text: "Swipe, edit and reorder while the music plays."),
        .init(version: "1.9.1", icon: "waveform", color: 0xF2784B, title: "Ask Siri", text: "\"Play my top song in Simple Player\", or find a song by its lyrics."),
        .init(version: "1.9.1", icon: "map.fill", color: 0x2EB5A8, title: "Your music on a map", text: "Switch it on in Replay > Places, and your year ends with a map of where you listened."),
        .init(version: "1.9.1", icon: "camera.fill", color: 0x3E8EF7, title: "Photo lyric cards", text: "Hold a lyric line, pick Photo and use your own picture.")
    ]
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    private static func number(_ v: String) -> Int { v.split(separator: ".").prefix(3).reduce(0) { $0 * 1000 + (Int($1) ?? 0) } }

    // What to show now. Nothing when this version was open before.
    static func since(_ seen: String?, now: String = version) -> [Entry] { seen == now ? [] : Array(all.filter { number($0.version) > number(seen ?? "1.8.0") && number($0.version) <= number(now) }.prefix(6)) }
    static func seen() { UserDefaults.standard.set(version, forKey: "seen version") }

    let entries: [Entry]
    let first: Bool                                 // a new iPhone, so say hello instead
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 22) {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { t in
                        let s = t.date.timeIntervalSinceReferenceDate
                        Canvas { c, _ in c.scaleBy(x: 1.7, y: 1.7); Cat.draw(c, .awake, s, 0.25 + 0.25 * sin(s * 5), asleep: false, party: NewYear.today) }.frame(width: 104, height: 100)
                    }.padding(.top, 30).accessibilityHidden(true)
                    VStack(spacing: 6) {
                        Text(first ? "Welcome to Simple Player" : "What's new").font(.largeTitle.weight(.bold)).multilineTextAlignment(.center)
                        Text(first ? "Your music, nothing else. And a cat." : "Simple Player \(WhatsNew.version)").foregroundColor(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(entries) { e in
                            HStack(alignment: .top, spacing: 15) {
                                Image(systemName: e.icon).font(.system(size: 19, weight: .semibold)).foregroundColor(.white).frame(width: 44, height: 44).background(Color(e.color).gradient, in: RoundedRectangle(cornerRadius: 11))
                                VStack(alignment: .leading, spacing: 2) { Text(e.title).font(.headline); Text(e.text).font(.subheadline).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }.accessibilityElement(children: .combine)
                        }
                    }.frame(maxWidth: 430, alignment: .leading)
                }.padding(.horizontal, 26).padding(.bottom, 20)
            }
            Button { dismiss() } label: { Text("Let's go").font(.headline).foregroundColor(.black).frame(maxWidth: 430).frame(height: 52).contentShape(Capsule()) }.buttonStyle(.plain).glass(tint: .accent).padding(.horizontal, 26).padding(.vertical, 14)
        }
        .background(Color(0x17191D)).preferredColorScheme(.dark)
    }
}

// Happy New Year. At midnight if the app is open, otherwise the first time it's opened on January 1.
@MainActor
final class NewYear: ObservableObject {
    static let shared = NewYear()
    @Published private(set) var year: Int?           // the party is on
    @Published private(set) var left: Int?           // the last seconds of the year
    private var waiting: Task<Void, Never>?

    nonisolated static var today: Bool { let d = Calendar.current.dateComponents([.month, .day], from: Date()); return d.month == 1 && d.day == 1 }
    // Is there something to celebrate at this moment, and if not, when is the next time?
    nonisolated static func due(_ now: Date, done: Int, _ cal: Calendar = .current) -> (year: Int?, next: Date) {
        let c = cal.dateComponents([.year, .month, .day], from: now), y = c.year ?? 2027
        let next = cal.date(from: DateComponents(year: y + 1, month: 1, day: 1)) ?? now.addingTimeInterval(86400)
        return (c.month == 1 && c.day == 1 && done != y ? y : nil, next)
    }

    func check() {
        let d = UserDefaults.standard, (now, next) = NewYear.due(Date(), done: d.integer(forKey: "celebrated"))
        if let now { d.set(now, forKey: "celebrated"); party(now) }
        watch(next, (Calendar.current.dateComponents([.year], from: next).year ?? 2027))
    }

    // Counts down the last minute and then lets it rain. In the self test midnight can be any time.
    func watch(_ next: Date, _ y: Int, real: Bool = true) {
        waiting?.cancel(); left = nil
        guard next.timeIntervalSinceNow < 2 * 86400 else { return }
        waiting = Task { [weak self] in
            // In short steps, because a clock that sleeps with the iPhone would be late
            while true {
                let s = next.timeIntervalSinceNow
                if s <= 0 { break }
                let n = Int(s.rounded(.up)), here = UIApplication.shared.applicationState == .active
                if let self, self.left != (n <= 60 && here ? n : nil) { withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { self.left = n <= 60 && here ? n : nil }; if n <= 10, here { UIImpactFeedbackGenerator(style: n <= 3 ? .heavy : .medium).impactOccurred() } }
                try? await Task.sleep(nanoseconds: UInt64(min(20, max(0.01, s > 62 ? s - 61 : s - Double(n - 1) + 0.002)) * 1e9))
                if Task.isCancelled { return }
            }
            self?.left = nil
            if UIApplication.shared.applicationState == .active { if real { UserDefaults.standard.set(y, forKey: "celebrated") }; self?.party(y) }
        }
    }
    private var ending: Task<Void, Never>?
    func party(_ y: Int, seconds: Double = 12) {
        withAnimation(.easeOut(duration: 0.3)) { year = y }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        ending?.cancel(); ending = Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); if !Task.isCancelled { stop() } }
    }
    #if DEBUG
    func pretend(_ n: Int?) { waiting?.cancel(); left = n }
    #endif
    func stop() { withAnimation(.easeIn(duration: 0.6)) { year = nil } }
}

// Lies on top of whatever is open. Tap to put it away.
struct Confetti: View {
    @ObservedObject private var party = NewYear.shared
    var body: some View {
        if let y = party.year { Falling(year: y).transition(.opacity).onTapGesture { party.stop() } } else if let n = party.left { Countdown(left: n) }
    }

    private struct Falling: View {
        let year: Int
        @State private var began = Date()
        @State private var big = false
        @Environment(\.accessibilityReduceMotion) private var calm
        private struct Piece { let x, late, fall, sway, spin, size: Double, color: Color, round: Bool }
        private let pieces: [Piece] = (0..<130).map { i in
            Piece(x: .random(in: -0.05...1.05), late: .random(in: 0...2.6), fall: .random(in: 0.16...0.34), sway: .random(in: 8...34), spin: .random(in: 1.5...6), size: .random(in: 6...12), color: Color(Marks.colors[i % (Marks.colors.count - 1)]), round: i % 5 == 0)
        }
        var body: some View {
            ZStack {
                Color.black.opacity(0.45)
                TimelineView(.animation) { now in
                    let t = now.date.timeIntervalSince(began), s = now.date.timeIntervalSinceReferenceDate
                    ZStack {
                        if !calm { Canvas { c, size in
                            for (i, p) in pieces.enumerated() {
                                let once = 1.25 / p.fall                // it falls past the bottom, then starts again at the top
                                guard t > p.late else { continue }
                                let u = (t - p.late).truncatingRemainder(dividingBy: once)
                                let y = -20 + size.height * p.fall * u * (1 + u * 0.06), x = size.width * p.x + sin(u * 2.1 + Double(i)) * p.sway
                                guard y < size.height + 20 else { continue }
                                var d = c; d.translateBy(x: x, y: y); d.rotate(by: .radians(u * p.spin)); d.scaleBy(x: 1, y: 0.25 + 0.75 * abs(cos(u * p.spin * 1.3)))
                                let r = CGRect(x: -p.size / 2, y: -p.size * 0.35, width: p.size, height: p.size * 0.7)
                                d.fill(p.round ? Path(ellipseIn: r) : Path(r), with: .color(p.color))
                            }
                        } }
                        VStack(spacing: 10) {
                            Canvas { c, _ in c.scaleBy(x: 2.3, y: 2.3); c.translateBy(x: 0, y: 12); Cat.draw(c, .awake, s, calm ? 0 : abs(sin(s * 6)), asleep: false, party: true) }.frame(width: 144, height: 160)
                            Text("Happy New Year!").font(.system(size: 40, weight: .heavy, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
                            Text(String(year)).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundColor(.accent)
                        }.foregroundColor(.white).shadow(color: .black.opacity(0.5), radius: 10).padding(.horizontal, 24).scaleEffect(big ? 1 : 0.5)
                    }
                }
            }.ignoresSafeArea().contentShape(Rectangle())
                #if DEBUG
                .onAppear { PhoneTest.parties += 1 }.onDisappear { PhoneTest.parties -= 1 }
                #endif
                .onAppear { began = Date(); withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { big = true } }
                .accessibilityElement(children: .ignore).accessibilityLabel("Happy New Year \(String(year))").accessibilityAddTraits(.isButton)
        }
    }
}

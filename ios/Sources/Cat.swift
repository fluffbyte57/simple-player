import SwiftUI

// The cat. It listens along.
struct Cat: View {
    enum Mood { case awake, nap, sleepy, shocked }
    static let size = CGSize(width: 62, height: 58)
    @EnvironmentObject var player: Player
    @ObservedObject private var needle = Needle.shared
    @ObservedObject private var bed = Bedtime.shared
    @ObservedObject private var karaoke = Karaoke.shared
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var beats: [Float] = []
    @State private var says: String?
    @State private var jumped = Date.distantPast
    @State private var talk = 0

    @ObservedObject private var marks = Marks.shared
    @State private var heartWas = ""
    private var heart: String { player.current.map { (marks.liked($0) ? "y" : "n") + $0.id } ?? "" }     // changes with the song and with the heart
    private var mood: Mood { needle.scratching ? .shocked : !player.playing ? .nap : bed.on ? .sleepy : .awake }

    var body: some View {
        Ticking(clock: player.clock) { GeometryReader { g in
            let w = g.size.width, part = player.length > 0 ? min(1, max(0, player.position / player.length)) : 0
            let x = max(Cat.size.width / 2, min(w - Cat.size.width / 2, 14 + (w - 28) * part))
            TimelineView(.animation(minimumInterval: 1 / 30, paused: calm)) { now in
                let t = now.date.timeIntervalSinceReferenceDate, up = now.date.timeIntervalSince(jumped)
                Canvas { c, _ in Cat.draw(c, karaoke.bleeping(player.av.currentTime().seconds) && player.playing ? .shocked : mood, t, beat, asleep: bed.on, sings: karaoke.on, party: NewYear.today && !bed.on) }
                    .offset(y: up < 0.45 && !calm ? -22 * sin(up / 0.45 * .pi) : 0)
            }
            .frame(width: Cat.size.width, height: Cat.size.height).contentShape(Rectangle())
            .onTapGesture(perform: poke)
            .accessibilityElement().accessibilityLabel(mood == .nap ? "A cat, asleep" : "A cat, listening along").accessibilityAddTraits(.isButton)
            .position(x: x, y: g.size.height - Cat.size.height / 2)
            if let says {
                Text(says).font(.footnote.weight(.medium)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color(0xF6EFE6), in: RoundedRectangle(cornerRadius: 14)).foregroundColor(Color(0x2B2320)).frame(maxWidth: 230)
                    .position(x: max(115, min(w - 115, x)), y: -20).transition(.scale(scale: 0.7, anchor: .bottom).combined(with: .opacity)).allowsHitTesting(false)
            }
        } }
        .task(id: player.current?.id, priority: .utility) {
            beats = []
            guard let song = player.current else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)          // the song comes first
            guard !Task.isCancelled else { return }
            while Steady.away { try? await Task.sleep(nanoseconds: 10_000_000_000); if Task.isCancelled { return } }      // nobody sees it dance
            let b = await Pulse.of(song.url)
            if !Task.isCancelled { beats = b }
        }
        .onChange(of: heart) { new in
            defer { heartWas = new }
            if new.hasPrefix("y"), heartWas.dropFirst() == new.dropFirst() { withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { says = ["Good taste. I taught you that.", "Liked! I like it too.", "Purr.", "Finally. I've been waiting for you to do that."].randomElement()! }; jumped = Date(); talk += 1 }
        }
        .onAppear { heartWas = heart }
        .task(id: talk) {
            guard talk > 0 else { return }
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { says = nil } }
        }
    }

    // How hard the drum hits right now. Songs without one get a gentle nod.
    private var beat: Double {
        let t = player.av.currentTime().seconds
        guard player.playing, t.isFinite, !calm else { return 0 }
        let i = Int(t * Double(Pulse.rate))
        return beats.indices.contains(i) ? Double(beats[i]) : 0.25 + 0.25 * sin(t * 5)
    }

    private func poke() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        if mood != .nap { jumped = Date() }
        var line = remark()
        for _ in 0..<5 where line == says { line = remark() }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { says = line }
        talk += 1
    }

    private func remark() -> String {
        guard let s = player.current else { return "Meow." }
        if mood == .nap { return ["Five more minutes.", "Wake me when there's music.", "I'm not asleep. I'm buffering.", "Zzz... turn it up... zzz"].randomElement()! }
        if mood == .sleepy { return ["Shhh. We're winding down.", "Goodnight. I'll get the lights.", "I'm in bed. This is my bed."].randomElement()! }
        if karaoke.on { return ["Meow meow, meow meow meow. Did I get the lyrics right?", "The stage is mine.", "You sing. I'll do the high notes.", "Please hold your applause until the end."].randomElement()! }
        let path = Playlist.short(s.id), plays = History.shared.all.filter { $0.path == path && $0.counts }.count, hour = Calendar.current.component(.hour, from: Date())
        var lines = ["I do all the mixing here.", "Yes, the headphones are real.", "Tap the cover. Trust me.", "I'd like to speak to the bassist.", "My tail is slightly off beat. It's called jazz.", "\(s.artist)? We met at a party once."]
        lines.append(plays == 0 ? "Ooh, a new one. I like it already." : plays < 5 ? "I remember this one." : plays < 20 ? "That's play number \(plays). No judgement." : "\(plays) plays. We live in this song now.")
        if Clean.shared.on, Explicit.shared.has(s) { lines += ["Language!", "I'm just a cat, but even I know that word.", "Beep. You're welcome."] }
        if hour < 5 { lines += ["It's way past bedtime. One more song?", "Nothing good happens after midnight. Except this song."] }
        if s.atmos == true { lines += ["There's something behind you. I checked. It's a drum.", "Atmos. I can hear the ceiling."] } else if s.lossless { lines.append("Lossless. I can hear every whisker.") } else { lines.append("Not lossless, but I love you anyway.") }
        return lines.randomElement()!
    }

    // MARK: Drawing

    static func draw(_ c: GraphicsContext, _ mood: Mood, _ t: Double, _ beat: Double, asleep: Bool, sings: Bool = false, party: Bool = false) {
        let cream = Color(0xF6EFE6), shade = Color(0xE3D5C5), patch = Color(0xE9A876), pink = Color(0xF0A3A0), ink = Color(0x2B2320), orange = Color(0xF47B45), shine = Color(0xFFB48C)
        let nap = mood == .nap, breath = sin(t * 1.6), ground = 56.0
        func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path { Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)) }
        func line(_ points: (inout Path) -> Void) -> Path { var p = Path(); points(&p); return p }

        // Tail
        let swing = nap ? breath * 0.6 : sin(t * 2.3) * 5 + beat * 2
        c.stroke(line { p in p.move(to: CGPoint(x: 41, y: ground - 5)); p.addCurve(to: CGPoint(x: 57 + swing * 0.3, y: nap ? ground - 12 : ground - 25 - swing * 0.4), control1: CGPoint(x: 58, y: ground - 2), control2: CGPoint(x: 52 + swing, y: ground - 14)) },
                 with: .color(patch), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
        // Body
        let tall = nap ? 17 + breath * 0.7 : 23 - beat * 1.6
        c.fill(oval(30, ground - tall / 2, nap ? 38 : 31 + beat * 1.2, tall), with: .color(cream))
        if !nap {
            c.fill(oval(23, ground - 2.5 - beat * 4, 9, 6), with: .color(shade))            // this paw keeps time
            c.fill(oval(37, ground - 2.5, 9, 6), with: .color(shade))
        }
        // Head
        let y = nap ? ground - 14 + breath * 0.5 : ground - 31 + beat * 3.4, lean = nap || mood == .shocked ? 0 : sin(t * 1.15) * 3
        var h = c
        h.translateBy(x: 30, y: y); h.rotate(by: .degrees(lean))
        for s in [-1.0, 1.0] {
            h.fill(line { p in p.move(to: CGPoint(x: s * 15, y: -3)); p.addLine(to: CGPoint(x: s * 13.5, y: -19)); p.addLine(to: CGPoint(x: s * 3, y: -11)); p.closeSubpath() }, with: .color(s > 0 ? patch : cream))
            h.fill(line { p in p.move(to: CGPoint(x: s * 12.5, y: -7)); p.addLine(to: CGPoint(x: s * 12, y: -15)); p.addLine(to: CGPoint(x: s * 6.5, y: -11)); p.closeSubpath() }, with: .color(pink))
        }
        let face = oval(0, 0, 33, 26)
        h.fill(face, with: .color(cream))
        var p = h; p.clip(to: face); p.fill(oval(12, -8, 18, 17), with: .color(patch))
        // Eyes
        let blink = t.truncatingRemainder(dividingBy: 4.3) < 0.14
        for s in [-1.0, 1.0] {
            let x = s * 6.8
            if mood == .shocked { h.fill(oval(x, 0, 9, 9), with: .color(.white)); h.stroke(oval(x, 0, 9, 9), with: .color(ink), lineWidth: 1); h.fill(oval(x, 0, 2.6, 2.6), with: .color(ink)) }
            else if nap || blink { h.stroke(line { q in q.move(to: CGPoint(x: x - 3, y: 0)); q.addQuadCurve(to: CGPoint(x: x + 3, y: 0), control: CGPoint(x: x, y: 3)) }, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round)) }
            else if mood == .sleepy { h.fill(oval(x, 1.2, 4.6, 2.6), with: .color(ink)); h.stroke(line { q in q.move(to: CGPoint(x: x - 3.2, y: 0)); q.addLine(to: CGPoint(x: x + 3.2, y: 0)) }, with: .color(ink), lineWidth: 1.4) }
            else { h.fill(oval(x, 0, 4.8, 6), with: .color(ink)); h.fill(oval(x + 1, -1.4, 1.7, 1.9), with: .color(.white)) }
        }
        // Nose and mouth
        h.fill(oval(0, 4.4, 3, 2.1), with: .color(pink))
        if mood == .shocked { h.fill(oval(0, 8.6, 4, 4.6), with: .color(ink)) } else {
            h.stroke(line { q in q.move(to: CGPoint(x: -3.4, y: 6.6)); q.addQuadCurve(to: CGPoint(x: 0, y: 6.2), control: CGPoint(x: -1.6, y: 8.8)); q.addQuadCurve(to: CGPoint(x: 3.4, y: 6.6), control: CGPoint(x: 1.6, y: 8.8)) }, with: .color(ink), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        }
        // Headphones, in the right colour
        h.stroke(line { q in q.addArc(center: CGPoint(x: 0, y: 1), radius: 17.4, startAngle: .degrees(190), endAngle: .degrees(350), clockwise: false) }, with: .color(orange), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        for s in [-1.0, 1.0] {
            h.fill(Path(roundedRect: CGRect(x: s * 17.6 - 3.6, y: -5.5, width: 7.2, height: 14), cornerRadius: 3.4), with: .color(orange))
            h.fill(Path(roundedRect: CGRect(x: s * 18.6 - 1, y: -3, width: 2, height: 8), cornerRadius: 1), with: .color(shine))
        }
        if sings && !nap {
            h.stroke(line { q in q.move(to: CGPoint(x: -9, y: 22)); q.addLine(to: CGPoint(x: -5.5, y: 13)) }, with: .color(Color(0x4A4F5A)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            h.fill(oval(-4.6, 11, 6.4, 6.4), with: .color(Color(0xAEB4C0)))
            if mood == .awake { h.fill(oval(0, 8.2, 3.4, 1.6 + beat * 3.6), with: .color(ink)) }
        }
        // A nightcap when it's bedtime
        if asleep {
            h.fill(line { q in q.move(to: CGPoint(x: -12, y: -10)); q.addQuadCurve(to: CGPoint(x: 19, y: -20 + breath), control: CGPoint(x: -2, y: -29)); q.addQuadCurve(to: CGPoint(x: 11, y: -11), control: CGPoint(x: 12, y: -18)); q.closeSubpath() }, with: .color(Color(0x5B7BD5)))
            h.fill(Path(roundedRect: CGRect(x: -14, y: -13, width: 27, height: 5.2), cornerRadius: 2.6), with: .color(.white))
            h.fill(oval(20, -19 + breath, 6, 6), with: .color(.white))
        }
        // Once a year
        if party {
            let hat = line { q in q.move(to: CGPoint(x: -8.5, y: -11)); q.addLine(to: CGPoint(x: 1, y: -33)); q.addLine(to: CGPoint(x: 9, y: -11)); q.addQuadCurve(to: CGPoint(x: -8.5, y: -11), control: CGPoint(x: 0, y: -8)) }
            h.fill(hat, with: .color(Color(0x7C66DC)))
            var k = h; k.clip(to: hat)
            for (i, x) in [0xEDB24C, 0xFFFFFF, 0xE5484D].enumerated() { let y = -13.5 - Double(i) * 6.2; k.stroke(line { q in q.move(to: CGPoint(x: -12, y: y)); q.addLine(to: CGPoint(x: 12, y: y - 3.5)) }, with: .color(Color(x)), lineWidth: 2.2) }
            h.fill(oval(1, -33, 6, 6), with: .color(Color(0xEDB24C)))
        }
        if nap {
            for i in 0..<3 {
                let u = (t * 0.35 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                var z = c; z.opacity = sin(u * .pi)
                z.draw(Text("z").font(.system(size: 8 + u * 6, weight: .bold, design: .rounded)).foregroundColor(.white), at: CGPoint(x: 46 + u * 10, y: ground - 24 - u * 26))
            }
        }
    }
}

// Puts the music (and the cat) to bed.
@MainActor
final class Bedtime: ObservableObject {
    static let shared = Bedtime()
    @Published private(set) var until: Date?
    @Published private(set) var afterSong = false
    var on: Bool { until != nil || afterSong }
    private weak var player: Player?
    private var clock: Timer?

    // Nil minutes means: when this song is over
    func start(_ p: Player, minutes: Double?) {
        stop()
        player = p
        if let minutes { until = Date().addingTimeInterval(minutes * 60) } else { afterSong = true; p.holdEnd = true }
        check()
    }
    // Seldom while there's time, often when it gets quieter
    private func again(_ left: Double) {
        let s = afterSong ? (left > 12 ? 2 : 0.2) : left > 45 ? min(10, left - 42) : 0.2
        let c = Timer(timeInterval: s, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(c, forMode: .common); clock = c
    }
    func stop() { clock?.invalidate(); clock = nil; until = nil; afterSong = false; player?.drowsy = 1; player?.holdEnd = false }

    private func check() {
        guard let p = player else { return stop() }
        let t = p.av.currentTime().seconds, left = until?.timeIntervalSinceNow ?? (t.isFinite && p.length > 0 ? p.length - t : 60)
        if left <= (afterSong ? 0.35 : 0) { p.halt("The sleep timer ran out."); stop() } else { p.drowsy = min(1, left / (afterSong ? 8 : 40)); again(left) }      // quieter and quieter at the end
    }
}

struct BedtimeMenu: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var bed = Bedtime.shared
    var body: some View {
        Menu {
            ForEach([15.0, 30, 45, 60], id: \.self) { m in Button("\(Int(m)) minutes") { bed.start(player, minutes: m) } }
            Button("When this song ends") { bed.start(player, minutes: nil) }
            if bed.on { Button("Turn off", role: .destructive) { bed.stop() } }
        } label: { Label(bed.until.map { "Bedtime in \(max(1, Int(($0.timeIntervalSinceNow / 60).rounded(.up)))) min" } ?? (bed.afterSong ? "Bedtime after this song" : "Sleep timer"), systemImage: "moon.zzz") }
    }
}

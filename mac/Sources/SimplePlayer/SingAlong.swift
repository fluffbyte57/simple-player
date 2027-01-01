import SwiftUI

// Lyrics to sing along with: every word turns white while it's sung, and three dots fill up during a long break.
struct SingAlong: View {
    @EnvironmentObject var player: Player
    var size: CGFloat = 30
    var held: ((Int) -> Void)?                      // a line was pressed for a while
    var body: some View {
        Ticking(clock: player.clock) { list }
    }
    private var list: some View {
        let t = player.av.currentTime().seconds
        // Only redrawn when something in it changed, not with every tick of the player
        return SungList(lines: player.lyrics ?? [], time: t.isFinite ? t : 0, playing: player.playing, size: size, clock: { [av = player.av] in av.currentTime().seconds }, seek: { player.seek($0) }, held: held)
            .id(player.current?.id ?? "")
    }
}

// A line of the song, or a break in it.
private struct Part: Identifiable, Equatable {
    let id: Int, start: Double, end: Double, order: Double
    var line: LyricLine?

    static let pause = 5.0
    static func of(_ lines: [LyricLine]) -> [Part] {
        let sung = lines.filter { !$0.text.isEmpty }
        guard sung.first?.time != nil else { return lines.map { Part(id: $0.id * 2, start: 0, end: 0, order: Double($0.id), line: $0) } }
        var out: [Part] = []
        if let t = sung[0].time, t > pause { out.append(Part(id: -1, start: 0, end: t, order: -0.5)) }
        for (n, l) in sung.enumerated() {
            let start = l.time ?? 0, end = l.words.last?.end ?? start
            out.append(Part(id: l.id * 2, start: start, end: end, order: Double(n), line: l))
            if n + 1 < sung.count, let next = sung[n + 1].time, next - end > pause { out.append(Part(id: l.id * 2 + 1, start: end, end: next, order: Double(n) + 0.5)) }
        }
        return out
    }
}

private struct SungList: View {
    let parts: [Part]
    let timed: Bool
    let time: Double
    let playing: Bool
    let size: CGFloat
    let clock: () -> Double
    let seek: (Double) -> Void
    let held: ((Int) -> Void)?
    @State private var browsing = false             // scrolled by hand, so don't jump away
    @State private var moving = false               // the finger, or the swing after it
    @State private var touched = 0
    private static let patience = 7.0               // seconds of rest before it goes back to the line being sung

    init(lines: [LyricLine], time: Double, playing: Bool, size: CGFloat, clock: @escaping () -> Double, seek: @escaping (Double) -> Void, held: ((Int) -> Void)?) {
        parts = Part.of(lines); timed = lines.contains { $0.time != nil }
        self.time = time; self.playing = playing; self.size = size; self.clock = clock; self.seek = seek; self.held = held
    }

    // A line moves into place just before it starts
    private var now: Int? { timed ? parts.lastIndex { $0.start - 0.2 <= time } : nil }

    var body: some View {
        let now = self.now, here = now.map { parts[$0].order } ?? -1, start = now.map { parts[$0].start }
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: size * 0.8) {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { n, p in
                        let state = state(n, now, p.start == start)
                        PartView(part: p, state: state, away: timed && !browsing && state != .now ? min(4, abs(p.order - here)) : 0, size: size, moving: playing && state == .now, still: playing || state != .now ? 0 : time, clock: clock)
                            .equatable()
                            .onTapGesture { if timed { browsing = false; seek(p.start) } }
                            .onLongPressGesture(minimumDuration: 0.4) { if let l = p.line { held?(l.id) } }
                            .padding(.horizontal, SungList.room).id(p.id)      // every line is as wide as the view, so scrolling to one never goes sideways
                    }
                }.padding(.top, 14).padding(.bottom, timed ? 260 : 40)
            }
            .scrollIndicators(.never)
            .modifier(ByHand { on in moving = on; browsing = true; touched += 1 })
            .mask { VStack(spacing: 0) { fade(.bottom).frame(height: 24); Color.black; fade(.top).frame(height: 70) } }
            .padding(.horizontal, -SungList.room)       // after the mask, or the mask cuts the extra room off again
            .task(id: touched) {
                // It only starts counting when the lyrics stand still
                guard touched > 0, !moving else { return }
                try? await Task.sleep(nanoseconds: UInt64(SungList.patience * 1e9))
                guard !Task.isCancelled, !moving else { return }
                #if DEBUG && os(iOS)
                PhoneTest.say("scrolling: patience is over")
                #endif
                browsing = false
            }
            #if DEBUG && os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: PhoneTest.show)) { n in if let t = n.object as? String, t.hasPrefix("finger") { moving = t == "finger down"; browsing = true; touched += 1 } }
            #endif
            .onChange(of: browsing) { b in if !b { follow(scroll, self.now) } }
            .onAppear { let n = now; DispatchQueue.main.async { if let n, n > 0 { scroll.scrollTo(parts[n].id, anchor: spot) } } }      // opened halfway through a song
            .onChange(of: now) { n in if !browsing { follow(scroll, n) } }
        }
    }

    private func state(_ n: Int, _ now: Int?, _ together: Bool) -> Sung {      // a line and its translation can start together
        guard timed else { return .plain }
        guard let now else { return .next }
        return n == now || together ? .now : n < now ? .past : .next
    }
    static let room: CGFloat = 18                   // space at the sides for the glow and the blur, which would be cut off otherwise
    private let spot = UnitPoint(x: 0.5, y: 0.22)
    private func follow(_ scroll: ScrollViewProxy, _ n: Int?) {
        guard timed, let id = n.map({ parts[$0].id }) ?? parts.first?.id else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.88)) { scroll.scrollTo(id, anchor: spot) }
    }
    private func fade(_ from: UnitPoint) -> LinearGradient { LinearGradient(colors: [.black, .clear], startPoint: from, endPoint: from == .top ? .bottom : .top) }
}

private struct ByHand: ViewModifier {
    let action: (Bool) -> Void                      // true while it's moving, false when it has come to rest
    init(_ action: @escaping (Bool) -> Void) { self.action = action }
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollPhaseChange { old, new in
                switch new {
                case .interacting, .decelerating: action(true)
                case .idle: if old == .interacting || old == .decelerating { action(false) }      // a tap isn't scrolling
                default: break                      // it scrolls by itself
                }
            }
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in action(true) }.onEnded { _ in action(false) })
        }
    }
}

private enum Sung { case past, now, next, plain }

private struct PartView: View, Equatable {
    let part: Part
    let state: Sung
    let away: Double                                // how many lines from the one being sung
    let size: CGFloat
    let moving: Bool
    let still: Double                               // the time to show while paused
    let clock: () -> Double
    @Environment(\.accessibilityReduceMotion) private var calm

    nonisolated static func == (a: PartView, b: PartView) -> Bool { a.part == b.part && a.state == b.state && a.away == b.away && a.size == b.size && a.moving == b.moving && a.still == b.still }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !moving)) { tick in
            let t = moving ? clock() : still
            if let l = part.line { line(l, t) } else { dots(t, tick.date.timeIntervalSinceReferenceDate) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .opacity(1 - away * 0.13).blur(radius: away * 1.1)
        .animation(.easeOut(duration: 0.4), value: away)
    }

    // Lines written from right to left change colour as a whole
    private func words(_ l: LyricLine) -> [LyricLine.Word] {
        l.words.isEmpty || l.text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) } ? [.init(text: l.text, start: part.start, end: part.start + 0.3)] : l.words
    }

    private func line(_ l: LyricLine, _ t: Double) -> some View {
        Flow(space: size * 0.25, lines: size * 0.1) {
            ForEach(Array(words(l).enumerated()), id: \.offset) { _, w in
                let p = state == .past ? 1 : state == .now ? max(0, min(1, (t - w.start) / max(0.05, w.end - w.start))) : 0
                word(w, p).layoutValue(key: Glued.self, value: w.glued)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(l.text).accessibilityAddTraits(state == .plain ? .isStaticText : .isButton)
    }

    private func word(_ w: LyricLine.Word, _ p: Double) -> some View {
        let text = Text(w.text).font(.system(size: size, weight: .heavy)), lit = state == .now && p > 0
        let up = state == .now && !calm ? sin(p * .pi / 2) : 0, swell = state == .now && !calm ? sin(p * .pi) : 0, held = min(1, max(0, w.end - w.start - 0.7))
        let grow = swell * (0.01 + held * 0.018) * min(1, 6 / Double(max(1, w.text.count)))      // long words grow less, so it looks the same
        return text.foregroundColor(.white.opacity(state == .plain ? 0.9 : 0.42))
            .overlay {
                text.foregroundColor(.white)
                    .mask { sweep(p) }
                    .shadow(color: .white.opacity(0.4 * held * swell), radius: size * 0.2)
                    .opacity(lit ? 1 : 0)
            }
            .scaleEffect(1 + grow, anchor: .bottom)
            .offset(y: -up * size * 0.045)
            .animation(.easeOut(duration: 0.45), value: state)
    }

    @ViewBuilder private func sweep(_ p: Double) -> some View {
        if p >= 1 { Color.black } else {
            let full = max(0, p * 1.2 - 0.2), none = min(1, 0.12 + p * 1.1)        // the front runs a little ahead, or it looks late
            LinearGradient(stops: [Gradient.Stop(color: .black, location: full), Gradient.Stop(color: .clear, location: none)], startPoint: .leading, endPoint: .trailing)
        }
    }

    private func dots(_ t: Double, _ beat: Double) -> some View {
        let on = state == .now, p = on ? max(0, min(1, (t - part.start) / max(0.1, part.end - part.start - 0.5))) : 0
        let left = part.end - 0.2 - t                       // they swell and disappear right before the singing starts
        let leave = on && left < 0.6 ? (left > 0.35 ? 1 + (0.6 - left) : max(0.01, 1.25 * left / 0.35)) : 1
        let breathe = on && !calm ? 1 + 0.07 * sin(beat * 2.2) : 1
        return HStack(spacing: size * 0.24) {
            ForEach(0..<3, id: \.self) { i in
                let full = max(0, min(1, p * 3 - Double(i)))
                Circle().fill(Color.white.opacity(0.28 + 0.72 * full)).frame(width: size * 0.42, height: size * 0.42).scaleEffect(1 + 0.12 * full)
            }
        }
        .scaleEffect(breathe * leave, anchor: .center).frame(height: size, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel("Instrumental break")
    }
}

private struct Glued: LayoutValueKey { static let defaultValue = false }

// Words side by side, going on in the next line when they don't fit.
private struct Flow: Layout {
    let space: CGFloat, lines: CGFloat

    private func place(_ width: CGFloat, _ views: Subviews) -> ([CGRect], CGSize) {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in views {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0 && x + s.width > width + 0.5 { x = 0; y += row + lines; row = 0 }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: s))
            row = max(row, s.height); widest = max(widest, x + s.width); x += s.width + (v[Glued.self] ? 0 : space)
        }
        return (out, CGSize(width: min(widest, width), height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).1 }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, place(bounds.width, subviews).0) { v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size)) }
    }
}

import SwiftUI

// The cover. Tap it and it's a record that turns with the song; drag the record to scratch.
struct Record: View {
    static let turn = 200.0                         // degrees a second: 33 and a third rounds a minute
    @EnvironmentObject var player: Player
    @AppStorage("vinyl") private var vinyl = false
    @GestureState private var held = false
    @State private var at: Double?                  // the second under the finger
    @State private var last = 0.0
    @State private var wasPlaying = false
    @State private var way = 1.0
    private let tick = UIImpactFeedbackGenerator(style: .rigid)

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            ZStack {
                if vinyl { record(side).transition(.scale(scale: 0.5).combined(with: .opacity)) } else { Cover(corner: 12).transition(.scale(scale: 0.8).combined(with: .opacity)) }
            }
            .frame(width: side, height: side).contentShape(Rectangle())
            .onTapGesture { withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { vinyl.toggle() } }
            .gesture(scratch(side), including: vinyl ? .all : .subviews)
            .onChange(of: held) { h in if !h { letGo() } }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityLabel(vinyl ? "Record. Tap for the cover" : "Cover. Tap for a record")
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .onDisappear { letGo() }
    }

    private func record(_ side: Double) -> some View {
        TimelineView(.animation(minimumInterval: nil, paused: !player.playing || at != nil)) { _ in
            let t = at ?? player.av.currentTime().seconds, arm = player.length > 0 ? min(1, max(0, player.position / player.length)) : 0
            ZStack {
                Disc(side: side, cover: player.cover).equatable().rotationEffect(.degrees(((t.isFinite ? t : 0) * Record.turn).truncatingRemainder(dividingBy: 360)))
                // The light stays where it is while the record turns
                Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.16), .clear, .clear, .white.opacity(0.12), .clear, .clear], center: .center, angle: .degrees(-65))).allowsHitTesting(false)
                Arm(side: side).rotationEffect(.degrees(player.playing || at != nil ? -1 + arm * 14.5 : -9), anchor: UnitPoint(x: 0.94, y: 0.06))
                    .animation(.easeInOut(duration: 0.4), value: player.playing || at != nil).allowsHitTesting(false)
            }
        }
    }

    private func scratch(_ side: Double) -> some Gesture {
        DragGesture(minimumDistance: 3).updating($held) { _, h, _ in h = true }.onChanged { v in
            func angle(_ p: CGPoint) -> Double { atan2(p.y - side / 2, p.x - side / 2) * 180 / .pi }
            guard let song = player.current, player.problem == nil else { return }
            if at == nil {
                wasPlaying = player.playing
                player.av.pause(); player.dragging = true
                let t = player.av.currentTime().seconds
                at = t.isFinite ? t : 0; last = angle(v.startLocation)
                Needle.shared.touch(song.url, at: at!, volume: player.av.volume); tick.prepare()
            }
            var step = angle(v.location) - last
            if step > 180 { step -= 360 } else if step < -180 { step += 360 }
            last = angle(v.location)
            guard hypot(v.location.x - side / 2, v.location.y - side / 2) > side * 0.06 else { return }      // too close to the middle to tell
            if abs(step) > 1, step.sign != way.sign { way = step; tick.impactOccurred(intensity: 0.6) }
            at = max(0, min(max(0, player.length - 0.5), at! + step / Record.turn))
            player.position = at!
            Needle.shared.move(at!)
        }
    }

    private func letGo() {
        guard let t = at else { return }
        at = nil
        player.dragging = false
        Needle.shared.lift()
        player.seek(t)
        if wasPlaying { player.av.play() }
    }
}

private struct Disc: View, Equatable {
    let side: Double
    let cover: PlatformImage?
    nonisolated static func == (a: Disc, b: Disc) -> Bool { a.side == b.side && a.cover === b.cover }
    var body: some View {
        ZStack {
            Circle().fill(Color(0x101114))
            Canvas { c, s in
                for i in stride(from: 0.53, to: 0.985, by: 0.0135) {
                    let r = s.width / 2 * i, song = Int(i * 1000) % 5 == 0
                    c.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - r, y: s.height / 2 - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(song ? 0.13 : 0.055)), lineWidth: 0.8)
                }
            }
            Group { if let cover { Image(picture: cover).resizable().aspectRatio(contentMode: .fill) } else { Color.accent } }
                .frame(width: side * 0.5, height: side * 0.5).clipShape(Circle()).overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 2))
            Circle().fill(Color(0x17191D)).frame(width: side * 0.035, height: side * 0.035)
        }.frame(width: side, height: side).drawingGroup()
    }
}

private struct Arm: View {
    let side: Double
    var body: some View {
        Canvas { c, s in
            let w = s.width, base = CGPoint(x: w * 0.94, y: w * 0.06), bend = CGPoint(x: w * 0.97, y: w * 0.55), head = CGPoint(x: w * 0.9, y: w * 0.68)
            var arm = Path(); arm.move(to: base); arm.addLine(to: bend); arm.addLine(to: head)
            c.stroke(arm, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: w * 0.022, lineCap: .round, lineJoin: .round))
            c.stroke(arm, with: .color(Color(0xD9DCE2)), style: StrokeStyle(lineWidth: w * 0.013, lineCap: .round, lineJoin: .round))
            var shell = Path(); shell.move(to: head); shell.addLine(to: CGPoint(x: w * 0.875, y: w * 0.725))
            c.stroke(shell, with: .color(Color(0xF47B45)), style: StrokeStyle(lineWidth: w * 0.03, lineCap: .round))
            c.fill(Path(ellipseIn: CGRect(x: base.x - w * 0.045, y: base.y - w * 0.045, width: w * 0.09, height: w * 0.09)), with: .color(Color(0x3A3E47)))
            c.fill(Path(ellipseIn: CGRect(x: base.x - w * 0.02, y: base.y - w * 0.02, width: w * 0.04, height: w * 0.04)), with: .color(Color(0xD9DCE2)))
        }.frame(width: side, height: side)
    }
}

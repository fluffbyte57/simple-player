import SceneKit
import SwiftUI

// The state of the 3D room: eased levels and the viewpoint. The drawing below reads it every frame.
final class RoomModel {
    static let floor = -0.55, tall = 0.75, away = 5.0        // the floor is below ear level; rooms are lower than they are wide
    static let startYaw = -0.42, startPitch = 0.44           // seen from behind and above, so left is left
    static let coverZ = 1.15, coverHalf = 0.34, coverLow = 0.2, coverHigh = 0.2 + 0.34 * 2 / 0.75

    var now: () -> [SoundSpot]? = { nil }
    var spectrum: () -> [Double]? = { nil }
    var cover: PlatformImage?
    var yaw = startYaw, pitch = startPitch, sway = 0.0
    var spots: [SoundSpot] = [], shown: [Double] = [], bars: [Double] = [], caps: [Double] = []
    var thump = 0.0
    private var clock = 0.0, last: Date?

    private func ease(_ v: inout Double, _ target: Double, _ dt: Double, _ up: Double, _ down: Double) { v += (target - v) * (1 - exp(-dt / (target > v ? up : down))) }

    func advance(_ date: Date, fancy: Bool) {
        let dt = min(0.1, max(0, date.timeIntervalSince(last ?? date)))
        last = date
        let sounds = now()
        if let sounds { spots = sounds; if shown.count != sounds.count { shown = Array(repeating: 0, count: sounds.count) } }
        for i in shown.indices { ease(&shown[i], sounds?[i].level ?? 0, dt, 0.02, 0.18) }
        guard fancy else { sway = 0; return }
        clock += dt
        sway = sin(clock * 0.22) * 0.12                      // a slow drift, so it feels like a real space
        let heard = spectrum()
        if let heard, bars.count != heard.count { bars = Array(repeating: 0, count: heard.count); caps = bars }
        var low = 0.0
        for i in bars.indices {
            var v = 0.0                                      // blended with its neighbours, so it moves like a wave
            if let h = heard { let n = h.count - 1; v = h[i] * 0.4 + (h[max(0, i - 1)] + h[min(n, i + 1)]) * 0.2 + (h[max(0, i - 2)] + h[min(n, i + 2)]) * 0.1 }
            ease(&bars[i], v, dt, 0.02, 0.16)
            caps[i] = max(bars[i], caps[i] - dt * 0.35)
            if i < 9 { low = max(low, bars[i]) }
        }
        ease(&thump, low, dt, 0.01, 0.16)
    }
}

// One frame's viewpoint, and everything that's drawn flat.
struct RoomFrame {
    static let names = ["Music", "Voice", "Bass", "Drums", "Cymbals", "Ambience"]
    static let tones = [0x5FD39B, 0xFFD45E, 0xA98BFF, 0xFF6F6F, 0x5CC8F2, 0xB4BCCB].map(tone)
    static let around = tone(0xEDB24C), above = tone(0x74C0F0), muted = tone(0xA0A5AE), ink = Color(red: 0.08, green: 0.09, blue: 0.1).opacity(0.92)
    static func tone(_ c: Int) -> Color { Color(c) }
    static let icons: [Path] = IconShapes.all.map { shape in
        Path { p in for f in shape { for i in stride(from: 0, to: f.count, by: 2) { let q = CGPoint(x: f[i], y: f[i + 1]); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } }; p.closeSubpath() } }
    }

    let m: RoomModel, size: CGSize, fancy: Bool, scale: Double, middle: CGPoint, angle: Double
    let pitch: Double, thump: Double, spots: [SoundSpot], shown: [Double], bars: [Double], caps: [Double]     // copies, so drawing can happen on another thread
    let order: [(depth: Double, i: Int)]                     // farthest first

    init(_ m: RoomModel, _ size: CGSize, _ fancy: Bool) {
        self.m = m; self.size = size; self.fancy = fancy
        pitch = m.pitch; thump = m.thump; spots = m.spots; shown = m.shown; bars = m.bars; caps = m.caps
        let w = Double(size.width), h = Double(size.height)
        scale = max(1, fancy ? min(w / 3.1, h / 3.15) : min(w / 3.4, h / 2.85))
        middle = CGPoint(x: w / 2, y: fancy ? h * 0.425 : h / 2 - 4)
        angle = m.yaw + m.sway
        let a = angle, pitch = m.pitch, spots = m.spots, shown = m.shown
        order = shown.indices.filter { shown[$0] >= 0.03 && $0 < spots.count }.map { i in
            let s = spots[i]
            return (depth: ((s.x * sin(a) + s.z * cos(a)) * cos(pitch) - s.y * RoomModel.tall * sin(pitch)) + RoomModel.away, i: i)
        }.sorted { $0.depth > $1.depth }
    }

    // From room position to screen. Depth is how far away it is; smaller is nearer.
    func project(_ x: Double, _ y: Double, _ z: Double) -> (p: CGPoint, depth: Double, zoom: Double) {
        let y = y * RoomModel.tall, x1 = x * cos(angle) - z * sin(angle), z1 = x * sin(angle) + z * cos(angle)
        let y2 = y * cos(pitch) + z1 * sin(pitch), depth = z1 * cos(pitch) - y * sin(pitch) + RoomModel.away, zoom = RoomModel.away / depth * scale
        return (CGPoint(x: middle.x + x1 * zoom, y: middle.y - y2 * zoom), depth, zoom)
    }
    func at(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { project(x, y, z).p }
    var turn: SCNMatrix4 {
        let c = cos(angle), s = sin(angle), cp = cos(pitch), sp = sin(pitch)
        let n = [c, s * sp, -s * cp, 0, cp, sp, s, -c * sp, c * cp].map { SCNFloat($0) }
        return SCNMatrix4(m11: n[0], m12: n[1], m13: n[2], m14: 0, m21: n[3], m22: n[4], m23: n[5], m24: 0, m31: n[6], m32: n[7], m33: n[8], m34: 0, m41: 0, m42: 0, m43: 0, m44: 1)
    }
    // Turned round to your side of the room, the cover would block the view
    var stageOpacity: Double { max(0.12, min(1, (project(0, 0, RoomModel.coverZ).depth - RoomModel.away) * 2)) }

    func oval(_ p: CGPoint, _ rx: Double, _ ry: Double) -> Path { Path(ellipseIn: CGRect(x: p.x - rx, y: p.y - ry, width: rx * 2, height: ry * 2)) }
    static func halo(_ c: Int) -> Image {
        let n = 128, space = CGColorSpaceCreateDeviceRGB(), k = [c >> 16 & 255, c >> 8 & 255, c & 255].map { CGFloat($0) / 255 }
        let g = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let fade = CGGradient(colorSpace: space, colorComponents: k + [1] + k + [0], locations: [0, 1], count: 2)!, p = CGPoint(x: n / 2, y: n / 2)
        g.drawRadialGradient(fade, startCenter: p, startRadius: 0, endCenter: p, endRadius: CGFloat(n / 2), options: [])
        return Image(decorative: g.makeImage()!, scale: 1)
    }
    static let halos = [0x5FD39B, 0xFFD45E, 0xA98BFF, 0xFF6F6F, 0x5CC8F2, 0xB4BCCB].map(halo), haloAround = halo(0xEDB24C), haloAbove = halo(0x74C0F0), haloBeat = halo(0xF47B45)
    func glow(_ c: GraphicsContext, _ halo: Image, _ p: CGPoint, _ rx: Double, _ ry: Double, _ strength: Double) {
        var g = c
        g.opacity = c.opacity * min(1, strength)
        g.draw(halo, in: CGRect(x: p.x - rx, y: p.y - ry, width: rx * 2, height: ry * 2))
    }
    func icon(_ c: GraphicsContext, _ kind: Int, _ p: CGPoint, _ size: Double, flipped: Bool = false) {
        var g = c
        g.translateBy(x: p.x, y: p.y); g.scaleBy(x: size / 24, y: (flipped ? -1 : 1) * size / 24); g.translateBy(x: -12, y: -12)
        g.fill(RoomFrame.icons[kind], with: .color(RoomFrame.ink), style: FillStyle(eoFill: true))
    }
    func label(_ c: GraphicsContext, _ s: String, _ p: CGPoint, _ anchor: UnitPoint = .center) { c.draw(Text(s).font(.system(size: fancy ? 15 : 11.5)).foregroundColor(RoomFrame.muted), at: p, anchor: anchor) }
    func line(_ c: GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ color: Color) { c.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(color), lineWidth: 1) }

    func back(_ c: GraphicsContext) {
        let floor = RoomModel.floor, grid = RoomFrame.tone(0x2C3037), edge = RoomFrame.tone(0x545B68)
        if fancy { bigBars(c) }
        let ground = Path { $0.addLines([at(-1, floor, -1), at(1, floor, -1), at(1, floor, 1), at(-1, floor, 1)]); $0.closeSubpath() }
        c.fill(ground, with: .color(RoomFrame.tone(0x1E2126).opacity(fancy ? 0.75 : 1)))
        if fancy && thump > 0.02 {
            var g = c
            g.clip(to: ground)                               // the floor lights up with the bass
            glow(g, RoomFrame.haloBeat, at(0, floor, 0), scale * (0.7 + thump * 0.6), scale * (0.35 + thump * 0.3), 0.47 * thump * thump)
        }
        for i in [-0.5, 0, 0.5] { line(c, at(i, floor, -1), at(i, floor, 1), grid); line(c, at(-1, floor, i), at(1, floor, i), grid) }
        for y in [floor, 1] { let q = [at(-1, y, -1), at(1, y, -1), at(1, y, 1), at(-1, y, 1)]; for i in 0..<4 { line(c, q[i], q[(i + 1) % 4], edge) } }
        for x in [-1.0, 1] { for z in [-1.0, 1] { line(c, at(x, floor, z), at(x, 1, z), edge) } }
        label(c, "Front", fancy ? at(0, RoomModel.coverHigh + 0.13, RoomModel.coverZ) : at(0, 1.2, 1)); label(c, "Behind", at(0, floor, -1.2))
        label(c, "Left", at(-1.2, floor, 0)); label(c, "Right", at(1.2, floor, 0))
        if fancy { for o in order { reflection(c, spots[o.i], shown[o.i]) }; stageBars(c) }
    }
    func far(_ c: GraphicsContext) { for o in order where o.depth >= RoomModel.away { spot(c, spots[o.i], shown[o.i]) } }
    func front(_ c: GraphicsContext) { for o in order where o.depth < RoomModel.away { spot(c, spots[o.i], shown[o.i]) }; legend(c) }

    func spot(_ context: GraphicsContext, _ s: SoundSpot, _ level: Double) {
        let q = project(s.x, s.y, s.z), foot = at(s.x, RoomModel.floor, s.z), up = s.y > 0.2, r = (0.035 + (fancy ? 0.06 : 0.085) * level) * q.zoom
        var c = context
        c.opacity = min(1, level * 2.5)
        line(c, q.p, foot, RoomFrame.muted.opacity(0.43))    // shows how high it is
        if fancy {
            let k = max(0, min(RoomFrame.icons.count - 1, s.kind))
            glow(c, RoomFrame.halos[k], q.p, r * 2.7, r * 2.7, 0.55)
            c.fill(oval(q.p, r, r), with: .color(RoomFrame.tones[k]))
            if up { c.stroke(oval(q.p, r, r), with: .color(.white.opacity(0.95)), lineWidth: 2.5) }
            if r > 7 { icon(c, k, q.p, r * 1.25) }
        } else {
            c.fill(oval(foot, r * 0.8, r * 0.4), with: .color(.black.opacity(0.47)))
            glow(c, up ? RoomFrame.haloAbove : RoomFrame.haloAround, q.p, r * 2.6, r * 2.6, 0.59)
            c.fill(oval(q.p, r, r), with: .color(up ? RoomFrame.above : RoomFrame.around))
        }
    }

    // The polished floor: a pool of coloured light under each sound, and its icon upside down in the shine.
    func reflection(_ context: GraphicsContext, _ s: SoundSpot, _ level: Double) {
        let lift = s.y - RoomModel.floor, r = (0.035 + 0.06 * level) * project(s.x, s.y, s.z).zoom, k = max(0, min(RoomFrame.icons.count - 1, s.kind)), strength = min(1, level * 2.5)
        let foot = at(s.x, RoomModel.floor, s.z), p = at(s.x, RoomModel.floor - lift * 0.5, s.z)
        var c = context
        c.opacity = strength * 0.75
        glow(c, RoomFrame.halos[k], foot, r * 2.4, r * 1.05, 0.55)
        c.opacity = strength * max(0.1, 0.42 - lift * 0.17)  // the higher the sound, the fainter
        glow(c, RoomFrame.halos[k], p, r * 2.2, r * 1.9, 0.55)
        c.fill(oval(p, r * 0.98, r * 0.86), with: .color(RoomFrame.tones[k]))
        if r > 7 { icon(c, k, p, r * 1.2, flipped: true) }
    }

    static let barColors = Gradient(colors: [Color(red: 1, green: 0.71, blue: 0.51).opacity(0.9), Color(red: 0.84, green: 0.31, blue: 0.24).opacity(0.35)])

    // Bass in the middle, highs towards both sides. All bars are one shape, which is far quicker than drawing them one by one.
    func bigBars(_ c: GraphicsContext) {
        let n = bars.count, w = Double(size.width), h = Double(size.height)
        guard n > 0 else { return }
        let step = w / Double(n * 2), wide = max(2, step * 0.62), tall = h * 0.145
        var all = Path(), tops = Path()
        for i in 0..<n * 2 {
            let k = i < n ? n - 1 - i : i - n, x = Double(i) * step + (step - wide) / 2, y = max(2, bars[k] * bars[k] * tall)
            all.addRoundedRect(in: CGRect(x: x, y: h - y, width: wide, height: y + 4), cornerSize: CGSize(width: wide / 3, height: wide / 3))
            if caps[k] > 0.05 { tops.addRect(CGRect(x: x, y: h - max(2, caps[k] * caps[k] * tall) - 5, width: wide, height: 2)) }
        }
        c.fill(all, with: .linearGradient(RoomFrame.barColors, startPoint: CGPoint(x: 0, y: h - tall), endPoint: CGPoint(x: 0, y: h)))
        c.fill(tops, with: .color(Color(red: 1, green: 0.8, blue: 0.69).opacity(0.8)))
    }

    // A second visualizer, standing in the room under the album cover
    func stageBars(_ context: GraphicsContext) {
        let n = bars.count / 2
        guard n > 0 else { return }
        var c = context
        c.opacity = stageOpacity
        let span = RoomModel.coverHalf * 2 + 0.03, step = span / Double(n), wide = step * 0.66, low = RoomModel.floor + 0.06, tall = RoomModel.coverLow - 0.07 - low, z = RoomModel.coverZ
        var all = Path()
        for i in 0..<n {
            let v = max(bars[i * 2], bars[i * 2 + 1]), x = -span / 2 + Double(i) * step + (step - wide) / 2, top = low + 0.02 + v * v * tall
            all.addLines([at(x, low, z), at(x, top, z), at(x + wide, top, z), at(x + wide, low, z)]); all.closeSubpath()
        }
        c.fill(all, with: .linearGradient(RoomFrame.barColors, startPoint: at(0, low + tall, z), endPoint: at(0, low, z)))
    }

    func legend(_ c: GraphicsContext) {
        if !fancy {
            let y = Double(size.height) - 14
            c.fill(oval(CGPoint(x: 18, y: y), 4, 4), with: .color(RoomFrame.around)); label(c, "Around you", CGPoint(x: 27, y: y), .leading)
            c.fill(oval(CGPoint(x: 112, y: y), 4, 4), with: .color(RoomFrame.above)); label(c, "Above you", CGPoint(x: 121, y: y), .leading)
            return
        }
        if size.width < 700 || size.height < 480 { return }  // no room for it on a phone
        var y = Double(size.height) / 2 - 90
        for k in [1, 3, 4, 2, 0, 5] {
            let p = CGPoint(x: 41, y: y)
            c.fill(oval(p, 12, 12), with: .color(RoomFrame.tones[k])); icon(c, k, p, 15)
            label(c, RoomFrame.names[k], CGPoint(x: 62, y: y), .leading)
            y += 34
        }
        c.stroke(oval(CGPoint(x: 41, y: y), 9, 9), with: .color(.white), lineWidth: 2.5); label(c, "Above you", CGPoint(x: 62, y: y), .leading)
        label(c, "Icons are a guess\nfrom how it sounds", CGPoint(x: 30, y: y + 24), .topLeading)
    }
}

// A see-through SceneKit view with the same viewpoint as everything drawn flat.
#if os(macOS)
typealias PlatformView = NSViewRepresentable
#else
typealias PlatformView = UIViewRepresentable
#endif

struct SolidView: PlatformView {
    // Touches and clicks go through to the room behind it
    #if os(macOS)
    final class Pass: SCNView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
    func makeNSView(context: Context) -> Pass { make() }
    func updateNSView(_ v: Pass, context: Context) { update(v) }
    #else
    final class Pass: SCNView { override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil } }
    func makeUIView(context: Context) -> Pass { make() }
    func updateUIView(_ v: Pass, context: Context) { update(v) }
    #endif
    let frame: RoomFrame, side: Double, album: Bool

    private func make() -> Pass {
        let v = Pass(frame: .zero), scene = SCNScene(), camera = SCNNode(), content = SCNNode()
        v.backgroundColor = .clear
        v.antialiasingMode = album ? .multisampling2X : .multisampling4X
        v.preferredFramesPerSecond = 60
        #if os(iOS)
        v.contentScaleFactor = 2                             // plenty for these shapes, and half the work of a full 3x screen
        #endif
        camera.camera = SCNCamera()
        camera.camera!.zNear = 1; camera.camera!.zFar = 20
        camera.position = SCNVector3(0.0, 0.0, RoomModel.away)
        content.name = "content"
        func light(_ type: SCNLight.LightType, _ level: Double, _ from: SCNVector3 = SCNVector3Zero) {
            let n = SCNNode(); n.light = SCNLight(); n.light!.type = type; n.light!.intensity = level
            if type == .directional { n.position = from; n.look(at: SCNVector3Zero) }
            scene.rootNode.addChildNode(n)
        }
        light(.ambient, 340); light(.directional, 860, SCNVector3(-0.45, 0.75, 0.6))
        if album {
            let a = RoomModel.coverHalf * 2 + 0.028, slab = SCNBox(width: a, height: a, length: 0.045, chamferRadius: 0.004), edge = SCNMaterial()
            edge.diffuse.contents = HeadModel.color(0xC9CED8)
            slab.materials = [edge]
            let picture = SCNPlane(width: a - 0.028, height: a - 0.028), n = SCNNode(geometry: slab), face = SCNNode(geometry: picture)
            picture.firstMaterial!.lightingModel = .constant
            face.name = "face"; face.position = SCNVector3(0, 0, 0.024)
            n.position = SCNVector3(0, (RoomModel.coverLow + RoomModel.coverHigh) / 2 * RoomModel.tall, -RoomModel.coverZ - 0.0225)
            n.addChildNode(face); content.addChildNode(n)
        } else { content.addChildNode(HeadModel.build()) }
        scene.rootNode.addChildNode(camera); scene.rootNode.addChildNode(content)
        v.scene = scene; v.pointOfView = camera
        return v
    }

    private func update(_ v: Pass) {
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        v.pointOfView?.camera?.fieldOfView = 2 * atan(side / 2 / frame.scale / RoomModel.away) * 180 / .pi
        v.scene?.rootNode.childNode(withName: "content", recursively: false)?.transform = frame.turn
        if album, let face = v.scene?.rootNode.childNode(withName: "face", recursively: true), let m = face.geometry?.firstMaterial {
            let want: AnyObject = frame.m.cover ?? HeadModel.color(0x2A2E36)
            if (m.diffuse.contents as AnyObject?) !== want { m.diffuse.contents = want }
        }
        SCNTransaction.commit()
    }
}

struct RoomView: View {
    let model: RoomModel, fancy: Bool
    @State private var grabbed: CGSize?

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { time in
                let f = frame(time.date, geo.size), head = f.scale * 0.9, stage = f.scale * 3.2
                ZStack {
                    Canvas(rendersAsynchronously: true) { c, _ in f.back(c) }
                    if fancy { SolidView(frame: f, side: stage, album: true).frame(width: stage, height: stage).position(f.middle).opacity(f.stageOpacity) }
                    Canvas(rendersAsynchronously: true) { c, _ in f.far(c) }
                    SolidView(frame: f, side: head, album: false).frame(width: head, height: head).position(f.middle)
                    Canvas(rendersAsynchronously: true) { c, _ in f.front(c) }
                }
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.yaw = RoomModel.startYaw; model.pitch = RoomModel.startPitch }
        .gesture(DragGesture(minimumDistance: 2).onChanged { g in
            let from = grabbed ?? .zero, speed = fancy ? 0.005 : 0.01
            model.yaw -= (g.translation.width - from.width) * speed
            model.pitch = max(0.05, min(1.5, model.pitch + (g.translation.height - from.height) * speed))
            grabbed = g.translation
        }.onEnded { _ in grabbed = nil })
        .help(fancy ? "" : "Drag to turn the room. Double-click to reset.")
        .accessibilityLabel("3D room showing where each sound is")
    }

    private func frame(_ date: Date, _ size: CGSize) -> RoomFrame { model.advance(date, fancy: fancy); return RoomFrame(model, size, fancy) }
}

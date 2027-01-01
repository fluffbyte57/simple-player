import AVFoundation
import Combine
import MediaToolbox
import SwiftUI

// What the sound system and the worker share: the song in two parts, music and voice, as far as it's done.
final class Backing: @unchecked Sendable {
    private let lock = NSLock()
    private var parts: [Int16] = [], done: [Bool] = [], step = 1, blend: Float = 0      // music left and right, voice left and right
    private var levels: (music: Float, voice: Float) = (1, 0)
    private var bleeps: [ClosedRange<Double>] = [], hush: Float = 0      // when to bleep, and how far the voice is hidden right now
    var format = AudioStreamBasicDescription()
    private(set) var calls = 0                              // for the self test

    func start(length: Double, step: Int) {
        lock.lock(); defer { lock.unlock() }
        self.step = step
        let n = max(0, Int((length + 1) * Unmix.rate))
        parts = [Int16](repeating: 0, count: n * 4); done = [Bool](repeating: false, count: n / step + 1); blend = 0
    }
    // Instead of the beep: the moment before the word goes back and forth, like a record somebody holds
    private static let room = 1 << 17
    private let past = UnsafeMutablePointer<Float>.allocate(capacity: 2 * (1 << 17))
    private var written = 0, scratching = false
    private static let stroke = 0.3, speed = 2.6            // seconds for once back and forth, and how fast it goes at most
    func style(scratch: Bool) { lock.lock(); scratching = scratch; lock.unlock() }
    init() { past.initialize(repeating: 0, count: 2 * Backing.room) }
    deinit { past.deallocate() }
    private func scratched(_ c: Int, _ u: Double, _ long: Double, _ rate: Double) -> Float {
        let times = max(1, (long / Backing.stroke).rounded()), s = sin(.pi * times * u), deep = Backing.speed * long / (.pi * times)
        let back = min(Double(min(written, Backing.room)) - 3, s * s * deep * rate)
        guard back >= 0 else { return 0 }
        let at = Double(written - 1) - back, i = Int(at), part = Float(at - Double(i))
        let a = past[c * Backing.room + (i & (Backing.room - 1))], b = past[c * Backing.room + ((i + 1) & (Backing.room - 1))]
        return a + (i + 1 < written ? (b - a) * part : 0)
    }
    static let beep: Float = 0.07                           // how loud; it was 0.17
    static let dip: Float = 0.8                             // how much of the singer goes under it: a fifth stays, so it doesn't feel like a hole
    func clear() { lock.lock(); parts = []; done = []; lock.unlock() }
    // -1 is only the music, 1 is only the voice, and in the middle it's the whole song
    func balance(_ x: Double) { lock.lock(); levels = (Float(min(1, 1 - x)), Float(min(1, 1 + x))); lock.unlock() }
    func bleep(_ b: [ClosedRange<Double>]) { lock.lock(); bleeps = b; lock.unlock() }
    // The first piece that's still missing, from this moment on
    func missing(at t: Double, ahead: Int) -> Int? {
        lock.lock(); defer { lock.unlock() }
        let p = max(0, Int(t * Unmix.rate) / step)
        return (p...p + ahead).first { done.indices.contains($0) && !done[$0] }
    }
    func has(_ t: Double) -> Bool { lock.lock(); defer { lock.unlock() }; let p = Int(max(0, t) * Unmix.rate) / step; return done.indices.contains(p) && done[p] }
    // The song and what's left of it without the voice
    func fill(_ piece: Int, song: [ArraySlice<Float>], music: [ArraySlice<Float>]) {
        let n = music[0].count
        var both = [Int16](repeating: 0, count: n * 4)
        func whole(_ x: Float) -> Int16 { Int16(max(-1, min(1, x)) * 32767) }
        for c in 0..<2 { let m = music[c], s = song[c], a = m.startIndex, b = s.startIndex; for i in 0..<n { both[i * 4 + c] = whole(m[a + i]); both[i * 4 + 2 + c] = whole(s[b + i] - m[a + i]) } }
        lock.lock(); defer { lock.unlock() }
        guard done.indices.contains(piece) else { return }
        let at = piece * step * 4, fits = min(both.count, parts.count - at)
        if fits > 0 { parts.replaceSubrange(at..<at + fits, with: both[0..<fits]) }
        done[piece] = true
    }

    // Plays the parts instead of the song. Where it isn't ready yet, the song stays as it is.
    func mix(_ list: UnsafeMutablePointer<AudioBufferList>, _ frames: Int, at start: Double) {
        guard start.isFinite, format.mSampleRate > 0, format.mBitsPerChannel == 32 else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list), apart = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0, channels = Int(format.mChannelsPerFrame)
        func channel(_ c: Int) -> (UnsafeMutablePointer<Float>, Int)? {
            guard let p = (apart ? (c < buffers.count ? buffers[c].mData : nil) : buffers[0].mData)?.assumingMemoryBound(to: Float.self) else { return nil }
            return apart ? (p, 1) : (p + c, channels)
        }
        lock.lock(); defer { lock.unlock() }
        calls += 1
        let k = Unmix.rate / format.mSampleRate, slope = Float(1 / (0.06 * format.mSampleRate)), first = start * Unmix.rate, all = (0..<channels).compactMap(channel)
        guard !all.isEmpty else { return }
        let (music, voice) = levels, rate = format.mSampleRate, until = start + Double(frames) / rate
        let near = bleeps.filter { $0.upperBound >= start && $0.lowerBound <= until }, quick = Float(1 / (0.035 * rate))         // gently in and out, a hard edge hurts
        // Most of the time there's nothing to do. Before a scratch the last moments are remembered, otherwise not even that.
        if near.isEmpty, hush == 0, blend == 0, done.isEmpty {
            guard scratching, bleeps.contains(where: { $0.lowerBound > start && $0.lowerBound < until + 2 }) else { return }
            for c in 0..<min(2, all.count) {
                let (p, gap) = all[c], to = past + c * Backing.room
                if gap == 1 { let at = written & (Backing.room - 1), a = min(frames, Backing.room - at); memcpy(to + at, p, a * 4); if a < frames { memcpy(to, p + a, (frames - a) * 4) } } else { for i in 0..<frames { to[(written + i) & (Backing.room - 1)] = p[i * gap] } }
            }
            written += frames
            return
        }
        parts.withUnsafeBufferPointer { m in
            for i in 0..<frames {
                let x = max(0, first + Double(i) * k), j = Int(x), ok = done.indices.contains(j / step) && done[j / step] && (j + 1) * 4 + 3 < m.count
                blend += max(-slope, min(slope, (ok ? 1 : 0) - blend))
                let t = start + Double(i) / rate
                if !near.isEmpty || hush > 0 { hush += max(-quick, min(quick, (near.contains { $0.contains(t) } ? 1 : 0) - hush)) }
                if hush == 0, blend == 0 {
                    for c in 0..<min(2, all.count) { past[c * Backing.room + (written & (Backing.room - 1))] = all[c].0[i * all[c].1] }
                    written += 1; continue
                }
                // The classic beep, soft. Not needed when karaoke has already taken the whole voice out.
                let ease = hush * hush * (3 - 2 * hush), dip = ease * (scratching ? 1 : Backing.dip)
                let now = hush > 0 && scratching ? near.first { $0.contains(t) } ?? near.last { $0.upperBound < t } : nil, long = now.map { max(0.1, $0.upperBound - $0.lowerBound) } ?? 1, u = now.map { min(1, max(0, (t - $0.lowerBound) / long)) } ?? 0
                let beep = hush > 0 && !scratching ? Float(sin(2 * .pi * 1000 * t)) * Backing.beep * ease * (1 - blend + (voice > 0 ? blend : 0)) : 0
                // Singers are in the middle; what's different between left and right is mostly music, so that can stay
                let wide = all.count > 1 ? (all[0].0[i * all[0].1] - all[1].0[i * all[1].1]) * 0.6 : 0
                for c in all.indices {
                    let (p, gap) = all[c]
                    var o = p[i * gap]
                    if hush > 0 { o = o * (1 - dip) + (c == 0 ? wide : c == 1 ? -wide : c == 2 ? 0 : o * 0.35) * dip }
                    var v = o * (1 - blend)
                    if c < 2, (j + 1) * 4 + 3 < m.count {
                        let part = Float(x - Double(j))
                        func at(_ k: Int) -> Float { let a = Float(m[j * 4 + k]); return a + (Float(m[(j + 1) * 4 + k]) - a) * part }
                        v += (at(c) * music + at(c + 2) * voice * (1 - dip)) / 32767 * blend
                    }
                    if c < 2 {
                        v += beep
                        if scratching { if hush > 0 { v = v * (1 - 0.45 * ease) + scratched(c, u, long, rate) * 0.85 * ease } else { past[c * Backing.room + (written & (Backing.room - 1))] = v } }
                    }
                    p[i * gap] = v
                }
                if hush == 0 { written += 1 }
            }
        }
    }
}

// Sits between the song and the loudspeaker
private func makeTap(_ backing: Backing) -> MTAudioProcessingTap? {
    var calls = MTAudioProcessingTapCallbacks(version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(backing).toOpaque(),
        init: { _, info, storage in storage.pointee = info },
        finalize: { tap in Unmanaged<Backing>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
        prepare: { tap, _, format in Unmanaged<Backing>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().format = format.pointee },
        unprepare: nil,
        process: { tap, frames, _, list, framesOut, flagsOut in
            var range = CMTimeRange.zero
            guard MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, &range, framesOut) == noErr else { return }
            Unmanaged<Backing>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().mix(list, framesOut.pointee, at: range.start.seconds)
        })
    var tap: MTAudioProcessingTap?
    return MTAudioProcessingTapCreate(kCFAllocatorDefault, &calls, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr ? tap : nil
}

@MainActor
final class Karaoke: ObservableObject {
    static let shared = Karaoke()
    @Published private(set) var on = false
    @Published private(set) var ready = false               // the voice is gone right now
    @Published var balance = UserDefaults.standard.object(forKey: "karaoke balance") as? Double ?? -1 { didSet { backing.balance(balance); UserDefaults.standard.set(balance, forKey: "karaoke balance") } }
    // Who takes the voice out
    enum Maker: String, CaseIterable { case model = "Best quality", apple = "Apple" }
    @Published var maker = Maker(rawValue: UserDefaults.standard.string(forKey: "karaoke maker") ?? "") ?? .model {
        didSet { UserDefaults.standard.set(maker.rawValue, forKey: "karaoke maker"); if maker != oldValue { model = nil; if on { next() } } }
    }
    private(set) var backing = Backing()                    // a new one for every song, because two can play at once
    private weak var player: Player?
    private var model: (any VoiceRemover)?, work: Task<Void, Never>?, watching = Set<AnyCancellable>()
    private static let longest = 15.0 * 60, lowest: Float = 0.2

    // Taking the voice out keeps the AI chip busy, so it stays off when there's little power left.
    static func blocked(low: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled, battery: Float = UIDevice.current.batteryLevel, plugged: Bool = [.charging, .full].contains(UIDevice.current.batteryState), heat: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String? {
        if low { return "Karaoke is off in Low Power Mode." }
        if battery >= 0, battery <= lowest, !plugged { return "Karaoke needs more than 20% battery, or a charger." }
        if heat == .serious || heat == .critical { return "Your iPhone is too warm for karaoke. Let it cool down first." }
        return nil
    }

    // Follows the player from the start, because the bleep uses the same place in the sound
    func watch(_ p: Player) {
        guard player == nil else { return }
        player = p
        following = p.av.publisher(for: \.currentItem).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.next() }
        p.cleanLyrics = { Clean.shared.on ? Swears.clean($0) : $0 }
        Clean.shared.changed = { [weak self] in self?.player?.readLyrics(); self?.next() }
        Timing.shared.watch(p)
        // The lyrics moved a little: the bleeps move along, without starting karaoke over
        Ears.shared.changed = { Timing.shared.changed?() }
        Timing.shared.changed = { [weak self] in
            guard let self, let p = self.player else { return }
            p.readLyrics()
            guard Clean.shared.on, let s = p.current else { return }
            if self.bleeps.isEmpty { self.next() } else { self.bleeps = self.beeps(s); self.backing.bleep(self.bleeps) }
        }
    }
    private var following: AnyCancellable?
    // The swears in the lyrics, and the ones that are only heard
    private func beeps(_ s: Song) -> [ClosedRange<Double>] {
        let hand = Timing.shared.hand(s)
        return Swears.join(Swears.bleeps(Timing.shared.lyrics(s) ?? [], careful: Clean.shared.careful) + Ears.shared.swears(s).map { max(0, $0.lowerBound + hand - 0.05)...max(0.2, $0.upperBound + hand + 0.05) })
    }
    private(set) var bleeps: [ClosedRange<Double>] = []
    func bleeping(_ t: Double) -> Bool { bleeps.contains { $0.contains(t) } }

    func toggle(_ p: Player) { if on { stop() } else { start(p) } }

    func start(_ p: Player) {
        UIDevice.current.isBatteryMonitoringEnabled = true
        if let why = Karaoke.blocked() { p.notice = why; return }
        watch(p); on = true; watching = []
        next()
        let c = NotificationCenter.default
        for n in [Notification.Name.NSProcessInfoPowerStateDidChange, UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification, ProcessInfo.thermalStateDidChangeNotification] {
            c.publisher(for: n).receive(on: DispatchQueue.main).sink { [weak self] _ in if let why = Karaoke.blocked() { self?.stop(why) } }.store(in: &watching)
        }
    }

    func stop(_ why: String? = nil) {
        guard on else { return }
        on = false; ready = false; watching = []; work?.cancel(); work = nil
        model = nil
        next()                                          // bleeping may have to go on
        if let why { player?.notice = why }
    }

    // A song started: get into its sound if there's something to do, and for karaoke begin taking the voice out, a little ahead of the music.
    private func next() {
        work?.cancel(); ready = false; bleeps = []
        guard let p = player, let song = p.current, let item = p.av.currentItem else { return }
        backing = Backing(); backing.balance(balance); backing.style(scratch: Clean.shared.scratch)
        if Clean.shared.on { bleeps = beeps(song); backing.bleep(bleeps) }
        Ears.shared.listen(p)
        guard on || !bleeps.isEmpty else { p.tailMade = nil; if item.audioMix != nil { item.audioMix = nil }; return }
        p.tailMade = { [weak self] item in
            guard let backing = self?.backing else { return }
            Task { if let mix = await Karaoke.mix(item, backing) { item.audioMix = mix } }
        }
        let long = song.duration > Karaoke.longest, sing = on && !long, backing = backing, length = song.duration
        if on && long { p.notice = "This one is too long for karaoke." }
        work = Task { [weak self] in
            guard let mix = await Karaoke.mix(item, backing), !Task.isCancelled else { return }
            item.audioMix = mix
            guard sing else { return }
            let which = self?.maker ?? .model
            if self?.model == nil {
                let made = await Task.detached(priority: .userInitiated) { Karaoke.make(which) }.value
                guard let self, !Task.isCancelled else { return }
                guard let made else { self.stop(which == .apple ? "Apple's karaoke isn't available on this iPhone. Try Best quality." : "Karaoke couldn't be started on this iPhone."); return }
                self.model = made
            }
            guard let model = self?.model else { return }
            backing.start(length: length, step: model.step)
            var slow = 0
            while !Task.isCancelled {
                let t = p.av.currentTime().seconds, now = t.isFinite ? t : 0
                self?.look(now)
                guard let piece = backing.missing(at: now, ahead: 5) else { try? await Task.sleep(nanoseconds: 300_000_000); continue }
                let began = Date()
                let ok = await Task.detached(priority: .userInitiated) { await Karaoke.piece(piece, song.url, model, backing) }.value
                if Task.isCancelled { return }
                guard ok else { self?.stop("Karaoke doesn't work with this song."); return }
                self?.look(p.av.currentTime().seconds)
                // It has to be faster than the music
                slow = Date().timeIntervalSince(began) > 5 ? slow + 1 : 0
                if slow >= 3 { self?.stop(which == .apple ? "This iPhone isn't quick enough for karaoke." : "This iPhone isn't quick enough for the best quality. Try Apple, under ... > Karaoke."); return }
            }
        }
    }
    private func look(_ t: Double) { let r = on && t.isFinite && backing.has(t); if r != ready { withAnimation { ready = r } } }

    private static func mix(_ item: AVPlayerItem, _ backing: Backing) async -> AVAudioMix? {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first, let tap = makeTap(backing) else { return nil }
        let settings = AVMutableAudioMixInputParameters(track: track), mix = AVMutableAudioMix()
        settings.audioTapProcessor = tap; mix.inputParameters = [settings]
        return mix
    }
    nonisolated static func make(_ m: Maker) -> (any VoiceRemover)? {
        switch m {
        case .model: return Bundle.main.url(forResource: "karaoke", withExtension: "mlmodelc").flatMap { try? Unmix($0) }
        case .apple: return try? AppleVoice()
        }
    }
    nonisolated static func piece(_ i: Int, _ url: URL, _ model: any VoiceRemover, _ backing: Backing) async -> Bool {
        let from = i * model.step - model.edge, first = max(0, from)
        guard let s = await Samples.read(url, from: Double(first) / Unmix.rate, length: Double(model.chunk + from - first) / Unmix.rate, rate: Unmix.rate, channels: 2) else { return i > 0 }
        func side(_ c: Int) -> [Float] { (0..<model.chunk).map { let j = (from + $0 - first) * 2 + c; return from + $0 >= 0 && j < s.count ? s[j] : 0 } }
        let song = [side(0), side(1)], new = model.edge..<model.edge + model.step
        guard let out = try? model.run(song) else { return false }
        backing.fill(i, song: song.map { $0[new] }, music: out.map { $0[new] })
        return true
    }
}

// The button and, while it's on, how much of the voice you still hear
struct KaraokeButton: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var k = Karaoke.shared
    var body: some View { GlassButton(icon: "music.mic", name: k.on ? "Karaoke: on" : "Karaoke: off", size: 18, room: 44, color: k.on ? .accent : .primary) { withAnimation { k.toggle(player) } } }
}

struct KaraokeBar: View {
    @ObservedObject private var k = Karaoke.shared
    var body: some View {
        if k.on {
            HStack(spacing: 12) {
                if k.ready {
                    end("guitars.fill", "Only the music", -1)
                    Slider(value: Binding(get: { k.balance }, set: { k.balance = abs($0) < 0.06 ? 0 : $0 }), in: -1...1).accessibilityLabel("Music or voice").accessibilityValue(k.balance == -1 ? "Only the music" : k.balance == 1 ? "Only the voice" : k.balance == 0 ? "The whole song" : k.balance < 0 ? "Less voice" : "Less music")
                    end("music.mic", "Only the voice", 1)
                } else { Text("Taking the voice out...").font(.subheadline.weight(.semibold)).foregroundColor(.secondary); Spacer(); ProgressView() }
            }.padding(.horizontal, 14).frame(height: 44).glass().transition(.move(edge: .top).combined(with: .opacity))
        }
    }
    private func end(_ icon: String, _ name: String, _ x: Double) -> some View {
        Button { withAnimation { k.balance = x } } label: { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundColor(k.balance == x ? .accent : .secondary).frame(width: 34, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(name)
    }
}

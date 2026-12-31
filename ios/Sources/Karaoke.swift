import AVFoundation
import Combine
import MediaToolbox
import SwiftUI

// What the sound system and the worker share: the song without its voice, as far as it's done.
final class Backing: @unchecked Sendable {
    private let lock = NSLock()
    private var music: [Int16] = [], done: [Bool] = [], step = 1, level: Float = 0, blend: Float = 0
    var format = AudioStreamBasicDescription()
    private(set) var calls = 0                              // for the self test

    func start(length: Double, step: Int) {
        lock.lock(); defer { lock.unlock() }
        self.step = step
        let n = max(0, Int((length + 1) * Unmix.rate))
        music = [Int16](repeating: 0, count: n * 2); done = [Bool](repeating: false, count: n / step + 1); blend = 0
    }
    func clear() { lock.lock(); music = []; done = []; lock.unlock() }
    var voice: Float { get { lock.lock(); defer { lock.unlock() }; return level } set { lock.lock(); level = newValue; lock.unlock() } }
    // The first piece that's still missing, from this moment on
    func missing(at t: Double, ahead: Int) -> Int? {
        lock.lock(); defer { lock.unlock() }
        let p = max(0, Int(t * Unmix.rate) / step)
        return (p...p + ahead).first { done.indices.contains($0) && !done[$0] }
    }
    func has(_ t: Double) -> Bool { lock.lock(); defer { lock.unlock() }; let p = Int(max(0, t) * Unmix.rate) / step; return done.indices.contains(p) && done[p] }
    func fill(_ piece: Int, _ l: ArraySlice<Float>, _ r: ArraySlice<Float>) {
        var both = [Int16](repeating: 0, count: l.count * 2), i = 0
        for (a, b) in zip(l, r) { both[i] = Int16(max(-1, min(1, a)) * 32767); both[i + 1] = Int16(max(-1, min(1, b)) * 32767); i += 2 }
        lock.lock(); defer { lock.unlock() }
        guard done.indices.contains(piece) else { return }
        let at = piece * step * 2, n = min(both.count, music.count - at)
        if n > 0 { music.replaceSubrange(at..<at + n, with: both[0..<n]) }
        done[piece] = true
    }

    // Mixes the backing over the song that's playing. Where it isn't ready yet, the song stays as it is.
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
        music.withUnsafeBufferPointer { m in
            for i in 0..<frames {
                let x = max(0, first + Double(i) * k), j = Int(x), ok = done.indices.contains(j / step) && done[j / step] && (j + 1) * 2 + 1 < m.count
                blend += max(-slope, min(slope, (ok ? 1 : 0) - blend))
                let take = blend * (1 - level)
                guard take > 0 else { continue }
                for c in all.indices {
                    let (p, gap) = all[c]
                    var v = p[i * gap] * (1 - take)
                    if c < 2, (j + 1) * 2 + 1 < m.count {
                        let part = Float(x - Double(j)), s = c * (channels > 1 ? 1 : 0), a = Float(m[j * 2 + s]), b = Float(m[(j + 1) * 2 + s])
                        v += (a + (b - a) * part) / 32767 * take
                    }
                    p[i * gap] = v
                }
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
    @Published var voice = UserDefaults.standard.object(forKey: "karaoke voice") as? Double ?? 0.08 { didSet { backing.voice = Float(voice); UserDefaults.standard.set(voice, forKey: "karaoke voice") } }
    // Who takes the voice out
    enum Maker: String, CaseIterable { case model = "Best quality", apple = "Apple" }
    @Published var maker = Maker(rawValue: UserDefaults.standard.string(forKey: "karaoke maker") ?? "") ?? .model {
        didSet { UserDefaults.standard.set(maker.rawValue, forKey: "karaoke maker"); if maker != oldValue { model = nil; if on { next() } } }
    }
    let backing = Backing()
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

    func toggle(_ p: Player) { if on { stop() } else { start(p) } }

    func start(_ p: Player) {
        UIDevice.current.isBatteryMonitoringEnabled = true
        if let why = Karaoke.blocked() { p.notice = why; return }
        player = p; on = true; backing.voice = Float(voice)
        watching = []
        p.av.publisher(for: \.currentItem).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.next() }.store(in: &watching)
        let c = NotificationCenter.default
        for n in [Notification.Name.NSProcessInfoPowerStateDidChange, UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification, ProcessInfo.thermalStateDidChangeNotification] {
            c.publisher(for: n).receive(on: DispatchQueue.main).sink { [weak self] _ in if let why = Karaoke.blocked() { self?.stop(why) } }.store(in: &watching)
        }
    }

    func stop(_ why: String? = nil) {
        guard on else { return }
        on = false; ready = false; watching = []; work?.cancel(); work = nil
        player?.av.currentItem?.audioMix = nil
        backing.clear(); model = nil
        if let why { player?.notice = why }
    }

    // A song started: put the tap on it and begin taking the voice out, a little ahead of the music.
    private func next() {
        work?.cancel(); ready = false
        guard on, let p = player, let song = p.current, let item = p.av.currentItem else { return }
        guard song.duration <= Karaoke.longest else { backing.clear(); p.notice = "This one is too long for karaoke."; return }
        let backing = backing, length = song.duration
        work = Task { [weak self] in
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first, let tap = makeTap(backing), !Task.isCancelled else { return }
            let which = self?.maker ?? .model
            if self?.model == nil {
                let made = await Task.detached(priority: .userInitiated) { Karaoke.make(which) }.value
                guard let self, !Task.isCancelled else { return }
                guard let made else { self.stop(which == .apple ? "Apple's karaoke isn't available on this iPhone. Try Best quality." : "Karaoke couldn't be started on this iPhone."); return }
                self.model = made
            }
            guard let model = self?.model else { return }
            backing.start(length: length, step: model.step)
            let settings = AVMutableAudioMixInputParameters(track: track), mix = AVMutableAudioMix()
            settings.audioTapProcessor = tap; mix.inputParameters = [settings]; item.audioMix = mix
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
        guard let out = try? model.run([side(0), side(1)]) else { return false }
        backing.fill(i, out[0][model.edge..<model.edge + model.step], out[1][model.edge..<model.edge + model.step])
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
                Text(k.ready ? "Voice" : "Taking the voice out...").font(.subheadline.weight(.semibold)).foregroundColor(k.ready ? .primary : .secondary)
                if k.ready { Slider(value: $k.voice, in: 0...1).accessibilityLabel("How loud the voice is") } else { Spacer(); ProgressView() }
            }.padding(.horizontal, 16).frame(height: 44).glass().transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

import Accelerate
import AVFoundation

// A song's sound as plain numbers, in mono or with left and right taking turns. Nil when iOS can't unpack the file this way.
enum Samples {
    // Left and right taking turns become two rows, `count` long, beginning `skip` samples late; the rest is silence
    static func sides(_ s: [Float], skip: Int, count: Int) -> [[Float]] {
        var l = [Float](repeating: 0, count: count), r = l
        let n = min(count - skip, s.count / 2)
        guard n > 0 else { return [l, r] }
        s.withUnsafeBufferPointer { p in l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in
            var two = DSPSplitComplex(realp: a.baseAddress! + skip, imagp: b.baseAddress! + skip)
            p.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n) { vDSP_ctoz($0, 2, &two, 1, vDSP_Length(n)) }
        } } }
        return [l, r]
    }

    static func read(_ url: URL, from: Double = 0, length: Double? = nil, rate: Double, channels: Int = 1) async -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
        if let length { reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48000), duration: CMTime(seconds: length, preferredTimescale: 48000)) }
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var out: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); return nil }
            guard let data = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let n = CMBlockBufferGetDataLength(data) / 4, at = out.count
            out.append(contentsOf: repeatElement(0, count: n))
            out.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress! + at * 4) }
        }
        return reader.status == .completed && !out.isEmpty ? out : nil
    }
}

// How hard the drums hit, 50 times a second. This is what the cat dances to.
enum Pulse {
    static let rate = 50
    static func of(_ url: URL) async -> [Float] {
        guard let s = await Samples.read(url, rate: 8000) else { return [] }
        return beats(s)
    }

    static func beats(_ s: [Float]) -> [Float] {
        let step = 8000 / rate, n = s.count / step
        guard n > 8 else { return [] }
        // Only the low end, where the kick drum lives
        var low = [Float](repeating: 0, count: n), a: Float = 0, b: Float = 0
        let k: Float = 1 - exp(-2 * .pi * 130 / 8000)
        for i in 0..<n {
            var e: Float = 0
            for j in i * step..<(i + 1) * step { a += k * (s[j] - a); b += k * (a - b); e += b * b }
            low[i] = (e / Float(step)).squareRoot()
        }
        var hit = [Float](repeating: 0, count: n)
        for i in 3..<n { hit[i] = max(0, low[i] - (low[i - 1] + low[i - 2] + low[i - 3]) / 3) }
        // Compared with the loudest hit of the last few seconds, so quiet songs dance too
        var top: Float = 0.004, now: Float = 0
        for i in 0..<n {
            top = max(0.004, max(hit[i], top * 0.996))
            now = max(hit[i] / top, now * 0.82)
            hit[i] = now
        }
        return hit
    }
}

// The bit of the song under the needle. The finger says where it should be; the sound chases it, forwards or backwards.
final class Groove: @unchecked Sendable {
    static let rate = 44100.0
    private let lock = NSLock()
    private var samples: [Float] = [], base = 0.0, goal = 0.0, place = 0.0, speed = 0.0

    func start(_ at: Double) { lock.lock(); samples = []; goal = at; place = at; speed = 0; lock.unlock() }
    func fill(_ s: [Float], from: Double) { lock.lock(); samples = s; base = from; lock.unlock() }
    func move(_ to: Double) { lock.lock(); goal = to; lock.unlock() }
    var now: Double { lock.lock(); defer { lock.unlock() }; return place }

    func play(_ out: UnsafeMutablePointer<Float>, _ n: Int) {
        lock.lock(); defer { lock.unlock() }
        samples.withUnsafeBufferPointer { s in
            for i in 0..<n {
                let want = max(-12, min(12, (goal - place) / 0.04))
                speed += (want - speed) * 0.0019
                place += speed / Groove.rate
                let x = (place - base) * Groove.rate, j = Int(max(-1, x))
                guard x >= 0, j + 1 < s.count else { out[i] = 0; continue }
                let part = Float(x - Double(j))
                out[i] = (s[j] * (1 - part) + s[j + 1] * part) * Float(min(1, abs(speed) * 2))       // a record that stands still is silent
            }
        }
    }
}

@MainActor
final class Needle: ObservableObject {
    static let shared = Needle()
    @Published private(set) var scratching = false
    private let engine = AVAudioEngine(), groove = Groove()
    private var ready = false, loading: Task<Void, Never>?, stopping: Task<Void, Never>?

    func touch(_ url: URL, at: Double, volume: Float) {
        scratching = true
        stopping?.cancel(); loading?.cancel()
        groove.start(at)
        if !ready {
            ready = true
            let format = AVAudioFormat(standardFormatWithSampleRate: Groove.rate, channels: 1)!
            let node = Needle.source(groove, format)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = volume
        if !engine.isRunning { try? engine.start() }
        let from = max(0, at - 14)
        loading = Task { [groove] in if let s = await Samples.read(url, from: from, length: 28, rate: Groove.rate), !Task.isCancelled { groove.fill(s, from: from) } }
    }
    // Runs on the sound system's own thread, so it's kept apart from the rest
    nonisolated private static func source(_ groove: Groove, _ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, count, list in
            for b in UnsafeMutableAudioBufferListPointer(list) { if let p = b.mData?.assumingMemoryBound(to: Float.self) { groove.play(p, Int(count)) } }
            return noErr
        }
    }
    func move(_ to: Double) { groove.move(to) }
    func lift() {
        scratching = false
        loading?.cancel()
        stopping = Task { [weak self] in try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { self?.engine.stop() } }
    }
}

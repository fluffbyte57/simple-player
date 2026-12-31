import Accelerate
import AVFoundation

// Something that takes the voice out of a stretch of music. `edge` samples at both ends are only there to warm up.
protocol VoiceRemover: AnyObject, Sendable {
    var chunk: Int { get }
    var edge: Int { get }
    func run(_ sides: [[Float]]) throws -> [[Float]]
}
extension VoiceRemover { var step: Int { chunk - 2 * edge } }

// Apple's own voice isolation, part of iOS. It finds the voice, and what's left without it is the backing.
// It's made for speech, so some singing stays behind.
final class AppleVoice: VoiceRemover, @unchecked Sendable {
    let chunk = 300_000, edge = 22_050
    private static let kind = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    private var late: Int?                                  // its answer comes a little later than the question
    private let best: Bool, boost: Float

    init(boost: Float = 1.25) throws {
        guard AudioComponentFindNext(nil, [AppleVoice.kind]) != nil else { throw CocoaError(.featureUnsupported) }
        if #available(iOS 18.0, macOS 15.0, *) { best = true } else { best = false }
        self.boost = boost
    }

    func run(_ sides: [[Float]]) throws -> [[Float]] {
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), voice = AVAudioUnitEffect(audioComponentDescription: AppleVoice.kind)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!, longest = 6800, all = chunk + longest
        engine.attach(player); engine.attach(voice)
        AudioUnitSetParameter(voice.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, best ? 0 : 1, 0)
        AudioUnitSetParameter(voice.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
        engine.connect(player, to: voice, format: format); engine.connect(voice, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        defer { engine.stop() }
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(all)), let some = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024) else { throw CocoaError(.featureUnsupported) }
        input.frameLength = AVAudioFrameCount(all)
        for c in 0..<2 { let p = input.floatChannelData![c]; for i in 0..<all { p[i] = i < chunk ? sides[c][i] : 0 } }
        player.scheduleBuffer(input); player.play()
        var found = [[Float](), [Float]()]
        while found[0].count < all {
            guard try engine.renderOffline(1024, to: some) == .success, some.frameLength > 0 else { throw CocoaError(.featureUnsupported) }
            for c in 0..<2 { found[c] += UnsafeBufferPointer(start: some.floatChannelData![c], count: Int(some.frameLength)) }
        }
        let lag = late ?? delay(sides[0], found[0])
        return (0..<2).map { c in (0..<chunk).map { sides[c][$0] - boost * found[c][$0 + lag] } }
    }

    // Where the voice it found lines up best with the song
    private func delay(_ song: [Float], _ voice: [Float]) -> Int {
        let usual = best ? 5847 : 3370, n = 200_000, a = edge
        var top: Float = 0, at = usual
        var power: Float = 0, whole: Float = 0
        vDSP_svesq(Array(voice[a + usual..<a + usual + n]), 1, &power, vDSP_Length(n)); vDSP_svesq(Array(song[a..<a + n]), 1, &whole, vDSP_Length(n))
        guard power > whole * 0.02 else { return usual }      // nobody sings here; look again in the next piece
        song.withUnsafeBufferPointer { s in voice.withUnsafeBufferPointer { v in
            for l in stride(from: max(0, usual - 1500), to: usual + 900, by: 1) { var d: Float = 0; vDSP_dotpr(s.baseAddress! + a, 3, v.baseAddress! + a + l, 3, &d, vDSP_Length(n / 3)); if d > top { top = d; at = l } }
        } }
        if top > 0.3 * (power * whole).squareRoot() / 3 { late = at; return at }
        return usual
    }
}

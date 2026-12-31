import Accelerate
import CoreML

// Takes the voice out of music, 5.8 seconds at a time. The model (UVR MDX-Net, MIT licence) looks at a picture of the
// sound, so this turns sound into that picture and back. Everything stays on the phone.
final class Unmix: VoiceRemover, @unchecked Sendable {
    static let rate = 44100.0, hop = 1024, frames = 256
    let fft: Int, bins: Int
    var edge: Int { fft / 2 }                               // worked out worse, so neighbouring pieces overlap here
    let chunk = hop * (frames - 1)

    private let model: MLModel, forward: OpaquePointer, back: OpaquePointer
    private let window: [Float]
    private var weight: [Float]                             // how often the windows cover each sample

    init(_ url: URL, bins: Int = 3072, units: MLComputeUnits = .cpuAndNeuralEngine) throws {
        self.bins = bins; fft = bins * 2
        let c = MLModelConfiguration(); c.computeUnits = units                // not the graphics chip: that isn't allowed with the screen locked
        model = try MLModel(contentsOf: url, configuration: c)
        guard let f = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(fft), .FORWARD), let b = vDSP_DFT_zrop_CreateSetup(f, vDSP_Length(fft), .INVERSE) else { throw CocoaError(.featureUnsupported) }
        forward = f; back = b
        let n = fft
        window = (0..<n).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(n)) }
        weight = [Float](repeating: 0, count: chunk + n)
        for t in 0..<Unmix.frames { for i in 0..<n { weight[t * Unmix.hop + i] += window[i] * window[i] } }
    }
    deinit { vDSP_DFT_DestroySetup(back); vDSP_DFT_DestroySetup(forward) }

    // Left and right, each `chunk` samples long, go in; what the model makes of them comes out.
    func run(_ sides: [[Float]]) throws -> [[Float]] {
        let n = fft, half = bins, frames = Unmix.frames, hop = Unmix.hop
        let shape = [1, 4, NSNumber(value: half), NSNumber(value: frames)]
        var picture = [Float](repeating: 0, count: 4 * half * frames)
        var even = [Float](repeating: 0, count: half), odd = even, re = even, im = even, piece = [Float](repeating: 0, count: n)
        for s in 0..<2 {
            // The ends are mirrored, so the first and last window have something to look at
            let x = sides[s], pad = n / 2
            var y = [Float](repeating: 0, count: x.count + n)
            for i in 0..<pad { y[i] = x[pad - i]; y[pad + x.count + i] = x[x.count - 2 - i] }
            y.replaceSubrange(pad..<pad + x.count, with: x)
            for t in 0..<frames {
                y.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + t * hop, 1, window, 1, &piece, 1, vDSP_Length(n)) }
                for i in 0..<half { even[i] = piece[2 * i]; odd[i] = piece[2 * i + 1] }
                vDSP_DFT_Execute(forward, even, odd, &re, &im)
                im[0] = 0                                   // the very highest tone is packed in here; the model doesn't want it
                for k in 0..<half { picture[(s * 2 * half + k) * frames + t] = re[k] * 0.5; picture[((s * 2 + 1) * half + k) * frames + t] = im[k] * 0.5 }
            }
        }
        let input = try MLMultiArray(shape: shape, dataType: .float16)
        copy(&picture, input, toModel: true)
        let answer = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input": MLFeatureValue(multiArray: input)]))
        guard let output = answer.featureValue(for: "output")?.multiArrayValue else { throw CocoaError(.coderReadCorrupt) }
        copy(&picture, output, toModel: false)

        return (0..<2).map { s in
            var y = [Float](repeating: 0, count: chunk + n)
            for t in 0..<frames {
                for k in 0..<half { re[k] = picture[(s * 2 * half + k) * frames + t]; im[k] = picture[((s * 2 + 1) * half + k) * frames + t] }
                im[0] = 0
                vDSP_DFT_Execute(back, re, im, &even, &odd)
                for i in 0..<half { piece[2 * i] = even[i]; piece[2 * i + 1] = odd[i] }
                let at = t * hop
                for i in 0..<n { y[at + i] += piece[i] * window[i] }
            }
            let k = 1 / Float(n), pad = n / 2
            return (0..<chunk).map { y[pad + $0] * k / max(1e-6, weight[pad + $0]) }
        }
    }

    // The model works with half precision numbers, sometimes with gaps between the rows
    private func copy(_ picture: inout [Float], _ a: MLMultiArray, toModel: Bool) {
        let rows = 4 * bins, w = Unmix.frames, plane = a.strides[1].intValue, row = a.strides[2].intValue, bins = bins
        picture.withUnsafeMutableBytes { p in
            a.withUnsafeMutableBytes { q, _ in
                for r in 0..<rows {
                    var big = vImage_Buffer(data: p.baseAddress! + r * w * 4, height: 1, width: vImagePixelCount(w), rowBytes: w * 4)
                    var small = vImage_Buffer(data: q.baseAddress! + ((r / bins) * plane + (r % bins) * row) * 2, height: 1, width: vImagePixelCount(w), rowBytes: w * 2)
                    if toModel { vImageConvert_PlanarFtoPlanar16F(&big, &small, 0) } else { vImageConvert_Planar16FtoPlanarF(&small, &big, 0) }
                }
            }
        }
    }
}

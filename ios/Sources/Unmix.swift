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
    private var level: [Float] = []                         // what undoes that, ready to multiply with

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
        level = (0..<chunk).map { 1 / Float(n) / max(1e-6, weight[n / 2 + $0]) }
    }
    deinit { vDSP_DFT_DestroySetup(back); vDSP_DFT_DestroySetup(forward) }

    // Left and right, each `chunk` samples long, go in; what the model makes of them comes out.
    func run(_ sides: [[Float]]) throws -> [[Float]] {
        let shape = [1, 4, NSNumber(value: bins), NSNumber(value: Unmix.frames)]
        var picture = before(sides)
        let input = try MLMultiArray(shape: shape, dataType: .float16)
        copy(&picture, input, toModel: true)
        let answer = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input": MLFeatureValue(multiArray: input)]))
        guard let output = answer.featureValue(for: "output")?.multiArrayValue else { throw CocoaError(.coderReadCorrupt) }
        copy(&picture, output, toModel: false)
        return after(picture)
    }

    // Sound into a picture. Worked out row by row and turned around at the end, because jumping through memory is slow.
    func before(_ sides: [[Float]]) -> [Float] {
        let n = fft, half = bins, frames = Unmix.frames, hop = Unmix.hop, size = vDSP_Length(half)
        var picture = [Float](repeating: 0, count: 4 * half * frames), even = [Float](repeating: 0, count: half), odd = even, piece = [Float](repeating: 0, count: n), re = [Float](repeating: 0, count: half * frames), im = re, k: Float = 0.5
        for s in 0..<2 {
            // The ends are mirrored, so the first and last window have something to look at
            let x = sides[s], pad = n / 2
            var y = [Float](repeating: 0, count: x.count + n)
            for i in 0..<pad { y[i] = x[pad - i]; y[pad + x.count + i] = x[x.count - 2 - i] }
            y.replaceSubrange(pad..<pad + x.count, with: x)
            y.withUnsafeBufferPointer { y in re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in even.withUnsafeMutableBufferPointer { e in odd.withUnsafeMutableBufferPointer { o in piece.withUnsafeMutableBufferPointer { p in
                var two = DSPSplitComplex(realp: e.baseAddress!, imagp: o.baseAddress!)
                for t in 0..<frames {
                    vDSP_vmul(y.baseAddress! + t * hop, 1, window, 1, p.baseAddress!, 1, vDSP_Length(n))
                    p.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &two, 1, size) }
                    vDSP_DFT_Execute(forward, e.baseAddress!, o.baseAddress!, r.baseAddress! + t * half, m.baseAddress! + t * half)
                    m[t * half] = 0                         // the very highest tone is packed in here; the model doesn't want it
                }
            } } } } } }
            picture.withUnsafeMutableBufferPointer { q in
                for (j, part) in [re, im].enumerated() {
                    let to = q.baseAddress! + (s * 2 + j) * half * frames
                    vDSP_mtrans(part, 1, to, 1, size, vDSP_Length(frames)); vDSP_vsmul(to, 1, &k, to, 1, vDSP_Length(half * frames))
                }
            }
        }
        return picture
    }

    // And the picture back into sound
    func after(_ picture: [Float]) -> [[Float]] {
        let n = fft, half = bins, frames = Unmix.frames, hop = Unmix.hop, size = vDSP_Length(half)
        var re = [Float](repeating: 0, count: half * frames), im = re, even = [Float](repeating: 0, count: half), odd = even, piece = [Float](repeating: 0, count: n)
        return (0..<2).map { s in
            picture.withUnsafeBufferPointer { q in
                vDSP_mtrans(q.baseAddress! + s * 2 * half * frames, 1, &re, 1, vDSP_Length(frames), size)
                vDSP_mtrans(q.baseAddress! + (s * 2 + 1) * half * frames, 1, &im, 1, vDSP_Length(frames), size)
            }
            var y = [Float](repeating: 0, count: chunk + n), out = [Float](repeating: 0, count: chunk)
            y.withUnsafeMutableBufferPointer { y in re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in even.withUnsafeMutableBufferPointer { e in odd.withUnsafeMutableBufferPointer { o in piece.withUnsafeMutableBufferPointer { p in
                var two = DSPSplitComplex(realp: e.baseAddress!, imagp: o.baseAddress!)
                for t in 0..<frames {
                    m[t * half] = 0
                    vDSP_DFT_Execute(back, r.baseAddress! + t * half, m.baseAddress! + t * half, e.baseAddress!, o.baseAddress!)
                    p.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&two, 1, $0, 2, size) }
                    let at = y.baseAddress! + t * hop
                    vDSP_vma(p.baseAddress!, 1, window, 1, at, 1, at, 1, vDSP_Length(n))
                }
            } } } } } }
            y.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + n / 2, 1, level, 1, &out, 1, vDSP_Length(chunk)) }
            return out
        }
    }

    #if DEBUG
    // How it was done before: slow, but easy to trust. The self test compares the two.
    func beforeSlowly(_ sides: [[Float]]) -> [Float] {
        let n = fft, half = bins, frames = Unmix.frames, hop = Unmix.hop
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
        return picture
    }
    func afterSlowly(_ picture: [Float]) -> [[Float]] {
        let n = fft, half = bins, frames = Unmix.frames, hop = Unmix.hop
        var even = [Float](repeating: 0, count: half), odd = even, re = even, im = even, piece = [Float](repeating: 0, count: n)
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
    #endif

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

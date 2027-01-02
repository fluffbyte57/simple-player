import Accelerate
import CoreImage
import CoreML
import CoreMotion
import MetalKit
import SwiftUI
import Vision

// Covers with depth. A small model on the Neural Engine guesses how near everything in the picture is. Then the graphics
// chip looks at the picture from a little further left or right: near things move more than far ones, and what was
// hidden behind them is filled in from around it. Worked out once per cover, and only while the app is open.
enum Deep {
    static var on: Bool { UserDefaults.standard.object(forKey: "deep covers") as? Bool ?? true }
    static var wide: Bool { UserDefaults.standard.bool(forKey: "wide covers") }        // the lock screen carries on the picture instead of melting into colours
    static var alive: Bool { UserDefaults.standard.bool(forKey: "living covers") }      // water, sky and leaves move
    static var any: Bool { on || alive }
    static let side = 512

    // A picture with its depth, and the same picture without the things in front
    struct Layers { var color: CGImage, depth: [UInt8], plate: [UInt8], width: Int, height: Int, life: [UInt8]? = nil, solid: [UInt8] = [] }      // the plate has its own depth in the fourth number

    // MARK: How near is it?

    private static let lock = NSLock()
    private static var model: VNCoreMLModel?
    static func forget() { lock.lock(); model = nil; eyes = nil; lock.unlock() }
    private static let folder: URL = {
        let f = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("depth-2")
        try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("depth-1"))      // four times as big
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }()

    // Covers of the same album look the same, so the picture itself is the name
    static func name(_ c: CGImage) -> String {
        let b = bytes(c, 32, 32); var h: UInt64 = 14695981039346656037
        for x in b { h = (h ^ UInt64(x >> 2)) &* 1099511628211 }
        return String(h, radix: 36)
    }

    // 0 is far, 1 is near; `side` by `side`
    static func depth(_ c: CGImage) -> [Float]? {
        let file = folder.appendingPathComponent(name(c))
        if let d = take(file), d.count == side * side { return d.map { Float($0) / 255 } }
        lock.lock(); defer { lock.unlock() }
        if model == nil {
            let k = MLModelConfiguration(); k.computeUnits = .cpuAndNeuralEngine
            guard let u = Bundle.main.url(forResource: "depth", withExtension: "mlmodelc"), let m = try? MLModel(contentsOf: u, configuration: k) else { return nil }
            model = try? VNCoreMLModel(for: m)
        }
        guard let model else { return nil }
        let ask = VNCoreMLRequest(model: model); ask.imageCropAndScaleOption = .scaleFill
        guard (try? VNImageRequestHandler(cgImage: c).perform([ask])) != nil, let p = (ask.results?.first as? VNPixelBufferObservation)?.pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(p) else { return nil }
        let w = CVPixelBufferGetWidth(p), h = CVPixelBufferGetHeight(p), row = CVPixelBufferGetBytesPerRow(p)
        var raw = [Float](repeating: 0, count: w * h)
        switch CVPixelBufferGetPixelFormatType(p) {
        case kCVPixelFormatType_OneComponent16Half:
            raw.withUnsafeMutableBytes { r in
                var a = vImage_Buffer(data: base, height: UInt(h), width: UInt(w), rowBytes: row), b = vImage_Buffer(data: r.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4)
                vImageConvert_Planar16FtoPlanarF(&a, &b, 0)
            }
        case kCVPixelFormatType_OneComponent32Float: for y in 0..<h { let q = (base + y * row).assumingMemoryBound(to: Float.self); for x in 0..<w { raw[y * w + x] = q[x] } }
        case kCVPixelFormatType_OneComponent8: for y in 0..<h { let q = (base + y * row).assumingMemoryBound(to: UInt8.self); for x in 0..<w { raw[y * w + x] = Float(q[x]) / 255 } }
        default: return nil
        }
        // From the farthest to the nearest, without a few stray dots
        let sorted = raw.sorted(), lo = sorted[sorted.count / 50], hi = sorted[sorted.count - 1 - sorted.count / 50]
        guard hi - lo > 1e-4 else { return nil }
        var out = [Float](repeating: 0, count: side * side)
        raw.withUnsafeMutableBytes { r in out.withUnsafeMutableBytes { o in
            var a = vImage_Buffer(data: r.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4), b = vImage_Buffer(data: o.baseAddress!, height: UInt(side), width: UInt(side), rowBytes: side * 4)
            vImageScale_PlanarF(&a, &b, nil, vImage_Flags(kvImageHighQualityResampling))
        } }
        out = out.map { max(0, min(1, ($0 - lo) / (hi - lo))) }
        put(out.map { UInt8($0 * 255) }, file)
        return out
    }

    private static func put(_ b: [UInt8], _ f: URL) { try? (try? (Data(b) as NSData).compressed(using: .lzfse))?.write(to: f, options: .atomic) }
    private static func take(_ f: URL) -> Data? { (try? Data(contentsOf: f)).flatMap { try? ($0 as NSData).decompressed(using: .lzfse) as Data } }

    // MARK: What could move?

    private static var eyes: (model: VNCoreMLModel, kinds: [UInt8])?      // 1 water, 2 sky, 3 leaves, 0 stays still
    private static func kinds(_ m: MLModel) -> [UInt8] {
        func kind(_ n: String) -> UInt8 {
            let n = n.lowercased()
            if ["sea", "river", "water"].contains(where: { n.hasPrefix($0) }) && !n.hasPrefix("seat") { return 1 }
            if ["sky", "cloud", "fog"].contains(where: { n.hasPrefix($0) }) && !n.hasPrefix("skyscraper") && !n.hasPrefix("skateboard") { return 2 }
            return ["tree", "grass", "flower", "leaves", "bush", "plant", "potted plant", "branch", "moss"].contains { n.hasPrefix($0) } ? 3 : 0
        }
        // The names are inside the model. If they aren't, these are the numbers they have.
        if let t = (m.modelDescription.metadata[.creatorDefinedKey] as? [String: String])?["com.apple.coreml.model.preview.params"]?.data(using: .utf8), let names = (try? JSONSerialization.jsonObject(with: t) as? [String: Any])?["labels"] as? [String], names.count > 150 { return names.map(kind) }
        var k = [UInt8](repeating: 0, count: 256); for i in [148, 155, 178] { k[i] = 1 }; k[187] = 2; for i in [64, 119, 184, 193] { k[i] = 3 }
        return k
    }
    private(set) static var lastSeen: [Int] = [0, 0, 0, 0]  // how many dots of each, for the self test

    // Red is water, green is sky, blue is leaves; soft at the edges. Nil when there's hardly anything to move.
    static func life(_ c: CGImage, _ h: Int = side) -> [UInt8]? {
        let file = folder.appendingPathComponent(name(c) + "-life2")
        if let d = take(file) { return d.count == side * h * 4 ? [UInt8](d) : nil }
        lock.lock(); defer { lock.unlock() }
        if eyes == nil {
            let k = MLModelConfiguration(); k.computeUnits = .cpuAndNeuralEngine
            guard let u = Bundle.main.url(forResource: "parts", withExtension: "mlmodelc"), let m = try? MLModel(contentsOf: u, configuration: k), let v = try? VNCoreMLModel(for: m) else { return nil }
            eyes = (v, kinds(m))
        }
        guard let eyes else { return nil }
        let ask = VNCoreMLRequest(model: eyes.model); ask.imageCropAndScaleOption = .scaleFill
        guard (try? VNImageRequestHandler(cgImage: c).perform([ask])) != nil, let a = (ask.results?.first as? VNCoreMLFeatureValueObservation)?.featureValue.multiArrayValue, a.shape.count >= 2 else { return nil }
        let rows = a.shape[a.shape.count - 2].intValue, cols = a.shape[a.shape.count - 1].intValue, down = a.strides[a.strides.count - 2].intValue, right = a.strides[a.strides.count - 1].intValue
        guard rows > 32, cols > 32, a.dataType == .int32 else { return nil }
        var part = [[Float]](repeating: [Float](repeating: 0, count: rows * cols), count: 3), count = [0, 0, 0, 0]
        let p = a.dataPointer.assumingMemoryBound(to: Int32.self)
        for y in 0..<rows { for x in 0..<cols { let i = Int(p[y * down + x * right]), k = eyes.kinds.indices.contains(i) ? Int(eyes.kinds[i]) : 0; count[k] += 1; if k > 0 { part[k - 1][y * cols + x] = 1 } } }
        lastSeen = count
        if count[1] > 0 { part[0] = byColor(c, part, cols, rows) }
        guard count[1] + count[2] + count[3] > rows * cols / 50 else { put([0], file); return nil }
        var out = [UInt8](repeating: 0, count: side * h * 4)
        for k in 0..<3 where count[k + 1] > 0 {
            // A little smaller than what was found, then soft, so nothing that should stay still is pulled along
            let inner = k == 0 ? part[k] : spread(part[k], cols, rows, 3, near: false), n = k == 0 ? 7 : 13; var big = [Float](repeating: 0, count: side * h), soft = big, src = inner
            src.withUnsafeMutableBytes { r in big.withUnsafeMutableBytes { o in soft.withUnsafeMutableBytes { s in
                var i = vImage_Buffer(data: r.baseAddress!, height: UInt(rows), width: UInt(cols), rowBytes: cols * 4), b = vImage_Buffer(data: o.baseAddress!, height: UInt(h), width: UInt(side), rowBytes: side * 4), e = vImage_Buffer(data: s.baseAddress!, height: UInt(h), width: UInt(side), rowBytes: side * 4)
                vImageScale_PlanarF(&i, &b, nil, vImage_Flags(kvImageNoFlags)); let box = [Float](repeating: 1 / Float(n), count: n)
                vImageSepConvolve_PlanarF(&b, &e, nil, 0, 0, box, UInt32(n), box, UInt32(n), 0, 0, vImage_Flags(kvImageEdgeExtend))
            } } }
            for i in 0..<side * h { out[i * 4 + k] = UInt8(max(0, min(1, soft[i])) * 255) }
        }
        put(out, file)
        return out
    }

    // The model only knows roughly where the water is. So the picture itself is asked: which colours does its water have,
    // and which ones do the trees, rocks and boats have? A dot has to fit in colour, too. Small gaps in the water that have
    // the right colour are added.
    private static func byColor(_ c: CGImage, _ part: [[Float]], _ w: Int, _ h: Int) -> [Float] {
        let px = bytes(c, w, h), n = w * h, water = part[0], sure = spread(water, w, h, 6, near: false), about = spread(water, w, h, 12, near: true), bins = 14
        func bin(_ i: Int) -> (Int, Int, Int) { (Int(px[i * 4]) * bins / 256, Int(px[i * 4 + 1]) * bins / 256, Int(px[i * 4 + 2]) * bins / 256) }
        var yes = [Float](repeating: 0, count: bins * bins * bins), no = yes, all: (Float, Float) = (0, 0)
        for i in 0..<n {
            let (r, g, b) = bin(i), k = (r * bins + g) * bins + b
            if sure[i] > 0 { yes[k] += 1; all.0 += 1 } else if water[i] == 0, part[1][i] == 0 { no[k] += 1; all.1 += 1 }       // the sky may have the same colours, that's fine
        }
        guard all.0 > 200, all.1 > 200 else { return spread(water, w, h, 3, near: false) }
        // Neighbouring colours count a little, so there are no gaps between the shades
        func soft(_ a: [Float]) -> [Float] {
            var out = a
            for r in 0..<bins { for g in 0..<bins { for b in 0..<bins { var s: Float = 0
                for (x, y, z) in [(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)] { let p = r + x, q = g + y, t = b + z; if p >= 0, q >= 0, t >= 0, p < bins, q < bins, t < bins { s += a[(p * bins + q) * bins + t] } }
                out[(r * bins + g) * bins + b] += s * 0.35 } } }
            return out
        }
        let y = soft(yes), o = soft(no)
        var fit = [Float](repeating: 0, count: n)
        for i in 0..<n where about[i] > 0 && part[1][i] == 0 && part[2][i] == 0 {
            let (r, g, b) = bin(i), k = (r * bins + g) * bins + b, a = (y[k] + 0.5) / all.0, z = (o[k] + 0.5) / all.1, p = a / (a + z)
            fit[i] = water[i] > 0 ? max(0, min(1, (p - 0.22) / 0.2)) : max(0, min(1, (p - 0.6) / 0.2))
        }
        // Single dots follow the ones around them
        var calm = fit, src = fit; let box = [Float](repeating: 1 / 5, count: 5)
        src.withUnsafeMutableBytes { r in calm.withUnsafeMutableBytes { o in
            var i = vImage_Buffer(data: r.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4), e = vImage_Buffer(data: o.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4)
            vImageSepConvolve_PlanarF(&i, &e, nil, 0, 0, box, 5, box, 5, 0, 0, vImage_Flags(kvImageEdgeExtend))
        } }
        return calm.map { max(0, min(1, ($0 - 0.45) / 0.3)) }
    }

    // What's near isn't sky, even if it was taken for it. A wide margin, because the sky moves past it.
    private static func skyOnly(_ life: [UInt8], _ depth: [UInt8]) -> [UInt8] {
        var out = life, h = life.count / 4 / side; h = max(1, h)
        let near = spread(depth.map { Float($0) / 255 }, side, h, 5, near: true)
        for i in 0..<side * h where life[i * 4 + 1] > 0 { out[i * 4 + 1] = UInt8(Float(life[i * 4 + 1]) * max(0, min(1, 1 - (near[i] - 0.1) / 0.12))) }
        return out
    }

    // MARK: Taking the picture apart

    static func bytes(_ c: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: w * h * 4)
        guard let k = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return b }
        k.interpolationQuality = .high; k.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h))
        return b
    }

    private static func spread(_ d: [Float], _ w: Int, _ h: Int, _ r: Int, up: Int? = nil, near: Bool) -> [Float] {
        var d = d, out = d; let k = UInt(r * 2 + 1), v = UInt((up ?? r) * 2 + 1)
        d.withUnsafeMutableBytes { a in out.withUnsafeMutableBytes { b in
            var x = vImage_Buffer(data: a.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4), y = vImage_Buffer(data: b.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4)
            if near { vImageMax_PlanarF(&x, &y, nil, 0, 0, v, k, vImage_Flags(kvImageEdgeExtend)) } else { vImageMin_PlanarF(&x, &y, nil, 0, 0, v, k, vImage_Flags(kvImageEdgeExtend)) }
        } }
        return out
    }

    static var behind = true, blend = true, gaps = true                  // the self test turns them off to compare
    #if DEBUG
    static var holes: [Bool] = []
    #endif

    private static func soft(_ a: [Float], _ w: Int, _ h: Int) -> [Float] {
        var a = a, out = a; let box = [Float](repeating: 1 / 13, count: 13)
        a.withUnsafeMutableBytes { p in out.withUnsafeMutableBytes { q in
            var i = vImage_Buffer(data: p.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4), e = vImage_Buffer(data: q.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w * 4)
            vImageSepConvolve_PlanarF(&i, &e, nil, 0, 0, box, 13, box, 13, 0, 0, vImage_Flags(kvImageEdgeExtend))
        } }
        return out
    }

    // No seams where something was uncovered. Brightness and colour flow in from what's really around the spot, like a skin
    // stretched over it. Only the fine texture of the filled-in piece goes on top, and never rougher than the background
    // next to it is: a smooth glow stays smooth, water keeps its waves. So a piece that doesn't fit can't show its edges.
    private static func seamless(_ filled: [SIMD4<Float>], _ px: [UInt8], _ k: [Float], _ near: [Float], _ w: Int, _ h: Int) -> [SIMD4<Float>] {
        let n = w * h, holes = (0..<n).filter { k[$0] == 0 }
        guard !holes.isEmpty else { return filled }
        // The skin: every spot becomes the average of its neighbours, as long as they're behind as well
        var smooth = filled
        smooth.withUnsafeMutableBufferPointer { s in
            for round in 0..<34 {
                for z in 0..<holes.count {
                    let i = holes[round % 2 == 0 ? z : holes.count - 1 - z], x = i % w, back = min(near[i] - 0.05, filled[i].w / 255 + 0.1); var sum = SIMD4<Float>.zero, c: Float = 0
                    if x > 0, k[i - 1] == 0 || near[i - 1] < back { sum += s[i - 1]; c += 1 }
                    if x < w - 1, k[i + 1] == 0 || near[i + 1] < back { sum += s[i + 1]; c += 1 }
                    if i >= w, k[i - w] == 0 || near[i - w] < back { sum += s[i - w]; c += 1 }
                    if i < n - w, k[i + w] == 0 || near[i + w] < back { sum += s[i + w]; c += 1 }
                    if c > 0 { s[i] = sum / c }
                }
            }
        }
        // Texture is what's left when the soft version is taken away
        var fine = [[Float]](), rough = [SIMD4<Float>](repeating: .zero, count: n), kr = [Float](repeating: 0, count: n)
        for c in 0..<3 {
            var all = [Float](repeating: 0, count: n)
            for i in 0..<n { all[i] = k[i] == 0 ? filled[i][c] : Float(px[i * 4 + c]) }
            let low = soft(all, w, h); fine.append(zip(all, low).map { $0 - $1 })
        }
        // How rough is the real background? Not measured right next to a hole, where the edge itself would count.
        var mark = [Float](repeating: 0, count: n); for i in holes { mark[i] = 1 }
        let close = spread(mark, w, h, 7, near: true)
        for i in 0..<n where k[i] > 0 {
            if close[i] > 0 { continue }
            let a = fine[0][i], b = fine[1][i], c = fine[2][i], e = (a * a + b * b + c * c) / 3
            kr[i] = k[i]; rough[i] = SIMD4<Float>(repeating: e) * k[i]
        }
        let level = fill(rough, kr, w, h)
        var out = filled
        for i in holes {
            let most = 1.5 * max(0, level[i].x).squareRoot() + 1
            let d = SIMD4<Float>(fine[0][i], fine[1][i], fine[2][i], 0), big = max(abs(d.x), max(abs(d.y), abs(d.z)))
            out[i] = smooth[i] + d * (big > most ? most / big : 1)
        }
        return out
    }

    static func layers(_ color: CGImage, _ depth: [Float], width w: Int = side, height h: Int = side) -> Layers {
        let px = bytes(color, w, h), calm = drawn(px)
        // Gaps in thin things like towers and branches are closed, so they move as one. Then everything in front gets a
        // slightly wider outline, so its edge isn't left behind. In a drawing there's hardly any depth to find.
        let whole = spread(spread(depth, w, h, 7, near: true), w, h, 7, near: false), near = spread(whole, w, h, gaps ? 3 : 2, near: true).map { 0.4 + ($0 - 0.4) * (1 - calm) }, far = spread(near, w, h, 48, up: 5, near: false)
        // Mostly to the sides, because that's where it moves. Water or a floor gets further away upwards, and compared with
        // that it would look like something in front.
        // But what you see through those gaps is still background, and it has to stay there. `solid` says what really is in
        // front, `real` how far away things are without the gaps being closed.
        var real = near, solid = [UInt8](repeating: 255, count: w * h)
        if gaps {
            let one = spread(depth, w, h, 2, near: true), two = spread(depth, w, h, 3, near: true)
            // What the background would look like there, from what's around
            var c = [SIMD4<Float>](repeating: .zero, count: w * h), k = [Float](repeating: 0, count: w * h)
            for i in 0..<w * h where near[i] - far[i] <= 0.1 { let u = 1 - near[i], e = 0.002 + u * u * u * u; k[i] = e; c[i] = SIMD4<Float>(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2]), 0) * e }
            let guess = fill(c, k, w, h)
            // Thin struts and ropes are easily missed. But they have another colour than what's behind them, and than what's
            // right next to them. A glow or smoke only has the first.
            var around = [[Float]](), tone = [Float](repeating: 0, count: w * h)
            for c in 0..<3 { for i in 0..<w * h { tone[i] = Float(px[i * 4 + c]) }; around.append(soft(tone, w, h)) }
            var odd = [Float](repeating: 0, count: w * h)
            for i in 0..<w * h where near[i] - far[i] > 0.1 {
                let r = abs(Float(px[i * 4]) - guess[i].x), g = abs(Float(px[i * 4 + 1]) - guess[i].y), b = abs(Float(px[i * 4 + 2]) - guess[i].z)
                let r2 = abs(Float(px[i * 4]) - around[0][i]), g2 = abs(Float(px[i * 4 + 1]) - around[1][i]), b2 = abs(Float(px[i * 4 + 2]) - around[2][i])
                odd[i] = max(0, min(1, (max(r, max(g, b)) - 26) / 26)) * max(0, min(1, (max(r2, max(g2, b2)) - 12) / 14))
            }
            odd = spread(odd, w, h, 1, near: true)
            for i in 0..<w * h {
                real[i] = min(near[i], 0.4 + (two[i] - 0.4) * (1 - calm))
                let step = near[i] - far[i]; guard step > 0.1 else { continue }
                let x = ((0.4 + (one[i] - 0.4) * (1 - calm)) - far[i]) / step; var a = max(0, min(1, (x - 0.35) / 0.3))
                if odd[i] > a { a = odd[i] }
                if odd[i] > 0.5 { real[i] = near[i] }
                solid[i] = UInt8(a * a * (3 - 2 * a) * 255)
            }
        }
        // What's in front is cut out. Far pixels count most when the holes are filled.
        var c = [SIMD4<Float>](repeating: .zero, count: w * h), k = [Float](repeating: 0, count: w * h)
        for i in 0..<w * h {
            let v = SIMD4<Float>(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2]), real[i] * 255)
            let hole = near[i] - far[i] > 0.1 && real[i] - far[i] > 0.5 * (near[i] - far[i]), u = 1 - real[i]
            k[i] = hole ? 0 : 0.002 + u * u * u * u; c[i] = v * k[i]
        }
        var filled = fill(c, k, w, h)
        // Smooth colours look like a smear on water or grass. So every hidden dot takes over what's directly behind the edge of
        // the thing that hides it, left or right, as a mirror image: behind the cup is the spoon, and behind the spoon the
        // table. Mostly from the closer side. Where there's nothing, the smooth colour stays.
        if behind {
            let reach = 60, source = filled
            real.withUnsafeBufferPointer { near in
                for y in 0..<h {
                    let row = y * w
                    for x in 0..<w where k[row + x] == 0 {
                        var sum = SIMD4<Float>.zero, all: Float = 0
                        for way in [-1, 1] {
                            var limit = near[row + x] - 0.1, j = x + way, found = -1, wide = 0, strip = (at: -1, wide: 0)
                            func far(_ j: Int) -> Int { abs(j - x) }
                            while j >= 0, j < w, far(j) <= reach {
                                if near[row + j] >= limit { j += way; continue }
                                // Down the slope to where it gets flat
                                var n = 0; while n < 10, j + way * 2 >= 0, j + way * 2 < w, near[row + j + way * 2] < near[row + j] - 0.02 { j += way; n += 1 }
                                // How wide is what's there? A narrow strip belongs to the thing itself, or is a rope: look further back
                                let there = near[row + j]; var m = j; wide = 0
                                while m >= 0, m < w, wide < 64, abs(near[row + m] - there) <= 0.1 { m += way; wide += 1 }
                                if wide >= 14 || m < 0 || m >= w { found = j; break }
                                if wide > strip.wide { strip = (j, wide) }
                                limit = there - 0.06; j = m
                            }
                            if found < 0, strip.wide >= 3 { found = strip.at; wide = strip.wide }
                            guard found >= 0, wide > 0 else { continue }
                            // Back and forth, like between two mirrors
                            let d = far(found), t = (d - 1) % (2 * wide), m = found + way * (t < wide ? t : 2 * wide - 1 - t)
                            let i = (row + m) * 4, g = 1 / Float(d * d * d)
                            let v = SIMD4<Float>(Float(px[i]), Float(px[i + 1]), Float(px[i + 2]), near[row + m] * 255)
                            sum += v * g; all += g
                        }
                        filled[row + x] = all > 0 ? sum / all : source[row + x]
                    }
                }
            }
        } else {
        for y in 0..<h {
                let row = y * w; var x = 0
                while x < w {
                    if k[row + x] > 0 { x += 1; continue }
                    var e = x; while e < w, k[row + e] == 0 { e += 1 }
                    for i in x..<e {
                        var sum = SIMD4<Float>.zero, all: Float = 0
                        for (j, d) in [(2 * x - 1 - i, i - x + 1), (2 * e - 1 - i, e - i)] where j >= 0 && j < w && k[row + j] > 0 {
                            let f = k[row + j] / Float(d), g = f * f * f
                            sum += c[row + j] / k[row + j] * g; all += g
                        }
                        if all > 1e-20 { let deep = filled[row + i].w; filled[row + i] = sum / all; filled[row + i].w = deep }
                    }
                    x = e
                }
            }
        }
        if blend { filled = seamless(filled, px, k, real, w, h) }
        #if DEBUG
        holes = k.map { $0 == 0 }
        #endif
        var plate = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<w * h {
            let v = k[i] == 0 ? filled[i] : SIMD4<Float>(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2]), real[i] * 255)
            for j in 0..<4 { plate[i * 4 + j] = UInt8(max(0, min(255, v[j]))) }
        }
        return Layers(color: color, depth: near.map { UInt8($0 * 255) }, plate: plate, width: w, height: h, solid: solid)
    }

    // Is it a drawing, with a handful of plain colours? 0 is a photo. The model sees depth in those, too, but it isn't there.
    static func drawn(_ px: [UInt8]) -> Float {
        var count: [Int: Int] = [:]; let n = px.count / 4
        for i in stride(from: 0, to: n, by: 3) { count[Int(px[i * 4] >> 2) << 12 | Int(px[i * 4 + 1] >> 2) << 6 | Int(px[i * 4 + 2] >> 2), default: 0] += 1 }
        let most = Float(count.values.sorted(by: >).prefix(6).reduce(0, +)) / Float(max(1, (n + 2) / 3)), x = max(0, min(1, (most - 0.78) / 0.16))
        return x * x * (3 - 2 * x) * 0.9
    }

    // Fills holes from around them: smaller and smaller pictures until there's no hole left, then back up
    private static func fill(_ c: [SIMD4<Float>], _ k: [Float], _ w: Int, _ h: Int) -> [SIMD4<Float>] {
        if w <= 2 || h <= 2 { return zip(c, k).map { $1 > 0 ? $0 / $1 : .zero } }
        let a = (w + 1) / 2, b = (h + 1) / 2
        var c2 = [SIMD4<Float>](repeating: .zero, count: a * b), k2 = [Float](repeating: 0, count: a * b)
        for y in 0..<h { for x in 0..<w { let i = y * w + x, j = (y / 2) * a + x / 2; c2[j] += c[i]; k2[j] += k[i] } }
        let small = fill(c2, k2, a, b)
        var out = [SIMD4<Float>](repeating: .zero, count: w * h)
        for y in 0..<h {
            let v = max(0, (Float(y) - 0.5) / 2), y0 = min(b - 1, Int(v)), y1 = min(b - 1, y0 + 1), t = v - Float(y0)
            for x in 0..<w {
                let i = y * w + x
                if k[i] > 0 { out[i] = c[i] / k[i]; continue }
                let u = max(0, (Float(x) - 0.5) / 2), x0 = min(a - 1, Int(u)), x1 = min(a - 1, x0 + 1), s = u - Float(x0)
                let top = small[y0 * a + x0] * (1 - s) + small[y0 * a + x1] * s, low = small[y1 * a + x0] * (1 - s) + small[y1 * a + x1] * s
                out[i] = top * (1 - t) + low * t
            }
        }
        return out
    }

    static func make(_ cover: UIImage) -> Layers? {
        guard let c = flat(cover, 1024), let d = depth(c) else { return nil }
        var l = layers(c, d); if alive { l.life = life(c).map { skyOnly($0, l.depth) } }
        return l
    }
    // Square and not bigger than needed
    static func flat(_ i: UIImage, _ most: Int) -> CGImage? {
        guard let c = i.cgImage else { return nil }
        let n = min(most, max(c.width, c.height)), k = Double(n) / Double(min(c.width, c.height)), w = Double(c.width) * k, h = Double(c.height) * k
        guard let x = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        x.interpolationQuality = .high; x.draw(c, in: CGRect(x: (Double(n) - w) / 2, y: (Double(n) - h) / 2, width: w, height: h))
        return x.makeImage()
    }

    // MARK: A taller picture

    // A model that fills holes in pictures invents what goes on above and below the cover. It sees the cover and an empty
    // strip, once for the top and once for the bottom. It's big, so it's only in memory while it works.
    private static func tallFile(_ c: CGImage) -> URL { folder.appendingPathComponent(name(c) + "-tall4.jpg") }
    static func known(_ cover: UIImage) -> Bool { flat(cover, 1024).map { FileManager.default.fileExists(atPath: tallFile($0).path) } ?? false }
    private static let drawing = NSLock()
    static func invent(_ c: CGImage, _ w: Int, _ h: Int) -> CGImage? {
        drawing.lock(); defer { drawing.unlock() }
        let file = tallFile(c)
        if let i = UIImage(contentsOfFile: file.path)?.cgImage { return i }
        guard !Steady.away, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return nil }
        let n = 800, all = n * h / w, gap = (all - n) / 2, k = MLModelConfiguration(); k.computeUnits = .all
        guard let u = Bundle.main.url(forResource: "fill", withExtension: "mlmodelc"), let m = try? MLModel(contentsOf: u, configuration: k), let start = mirrored(c, n, all) else { return nil }
        func canvas(_ gray: Bool, _ w: Int, _ h: Int) -> CGContext? { CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(), bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue) }
        guard let out = canvas(false, n, all) else { return nil }
        // At the very edge of a picture the model makes grey smudges. So it gets a soft rim there to work towards.
        let light = CIContext(), whole = CGRect(x: 0, y: 0, width: n, height: all), rim = 26
        // It's the last rows of the cover, drawn out and blurred: a mirror image would leave ghosts of what's in the picture.
        guard let middle = start.cropping(to: CGRect(x: 0, y: gap + 12, width: n, height: n - 24)),
              let soft = light.createCGImage(CIImage(cgImage: middle).transformed(by: CGAffineTransform(translationX: 0, y: CGFloat(gap + 12))).clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: 60, kCIInputAngleKey: 0]).applyingGaussianBlur(sigma: 12).cropped(to: whole), from: whole) else { return nil }
        out.draw(start, in: whole); out.saveGState(); out.clip(to: [CGRect(x: 0, y: 0, width: n, height: rim), CGRect(x: 0, y: all - rim, width: n, height: rim)]); out.draw(soft, in: whole); out.restoreGState()
        guard let begin = out.makeImage() else { return nil }
        for top in [true, false] {
            // What the model sees: a square with the cover and the strip. Rows are counted from the top here.
            guard let part = begin.cropping(to: CGRect(x: 0, y: top ? 0 : all - n, width: n, height: n)), let hole = canvas(true, n, n) else { return nil }
            hole.setFillColor(gray: 0, alpha: 1); hole.fill(CGRect(x: 0, y: 0, width: n, height: n)); hole.setFillColor(gray: 1, alpha: 1)
            hole.fill(CGRect(x: 0, y: top ? n - gap - 3 : rim, width: n, height: gap + 3 - rim))                    // three rows of the cover too, for the seam
            guard let mask = hole.makeImage(), let i = try? MLFeatureValue(cgImage: part, pixelsWide: n, pixelsHigh: n, pixelFormatType: kCVPixelFormatType_32BGRA, options: nil), let q = try? MLFeatureValue(cgImage: mask, pixelsWide: n, pixelsHigh: n, pixelFormatType: kCVPixelFormatType_OneComponent8, options: nil),
                  let answer = try? m.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": i, "mask": q])), let p = answer.featureValue(for: "output")?.imageBufferValue, let made = light.createCGImage(CIImage(cvPixelBuffer: p), from: CGRect(x: 0, y: 0, width: n, height: n)) else { return nil }
            out.saveGState(); out.clip(to: CGRect(x: 0, y: top ? all - gap - 3 : rim, width: n, height: gap + 3 - rim)); out.draw(made, in: CGRect(x: 0, y: top ? all - n : 0, width: n, height: n)); out.restoreGState()
        }
        // And from the rim inwards the colours of the cover come in gently, so nothing foreign stays at the ends
        if let m = canvas(true, 4, all) {
            let H = CGFloat(all), a = CGFloat(rim) / H, b = CGFloat(gap) * 0.62 / H, g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: [1, 0.8, 0, 0, 0.8, 1].map { CGColor(gray: $0, alpha: 1) } as CFArray, locations: [0, a, b, 1 - b, 1 - a, 1])!
            m.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
            if let k = m.makeImage() { out.saveGState(); out.clip(to: whole, mask: k); out.draw(soft, in: whole); out.restoreGState() }
        }
        guard let r = out.makeImage() else { return nil }
        try? UIImage(cgImage: r).jpegData(compressionQuality: 0.93)?.write(to: file, options: .atomic)
        return r
    }

    // The cover goes on above and below as its own mirror image. For when nothing was invented yet.
    private static func mirrored(_ c: CGImage, _ w: Int, _ h: Int) -> CGImage? {
        guard let x = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let n = Double(w), gap = Double(h - w) / 2
        x.interpolationQuality = .high
        x.draw(c, in: CGRect(x: 0, y: gap, width: n, height: n))
        for (edge, clip) in [(gap, CGRect(x: 0, y: 0, width: n, height: gap)), (gap + n, CGRect(x: 0, y: gap + n, width: n, height: gap))] {
            x.saveGState(); x.clip(to: clip); x.translateBy(x: 0, y: edge * 2); x.scaleBy(x: 1, y: -1); x.draw(c, in: CGRect(x: 0, y: gap, width: n, height: n)); x.restoreGState()
        }
        return x.makeImage()
    }

    // The tall picture, softer and softer the further it gets from the cover
    static func expand(_ c: CGImage, _ w: Int, _ h: Int) -> CGImage? {
        let n = Double(w), H = Double(h), gap = (H - n) / 2, all = CGRect(x: 0, y: 0, width: w, height: h), real = invent(c, w, h)
        guard let x = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let base = real ?? mirrored(c, w, h) else { return nil }
        x.interpolationQuality = .high; x.draw(base, in: all)
        if real != nil { x.draw(c, in: CGRect(x: 0, y: gap + 3, width: n, height: n - 6)) }       // the cover itself stays as sharp as it was
        guard let sharp = x.makeImage(), let m = CGContext(data: nil, width: 8, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        // Where it's soft: fully at the ends, not at all in the middle. A mirror image needs more of it than a real one.
        let at = [0, gap * 0.55, gap, gap + n * 0.1].map { CGFloat($0 / H) }, most = real == nil ? [1, 0.6, 0.22, 0] : [1, 0.42, 0.08, 0]
        let soft = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: (most + most.reversed()).map { CGColor(gray: $0, alpha: 1) } as CFArray, locations: at + at.reversed().map { 1 - $0 })!
        m.drawLinearGradient(soft, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        guard let mask = m.makeImage() else { return nil }
        let out = CIImage(cgImage: sharp).clampedToExtent().applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": CIImage(cgImage: mask).transformed(by: CGAffineTransform(scaleX: n / 8, y: 1)).clampedToExtent(), kCIInputRadiusKey: n * (real == nil ? 0.05 : 0.035)]).cropped(to: all)
        return CIContext(options: [.useSoftwareRenderer: Steady.away]).createCGImage(out, from: all) ?? sharp
    }
    static func makeWide(_ tall: CGImage) -> Layers? {
        guard let d = depth(tall) else { return nil }
        let h = side * tall.height / tall.width
        var big = [Float](repeating: 0, count: side * h), d2 = d
        d2.withUnsafeMutableBytes { r in big.withUnsafeMutableBytes { o in
            var a = vImage_Buffer(data: r.baseAddress!, height: UInt(side), width: UInt(side), rowBytes: side * 4), b = vImage_Buffer(data: o.baseAddress!, height: UInt(h), width: UInt(side), rowBytes: side * 4)
            vImageScale_PlanarF(&a, &b, nil, vImage_Flags(kvImageHighQualityResampling))
        } }
        var l = layers(tall, big.map { max(0, min(1, $0)) }, width: side, height: h); if alive { l.life = life(tall, h).map { skyOnly($0, l.depth) } }
        return l
    }
}

// MARK: Looking at it from the side

final class Space {
    static let shared = Space()
    static let zoom: Float = 1.1                            // a little closer, so the border never shows
    let device: MTLDevice, queue: MTLCommandQueue, pipe: MTLRenderPipelineState, lockPipe: MTLRenderPipelineState
    private var textures: CVMetalTextureCache?

    struct Scene { let color: MTLTexture, depth: MTLTexture, plate: MTLTexture, life: MTLTexture, lives: Bool }
    private struct Look { var shift: SIMD2<Float>, zoom: Float, focus: Float, push: Float, time: Float, lives: Float, least: Float }
    static var least: Float = 4                             // the self test turns it up to compare

    private init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let l = try? d.makeLibrary(source: Space.code, options: nil) else { return nil }
        let p = MTLRenderPipelineDescriptor(); p.vertexFunction = l.makeFunction(name: "corner"); p.fragmentFunction = l.makeFunction(name: "look"); p.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let s = try? d.makeRenderPipelineState(descriptor: p) else { return nil }
        p.fragmentFunction = l.makeFunction(name: "lockscreen")
        guard let t = try? d.makeRenderPipelineState(descriptor: p) else { return nil }
        device = d; queue = q; pipe = s; lockPipe = t
        CVMetalTextureCacheCreate(nil, nil, d, nil, &textures)
    }

    // For every dot on the screen a line of sight goes into the picture, from near to far, until it meets something.
    // If it slips in behind the edge of something near, it sees what was filled in there.
    private static let code = """
    #include <metal_stdlib>
    using namespace metal;
    struct Dot { float4 at [[position]]; float2 uv; };
    struct Look { float2 shift; float zoom; float focus; float push; float time; float lives; float least; };
    vertex Dot corner(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); Dot d; d.at = float4(p * 2 - 1, 0, 1); d.uv = float2(p.x, 1 - p.y); return d; }
    // Movement for what can move. `time` goes from 0 to 1 and everything is back where it began.
    float3 alive(float2 q, float near, float time, texture2d<float> color, texture2d<float> life) {
        constexpr sampler s(filter::linear, address::mirrored_repeat);
        const float R = 6.2831853;
        float3 m = life.sample(s, q).rgb, c = color.sample(s, q).rgb;
        if (m.r + m.g + m.b < 0.02) return c;
        float2 o = 0;
        if (m.r > 0.01) {                                       // water: waves, small in the distance and bigger up close
            float k = mix(230.0, 80.0, near), a = m.r * (0.35 + near);
            o.x += a * 0.0042 * (sin(q.y * k + q.x * 7 - R * 3 * time) + 0.6 * sin(q.y * k * 0.61 - q.x * 13 - R * 2 * time + 1.3));
            o.y += a * 0.0026 * sin(q.y * k * 0.8 + q.x * 11 - R * 4 * time + 0.7);
        }
        if (m.b > 0.01) {                                       // leaves: only a breath of wind, trees have to stand
            float w = q.x * 9 + q.y * 5 + 1.7 * sin(q.y * 17) + 1.3 * sin(q.x * 23 + q.y * 9), g = 0.65 + 0.35 * sin(R * time - q.x * 4);
            o += m.b * g * float2(0.0013, 0.0004) * (sin(R * 2 * time - w) + 0.45 * sin(R * 3 * time - w * 1.9));
            o += m.b * 0.0004 * float2(sin(R * 9 * time + q.y * 190 + q.x * 60), cos(R * 8 * time + q.x * 170));
        }
        c = color.sample(s, q + o).rgb;
        if (m.r > 0.01) c *= 1 + m.r * 0.10 * sin(q.y * 150 + q.x * 31 - R * 3 * time) * smoothstep(0.25, 0.8, max(c.r, max(c.g, c.b)));       // glitter
        if (m.g > 0.01) {                                       // sky: two copies drift along and take turns
            float3 sum = 0; float all = 0;
            for (int i = 0; i < 2; i++) {
                float f = fract(time + i * 0.5), w = 1 - abs(2 * f - 1);
                float2 p = q + float2((f - 0.5) * 0.11, 0.006 * sin(q.x * 9 + R * f));
                w *= smoothstep(0.3, 0.9, life.sample(s, p).g);
                sum += color.sample(s, p).rgb * w; all += w;
            }
            c = mix(c, all > 0.01 ? mix(c, sum / max(all, 0.01), min(1.0, all * 2)) : c, m.g);
        }
        return c;
    }
    float3 see(float2 at, float2 shift, float zoom, float focus, float push, float time, float lives, float least, texture2d<float> color, texture2d<float> depth, texture2d<float> plate, texture2d<float> life) {
        constexpr sampler s(filter::linear, address::mirrored_repeat);
        float2 uv = (at - 0.5) / zoom + 0.5;
        shift += (uv - 0.5) * push;                             // closer: near things grow more than far ones
        // One step for every dot and a half that something can move. A cover that hardly moves needs only a few.
        int steps = int(clamp(ceil(length(shift) * 512 / 1.5), least, 34.0));
        float last = 1, level = 1, d = 0;
        for (int i = 0; i <= steps; i++) {
            level = 1 - float(i) / steps;
            d = depth.sample(s, uv - shift * (level - focus)).r;
            if (d >= level) break;
            last = level;
        }
        for (int i = 0; i < 6; i++) {
            float half_ = (last + level) / 2, e = depth.sample(s, uv - shift * (half_ - focus)).r;
            if (e >= half_) { level = half_; d = e; } else last = half_;
        }
        float over = max(0.0, d - level);                       // still far above it: that's the side of something, not its front
        // Halfway up a steep step it's the side as well. Its colours would be drawn out into streaks.
        float2 side = normalize(shift + 1e-6) * 2.5 / 512, at0 = uv - shift * (level - focus);
        float da = depth.sample(s, at0 + side).r, db = depth.sample(s, at0 - side).r;
        over = max(over, 2 * min(level - min(da, db), max(da, db) - level));
        float2 q = uv - shift * (level - focus);
        float3 front = lives > 0 ? alive(q, level, time, color, life) : color.sample(s, q).rgb;
        float pd = plate.sample(s, uv).a;
        for (int i = 0; i < 3; i++) pd = plate.sample(s, uv - shift * (pd - focus)).a;
        float2 p = uv - shift * (pd - focus), there = depth.sample(s, p).rg;
        // Where the cover itself shows the background, it's taken from there: that's sharper than what was filled in
        float open = max(1 - there.g, 1 - smoothstep(0.03, 0.08, there.r - pd));
        float3 back = mix(plate.sample(s, p).rgb, color.sample(s, p).rgb, open);
        return mix(back, front, (1 - smoothstep(0.05, 0.12, over)) * depth.sample(s, q).g);
    }
    fragment float4 look(Dot in [[stage_in]], constant Look &l [[buffer(0)]], texture2d<float> color [[texture(0)]], texture2d<float> depth [[texture(1)]], texture2d<float> plate [[texture(2)]], texture2d<float> life [[texture(4)]]) {
        return float4(see(in.uv, l.shift, l.zoom, l.focus, l.push, l.time, l.lives, l.least, color, depth, plate, life), 1);
    }

    // The whole lock screen at once. Counted from the bottom, like the drawing in LockArt that it has to match.
    struct Lock { float2 shift; float2 size; float zoom; float focus; float turn; float box; uint wide; float push; float time; float lives; };
    float steps5(float v, float4 at, float4 a, float b) {        // five values over the height: at 0, at.x, at.y, at.z and 1
        if (v < at.x) return mix(a.x, a.y, v / at.x);
        if (v < at.y) return mix(a.y, a.z, (v - at.x) / (at.y - at.x));
        if (v < at.z) return mix(a.z, a.w, (v - at.y) / (at.z - at.y));
        return mix(a.w, b, (v - at.z) / (1 - at.z));
    }
    float fade(float x) { x = min(x, 1 - x); return x < 0.05 ? 0.35 * x / 0.05 : x < 0.12 ? mix(0.35, 0.8, (x - 0.05) / 0.07) : x < 0.2 ? mix(0.8, 1.0, (x - 0.12) / 0.08) : 1; }
    fragment float4 lockscreen(Dot in [[stage_in]], constant Lock &l [[buffer(0)]], texture2d<float> color [[texture(0)]], texture2d<float> depth [[texture(1)]], texture2d<float> plate [[texture(2)]], texture2d<float> soft [[texture(3)]], texture2d<float> life [[texture(4)]]) {
        float w = l.size.x, h = l.size.y, v = 1 - in.uv.y, a = l.turn;
        if (l.wide) return float4(see(in.uv, l.shift, l.zoom, l.focus, l.push, l.time, l.lives, 4, color, depth, plate, life) * (1 - steps5(v, float4(0.22, 0.5, 0.78, 0), float4(0.5, 0.1, 0, 0.06), 0.34)), 1);
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 p = float2(in.uv.x * w, v * h), c = p - float2(w / 2 + sin(a) * w * 0.06, h / 2 + cos(a) * h * 0.05);
        float r = sin(a) * 0.16, side = h * (1.42 + 0.06 * cos(a));
        float2 q = float2(cos(r) * c.x + sin(r) * c.y, cos(r) * c.y - sin(r) * c.x) / side;
        float3 out = soft.sample(s, float2(q.x + 0.5, 0.5 - q.y)).rgb * (1 - steps5(v, float4(0.25, 0.5, 0.75, 0), float4(0.55, 0.12, 0, 0.1), 0.42));
        float size = l.box * (1 + 0.018 * sin(a));
        float2 b = (p - float2((w - size) / 2, (h - size) / 2 + h * 0.02)) / size;
        if (all(b > 0) && all(b < 1)) out = mix(out, see(float2(b.x, 1 - b.y), l.shift, l.zoom, l.focus, l.push, l.time, l.lives, 4, color, depth, plate, life), fade(b.x) * fade(b.y));
        return float4(out, 1);
    }
    """

    private func texture(_ b: [UInt8], _ w: Int, _ h: Int, _ f: MTLPixelFormat, _ size: Int) -> MTLTexture? {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false), x = device.makeTexture(descriptor: t)
        x?.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: b, bytesPerRow: w * size)
        return x
    }
    private func pairs(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] { var o = [UInt8](repeating: 255, count: a.count * 2); for i in a.indices { o[i * 2] = a[i]; if i < b.count { o[i * 2 + 1] = b[i] } }; return o }
    func scene(_ l: Deep.Layers) -> Scene? {
        guard let c = texture(Deep.bytes(l.color, l.color.width, l.color.height), l.color.width, l.color.height, .rgba8Unorm, 4), let d = texture(pairs(l.depth, l.solid), l.width, l.height, .rg8Unorm, 2), let p = texture(l.plate, l.width, l.height, .rgba8Unorm, 4) else { return nil }
        guard let f = l.life.flatMap({ texture($0, l.width, l.height, .rgba8Unorm, 4) }) ?? texture([0, 0, 0, 0], 1, 1, .rgba8Unorm, 4) else { return nil }
        return Scene(color: c, depth: d, plate: p, life: f, lives: l.life != nil)
    }
    // The last few covers stay ready, for going back a song or opening the player again
    private final class Box { let scene: Scene; init(_ s: Scene) { scene = s } }
    private let kept: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 4; return c }()
    func forget() { kept.removeAllObjects() }
    func ready(_ cover: UIImage) -> Scene? {
        guard let f = Deep.flat(cover, 1024) else { return nil }
        let key = Deep.name(f) + (Deep.alive ? "-alive" : "") as NSString
        if let b = kept.object(forKey: key) { return b.scene }
        guard let l = Deep.make(cover), let s = scene(l) else { return nil }
        kept.setObject(Box(s), forKey: key); return s
    }
    func draw(_ s: Scene, _ shift: SIMD2<Float>, push: Float = 0, time: Double = 0, _ pass: MTLRenderPassDescriptor, _ b: MTLCommandBuffer) {
        guard let e = b.makeRenderCommandEncoder(descriptor: pass) else { return }
        var l = Look(shift: shift, zoom: Space.zoom, focus: 0.4, push: push, time: Float(time), lives: s.lives ? 1 : 0, least: Space.least)
        e.setRenderPipelineState(pipe); e.setFragmentBytes(&l, length: MemoryLayout<Look>.stride, index: 0)
        e.setFragmentTexture(s.color, index: 0); e.setFragmentTexture(s.depth, index: 1); e.setFragmentTexture(s.plate, index: 2); e.setFragmentTexture(s.life, index: 4)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
    }
    // A frame of the lock screen's video, drawn right where the video is made
    private struct Lock { var shift: SIMD2<Float>, size: SIMD2<Float>, zoom: Float, focus: Float, turn: Float, box: Float, wide: UInt32, push: Float, time: Float, lives: Float }
    func small(_ c: CGImage) -> MTLTexture? { texture(Deep.bytes(c, c.width, c.height), c.width, c.height, .rgba8Unorm, 4) }
    func lockScreen(_ s: Scene, soft: MTLTexture?, box: Int, _ t: Double, into p: CVPixelBuffer) -> Bool {
        let w = CVPixelBufferGetWidth(p), h = CVPixelBufferGetHeight(p); var m: CVMetalTexture?
        guard let textures, CVMetalTextureCacheCreateTextureFromImage(nil, textures, p, nil, .bgra8Unorm, w, h, 0, &m) == kCVReturnSuccess, let m, let x = CVMetalTextureGetTexture(m), let b = queue.makeCommandBuffer() else { return false }
        let d = MTLRenderPassDescriptor(); d.colorAttachments[0].texture = x; d.colorAttachments[0].loadAction = .dontCare; d.colorAttachments[0].storeAction = .store
        guard let e = b.makeRenderCommandEncoder(descriptor: d) else { return false }
        var l = Lock(shift: Space.path(t), size: SIMD2(Float(w), Float(h)), zoom: Space.zoom, focus: 0.4, turn: Float(t * 2 * .pi), box: Float(box), wide: soft == nil ? 1 : 0, push: Space.push(t), time: Float(t), lives: s.lives ? 1 : 0)
        e.setRenderPipelineState(lockPipe); e.setFragmentBytes(&l, length: MemoryLayout<Lock>.stride, index: 0)
        for (i, t) in [s.color, s.depth, s.plate, soft ?? s.plate, s.life].enumerated() { e.setFragmentTexture(t, index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); b.commit(); b.waitUntilCompleted()
        return b.status == .completed
    }
    // One picture, for the self test and for when the short way doesn't work
    func picture(_ s: Scene, _ shift: SIMD2<Float>, push: Float = 0, time: Double = 0, _ w: Int, _ h: Int) -> CGImage? {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); t.usage = .renderTarget; t.storageMode = .shared
        guard let x = device.makeTexture(descriptor: t), let b = queue.makeCommandBuffer() else { return nil }
        let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = x; p.colorAttachments[0].loadAction = .dontCare; p.colorAttachments[0].storeAction = .store
        draw(s, shift, push: push, time: time, p, b); b.commit(); b.waitUntilCompleted()
        guard b.status == .completed else { return nil }
        var d = Data(count: w * h * 4); d.withUnsafeMutableBytes { x.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        return CGDataProvider(data: d as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }
    }
    // A loop that begins and ends in the middle
    static func path(_ t: Double, _ far: Double = 0.075) -> SIMD2<Float> { let far = Deep.on ? far : 0; return SIMD2(Float(sin(t * 2 * .pi) * far), Float(sin(t * 4 * .pi) * far * 0.3)) }
    static func push(_ t: Double) -> Float { Float((Deep.on ? 0.05 : 0) * (1 - cos(t * 2 * .pi))) }
}

// MARK: The cover in the player

// How the iPhone is held, compared with a moment ago
@MainActor
final class Tilt {
    static let shared = Tilt()
    private let manager = CMMotionManager()
    private var users = 0, rest: SIMD2<Double>?
    func start() { users += 1; if users == 1, manager.isDeviceMotionAvailable { rest = nil; manager.deviceMotionUpdateInterval = 1 / 30; manager.startDeviceMotionUpdates() } }
    func stop() { users = max(0, users - 1); if users == 0 { manager.stopDeviceMotionUpdates() } }
    var now: SIMD2<Float> {
        guard let g = manager.deviceMotion?.gravity else { return .zero }
        let v = SIMD2(g.x, g.y), r = rest ?? v; rest = r + (v - r) * 0.015         // slowly gets used to how you hold it
        let d = (v - r) * 2.8
        return SIMD2(Float(max(-1, min(1, d.x))), Float(max(-1, min(1, d.y))))
    }
}

final class SpaceView: MTKView, MTKViewDelegate {
    private let space: Space, scene: Space.Scene
    private var flow = 0.0, time = 0.0, last = CACurrentMediaTime(), sway = 0.0
    var moving = true { didSet { if moving { isPaused = false; last = CACurrentMediaTime() } } }
    private(set) static var frames = 0                      // for the self test

    init(_ space: Space, _ scene: Space.Scene) {
        self.space = space; self.scene = scene
        super.init(frame: .zero, device: space.device)
        colorPixelFormat = .bgra8Unorm; preferredFramesPerSecond = 30; framebufferOnly = true; isOpaque = true; delegate = self; isUserInteractionEnabled = false
        contentScaleFactor = min(2, UIScreen.main.scale)
    }
    required init(coder: NSCoder) { fatalError() }
    override func didMoveToWindow() { super.didMoveToWindow(); contentScaleFactor = min(2, UIScreen.main.scale); if window != nil { Tilt.shared.start() } else { Tilt.shared.stop() } }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = CACurrentMediaTime(), dt = min(0.1, now - last); last = now
        sway += ((moving ? 1 : 0) - sway) * min(1, dt * 1.6); time += dt
        guard let pass = currentRenderPassDescriptor, let d = currentDrawable, let b = space.queue.makeCommandBuffer() else { return }
        let t = Tilt.shared.now, a = Deep.on ? Float(sway) : 0
        if moving || sway > 0.1 { flow += dt * sway / 8 }
        space.draw(scene, SIMD2(Float(sin(time * 0.8)) * 0.046 + t.x * 0.05, Float(sin(time * 0.55 + 1)) * 0.018 - t.y * 0.034) * a, push: Float(0.05 + 0.05 * sin(time * 0.45 - 1.5)) * a, time: flow.truncatingRemainder(dividingBy: 1), pass, b)
        b.present(d); b.commit(); SpaceView.frames += 1
        if SpaceView.frames % 90 == 0, ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { moving = false }
        if !moving, sway < 0.004 { isPaused = true }        // the music is paused: stand still and use no power
    }
}

struct DeepCover: View {
    @EnvironmentObject var player: Player
    @AppStorage("deep covers") private var deep = true
    @AppStorage("living covers") private var living = false
    private var on: Bool { deep || living }
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var scene: Space.Scene?
    @State private var number = 0
    private struct Box: UIViewRepresentable {
        let scene: Space.Scene, moving: Bool
        func makeUIView(context: Context) -> SpaceView { SpaceView(Space.shared!, scene) }
        func updateUIView(_ v: SpaceView, context: Context) { if v.moving != moving { v.moving = moving } }
    }
    var body: some View {
        Cover(corner: 12)
            .overlay { if let scene, on, !calm { Box(scene: scene, moving: player.playing).id(number).clipShape(RoundedRectangle(cornerRadius: 12)).transition(.opacity).accessibilityHidden(true) } }
            .task(id: player.cover.map { ObjectIdentifier($0) }) { await look() }
            .onChange(of: deep) { _ in Task { await look() } }.onChange(of: living) { _ in Task { await look() } }
    }
    private func look() async {
        scene = nil
        guard on, !calm, !ProcessInfo.processInfo.isLowPowerModeEnabled, let c = player.cover, !Steady.away else { return }
        let made = await Task.detached(priority: .userInitiated) { Space.shared?.ready(c) }.value
        guard !Task.isCancelled, player.cover === c, let made, deep || made.lives else { return }
        number += 1; withAnimation(.easeInOut(duration: 0.5)) { scene = made }
    }
}

import ImageIO
import SwiftUI

// Small covers for lists. Reading them out of the songs is slow, so they're kept, and only a few are read at a time.
actor Covers {
    static let shared = Covers()
    private let memory = NSCache<NSString, UIImage>()
    private var busy = 0, waiting: [CheckedContinuation<Void, Never>] = [], none = Set<String>()
    private let folder: URL = {
        let f = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("covers")
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }()

    func small(_ song: Song, large: Bool = false) async -> UIImage? {
        let key = Covers.key(song) + (large ? "-large" : "")
        if let i = memory.object(forKey: key as NSString) { return i }
        if none.contains(key) { return nil }
        let file = folder.appendingPathComponent(key + ".jpg")
        if let i = UIImage(contentsOfFile: file.path) { memory.setObject(i, forKey: key as NSString); return i }
        if busy >= 3 { await withCheckedContinuation { waiting.append($0) } } else { busy += 1 }
        defer { if waiting.isEmpty { busy -= 1 } else { waiting.removeFirst().resume() } }
        guard !Task.isCancelled else { return nil }
        guard let big = await Library.cover(song.url), let i = await big.byPreparingThumbnail(ofSize: CGSize(width: large ? 480 : 180, height: large ? 480 : 180)) else { none.insert(key); return nil }
        try? i.jpegData(compressionQuality: 0.85)?.write(to: file)
        memory.setObject(i, forKey: key as NSString)
        return i
    }

    // The same for a song wherever the app's folder is, and different when the file changes
    static func key(_ song: Song) -> String {
        var h: UInt64 = 14695981039346656037
        for b in (song.id.replacingOccurrences(of: Playlist.music.path, with: "") + "\(song.duration)").utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }
}

struct Thumb: View {
    let song: Song
    var size = 48.0
    var corner: Double?
    @State private var picture: UIImage?
    var body: some View {
        ZStack {
            Color(0x2A2E36)
            if let picture { Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill) } else { Image(systemName: "music.note").font(.system(size: size * 0.36)).foregroundColor(.secondary) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: corner ?? size * 0.13)).accessibilityHidden(true)
        .task(id: song.id) { picture = await Covers.shared.small(song, large: size > 80) }
    }
}

// The main colours of a cover, for backgrounds.
struct Palette {
    var deep = UIColor(red: 0.13, green: 0.1, blue: 0.24, alpha: 1), main = UIColor(red: 0.62, green: 0.27, blue: 0.5, alpha: 1), light = UIColor(red: 0.98, green: 0.62, blue: 0.4, alpha: 1)

    private final class Box { let p: Palette; init(_ p: Palette) { self.p = p } }
    private static let known = NSCache<NSString, Box>()
    static func of(_ name: String, _ picture: UIImage?) -> Palette {
        if let b = known.object(forKey: name as NSString) { return b.p }
        let p = Palette(picture)
        if picture != nil { known.setObject(Box(p), forKey: name as NSString) }
        return p
    }

    init(_ picture: UIImage?) {
        guard let cg = picture?.cgImage else { return }
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.interpolationQuality = .medium
        c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        // Group by hue; strong, bright colours count most
        var weight = [Double](repeating: 0, count: 12), sat = weight, hues = weight, grey = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            UIColor(red: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            let w = Double(s * b), k = min(11, Int(h * 12))
            weight[k] += w; sat[k] += w * Double(s); hues[k] += w * Double(h); grey += Double(b)
        }
        let order = weight.indices.sorted { weight[$0] > weight[$1] }, first = order[0]
        guard weight[first] > 6 else {               // a black and white cover
            let b = grey / Double(n * n)
            deep = UIColor(white: 0.1, alpha: 1); main = UIColor(white: 0.25 + b * 0.25, alpha: 1); light = UIColor(white: 0.75, alpha: 1)
            return
        }
        let second = weight[order[1]] > weight[first] * 0.25 ? order[1] : first
        func colour(_ k: Int, _ s: Double, _ b: Double) -> UIColor { UIColor(hue: hues[k] / weight[k], saturation: min(1, max(0.35, sat[k] / weight[k]) * s), brightness: b, alpha: 1) }
        deep = colour(first, 1.05, 0.2); main = colour(first, 1, 0.6); light = colour(second, 0.85, 0.95)
    }
}

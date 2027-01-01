import AVFoundation
import CoreImage
import MediaPlayer
import UIKit

// Artwork that fills the lock screen: the cover melts into a soft, slowly moving background made of its own colours.
// An app can't change your wallpaper, but since iOS 26 it can hand the system a tall moving picture for the song that's playing.
enum LockArt {
    private static let lock = NSLock()
    private static var made: [String: Any] = [:]            // the system wants the same object back for the same song
    private static let work = DispatchQueue(label: "lock art", qos: .utility)
    private static let folder: URL = {
        let f = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("lockart-2")
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }()

    static func info(for song: Song) -> [String: Any] {
        guard #available(iOS 26.0, *), MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) else { return [:] }
        let key = Covers.key(song)
        lock.lock(); defer { lock.unlock() }
        if let art = made[key] { return [MPNowPlayingInfoProperty3x4AnimatedArtwork: art] }
        let art = MPMediaItemAnimatedArtwork(artworkID: "simple-player-2-" + key, previewImageRequestHandler: { (size: CGSize, done: @escaping (UIImage?) -> Void) in
            Task.detached { done(await still(song, size)) }
        }, videoAssetFileURLRequestHandler: { (_: CGSize, done: @escaping (URL?) -> Void) in
            Task.detached { done(await video(song)) }
        })
        if made.count > 60 { made.removeAll() }
        made[key] = art
        return [MPNowPlayingInfoProperty3x4AnimatedArtwork: art]
    }

    // Made ahead of time while the app is open, because iOS doesn't let apps make videos in the background.
    // They wait while a 3D room is on screen, so the visualizer gets all the power.
    @MainActor private static var waiting: Task<Void, Never>?
    @MainActor static func prepare(_ player: Player) {
        waiting?.cancel()
        guard let c = player.current, !player.roomShown, UIApplication.shared.applicationState == .active else { return }
        let songs = [c] + player.upNext.prefix(2).map(\.song)
        waiting = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)      // let the new song settle in first
            for s in songs where !Task.isCancelled { _ = await video(s) }
        }
    }

    // Also asked for with the screen locked, so it's made once and then kept
    static func still(_ song: Song, _ size: CGSize) async -> UIImage? {
        let file = folder.appendingPathComponent("\(Covers.key(song))-\(min(1290, max(600, Int(size.width)))).jpg")
        if let i = UIImage(contentsOfFile: file.path) { return i }
        guard let i = await draw(song, size) else { return nil }
        try? i.jpegData(compressionQuality: 0.9)?.write(to: file, options: .atomic)
        return i
    }
    private static func draw(_ song: Song, _ size: CGSize) async -> UIImage? {
        guard let cover = await Library.cover(song.url), let layers = Layers(cover, width: min(1290, max(600, Int(size.width)))) else { return nil }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: layers.width, height: layers.height), format: format).image { c in
            c.cgContext.translateBy(x: 0, y: CGFloat(layers.height)); c.cgContext.scaleBy(x: 1, y: -1)
            layers.draw(c.cgContext, 0)
        }
    }

    static func video(_ song: Song) async -> URL? {
        let file = folder.appendingPathComponent(Covers.key(song) + ".mp4")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard await MainActor.run(body: { UIApplication.shared.applicationState == .active }), let cover = await Library.cover(song.url) else { return nil }
        return await withCheckedContinuation { reply in work.async { reply.resume(returning: make(cover, file)) } }
    }

    static let seconds = 8, rate = 15           // the movement is so slow that more frames wouldn't show

    private static func make(_ cover: UIImage, _ file: URL) -> URL? {
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let layers = Layers(cover, width: 900) else { return nil }
        let part = file.deletingPathExtension().appendingPathExtension("part.mp4")
        try? FileManager.default.removeItem(at: part)
        guard let writer = try? AVAssetWriter(outputURL: part, fileType: .mp4) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: layers.width, AVVideoHeightKey: layers.height,
                                                                           AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000]])
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                                                                                kCVPixelBufferWidthKey as String: layers.width, kCVPixelBufferHeightKey as String: layers.height])
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        let count = seconds * rate
        for i in 0..<count {
            var waited = 0
            while !input.isReadyForMoreMediaData { usleep(4000); waited += 1; if waited > 1500 || writer.status == .failed { writer.cancelWriting(); return nil } }
            var ok = false
            autoreleasepool {
                var buffer: CVPixelBuffer?
                guard let pool = pixels.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return }
                CVPixelBufferLockBaseAddress(buffer, [])
                if let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: layers.width, height: layers.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) { layers.draw(c, Double(i) / Double(count)) }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                ok = pixels.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(rate)))
            }
            if !ok { writer.cancelWriting(); return nil }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(count), timescale: CMTimeScale(rate)))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed, (try? FileManager.default.moveItem(at: part, to: file)) != nil else { return nil }
        return file
    }

    // The parts that make up one picture. Prepared once, then moved a little for every frame; the end joins up with the start.
    struct Layers {
        let width: Int, height: Int
        private let back: CGImage, front: CGImage, shade: CGGradient

        init?(_ cover: UIImage, width w: Int) {
            width = w / 2 * 2; height = width * 4 / 3
            guard let cg = cover.cgImage else { return nil }
            let space = CGColorSpaceCreateDeviceRGB(), info = CGImageAlphaInfo.premultipliedLast.rawValue

            func canvas(_ w: Int, _ h: Int) -> CGContext? { let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info); c?.interpolationQuality = .high; return c }

            // Background: the cover, very softly blurred. Small is enough, and it works without the graphics chip, which is off limits in the background.
            guard let small = canvas(240, 240) else { return nil }
            small.draw(cg, in: CGRect(x: 0, y: 0, width: 240, height: 240))
            guard let start = small.makeImage() else { return nil }
            let area = CGRect(x: 0, y: 0, width: 240, height: 240)
            let blurred = CIImage(cgImage: start).clampedToExtent().applyingGaussianBlur(sigma: 30).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25, kCIInputBrightnessKey: -0.03]).cropped(to: area)
            guard let b = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(blurred, from: area) else { return nil }
            back = b

            // The cover itself, with edges that fade away
            let n = Int(Double(width) * 0.92)
            guard let c = canvas(n, n) else { return nil }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            c.setBlendMode(.destinationIn)
            let fade = CGGradient(colorsSpace: space, colors: [0.0, 0.35, 0.8, 1, 1, 0.8, 0.35, 0].map { CGColor(gray: 0, alpha: $0) } as CFArray, locations: [0, 0.05, 0.12, 0.2, 0.8, 0.88, 0.95, 1])!
            c.drawLinearGradient(fade, start: .zero, end: CGPoint(x: n, y: 0), options: [])
            c.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: n), options: [])
            guard let f = c.makeImage() else { return nil }
            front = f
            // Darker at the top and bottom, where the clock and the buttons are
            shade = CGGradient(colorsSpace: space, colors: [0.55, 0.12, 0, 0.1, 0.42].map { CGColor(gray: 0, alpha: $0) } as CFArray, locations: [0, 0.25, 0.5, 0.75, 1])!
        }

        func draw(_ c: CGContext, _ t: Double) {
            let w = Double(width), h = Double(height), a = t * 2 * .pi
            c.interpolationQuality = .medium                 // smooth when blown up this far
            c.saveGState()
            c.translateBy(x: w / 2 + sin(a) * w * 0.06, y: h / 2 + cos(a) * h * 0.05)
            c.rotate(by: sin(a) * 0.16)
            let side = h * (1.42 + 0.06 * cos(a))
            c.draw(back, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
            c.restoreGState()
            c.drawLinearGradient(shade, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            let size = Double(front.width) * (1 + 0.018 * sin(a))
            c.interpolationQuality = .medium
            c.draw(front, in: CGRect(x: (w - size) / 2, y: (h - size) / 2 + h * 0.02, width: size, height: size))
        }
    }
}

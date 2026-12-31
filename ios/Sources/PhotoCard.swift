import CoreImage
import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI

// Your own picture behind the words of a lyric card. It gets softer towards the words, and its colors can lean towards the
// album cover. Everything happens on the iPhone; the picture isn't kept.
enum PhotoLook {
    static let size = CGSize(width: 1080, height: 1350)
    private static let context = CIContext(options: [.cacheIntermediates: false])

    // Upright and just as big as needed, so moving a slider is quick
    static func prepare(_ photo: UIImage) -> UIImage {
        let k = max(size.width / max(1, photo.size.width), size.height / max(1, photo.size.height)), s = CGSize(width: photo.size.width * k, height: photo.size.height * k)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in photo.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2, width: s.width, height: s.height)) }
    }

    // `blur` and `match` go from 0 (off) to 1
    static func make(_ photo: UIImage, _ p: Palette, blur: Double, match: Double) -> UIImage? {
        guard let cg = photo.cgImage else { return nil }
        let whole = CGRect(origin: .zero, size: size)
        var i = CIImage(cgImage: cg)
        if match > 0.01, let cube = table(p, match) {
            let f = CIFilter.colorCubeWithColorSpace(); f.inputImage = i; f.cubeDimension = Float(side); f.cubeData = cube; f.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            i = f.outputImage ?? i
        }
        if blur > 0.01 {
            // Sharp in the upper part, fully soft behind the words
            let g = CIFilter.smoothLinearGradient(); g.point0 = CGPoint(x: 0, y: size.height * 0.66); g.point1 = CGPoint(x: 0, y: size.height * 0.3); g.color0 = .black; g.color1 = .white
            let f = CIFilter.maskedVariableBlur(); f.inputImage = i.clampedToExtent(); f.mask = g.outputImage?.cropped(to: whole); f.radius = Float(6 + 44 * blur)
            i = f.outputImage ?? i
        }
        return context.createCGImage(i.cropped(to: whole), from: whole, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)).map { UIImage(cgImage: $0) }
    }

    // MARK: The colors of the album

    private static let side = 32
    // Brightness stays, color moves: the dark parts towards the deep color of the cover, the bright parts towards its light one.
    static func graded(_ r: Double, _ g: Double, _ b: Double, _ c: [(Double, Double)], _ k: Double) -> (Double, Double, Double) {
        let y = 0.299 * r + 0.587 * g + 0.114 * b, cb = (b - y) * 0.564, cr = (r - y) * 0.713
        let up = min(1, max(0, (y - 0.12) / 0.7)), s = up * up * (3 - 2 * up)
        // Pure black and pure white have no color, and nearly none close by
        let room = min(1, y * 4) * min(1, (1 - y) * 3.2 + 0.08)
        let tb = (c[0].0 * (1 - s) + c[1].0 * s) * room, tr = (c[0].1 * (1 - s) + c[1].1 * s) * room
        let a = 0.68 * k, nb = cb * (1 - a) + tb * a, nr = cr * (1 - a) + tr * a
        // A little more contrast, like a graded film
        let curve = y * y * (3 - 2 * y), v = y + (curve - y) * 0.3 * k
        func box(_ x: Double) -> Double { min(1, max(0, x)) }
        return (box(v + 1.403 * nr), box(v - 0.344 * nb - 0.714 * nr), box(v + 1.773 * nb))
    }
    private static func tint(_ c: UIColor, _ most: Double) -> (Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let y = 0.299 * r + 0.587 * g + 0.114 * b, cb = Double(b - y) * 0.564, cr = Double(r - y) * 0.713, n = (cb * cb + cr * cr).squareRoot()
        let k = n > most ? most / n : 1
        return (cb * k, cr * k)
    }
    private static func table(_ p: Palette, _ k: Double) -> Data? {
        let c = [tint(p.main, 0.2), tint(p.light, 0.17)]
        var out = [Float](); out.reserveCapacity(side * side * side * 4)
        let n = Double(side - 1)
        for b in 0..<side { for g in 0..<side { for r in 0..<side { let o = graded(Double(r) / n, Double(g) / n, Double(b) / n, c, k); out += [Float(o.0), Float(o.1), Float(o.2), 1] } } }
        return out.withUnsafeBytes { Data($0) }
    }
}

// The camera, inside the app
struct Camera: UIViewControllerRepresentable {
    static var there: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController { let c = UIImagePickerController(); c.sourceType = .camera; c.cameraCaptureMode = .photo; c.delegate = context.coordinator; return c }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ d: @escaping (UIImage?) -> Void) { done = d }
        func imagePickerController(_ c: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ c: UIImagePickerController) { done(nil) }
    }
}

// Take or choose the picture, then two sliders
struct PhotoTools: View {
    @Binding var photo: UIImage?
    @Binding var blur: Double
    @Binding var match: Double
    @State private var shooting = false
    @State private var picked: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                if Camera.there { Button { shooting = true } label: { label(photo == nil ? "Take a picture" : "Retake", "camera.fill") }.buttonStyle(.plain).glass() }
                PhotosPicker(selection: $picked, matching: .images) { label(photo == nil ? "Choose one" : "Choose another", "photo.on.rectangle") }.buttonStyle(.plain).glass()
            }
            if photo != nil {
                row("Blur", "drop", $blur)
                row("Album colors", "paintpalette", $match)
            }
        }
        .fullScreenCover(isPresented: $shooting) { Camera { i in if let i { photo = PhotoLook.prepare(i) }; shooting = false }.ignoresSafeArea() }
        .onChange(of: picked) { p in
            guard let p else { return }
            Task { if let d = try? await p.loadTransferable(type: Data.self), let i = UIImage(data: d) { photo = PhotoLook.prepare(i) }; picked = nil }
        }
    }
    private func label(_ t: String, _ icon: String) -> some View { Label(t, systemImage: icon).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 42).contentShape(Capsule()) }
    private func row(_ name: String, _ icon: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Label(name, systemImage: icon).font(.subheadline).frame(width: 136, alignment: .leading)
            Slider(value: v, in: 0...1).accessibilityLabel(name)
            Text(v.wrappedValue < 0.01 ? "Off" : "\(Int(v.wrappedValue * 100))%").font(.caption.monospacedDigit()).foregroundColor(.secondary).frame(width: 40, alignment: .trailing)
        }
    }
}

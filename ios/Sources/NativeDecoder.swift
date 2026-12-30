import Foundation

// Calls into the Atmos library that ships inside the app.
enum NativeDecoder {
    typealias Each = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int32) -> Int32
    private typealias Info = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<UInt8>, Int32) -> Int32
    private typealias Scenes = @convention(c) (UnsafePointer<CChar>, Int64, Each, UnsafeMutableRawPointer?) -> Int32

    private static let library: UnsafeMutableRawPointer? = {
        let url = Bundle.main.bundleURL.appendingPathComponent("Frameworks/decoder.framework/decoder")
        let handle = dlopen(url.path, RTLD_NOW)
        if handle == nil { print("decoder: \(String(cString: dlerror()))") }
        return handle
    }()
    private static let infoCall: Info? = library.flatMap { dlsym($0, "sp_info") }.map { unsafeBitCast($0, to: Info.self) }
    private static let scenesCall: Scenes? = library.flatMap { dlsym($0, "sp_scenes") }.map { unsafeBitCast($0, to: Scenes.self) }
    static var ready: Bool { infoCall != nil && scenesCall != nil }

    static func info(_ path: String) -> String? {
        guard let call = infoCall else { return nil }
        var room = [UInt8](repeating: 0, count: 8192)
        let n = path.withCString { call($0, &room, Int32(room.count)) }
        return n > 0 ? String(decoding: room[..<Int(n)], as: UTF8.self) : nil
    }

    private final class Box { let each: ([UInt8]) -> Bool; init(_ e: @escaping ([UInt8]) -> Bool) { each = e } }

    // Blocks until the song ends or "each" returns false.
    static func scenes(_ path: String, from start: Int, each: @escaping ([UInt8]) -> Bool) {
        guard let call = scenesCall else { return }
        let box = Box(each)
        withExtendedLifetime(box) {
            _ = path.withCString {
                call($0, Int64(start), { context, bytes, count in
                    guard let context, let bytes else { return 0 }
                    let head = Array(UnsafeBufferPointer(start: bytes, count: Int(count)))
                    return Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().each(head) ? 1 : 0
                }, Unmanaged.passUnretained(box).toOpaque())
            }
        }
    }
}

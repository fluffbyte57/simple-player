import Foundation

// One Atmos sound: x left to right, y ear level (0) to ceiling (1), z behind to front, all -1 to 1.
struct SoundSpot {
    var x = 0.0, y = 0.0, z = 0.0, level = 0.0
    var kind = 0                        // 0 music, 1 voice, 2 bass, 3 drums, 4 cymbals, 5 ambience
}

// The decoder program inside the app. It reads song quality and unpacks where every Atmos sound is.
enum Helper {
    static func info(_ files: [URL]) -> [String: Song] {
        var found: [String: Song] = [:]
        for line in lines(files) {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 10 else { continue }
            var s = Song(url: URL(fileURLWithPath: f[0]))
            s.codec = f[1]; s.lossless = f[2] == "1"; s.unreadable = f[3] == "1"
            s.sampleRate = Int(f[4]) ?? 0; s.bits = Int(f[5]) ?? 0; s.channels = Int(f[6]) ?? 0; s.kbps = Int(f[7]) ?? 0
            s.atmos = f[8] == "?" ? nil : f[8] == "1"
            s.duration = (Double(f[9]) ?? 0) / 1000
            found[f[0]] = s
        }
        return found
    }

    #if os(macOS)
    static var program: URL { Bundle.main.url(forAuxiliaryExecutable: "decoder") ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("decoder") }

    private static func lines(_ files: [URL]) -> [String] {
        guard !files.isEmpty else { return [] }
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("songs-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: list) }
        let p = Process(), out = Pipe()
        p.executableURL = program
        p.arguments = ["info", list.path]
        p.standardOutput = out
        do {
            try files.map(\.path).joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)
            try p.run()
        } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
    }
    #else
    private static func lines(_ files: [URL]) -> [String] { files.compactMap { NativeDecoder.info($0.path) } }
    #endif
}

// Where every sound is, for each moment of one Atmos song. Filled in the background, well ahead of the music.
final class SceneFeed {
    static let bars = 48
    private let song: Song, frame: Double
    private let lock = NSLock()
    private var scenes: [Int: [UInt8]] = [:]
    private var run = 0, writing = 0, finished = false
    var clock: () -> Double = { 0 }                         // where the music is, so unpacking doesn't race far ahead
    #if os(macOS)
    private var process: Process?
    #endif

    init(_ song: Song) {
        self.song = song
        frame = 1536 / Double(song.sampleRate > 0 ? song.sampleRate : 48000)
        start(at: 0)
    }
    deinit { halt() }

    func stop() { lock.lock(); run += 1; halt(); lock.unlock() }

    private func halt() {
        #if os(macOS)
        process?.terminate()
        process = nil
        #endif
    }

    // After a jump: carry on from there if that part isn't known yet and isn't about to be.
    func seek(_ seconds: Double) {
        let i = max(0, Int(seconds / frame))
        lock.lock()
        let ready = scenes[i] != nil || (!finished && i >= writing && i < writing + 300)
        lock.unlock()
        if !ready { start(at: i) }
    }

    // Keeps one frame. False means it's no longer wanted.
    private func keep(_ scene: [UInt8], _ i: Int, _ mine: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard run == mine else { return false }
        scenes[i] = scene; writing = i
        return true
    }
    private func done(_ mine: Int) { lock.lock(); if run == mine { finished = true }; lock.unlock() }

    private func start(at first: Int) {
        lock.lock()
        halt()
        run += 1; writing = first; finished = false
        let mine = run
        #if os(macOS)
        let p = Process(), out = Pipe()
        p.executableURL = Helper.program
        p.arguments = [song.url.path, "speakers", String(first * 1536)]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        process = p
        lock.unlock()
        do { try p.run() } catch { return }
        Thread.detachNewThread { [weak self] in
            let file = out.fileHandleForReading
            func take(_ n: Int) -> [UInt8]? {
                var d = Data()
                while d.count < n { guard let more = try? file.read(upToCount: n - d.count), !more.isEmpty else { return nil }; d.append(more) }
                return [UInt8](d)
            }
            var samples = first * 1536
            while let head = take(5) {
                let size = Int(head[0]) | Int(head[1]) << 8 | Int(head[2]) << 16 | Int(head[3]) << 24
                guard let scene = take(Int(head[4]) * 5 + SceneFeed.bars), take(size) != nil else { break }    // the sound itself comes from the Mac's own player
                let i = (samples + size / 12) / 1536
                samples += size / 6
                guard let self, self.keep(scene, i, mine) else { return }
            }
            self?.done(mine)
        }
        #else
        lock.unlock()
        let path = song.url.path
        var samples = first * 1536
        let worker = Thread { [weak self] in
            NativeDecoder.scenes(path, from: first * 1536) { head in
                let size = Int(head[0]) | Int(head[1]) << 8 | Int(head[2]) << 16 | Int(head[3]) << 24, i = (samples + size / 12) / 1536
                samples += size / 6
                guard let self, self.keep(Array(head[5...]), i, mine) else { return false }
                // With 12 seconds in hand there's no hurry: leave the phone's power for what's on screen
                if Double(i) * self.frame > self.clock() + 12 { usleep(12_000) }
                return true
            }
            self?.done(mine)
        }
        worker.qualityOfService = .utility
        worker.start()
        #endif
    }

    private func around(_ time: Double) -> ([UInt8], [UInt8], Double)? {
        let at = max(0, time / frame - 0.5), i = Int(at)
        lock.lock(); defer { lock.unlock() }
        guard let a = scenes[i] else { return nil }
        return (a, scenes[i + 1] ?? a, at - Double(i))
    }

    func spots(_ time: Double) -> [SoundSpot]? {
        guard let (a, b, f) = around(time) else { return nil }
        func place(_ k: Int) -> Double { let p = Double(Int8(bitPattern: a[k])), q = Double(Int8(bitPattern: b[k])); return (p + (q - p) * f) / 127 }
        return (0..<(a.count - SceneFeed.bars) / 5).map { o in
            let k = o * 5
            return SoundSpot(x: place(k), y: place(k + 1), z: place(k + 2), level: (Double(a[k + 3]) + (Double(b[k + 3]) - Double(a[k + 3])) * f) / 255, kind: Int(a[k + 4]))
        }
    }

    func spectrum(_ time: Double) -> [Double]? {
        guard let (a, b, f) = around(time) else { return nil }
        return (0..<SceneFeed.bars).map { i in let k = a.count - SceneFeed.bars + i; return (Double(a[k]) + (Double(b[k]) - Double(a[k])) * f) / 255 }
    }
}

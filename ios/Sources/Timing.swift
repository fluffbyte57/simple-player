import SwiftUI

// Moves lyrics to where they're sung. An Atmos version often has a longer intro than the stereo version the lyrics were
// made for. When both are on this iPhone, the app listens to both and finds out by how much. You can also do it by hand.
@MainActor
final class Timing: ObservableObject {
    static let shared = Timing()
    private struct Saved: Codable { var found: [String: Found] = [:]; var hand: [String: Double] = [:] }
    struct Found: Codable, Equatable { var shift: Double, twin: String, sizes: String }      // `sizes` changes when one of the files does
    @Published private var saved = Saved() { didSet { try? JSONEncoder().encode(saved).write(to: file, options: .atomic) } }
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("lyric-times.json")
    private weak var player: Player?
    private var work: Task<Void, Never>?, later: [Song]?
    var changed: (() -> Void)?

    init() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) { _saved = Published(initialValue: s) }
    }

    func watch(_ p: Player) { player = p; p.findLyrics = { Timing.shared.lyrics($0) } }

    func lyrics(_ s: Song) -> [LyricLine]? {
        guard let raw = Lyrics.forSong(s.url)?.moved(found(s)) else { return nil }
        return (Ears.shared.lines(s, raw) ?? raw).moved(hand(s))
    }
    func found(_ s: Song) -> Double { saved.found[Playlist.short(s.id)]?.shift ?? 0 }
    func shift(_ s: Song) -> Double { found(s) + hand(s) }
    func hand(_ s: Song) -> Double { saved.hand[Playlist.short(s.id)] ?? 0 }
    func nudge(_ s: Song, _ by: Double?) { let k = Playlist.short(s.id), v = by.map { ((hand(s) + $0) * 20).rounded() / 20 } ?? 0; saved.hand[k] = abs(v) < 0.01 ? nil : v; changed?() }

    // MARK: The same song in stereo

    nonisolated private static func plain(_ t: String) -> String { Words.split(t.replacingOccurrences(of: #"\s*[(\[].*?[)\]]"#, with: "", options: .regularExpression)).joined(separator: " ") }
    nonisolated private static func size(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int ?? 0 }
    nonisolated private static func text(_ u: URL) -> Data? { try? Data(contentsOf: u.deletingPathExtension().appendingPathExtension("lrc")) }

    nonisolated static func twin(_ s: Song, _ all: [Song]) -> Song? {
        guard s.atmos == true, let words = text(s.url) else { return nil }
        let title = plain(s.title), who = Words.split(s.artist).first ?? ""
        // Only with the very same lyrics file: if it has one of its own, somebody already took care of it
        return all.filter { $0.id != s.id && $0.atmos != true && !$0.unreadable && $0.duration > 20 && plain($0.title) == title && Words.split($0.artist).first == who }
            .sorted { abs($0.duration - s.duration) < abs($1.duration - s.duration) }.first { text($0.url) == words }
    }

    // Goes through the Atmos songs one by one while nothing else needs the power. What's playing comes first.
    func look(_ songs: [Song]) {
        if Steady.away { return }
        // One round at a time. Starting over whenever the app is opened would never get to the end.
        if work != nil { later = songs; return }
        let known = saved.found, now = player?.current
        work = Task(priority: .utility) {
            defer { work = nil; if let l = later { later = nil; look(l) } }
            let todo = await aside(.utility) { () -> [(Song, Song, String)] in
                (songs.filter { $0 == now } + songs.filter { $0 != now }).filter { $0.atmos == true }.compactMap { s in
                    guard let t = Timing.twin(s, songs) else { return nil }
                    let sizes = "\(Timing.size(s.url)) \(Timing.size(t.url))"
                    return known[Playlist.short(s.id)]?.sizes == sizes ? nil : (s, t, sizes)
                }
            }
            for (s, t, sizes) in todo where saved.found[Playlist.short(s.id)]?.sizes != sizes {
                if Task.isCancelled || ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { return }
                guard let d = await Timing.difference(s.url, t.url), !Task.isCancelled else { if Task.isCancelled { return }; continue }
                saved.found[Playlist.short(s.id)] = Found(shift: d, twin: Playlist.short(t.id), sizes: sizes)
                if player?.current == s { changed?() }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    func rest(_ away: Bool) { if away { later = nil; work?.cancel() } }         // opening the app starts a new round

    // For a song that's about to be listened to: first find out if its intro is longer
    func settle(_ s: Song, _ songs: [Song]) async {
        guard s.atmos == true else { return }
        let pair = await Task.detached(priority: .utility) { Timing.twin(s, songs).map { ($0, "\(Timing.size(s.url)) \(Timing.size($0.url))") } }.value
        guard let (t, sizes) = pair, saved.found[Playlist.short(s.id)]?.sizes != sizes, let d = await Timing.difference(s.url, t.url), !Task.isCancelled else { return }
        saved.found[Playlist.short(s.id)] = Found(shift: d, twin: Playlist.short(t.id), sizes: sizes)
        if player?.current == s { changed?() }
    }

    // How much later things happen in `a` than in `b`, in seconds. 0 if the two don't match well enough to say.
    nonisolated static func difference(_ a: URL, _ b: URL) async -> Double? {
        guard let x = await Samples.read(a, rate: 8000), !Task.isCancelled, let y = await Samples.read(b, rate: 8000), !Task.isCancelled else { return nil }
        return await aside(.utility) { Timing.compare(Timing.steps(x), Timing.steps(y)) }
    }

    // How much louder it gets from one moment to the next, 50 times a second, in the bass, the middle and the top
    nonisolated static func steps(_ s: [Float]) -> [[Float]] {
        let step = 160, n = s.count / step
        var out = [[Float]](repeating: [Float](repeating: 0, count: n), count: 3), low: Float = 0, mid: Float = 0, last = [Float](repeating: -7, count: 3)
        let ka: Float = 1 - exp(-2 * .pi * 150 / 8000), kb: Float = 1 - exp(-2 * .pi * 1200 / 8000)
        for i in 0..<n {
            var e: (Float, Float, Float) = (0, 0, 0)
            for j in i * step..<(i + 1) * step { low += ka * (s[j] - low); mid += kb * (s[j] - mid); let m = mid - low, h = s[j] - mid; e.0 += low * low; e.1 += m * m; e.2 += h * h }
            let l = [log10(e.0 / Float(step) + 1e-7), log10(e.1 / Float(step) + 1e-7), log10(e.2 / Float(step) + 1e-7)]
            for k in 0..<3 { out[k][i] = max(0, l[k] - last[k]); last[k] = l[k] }
        }
        return out
    }

    // Takes 12 seconds of one song at a time and looks where they fit best in the other. Most pieces have to agree.
    nonisolated static func compare(_ x: [[Float]], _ y: [[Float]]) -> Double {
        let win = 600, most = 600, n = x[0].count, m = y[0].count
        var fits: [[Float]] = []
        for s in stride(from: 150, to: max(151, n - win), by: max(100, min(500, (n - win) / 9))) where s + win <= n {
            var fit = [Float](repeating: -1, count: 2 * most + 1)
            for lag in -most...most {
                let o = s - lag
                guard o >= 0, o + win <= m else { continue }
                var sum: Float = 0
                for k in 0..<3 {
                    var a: Float = 0, b: Float = 0, aa: Float = 0, bb: Float = 0, ab: Float = 0
                    x[k].withUnsafeBufferPointer { u in y[k].withUnsafeBufferPointer { v in for i in 0..<win { let p = u[s + i], q = v[o + i]; a += p; b += q; aa += p * p; bb += q * q; ab += p * q } } }
                    let w = Float(win), d = ((aa - a * a / w) * (bb - b * b / w)).squareRoot()
                    if d > 1e-6 { sum += (ab - a * b / w) / d }
                }
                fit[lag + most] = sum / 3
            }
            if (fit.max() ?? 0) > 0.3 { fits.append(fit) }
        }
        guard fits.count >= 4 else { return 0 }
        // A song repeats itself, so a piece can fit in several places. The right one fits them all.
        var best = (count: 0, sum: Float(0), lag: 0)
        for l in 1..<2 * most {
            var count = 0, sum: Float = 0
            for f in fits { let here = max(f[l - 1], f[l], f[l + 1]), top = f.max()!; if here > top - 0.1 { count += 1 }; sum += f[l] }
            if count > best.count || (count == best.count && sum > best.sum) { best = (count, sum, l) }
        }
        guard Double(best.count) >= Double(fits.count) * 0.6 else { return 0 }
        let d = Double(best.lag - most) / 50
        return abs(d) < 0.06 ? 0 : d
    }
}

extension Array where Element == LyricLine {
    func moved(_ by: Double) -> [LyricLine] {
        guard by != 0 else { return self }
        return map { l in
            guard let t = l.time else { return l }
            return LyricLine(id: l.id, time: Swift.max(0, t + by), text: l.text, words: l.words.map { .init(text: $0.text, start: Swift.max(0, $0.start + by), end: Swift.max(0, $0.end + by), glued: $0.glued, vague: $0.vague) }, exact: l.exact, tuned: l.tuned)
        }
    }
}

// Earlier or later by hand
struct TimingMenu: View {
    @ObservedObject private var timing = Timing.shared
    let song: Song
    var body: some View {
        let by = timing.hand(song)
        Menu {
            Section(by == 0 ? "As in the file" : String(format: "%.2g seconds %@", abs(by), by > 0 ? "later" : "earlier")) {
                Button { timing.nudge(song, -0.25) } label: { Label("Earlier", systemImage: "minus") }
                Button { timing.nudge(song, 0.25) } label: { Label("Later", systemImage: "plus") }
                if by != 0 { Button("Reset") { timing.nudge(song, nil) } }
            }
        } label: { Label("Lyric timing", systemImage: "metronome") }.stays()
    }
}

extension View {
    // The menu stays open, so you can tap more than once
    @ViewBuilder func stays() -> some View { if #available(iOS 16.4, *) { menuActionDismissBehavior(.disabled) } else { self } }
}

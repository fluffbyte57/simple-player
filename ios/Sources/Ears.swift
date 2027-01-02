import Accelerate
import AVFoundation
import NaturalLanguage
import os
import Speech
import SwiftUI

// Most lyrics only say when a line starts. This listens to the singer to find out when each word is sung: the karaoke
// model takes the voice out of the song, then every word gets the moment that fits both the sound and the pace of the
// line. On iOS 26 the iPhone's own speech recognition helps. It happens once per song, and only on this iPhone.
@MainActor
final class Ears: ObservableObject {
    static let shared = Ears()
    nonisolated static let version = 4
    struct Heard: Codable {
        var version: Int, stamp: String
        var lines: [[Double]]                           // start, end and clearness of every word, one list for each line; empty where nothing was heard
        var swears: [[Double]]                          // heard, but not written in the lyrics
        var recognized = 0, words = 0
        var part: Bool?                                 // only the beginning so far; never written to disk
    }
    @Published private(set) var busy = false
    private var cache: [String: Heard] = [:], none = Set<String>(), work: Task<Void, Never>?, at = ""
    var changed: (() -> Void)?
    nonisolated static let running = OSAllocatedUnfairLock(initialState: 0)     // how many songs are being listened to right now: never more than one
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("heard")
    static var wanted: Bool { UserDefaults.standard.object(forKey: "tune lyrics") as? Bool ?? true }

    // MARK: What's known already

    private func file(_ s: Song) -> URL { folder.appendingPathComponent(Ears.name(Playlist.short(s.id)) + ".json") }
    nonisolated static func name(_ s: String) -> String { var h: UInt64 = 14695981039346656037; for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }; return String(h, radix: 36) }
    // The shift of an Atmos version belongs to it: words looked for two seconds too early are worth nothing
    nonisolated static func stamp(_ s: Song, _ shift: Double) -> String {
        func size(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int ?? 0 }
        return "\(size(s.url)) \(size(s.url.deletingPathExtension().appendingPathExtension("lrc"))) \(Int((shift * 100).rounded()))"
    }
    private func key(_ s: Song) -> String { "\(s.id) \(Timing.shared.found(s))" }
    func heard(_ s: Song) -> Heard? {
        let k = key(s)
        if let h = cache[k] { return h }
        if none.contains(k) { return nil }
        guard let d = try? Data(contentsOf: file(s)), let h = try? JSONDecoder().decode(Heard.self, from: d), h.version == Ears.version, h.stamp == Ears.stamp(s, Timing.shared.found(s)) else { none.insert(k); return nil }
        cache[k] = h
        return h
    }
    private func keep(_ h: Heard, _ s: Song) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(h).write(to: file(s), options: .atomic)
        cache[key(s)] = h; none.remove(key(s))
        UserDefaults.standard.set("\(s.title.prefix(30)): \(h.lines.filter { !$0.isEmpty }.count) lines, \(h.recognized) of \(h.words) words recognized", forKey: "heard last")
    }
    func lines(_ s: Song, _ raw: [LyricLine]) -> [LyricLine]? { Ears.wanted ? heard(s).map { Ears.apply($0, raw) } : nil }
    func swears(_ s: Song) -> [ClosedRange<Double>] { Ears.wanted ? heard(s)?.swears.filter { $0.count == 2 && $0[0] < $0[1] }.map { $0[0]...$0[1] } ?? [] : [] }

    nonisolated static func apply(_ h: Heard, _ raw: [LyricLine]) -> [LyricLine] {
        guard h.lines.count == raw.count else { return raw }
        return raw.enumerated().map { n, l in
            let t = h.lines[n]
            guard !t.isEmpty, t.count == l.words.count * 3 else { return l }
            return LyricLine(id: l.id, time: t[0], text: l.text, words: l.words.enumerated().map { .init(text: $0.element.text, start: t[$0.offset * 3], end: t[$0.offset * 3 + 1], glued: $0.element.glued, vague: t[$0.offset * 3 + 2] < 0.3) }, exact: l.exact, tuned: true)
        }
    }

    // MARK: Listening

    // It's by far the heaviest thing this app does, so it never happens in the background while music plays: iOS closes
    // apps that are busy there. What's missing is done when the app is open, or at night on the charger (see Night).
    func rest(_ away: Bool) { if away { work?.cancel(); work = nil; busy = false } }

    // The song that's playing, and then the one after it
    func listen(_ p: Player) {
        guard !Steady.away else { return }
        let songs = [p.current, p.upNext.first?.song].compactMap { $0 }
        guard songs.first?.id != at || work == nil else { return }
        at = songs.first?.id ?? ""; work?.cancel(); busy = false
        guard Ears.wanted else { return }
        if songs.contains(where: { !knows($0) }) { Indexing.shared.giveWay() }
        jobs += 1
        work = Task(priority: .utility) { [weak self] in
            defer { self?.jobs -= 1 }
            try? await Task.sleep(nanoseconds: 600_000_000)                      // the music comes first
            for s in songs { guard let self, !Task.isCancelled else { return }; await self.study(s, p) }
        }
    }
    nonisolated static let quick = OSAllocatedUnfairLock(initialState: false)     // the whole library is being done, on the charger
    private(set) var jobs = 0                               // songs around the one that's playing are being looked after
    // Songs with lyrics that could be more exact
    func missing(_ songs: [Song]) async -> [Song] {
        let some = await Task.detached(priority: .utility) { songs.filter { s in s.duration <= 900 && !s.unreadable && (Lyrics.forSong(s.url)?.contains { !$0.words.isEmpty && !$0.exact } ?? false) } }.value
        var out: [Song] = []
        for (n, s) in some.enumerated() { if !knows(s) { out.append(s) }; if n % 8 == 7 { try? await Task.sleep(nanoseconds: 5_000_000) } }
        return out
    }
    func knows(_ s: Song) -> Bool { heard(s).map { $0.part != true } ?? false }

    // Listens to one song, if there's something to find out. True when it did.
    @discardableResult func study(_ s: Song, _ p: Player) async -> Bool {
        if knows(s) || s.duration > 900 { return false }
        while Karaoke.shared.on { try? await Task.sleep(nanoseconds: 2_000_000_000); if Task.isCancelled { return false } }      // that needs the same chip
        guard Karaoke.blocked() == nil else { return false }
        await Timing.shared.settle(s, Array(p.library.values))
        if Task.isCancelled { return false }
        let shift = Timing.shared.found(s)
        guard !knows(s), let raw = Lyrics.forSong(s.url)?.moved(shift), raw.contains(where: { !$0.words.isEmpty && !$0.exact }) else { return false }
        // The one before may still be finishing its last few seconds
        while Ears.running.withLock({ $0 }) > 0 { try? await Task.sleep(nanoseconds: 300_000_000); if Task.isCancelled { return false } }
        if knows(s) { return false }
        busy = true
        // The first lines don't wait for the end of the song
        let early: @Sendable (Heard) async -> Void = { h in
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, shift == Timing.shared.found(s), !self.knows(s) else { return }
                self.cache[self.key(s)] = h; self.none.remove(self.key(s)); if p.current == s { self.changed?() }
            }
        }
        let h = await aside(.utility) { () -> Heard? in
            Ears.running.withLock { $0 += 1 }; defer { Ears.running.withLock { $0 -= 1 } }
            #if DEBUG
            let t0 = Date(); defer { PhoneTest.say("ears: \(s.url.lastPathComponent) over after \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, cancelled \(Task.isCancelled), in the background \(Steady.away)") }
            #endif
            guard let model = Karaoke.make(.model), !Task.isCancelled, let voice = await Ears.voice(s.url, s.duration, model, keep: Ears.stamp(s, shift), { so, seconds in await early(Ears.sort(so, raw, Ears.stamp(s, shift), until: seconds)) }) else { return nil }
            let h = await Ears.work(voice, raw, Ears.stamp(s, shift))
            if Task.isCancelled { if Steady.away { Ears.put(voice, Ears.half(s.url, Ears.stamp(s, shift))) }; return nil }
            return h
        }
        if Task.isCancelled { if jobs == 0 { busy = false }; return false }
        busy = false
        guard let h, shift == Timing.shared.found(s) else { return false }
        keep(h, s); try? FileManager.default.removeItem(at: Ears.half); if p.current == s { changed?() }
        return true
    }

    // A song that was interrupted goes on where it was. Only the last one is kept.
    nonisolated private static let half = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("half-heard")
    nonisolated private static func put(_ out: [Float], _ name: String) {
        guard out.count > Int(Unmix.rate) * 5 else { return }
        var head = Data(name.utf8.prefix(200)); head.append(Data(repeating: 32, count: 200 - head.count))
        // Straight from memory, because a copy would be big. The name comes last, so a file that isn't complete has none.
        guard FileManager.default.createFile(atPath: half.path, contents: Data(repeating: 32, count: 200)), let f = try? FileHandle(forWritingTo: half) else { return }
        defer { try? f.close() }
        out.withUnsafeBytes { b in
            guard let p = b.baseAddress, (try? f.seekToEnd()) != nil, (try? f.write(contentsOf: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: p), count: b.count, deallocator: .none))) != nil, (try? f.seek(toOffset: 0)) != nil else { return }
            try? f.write(contentsOf: head)
        }
    }
    nonisolated private static func half(_ u: URL, _ stamp: String) -> String { "\(name(u.lastPathComponent)) \(stamp)" }
    nonisolated static let picked = OSAllocatedUnfairLock(initialState: 0.0)     // how many seconds didn't have to be done again, for the self test
    nonisolated private static func take(_ name: String) -> [Float] {
        guard let f = try? FileHandle(forReadingFrom: half) else { return [] }
        defer { try? f.close() }
        guard let head = try? f.read(upToCount: 200), String(decoding: head, as: UTF8.self).trimmingCharacters(in: .whitespaces) == String(name.prefix(200)), let d = try? f.readToEnd() else { return [] }
        return d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    // What's in the song but not in the music, left and right together
    nonisolated static func voiceOnly(_ song: [[Float]], _ music: [[Float]], _ from: Int, _ count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count), part = out, half: Float = 0.5; let n = vDSP_Length(count)
        for c in 0..<2 { song[c].withUnsafeBufferPointer { a in music[c].withUnsafeBufferPointer { b in vDSP_vsub(b.baseAddress! + from, 1, a.baseAddress! + from, 1, &part, 1, n) } }; vDSP_vadd(part, 1, out, 1, &out, 1, n) }
        vDSP_vsmul(out, 1, &half, &out, 1, n)
        return out
    }

    // Only the singer, in mono
    nonisolated static func voice(_ url: URL, _ length: Double, _ model: any VoiceRemover, keep name: String? = nil, _ early: (@Sendable ([Float], Double) async -> Void)? = nil) async -> [Float]? {
        let name = name.map { half(url, $0) }
        var out: [Float] = name.map(take) ?? []; out.reserveCapacity(Int(length * Unmix.rate))
        var i = out.count / model.step
        out.removeLast(out.count - i * model.step)
        if i > 0 { picked.withLock { $0 = Double(out.count) / Unmix.rate } }
        if i > 0, let early { await early(out, Double(out.count) / Unmix.rate) }
        while Double(i * model.step) / Unmix.rate < length {
            if Task.isCancelled { if Steady.away, let name { put(out, name) }; return nil }
            if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical || ProcessInfo.processInfo.isLowPowerModeEnabled { return nil }
            let began = Date(), from = i * model.step - model.edge, first = max(0, from)
            guard let s = await Samples.read(url, from: Double(first) / Unmix.rate, length: Double(model.chunk + from - first) / Unmix.rate, rate: Unmix.rate, channels: 2) else { if i > 0 { break }; return nil }
            let song = Samples.sides(s, skip: first - from, count: model.chunk)
            guard let music = autoreleasepool(invoking: { try? model.run(song) }) else { return nil }
            #if DEBUG
            PhoneTest.say("ears: piece \(i) took \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
            #endif
            out.append(contentsOf: voiceOnly(song, music, model.edge, model.step))
            i += 1
            // Taking breaks, so the screen stays smooth and the iPhone cool. Shorter ones on the charger, as long as it isn't warm.
            let rest = quick.withLock { $0 } && ProcessInfo.processInfo.thermalState == .nominal ? 0.15 : 0.5
            try? await Task.sleep(nanoseconds: UInt64(min(20, Date().timeIntervalSince(began) * rest) * 1e9))
            if let early, !Task.isCancelled, [3, 6, 12, 22].contains(i) { await early(out, Double(out.count) / Unmix.rate) }
        }
        return out
    }

    nonisolated static func work(_ voice: [Float], _ raw: [LyricLine], _ stamp: String) async -> Heard { sort(voice, raw, stamp, said: await Recognizer.words(voice, raw.map(\.text).joined(separator: "\n"))) }

    // `until`: only this much of the song has been heard so far
    nonisolated static func sort(_ voice: [Float], _ raw: [LyricLine], _ stamp: String, until: Double? = nil, said: [Said] = []) -> Heard {
        let sound = Sound(voice)
        let marks = match(said, raw)
        var lines = [[Double]](repeating: [], count: raw.count)
        for (n, l) in raw.enumerated() where !l.words.isEmpty && !l.exact {
            if Task.isCancelled { break }
            let start = l.words[0].start, next = raw[(n + 1)...].first { ($0.words.first?.start ?? $0.time ?? 0) > start + 0.3 }.flatMap { $0.words.first?.start ?? $0.time } ?? l.words.last!.end + 2
            if let until, next + 0.5 > until { break }
            // A line and its translation share a moment; only the first is sung
            if n > 0, let b = raw[n - 1].time, abs(b - start) < 0.05 { continue }
            lines[n] = place(l, next, sound, marks[n] ?? [:]) ?? []
        }
        // No line begins before the one above it is over
        var before = -1.0
        for n in lines.indices where !lines[n].isEmpty { if lines[n][0] < before { lines[n] = [] } else { before = lines[n][0] } }
        let extra = unwritten(said, raw)
        return Heard(version: version, stamp: stamp, lines: lines, swears: extra, recognized: marks.values.reduce(0) { $0 + $1.count }, words: raw.reduce(0) { $0 + $1.words.count }, part: until == nil ? nil : true)
    }

    // MARK: The sound of the voice, a hundred times a second

    struct Sound {
        var loud: [Float] = []                          // 0 to 1
        var hit: [Float] = []                           // a new syllable seems to begin, 0 to 1
        var on: [Bool] = []                             // somebody is singing
        var sum: [Int] = [0]                            // how long in all, up to here

        init(_ v: [Float], rate: Double = Unmix.rate) {
            let step = Int(rate / 100), n = v.count / step
            guard n > 20 else { return }
            let cut: [Float] = [220, 900, 2600, 7000].map { 1 - exp(-2 * .pi * $0 / Float(rate)) }
            var low = [Float](repeating: 0, count: 4), bands = [[Float]](repeating: [Float](repeating: 0, count: n), count: 3)
            for i in 0..<n {
                var e: (Float, Float, Float) = (0, 0, 0)
                for j in i * step..<(i + 1) * step {
                    for k in 0..<4 { low[k] += cut[k] * (v[j] - low[k]) }
                    let a = low[1] - low[0], b = low[2] - low[1], c = low[3] - low[2]
                    e.0 += a * a; e.1 += b * b; e.2 += c * c
                }
                bands[0][i] = e.0 / Float(step); bands[1][i] = e.1 / Float(step); bands[2][i] = e.2 / Float(step)
            }
            let all = (0..<n).map { (bands[0][$0] + bands[1][$0] + bands[2][$0]).squareRoot() }, top = max(1e-5, all.sorted()[Int(Double(n) * 0.95)])
            loud = all.map { min(1, $0 / top) }
            // Louder than a moment ago, in any part of the sound. A consonant shows in the top, a vowel in the middle.
            let floor = top * top * 1e-4
            var h = [Float](repeating: 0, count: n)
            for b in bands {
                let l = b.map { log10($0 + floor) }
                for i in 4..<n { h[i] += max(0, (l[i] + l[i - 1]) / 2 - (l[i - 3] + l[i - 4]) / 2) }
            }
            let strong = max(0.05, h.sorted()[Int(Double(n) * 0.97)])
            // Only the peaks, moved to where the rise begins
            hit = [Float](repeating: 0, count: n)
            for i in 3..<n - 3 where h[i] > 0.15 * strong && h[i] >= h[i - 1] && h[i] >= h[i + 1] && h[i] >= h[i - 2] && h[i] >= h[i + 2] {
                let p = min(1, h[i] / strong), o = max(0, i - 2)
                hit[o] = max(hit[o], p); if o > 0 { hit[o - 1] = max(hit[o - 1], p * 0.8) }; hit[o + 1] = max(hit[o + 1], p * 0.8)
            }
            on = loud.map { $0 > 0.06 }
            // Gaps as short as a "t" don't end the singing, and a click isn't a voice
            func fill(_ value: Bool, _ most: Int) { var i = 0; while i < n { if on[i] == value { var j = i; while j < n, on[j] == value { j += 1 }; if j - i < most, i > 0, j < n { for k in i..<j { on[k] = !value } }; i = j } else { i += 1 } } }
            fill(false, 9); fill(true, 5)
            for x in on { sum.append(sum.last! + (x ? 1 : 0)) }
        }
        func sung(_ a: Int, _ b: Int) -> Int { let n = on.count; return sum[min(n, max(0, b))] - sum[min(n, max(0, a))] }
    }

    // MARK: Finding the words of one line

    // Every word may begin at any moment of its line. Cheap is: where a syllable begins, about as long as the word should
    // take, and close to where the speech recognition heard it. The cheapest way through the whole line wins.
    nonisolated static func place(_ l: LyricLine, _ next: Double, _ s: Sound, _ marks: [Int: Double]) -> [Double]? {
        let n = l.words.count, grid = 2                                          // steps of 0.02 seconds
        let start = l.words[0].start, a = max(0, Int((start - 0.5) * 100)), b = min(s.on.count - 1, Int(min(next + 0.25, start + 24) * 100))
        guard b - a > 30, s.sung(a, b) > max(12, n * 4) else { return nil }
        let size = (b - a) / grid, guess = l.words.map { max(0.06, $0.end - $0.start) }
        guard size > n + 2 else { return nil }
        // How much is really sung between the line's start and the next one says something about the pace
        let whole = guess.reduce(0, +), voiced = Double(s.sung(Int(start * 100), Int(next * 100))) / 100
        var best: (cost: Double, at: [Int]) = (.infinity, [])
        for pace in [0.65, 0.8, 1, 1.2, 1.45] {
            let wish = guess.map { $0 * pace }, off = log(pace * whole / max(0.3, min(voiced, whole * 1.6)))
            func begin(_ k: Int, _ i: Int) -> Double {
                let f = a + i * grid
                var c = -2 * Double(max(s.hit[f], s.hit[min(b, f + 1)]))
                if !s.on[min(b, f + 3)] { c += 2 }                                    // nobody is singing here
                else if !s.on[max(0, f - 4)] { c -= 0.5 }                             // after a breath
                if let m = marks[k] { let d = (Double(f) / 100 - m) / 0.09; c += min(4, d * d * 0.5) }
                return c
            }
            var cost = (0..<size).map { i -> Double in let d = (Double(a + i * grid) / 100 - start) / 0.22; return begin(0, i) + min(6, d * d * 0.45) }
            var from = [[Int]]()
            for k in 1..<max(1, n) {
                var new = [Double](repeating: .infinity, count: size), back = [Int](repeating: 0, count: size)
                let w = wish[k - 1], far = min(size, Int(max(0.9, w * 3.2) * 100) / grid + 60)
                for i in k * 2..<size {
                    let here = begin(k, i)
                    var low = Double.infinity, who = 0
                    for j in max(0, i - far)..<i - 1 where cost[j] < low + 2 {
                        // Silence doesn't count: a pause isn't part of the word
                        let sung = Double(s.sung(a + j * grid, a + i * grid)) / 100, d = log(max(0.04, sung) / w), c = cost[j] + 2 * d * d
                        if c < low { low = c; who = j }
                    }
                    new[i] = low + here; back[i] = who
                }
                cost = new; from.append(back)
            }
            // The last word still needs time before the next line
            for i in 0..<size where cost[i] < .infinity { let left = Double(s.sung(a + i * grid, min(b, Int(next * 100)))) / 100, d = log(max(0.04, left) / max(0.08, wish[n - 1])); cost[i] += left < wish[n - 1] ? 0.6 * d * d : 0.25 * d * d }
            guard let end = cost.indices.min(by: { cost[$0] < cost[$1] }), cost[end] < .infinity else { continue }
            let total = cost[end] + 0.8 * off * off
            if total < best.cost { var at = [end]; for b in from.reversed() { at.append(b[at.last!]) }; best = (total, at.reversed()) }
        }
        guard best.at.count == n else { return nil }
        var out: [Double] = []
        for k in 0..<n {
            let f = a + best.at[k] * grid, stop = k + 1 < n ? a + best.at[k + 1] * grid : min(s.on.count - 1, Int(next * 100) + 10)
            // It ends with the next word, or when the voice does
            var e = stop; while e > f + 8, !s.on[e - 1] { e -= 1 }
            if k + 1 == n { var g = f + 8; while g < stop { if !s.on[g], s.sung(g, g + 25) < 4 { break }; g += 1 }; e = min(e, g) }
            let clear = marks[k].map { abs($0 - Double(f) / 100) < 0.2 } == true ? 1 : Double(s.hit[max(0, f - 1)...min(s.hit.count - 1, f + 3)].max() ?? 0)
            out += [Double(f) / 100, max(Double(f) / 100 + 0.08, Double(e) / 100), (clear * 100).rounded() / 100]
        }
        // When hardly any word begins where something is heard, the guess from the lyrics is as good
        let heard = (0..<n).filter { out[$0 * 3 + 2] >= 0.15 }.count
        return Double(heard) >= Double(n) * 0.55 ? out : nil
    }

    // MARK: Which recognized word is which

    struct Said: Sendable { let text: String, start: Double, end: Double, sure: Double }
    nonisolated static func match(_ said: [Said], _ raw: [LyricLine]) -> [Int: [Int: Double]] {
        let (spots, heard, pairs) = pair(said, raw)
        return pairs.reduce(into: [:]) { $0[spots[$1.0].line, default: [:]][spots[$1.0].word] = heard[$1.1].start }
    }

    // A swear that's sung but not written down sits between two words that were both heard, and that follow each other in
    // the lyrics. When the lyrics do have a word there, the recognition just got that one wrong.
    nonisolated static func unwritten(_ said: [Said], _ raw: [LyricLine]) -> [[Double]] {
        let (spots, heard, pairs) = pair(said, raw)
        let found = Dictionary(pairs.map { ($0.1, $0.0) }, uniquingKeysWith: { a, _ in a })
        return heard.indices.compactMap { j in
            let w = heard[j]
            guard found[j] == nil, w.sure > 0.5, Swears.has(w.text), let a = (0..<j).last(where: { found[$0] != nil }), let b = (j + 1..<heard.count).first(where: { found[$0] != nil }), j - a <= 3, b - j <= 3,
                  found[b]! == found[a]! + 1, w.start > heard[a].start + 0.05, heard[b].start > w.start + 0.05, heard[b].start - heard[a].start < 4, !spots[found[a]!].stars, !spots[found[b]!].stars else { return nil }
            return [w.start, min(max(w.end, w.start + 0.2), heard[b].start)]
        }
    }

    struct Spot { let line: Int, word: Int, text: [UInt8], stars: Bool, at: Double }
    nonisolated static func pair(_ said: [Said], _ raw: [LyricLine]) -> ([Spot], [Said], [(Int, Int)]) {
        var spots: [Spot] = []
        for (n, l) in raw.enumerated() { for (k, w) in l.words.enumerated() { let t = Words.split(w.text).joined(); spots.append(Spot(line: n, word: k, text: Array(t.utf8), stars: t.isEmpty && w.text.contains("*"), at: w.start)) } }
        let heard = said.map { (Array(Words.split($0.text).joined().utf8), $0) }.filter { !$0.0.isEmpty }
        guard !spots.isEmpty, !heard.isEmpty else { return (spots, [], []) }
        // The longest way through both in the same order, where the times are close enough
        let m = heard.count, n = spots.count
        var table = [[Float]](repeating: [Float](repeating: 0, count: m + 1), count: n + 1)
        func same(_ i: Int, _ j: Int) -> Float {
            let d = abs(spots[i].at - heard[j].1.start)
            guard d < 2 else { return 0 }
            let like = spots[i].stars ? (Swears.has(heard[j].1.text) ? 1 : 0) : Float(Words.alike(spots[i].text, heard[j].0))
            return like > 0 ? like - Float(d) * 0.25 : 0
        }
        for i in 1...n { for j in 1...m { let s = same(i - 1, j - 1); table[i][j] = max(table[i - 1][j], table[i][j - 1], s > 0 ? table[i - 1][j - 1] + s : 0) } }
        var out: [(Int, Int)] = [], i = n, j = m
        while i > 0, j > 0 {
            let s = same(i - 1, j - 1)
            if s > 0, table[i][j] == table[i - 1][j - 1] + s { out.append((i - 1, j - 1)); i -= 1; j -= 1 } else if table[i - 1][j] >= table[i][j - 1] { i -= 1 } else { j -= 1 }
        }
        return (spots, heard.map(\.1), out.reversed())
    }
}

// The speech recognition that comes with iOS 26. It's made for talking, so it only gives hints.
enum Recognizer {
    static func words(_ voice: [Float], _ text: String) async -> [Ears.Said] {
        guard #available(iOS 26.0, *) else { return [] }
        return (try? await hear(voice, text)) ?? []
    }

    @available(iOS 26.0, *)
    private static func hear(_ voice: [Float], _ text: String) async throws -> [Ears.Said] {
        guard SpeechTranscriber.isAvailable, let language = NLLanguageRecognizer.dominantLanguage(for: text), let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language.rawValue)) else { return [] }
        let ear = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        // iOS fetches the language once, if it isn't there yet
        if let more = try await AssetInventory.assetInstallationRequest(supporting: [ear]) { try await more.downloadAndInstall() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [ear]), let mine = AVAudioFormat(standardFormatWithSampleRate: Unmix.rate, channels: 1), let change = AVAudioConverter(from: mine, to: format) else { return [] }
        let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self), analyzer = SpeechAnalyzer(modules: [ear])
        let listener = Task { () -> [Ears.Said] in
            var out: [Ears.Said] = []
            for try await r in ear.results {
                for run in r.text.runs {
                    guard let t = run.audioTimeRange else { continue }
                    let parts = String(r.text[run.range].characters).split(whereSeparator: \.isWhitespace).map(String.init)
                    // Usually one word; otherwise they share the time
                    for (i, p) in parts.enumerated() { let long = t.duration.seconds / Double(parts.count); out.append(.init(text: p, start: t.start.seconds + Double(i) * long, end: t.start.seconds + Double(i + 1) * long, sure: run.transcriptionConfidence ?? 0.5)) }
                }
            }
            return out
        }
        try await analyzer.start(inputSequence: input)
        let piece = Int(Unmix.rate * 2)
        for at in stride(from: 0, to: voice.count, by: piece) {
            let n = min(piece, voice.count - at)
            guard let b = AVAudioPCMBuffer(pcmFormat: mine, frameCapacity: AVAudioFrameCount(n)), let o = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(n) * format.sampleRate / Unmix.rate) + 64) else { break }
            b.frameLength = AVAudioFrameCount(n); voice.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress! + at, count: n) }
            var given = false
            change.convert(to: o, error: nil) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return b }
            if o.frameLength > 0 { feed.yield(AnalyzerInput(buffer: o)) }
        }
        feed.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await listener.value
    }
}

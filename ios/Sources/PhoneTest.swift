#if DEBUG
import AVFoundation
import os
import SwiftUI

// Used by the automatic build on a simulated iPhone. Not part of the released app.
// Counts how evenly the screen is refreshed
@MainActor
final class Pace: NSObject {
    private var link: CADisplayLink?, last = 0.0, count = 0, longest = 0.0, began = CACurrentMediaTime()
    override init() { super.init(); link = CADisplayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) }
    @objc private func tick(_ l: CADisplayLink) { let t = CACurrentMediaTime(); if last > 0 { longest = max(longest, t - last) }; last = t; count += 1 }
    func stop() -> (Int, Int) { link?.invalidate(); return (Int(Double(count) / (CACurrentMediaTime() - began)), Int(longest * 1000)) }
}

// Watches the rows of a list on the screen: do they stand still, and did the red buttons come in?
@MainActor
final class Shaking: NSObject {
    private var link: CADisplayLink?, xs: [CGFloat] = [], list: UICollectionView?
    static func find(_ v: UIView) -> UICollectionView? { if let c = v as? UICollectionView { return c }; for s in v.subviews.reversed() { if let c = find(s) { return c } }; return nil }
    static func top() -> UICollectionView? {
        guard var c = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first(where: \.isKeyWindow)?.rootViewController else { return nil }
        while let n = c.presentedViewController { c = n }
        return find(c.view)
    }
    static func inset() -> CGFloat { guard let l = top(), let c = l.visibleCells.min(by: { $0.frame.minY < $1.frame.minY }) else { return -1 }; return c.contentView.layer.presentation()?.frame.minX ?? -1 }
    override init() { super.init(); list = Shaking.top(); link = CADisplayLink(target: self, selector: #selector(look)); link?.add(to: .main, forMode: .common) }
    @objc private func look() { if let c = list?.visibleCells.min(by: { $0.frame.minY < $1.frame.minY }), let x = c.contentView.layer.presentation()?.frame.minX { xs.append(x) } }
    // How far the row travelled in all, back and forth
    func stop() -> (CGFloat, Int) { link?.invalidate(); return (zip(xs, xs.dropFirst()).reduce(0) { $0 + abs($1.1 - $1.0) }, xs.count) }
}

private final class Halves: VoiceRemover, @unchecked Sendable {
    let edge = 3072, chunk = 1024 * 255, runs = OSAllocatedUnfairLock(initialState: 0)
    func run(_ sides: [[Float]]) throws -> [[Float]] { usleep(150_000); runs.withLock { $0 += 1 }; return sides.map { $0.map { $0 * 0.5 } } }
}

// A made-up cover with everything that's hard: flames in front of a glow and smoke, and a bush
enum Flames {
    private static func shapes(_ c: CGContext, _ n: Double, _ depth: Bool) {
        var seed: UInt64 = 11; func dice() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
        for (x, top, wide, lean) in [(0.33, 0.20, 0.05, 0.05), (0.50, 0.10, 0.06, -0.03), (0.60, 0.22, 0.045, 0.03), (0.44, 0.33, 0.03, 0.01)] {
            for (k, color) in [(1.0, CGColor(red: 1, green: 0.55, blue: 0.12, alpha: 1)), (0.6, CGColor(red: 1, green: 0.95, blue: 0.75, alpha: 1))] {
                let p = CGMutablePath(); var left: [CGPoint] = [], right: [CGPoint] = []
                for i in 0...30 { let t = Double(i) / 30, y = top + (0.56 - top) * t, m = x + lean * sin(t * 5) * (1 - t), w = wide * k * (0.12 + t) * (1 + 0.25 * sin(t * 17)); left.append(CGPoint(x: (m - w / 2) * n, y: (1 - y) * n)); right.append(CGPoint(x: (m + w / 2) * n, y: (1 - y) * n)) }
                p.addLines(between: left + right.reversed()); p.closeSubpath(); c.addPath(p); c.setFillColor(depth ? CGColor(gray: 0.72, alpha: 1) : color); c.fillPath()
            }
        }
        for _ in 0..<520 {
            let a = dice() * 2 * .pi, r = 0.21 * dice().squareRoot(), x = 0.47 + r * cos(a) * 1.25, y = 0.60 + r * sin(a) * 0.62, s = 0.012 + 0.02 * dice()
            c.saveGState(); c.translateBy(x: x * n, y: (1 - y) * n); c.rotate(by: dice() * 6); let p = dice(), q = dice()       // the same leaves in the picture and in its depth
            c.setFillColor(depth ? CGColor(gray: 0.66 + 0.2 * (1 - r / 0.21), alpha: 1) : CGColor(red: 0.25 + 0.5 * p, green: 0.3 + 0.3 * q, blue: 0.08, alpha: 1)); c.fillEllipse(in: CGRect(x: -s * n / 2, y: -s * n / 6, width: s * n, height: s * n / 3)); c.restoreGState()
        }
    }
    static func draw(_ n: Int, depth: Bool) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: n, height: n), format: f).image { r in
            let c = r.cgContext, N = Double(n); c.translateBy(x: 0, y: N); c.scaleBy(x: 1, y: -1); c.setFillColor(CGColor(gray: 0.04, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            if !depth {
                func glow(_ x: Double, _ y: Double, _ s: Double, _ k: [CGColor]) { c.drawRadialGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: k as CFArray, locations: nil)!, startCenter: CGPoint(x: x * N, y: (1 - y) * N), startRadius: 0, endCenter: CGPoint(x: x * N, y: (1 - y) * N), endRadius: s * N, options: []) }
                glow(0.14, 0.38, 0.34, [CGColor(red: 0.24, green: 0.26, blue: 0.36, alpha: 1), CGColor(red: 0.04, green: 0.04, blue: 0.06, alpha: 0)])
                glow(0.52, 0.36, 0.36, [CGColor(red: 0.62, green: 0.27, blue: 0.07, alpha: 0.95), CGColor(red: 0.2, green: 0.06, blue: 0.02, alpha: 0)])
            }
            shapes(c, N, depth)
        }
    }
    static func depth() -> [Float]? { draw(512, depth: true).cgImage.map { let b = Deep.bytes($0, 512, 512); return (0..<512 * 512).map { Float(b[$0 * 4]) / 255 } } }
}

@_silgen_name("proc_pid_rusage") private func processUsage(_ pid: Int32, _ flavor: Int32, _ out: UnsafeMutableRawPointer) -> Int32

@MainActor
enum PhoneTest {
    static let openPlayer = Notification.Name("test.open"), closePlayer = Notification.Name("test.close"), show = Notification.Name("test.show"), tab = Notification.Name("test.tab"), story = Notification.Name("test.story"), slide = Notification.Name("test.slide"), photo = Notification.Name("test.photo"), look = Notification.Name("test.look"), finger = Notification.Name("test.finger"), page = Notification.Name("test.page")
    nonisolated static func say(_ s: String) { print("TEST " + s); fflush(stdout) }
    static var parties = 0                          // how many confetti showers are on screen
    static var stories = 0                          // how many Replay stories are open
    static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    // Asks the build machine for a screenshot and waits until it has been taken
    static func shot(_ name: String) async {
        say("SHOT \(name)")
        let done = Playlist.music.appendingPathComponent("shot-\(name)")
        for _ in 0..<150 where !FileManager.default.fileExists(atPath: done.path) { await wait(0.2) }
        try? FileManager.default.removeItem(at: done)
    }

    static func runIfAsked(_ p: Player) {
        guard CommandLine.arguments.contains("--selftest") else { return }
        Task {
            var bad = 0
            @MainActor func check(_ ok: Bool, _ what: String) { say((ok ? "ok    " : "FAIL  ") + what); if !ok { bad += 1 } }
            while p.scanning { await wait(0.1) }
            check(NativeDecoder.ready, "Atmos library loads")
            let songs = p.library.values.sorted { $0.id < $1.id }
            for s in songs { say("song  \(s.url.lastPathComponent): \(s.title) | \(s.artist) | \(s.fullQualityText) | \(s.losslessText) | atmos \(s.atmosText) | \(s.timeText)") }
            check(songs.count >= 9, "found \(songs.count) songs")
            if CommandLine.arguments.contains("looks") { await looks(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("queue") { p.volume = 0; p.start(songs[0], from: songs); await party(p, check); await upNext(p, Array(songs.prefix(5)), check); await browse(p, songs, check); await upNextList(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("midnight") { await midnight(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("deep") { await deep(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("speed") { await speed(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("calm") { await calm(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("steady") { await steady(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("ears") { await ears(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            if CommandLine.arguments.contains("fresh") { await fresh(p, songs, check); say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return }
            await pieces(p, songs, check)
            for name in ["06 surround.m4a", "07 raw.ec3"] {
                guard let s = songs.first(where: { $0.url.lastPathComponent == name }) else { continue }
                let path = s.id
                let (frames, spread) = await Task.detached { () -> (Int, Int) in
                    var n = 0, loud = 0
                    NativeDecoder.scenes(path, from: 0) { head in n += 1; if stride(from: 8, to: head.count - 48, by: 5).contains(where: { head[$0] > 90 }) { loud += 1 }; return true }
                    return (n, loud)
                }.value
                check(frames > 200 && spread > 100, "\(name): unpacked \(frames) frames, sound heard in \(spread)")
            }
            let feedSong = songs.first { $0.url.lastPathComponent == "06 surround.m4a" }!
            let feed = SceneFeed(feedSong); await wait(2)
            check(feed.spots(3) != nil && (feed.spectrum(3)?.max() ?? 0) > 0.3, "sound positions and visualizer are ready"); feed.stop()

            for s in songs {
                p.start(s, from: songs); await wait(2.5)
                let t = p.av.currentTime().seconds, f = s.url.lastPathComponent
                if f.contains("broken") { check(p.problem != nil, "\(f) reports a problem"); continue }
                check(t > 0.5 && p.problem == nil, "\(f) plays, at \(String(format: "%.2f", t)) s, cover \(p.cover != nil), lyrics \(p.lyrics?.count ?? 0)")
            }
            let s = songs.first { Lyrics.forSong($0.url) != nil }!
            p.repeats = .one; p.start(s, from: songs); await wait(1); p.seek(3.2); await wait(0.7); check(p.lyricIndex == 1, "lyrics jump to the right line: \(p.lyricIndex)"); await wait(2); check(p.lyricIndex == 2, "and follow along: \(p.lyricIndex)")
            p.toggle(); await wait(0.4); check(!p.playing, "pause"); p.toggle(); await wait(0.6); check(p.playing, "resume")
            let list = p.create("Self test", Array(songs.prefix(3)))
            let text = (try? String(contentsOf: list.url, encoding: .utf8)) ?? ""
            check(Playlist.load(list.url)?.songs == songs.prefix(3).map(\.id) && text.contains("../01 alac.m4a") && !text.contains("/var/"), "playlist survives the app moving")
            let long = songs.first { $0.url.lastPathComponent.hasPrefix("11") }!
            @MainActor func total() -> Double { History.shared.all.filter { $0.title == long.title }.reduce(0) { $0 + $1.seconds } }
            let before = total(); p.repeats = .off; p.start(long, from: songs); await wait(4); p.seek(30); await wait(4); p.halt("test"); await wait(0.5)
            let counted = total() - before; check(counted > 6 && counted < 9, "8 seconds of listening with a jump in it counts as \(String(format: "%.1f", counted)) s")
            p.volume = 0
            p.repeats = .off; p.repeats = .one; p.start(long, from: songs); p.playNext([songs[4]]); p.playLast([songs[1]])
            await shot("1-songs")
            NotificationCenter.default.post(name: openPlayer, object: nil); await wait(1.5)
            NotificationCenter.default.post(name: show, object: "Cover"); await shot("2-player")
            NotificationCenter.default.post(name: show, object: "Lyrics"); await shot("3-lyrics")
            NotificationCenter.default.post(name: show, object: "queue"); await wait(0.5); await shot("4-queue"); NotificationCenter.default.post(name: show, object: "queue"); await wait(1)
            p.pretendAtmos()
            p.room.now = { sounds() }
            p.room.spectrum = { (0..<48).map { i in 0.45 + 0.35 * sin(Double(i) * 0.4 + Date().timeIntervalSinceReferenceDate * 3) } }
            NotificationCenter.default.post(name: show, object: "3D room"); await shot("5-room")
            NotificationCenter.default.post(name: show, object: "fancy"); await wait(1); await shot("6-fancy")
            check(p.room.shown.contains { $0 > 0.3 }, "3D room is running")
            let pace = Pace(); await wait(5); let r = pace.stop(); say("smoothness while a song is unpacked: \(r.0) frames a second, longest pause \(r.1) ms")
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { say("rotate: \($0.localizedDescription)") } }
            await wait(2); await shot("7-fancy-wide")
            p.delete(list)
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
            p.halt("test"); await lockScreen(songs, check)
            p.volume = 0.3; p.start(long, from: songs); await wait(1.5); await shot("a-island")
            say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED")
        }
    }

    // The new parts on their own: queue order, statistics, history on disk, share pictures and the lock screen video
    static func pieces(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        p.volume = 0
        let few = Array(songs.prefix(5))
        func titles() -> [String] { p.queue.map { String($0.song.url.lastPathComponent.prefix(2)) } }
        p.shuffle = false; p.start(few[1], from: few); p.playNext([few[4]]); p.playNext([few[3]]); p.playLast([few[0]])
        check(titles() == ["01", "02", "04", "05", "03", "04", "05", "01"] && p.place == 1, "Play Next and Play Last: \(titles())")
        p.step(1); check(p.current == few[3] && p.place == 2, "the queued song plays next")
        p.shuffle = true; check(p.upNext.first?.song == few[4] && p.queue.last?.song == few[0] && p.queue.count == 7, "queued songs stay put when shuffling: \(titles())"); p.shuffle = false
        p.moveUpNext(IndexSet(integer: 0), 2); let count = p.queue.count; p.removeUpNext(IndexSet(integer: 0)); check(p.queue.count == count - 1, "reorder and remove")
        await upNext(p, few, check)
        p.halt("test")

        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        func l(_ t: String, _ a: String, _ m: Int, _ d: Int, _ s: Double, _ atmos: Bool = false) -> Listen { Listen(title: t, artist: a, album: "Album " + a, genre: "Pop", path: t, start: cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 20))!, seconds: s, length: 200, atmos: atmos) }
        let made = [l("A", "One", 1, 1, 200), l("A", "One", 1, 2, 200), l("B", "Two & One", 1, 3, 190, true), l("C", "Simon & Garfunkel", 1, 5, 180), l("A", "One", 3, 1, 10), l("Old", "One", 1, 1, 999)]
        var with = made; with[5].start = cal.date(from: DateComponents(year: 2025, month: 6, day: 1))!
        let s = Stats(with, Stats.range(.year, made[0].start, cal), cal)
        check(s.seconds == 780 && s.plays == 4 && s.songs.first?.name == "A" && s.songs.first?.plays == 2, "minutes and plays add up, last year is left out")
        check(s.artists.first?.name == "One" && s.artists.first?.seconds == 600 && s.artists.contains { $0.name == "Simon & Garfunkel" } && s.artists.contains { $0.name == "Two" }, "artists: \(s.artists.map { "\($0.name) \(Int($0.seconds))" })")
        check(s.streak == 3 && s.months[0] == 770 && s.months[2] == 10 && s.hours[20] == 780 && s.atmos == 190 && s.topAtmos?.name == "B", "streak, months, hours and Atmos time")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let h = History(folder: folder); h.hear(songs[0], 20); h.hear(songs[1], 3); h.hear(songs[2], 40)
        let again = History(folder: folder)
        check(h.all.count == 2 && again.listens.count == 2 && again.listens.last?.seconds == 40, "history survives the app being closed mid-song (\(again.listens.count) kept)")

        let year = Sample.year(songs.filter { !$0.unreadable }, 2026), story = Story(year: 2026, stats: Stats(year, Stats.range(.year, made[0].start)), sample: true)
        check(story.stats.seconds > 36000 && story.stats.streak > 20 && story.slides.count >= 10, "made-up year: \(Stats.time(story.stats.seconds)), \(story.slides.count) slides, streak \(story.stats.streak)")
        var art: [String: UIImage] = [:]
        for path in story.wanted { art[path] = await Library.cover(Playlist.music.appendingPathComponent(path)) }
        let out = Playlist.music.appendingPathComponent("test-cards"); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var good = 0
        for (i, slide) in story.slides.enumerated() { if let c = ReplayCard.picture(story, slide, art), Int(c.size.width * c.scale) == 1080 { good += 1; try? c.pngData()?.write(to: out.appendingPathComponent("card-\(i + 1)-\(slide.rawValue).png")) } }
        check(good == story.slides.count, "\(good) share pictures made")

        NotificationCenter.default.post(name: tab, object: 2); await wait(1); await shot("8-replay")
        NotificationCenter.default.post(name: PhoneTest.story, object: story); await wait(2.5)
        NotificationCenter.default.post(name: PhoneTest.slide, object: 1); await wait(2); await shot("9-story")
        NotificationCenter.default.post(name: PhoneTest.story, object: nil); await wait(1)
        NotificationCenter.default.post(name: tab, object: 0); await wait(0.5)
    }

    // What changed last, on its own so there are pictures quickly
    static func looks(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        p.volume = 0; p.shuffle = false; p.repeats = .off
        // Word timing: worked out from the lines, or read from the file
        let guess = Lyrics.parse("[00:01.00]one two three\n[00:03.00]four five sixes\n[00:05.00]seven eight\n[00:20.00]nine ten eleven")!
        check(guess.allSatisfy { $0.words.count == $0.text.split(separator: " ").count && abs($0.words[0].start - $0.time!) < 0.001 && zip($0.words, $0.words.dropFirst()).allSatisfy { $0.end <= $1.start + 0.001 } } && guess[0].words.last!.end <= 3 && guess[2].words.last!.end < 8, "words get their time from the lines: \(guess.map { String(format: "%.1f-%.1f", $0.words[0].start, $0.words.last!.end) })")
        let exact = Lyrics.parse("[00:01.00]<00:01.00>one <00:01.50>two<00:01.80>fold <00:02.50>three<00:02.90>\n[00:05.00]four")!
        check(exact[0].text == "one twofold three" && exact[0].words == [.init(text: "one", start: 1, end: 1.5), .init(text: "twofold", start: 1.5, end: 2.5), .init(text: "three", start: 2.5, end: 2.9)], "exact word times are used: \(exact[0].words)")
        check(Lyrics.parse("[00:01.00]きょうは good 日\n[00:04.00]x")![0].words.map(\.text) == ["きょ", "う", "は", "good", "日"], "lines without spaces are split by character")
        let ohs = Lyrics.parse("[00:01.00]Oh-oh-oh, well-known\n[00:04.00]x")![0].words; check(ohs.map(\.text) == ["Oh-", "oh-", "oh,", "well-", "known"] && ohs.map(\.glued) == [true, true, false, true, false], "words with dashes light up part by part")
        if let sing = songs.first(where: { $0.url.lastPathComponent.hasPrefix("11") }) {
            p.start(sing, from: songs); await wait(1); NotificationCenter.default.post(name: openPlayer, object: nil); await wait(1.5)
            NotificationCenter.default.post(name: show, object: "Lyrics"); await wait(1)
            // Paused at a set moment, so every picture shows the same
            for (name, t) in [("d-words", 9.3), ("e-dots", 17.5)] { p.halt("test"); p.seek(t - 1.5); await wait(0.5); p.toggle(); await wait(1.5); p.halt("test"); await wait(1.2); say("\(name) at \(String(format: "%.2f", p.av.currentTime().seconds)), line \(p.lyricIndex)"); await shot(name) }
            // Lyrics may only move up and down
            func sideways(_ v: UIView) -> CGFloat { ((v as? UIScrollView).map { [abs($0.contentOffset.x + $0.adjustedContentInset.left)] } ?? []).max().map { max($0, v.subviews.map(sideways).max() ?? 0) } ?? v.subviews.map(sideways).max() ?? 0 }
            var slid: CGFloat = 0
            p.toggle(); let pace = Pace(); p.seek(1)
            for _ in 0..<100 { await wait(0.1); for w in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) { slid = max(slid, sideways(w)) } }
            check(slid < 0.5, "lyrics don't slide sideways: \(String(format: "%.1f", slid)) points, line \(p.lyricIndex)")
            let r = pace.stop(); say("smoothness while lyrics move: \(r.0) frames a second, longest pause \(r.1) ms")
            p.halt("test"); NotificationCenter.default.post(name: show, object: "Cover")
            await blend(p, songs, check)
            await swearing(p, songs, check)
            await extras(p, songs, check)
            await karaoke(p, songs, check)
            NotificationCenter.default.post(name: closePlayer, object: nil); await wait(1)
        }

        // Closed and opened again: a second player reads what the first one left behind
        let some = Array(songs.filter { !$0.unreadable }.prefix(5)), long = songs.first { $0.url.lastPathComponent.hasPrefix("11") }!
        p.start(long, from: some + [long]); p.playNext([some[2]]); p.playLast([some[0]]); await wait(1); p.seek(21.4); await wait(1.6); p.halt("test"); await wait(0.6)
        let was = p.av.currentTime().seconds, order = p.queue.map(\.song), kinds = p.queue.map(\.kind)
        let again = Player(); await again.refresh(); await wait(1.5)
        check(again.current == long && again.queue.map(\.song) == order && again.queue.map(\.kind) == kinds && again.place == p.place && !again.playing, "queue comes back after closing the app: \(again.queue.count) songs, place \(again.place)")
        check(abs(again.av.currentTime().seconds - was) < 0.3 && abs(again.position - was) < 0.3, "at the same second, paused: \(String(format: "%.2f and %.2f", was, again.av.currentTime().seconds))")
        again.volume = 0; again.toggle(); await wait(1.2); check(again.playing && again.av.currentTime().seconds > was + 0.4, "and plays on from there"); again.av.pause(); await wait(0.3)

        let marks = Marks.shared, covered = songs.filter { $0.url.lastPathComponent.hasPrefix("1") }
        marks.pin(covered[2], true); marks.pin(covered[5], true)
        check(marks.sort(songs).pinned == [covered[5], covered[2]] && marks.sort(songs).rest.count == songs.count - 2 && Marks().pinned(covered[2]), "pins go on top, newest first, and are remembered")
        let mix = p.create("Night drive", covered), run = p.create("Morning run", [songs[0]]), rock = p.create("Rock", Array(covered.prefix(1)))
        marks.set(.init(symbol: "figure.run", color: Marks.colors[3]), for: run); marks.set(.init(symbol: "guitars.fill", color: Marks.colors[0]), for: rock)
        check(Marks().icon(run)?.symbol == "figure.run" && marks.icon(mix) == nil && Marks.symbols.allSatisfy { UIImage(systemName: $0) != nil }, "playlist icons are remembered, and all \(Marks.symbols.count) symbols exist")
        let extra = covered.filter { !marks.pinned($0) } + [songs[0], songs[1], songs[2]]
        for s in extra { p.togglePin(s) }
        check(marks.sort(songs).pinned.count == Marks.most && p.notice != nil, "six pins at most: \(marks.sort(songs).pinned.count)"); p.notice = nil
        await wait(2); await shot("b-pins"); for s in extra { marks.pin(s, false) }; NotificationCenter.default.post(name: tab, object: 3); await wait(1.5); await shot("c-artists"); NotificationCenter.default.post(name: tab, object: 1); await wait(1); await shot("c-playlists")
        for l in [mix, run, rock] { marks.set(nil, for: l); p.delete(l) }; marks.pin(covered[2], false); marks.pin(covered[5], false)
        NotificationCenter.default.post(name: tab, object: 0)
    }

    static func swearing(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        let yes = ["Fuck", "fuckin\u{2019}", "shit,", "f**k", "f***", "BITCHES!", "Motherfucker", "Scheiße", "mierda"], no = ["shiitake", "class", "Scunthorpe", "assassin", "cocktail", "peacock", "signal", "damn", "passion", "Dickens", "vergangen", "Reputation", "wanken"]
        check(yes.allSatisfy { Swears.has($0) } && !no.contains { Swears.has($0) } && Swears.has("dick") && !Swears.has("dick", german: true), "swears are told apart: missed \(yes.filter { !Swears.has($0) }), wrong \(no.filter { Swears.has($0) })")
        guard let s = songs.first(where: { $0.url.lastPathComponent.hasPrefix("12") }), let raw = Lyrics.forSong(s.url), let word = raw[1].words.first(where: { $0.text == "shit" }) else { check(false, "the song with a swear is there"); return }
        let clean = Swears.clean(raw), b = Swears.bleeps(raw, careful: false), c = Swears.bleeps(raw, careful: true)
        check(clean[1].text == "This damn antenna is full of s*** today" && clean[1].words[6].text == "s***" && clean[0] == raw[0], "lyrics are starred out: \(clean[1].text)")
        check(b.count == 1 && b[0].lowerBound < word.start && b[0].upperBound > word.end && b[0].upperBound - b[0].lowerBound < 2 && c.count == 1 && c[0].lowerBound < 4 && c[0].upperBound > b[0].upperBound - 0.01, "bleep from \(b), careful \(c)")
        // Every sound in the same place: a voice in the middle, something else on the left
        let k = Backing(); k.format = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsNonInterleaved, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        k.bleep([1.0...1.5])
        func strength(_ at: Double, _ hz: Double) -> Double {
            var left = (0..<9600).map { i in Float(0.3 * sin(2 * .pi * 300 * (at + Double(i) / 48000))) }, right = left; let list = AudioBufferList.allocate(maximumBuffers: 2); defer { free(list.unsafeMutablePointer) }
            left.withUnsafeMutableBytes { l in right.withUnsafeMutableBytes { r in list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 38400, mData: l.baseAddress); list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 38400, mData: r.baseAddress); k.mix(list.unsafeMutablePointer, 9600, at: at) } }
            var x = 0.0, y = 0.0; for i in 2400..<9600 { let a = 2 * .pi * hz * (at + Double(i) / 48000); x += Double(left[i]) * sin(a); y += Double(left[i]) * cos(a) }; return (x * x + y * y).squareRoot() / 3600
        }
        let before = strength(0.5, 300), voice = strength(1.1, 300), beep = strength(1.2, 1000), after = strength(1.8, 300), quiet = strength(2.2, 1000)
        check(abs(before - 0.3) < 0.01 && abs(voice - 0.06) < 0.01 && abs(beep - 0.07) < 0.01 && abs(after - 0.3) < 0.01 && quiet < 0.002, "bleep covers the voice: \(voice) of \(before), beep \(beep), then \(after) and \(quiet)")
        // The scratch: the word is gone, and what was there before it is heard instead
        let sc = Backing(); sc.format = k.format; sc.style(scratch: true); sc.bleep([1.0...1.5]); var heard: [Float] = []
        for n in 0..<20 { let from = Double(n) * 0.1, list = AudioBufferList.allocate(maximumBuffers: 2); defer { free(list.unsafeMutablePointer) }
            var l = (0..<4800).map { i -> Float in let t = from + Double(i) / 48000; return Float(0.3 * sin(2 * .pi * (t > 0.99 && t < 1.51 ? 700.0 : 250) * t)) }, r = l
            l.withUnsafeMutableBytes { a in r.withUnsafeMutableBytes { b in list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 19200, mData: a.baseAddress); list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 19200, mData: b.baseAddress); sc.mix(list.unsafeMutablePointer, 4800, at: from) } }; heard += l }
        func part(_ a: Double, _ b: Double) -> ArraySlice<Float> { heard[Int(a * 48000)..<Int(b * 48000)] }
        func loud(_ s: ArraySlice<Float>) -> Float { (s.reduce(0) { $0 + $1 * $1 } / Float(s.count)).squareRoot() }
        func tone(_ s: ArraySlice<Float>, _ hz: Double) -> Double { var x = 0.0, y = 0.0; for (i, v) in s.enumerated() { let a = 2 * .pi * hz * Double(i) / 48000; x += Double(v) * sin(a); y += Double(v) * cos(a) }; return 2 * (x * x + y * y).squareRoot() / Double(s.count) }
        let jump = zip(heard, heard.dropFirst()).map { abs($1 - $0) }.max() ?? 1, mid = part(1.06, 1.44)
        check(tone(mid, 700) < 0.03 && loud(mid) > 0.05 && loud(mid) < 0.22 && abs(loud(part(0.5, 0.9)) - 0.212) < 0.01 && abs(loud(part(1.6, 1.9)) - 0.212) < 0.01 && jump < 0.12, "scratch: the word is gone (\(String(format: "%.3f", tone(mid, 700)))), loudness \(loud(mid)) of 0.212, no clicks (\(jump))")
        // The mark in the file itself
        func box(_ n: String, _ d: Data) -> Data { var x = Data(withUnsafeBytes(of: UInt32(d.count + 8).bigEndian) { Array($0) }); x += Data(n.utf8); return x + d }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rated.m4a"), value = box("data", Data([0, 0, 0, 21, 0, 0, 0, 0, 1]))
        try? (box("ftyp", Data("M4A 0000".utf8)) + box("mdat", Data(count: 5000)) + box("moov", box("mvhd", Data(count: 100)) + box("udta", box("meta", Data(count: 4) + box("hdlr", Data(count: 25)) + box("ilst", box("trkn", Data(count: 24)) + box("rtng", value)))))).write(to: file)
        check(Explicit.rating(file) == 1 && Explicit.rating(s.url) == nil, "explicit mark in a file is found")
        await Explicit.shared.refresh(p.library)
        check(Explicit.shared.has(s) && Explicit.shared.songs.count == 2, "songs with an E: \(Explicit.shared.songs.sorted())")
        // For real
        Clean.shared.on = true; p.start(s, from: songs); await wait(1.5); let soon = Karaoke.shared.backing.calls; for _ in 0..<30 where Karaoke.shared.backing.calls <= 3 { await wait(0.2) }
        check(p.lyrics?[1].text.contains("s***") == true && p.av.currentItem?.audioMix != nil && Karaoke.shared.backing.calls > 3 && Karaoke.shared.bleeps.count == 1, "bleeping is on for this song, tapped \(soon) times at first and \(Karaoke.shared.backing.calls) now, in the sound: \(p.av.currentItem?.audioMix != nil), playing \(p.playing) at \(p.av.currentTime().seconds) s, \(Karaoke.shared.bleeps.count) places, starred \(p.lyrics?[1].text.contains("s***") == true)")
        NotificationCenter.default.post(name: show, object: "Lyrics"); p.seek(Karaoke.shared.bleeps.first?.lowerBound ?? 5); await wait(0.8); p.halt("test"); await wait(0.6); await shot("a-bleep"); NotificationCenter.default.post(name: show, object: "Cover")
        p.start(songs.first { $0.url.lastPathComponent.hasPrefix("13") } ?? s, from: songs); await wait(1); check(p.av.currentItem?.audioMix == nil, "songs without swears are left alone")
        UserDefaults.standard.set(false, forKey: "bleep"); await wait(0.5); check(!Clean.shared.on, "the switch in the Settings app works"); p.start(s, from: songs); await wait(1)
        check(p.lyrics?[1].text.contains("shit") == true && p.av.currentItem?.audioMix == nil, "and everything is back to normal")
    }

    // One song into the next, likes, artists and the lists that make themselves
    static func blend(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        guard let a = songs.first(where: { $0.url.lastPathComponent.hasPrefix("11") }), let b = songs.first(where: { $0.url.lastPathComponent.hasPrefix("12") }) else { return }
        p.volume = 0.5; p.fade = 6; p.start(a, from: [a, b]); await wait(1); let full = p.av.volume
        p.seek(p.length - 10); let began = Date()
        while p.current == a && Date().timeIntervalSince(began) < 14 { await wait(0.05) }
        let first = (p.av.volume, p.tailVolume); await wait(3); let middle = (p.av.volume, p.tailVolume), at = p.av.currentTime().seconds; await wait(4.2)
        let level: Bool = abs(full - 0.25) < 0.01, begins: Bool = first.0 < 0.08 && first.1 > 0.2, step: Bool = abs(p.blendOffset) < 0.06
        check(p.current == b && level && begins && step, "crossfade starts: new \(first.0), old \(first.1), \(String(format: "%.1f", p.blendOffset * 1000)) ms out of step")
        let new: Bool = middle.0 > 0.1 && middle.0 < 0.24, older: Bool = middle.1 > 0.08 && middle.1 < 0.24
        check(new && older && at > 2, "both play halfway: new \(middle.0), old \(middle.1)")
        check(p.tailVolume == 0 && abs(p.av.volume - full) < 0.01 && p.playing, "and then only the new one: \(p.av.volume)")
        p.start(a, from: [a, b]); await wait(1); p.seek(p.length - 9); await wait(5); let now = p.current == b; p.previous(); await wait(0.6)
        check(now && p.tailVolume == 0 && p.current == a, "skipping during a crossfade stops the old song"); p.fade = 0
        p.seek(p.length - 2); await wait(3.5); check(p.current == b && p.av.volume > 0.24, "no crossfade: the next song starts at full sound"); p.volume = 0

        let m = Marks.shared, had = m.likes(p.library); for s in had { m.like(s, false) }
        m.like(songs[1], true); m.like(songs[3], true); m.like(songs[2], true); m.like(songs[3], false)
        check(Smart.liked.songs(p, plays: [:]) == [songs[2], songs[1]] && Marks().liked(songs[1]) && !Marks().liked(songs[3]), "Liked fills itself, newest first, and is remembered")
        let file = Playlist.folder.appendingPathComponent("pins-and-icons.json"), kept = try? Data(contentsOf: file)
        try? Data("{\"pins\":[\"\(Playlist.short(songs[0].id))\"],\"icons\":{}}".utf8).write(to: file); let old = Marks(); check(old.pinned(songs[0]) && !old.liked(songs[1]), "pins from older versions stay"); if let kept { try? kept.write(to: file) }
        let plays = [Playlist.short(songs[0].id): 2, Playlist.short(songs[4].id): 9]
        check(Smart.mostPlayed.songs(p, plays: plays) == [songs[4], songs[0]] && Smart.atmos.songs(p, plays: [:]).allSatisfy { $0.atmos == true }, "Most Played is in order")
        let artists = Artist.all(p.library), names = artists.map(\.name), stand = songs.first { $0.url.lastPathComponent.hasPrefix("16") }!
        let pattern = artists.first { $0.name == "Test Pattern" }?.songs ?? []
        check(names.contains("The Placeholders") && pattern.contains(stand) && !names.contains(stand.artist), "artists: \(names)")
        check(Smart.album("Ipsum", "The Placeholders").songs(p, plays: [:]).count >= 2, "albums have their songs")
        p.start(a, from: songs); await wait(1); m.like(a, true); NotificationCenter.default.post(name: show, object: "Cover"); await wait(1.2); await shot("a-heart")
        NotificationCenter.default.post(name: show, object: "artist"); await wait(1.5); await shot("a-artist"); NotificationCenter.default.post(name: show, object: "no artist"); await wait(1)
        for s in [songs[1], songs[2], a] { m.like(s, false) }; for s in had.reversed() { m.like(s, true) }
    }

    // Taking songs out of Up Next: the right one goes, and the list doesn't move under the finger
    static func upNext(_ p: Player, _ few: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        // Removing goes by the song itself, also when the next song has started in the meantime
        p.start(few[0], from: few); let doomed = p.upNext[1]; p.step(1); p.removeQueued([doomed.id]); check(!p.queue.contains { $0.id == doomed.id } && p.current == few[1] && p.place == 1 && p.queue.count == few.count - 1, "queue: the right song is removed after a song change")
        p.shuffle = true; check(!p.queue.contains { $0.song == doomed.song }, "queue: a removed song stays away when shuffling"); p.shuffle = false
        p.removeQueued([p.queue[p.place].id]); check(p.queue.count == few.count - 1, "queue: the song that's playing can't be removed"); let ids = p.upNext.map(\.id); p.reorderUpNext(ids.reversed()); check(p.upNext.map(\.id) == ids.reversed(), "queue: reorder")
    }
    // Scrolling in the lyrics while the song goes on
    static func browse(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        func find(_ v: UIView) -> UIScrollView? { if let s = v as? UIScrollView, !(v is UICollectionView), s.contentSize.height > s.bounds.height + 60, s.bounds.height > 150 { return s }; for x in v.subviews.reversed() { if let s = find(x) { return s } }; return nil }
        let post = NotificationCenter.default; p.volume = 0; p.repeats = .one; p.start(songs.first { $0.url.lastPathComponent.hasPrefix("11") }!, from: songs)
        post.post(name: openPlayer, object: nil); await wait(1.5); post.post(name: show, object: "Lyrics"); await wait(1.5); p.seek(0.2); await wait(1)
        guard var c = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let n = c.presentedViewController { c = n }
        guard let v = find(c.view) else { check(false, "scrolling: no lyrics on the screen"); return }
        // First: is this really the list that follows the song?
        let rest = v.contentOffset.y; p.seek(13); await wait(2); let followed = v.contentOffset.y; check(abs(followed - rest) > 20, "scrolling: the lyrics follow the song by themselves, \(Int(rest)) to \(Int(followed)) of \(Int(v.contentSize.height - v.bounds.height))"); p.seek(0.2); await wait(1.5)
        post.post(name: finger, object: true); await wait(0.2); v.setContentOffset(CGPoint(x: 0, y: 130), animated: false); await wait(0.4); let at = v.contentOffset.y, line = p.lyricIndex
        await wait(7.5); p.readLyrics(); await wait(0.8); check(v.window != nil && abs(v.contentOffset.y - at) < 1 && at > 50 && p.lyricIndex > line, "scrolling: stays at \(Int(at)) while the finger is down, now \(Int(v.contentOffset.y)), the song went on from line \(line) to \(p.lyricIndex)")
        post.post(name: finger, object: false); await wait(4); check(abs(v.contentOffset.y - at) < 1, "scrolling: and for a while after that"); await wait(5.5); let back = v.contentOffset.y; check(abs(back - at) > 5, "scrolling: then it goes back to the song: \(Int(back)), at \(String(format: "%.1f", p.av.currentTime().seconds)) s, line \(p.lyricIndex)"); await wait(8); say("scrolling: 8 seconds later \(Int(v.contentOffset.y)), at \(String(format: "%.1f", p.av.currentTime().seconds)) s, line \(p.lyricIndex)")
        p.repeats = .off; post.post(name: show, object: "Cover"); post.post(name: closePlayer, object: nil); await wait(1)
    }
    static func upNextList(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        p.volume = 0; p.shuffle = false; p.repeats = .one; p.start(songs.first { $0.url.lastPathComponent.hasPrefix("11") }!, from: songs.filter { !$0.unreadable })
        NotificationCenter.default.post(name: openPlayer, object: nil); await wait(2); NotificationCenter.default.post(name: show, object: "queue"); await wait(1.5); let calm = QueueList.drawn; await wait(3); check(p.playing && QueueList.drawn - calm <= 1, "queue: the list stays still while music plays, drawn \(QueueList.drawn - calm) times in 3 seconds")
            if let q = p.upNext.first { let n = QueueList.drawn; p.removeQueued([q.id]); await wait(1); check(QueueList.drawn > n && QueueList.drawn < n + 6 && !p.upNext.contains { $0.id == q.id }, "queue: the list follows when a song is removed") }
        await shot("4-queue")
        // Edit, while the music plays
        p.seek(13); await wait(1); let flat = Shaking.inset(), big = NowPlaying.drawn
        NotificationCenter.default.post(name: show, object: "edit"); await wait(1.5); let open = Shaking.inset(), s = Shaking(); await wait(3); let (way, looks) = s.stop()
        check(p.playing && looks > 20 && way < 1 && open > flat + 15, "queue: in Edit the rows move aside (\(Int(flat)) to \(Int(open))) and stay there, moved \(Int(way)) points in 3 seconds")
        check(NowPlaying.drawn - big <= 4, "the player is calm while music plays: drawn \(NowPlaying.drawn - big) times in 4 seconds"); await shot("4-edit")
        // And even if something did draw the player ten times a second
        NotificationCenter.default.post(name: show, object: "edit"); await wait(1)
        let nag = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { p.objectWillChange.send() } }; RunLoop.main.add(nag, forMode: .common)
        NotificationCenter.default.post(name: show, object: "edit"); await wait(1.5); let held = Shaking.inset(), s2 = Shaking(); await wait(2); let (way2, _) = s2.stop(); nag.invalidate()
        say("queue: with the player drawn all the time, the rows are at \(Int(held)) and moved \(Int(way2)) points")
        NotificationCenter.default.post(name: show, object: "queue"); await wait(1); p.repeats = .off
    }

    // Listening to the singer: is a word closer to where it's really said than before?
    static func ears(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        struct Truth: Codable { let words: [[Double]], hidden: Double }
        let root = Playlist.music
        guard let song = songs.first(where: { $0.url.lastPathComponent.hasPrefix("20") }), let raw = Lyrics.forSong(song.url), let d = try? Data(contentsOf: root.appendingPathComponent("test-voice.json")), let truth = try? JSONDecoder().decode(Truth.self, from: d) else { check(false, "ears: no spoken song"); return }
        func off(_ lines: [LyricLine]) -> (mean: Double, worst: Double, near: Int, all: Int) {
            var e: [Double] = []; for (l, t) in zip(lines, truth.words) { for (i, w) in l.words.enumerated() where i * 2 < t.count { e.append(abs(w.start - t[i * 2])) } }
            return (e.reduce(0, +) / Double(max(1, e.count)), e.max() ?? 9, e.filter { $0 < 0.1 }.count, e.count)
        }
        func text(_ o: (mean: Double, worst: Double, near: Int, all: Int)) -> String { String(format: "%.0f ms off on average, %.0f at worst, %d of %d within 0.1 s", o.mean * 1000, o.worst * 1000, o.near, o.all) }
        let before = off(raw); say("ears: guessed from the lines: \(text(before))")
        check(Swears.has("****") && Swears.has("****,") && Swears.has("**") && !Swears.has("*") && Swears.has("f***"), "ears: **** is a swear")
        let bat = Swears.clean([LyricLine(id: 0, time: 1, text: "Go back, go batshit!", words: [.init(text: "batshit!", start: 1, end: 2)])])[0]; check(bat.text == "Go back, go b******!" && bat.words[0].text == "b******!" && !Swears.has("passion") && !Swears.has("class"), "swears inside a word are starred out: \(bat.text)")
        // Words that were heard, next to what's written. Only a real gap in the lyrics can hide a swear.
        func heard(_ t: String, skip: Int? = nil) -> [Ears.Said] { var at = 10.0; return t.split(separator: " ").map { w in defer { at += 0.3 }; return Ears.Said(text: String(w), start: at, end: at + 0.25, sure: 0.9) } }
        let plain = [LyricLine(id: 0, time: 10, text: "Yeah my shorty's got them triple threes", words: "Yeah my shorty's got them triple threes".split(separator: " ").enumerated().map { .init(text: String($0.element), start: 10 + Double($0.offset) * 0.3, end: 10.25 + Double($0.offset) * 0.3) })]
        check(Ears.unwritten(heard("yeah my shorty's shit them triple threes"), plain).isEmpty && Ears.unwritten(heard("yeah my shorty's got tits triple threes"), plain).isEmpty && Ears.unwritten(heard("yeah my shorty's got shit them triple threes"), plain).count == 1, "ears: a misheard word isn't bleeped, a swear between two heard words is")
        // The voice alone, then the voice as the karaoke model hears it
        for (name, file) in [("clean voice", "test-voice.m4a"), ("whole song", "")] {
            let began = Date(); var voice: [Float]?
            if file.isEmpty { let u = song.url, n = song.duration; voice = await Task.detached { () -> [Float]? in guard let m = Karaoke.make(.model) else { return nil }; return await Ears.voice(u, n, m) }.value } else { voice = await Samples.read(root.appendingPathComponent(file), rate: Unmix.rate) }
            guard let voice else { check(false, "ears: no voice from the \(name)"); continue }
            let apart = Date().timeIntervalSince(began), h = await Task.detached { await Ears.work(voice, raw, "") }.value, after = off(Ears.apply(h, raw))
            check(after.mean < before.mean * 0.5 && after.mean < 0.12 && h.lines.allSatisfy { !$0.isEmpty }, "ears, \(name): \(text(after)); \(h.recognized) of \(h.words) words recognized, \(Int(apart)) s for the voice, \(String(format: "%.1f", Date().timeIntervalSince(began) - apart)) s for the words")
            let real = truth.words[2][8]...truth.words[2][9], beeps = Swears.bleeps(Ears.apply(h, raw), careful: false), old = Swears.bleeps(raw, careful: false)
            check(beeps.count == 1 && beeps[0].lowerBound < real.lowerBound + 0.03 && beeps[0].upperBound > real.upperBound - 0.05 && beeps[0].upperBound - beeps[0].lowerBound < real.upperBound - real.lowerBound + 0.15, "ears, \(name): the bleep covers the word and hardly more: \(beeps) for \(real), before \(old)")
            say("ears, \(name): swears that aren't in the lyrics: \(h.swears), there is one at \(truth.hidden)")
        }
        // And in the app itself
        UserDefaults.standard.set(true, forKey: "tune lyrics"); p.volume = 0; p.repeats = .one; p.start(song, from: [song])
        let started = Date(); for _ in 0..<800 where Ears.shared.heard(song) == nil { await wait(0.25) }
        let quick = Date().timeIntervalSince(started), part = Ears.shared.heard(song), some = part?.lines.prefix { !$0.isEmpty }.count ?? 0; var first = p.lyrics ?? []; first = Array(first.prefix(some))
        check(part?.part == true && some >= 1 && some < 8 && off(first).mean < 0.1, "ears: the first \(some) lines are ready after \(Int(quick)) s: \(text(off(first)))")
        for _ in 0..<400 where Ears.shared.heard(song)?.part == true { await wait(0.5) }; say("ears: the whole song took \(Int(Date().timeIntervalSince(started))) s")
        let now = p.lyrics ?? []; check(Ears.shared.heard(song) != nil && now.first?.tuned == true && off(now).mean < before.mean * 0.5, "ears: the lyrics on the screen move by themselves: \(text(off(now)))")
        // The same song with a longer intro, like an Atmos version: the intro is measured first, and then it listens in the right place
        if var late = songs.first(where: { $0.url.lastPathComponent.hasPrefix("21") }) {
            late.atmos = true; p.library[late.id] = late; p.start(late, from: [late]); for _ in 0..<600 where Ears.shared.heard(late).map({ $0.part == true }) ?? true || Timing.shared.found(late) == 0 { await wait(0.5) }
            let there = Timing.shared.lyrics(late) ?? [], shift = Timing.shared.found(late), moved = off(there.moved(-2.1)); check(abs(shift - 2.1) < 0.05 && there.first?.tuned == true && moved.mean < 0.12, "ears: an Atmos version with a longer intro, \(shift) s: \(text(moved))"); p.start(song, from: [song]); await wait(1)
        } else { check(false, "ears: no late song") }
        Timing.shared.nudge(song, 0.5); check(abs((Timing.shared.lyrics(song)?.first?.time ?? 0) - (now.first?.time ?? 0) - 0.5) < 0.01, "ears: and can still be moved by hand"); Timing.shared.nudge(song, nil)
        UserDefaults.standard.set(false, forKey: "tune lyrics"); check(Timing.shared.lyrics(song)?.first?.tuned == false, "ears: the switch turns it off"); UserDefaults.standard.set(true, forKey: "tune lyrics")
        Clean.shared.on = true; await wait(1.5); check(!Karaoke.shared.bleeps.isEmpty, "ears: **** gets bleeped: \(Karaoke.shared.bleeps)"); Clean.shared.on = false; p.repeats = .off
    }

    // The card after an update and the one party a year
    static func party(_ p: Player, _ check: @MainActor (Bool, String) -> Void) async {
        check(WhatsNew.since("1.9.2", now: "1.9.4").map(\.version) == ["1.9.4", "1.9.3"] && WhatsNew.since("1.9.4", now: "1.9.4").isEmpty && WhatsNew.since(nil, now: "1.9.4").count == 6 && WhatsNew.since("1.9.4", now: "1.9.5").count == 1 && WhatsNew.since("3.9.9", now: "3.9.10").isEmpty, "what's new since the last version")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }
        let eve = NewYear.due(at(2026, 12, 31, 23, 59), done: 0, cal), hit = NewYear.due(at(2027, 1, 1, 0, 0), done: 0, cal), morning = NewYear.due(at(2027, 1, 1, 10, 0), done: 2027, cal), later = NewYear.due(at(2027, 1, 2, 0, 0), done: 0, cal)
        check(eve.year == nil && eve.next == at(2027, 1, 1, 0, 0) && hit.year == 2027 && morning.year == nil && later.year == nil, "new year: at midnight, once")
        NotificationCenter.default.post(name: show, object: "news"); await wait(1.5); await shot("d-news"); NotificationCenter.default.post(name: show, object: "no news"); await wait(1.2)
        NewYear.shared.party(2027, seconds: 90); await wait(3); check(parties == 1, "new year: confetti on the song list"); await shot("d-party"); NewYear.shared.stop(); await wait(1.2); check(parties == 0, "new year: tidied up")
        NotificationCenter.default.post(name: openPlayer, object: nil); await wait(1.5); NewYear.shared.party(2027, seconds: 90); await wait(3); check(parties == 1, "new year: confetti on the player"); await shot("d-party-player"); NewYear.shared.stop(); await wait(0.8); check(NewYear.shared.year == nil, "new year: and then it's over")
        NotificationCenter.default.post(name: closePlayer, object: nil); await wait(1)
    }

    // Midnight in a minute: the countdown, the drop, the confetti. And the time capsule.
    static func midnight(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        let paper = songs.first { $0.url.lastPathComponent.hasPrefix("11") }!, other = songs.first { $0.url.lastPathComponent.hasPrefix("13") }!, post = NotificationCenter.default
        let base = Date(timeIntervalSince1970: 1_000_000), a = Drop.start(62, base, now: base.addingTimeInterval(-600)), b = Drop.start(62, base, now: base.addingTimeInterval(-20))
        check(a.when == base.addingTimeInterval(-62) && a.at == 0 && abs(b.at - 42) < 0.001, "drop: starts early enough, or further in when it's late")
        p.volume = 0; p.start(other, from: songs); await wait(1); post.post(name: openPlayer, object: nil); await wait(1.5)
        p.start(paper, from: songs); await wait(1); post.post(name: show, object: "drop"); await wait(1.5); await shot("g-drop"); post.post(name: show, object: "no drop"); await wait(1); p.start(other, from: songs)
        // With time to spare, from the beginning of the song
        let night = Date().addingTimeInterval(17); Drop.shared.set(paper, 7, p, midnight: night); NewYear.shared.watch(night, 2027, real: false)
        while night.timeIntervalSinceNow > 12 { await wait(0.1) }; check(NewYear.shared.left != nil && (NewYear.shared.left ?? 0) > 10 && p.current == other, "countdown: \(NewYear.shared.left ?? -1)")
        while night.timeIntervalSinceNow > 0.3 { await wait(0.01) }; let counted = NewYear.shared.left; while night.timeIntervalSinceNow > 0 { await wait(0.002) }
        let heard = p.av.currentTime().seconds, late = Date().timeIntervalSince(night); await wait(0.5)
        check(p.current == paper && p.playing && abs(heard - late - 7) < 0.08 && counted == 1, "drop: at midnight the song is at \(String(format: "%.3f", heard - late)) s, wanted 7, started \(String(format: "%.0f", Drop.shared.missed * 1000)) ms off")
        check(NewYear.shared.year == 2027 && Drop.shared.plan == nil, "countdown ends with confetti"); NewYear.shared.stop(); await wait(1)
        // Set too late to play it all
        p.start(other, from: songs); await wait(1); let night2 = Date().addingTimeInterval(9); Drop.shared.set(paper, 28, p, midnight: night2); while night2.timeIntervalSinceNow > 0 { await wait(0.002) }
        let heard2 = p.av.currentTime().seconds - Date().timeIntervalSince(night2); check(p.current == paper && abs(heard2 - 28) < 0.08, "drop: set at the last moment it's at \(String(format: "%.3f", heard2)) s, wanted 28")
        NewYear.shared.watch(Date().addingTimeInterval(1000), 2027, real: false)
        for n in [42, 7] { NewYear.shared.pretend(n); await wait(1); await shot("g-count-\(n)") }; NewYear.shared.pretend(nil)
        post.post(name: closePlayer, object: nil); await wait(1.2)

        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
        let opens = TimeCapsule.opening(day(2026, 12, 31), cal); check(cal.dateComponents([.year, .month, .day], from: opens) == DateComponents(year: 2027, month: 12, day: 31) && cal.component(.year, from: TimeCapsule.opening(day(2027, 1, 1), cal)) == 2027 && cal.component(.year, from: TimeCapsule.opening(day(2027, 11, 30), cal)) == 2027, "capsule: opens on the last day of 2027")
        let f = Playlist.music.appendingPathComponent("capsule-test.json"); try? FileManager.default.removeItem(at: f); let c = TimeCapsule(f)
        c.seal(paper, " Remember the boats.\nAnd the cat. "); let again = TimeCapsule(f), raw = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        check(again.closed?.title == paper.title && again.ready == nil && again.closed.map(again.note) == "Remember the boats.\nAnd the cat." && !raw.contains("boats"), "capsule: sealed, kept, and not readable in the file")
        let past = TimeCapsule(f); if let x = past.closed { past.throwAway(x) }; past.seal(paper, "hello", now: Date().addingTimeInterval(-800 * 86400)); check(past.closed == nil && past.ready != nil, "capsule: ready when its day has come"); if let x = past.ready { past.open(x) }; check(past.ready == nil && TimeCapsule(f).old.count == 1, "capsule: opened once"); try? FileManager.default.removeItem(at: f)
        post.post(name: tab, object: 2); await wait(1); post.post(name: page, object: "capsule"); await wait(1.5); await shot("g-capsule-new")
        let item = TimeCapsule.shared.seal(paper, "Dear me, I hope the cat is still here."); await wait(1); await shot("g-capsule-closed"); post.post(name: show, object: item); await wait(1.5); await shot("g-capsule-open"); post.post(name: show, object: "no capsule"); TimeCapsule.shared.throwAway(item); post.post(name: page, object: nil); await wait(1)
    }

    // The quick ways against the slow ones they replaced: the same result, and how much faster
    static func speed(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        func time(_ n: Int = 3, _ f: () -> Void) -> Double { var best = Double.infinity; for _ in 0..<n { let t = Date(); f(); best = min(best, Date().timeIntervalSince(t)) }; return best * 1000 }
        func far(_ a: [Float], _ b: [Float]) -> Float { a.count == b.count ? zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) } : .infinity }
        guard let u = Bundle.main.url(forResource: "karaoke", withExtension: "mlmodelc"), let m = try? Unmix(u) else { check(false, "speed: no model"); return }
        func slowSide(_ s: [Float], _ c: Int, _ skip: Int, _ n: Int) -> [Float] { var out = [Float](repeating: 0, count: n); for i in skip..<n { let j = (i - skip) * 2 + c; if j < s.count { out[i] = s[j] } }; return out }
        var seed: UInt64 = 7; func noise() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 23) - 1 }
        let sides = (0..<2).map { _ in (0..<m.chunk).map { _ in noise() * 0.4 } }; var a = [Float](), b = a, c = [[Float]](), d = c
        let t1 = time { a = m.beforeSlowly(sides) }, t2 = time { b = m.before(sides) }, t3 = time { c = m.afterSlowly(a) }, t4 = time { d = m.after(a) }
        let e1 = far(a, b), e2 = max(far(c[0], d[0]), far(c[1], d[1])), e3 = far(Array(d[0][m.edge..<m.chunk - m.edge]), Array(sides[0][m.edge..<m.chunk - m.edge]))
        check(e1 < 0.001 && e2 < 1e-5, "speed: sound to picture \(String(format: "%.0f ms, was %.0f; back %.0f ms, was %.0f; off by %.6f and %.7f; there and back %.5f", t2, t1, t4, t3, e1, e2, e3))")
        check(t2 + t4 < (t1 + t3) * 1.15, "speed: not slower than before")
        let s = (0..<2 * m.chunk).map { _ in noise() }; var x = [[Float]](), y = x
        for (skip, have) in [(0, m.chunk), (m.edge, m.chunk), (0, 90_000)] {
            let some: [Float] = Array(s.prefix(have * 2))
            let t5 = time { x = [slowSide(some, 0, skip, m.chunk), slowSide(some, 1, skip, m.chunk)] }, t6 = time { y = Samples.sides(some, skip: skip, count: m.chunk) }
            check(x == y, "speed: left and right \(String(format: "%.1f ms, was %.1f", t6, t5))")
        }
        let v = Ears.voiceOnly(sides, c, m.edge, m.step); var w = [Float]()
        for j in m.edge..<m.edge + m.step { let left: Float = sides[0][j] - c[0][j], right: Float = sides[1][j] - c[1][j]; w.append((left + right) / 2) }
        check(far(v, w) < 1e-5, "speed: only the voice, off by \(far(v, w))")
        let all = time(1) { _ = try? m.run(sides) }; say("speed: one piece with the model \(Int(all)) ms here, \(Int(t2 + t4)) of it around the model, \(Int(t1 + t3)) before")

        // Covers: as few steps as the movement needs, and the picture stays the same
        let out = Playlist.music.appendingPathComponent("test-cards"); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let space = Space.shared else { check(false, "speed: no graphics chip"); return }
        func save(_ c: CGImage?, _ n: String) { if let c { try? UIImage(cgImage: c).jpegData(compressionQuality: 0.88)?.write(to: out.appendingPathComponent(n + ".jpg")) } }
        // Hard edges inside the spots that were filled in, for every thousand dots. In the picture with the flames the
        // background is perfectly smooth, so every single one comes from the app.
        func seam(_ l: Deep.Layers, _ bottom: Int = 510) -> Double {
            let w = l.width; var hard = 0, all = 0
            for y in 1..<bottom { for x in 1..<w - 1 { let i = y * w + x; guard Deep.holes[i], Deep.holes[i + 1], Deep.holes[i + w], l.plate[i * 4 + 3] < 64, l.plate[i * 4 + 7] < 64, l.plate[(i + w) * 4 + 3] < 64 else { continue }
                all += 1; var d = 0; for c in 0..<3 { d = max(d, abs(Int(l.plate[i * 4 + c]) - Int(l.plate[(i + 1) * 4 + c])), abs(Int(l.plate[i * 4 + c]) - Int(l.plate[(i + w) * 4 + c]))) }; if d > 14 { hard += 1 } } }
            return Double(hard) * 1000 / Double(max(1, all))
        }
        var covers: [(String, UIImage, [Float]?)] = [("flames", Flames.draw(1000, depth: false), Flames.depth()), ("flames, seen by the model", Flames.draw(1000, depth: false), nil)]
        for s in songs where s.artist == "Deep Test" { if let c = await Library.cover(s.url) { covers.append((s.title, c, nil)) } }
        for (i, (title, cover, known)) in covers.enumerated() {
            guard let f = Deep.flat(cover, 1024), let depth = known ?? Deep.depth(f) else { check(false, "speed: no cover"); continue }
            var l: Deep.Layers?, g: Deep.Layers?, seams = [Double](), rest = [Double]()
            for (n, (b, m, o)) in [(false, false, false), (true, true, false), (true, false, true), (true, true, true)].enumerated() {
                Deep.behind = b; Deep.blend = m; Deep.gaps = o; guard let k = Optional(Deep.layers(f, depth)), let sc = space.scene(k) else { continue }
                seams.append(title.hasPrefix("flames") ? seam(k, 215) : seam(k));       // above the bush, where there's nothing but glow
                 if n == 0 { l = k }; if n == 3 { g = k }
                if n == 0 || n == 3, let p = space.picture(sc, .zero, 900, 900), let o = UIImage(cgImage: f).cgImage { let a = Deep.bytes(p, 300, 300), z = CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; let big = 300 * Double(Space.zoom); z.interpolationQuality = .high; z.draw(o, in: CGRect(x: (300 - big) / 2, y: (300 - big) / 2, width: big, height: big)); if let q = z.makeImage() { let e = Deep.bytes(q, 300, 300); var off = 0; for k in a.indices where abs(Int(a[k]) - Int(e[k])) > 26 { off += 1 }; rest.append(Double(off) * 100 / Double(a.count)) } }
                for (side, sh) in [("left", SIMD2<Float>(-0.06, 0.015)), ("right", [0.06, -0.015])] { save(space.picture(sc, sh, push: 0.05, 900, 900), "way-\(i)-\(side)-\(n)") }
            }
            Deep.behind = false; Deep.blend = false; Deep.gaps = false; let t8 = time { _ = Deep.layers(f, depth) }; Deep.behind = true; Deep.blend = true; Deep.gaps = true; let t7 = time { _ = Deep.layers(f, depth) }
            say("speed: hard edges in \(title), of 1000 dots: \(seams.map { String(format: "%.2f", $0) }.joined(separator: ", ")); standing still, \(rest.map { String(format: "%.1f", $0) }.joined(separator: " and ")) percent differ from the cover")
            if title == "flames" { check(seams.count == 4 && seams[3] < seams[0] * 0.4, "speed: hard edges around the flames are \(String(format: "%.1f, were %.1f", seams.last ?? 0, seams.first ?? 0))") }
            guard let l, g != nil, let one = space.scene(l) else { check(false, "speed: no scene"); continue }
            var worst = 0.0, quick = 0.0, slow = 0.0
            for shift in [SIMD2<Float>(0.004, 0), [0.02, -0.01], [-0.045, 0.018], [0.075, -0.02]] {
                var p1: CGImage?, p2: CGImage?; Space.least = 34; slow += time { p1 = space.picture(one, shift, push: 0.03, 800, 800) }; Space.least = 4; quick += time { p2 = space.picture(one, shift, push: 0.03, 800, 800) }
                if let p1, let p2 { let q = Deep.bytes(p1, 400, 400), r = Deep.bytes(p2, 400, 400); var off = 0; for k in q.indices { let d = Int(q[k]) - Int(r[k]); if abs(d) > 12 { off += 1 } }; worst = max(worst, Double(off) * 100 / Double(q.count)) }
            }
            check(worst < 1.5, "speed: \(title): \(String(format: "layers %.0f ms, was %.0f; four pictures %.0f ms, was %.0f; %.2f%% of the dots differ at most", t7, t8, quick, slow, worst))")
            let t9 = Date(); _ = space.ready(cover); let ta = Date(); _ = space.ready(cover); if i == 0 { say("speed: a cover \(Int(ta.timeIntervalSince(t9) * 1000)) ms, the same one again \(Int(Date().timeIntervalSince(ta) * 1000)) ms") }
        }
    }

    // Covers with depth, and the taller picture for the lock screen
    static func deep(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        let out = Playlist.music.appendingPathComponent("test-cards"); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        func save(_ c: CGImage?, _ n: String) { if let c { try? UIImage(cgImage: c).jpegData(compressionQuality: 0.85)?.write(to: out.appendingPathComponent(n + ".jpg")) } }
        func grey(_ b: [UInt8], _ w: Int, _ h: Int) -> CGImage? { CGDataProvider(data: Data(b) as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) } }
        check(Space.shared != nil, "deep: the graphics chip understands it")
        for (i, s) in songs.filter({ $0.artist == "Deep Test" }).enumerated() {
            guard let space = Space.shared, let cover = await Library.cover(s.url) else { check(false, "deep: no cover"); continue }
            let t0 = Date(), l = await Task.detached { Deep.make(cover) }.value, t1 = Date()
            guard let l, let scene = space.scene(l) else { check(false, "deep: no depth for \(s.title)"); continue }
            let again = Date(); _ = await Task.detached { Deep.make(cover) }.value; let t2 = Date().timeIntervalSince(again)
            let levels = Set(l.depth.map { $0 / 16 }).count
            let calm = Deep.flat(cover, 512).map { Deep.drawn(Deep.bytes($0, 512, 512)) } ?? 0
            check(calm > 0.5 ? levels < 5 && s.title.contains("poster") : levels > 4 && !s.title.contains("poster"), "deep: \(s.title) has \(levels) of 16 levels, a drawing: \(Int(calm * 100))%, \(String(format: "%.2f s, %.2f s the second time", t1.timeIntervalSince(t0), t2))")
            save(grey(l.depth, l.width, l.height), "deep-\(i)-depth"); save(space.picture(scene, .zero, 700, 700), "deep-\(i)-a-middle")
            save(space.picture(scene, [-0.075, 0.02], push: 0.05, 700, 700), "deep-\(i)-b-left"); save(space.picture(scene, [0.075, -0.02], push: 0.05, 700, 700), "deep-\(i)-c-right")
            // Living covers: only what can move does, and the loop closes
            UserDefaults.standard.set(true, forKey: "living covers"); let t5 = Date(), m = await Task.detached { Deep.make(cover) }.value, took = Date().timeIntervalSince(t5), seen = Deep.lastSeen; UserDefaults.standard.set(false, forKey: "living covers")
            if let m, let f = m.life, let moving = space.scene(m) {
                save(CGDataProvider(data: Data(f) as CFData).flatMap { CGImage(width: m.width, height: m.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: m.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }, "life-\(i)-a-parts")
                let f0 = space.picture(moving, .zero, time: 0, 700, 700), f1 = space.picture(moving, .zero, time: 0.2, 700, 700), f2 = space.picture(moving, .zero, time: 1, 700, 700); save(f0, "life-\(i)-b-0"); save(f1, "life-\(i)-c-20"); save(space.picture(moving, .zero, time: 0.45, 700, 700), "life-\(i)-d-45")
                if let f0, let f1, let f2 {
                    let a = Deep.bytes(f0, 350, 350), b = Deep.bytes(f1, 350, 350), e = Deep.bytes(f2, 350, 350); var inside = 0, outside = 0, loop = 0, sum = [0, 0, 0], dots = [0, 0, 0], diff = [UInt8](repeating: 0, count: 350 * 350)
                    for y in 0..<350 { for x in 0..<350 { let j = (y * 350 + x) * 4, d = (0..<3).map { abs(Int(a[j + $0]) - Int(b[j + $0])) }.max()!; loop = max(loop, (0..<3).map { abs(Int(a[j + $0]) - Int(e[j + $0])) }.max()!); diff[y * 350 + x] = UInt8(min(255, d * 6))
                        let u = Int((Float(x) / 350 - 0.5) / Space.zoom * Float(m.width) + Float(m.width) / 2), v = Int((Float(y) / 350 - 0.5) / Space.zoom * Float(m.height) + Float(m.height) / 2), k = (v * m.width + u) * 4
                        for q in 0..<3 where f[k + q] > 200 { sum[q] += d; dots[q] += 1 }
                        if d > 5 { if Int(f[k]) + Int(f[k + 1]) + Int(f[k + 2]) > 0 { inside += 1 } else { outside += 1 } } } }
                    save(grey(diff, 350, 350), "life-\(i)-e-difference"); check(inside > 300 && outside < 40 && loop < 4, "living: \(s.title): water, sky, leaves \(seen[1...].map { $0 * 100 / max(1, seen.reduce(0, +)) }) percent, \(inside) dots moved, \(outside) that shouldn't, the loop is off by \(loop), change in water, sky, leaves \((0..<3).map { String(format: "%.1f", Double(sum[$0]) / Double(max(1, dots[$0]))) }.joined(separator: ", ")), \(String(format: "%.2f", took)) s")
                }
            } else { say("living: nothing to move in \(s.title), \(seen), \(String(format: "%.2f", took)) s") }
            // A video to look at, exactly as the lock screen gets it
            UserDefaults.standard.set(true, forKey: "living covers"); if let u = await LockArt.video(s) { try? FileManager.default.copyItem(at: u, to: out.appendingPathComponent("video-\(s.title.split(separator: " ").last ?? "").mp4")) } else { check(false, "deep: no video of \(s.title)") }; UserDefaults.standard.set(false, forKey: "living covers")
            if i > 4 { continue }                            // the slow part isn't needed for all of them
            if let c = Deep.flat(cover, 1024) { let t = Date(), r = await Task.detached { Deep.invent(c, 900, 1200) }.value; check(r != nil, "deep: above and below \(s.title) invented in \(String(format: "%.1f", Date().timeIntervalSince(t))) s"); save(r, "deep-\(i)-d-tall") }
            for (wide, deep) in [(true, true), (true, false), (false, true)] {
                let t = Date(); guard let k = await Task.detached(operation: { LockArt.Layers(cover, width: 900, wide: wide, deep: deep) }).value, let c = CGContext(data: nil, width: 900, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { check(false, "deep: no lock screen"); continue }
                let t1 = Date(); k.draw(c, 0.25); let t2 = Date(); if i == 0 { say("deep: lock screen wide \(wide) deep \(deep): \(Int(t1.timeIntervalSince(t) * 1000)) ms, then \(Int(t2.timeIntervalSince(t1) * 1000)) ms a picture") }
                save(c.makeImage(), "lock-\(i)-\(wide ? "wide" : "soft")\(deep ? "-deep" : "")")
            }
        }
        // The real files: one for each look
        guard let s = songs.first(where: { $0.artist == "Deep Test" }) else { check(false, "deep: no test songs"); return }
        let d = UserDefaults.standard; var files = Set<String>()
        for wide in [false, true] { d.set(wide, forKey: "wide covers"); let t = Date(); if let u = await LockArt.video(s) { files.insert(u.lastPathComponent); try? FileManager.default.copyItem(at: u, to: out.appendingPathComponent(wide ? "lock-wide.mp4" : "lock-soft.mp4")) }; say("deep: video in \(String(format: "%.1f", Date().timeIntervalSince(t))) s"); check(await LockArt.still(s) != nil, "deep: a still, too") }
        check(files.count == 2, "deep: every look has a file of its own"); d.set(false, forKey: "wide covers")
        // All of them, as on the charger. Two songs of one album share a file.
        let some = songs.filter { $0.artist == "Deep Test" || $0.album == "Ipsum" }, t9 = Date(); Indexing.shared.start(p, some); await wait(0.6); await shot("h-index"); for _ in 0..<600 where Indexing.shared.running { await wait(0.2) }
        check(!Indexing.shared.running && some.allSatisfy(LockArt.ready), "deep: indexed \(some.count) songs in \(String(format: "%.1f", Date().timeIntervalSince(t9))) s"); let t8 = Date(); Indexing.shared.start(p, some); await wait(0.5); check(!Indexing.shared.running, "deep: nothing left to index (\(Int(Date().timeIntervalSince(t8) * 1000)) ms)")
        // In the player: it moves with the music and stands still without
        p.volume = 0; p.repeats = .one; p.start(s, from: songs); NotificationCenter.default.post(name: openPlayer, object: nil); let none = SpaceView.frames, asked = Date(); for _ in 0..<600 where SpaceView.frames == none { await wait(0.1) }; say("deep: the cover in the player moves after \(String(format: "%.1f", Date().timeIntervalSince(asked))) s"); await wait(2); let a = SpaceView.frames; await wait(3); let b = SpaceView.frames; await shot("h-deep1"); await wait(1.5); await shot("h-deep2")
        p.halt("test"); await wait(6); let c = SpaceView.frames; await wait(2); check(b - a > 20 && SpaceView.frames == c, "deep: \((b - a) / 3) pictures a second with music, \(SpaceView.frames - c) without"); p.repeats = .off
        // The screen stays on with lyrics, and only then
        if let words = songs.first(where: { $0.url.lastPathComponent.hasPrefix("11") }) {
            let app = UIApplication.shared, before = app.isIdleTimerDisabled; p.start(words, from: songs); await wait(1); NotificationCenter.default.post(name: show, object: "Lyrics"); await wait(1.5); let with = app.isIdleTimerDisabled; NotificationCenter.default.post(name: show, object: "Cover"); await wait(1.5); let after = app.isIdleTimerDisabled
            NotificationCenter.default.post(name: show, object: "Lyrics"); await wait(1.5); NotificationCenter.default.post(name: closePlayer, object: nil); await wait(1.5)
            check(!before && with && !after && !app.isIdleTimerDisabled, "deep: the screen stays on with lyrics (\(with)), not before (\(before)), after (\(after)) or with the player closed (\(app.isIdleTimerDisabled))"); p.halt("test")
        }
    }

    // How much the app does while another one is on screen and the music plays, with the player left open. The test script
    // opens the Settings app at "h-away", so this is the real background.
    static func calm(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        func now() -> (cpu: Double, work: Double, wakes: Double, memory: Double) {
            var r = rusage(), i = rusage_info_v4(); getrusage(RUSAGE_SELF, &r)
            _ = withUnsafeMutablePointer(to: &i) { processUsage(getpid(), 4, UnsafeMutableRawPointer($0)) }
            return (Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6, Double(i.ri_instructions) / 1e6, Double(i.ri_interrupt_wkups + i.ri_pkg_idle_wkups), Double(i.ri_phys_footprint) / 1_048_576)
        }
        func measure(_ what: String, _ s: Double = 40) async {
            let a = now(), t = Date(); var top = a.memory; while Date().timeIntervalSince(t) < s { await wait(2); top = max(top, now().memory) }
            let b = now(), d = Date().timeIntervalSince(t); say("calm: \(what): " + String(format: "processor %.2f%%, %.1f million steps a second, %.0f wake-ups a second, memory %.0f MB, at most %.0f", (b.cpu - a.cpu) / d * 100, (b.work - a.work) / d, (b.wakes - a.wakes) / d, b.memory, top))
        }
        func song(_ n: String) -> Song { songs.first { $0.url.lastPathComponent.hasPrefix(n) }! }
        let d = UserDefaults.standard; d.set(true, forKey: "bleep"); d.set(true, forKey: "tune lyrics"); p.volume = 0; p.repeats = .one
        NotificationCenter.default.post(name: openPlayer, object: nil); p.start(song("11"), from: songs); await wait(2); await shot("h-away"); for _ in 0..<60 where UIApplication.shared.applicationState != .background { await wait(1) }; await wait(5)
        check(UIApplication.shared.applicationState == .background, "calm: really in the background")
        let asked = Date(); for _ in 0..<1200 where Ears.running.withLock({ $0 }) > 0 { await wait(0.1) }; say("calm: stopped listening after \(String(format: "%.1f", Date().timeIntervalSince(asked))) s")
        p.start(song("20"), from: [song("20")]); await wait(4); await measure("a new song with lyrics"); check(p.playing, "calm: still playing")
        d.set(false, forKey: "tune lyrics"); p.start(song("12"), from: [song("12")]); await wait(8); await measure("a song with a swear, nothing to listen to"); check(p.playing, "calm: still playing")
        d.set(false, forKey: "bleep"); p.start(song("13"), from: [song("13")]); await wait(6); await measure("a plain song"); check(p.playing, "calm: still playing")
        // From song to song, without and with crossfade
        let short = ["01", "03", "05"].map(song); var seen: [String] = [], tail: Float = -1; p.repeats = .all; p.start(short[0], from: short)
        for _ in 0..<130 { await wait(0.2); if let c = p.current?.id, seen.last != c { seen.append(c) } }; check(seen.count >= 4 && p.playing, "calm: \(seen.count) songs one after the other")
        p.volume = 0.3; p.fade = 3; seen = []; for _ in 0..<130 { await wait(0.2); tail = max(tail, p.tailVolume); if let c = p.current?.id, seen.last != c { seen.append(c) } }; check(seen.count >= 4 && tail > 0 && p.playing, "calm: \(seen.count) songs with crossfade, the end of one at \(tail)"); p.fade = 0; p.volume = 0
        check(Steady.shared.holds >= 6, "calm: asked for patience \(Steady.shared.holds) times"); await wait(16); check(p.pace <= 1 || p.playing, "calm: looks at the time \(p.pace)x a second")
        d.set(true, forKey: "tune lyrics"); p.halt("test"); p.repeats = .off
    }

    // Hours of listening in a few minutes: calls, lost headphones, skipping, and how busy it is with the screen locked
    static func steady(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        let k = Steady.shared, paper = songs.first { $0.url.lastPathComponent.hasPrefix("11") }!; p.volume = 0; p.repeats = .one; p.start(paper, from: songs); await wait(1.5)
        func call(_ began: Bool, _ go: Bool = true) { var i: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: (began ? AVAudioSession.InterruptionType.began : .ended).rawValue]; if !began, go { i[AVAudioSessionInterruptionOptionKey] = AVAudioSession.InterruptionOptions.shouldResume.rawValue }; NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: i) }
        call(true); p.av.pause(); await wait(2.5); let quiet = !p.playing; call(false); await wait(1.5); check(quiet && p.playing, "steady: carries on after a call")
        p.halt(); await wait(2.5); call(true); await wait(0.5); call(false); await wait(1.5); check(!p.playing, "steady: paused before the call, paused after it"); p.av.play(); await wait(1)
        k.gone("car", "Car"); await wait(1.5); let silent = !p.playing; k.back("other"); await wait(1.5); let still = !p.playing; p.av.play(); await wait(1); k.gone("car", "Car"); await wait(2.5); k.back("car"); await wait(2); check(silent && still && p.playing, "steady: carries on when the same device comes back, and only then")
        p.av.pause(); await wait(4); check(p.playing && k.diary.contains { $0.contains("by itself") }, "steady: a pause nobody asked for is written down and undone"); p.toggle(); await wait(3); check(!p.playing, "steady: a pause you asked for stays"); p.av.play(); await wait(1)
        let at = p.av.currentTime().seconds; p.again(); await wait(1.5); check(p.playing && abs(p.av.currentTime().seconds - at - 1.5) < 1.2, "steady: loading the song again goes on at the same place")
        for l in k.diary { say("steady: \(l)") }; check((try? String(contentsOf: Playlist.music.appendingPathComponent("Why it stopped.txt"), encoding: .utf8))?.contains("Car lost the connection") == true, "steady: and it's all in the file")

        // Skipping through songs with lyrics: only one may be listened to at a time
        guard Karaoke.blocked() == nil, songs.contains(where: { $0.url.lastPathComponent.hasPrefix("20") }) else { check(false, "steady: nothing to listen to"); return }
        let words = songs.filter { s in ["11", "12", "18", "20", "21"].contains { s.url.lastPathComponent.hasPrefix($0) } }; p.repeats = .off; var most = 0
        for _ in 0..<3 { for s in words { p.start(s, from: words); for _ in 0..<9 { await wait(0.2); most = max(most, Ears.running.withLock { $0 }) } } }
        for _ in 0..<60 { await wait(0.25); most = max(most, Ears.running.withLock { $0 }) }; let now = Ears.running.withLock { $0 }; check(now <= 1 && most <= 1, "steady: skipping 15 songs leaves \(now) at work, \(most) at most")
        // How busy is it? Time spent by all processors, in a minute of the real thing
        func busy() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        func share(_ away: Bool) async -> Double { Steady.rest(away); await wait(4); let a = busy(), t = Date(); await wait(25); return (busy() - a) / Date().timeIntervalSince(t) }
        // A song nobody knows yet: 20 and 21 were only started so far
        let long = songs.first { $0.url.lastPathComponent.hasPrefix("20") }!; p.repeats = .one; p.start(long, from: [long]); for _ in 0..<300 where Ears.running.withLock({ $0 }) == 0 && !Ears.shared.knows(long) { await wait(0.1) }; await wait(12)
        let one = Ears.running.withLock { $0 }, asked = Date(); Steady.rest(true); for _ in 0..<900 where Ears.running.withLock({ $0 }) > 0 { await wait(0.1) }; say("steady: stopped listening after \(String(format: "%.1f", Date().timeIntervalSince(asked))) s")
        let hidden = await share(true), two = Ears.running.withLock { $0 }
        check(two == 0 && hidden < 0.1 && p.pace == 1 && p.playing, "steady: processor \(String(format: "%.1f", hidden * 100))% in the background, listening before: \(one), in the background: \(two), looks at the time \(p.pace)x a second")
        UserDefaults.standard.set(false, forKey: "tune lyrics"); Steady.rest(false); await wait(0.3); check(abs(p.position - p.av.currentTime().seconds) < 0.5 && p.pace == 10, "steady: opened again, the time is right at once: \(p.position), \(p.av.currentTime().seconds)")
        // Interrupted and taken up again, with a quick stand-in for the model, because the real one takes minutes here
        let quick = Halves(), u = long.url, n = long.duration, name = "steady \(Date().timeIntervalSince1970)", whole = await Task.detached { await Ears.voice(u, n, quick) }.value ?? []
        Steady.rest(true); let job = Task.detached { await Ears.voice(u, n, quick, keep: name) }, sofar = quick.runs.withLock { $0 }; for _ in 0..<600 where quick.runs.withLock({ $0 }) < sofar + 3 { await wait(0.05) }; job.cancel(); let cut = await job.value; Steady.rest(false)
        let rest = await Task.detached { await Ears.voice(u, n, quick, keep: name) }.value ?? [], saved = Ears.picked.withLock { $0 }, other2 = await Task.detached { Ears.picked.withLock { $0 = 0 }; _ = await Ears.voice(u, n, quick, keep: "something else"); return Ears.picked.withLock { $0 } }.value
        check(cut == nil && saved > 5 && saved < n - 5 && whole.count > 1_000_000 && rest == whole && other2 == 0, "steady: an interrupted song goes on where it was: \(Int(saved)) of \(Int(n)) seconds were kept, the same in the end: \(rest == whole), not used for another song: \(other2 == 0)")
        UserDefaults.standard.set(true, forKey: "tune lyrics")
        // The job for the night, without music
        p.halt("test"); let other = songs.first { $0.url.lastPathComponent.hasPrefix("12") }!, before = Ears.shared.knows(other); for _ in 0..<600 where Ears.shared.jobs > 0 { await wait(0.1) }
        Indexing.shared.start(p, [other]); for _ in 0..<1500 where !Indexing.shared.lyrics && !Ears.shared.knows(other) { await wait(0.2) }; await wait(3); let bar = Indexing.shared.running; Indexing.shared.giveWay()     // somebody skips: it starts that song once more
        for _ in 0..<1500 where Indexing.shared.running { await wait(0.2) }; check(Ears.shared.knows(other) && (bar || before), "steady: on the charger it listens to a song (known before: \(before), bar: \(bar))")
        let most2 = Night.order(p, [Listen(title: "", artist: "", album: "", genre: "", path: Playlist.short(songs[3].id), start: Date(), seconds: 900), Listen(title: "", artist: "", album: "", genre: "", path: Playlist.short(songs[1].id), start: Date(), seconds: 90)]); check(most2.first == songs[3] && most2.dropFirst().first == songs[1], "steady: at night the most played songs come first")
        p.halt("test"); p.repeats = .off
    }

    // Siri, places and photo cards
    static func fresh(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        func song(_ n: String) -> Song { songs.first { $0.url.lastPathComponent.hasPrefix(n) }! }
        let paper = song("11"), signal = song("12"), stand = song("16"), kick = song("17"), post = NotificationCenter.default
        p.volume = 0; _ = p.create("Gym", [kick, signal]); Marks.shared.like(signal, true)
        for _ in 0..<2 { History.shared.finish(); History.shared.hear(kick, 45) }; History.shared.finish()
        func means(_ said: String, _ want: Found?) async {
            let began = Date(), hits = await Finder.shared.find(said, p), took = Int(Date().timeIntervalSince(began) * 1000)
            check(hits.first?.found == want, "Siri \"\(said)\": \(hits.prefix(3).map { "\($0.found.name) \(String(format: "%.2f", $0.score))" }) in \(took) ms")
        }
        await means("play paper boats", .song(paper)); await means("Paper Boats by Sample and Hold", .song(paper)); await means("paperboats", .song(paper)); await means("play signal lost please", .song(signal))
        await means("please stand by", .song(stand)); await means("Please Stand By by Test Pattern", .song(stand)); await means("songs by the placeholders", .artist("The Placeholders")); await means("Test Pattern", .artist("Test Pattern"))
        await means("the album Ipsum", .album("Ipsum", "The Placeholders")); await means("my gym playlist", .list("Gym")); await means("play my top song", .song(kick)); await means("my favorite song this week", .song(kick)); await means("my top songs", .smart(.mostPlayed))
        await means("my liked songs", .smart(.liked)); await means("songs I like", .smart(.liked)); await means("play some music", .anything); await means("", .anything); await means("dolby atmos", .smart(.atmos))
        await means("the song that goes folded out of yesterday", .song(paper)); await means("play that song that went like every corner holds wonder and water carries away", .song(paper)); await means("the one that says antenna is full of it", .song(signal))
        await means("back again when morning comes", .song(paper)); await means("the song that goes quarterly tax return municipal office", nil); await means("Bohemian Rhapsody", nil)

        // The commands themselves, as Siri runs them
        do {
            _ = try await PlayTopSong().perform(); check(p.current == kick && p.upNext.count > 5, "Siri plays the top song and goes on after it")
            let l = PlayByLyrics(); l.words = "floating down the river"; _ = try await l.perform(); check(p.current == paper, "Siri plays a song by its lyrics")
            let m = PlayMusic(); m.what = MusicPick(.list("Gym")); m.shuffled = false; p.shuffle = false; _ = try await m.perform(); check(p.current == kick && p.queue.count == 2, "Siri plays a playlist"); p.shuffle = false
            _ = try await LikeThisSong().perform(); check(Marks.shared.liked(kick), "Siri likes the song"); _ = try await WhatIsPlaying().perform()
            let picks = try await MusicPickQuery().suggestedEntities(); check(picks.count > 10 && picks.contains { $0.name == "Gym" } && Set(picks.map(\.id)).count == picks.count, "Siri knows \(picks.count) names")
            let same = try await MusicPickQuery().entities(for: picks.map(\.id)); check(same.count == picks.count, "Siri finds every name again")
        } catch { check(false, "Siri: \(error)") }
        #if canImport(MediaIntents)
        if #available(iOS 27.0, *) { await SiriAITest.run(p, paper, kick, check) } else { say("Siri on iOS 27 can't be tried here") }
        #endif
        let away = Player(); check(away.library.isEmpty, "a player without a screen starts empty"); await away.wake(); check(away.library.count == songs.count, "Siri can use the library without a screen")

        // Lyrics made for the stereo version, with a longer intro in front of the other one
        if let one = songs.first(where: { $0.url.lastPathComponent.hasPrefix("18") }), var two = songs.first(where: { $0.url.lastPathComponent.hasPrefix("19") }) {
            let began = Date(), d = await Timing.difference(two.url, one.url) ?? -9, took = Date().timeIntervalSince(began), back = await Timing.difference(one.url, two.url) ?? -9, other = await Timing.difference(paper.url, one.url) ?? -9
            check(abs(d - 1.48) < 0.05 && abs(back + 1.48) < 0.05 && other == 0, "timing: the other version starts \(String(format: "%.2f", d)) s later (backwards \(String(format: "%.2f", back)), another song \(other)), found in \(String(format: "%.1f", took)) s")
            two.atmos = true; check(Timing.twin(two, songs) == one && Timing.twin(one, songs) == nil, "timing: finds the stereo version")
            let early = Ears.stamp(two, Timing.shared.found(two)); let asked = Date(); Timing.shared.look([two, one]); for _ in 0..<1200 where Timing.shared.shift(two) == 0 { await wait(0.2) }; say("timing: in the background of everything else it took \(Int(Date().timeIntervalSince(asked))) s, listening to \(Ears.running.withLock { $0 }) song")
            check(early != Ears.stamp(two, Timing.shared.found(two)), "timing: what was heard before the shift was known doesn't count")
            let first = Timing.shared.lyrics(two)?.first?.time ?? 0; check(abs(first - 2.48) < 0.06 && Timing().shift(two) != 0, "timing: lyrics move along, the first line is at \(String(format: "%.2f", first)) s")
            Timing.shared.nudge(one, 0.25); Timing.shared.nudge(one, 0.25); let hand = Timing.shared.lyrics(one)?.first?.time; Timing.shared.nudge(one, nil); check(hand == 1.5 && Timing.shared.hand(one) == 0, "timing: earlier and later by hand")
        } else { check(false, "timing: no test songs") }

        // Lyrics in the search box
        post.post(name: tab, object: 0); post.post(name: look, object: "water carries it away"); await wait(2); await shot("c-search"); post.post(name: look, object: ""); await wait(0.5)

        // Places
        let made = Sample.year(songs.filter { !$0.unreadable }, 2026), spots = Spot.all(made), wide = Spot.wide(made, Stats.range(.year, made[0].start))
        check(spots.count >= 6 && spots.count <= 9 && abs(spots[0].lat - 40.728) < 0.002 && spots[0].seconds > spots[1].seconds, "places: \(spots.count) spots, home first"); check(wide.count < spots.count || wide.count >= 4, "places: \(wide.count) in Replay")
        check(Places.round(40.72837) == 40.728, "places are rounded to about 100 meters")
        let old = "{\"title\":\"a\",\"artist\":\"b\",\"album\":\"\",\"genre\":\"\",\"path\":\"x\",\"start\":1000,\"seconds\":60,\"length\":60,\"atmos\":false,\"lossless\":false}", d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        let was = try? d.decode(Listen.self, from: Data(old.utf8)); check(was != nil && was?.lat == nil, "places: history from older versions still opens")
        check(!Places.shared.on, "places are off until they're switched on")
        Places.shared.on = true; await wait(1.5); say("places allowed: \(Places.shared.allowed.rawValue)")
        History.shared.finish(); History.shared.hear(paper, 11); History.shared.hear(paper, 5); for _ in 0..<40 where History.shared.all.last?.lat == nil { await wait(0.3) }
        let seen = History.shared.all.last; check(abs((seen?.lat ?? 0) - 40.728) < 0.002, "places: the song remembers where it was heard: \(seen?.lat ?? 0), \(seen?.lon ?? 0)")
        History.shared.finish(); let again = History(); check(again.listens.last?.lat == seen?.lat && seen?.lat != nil, "places are in the history file")
        post.post(name: show, object: "x"); History.shared.forgetPlaces(); check(!History.shared.listens.contains { $0.lat != nil } && !History().listens.contains { $0.lat != nil } && History().listens.count == History.shared.listens.count, "places can be forgotten, the listens stay"); Places.shared.on = false
        let quick = Story(year: 2026, stats: Stats(made, Stats.range(.year, made[0].start)), sample: true)
        post.post(name: tab, object: 2); await wait(1); post.post(name: story, object: quick); await wait(2.5); let before = stories; post.post(name: story, object: nil); await wait(1.5); check(before == 1 && stories == 0, "the story opens before visiting Places")
        Places.shared.learn(spots); post.post(name: tab, object: 2); await wait(1); await shot("c-replay"); post.post(name: page, object: made); await wait(5); await shot("c-places"); post.post(name: page, object: nil)
        let out = Playlist.music.appendingPathComponent("test-cards"); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let year = Story(year: 2026, stats: Stats(made, Stats.range(.year, made[0].start)), sample: true, spots: wide); check(year.slides.contains(.places), "Replay has the map"); Places.shared.learn(wide)
        let map = await MapArt.make(wide); say("map picture: \(map.picture != nil)"); check(map.dots.count == wide.count && map.dots.allSatisfy { $0.at.x > 0 && $0.at.x < 1 && $0.at.y > 0 && $0.at.y < 1 }, "all dots are on the map")
        try? ReplayCard.picture(year, .places, [:], map)?.pngData()?.write(to: out.appendingPathComponent("replay-map.png"))
        await wait(1); post.post(name: story, object: year); await wait(8); check(stories == 1, "the story opens after visiting Places"); post.post(name: slide, object: year.slides.firstIndex(of: .places) ?? 0); await wait(3); await shot("c-story"); post.post(name: story, object: nil); await wait(1.5)

        // Photo cards
        guard let lyrics = Lyrics.forSong(paper.url), let raw = UIImage(contentsOfFile: Playlist.music.appendingPathComponent("test-photo.jpg").path) else { check(false, "photo: no test picture"); return }
        let photo = PhotoLook.prepare(raw)
        check(photo.size == PhotoLook.size, "photo cut to \(photo.size)")
        for (name, s) in [("orange", paper), ("green", signal), ("grey", stand)] {
            let art = await Library.cover(s.url), pal = Palette.of(s.id, art)
            for (blur, match) in [(0.0, 0.0), (0.6, 0.5), (1.0, 1.0)] where name == "orange" || match > 0 {
                let began = Date(), i = PhotoLook.make(photo, pal, blur: blur, match: match), took = Date().timeIntervalSince(began)
                check(i?.size == PhotoLook.size, "photo \(name) blur \(blur) colors \(match): \(Int(took * 1000)) ms")
                let c = LyricCard(lines: lyrics[1...2].map(\.text), title: s.title, artist: s.artist, cover: art, palette: pal, look: .photo, cat: match == 1, photo: i)
                try? c.picture()?.jpegData(compressionQuality: 0.85)?.write(to: out.appendingPathComponent("photo-\(name)-\(Int(match * 100)).jpg"))
            }
        }
        p.start(paper, from: songs); post.post(name: openPlayer, object: nil); await wait(1.5); post.post(name: show, object: "card"); await wait(1.5); post.post(name: Self.photo, object: raw); await wait(2.5); await shot("c-photo")
        post.post(name: show, object: "no card"); await wait(1)
    }

    // Lyric cards and karaoke
    static func karaoke(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        guard let paper = songs.first(where: { $0.url.lastPathComponent.hasPrefix("11") }), let lyrics = Lyrics.forSong(paper.url) else { return }
        let art = await Library.cover(paper.url), out = Playlist.music.appendingPathComponent("test-cards"); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var good = 0
        for (i, look) in LyricCard.Look.allCases.filter({ $0 != .photo }).enumerated() {
            let c = LyricCard(lines: lyrics[i * 2..<min(6, i * 2 + 1 + i)].map(\.text), title: paper.title, artist: paper.artist, cover: art, palette: Palette.of(paper.id, art), look: look, cat: true)
            if let u = c.picture(), Int(u.size.width * u.scale) == 1080, Int((u.size.height * u.scale).rounded()) == 1350 { good += 1; try? u.pngData()?.write(to: out.appendingPathComponent("lyrics-\(look.rawValue).png")) }
        }
        check(good == 3, "\(good) lyric cards made")

        check(Karaoke.blocked(low: true, battery: 1, plugged: true, heat: .nominal) != nil && Karaoke.blocked(low: false, battery: 0.2, plugged: false, heat: .nominal) != nil && Karaoke.blocked(low: false, battery: 0.9, plugged: true, heat: .serious) != nil, "no karaoke with a low battery, in Low Power Mode or when it's hot")
        check(Karaoke.blocked(low: false, battery: 0.21, plugged: false, heat: .nominal) == nil && Karaoke.blocked(low: false, battery: 0.05, plugged: true, heat: .fair) == nil && Karaoke.blocked(low: false, battery: -1, plugged: false, heat: .nominal) == nil, "karaoke with enough battery or a charger")

        // The mixer: a finished piece replaces the song, the voice slider brings it back, an unfinished piece leaves it alone
        let b = Backing(); b.start(length: 4, step: 44100); b.format = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsNonInterleaved, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let whole = [Float](repeating: 0.6, count: 44100), music = [Float](repeating: 0.5, count: 44100); b.fill(0, song: [whole[...], whole[...]], music: [music[...], music[...]])
        func through(_ at: Double) -> Float {
            let list = AudioBufferList.allocate(maximumBuffers: 2); var left = [Float](repeating: 0.2, count: 9600), right = left
            return left.withUnsafeMutableBytes { l in right.withUnsafeMutableBytes { r in
                list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 38400, mData: l.baseAddress); list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 38400, mData: r.baseAddress)
                b.mix(list.unsafeMutablePointer, 9600, at: at); defer { free(list.unsafeMutablePointer) }
                return r.load(fromByteOffset: 9599 * 4, as: Float.self)
            } }
        }
        b.balance(-1); let only = through(0.2); b.balance(0); let all = through(0.5); b.balance(1); let alone = through(0.4), notYet = through(2)
        let off: [Float] = [only - 0.5, all - 0.6, alone - 0.1, notYet - 0.2]
        check(off.allSatisfy { abs($0) < 0.01 }, "karaoke mixer: music \(only), both \(all), voice \(alone), not ready \(notYet)")

        // For real: does the sound go through it, with both makers and with surround sound?
        p.volume = 0; let k = Karaoke.shared
        for (maker, song) in [(Karaoke.Maker.apple, paper), (.model, paper), (.model, songs.first { $0.url.lastPathComponent.hasPrefix("06") } ?? paper)] {
            k.maker = maker; p.repeats = .one; p.start(song, from: songs); await wait(0.8); k.start(p)
            let began = Date()
            while k.on && !k.ready && Date().timeIntervalSince(began) < 40 { await wait(0.2) }
            let took = Date().timeIntervalSince(began); await wait(1)
            let what = "\(maker.rawValue) with \(song.url.lastPathComponent): \(k.ready ? "voice out" : "not") after \(String(format: "%.1f", took)) s, tapped \(k.backing.calls) times, \(k.backing.format.mChannelsPerFrame) channels\(p.notice.map { ", said: \($0)" } ?? "")"
            // The simulated iPhone has no AI chip, so the big model may be too slow for it
            if maker == .model && !k.ready && p.notice?.contains("quick enough") == true { say("karaoke \(what)"); NotificationCenter.default.post(name: show, object: "Cover"); await wait(1); await shot("a-message") } else { check(k.ready && k.backing.calls > 5, "karaoke \(what)") }
            if maker == .apple { p.seek(8); NotificationCenter.default.post(name: show, object: "Lyrics"); await wait(1); await shot("a-karaoke") }
            k.stop(); p.notice = nil; await wait(0.4)
            check(p.av.currentItem?.audioMix == nil && p.playing, "karaoke off, music goes on")
        }
        k.maker = .model; p.start(paper, from: songs); await wait(1)
        NotificationCenter.default.post(name: show, object: "card"); await wait(1.5); await shot("a-card"); NotificationCenter.default.post(name: show, object: "no card"); await wait(1); p.repeats = .off
    }

    // The cat, the record and the sleep timer
    static func extras(_ p: Player, _ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        func loudest(_ a: [Float]) -> Float { a.reduce(0) { max($0, abs($1)) } }
        for f in ["01", "03", "04", "05", "06", "07"] {
            guard let s = songs.first(where: { $0.url.lastPathComponent.hasPrefix(f) }) else { continue }
            let all = await Samples.read(s.url, rate: 8000), bit = await Samples.read(s.url, from: 2, length: 3, rate: 44100)
            let n = all?.count ?? 0, m = bit?.count ?? 0, heard = loudest(bit ?? []) > 0.02
            let ok = n > 50000 && abs(m - 132300) < 9000 && heard
            if f == "07" { say("raw file: \(all?.count ?? 0) and \(bit?.count ?? 0) samples") } else { check(ok, "\(s.url.lastPathComponent) can be scratched: \(all?.count ?? 0) and \(bit?.count ?? 0) samples") }
        }
        let kick = songs.first { $0.url.lastPathComponent.hasPrefix("17") }!, began = Date(), b = await Pulse.of(kick.url), took = Date().timeIntervalSince(began)
        var on: Float = 1, off: Float = 0
        if b.count > 950 { for n in 4..<36 { let i = n * 25; on = min(on, max(b[i], b[i + 1], b[i + 2], b[i + 3])); off = max(off, b[i + 17]) } } else { on = 0 }
        check(on > 0.6 && off < 0.3, "the cat hears the drum: \(on) on it, \(off) between, \(String(format: "%.2f", took)) s")

        var wave = [Float](repeating: 0, count: 441000)
        for i in wave.indices { wave[i] = sin(Float(i % 44100) * 0.06) }
        let groove = Groove(); var out = [Float](repeating: 0, count: 4410)
        groove.start(5); groove.fill(wave, from: 0); groove.move(4.6)
        out.withUnsafeMutableBufferPointer { groove.play($0.baseAddress!, 4410) }; let loud = loudest(out), back = groove.now
        for _ in 0..<12 { out.withUnsafeMutableBufferPointer { groove.play($0.baseAddress!, 4410) } }
        let still = loudest(out), missed = abs(groove.now - 4.6)
        check(loud > 0.5 && back < 4.95 && missed < 0.01 && still < 0.05, "scratching backwards makes sound, holding still doesn't: \(back), \(groove.now)")
        Needle.shared.touch(kick.url, at: 4, volume: 0); await wait(0.5); Needle.shared.move(4.8); await wait(0.6); check(Needle.shared.scratching, "the needle runs"); Needle.shared.lift(); await wait(0.6)

        p.volume = 0.4; p.start(kick, from: songs); await wait(1); let full = p.av.volume
        Bedtime.shared.start(p, minutes: 3.0 / 60); await wait(1.2); let low = p.av.volume; await wait(2.6)
        check(low < full * 0.2 && !p.playing && !Bedtime.shared.on && abs(p.av.volume - full) < 0.001, "sleep timer: \(full), then \(low), then paused"); p.volume = 0

        p.seek(8); p.av.play(); await wait(1.5); await shot("f-cat")
        Bedtime.shared.start(p, minutes: 30); UserDefaults.standard.set(true, forKey: "vinyl"); await wait(1); await shot("f-record"); Bedtime.shared.stop()
        p.halt("test"); await wait(1); await shot("f-nap"); UserDefaults.standard.set(false, forKey: "vinyl")
    }

    static func lockScreen(_ songs: [Song], _ check: @MainActor (Bool, String) -> Void) async {
        let out = Playlist.music.appendingPathComponent("test-cards")
        if let song = songs.first(where: { $0.url.lastPathComponent.hasPrefix("01") }) {
            let began = Date(), url = await LockArt.video(song), took = Date().timeIntervalSince(began)
            var size = CGSize.zero, long = 0.0
            if let url { let a = AVURLAsset(url: url); long = (try? await a.load(.duration).seconds) ?? 0; if let t = try? await a.loadTracks(withMediaType: .video).first { size = (try? await t.load(.naturalSize)) ?? .zero }; try? FileManager.default.copyItem(at: url, to: out.appendingPathComponent("lockscreen.mp4")) }
            check(size == CGSize(width: 900, height: 1200) && abs(long - 8) < 0.15, "lock screen video \(Int(size.width))x\(Int(size.height)), \(String(format: "%.1f", long)) s, made in \(String(format: "%.1f", took)) s")
            if let still = await LockArt.still(song) { try? still.pngData()?.write(to: out.appendingPathComponent("lockscreen.png")) }
            check(!LockArt.info(for: song).isEmpty, "lock screen artwork is offered to iOS")
        }
    }

    nonisolated static func sounds() -> [SoundSpot] {
        let t = Date().timeIntervalSinceReferenceDate
        return [SoundSpot(x: 0, y: 0, z: 1, level: 0.8, kind: 1), SoundSpot(x: -1, y: 0, z: 1, level: 0.6, kind: 0), SoundSpot(x: 1, y: 0, z: 1, level: 0.6, kind: 3), SoundSpot(x: -1, y: 0, z: -1, level: 0.5, kind: 5),
                SoundSpot(x: 1, y: 0, z: -0.8, level: 0.7, kind: 2), SoundSpot(x: sin(t) * 0.8, y: 1, z: cos(t) * 0.8, level: 0.6, kind: 4)]
    }
}
#endif

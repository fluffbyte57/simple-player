#if DEBUG
import AVFoundation
import SwiftUI

// Used by the automatic build on a simulated iPhone. Not part of the released app.
@MainActor
enum PhoneTest {
    static let openPlayer = Notification.Name("test.open"), show = Notification.Name("test.show")
    nonisolated static func say(_ s: String) { print("TEST " + s); fflush(stdout) }
    static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    static func shot(_ name: String) async { say("SHOT \(name)"); await wait(4) }

    static func runIfAsked(_ p: Player) {
        guard CommandLine.arguments.contains("--selftest") else { return }
        Task {
            var bad = 0
            @MainActor func check(_ ok: Bool, _ what: String) { say((ok ? "ok    " : "FAIL  ") + what); if !ok { bad += 1 } }
            while p.scanning { await wait(0.1) }
            check(NativeDecoder.ready, "Atmos library loads")
            let songs = p.library.values.sorted { $0.id < $1.id }
            for s in songs { say("song  \(s.url.lastPathComponent): \(s.title) | \(s.artist) | \(s.fullQualityText) | \(s.losslessText) | atmos \(s.atmosText) | \(s.timeText)") }
            check(songs.count == 9, "found \(songs.count) songs")
            for name in ["06 surround.m4a", "07 raw.ec3"] {
                guard let s = songs.first(where: { $0.url.lastPathComponent == name }) else { continue }
                let path = s.id
                let (frames, spread) = await Task.detached { () -> (Int, Int) in
                    var n = 0, loud = 0
                    NativeDecoder.scenes(path, from: 0) { head in n += 1; if head.count > 8 && head[8] > 90 { loud += 1 }; return true }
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
            p.repeats = .one; p.start(s, from: songs); await wait(1); p.seek(3.2); await wait(0.7); check(p.lyricIndex >= 0, "seek and follow lyrics")
            p.toggle(); await wait(0.4); check(!p.playing, "pause"); p.toggle(); await wait(0.6); check(p.playing, "resume")
            let list = p.create("Self test", Array(songs.prefix(3)))
            let text = (try? String(contentsOf: list.url, encoding: .utf8)) ?? ""
            check(Playlist.load(list.url)?.songs == songs.prefix(3).map(\.id) && text.contains("../01 alac.m4a") && !text.contains("/var/"), "playlist survives the app moving")
            await shot("1-songs")
            NotificationCenter.default.post(name: openPlayer, object: nil); await wait(1.5)
            NotificationCenter.default.post(name: show, object: "Cover"); await shot("2-player")
            NotificationCenter.default.post(name: show, object: "Lyrics"); await shot("3-lyrics")
            p.pretendAtmos()
            p.room.now = { sounds() }
            p.room.spectrum = { (0..<48).map { i in 0.45 + 0.35 * sin(Double(i) * 0.4 + Date().timeIntervalSinceReferenceDate * 3) } }
            NotificationCenter.default.post(name: show, object: "3D room"); await shot("4-room")
            NotificationCenter.default.post(name: show, object: "fancy"); await wait(1); await shot("5-fancy")
            check(p.room.shown.contains { $0 > 0.3 }, "3D room is running")
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { say("rotate: \($0.localizedDescription)") } }
            await wait(2); await shot("6-fancy-wide")
            p.delete(list)
            say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED")
        }
    }

    nonisolated static func sounds() -> [SoundSpot] {
        let t = Date().timeIntervalSinceReferenceDate
        return [SoundSpot(x: 0, y: 0, z: 1, level: 0.8, kind: 1), SoundSpot(x: -1, y: 0, z: 1, level: 0.6, kind: 0), SoundSpot(x: 1, y: 0, z: 1, level: 0.6, kind: 3), SoundSpot(x: -1, y: 0, z: -1, level: 0.5, kind: 5),
                SoundSpot(x: 1, y: 0, z: -0.8, level: 0.7, kind: 2), SoundSpot(x: sin(t) * 0.8, y: 1, z: cos(t) * 0.8, level: 0.6, kind: 4)]
    }
}
#endif

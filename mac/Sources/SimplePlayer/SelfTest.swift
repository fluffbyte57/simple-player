#if DEBUG
import AVFoundation
import SwiftUI

// Used by the automatic build: plays every song in a folder and reports what happened. Not part of the released app.
@MainActor
enum SelfTest {
    nonisolated static func say(_ s: String) { print("TEST " + s); fflush(stdout) }
    static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    static func runIfAsked(_ p: Player) {
        guard let i = CommandLine.arguments.firstIndex(of: "--selftest") else { return }
        let folder = URL(fileURLWithPath: CommandLine.arguments[i + 1])
        Task {
            var bad = 0
            @MainActor func check(_ ok: Bool, _ what: String) { say((ok ? "ok    " : "FAIL  ") + what); if !ok { bad += 1 } }
            while p.scanning { await wait(0.1) }
            p.folder = folder; p.library = [:]
            await p.scan()
            let songs = p.library.values.sorted { $0.id < $1.id }
            for s in songs { say("song  \(s.url.lastPathComponent): \(s.title) | \(s.artist) | \(s.fullQualityText) | \(s.losslessText) | atmos \(s.atmosText) | \(s.timeText)") }
            p.volume = 0
            for s in songs {
                p.start(s, from: songs)
                await wait(2.5)
                let t = p.av.currentTime().seconds
                if s.url.lastPathComponent.contains("broken") { check(p.problem != nil, "\(s.url.lastPathComponent) reports a problem: \(p.problem ?? "none")"); continue }
                if ["01 alac.m4a", "03 flac.flac"].contains(s.url.lastPathComponent) { check(p.cover != nil && s.artist == "Test" && s.album == "Tones", "\(s.url.lastPathComponent) has its cover and tags") }
                check(t > 0.5 && p.problem == nil, "\(s.url.lastPathComponent) plays, at \(String(format: "%.2f", t)) s, lyrics \(p.lyrics?.count ?? 0), cover \(p.cover != nil), \(p.problem ?? "no problem")")
            }
            if let s = songs.first(where: { Lyrics.forSong($0.url) != nil }) {
                p.start(s, from: songs); await wait(1); p.seek(3.2); await wait(0.6)
                check(p.lyricIndex >= 0 && p.av.currentTime().seconds > 3, "seek and follow lyrics, line \(p.lyricIndex): \(p.lyrics?[max(0, p.lyricIndex)].text ?? "")")
                p.toggle(); await wait(0.4); check(!p.playing, "pause"); p.toggle(); await wait(0.4); check(p.playing, "resume")
                p.seek(max(0, p.length - 1)); await wait(3); check(p.current != s, "moves on to the next song by itself")
            }
            let name = "Self test \(Int.random(in: 1000...9999))", list = p.create(name, Array(songs.prefix(2)))
            p.add([songs[1], songs[2]], to: list)
            check(Playlist.load(list.url)?.songs == songs.prefix(3).map(\.id), "playlist saves and loads without doubles")
            check(p.problem(withName: name) != nil && p.problem(withName: "a/b") != nil && p.problem(withName: "Fine") == nil, "playlist name checks")
            p.delete(list)
            // Queue, pins, icons and word timing
            let few = Array(songs.prefix(4)); p.shuffle = false; p.start(few[1], from: few); p.playNext([few[3]]); p.playLast([few[0]])
            check(p.upNext.map(\.song) == [few[3], few[2], few[3], few[0]], "Play Next and Play Last"); p.removeUpNext(IndexSet(integer: 0)); check(p.upNext.count == 3, "remove from Up Next")
            let marks = Marks.shared, had = songs.filter { marks.pinned($0) }
            for s in songs.prefix(6) { marks.pin(s, true) }
            check(marks.sort(songs).pinned.count == 6 && Marks().pinned(songs[0]), "six pins, and they're remembered")
            let named = p.create("Night drive", few), plain = p.create("Tones", few); marks.set(.init(symbol: "moon.stars.fill", color: Marks.colors[6]), for: named)
            check(Marks().icon(named)?.symbol == "moon.stars.fill", "playlist icons are remembered")
            let guess = Lyrics.parse("[00:01.00]one two three\n[00:03.00]four five sixes\n[00:05.00]seven eight\n[00:20.00]nine ten")!
            check(guess.allSatisfy { !$0.words.isEmpty && abs($0.words[0].start - $0.time!) < 0.001 } && guess[2].words.last!.end < 8, "words get their time from the lines")
            defer { for s in songs where !had.contains(s) { marks.pin(s, false) }; marks.set(nil, for: named); p.delete(named); p.delete(plain) }
            // The room, with made-up sounds
            p.room.now = { SelfTest.sounds() }
            p.room.spectrum = { (0..<48).map { i in 0.45 + 0.35 * sin(Double(i) * 0.4 + Date().timeIntervalSinceReferenceDate * 3) } }
            if let s = songs.first(where: { Lyrics.forSong($0.url) != nil }) {
                p.repeats = .one
                p.start(s, from: songs); await wait(1); p.pretendAtmos()
                UserDefaults.standard.set(false, forKey: "room"); await wait(1.5); p.seek(3.8); await wait(0.6); shot("1-library")
                if let sing = songs.first(where: { $0.url.lastPathComponent.hasPrefix("11") }) { p.start(sing, from: songs); await wait(1); p.seek(15); await wait(1.2); shot("5-dots"); await wait(0.5); p.start(s, from: songs); await wait(1); p.pretendAtmos() }
                UserDefaults.standard.set(true, forKey: "room"); await wait(2); shot("2-room")
                UserDefaults.standard.set(false, forKey: "lyrics"); UserDefaults.standard.set(false, forKey: "room"); await wait(1); shot("4-wide"); UserDefaults.standard.removeObject(forKey: "lyrics")
                p.setFancy(true); await wait(4); p.pretendAtmos(); await wait(1); shot("3-fancy")
                check(NSApp.windows.contains { $0.styleMask.contains(.fullScreen) }, "fancy mode fills the screen")
                p.setFancy(false); await wait(3); check(!NSApp.windows.contains { $0.styleMask.contains(.fullScreen) } && !p.fancy, "and leaves it again")
                p.setFancy(true); await wait(3)
                UserDefaults.standard.removeObject(forKey: "room"); p.repeats = .off
            }
            check(!p.room.bars.isEmpty && p.room.shown.contains { $0 > 0.3 }, "3D room is running")
            say(bad == 0 ? "ALL PASSED" : "\(bad) FAILED")
            if CommandLine.arguments.contains("--stay") { return }
            exit(bad == 0 ? 0 : 1)
        }
    }

    // A picture of just this app's window
    static func shot(_ name: String) {
        guard let w = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) else { return }
        let c = Process()
        c.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        c.arguments = ["-x", "-o", "-l\(w.windowNumber)", "/tmp/\(name).png"]
        try? c.run()
    }

    static func sounds() -> [SoundSpot] {
        let t = Date().timeIntervalSinceReferenceDate
        return [SoundSpot(x: 0, y: 0, z: 1, level: 0.8, kind: 1), SoundSpot(x: -1, y: 0, z: 1, level: 0.6, kind: 0), SoundSpot(x: 1, y: 0, z: 1, level: 0.6, kind: 3), SoundSpot(x: -1, y: 0, z: -1, level: 0.5, kind: 5),
                SoundSpot(x: 1, y: 0, z: -0.8, level: 0.7, kind: 2), SoundSpot(x: sin(t) * 0.8, y: 1, z: cos(t) * 0.8, level: 0.6, kind: 4)]
    }
}
#endif

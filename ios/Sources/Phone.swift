import AVFoundation
import UIKit

// Things only an iPhone needs: playing with the screen locked, headphones, and remembering the library.
enum Output {
    static func onHeadphones() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio].contains($0.portType) }
    }
    static func whenChanged(_ action: @escaping () -> Void) {
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in action() }
    }
}

extension Player {
    static let shared = Player()                            // one for the screen and for Siri

    func phoneSetup() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? session.setSupportsMultichannelContent(true)
        // Siri can start the app without a screen just to ask something; that shouldn't stop other music
        if UIApplication.shared.applicationState != .background { try? session.setActive(true) }
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            // After a phone call, carry on if iOS says that's fine
            guard let type = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, type == AVAudioSession.InterruptionType.ended.rawValue,
                  let options = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) else { return }
            MainActor.assumeIsolated { if self?.current != nil { self?.av.play() } }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            // Headphones unplugged: stop, instead of playing out loud
            guard let why = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, why == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            MainActor.assumeIsolated { self?.av.pause() }
        }
        for moment in [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            center.addObserver(forName: moment, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.keepNow() } }
        }
        try? FileManager.default.createDirectory(at: Playlist.folder, withIntermediateDirectories: true)
        heard = { song, seconds in History.shared.hear(song, seconds) }
        turned = { History.shared.finish() }
        extraInfo = { s in
            var info = LockArt.info(for: s)
            #if canImport(MediaIntents)
            if #available(iOS 27.0, *) { info.merge(SiriAI.nowPlaying(s)) { a, _ in a } }
            #endif
            return info
        }
        chosen = { s in
            #if canImport(MediaIntents)
            if #available(iOS 27.0, *) { SiriAI.learn(s) }
            #endif
        }
        Karaoke.shared.watch(self)
        roomChanged = { [weak self] in if let self { LockArt.prepare(self) } }
    }

    // Reading hundreds of songs takes a while on a phone, so what was read is kept for next time.
    nonisolated private static let memory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("library-2.json")
    private struct Known: Codable { let path: String, size: Int, changed: Double, song: Song }
    nonisolated private static func stamp(_ path: String) -> (Int, Double)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), let size = a[.size] as? Int, let date = a[.modificationDate] as? Date else { return nil }
        return (size, date.timeIntervalSince1970)
    }

    // The library as it was last time
    func recall() async {
        guard library.isEmpty else { return }
        let root = Playlist.music.path + "/"
        let songs = await Task.detached { () -> [String: Song] in
            guard let data = try? Data(contentsOf: Player.memory), let known = try? JSONDecoder().decode([Known].self, from: data) else { return [:] }
            var songs: [String: Song] = [:]
            for k in known {
                let url = URL(fileURLWithPath: root + k.path)
                guard let s = Player.stamp(url.path), s.0 == k.size, abs(s.1 - k.changed) < 1 else { continue }
                songs[url.path] = Song(url: url, copying: k.song)
            }
            return songs
        }.value
        if library.isEmpty { library = songs }
    }

    func refresh() async {
        let root = Playlist.music.path + "/"
        await recall()
        restore(sure: false)
        await scan()
        restore(sure: true)
        let now = Array(library.values)
        await Task.detached {
            let known = now.compactMap { s in Player.stamp(s.id).map { Known(path: String(s.id.dropFirst(root.count)), size: $0.0, changed: $0.1, song: s) } }
            try? JSONEncoder().encode(known).write(to: Player.memory, options: .atomic)
        }.value
        await Explicit.shared.refresh(library)
        Timing.shared.look(Array(library.values))
        SiriSentences.updateAppShortcutParameters()          // new songs and playlists are new words for Siri
    }

    // Copies files or whole folders picked in the Files app into this app.
    func bringIn(_ urls: [URL]) async {
        let failed = await Task.detached { () -> Int in
            var failed = 0
            for url in urls {
                let open = url.startAccessingSecurityScopedResource()
                defer { if open { url.stopAccessingSecurityScopedResource() } }
                let to = Playlist.music.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: to.path) { continue }
                do { try FileManager.default.copyItem(at: url, to: to) } catch { failed += 1 }
            }
            return failed
        }.value
        if failed > 0 { notice = failed == 1 ? "One item couldn't be copied. Is there enough space?" : "\(failed) items couldn't be copied. Is there enough space?" }
        await refresh()
    }

    func deleteSong(_ s: Song) {
        if current == s { step(1) }
        forget(s)
        try? FileManager.default.removeItem(at: s.url)
        try? FileManager.default.removeItem(at: s.url.deletingPathExtension().appendingPathExtension("lrc"))
        library[s.id] = nil
    }
}

extension Song {
    init(url: URL, copying s: Song) {
        self.init(url: url, title: s.title, artist: s.artist, album: s.album, genre: s.genre, trackNo: s.trackNo, duration: s.duration, codec: s.codec, lossless: s.lossless, unreadable: s.unreadable,
                  sampleRate: s.sampleRate, bits: s.bits, channels: s.channels, kbps: s.kbps, atmos: s.atmos)
    }
}

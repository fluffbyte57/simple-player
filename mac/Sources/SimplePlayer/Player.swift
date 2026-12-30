import AVFoundation
import Combine
import MediaPlayer
import SwiftUI

@MainActor
final class Player: ObservableObject {
    enum Repeat: Int { case off, all, one }

    @Published var library: [String: Song] = [:]
    @Published var playlists = Playlist.loadAll()
    @Published var scanning = false
    @Published var folder: URL

    @Published private(set) var current: Song?
    @Published private(set) var playing = false
    @Published private(set) var problem: String?
    @Published private(set) var cover: PlatformImage?
    @Published private(set) var lyrics: [LyricLine]?
    @Published private(set) var lyricIndex = -1
    @Published private(set) var length = 0.0
    @Published var position = 0.0
    @Published var headphones = Output.onHeadphones()
    @Published var fancy = false
    @Published var shuffle = false { didSet { buildQueue(); UserDefaults.standard.set(shuffle, forKey: "shuffle") } }
    @Published var repeats = Repeat.off { didSet { UserDefaults.standard.set(repeats.rawValue, forKey: "repeat") } }
    @Published var volume = 0.7 { didSet { av.volume = Float(volume * volume); UserDefaults.standard.set(volume, forKey: "volume") } }     // squared sounds even to the ear
    var dragging = false                                    // the position slider is being held

    let av = AVPlayer()
    let room = RoomModel()
    private(set) var feed: SceneFeed?
    private var source: [Song] = [], queue: [Song] = []     // the list playback started from, and the same in play order
    private var movedOnItsOwn = false, skipped = 0
    private var watching = Set<AnyCancellable>(), itemWatch: AnyCancellable?, endWatch: AnyCancellable?

    init() {
        let d = UserDefaults.standard
        #if os(macOS)
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
        let saved = d.string(forKey: "folder").map { URL(fileURLWithPath: $0) }
        folder = saved.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? music
        #else
        folder = Playlist.music
        #endif
        if d.object(forKey: "volume") != nil { volume = d.double(forKey: "volume") }
        shuffle = d.bool(forKey: "shuffle")
        repeats = Repeat(rawValue: d.integer(forKey: "repeat")) ?? .off
        av.volume = Float(volume * volume)
        av.actionAtItemEnd = .pause
        room.now = { [weak self] in self?.soundsNow() }
        room.spectrum = { [weak self] in guard let self, let feed = self.feed else { return nil }; return feed.spectrum(self.av.currentTime().seconds) }

        av.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] s in
            guard let self else { return }
            self.playing = s != .paused
            if s == .playing { self.skipped = 0 }
            self.tellMac()
        }.store(in: &watching)
        av.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        Output.whenChanged { [weak self] in MainActor.assumeIsolated { self?.headphones = Output.onHeadphones() } }
        mediaKeys()
        #if os(iOS)
        phoneSetup()
        #endif
    }

    // MARK: Library

    func scan() async {
        if scanning { return }
        scanning = true
        let root = folder, known = library
        let songs = await Task.detached { await Library.scan(root, known: known) }.value
        library = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        scanning = false
    }

    #if os(macOS)
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Pick the folder your music is in"
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url
        UserDefaults.standard.set(url.path, forKey: "folder")
        library = [:]
        Task { await scan() }
    }
    #endif

    // MARK: Playlists

    func update(_ list: Playlist, _ change: (inout Playlist) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == list.id }) else { return }
        change(&playlists[i])
        save(playlists[i])
    }
    func add(_ songs: [Song], to list: Playlist) {
        update(list) { p in for s in songs where !p.songs.contains(s.id) { p.songs.append(s.id) } }
    }
    private func save(_ p: Playlist) { do { try p.save() } catch { alert("Couldn't save the playlist.", error.localizedDescription) } }

    // Returns what's wrong with a name, or nil if it's fine.
    func problem(withName name: String, renaming: Playlist? = nil) -> String? {
        if name.isEmpty { return "Type a name first." }
        if name.contains("/") || name.contains(":") || name.hasPrefix(".") { return "A name can't use / or : or start with a dot." }
        if playlists.contains(where: { $0.id != renaming?.id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return "You already have a playlist with that name." }
        return nil
    }
    func create(_ name: String, _ songs: [Song]) -> Playlist {
        let p = Playlist(url: Playlist.folder.appendingPathComponent(name + ".m3u8"), songs: songs.map(\.id))
        save(p)
        playlists = Playlist.loadAll()
        return p
    }
    func rename(_ p: Playlist, to name: String) -> Playlist? {
        let url = p.url.deletingLastPathComponent().appendingPathComponent(name + ".m3u8")
        do { try FileManager.default.moveItem(at: p.url, to: url) } catch { alert("Couldn't rename the playlist.", error.localizedDescription); return nil }
        playlists = Playlist.loadAll()
        return playlists.first { $0.url.path == url.path }
    }
    func delete(_ p: Playlist) {
        do {
            #if os(macOS)
            try FileManager.default.trashItem(at: p.url, resultingItemURL: nil)
            #else
            try FileManager.default.removeItem(at: p.url)
            #endif
        } catch { alert("Couldn't delete the playlist.", error.localizedDescription) }
        playlists = Playlist.loadAll()
    }
    #if os(macOS)
    private func alert(_ title: String, _ text: String) { let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal() }
    #else
    @Published var notice: String?
    private func alert(_ title: String, _ text: String) { notice = title + " " + text }
    #endif

    // MARK: Playback

    func start(_ song: Song, from list: [Song]) {
        source = list
        current = song
        movedOnItsOwn = false
        buildQueue()
        load(song)
    }

    private func buildQueue() {
        queue = source
        guard shuffle else { return }
        queue.shuffle()
        if let c = current, let i = queue.firstIndex(of: c) { queue.remove(at: i); queue.insert(c, at: 0) }
    }

    func step(_ by: Int, byHand: Bool = true) {
        guard let c = current, !queue.isEmpty else { return }
        var i = (queue.firstIndex(of: c) ?? -1) + by
        if i >= queue.count || i < 0 {
            if repeats == .off && !byHand { av.pause(); seek(0); return }
            i = i < 0 ? queue.count - 1 : 0
        }
        movedOnItsOwn = !byHand
        load(queue[i])
    }

    func previous() { if av.currentTime().seconds > 3 { seek(0) } else { step(-1) } }

    func toggle() {
        guard let c = current else { return }
        if av.currentItem == nil { movedOnItsOwn = false; load(c) } else if playing { av.pause() } else { av.play() }
    }

    private func load(_ song: Song) {
        current = song
        problem = nil; position = 0; length = song.duration; lyricIndex = -1
        lyrics = Lyrics.forSong(song.url)
        feed?.stop()
        feed = song.atmos == true && roomShown ? SceneFeed(song) : nil

        let item = AVPlayerItem(url: song.url)
        item.allowedAudioSpatializationFormats = .multichannel      // Atmos and surround in 3D; normal stereo stays untouched
        itemWatch = item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self, weak item] s in
            guard let self, let item, item === self.av.currentItem else { return }
            if s == .failed { self.failed(item.error) } else if s == .readyToPlay, item.duration.isNumeric { self.length = item.duration.seconds }
        }
        endWatch = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item).receive(on: DispatchQueue.main).sink { [weak self, weak item] _ in
            guard let self, item === self.av.currentItem else { return }
            if self.repeats == .one { self.seek(0); self.av.play() } else { self.step(1, byHand: false) }
        }
        av.replaceCurrentItem(with: item)
        av.play()
        Task {
            let picture = await Library.cover(song.url)
            if current == song { cover = picture; room.cover = picture; tellMac() }
        }
        tellMac()
    }

    private func failed(_ error: Error?) {
        av.replaceCurrentItem(with: nil)
        problem = FileManager.default.fileExists(atPath: current?.id ?? "") ? "Can't play this file. \(error?.localizedDescription ?? "")" : "The file isn't there any more."
        skipped += 1
        if movedOnItsOwn && skipped < queue.count { step(1, byHand: false) }     // don't let one bad file stop the music
    }

    func seek(_ seconds: Double) {
        position = seconds
        feed?.seek(seconds)
        av.seek(to: CMTime(seconds: seconds, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero) { _ in Task { @MainActor in self.tellMac() } }
    }

    private func tick(_ t: Double) {
        if !dragging { position = t }
        guard let lines = lyrics, lines[0].time != nil else { return }
        let i = lines.lastIndex { $0.time! <= t } ?? -1
        if i != lyricIndex { lyricIndex = i }
    }

    #if DEBUG
    func pretendAtmos() { current?.atmos = true; headphones = true }     // for the self test: there's no Atmos music to test with
    #endif

    // MARK: 3D room

    // Unpacking the sounds takes some power, so the iPhone only does it while a room is on screen.
    #if os(macOS)
    let roomShown = true
    #else
    var roomShown = false {
        didSet {
            guard roomShown != oldValue else { return }
            feed?.stop(); feed = nil
            if roomShown, let c = current, c.atmos == true { feed = SceneFeed(c); feed?.seek(av.currentTime().seconds) }
        }
    }
    #endif

    var canRoom: Bool { current?.atmos == true && headphones }

    // Is a lyric line being sung right now? A line counts for up to 6 seconds, or until the next one.
    var singing: Bool {
        guard let lines = lyrics, lyricIndex >= 0, let t = lines[lyricIndex].time else { return false }
        return !lines[lyricIndex].text.isEmpty && av.currentTime().seconds - t < 6
    }

    private func soundsNow() -> [SoundSpot]? {
        guard var all = feed?.spots(av.currentTime().seconds) else { return nil }
        // Many songs have no separate dot for the singer: the voice is shared between the front dots. The lyrics tell us when.
        if singing && !all.contains(where: { $0.kind == 1 && $0.level > 0.35 }) {
            for i in all.indices where (all[i].kind == 0 || all[i].kind == 5) && all[i].z > 0.6 && all[i].y < 0.2 { all[i].kind = 1 }
        }
        return all
    }

    // MARK: Media keys and Now Playing

    private func mediaKeys() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.addTarget { [weak self] _ in Task { @MainActor in if let self { action(self) } }; return .success }
        }
        on(c.playCommand) { $0.av.play() }
        on(c.pauseCommand) { $0.av.pause() }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.nextTrackCommand) { $0.step(1) }
        on(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in self?.seek(t) }
            return .success
        }
    }

    private func tellMac() {
        guard let s = current else { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: s.title, MPMediaItemPropertyArtist: s.artist, MPMediaItemPropertyAlbumTitle: s.album, MPMediaItemPropertyPlaybackDuration: length,
                                   MPNowPlayingInfoPropertyElapsedPlaybackTime: av.currentTime().seconds, MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
        if let cover { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cover.size) { _ in cover } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }
}

import AVFoundation
import Combine
import MediaPlayer
import SwiftUI

struct QueueItem: Identifiable {
    enum Kind: Int { case list, next, last }                // from the list, or added with Play Next or Play Last
    let id = UUID()
    let song: Song
    var kind = Kind.list
}

// The second the song is at. It changes ten times a second, so it's kept apart: only what shows it is drawn again then.
@MainActor
final class PlayerClock: ObservableObject { @Published var position = 0.0 }

// For a view that shows the time
struct Ticking<Content: View>: View {
    @ObservedObject var clock: PlayerClock
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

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
    let clock = PlayerClock()
    var position: Double { get { clock.position } set { clock.position = newValue } }
    @Published var headphones = Output.onHeadphones()
    @Published var fancy = false
    @Published var shuffle = false { didSet { buildQueue(); UserDefaults.standard.set(shuffle, forKey: "shuffle") } }
    @Published var repeats = Repeat.off { didSet { UserDefaults.standard.set(repeats.rawValue, forKey: "repeat") } }
    @Published var volume = 0.7 { didSet { setLoudness(); UserDefaults.standard.set(volume, forKey: "volume") } }
    @Published var fade = 0.0 { didSet { if tail?.started != true { dropTail() }; UserDefaults.standard.set(fade, forKey: "fade") } }     // how many seconds one song blends into the next; 0 is off
    private var fading = 1.0                                // how far this song has faded in: 1 is full sound, 0 is silent
    private var incoming = 0.0                              // how long that takes, in seconds
    private var tail: Tail?, blending = false               // the end of the last song, while the next one has begun
    var holdEnd = false                                     // stay on this song until it's over (sleep timer)
    var tailMade: ((AVPlayerItem) -> Void)?                 // karaoke needs to work on that one too
    var dragging = false                                    // the position slider is being held

    let av = AVPlayer()
    let room = RoomModel()
    private(set) var feed: SceneFeed?
    @Published private(set) var queue: [QueueItem] = [] { didSet { keepSoon() } }     // everything in play order, with songs queued by hand mixed in
    @Published private(set) var place = 0 { didSet { keepSoon() } }     // where in it we are
    private var source: [Song] = []                         // the list playback started from
    var heard: ((Song, Double) -> Void)?                    // a bit more of a song was really listened to (seconds)
    var chosen: ((Song) -> Void)?                           // somebody picked a song by hand
    var bySiri = false
    var turned: (() -> Void)?                               // a song ended, was skipped or started over
    var roomChanged: (() -> Void)?                          // a 3D room appeared or went away
    var extraInfo: ((Song) -> [String: Any])?               // more for the lock screen
    private var lastTick = 0.0                              // the second of the last look
    private var resumeAt: Double?                           // where to go once the song is ready
    private var keeping: Task<Void, Never>?, keptSecond = -1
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
        fade = d.double(forKey: "fade")
        setLoudness()
        av.actionAtItemEnd = .pause
        room.now = { [weak self] in self?.soundsNow() }
        room.spectrum = { [weak self] in guard let self, let feed = self.feed else { return nil }; return feed.spectrum(self.av.currentTime().seconds) }

        av.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] s in
            guard let self else { return }
            self.playing = s != .paused
            if s == .playing { self.skipped = 0 } else if s == .paused { self.keepPosition() }
            self.tailFollows()
            self.tellMac()
        }.store(in: &watching)
        setPace()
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
        // The same files as before: then no list has to be drawn again
        if songs.count != library.count || songs.contains(where: { known[$0.id] == nil }) { library = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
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
    func alert(_ title: String, _ text: String) { let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal() }
    #else
    @Published var notice: String?
    func alert(_ title: String, _ text: String) { notice = title + " " + text }
    #endif

    // MARK: Playback

    func start(_ song: Song, from list: [Song]) {
        source = list
        turned?()
        current = song
        movedOnItsOwn = false
        buildQueue()
        load(song)
        if !bySiri { chosen?(song) }
    }

    var upNext: [QueueItem] { place + 1 < queue.count ? Array(queue[(place + 1)...]) : [] }

    // Songs queued by hand stay queued when shuffle changes or another list starts.
    private func buildQueue() {
        guard let c = current else { return }
        let next = upNext.filter { $0.kind == .next }, last = upNext.filter { $0.kind == .last }
        var list = source.map { QueueItem(song: $0) }
        if shuffle { list.shuffle() }
        if let i = list.firstIndex(where: { $0.song == c }) {
            place = i
            if shuffle { list.swapAt(0, i); place = 0 }
        } else { list.insert(QueueItem(song: c), at: 0); place = 0 }
        list.insert(contentsOf: next, at: place + 1)
        queue = list + last
    }

    func playNext(_ songs: [Song]) {
        guard current != nil, !queue.isEmpty else { if let s = songs.first { start(s, from: songs) }; return }
        queue.insert(contentsOf: songs.map { QueueItem(song: $0, kind: .next) }, at: place + 1)
    }
    func playLast(_ songs: [Song]) {
        guard current != nil, !queue.isEmpty else { if let s = songs.first { start(s, from: songs) }; return }
        queue += songs.map { QueueItem(song: $0, kind: .last) }
    }
    func jump(to item: QueueItem) {
        guard let i = queue.firstIndex(where: { $0.id == item.id }) else { return }
        movedOnItsOwn = false
        place = i
        load(queue[i].song)
    }
    // Positions here count from the song after the current one.
    func removeUpNext(_ at: IndexSet) { let list = upNext; removeQueued(Set(at.filter(list.indices.contains).map { list[$0].id })) }
    // By name instead of by position: the song may have changed while the list was open
    func removeQueued(_ ids: Set<UUID>) {
        let gone = upNext.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        queue = Array(queue[...place]) + upNext.filter { !ids.contains($0.id) }
        // Turning shuffle on or off builds the queue again, and what was removed shouldn't come back then
        for q in gone where q.kind == .list && q.song != current && !queue.contains(where: { $0.kind == .list && $0.song == q.song }) { source.removeAll { $0 == q.song } }
    }
    func reorderUpNext(_ ids: [UUID]) {
        let rank = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a }), list = upNext
        guard place < queue.count, list.allSatisfy({ rank[$0.id] != nil }) else { return }
        queue = Array(queue[...place]) + list.sorted { rank[$0.id]! < rank[$1.id]! }
    }
    // Speaks up when the songs after this one change, and only then
    var queueChanged: AnyPublisher<[QueueItem], Never> { $queue.combineLatest($place) { q, p in p + 1 < q.count ? Array(q[(p + 1)...]) : [] }.debounce(for: .milliseconds(20), scheduler: DispatchQueue.main).eraseToAnyPublisher() }
    func moveUpNext(_ from: IndexSet, _ to: Int) { queue.move(fromOffsets: IndexSet(from.map { $0 + place + 1 }), toOffset: to + place + 1) }
    func forget(_ song: Song) {
        let before = queue[..<min(place, queue.count)].filter { $0.song == song }.count
        queue.removeAll { $0.song == song }
        source.removeAll { $0 == song }
        place = max(0, place - before)
    }

    func step(_ by: Int, byHand: Bool = true) {
        guard current != nil, !queue.isEmpty else { return }
        var i = place + by
        if i >= queue.count || i < 0 {
            if repeats == .off && !byHand { turned?(); halt("The queue was over."); seek(0); return }
            i = i < 0 ? queue.count - 1 : 0
        }
        movedOnItsOwn = !byHand
        place = i
        load(queue[i].song)
    }

    // Starts a song so that it's at the right place at the right moment, to the hundredth of a second.
    // `plan` says when to start and where in the song, seen from any point in time. Returns how far off it was.
    func startSharp(_ song: Song, then: [Song], _ plan: @escaping (Date) -> (when: Date, at: Double)) async -> Double {
        source = [song] + then.filter { $0 != song }
        current = song; movedOnItsOwn = false; buildQueue()
        stopping?("you")                                // quiet for a moment on purpose
        let first = plan(Date()).at
        load(song, at: first > 0 ? first + 1.5 : nil, play: false)
        drowsy = 1
        for _ in 0..<150 where av.currentItem?.status != .readyToPlay || resumeAt != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard current == song, av.currentItem?.status == .readyToPlay else { av.play(); return 9 }
        av.automaticallyWaitsToMinimizeStalling = false
        defer { av.automaticallyWaitsToMinimizeStalling = true }
        let now = Date(), soon = now.addingTimeInterval(0.4), (when, at) = plan(soon), go = max(when, soon)
        if at > 0 || first > 0 { _ = await av.seek(to: CMTime(seconds: at, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero) }
        let host = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: go.timeIntervalSinceNow, preferredTimescale: 1_000_000))
        av.setRate(1, time: CMTime(seconds: at, preferredTimescale: 48000), atHostTime: host)
        try? await Task.sleep(nanoseconds: UInt64(max(0, go.timeIntervalSinceNow + 0.8) * 1e9))
        guard current == song, av.rate > 0 else { return 9 }
        return av.currentTime().seconds - (at + Date().timeIntervalSince(go))
    }

    // Every pause that somebody wanted goes through here, so the others stand out
    var stopping: ((String) -> Void)?
    func halt(_ why: String = "you") { stopping?(why); av.pause() }
    // The same song once more, from the same second
    func again(play: Bool = true) { guard let c = current else { return }; let t = av.currentTime().seconds; load(c, at: t.isFinite && t > 0 ? t : away ? lastTick : position, play: play) }

    func previous() { if av.currentTime().seconds > 3 { seek(0) } else { step(-1) } }

    func toggle() {
        guard let c = current else { return }
        if av.currentItem == nil { movedOnItsOwn = false; load(c) } else if playing { halt() } else { av.play() }
    }

    private func load(_ song: Song, at start: Double? = nil, play: Bool = true) {
        turned?()
        lastTick = 0
        current = song
        problem = nil; position = start ?? 0; resumeAt = start; length = song.duration; lyricIndex = -1
        if !blending { dropTail(); incoming = 0 }
        fading = blending ? 0 : 1; setLoudness()
        readLyrics()
        feed?.stop()
        feed = song.atmos == true && roomShown && !away ? SceneFeed(song) : nil
        paceFeed()
        setPace()

        let item = early?.song == song ? AVPlayerItem(asset: early!.asset) : AVPlayerItem(url: song.url)
        early = nil
        item.allowedAudioSpatializationFormats = .multichannel      // Atmos and surround in 3D; normal stereo stays untouched
        itemWatch = item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self, weak item] s in
            guard let self, let item, item === self.av.currentItem else { return }
            if s == .failed { self.failed(item.error) } else if s == .readyToPlay {
                if item.duration.isNumeric { self.length = item.duration.seconds }
                if let t = self.resumeAt { self.resumeAt = nil; self.seek(t) }
            }
        }
        endWatch = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item).receive(on: DispatchQueue.main).sink { [weak self, weak item] _ in
            guard let self, item === self.av.currentItem else { return }
            if self.repeats == .one { self.turned?(); self.seek(0); self.av.play() } else { self.step(1, byHand: false) }
        }
        if away, play { almostOver?() }
        av.replaceCurrentItem(with: item)
        if play { av.play() }
        Task {
            let picture = await Library.cover(song.url)
            if current == song { cover = picture; room.cover = picture; tellMac() }
        }
        tellMac()
    }

    var cleanLyrics: (([LyricLine]) -> [LyricLine])?        // stars out swears, if that's switched on
    var findLyrics: ((Song) -> [LyricLine]?)?               // the iPhone moves them a little if they're off
    func readLyrics() {
        let raw = current.flatMap { s in findLyrics.map { $0(s) } ?? Lyrics.forSong(s.url) }
        lyrics = raw.map { cleanLyrics?($0) ?? $0 }
    }

    private func failed(_ error: Error?) {
        av.replaceCurrentItem(with: nil)
        problem = FileManager.default.fileExists(atPath: current?.id ?? "") ? "Can't play this file. \(error?.localizedDescription ?? "")" : "The file isn't there any more."
        skipped += 1
        if movedOnItsOwn && skipped < queue.count { step(1, byHand: false) }     // don't let one bad file stop the music
    }

    var drowsy = 1.0 { didSet { if drowsy != oldValue { setLoudness() } } }       // goes down to 0 when the sleep timer runs out
    private func setLoudness() { av.volume = Float(loudness * sin(fading * .pi / 2)) }
    private var loudness: Double { let v = volume * drowsy; return v * v }       // squared sounds even to the ear

    // MARK: Crossfade
    // A second player takes over the end of the song, exactly in step, while this one starts the next song.

    @MainActor final class Tail {
        let player = AVPlayer(), song: Song
        var ready = false, started = false, from = 0.0, length = 0.0, clock: Timer?
        init(_ s: Song) { song = s }
    }

    private func crossfade(_ t: Double) {
        guard t.isFinite else { return }
        if incoming > 0 {
            let level = max(0, min(1, t / incoming))
            if level != fading { fading = level; setLoudness() }
            if level >= 1 { incoming = 0 }
        }
        guard fade > 0, playing, !dragging, !holdEnd, repeats != .one, length > fade * 2.5, resumeAt == nil, av.currentItem?.status == .readyToPlay, place + 1 < queue.count || repeats == .all else { return }
        let left = length - t
        if tail == nil, left < fade + 12, left > 2 { prepareTail() }
        if let x = tail, x.ready, !x.started, left <= fade, left > 1.5 { handOver(x) }
    }

    private func prepareTail() {
        guard let song = current else { return }
        let x = Tail(song), item = AVPlayerItem(url: song.url), at = length - fade
        item.allowedAudioSpatializationFormats = .multichannel
        tailMade?(item)
        x.player.automaticallyWaitsToMinimizeStalling = false; x.player.actionAtItemEnd = .pause; x.player.volume = 0
        x.player.replaceCurrentItem(with: item)
        tail = x; setPace()
        Task {
            for _ in 0..<100 where item.status == .unknown { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard tail === x, item.status == .readyToPlay, x.player.status == .readyToPlay else { return }
            _ = await x.player.seek(to: CMTime(seconds: at, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
            guard tail === x, x.player.rate == 0, item.status == .readyToPlay else { return }
            _ = await x.player.preroll(atRate: 1)
            x.ready = true
        }
    }

    private func handOver(_ x: Tail) {
        guard let item = av.currentItem, let base = item.timebase else { return }
        x.started = true
        let go = CMTimeAdd(item.currentTime(), CMTime(seconds: 0.15, preferredTimescale: 48000))
        x.player.setRate(1, time: go, atHostTime: CMSyncConvertTime(go, from: base, to: CMClockGetHostTimeClock()))
        Task {
            try? await Task.sleep(nanoseconds: 230_000_000)
            let now = av.currentTime().seconds, there = x.player.currentTime().seconds
            guard tail === x, current == x.song, playing, x.player.rate > 0, abs(now - there) < 0.12 else { if tail === x { dropTail() }; return }
            blendOffset = there - now
            // Both play the same thing now, so nobody hears the swap
            for i in 1...6 { let k = Double(i) / 6; av.volume = Float(loudness * (1 - k)); x.player.volume = Float(loudness * k); try? await Task.sleep(nanoseconds: 10_000_000) }
            guard tail === x, current == x.song else { return }
            x.from = av.currentTime().seconds; x.length = max(1, length - x.from - 0.1)
            incoming = x.length; blending = true
            step(1, byHand: false)
            blending = false
            let c = Timer(timeInterval: 1 / 30, repeats: true) { [weak self, weak x] _ in MainActor.assumeIsolated { if let self, let x { self.fadeTail(x) } } }
            RunLoop.main.add(c, forMode: .common); x.clock = c
        }
    }
    private(set) var blendOffset = 0.0                      // how well the two were in step, for the self test
    var tailVolume: Float { tail?.started == true ? tail!.player.volume : 0 }

    private func fadeTail(_ x: Tail) {
        guard tail === x else { x.clock?.invalidate(); return }
        let k = (x.player.currentTime().seconds - x.from) / x.length
        if k >= 1 || !k.isFinite { dropTail() } else { x.player.volume = Float(loudness * cos(max(0, k) * .pi / 2)) }
    }

    private func dropTail() {
        guard let x = tail else { return }
        tail = nil; x.clock?.invalidate(); setPace()
        Task { let v = x.player.volume; for i in 1...5 where v > 0 { x.player.volume = v * Float(5 - i) / 5; try? await Task.sleep(nanoseconds: 12_000_000) }; x.player.pause(); x.player.replaceCurrentItem(with: nil) }
    }

    // Pausing stops both. Changing songs looks like a very short pause, so wait a moment first.
    private func tailFollows() {
        guard let x = tail, x.started, x.length > 0 else { return }
        if playing { if x.player.rate == 0 { x.player.play() } } else {
            Task { try? await Task.sleep(nanoseconds: 150_000_000); if !playing, tail === x { x.player.pause() } }
        }
    }

    func seek(_ seconds: Double) {
        position = seconds
        // A song that is still being opened can't jump yet
        if let i = av.currentItem, i.status == .unknown { resumeAt = seconds; return }
        if tail?.started == true { dropTail() }
        feed?.seek(seconds)
        av.seek(to: CMTime(seconds: seconds, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero) { _ in Task { @MainActor in self.tellMac() } }
    }

    // MARK: How often the second is looked at
    // Ten times a second on screen, thirty times while two songs blend. In the background nobody sees it, and every look
    // wakes the iPhone up, so once a second is enough there.
    private var ticking: Any?, beat = 0
    private(set) var pace = 0
    private func setPace() {
        let want = incoming > 0 || fading < 1 || tail != nil ? 30 : away ? 1 : 10
        guard want != pace else { return }
        pace = want; beat = 0
        if let t = ticking { av.removeTimeObserver(t) }
        ticking = av.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: CMTimeScale(want)), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.fade > 0 || self.fading < 1 { self.crossfade(t.seconds) }
                self.beat += 1
                if self.pace < 30 || self.beat % (self.away ? 30 : 3) == 0 { self.tick(t.seconds) }
                // Not from in here: this very observer may be taken away
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.setPace() } }
            }
        }
    }

    // The app went to the background or came back. Back there only the music counts: nothing is drawn, no 3D room is unpacked.
    var away = false {
        didSet {
            guard away != oldValue else { return }
            let t = av.currentTime().seconds
            if t.isFinite, current != nil { tick(t, all: true) }
            setPace(); openRoom()
        }
    }
    var almostOver: (() -> Void)?                           // the next song is about to begin

    // The file of the next song is opened a little early, so there's hardly a gap between two songs
    private var early: (song: Song, asset: AVURLAsset)?
    private func prepareNext(_ t: Double) {
        guard playing, length > 1, length - t < 15, repeats != .one, !queue.isEmpty, place + 1 < queue.count || repeats == .all else { return }
        let s = queue[place + 1 < queue.count ? place + 1 : 0].song
        guard early?.song != s else { return }
        let a = AVURLAsset(url: s.url); early = (s, a)
        Task { _ = try? await a.load(.tracks, .duration, .isPlayable) }
    }

    private func tick(_ t: Double, all: Bool = false) {
        guard resumeAt == nil else { return }
        // Only time that really played counts, not jumps
        let passed = t - lastTick
        lastTick = t
        if playing, passed > 0, passed < (away || all ? 4 : 0.7), let c = current { heard?(c, passed) }
        prepareNext(t)
        if away { if playing, length > 1, length - t < 5 { almostOver?() } }
        if t.isFinite, abs(Int(t) - keptSecond) >= (away ? 10 : 1) { keptSecond = Int(t); keepPosition() }
        if away && !all { return }                          // everything below is for the screen
        if !dragging { position = t }
        guard let lines = lyrics, lines[0].time != nil else { return }
        let i = lines.lastIndex { $0.time! <= t } ?? -1
        if i != lyricIndex { lyricIndex = i }
    }

    // MARK: Picking up where you left off (iPhone)

    #if os(iOS)
    private struct Session: Codable { var songs: [String], kinds: [Int], place: Int, source: [String] }
    private static let session: URL = {
        let f = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f.appendingPathComponent("queue.json")
    }()

    // The queue is written shortly after it changes; the second, once every second.
    private func keepSoon() {
        keeping?.cancel()
        keeping = Task { [weak self] in try? await Task.sleep(nanoseconds: 300_000_000); if !Task.isCancelled { self?.keepQueue() } }
    }
    private func keepQueue() {
        guard current != nil, !queue.isEmpty else { return }
        let s = Session(songs: queue.map { Playlist.short($0.song.id) }, kinds: queue.map(\.kind.rawValue), place: place, source: source.map { Playlist.short($0.id) })
        try? JSONEncoder().encode(s).write(to: Player.session, options: .atomic)
    }
    private func keepPosition() {
        guard let c = current, resumeAt == nil else { return }
        let t = av.currentTime().seconds
        if t.isFinite { UserDefaults.standard.set(["song": Playlist.short(c.id), "at": t] as [String: Any], forKey: "position") }
    }
    func keepNow() { keeping?.cancel(); keepQueue(); keepPosition() }

    // Puts back the queue and the song, paused at the second it was left. `sure` means the whole library has been read.
    func restore(sure: Bool) {
        guard current == nil, let data = try? Data(contentsOf: Player.session), let s = try? JSONDecoder().decode(Session.self, from: data), s.songs.indices.contains(s.place), s.kinds.count == s.songs.count else { return }
        func song(_ path: String) -> Song? { library[Playlist.music.path + "/" + path] }
        let left = UserDefaults.standard.dictionary(forKey: "position"), last = left?["song"] as? String
        // The app may have been closed right after a song change, before the queue was written
        let at = last == nil || s.songs[s.place] == last ? s.place : s.songs[s.place...].firstIndex(of: last!) ?? s.place
        guard sure || s.songs.allSatisfy({ song($0) != nil }) else { return }
        // Songs that were deleted in the meantime are left out
        guard let now = s.songs.indices[at...].first(where: { song(s.songs[$0]) != nil }), let c = song(s.songs[now]) else { return }
        let items = s.songs.indices.compactMap { i in song(s.songs[i]).map { QueueItem(song: $0, kind: QueueItem.Kind(rawValue: s.kinds[i]) ?? .list) } }
        source = s.source.compactMap(song)
        current = c
        queue = items; place = s.songs[..<now].filter { song($0) != nil }.count
        movedOnItsOwn = false
        var second = s.songs[now] == last ? left?["at"] as? Double ?? 0 : 0
        if c.duration > 0, second > c.duration - 1 { second = 0 }
        load(c, at: second, play: false)
    }
    #else
    private func keepSoon() {}
    private func keepPosition() {}
    #endif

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
            roomChanged?()
            openRoom()
        }
    }
    #endif
    private func openRoom() {
        feed?.stop(); feed = nil
        if roomShown, !away, let c = current, c.atmos == true { feed = SceneFeed(c); paceFeed(); feed?.seek(av.currentTime().seconds) }
    }

    private func paceFeed() { feed?.clock = { [weak av] in av?.currentTime().seconds ?? 0 } }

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
        let outside = "Paused from outside the app: the headphones, the lock screen or Siri."
        on(c.pauseCommand) { $0.halt(outside) }
        on(c.togglePlayPauseCommand) { if $0.playing { $0.halt(outside) } else { $0.toggle() } }
        on(c.nextTrackCommand) { $0.step(1) }
        on(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in self?.seek(t) }
            return .success
        }
    }

    func tellMac() {
        guard let s = current else { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: s.title, MPMediaItemPropertyArtist: s.artist, MPMediaItemPropertyAlbumTitle: s.album, MPMediaItemPropertyPlaybackDuration: length,
                                   MPNowPlayingInfoPropertyElapsedPlaybackTime: av.currentTime().seconds, MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
        if let cover { info[MPMediaItemPropertyArtwork] = systemArtwork(cover) }
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        if !s.genre.isEmpty { info[MPMediaItemPropertyGenre] = s.genre }
        if let more = extraInfo?(s) { info.merge(more) { a, _ in a } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }
}

// Outside the class on purpose: the system asks for the picture on a thread of its own.
private func systemArtwork(_ picture: PlatformImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: picture.size) { _ in picture } }

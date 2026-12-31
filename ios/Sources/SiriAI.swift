#if canImport(MediaIntents)
import AppIntents
import MediaIntents
import MediaPlayer
import SwiftUI

// Siri on iOS 27. Apple has a category for music apps there: Siri hands over what was asked for, without the name of the
// app in the sentence, and this looks it up in the music on this iPhone.

@available(iOS 27.0, *)
@AppEntity(schema: .audio.artist)
struct ArtistEntity {
    static let defaultQuery = ArtistQuery()
    let id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "Artist") }
    init(_ n: String) { id = Found.artist(n).key; name = n }
    struct ArtistQuery: EntityStringQuery {
        @MainActor func entities(matching text: String) async throws -> [ArtistEntity] { await Player.shared.wake(); return await Finder.shared.find("artist " + text, .shared).compactMap { if case .artist(let n) = $0.found { return ArtistEntity(n) }; return nil } }
        @MainActor func suggestedEntities() async throws -> [ArtistEntity] { await Player.shared.wake(); return Artist.all(Player.shared.library).prefix(100).map { ArtistEntity($0.name) } }
        @MainActor func entities(for ids: [String]) async throws -> [ArtistEntity] { await Player.shared.wake(); return ids.compactMap { if case .artist(let n)? = Found.from($0, .shared) { return ArtistEntity(n) }; return nil } }
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.album)
struct AlbumEntity {
    static let defaultQuery = AlbumQuery()
    let id: String
    var title: String
    var artistName: String
    var artists: [ArtistEntity]
    var universalProductCode: String?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artistName)") }
    init(_ t: String, _ a: String) { id = Found.album(t, a).key; title = t; artistName = a; artists = [ArtistEntity(a)] }
    struct AlbumQuery: EntityStringQuery {
        @MainActor func entities(matching text: String) async throws -> [AlbumEntity] { await Player.shared.wake(); return await Finder.shared.find("album " + text, .shared).compactMap { if case .album(let t, let a) = $0.found { return AlbumEntity(t, a) }; return nil } }
        @MainActor func suggestedEntities() async throws -> [AlbumEntity] { [] }
        @MainActor func entities(for ids: [String]) async throws -> [AlbumEntity] { await Player.shared.wake(); return ids.compactMap { if case .album(let t, let a)? = Found.from($0, .shared) { return AlbumEntity(t, a) }; return nil } }
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.song)
struct SongEntity {
    static let defaultQuery = SongQuery()
    let id: String
    var title: String
    var artistName: String
    var composerName: String?
    var albumTitle: String?
    var artists: [ArtistEntity]
    var album: AlbumEntity?
    var composers: [ArtistEntity]
    var internationalStandardRecordingCode: String?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artistName)") }
    @MainActor init(_ s: Song) {
        id = Found.song(s).key; title = s.title; artistName = s.artist; albumTitle = s.album.isEmpty ? nil : s.album
        let who = Artist.first(s, Player.shared.library)
        artists = [ArtistEntity(who)]; album = s.album.isEmpty ? nil : AlbumEntity(s.album, who); composers = []
    }
    struct SongQuery: EntityStringQuery {
        @MainActor func entities(matching text: String) async throws -> [SongEntity] { await Player.shared.wake(); return await Finder.shared.find(text, .shared).compactMap { if case .song(let s) = $0.found { return SongEntity(s) }; return nil } }
        @MainActor func suggestedEntities() async throws -> [SongEntity] { await Player.shared.wake(); return Found.smart(.mostPlayed).songs(.shared).map(SongEntity.init) }
        @MainActor func entities(for ids: [String]) async throws -> [SongEntity] { await Player.shared.wake(); return ids.compactMap { if case .song(let s)? = Found.from($0, .shared) { return SongEntity(s) }; return nil } }
    }
}

@available(iOS 27.0, *)
@UnionValue
enum PlaylistOwner { case person(IntentPerson), name(String) }

@available(iOS 27.0, *)
@AppEntity(schema: .audio.playlist)
struct PlaylistEntity {
    static let defaultQuery = PlaylistQuery()
    let id: String
    var title: String
    var owner: PlaylistOwner?
    var createdByMe: Bool?
    var curatedForMe: Bool?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "Playlist") }
    init(_ f: Found) { id = f.key; title = f.name; if case .list = f { createdByMe = true; curatedForMe = false } else { createdByMe = false; curatedForMe = true } }
    struct PlaylistQuery: EntityStringQuery {
        @MainActor func entities(for ids: [String]) async throws -> [PlaylistEntity] { await Player.shared.wake(); return ids.compactMap { Found.from($0, .shared).map(PlaylistEntity.init) } }
        @MainActor func entities(matching text: String) async throws -> [PlaylistEntity] { await Player.shared.wake(); return await Finder.shared.find("playlist " + text, .shared).map { PlaylistEntity($0.found) } }
        @MainActor func suggestedEntities() async throws -> [PlaylistEntity] { Player.shared.playlists.map { PlaylistEntity(.list($0.name)) } }
    }
}

@available(iOS 27.0, *)
@UnionValue
enum AudioItem {
    case song(SongEntity)
    case album(AlbumEntity)
    case artist(ArtistEntity)
    case playlist(PlaylistEntity)

    @MainActor init(_ f: Found) {
        switch f {
        case .song(let s): self = .song(SongEntity(s))
        case .album(let t, let a): self = .album(AlbumEntity(t, a))
        case .artist(let n): self = .artist(ArtistEntity(n))
        case .list, .smart, .anything: self = .playlist(PlaylistEntity(f))
        }
    }
    @MainActor var found: Found? {
        switch self { case .song(let e): return .from(e.id, .shared); case .album(let e): return .from(e.id, .shared); case .artist(let e): return .from(e.id, .shared); case .playlist(let e): return .from(e.id, .shared) }
    }
}

// Siri asks here what the app has for a request
@available(iOS 27.0, *)
struct AudioItemQuery: IntentValueQuery {
    @MainActor func values(for search: AudioSearch) async throws -> [AudioItem] {
        let p = Player.shared; await p.wake()
        guard !p.library.isEmpty else { return [] }
        switch search.criteria {
        case .searchQuery(let text):
            let hits = await Finder.shared.find(text, p)
            Player.note(text, hits.first.map { "Found \($0.found.name)" } ?? "Found nothing")
            return hits.map { AudioItem($0.found) }
        case .unspecified: Player.note("play music", "Found a mix"); return [AudioItem(.anything)]
        default: return []
        }
    }
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.playbackAttributes)
enum PlaybackAttributes: String {
    case shuffle, `repeat`
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.shuffle: "Shuffle", .repeat: "Repeat"]
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.queueInsertionLocation)
enum QueueInsertionLocation: String {
    case next, tail
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.next: "Play Next", .tail: "Play Last"]
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.warmupAudioQueueResult)
struct WarmupAudioQueueResult {
    static let defaultQuery = WarmupQuery()
    let id: String
    var displayRepresentation: DisplayRepresentation { "Music" }
    struct WarmupQuery: EntityStringQuery {
        func entities(for ids: [String]) async throws -> [WarmupAudioQueueResult] { [] }
        func entities(matching text: String) async throws -> [WarmupAudioQueueResult] { [] }
        func suggestedEntities() async throws -> [WarmupAudioQueueResult] { [] }
    }
}

@available(iOS 27.0, *)
@AppIntent(schema: .audio.playAudio)
struct PlayAudioIntent: AudioPlaybackIntent {
    var audioEntity: AudioItem
    var playbackAttributes: Set<PlaybackAttributes>
    var warmupAudioQueueResult: WarmupAudioQueueResult?
    var queueLocation: QueueInsertionLocation?

    @MainActor func perform() async throws -> some IntentResult {
        let p = Player.shared; await p.wake()
        guard let f = audioEntity.found else { throw SiriTrouble.empty }
        guard p.play(f, shuffled: playbackAttributes.contains(.shuffle), queueLocation == .next ? .next : queueLocation == .tail ? .last : .now) else { throw SiriTrouble.notFound(f.name) }
        if playbackAttributes.contains(.repeat) { if case .song = f { p.repeats = .one } else { p.repeats = .all } }
        return .result()
    }
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.affinityState)
enum AffinityState: String {
    case like, dislike, unset
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.like: "Like", .dislike: "Dislike", .unset: "Unset"]
}

// "I like this song"
@available(iOS 27.0, *)
@AppIntent(schema: .audio.updateAudioAffinity)
struct UpdateAudioAffinityIntent {
    var affinityState: AffinityState
    var target: AudioItem
    @MainActor func perform() async throws -> some IntentResult {
        await Player.shared.wake()
        guard let songs = target.found?.songs(.shared), !songs.isEmpty else { throw SiriTrouble.nothingPlaying }
        for s in songs.reversed() { Marks.shared.like(s, affinityState == .like) }
        return .result()
    }
}

// "Add this song to my gym playlist"
@available(iOS 27.0, *)
@AppIntent(schema: .audio.addToPlaylist)
struct AddAudioToPlaylistIntent {
    var audioEntity: AudioItem
    var playlist: PlaylistEntity
    @MainActor func perform() async throws -> some IntentResult {
        let p = Player.shared; await p.wake()
        guard let songs = audioEntity.found?.songs(p), !songs.isEmpty else { throw SiriTrouble.nothingPlaying }
        switch Found.from(playlist.id, p) {
        case .list(let n)?: if let l = p.playlists.first(where: { $0.name == n }) { p.add(songs, to: l) }
        case .smart(.liked)?: for s in songs.reversed() { Marks.shared.like(s, true) }
        default: throw SiriTrouble.notFound(playlist.title)
        }
        return .result()
    }
}

@available(iOS 27.0, *)
@MainActor enum SiriAI {
    // So "this song" means the one that's playing
    static func nowPlaying(_ s: Song) -> [String: Any] { [MPNowPlayingInfoPropertyAppEntityIdentifiers: [EntityIdentifier(for: SongEntity(s))]] }

    // Tells Siri which app you play music with, so it can pick this one when you don't say a name. It stays on the iPhone.
    private static var last = Date.distantPast
    static func learn(_ s: Song) {
        guard Date().timeIntervalSince(last) > 20 else { return }
        last = Date()
        let i = PlayAudioIntent(); i.audioEntity = .song(SongEntity(s)); i.playbackAttributes = []
        Task { _ = try? await IntentDonationManager.shared.donate(intent: i) }
    }
}

#if DEBUG
@available(iOS 27.0, *)
@MainActor enum SiriAITest {
    static func run(_ p: Player, _ paper: Song, _ kick: Song, _ check: @MainActor (Bool, String) -> Void) async {
        do {
            let q = AudioItemQuery()
            func first(_ c: AudioSearch.Criteria) async throws -> Found? { try await q.values(for: AudioSearch(criteria: c)).first?.found }
            let a = try await first(.searchQuery("Paper Boats")), b = try await first(.searchQuery("my top song")), c = try await first(.searchQuery("the song that goes folded out of yesterday")), d = try await first(.unspecified)
            check(a == .song(paper) && b == .song(kick) && c == .song(paper) && d == .anything, "Siri AI finds \([a, b, c, d].map { $0?.name ?? "nothing" })")
            let i = PlayAudioIntent(); i.audioEntity = .song(SongEntity(paper)); i.playbackAttributes = []; _ = try await i.perform(); check(p.current == paper, "Siri AI plays a song")
            i.audioEntity = .artist(ArtistEntity("Test Pattern")); i.queueLocation = .next; let n = p.queue.count; _ = try await i.perform(); check(p.current == paper && p.queue.count > n && p.upNext.first?.kind == .next, "Siri AI adds to Up Next")
            let like = UpdateAudioAffinityIntent(); like.affinityState = .unset; like.target = .song(SongEntity(kick)); _ = try await like.perform(); check(!Marks.shared.liked(kick), "Siri AI likes and unlikes")
            let add = AddAudioToPlaylistIntent(); add.audioEntity = .song(SongEntity(paper)); add.playlist = PlaylistEntity(.list("Gym")); _ = try await add.perform(); check(Found.list("Gym").songs(p).contains(paper), "Siri AI adds to a playlist")
            check(SiriAI.nowPlaying(paper).count == 1, "Siri AI knows which song is this one"); SiriAI.learn(paper)
        } catch { check(false, "Siri AI: \(error)") }
    }
}
#endif
#endif

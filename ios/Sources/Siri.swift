import AppIntents
import SwiftUI

// Siri and the Shortcuts app. These work from iOS 16 on, and need the name of the app in the sentence.
// What iOS 27 can do on top of that is in SiriAI.swift.

extension Player {
    // The app may have been started by Siri just now, without a screen
    func wake() async {
        if library.isEmpty { await recall() }
        if library.isEmpty { await scan() }
    }

    // What Siri asked for last and what came of it, to look up under Settings > Simple Player
    static func note(_ asked: String, _ answer: String) { UserDefaults.standard.set("\"\(asked.prefix(60))\"", forKey: "siri asked"); UserDefaults.standard.set(String(answer.prefix(60)), forKey: "siri answer") }
}

enum SiriTrouble: Error, CustomLocalizedStringResourceConvertible {
    case empty, notFound(String), nothingPlaying
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .empty: return "There's no music in Simple Player yet."
        case .notFound(let what): return "I couldn't find \(what) in your music."
        case .nothingPlaying: return "Nothing is playing right now."
        }
    }
}

// Anything that can be played, as a choice in Shortcuts and as a word in "Play ... in Simple Player"
struct MusicPick: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music"
    static let defaultQuery = MusicPickQuery()
    // One per line: the tool that tells Siri about this can't read more
    let id: String
    let name: String
    let detail: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }

    init(_ f: Found) { id = f.key; name = f.name; detail = f.detail }
}

extension Found {
    // Stays the same after an update of the app
    var key: String {
        switch self {
        case .song(let s): return "song:" + Playlist.short(s.id)
        case .artist(let n): return "artist:" + n
        case .album(let t, let a): return "album:" + t + "\n" + a
        case .list(let n): return "list:" + n
        case .smart(let s): return "smart:" + s.title
        case .anything: return "anything:"
        }
    }
    @MainActor static func from(_ key: String, _ p: Player) -> Found? {
        guard let i = key.firstIndex(of: ":") else { return nil }
        let kind = key[..<i], rest = String(key[key.index(after: i)...])
        switch kind {
        case "song": return p.library[Playlist.music.path + "/" + rest].map(Found.song)
        case "artist": return .artist(rest)
        case "album": let two = rest.split(separator: "\n", omittingEmptySubsequences: false).map(String.init); return two.count == 2 ? .album(two[0], two[1]) : nil
        case "list": return p.playlists.contains { $0.name == rest } ? .list(rest) : nil
        case "smart": return Smart.shown.first { $0.title == rest }.map(Found.smart)
        case "anything": return .anything
        default: return nil
        }
    }
}

struct MusicPickQuery: EntityStringQuery {
    // Apple allows a thousand sentences in all, and each of these is used in three
    private static let most = 280

    @MainActor func entities(for ids: [String]) async throws -> [MusicPick] { await Player.shared.wake(); return ids.compactMap { Found.from($0, .shared).map(MusicPick.init) } }
    @MainActor func entities(matching text: String) async throws -> [MusicPick] { await Player.shared.wake(); return await Finder.shared.find(text, .shared).map { MusicPick($0.found) } }
    @MainActor func suggestedEntities() async throws -> [MusicPick] {
        let p = Player.shared; await p.wake()
        let lists = Smart.shown.map(Found.smart) + p.playlists.map { Found.list($0.name) }
        let artists = Artist.all(p.library).sorted { $0.songs.count > $1.songs.count }.prefix(90).map { Found.artist($0.name) }
        let plays = History.shared.plays, songs = p.everySong.sorted { (plays[Playlist.short($0.id)] ?? 0) > (plays[Playlist.short($1.id)] ?? 0) }.map(Found.song)
        var seen = Set<String>()
        return (lists + artists + songs).filter { seen.insert($0.name.lowercased()).inserted }.prefix(MusicPickQuery.most).map(MusicPick.init)
    }
}

struct PlayMusic: AudioStartingIntent {
    static let title: LocalizedStringResource = "Play Music"
    static let description = IntentDescription("Plays a song, artist, album or playlist.")
    @Parameter(title: "Music", requestValueDialog: "What would you like to hear?") var what: MusicPick
    @Parameter(title: "Shuffle", default: false) var shuffled: Bool
    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$what)") { \.$shuffled } }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let p = Player.shared; await p.wake()
        guard let f = Found.from(what.id, p), p.play(f, shuffled: shuffled) else { throw SiriTrouble.notFound(what.name) }
        Player.note(what.name, "Played \(f.name)")
        return .result(dialog: "Playing \(f.spoken).")
    }
}

struct PlayTopSong: AudioStartingIntent {
    static let title: LocalizedStringResource = "Play My Top Song"
    static let description = IntentDescription("Plays the song you listened to the most.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let p = Player.shared; await p.wake()
        guard let f = await Finder.shared.find("my top song", p).first?.found, p.play(f) else { throw SiriTrouble.empty }
        Player.note("my top song", "Played \(f.name)")
        return .result(dialog: "Playing \(f.spoken).")
    }
}

// "Shuffle my music"
struct ShuffleMusic: AudioStartingIntent {
    static let title: LocalizedStringResource = "Shuffle My Music"
    static let description = IntentDescription("Plays a mix of the songs you like and play the most.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let p = Player.shared; await p.wake()
        guard p.play(.anything, shuffled: true) else { throw SiriTrouble.empty }
        return .result(dialog: "Here's some music you like.")
    }
}

struct PlayByLyrics: AudioStartingIntent {
    static let title: LocalizedStringResource = "Play a Song by Its Lyrics"
    static let description = IntentDescription("Finds the song from a few words you remember. They don't have to be exact.")
    @Parameter(title: "Words", requestValueDialog: "How does it go?") var words: String
    static var parameterSummary: some ParameterSummary { Summary("Play the song that goes \(\.$words)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let p = Player.shared; await p.wake()
        guard let f = await Finder.shared.find("the song that goes " + words, p).first?.found, p.play(f) else { Player.note(words, "Found nothing"); throw SiriTrouble.notFound("a song with those words") }
        Player.note(words, "Played \(f.name)")
        return .result(dialog: "That's \(f.spoken).")
    }
}

struct LikeThisSong: AppIntent {
    static let title: LocalizedStringResource = "Like This Song"
    static let description = IntentDescription("Adds the song that's playing to Liked.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let s = Player.shared.current else { throw SiriTrouble.nothingPlaying }
        Marks.shared.like(s, true)
        return .result(dialog: "Liked \(s.title).")
    }
}

struct WhatIsPlaying: AppIntent {
    static let title: LocalizedStringResource = "What's Playing"
    static let description = IntentDescription("Says the name of the song and the artist.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let s = Player.shared.current else { throw SiriTrouble.nothingPlaying }
        return .result(dialog: "This is \(Found.song(s).spoken).")
    }
}

struct SiriSentences: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.orange
    @AppShortcutsBuilder static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayMusic(), phrases: ["Play \(\.$what) in \(.applicationName)", "Play \(\.$what) on \(.applicationName)", "Play \(\.$what) with \(.applicationName)", "Play something in \(.applicationName)"], shortTitle: "Play Music", systemImageName: "play.fill")
        AppShortcut(intent: PlayTopSong(), phrases: ["Play my top song in \(.applicationName)", "Play my top song on \(.applicationName)", "Play my favorite song in \(.applicationName)", "Play my favorite song on \(.applicationName)", "Play my most played song in \(.applicationName)"], shortTitle: "My Top Song", systemImageName: "crown.fill")
        AppShortcut(intent: ShuffleMusic(), phrases: ["Shuffle my music in \(.applicationName)", "Shuffle \(.applicationName)", "Play some music in \(.applicationName)", "Play music on \(.applicationName)", "Play \(.applicationName)"], shortTitle: "Shuffle", systemImageName: "shuffle")
        AppShortcut(intent: PlayByLyrics(), phrases: ["Find a song by its lyrics in \(.applicationName)", "Play a song by its lyrics in \(.applicationName)", "Find lyrics in \(.applicationName)", "Search lyrics in \(.applicationName)", "What's that song in \(.applicationName)"], shortTitle: "Find by Lyrics", systemImageName: "quote.bubble")
        AppShortcut(intent: LikeThisSong(), phrases: ["Like this song in \(.applicationName)", "I like this song in \(.applicationName)", "Love this song in \(.applicationName)"], shortTitle: "Like This Song", systemImageName: "heart.fill")
        AppShortcut(intent: WhatIsPlaying(), phrases: ["What's playing in \(.applicationName)", "What song is this in \(.applicationName)"], shortTitle: "What's Playing", systemImageName: "waveform")
    }
}

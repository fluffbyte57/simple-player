import SwiftUI

// One time a song was listened to.
struct Listen: Codable {
    var title, artist, album, genre: String
    var path: String                    // inside the app's folder
    var start: Date
    var seconds = 0.0                   // really played
    var length = 0.0
    var atmos = false, lossless = false
    var lat: Double?, lon: Double?      // where, if that's switched on; about 100 meters exact

    var counts: Bool { seconds >= 30 || seconds >= length / 2 }     // enough to call it a play
}

// Remembers what was listened to and for how long. It stays on this iPhone, in a file that can be copied as a backup.
@MainActor
final class History: ObservableObject {
    static let shared = History()
    @Published private(set) var listens: [Listen] = []
    private var now: Listen?, saved = 0.0
    private let file: URL, unfinished: URL
    private let coder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; e.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]; return e }()

    init(folder: URL = Playlist.music) {
        file = folder.appendingPathComponent("Listening history.jsonl")
        unfinished = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(folder == Playlist.music ? "listening.json" : "listening-test.json")
        try? FileManager.default.createDirectory(at: unfinished.deletingLastPathComponent(), withIntermediateDirectories: true)
        let reader = JSONDecoder()
        reader.dateDecodingStrategy = .secondsSince1970
        if let text = try? String(contentsOf: file, encoding: .utf8) { listens = text.split(separator: "\n").compactMap { try? reader.decode(Listen.self, from: Data($0.utf8)) } }
        // The app was closed in the middle of a song: keep what was heard of it
        if let d = try? Data(contentsOf: unfinished), let l = try? reader.decode(Listen.self, from: d) { add(l); try? FileManager.default.removeItem(at: unfinished) }
    }

    func hear(_ s: Song, _ seconds: Double) {
        let path = s.id.replacingOccurrences(of: Playlist.music.path + "/", with: "")
        if now?.path != path {
            finish()
            now = Listen(title: s.title, artist: s.artist, album: s.album, genre: s.genre, path: path, start: Date(), length: s.duration, atmos: s.atmos == true, lossless: s.lossless)
            saved = 0
        }
        let before = now!.seconds
        now!.seconds += seconds
        // Not right away: skipping through songs shouldn't ask for the location every time
        if before < 12, now!.seconds >= 12, let began = now?.start { Places.shared.here { [weak self] lat, lon in if self?.now?.start == began { self?.now?.lat = lat; self?.now?.lon = lon } } }
        if now!.seconds - saved > 15 { saved = now!.seconds; try? coder.encode(now!).write(to: unfinished, options: .atomic) }
    }

    func finish() {
        guard let l = now else { return }
        now = nil
        try? FileManager.default.removeItem(at: unfinished)
        add(l)
    }

    private func add(_ l: Listen) {
        guard l.seconds >= 5, let d = try? coder.encode(l) else { return }        // skipping through songs isn't listening
        listens.append(l)
        let line = d + Data("\n".utf8)
        if let h = try? FileHandle(forWritingTo: file) { _ = try? h.seekToEnd(); try? h.write(contentsOf: line); try? h.close() } else { try? line.write(to: file) }
    }

    // What was listened to stays, only the places go
    func forgetPlaces() {
        now?.lat = nil; now?.lon = nil
        for i in listens.indices where listens[i].lat != nil { listens[i].lat = nil; listens[i].lon = nil }
        let reader = JSONDecoder(); reader.dateDecodingStrategy = .secondsSince1970
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            let lines = text.split(separator: "\n").map { line -> String in
                guard var l = try? reader.decode(Listen.self, from: Data(line.utf8)), l.lat != nil || l.lon != nil else { return String(line) }
                l.lat = nil; l.lon = nil
                return (try? coder.encode(l)).flatMap { String(data: $0, encoding: .utf8) } ?? String(line)
            }
            try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.removeItem(at: unfinished)
        Places.shared.forgetNames()
    }

    // Including the song that's playing right now
    var all: [Listen] { now.map { listens + [$0] } ?? listens }
}

struct Top: Identifiable {
    var id: String { name + "|" + detail }
    let name, detail: String
    var plays = 0, seconds = 0.0
    var path = ""                       // a song to show and play for it
}

// Everything worth knowing about a stretch of listening.
struct Stats {
    var seconds = 0.0, plays = 0
    var songs: [Top] = [], artists: [Top] = [], albums: [Top] = [], genres: [Top] = []
    var months = [Double](repeating: 0, count: 12), hours = [Double](repeating: 0, count: 24), days: [Date: Double] = [:]
    var streak = 0, atmos = 0.0, lossless = 0.0
    var topAtmos: Top?
    var loyal: (name: String, days: Int)?           // the artist listened to on the most different days
    var firstDay: Date?

    init(_ listens: [Listen], _ range: DateInterval, _ cal: Calendar = .current) {
        let mine = listens.filter { range.contains($0.start) }
        var song: [String: Top] = [:], artist: [String: Top] = [:], album: [String: Top] = [:], genre: [String: Top] = [:], best: [String: [String: Double]] = [:]
        var artistDays: [String: Set<Date>] = [:], atmosSongs = Set<String>()
        let known = Set(mine.map(\.artist))
        func add(_ d: inout [String: Top], _ kind: String, _ key: String, _ name: String, _ detail: String, _ l: Listen) {
            var t = d[key] ?? Top(name: name, detail: detail)
            t.seconds += l.seconds; if l.counts { t.plays += 1 }
            d[key] = t
            best[kind + key, default: [:]][l.path, default: 0] += l.seconds
        }
        for l in mine {
            seconds += l.seconds; if l.counts { plays += 1 }
            let day = cal.startOfDay(for: l.start), k = l.title + "|" + l.artist
            months[cal.component(.month, from: l.start) - 1] += l.seconds; hours[cal.component(.hour, from: l.start)] += l.seconds; days[day, default: 0] += l.seconds
            if l.atmos { atmos += l.seconds; atmosSongs.insert(k) } else if l.lossless { lossless += l.seconds }
            add(&song, "s", k, l.title, l.artist, l)
            for a in Stats.split(l.artist, known) { add(&artist, "a", a, a, "", l); artistDays[a, default: []].insert(day) }
            if !l.album.isEmpty { add(&album, "l", l.album + "|" + (Stats.split(l.artist, known).first ?? ""), l.album, Stats.split(l.artist, known).first ?? l.artist, l) }
            if !l.genre.isEmpty { add(&genre, "g", l.genre, l.genre, "", l) }
        }
        func rank(_ d: [String: Top], _ kind: String, byPlays: Bool) -> [Top] {
            d.map { k, t in var t = t; t.path = best[kind + k]?.max { $0.value < $1.value }?.key ?? ""; return t }
                .sorted { byPlays && $0.plays != $1.plays ? $0.plays > $1.plays : $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name }
        }
        songs = rank(song, "s", byPlays: true); artists = rank(artist, "a", byPlays: false); albums = rank(album, "l", byPlays: false); genres = rank(genre, "g", byPlays: false)
        topAtmos = songs.first { atmosSongs.contains($0.name + "|" + $0.detail) }
        loyal = artistDays.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }.map { ($0.key, $0.value.count) }
        firstDay = days.keys.min()
        var run = 0, last: Date?
        for d in days.keys.sorted() {
            run = last.flatMap { cal.date(byAdding: .day, value: 1, to: $0) } == d ? run + 1 : 1
            streak = max(streak, run); last = d
        }
    }

    // "David Guetta & OneRepublic" counts for OneRepublic too, if they also appear on their own. "Simon & Garfunkel" stays whole.
    static func split(_ artist: String, _ known: Set<String>) -> [String] {
        var parts = [artist]
        for mark in [", ", " & ", " feat. ", " x ", " and "] { parts = parts.flatMap { $0.components(separatedBy: mark) } }
        guard parts.count > 1, parts.contains(where: known.contains) else { return [artist] }
        return parts.filter { !$0.isEmpty }
    }

    var busiest: (day: Date, seconds: Double)? { days.max { $0.value < $1.value }.map { ($0.key, $0.value) } }

    static func range(_ unit: Calendar.Component, _ date: Date = Date(), _ cal: Calendar = .current) -> DateInterval { cal.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 1) }
    static func time(_ s: Double) -> String {
        let m = Int((s / 60).rounded(.down))
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}

// A made-up year of listening, to see what a Replay looks like. Never saved.
enum Sample {
    static func year(_ songs: [Song], _ year: Int, _ cal: Calendar = .current) -> [Listen] {
        guard !songs.isEmpty, let first = cal.date(from: DateComponents(year: year, month: 1, day: 1)) else { return [] }
        var seed: UInt64 = 20260107
        func dice() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
        let order = songs.sorted { Covers.key($0) < Covers.key($1) }, weights = order.indices.map { 1 / pow(Double($0) + 1.4, 0.85) }, total = weights.reduce(0, +)
        var out: [Listen] = []
        // Home, work and the gym in one city, the park at weekends, and two trips
        let home = (40.728, -73.994), spots = [home, home, home, (40.755, -73.986), (40.755, -73.986), (40.741, -74.003), (40.782, -73.966), (40.678, -73.944)]
        for day in 0..<365 {
            let busy = 0.55 + 0.45 * sin(Double(day) / 58 + 1), resting = dice() < 0.09 && !(150...196).contains(day)
            if resting { continue }
            for _ in 0..<Int(3 + dice() * 16 * busy) {
                var pick = dice() * total, i = 0
                while i < order.count - 1, pick > weights[i] { pick -= weights[i]; i += 1 }
                let s = order[i], hour = [7, 8, 12, 15, 16, 17, 18, 19, 20, 21, 21, 22, 22, 23][Int(dice() * 13.99)], length = max(150, s.duration)
                let start = cal.date(byAdding: .minute, value: day * 1440 + hour * 60 + Int(dice() * 59), to: first)!
                out.append(Listen(title: s.title, artist: s.artist, album: s.album, genre: s.genre, path: s.id.replacingOccurrences(of: Playlist.music.path + "/", with: ""), start: start,
                                  seconds: dice() < 0.12 ? 12 + dice() * 15 : length * (0.7 + 0.3 * dice()), length: length, atmos: s.atmos == true, lossless: s.lossless))
                let trip = (96...103).contains(day) ? (25.782, -80.134) : (212...222).contains(day) ? (41.882, -87.632) : nil, p = trip ?? spots[(i * 7 + hour) % spots.count]
                out[out.count - 1].lat = Places.round(p.0); out[out.count - 1].lon = Places.round(p.1)
            }
        }
        return out
    }
}

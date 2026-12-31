import AVFoundation
import SwiftUI

// Finds music from what somebody says: a title, an artist, "my top song", or a few half-remembered words of the lyrics.
enum Found: Hashable {
    case song(Song), artist(String), album(String, String), list(String), smart(Smart), anything

    @MainActor func songs(_ p: Player) -> [Song] {
        switch self {
        case .song(let s): return [s]
        case .artist(let n): let a = Artist.named(n, p.library); return a.albums.flatMap(\.songs) + a.songs.filter { $0.album.isEmpty }.sorted { $0.title < $1.title }
        case .album(let t, let a): return Smart.album(t, a).songs(p, plays: [:])
        case .list(let n): return p.playlists.first { $0.name == n }?.songs.compactMap { p.library[$0] } ?? []
        case .smart(let s): return s.songs(p, plays: s == .mostPlayed ? History.shared.plays : [:])
        case .anything:
            for s in [Smart.liked, .mostPlayed] { let mine = Found.smart(s).songs(p); if mine.count >= 5 { return mine } }
            return p.everySong
        }
    }
    var name: String {
        switch self { case .song(let s): return s.title; case .artist(let n): return n; case .album(let t, _): return t; case .list(let n): return n; case .smart(let s): return s.title; case .anything: return "Music" }
    }
    var detail: String {
        switch self { case .song(let s): return s.artist; case .artist: return "Artist"; case .album(_, let a): return a.isEmpty ? "Album" : "Album by \(a)"; case .list, .smart: return "Playlist"; case .anything: return "A mix of what you like" }
    }
    var spoken: String { if case .song(let s) = self, !s.artist.isEmpty { return "\(s.title) by \(s.artist)" }; return self == .anything ? "some music you like" : name }
}

// Comparing words the way people remember them. No screen and no library in here, so it can run in the background.
enum Words {
    private static let small = Set("the a an and or to of in on i im you your me my we it its is are be that this so oh la na yeah ooh hey no do dont for with but was were he she they".split(separator: " ").map(String.init))
    static func split(_ t: String) -> [String] {
        t.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")).filter { !"’'`".contains($0) }.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    static func weight(_ w: String) -> Double { small.contains(w) ? 0.45 : 1 }

    // 1 for the same word, less for "singing" and "singin" or one wrong letter
    static func alike(_ a: [UInt8], _ b: [UInt8]) -> Double {
        if a == b { return 1 }
        let n = min(a.count, b.count)
        guard n >= 4 else { return 0 }
        var i = 0
        while i < n, a[i] == b[i] { i += 1 }
        if i == n { return 0.8 }
        guard abs(a.count - b.count) <= 1 else { return 0 }
        let x = a[i...], y = b[i...]
        return x.dropFirst().elementsEqual(y.dropFirst()) || x.dropFirst().elementsEqual(y) || x.elementsEqual(y.dropFirst()) ? 0.7 : 0
    }

    // How much of what was said is in a name, and how much of the name was said
    static func match(_ said: [String], _ name: [String]) -> Double {
        guard !said.isEmpty, !name.isEmpty else { return 0 }
        if said == name || said.joined() == name.joined() { return 1 }
        let a = said.map { Array($0.utf8) }, b = name.map { Array($0.utf8) }
        func part(_ x: [[UInt8]], _ words: [String], _ y: [[UInt8]]) -> Double {
            var got = 0.0, all = 0.0
            for (i, w) in x.enumerated() { let k = weight(words[i]); all += k; got += k * (y.map { alike(w, $0) }.max() ?? 0) }
            return got / all
        }
        return min(0.98, 0.65 * part(a, said, b) + 0.35 * part(b, name, a))
    }

    // The place in the lyrics that sounds most like what was said. Words may be missing, extra or wrong.
    static func sung(_ said: [String], _ text: [[UInt8]]) -> Double {
        let q = said.map { Array($0.utf8) }, w = said.map(weight), full = w.reduce(0, +)
        guard full > 0 else { return 0 }
        var before = [Double](repeating: 0, count: q.count + 1), now = before, best = 0.0
        for y in text {
            now[0] = 0
            for j in 1...q.count {
                let a = alike(q[j - 1], y), straight = before[j - 1] + (a > 0 ? w[j - 1] * a : -0.5 * w[j - 1])
                now[j] = max(0, straight, before[j] - 0.25, now[j - 1] - 0.35 * w[j - 1])
                if now[j] > best { best = now[j] }
            }
            swap(&before, &now)
        }
        return best / full
    }
}

@MainActor
final class Finder {
    static let shared = Finder()
    nonisolated static let enough = 0.6
    struct Hit: Equatable { let found: Found; let score: Double }

    // Every song's lyrics as plain words, read once
    private var lyrics: [String: [[UInt8]]] = [:], read: [String: Date] = [:]
    private func readLyrics(_ songs: [Song]) async -> [String: [[UInt8]]] {
        let old = read
        let new = await Task.detached(priority: .userInitiated) { () -> [(String, Date, [[UInt8]])] in
            songs.compactMap { s in
                let file = s.url.deletingPathExtension().appendingPathExtension("lrc")
                guard let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date, old[s.id] != date else { return nil }
                return (s.id, date, (Lyrics.forSong(s.url) ?? []).flatMap { Words.split($0.text) }.map { Array($0.utf8) })
            }
        }.value
        for (id, date, words) in new { lyrics[id] = words; read[id] = date }
        return lyrics.filter { l in songs.contains { $0.id == l.key } }
    }

    // Songs with these words in them, best first
    func sung(_ words: [String], _ p: Player, plays: [String: Int]) async -> [Hit] {
        guard words.count >= 2 else { return [] }
        let songs = Array(p.library.values), text = await readLyrics(songs)
        let scores = await Task.detached(priority: .userInitiated) { () -> [(Song, Double)] in
            songs.compactMap { s in text[s.id].map { (s, Words.sung(words, $0)) } }.filter { $0.1 >= Finder.enough }
        }.value
        return scores.sorted { a, b in a.1 != b.1 ? a.1 > b.1 : (plays[Playlist.short(a.0.id)] ?? 0, b.0.id) > (plays[Playlist.short(b.0.id)] ?? 0, a.0.id) }.map { Hit(found: .song($0.0), score: $0.1) }
    }

    // What somebody most likely means, best first
    func find(_ said: String, _ p: Player) async -> [Hit] {
        var t = " " + Words.split(said).joined(separator: " ") + " "
        func cut(_ pattern: String) { t = " " + t.replacingOccurrences(of: pattern, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) + " " }
        func has(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
        cut(#"^ (hey siri )?(can you |could you |please |i want to (hear|listen to) )*(play|put on|start|shuffle|listen to|find)( me)? "#)
        cut(#" (please|(in|on|with|using|from) (the |my )?simple( music)? player( app)?|on my (iphone|phone))( please)? $"#)
        let q = t.split(separator: " ").map(String.init), plays = History.shared.plays
        if q.isEmpty || has(#"^ (some |any |my )?(music|songs?|tunes?|something|anything|whatever|stuff)( good| nice)? $"#) || has(#"^ (something|anything|whatever|stuff) i like $"#) { return [Hit(found: .anything, score: 1)] }

        // Lists that make themselves
        if has(#"^ (my |the )?(dolby )?atmos( songs| music| playlist)? $"#) || has(#"^ (my |some )?(songs|music) in (dolby )?atmos $"#) { return [Hit(found: .smart(.atmos), score: 1)] }
        if has(#"^ (my |the )?(liked|loved)( songs?| music| playlist| tracks)? $"#) || has(#"^ (the |my )?(songs|music) (that )?(i|ive) (like|love|liked|loved) $"#) || has(#"^ (my )?likes $"#) { return [Hit(found: .smart(.liked), score: 1)] }
        let when = #"( (of |from |for )?(this |the )?(today|week|month|year|all time))?"#
        if has(#"^ (my |the )?(number (one|1)|top|most (played|listened to|listened)|favou?rite|best) (song|track|tune)"# + when + " $") || has(#"^ the (song|track) i (play|played|listen to|listened to|hear) (the )?most"# + when + " $") {
            let unit: Calendar.Component? = has(" today ") ? .day : has(" week ") ? .weekOfYear : has(" month ") ? .month : has(" year ") ? .year : nil
            if let s = top(p, unit) { return [Hit(found: .song(s), score: 1)] }
            return [Hit(found: .anything, score: 0.9)]
        }
        if has(#"^ (my |the )?(top|most (played|listened to|listened)|favou?rites?|best)( (songs|tracks|tunes|music|hits|playlist))? $"#) {
            let liked = Found.smart(.liked)
            return [Hit(found: has(" favou?rites? ") && !liked.songs(p).isEmpty ? liked : .smart(.mostPlayed), score: 1)]
        }

        // "the song that goes ...": only the lyrics count
        var hits: [Hit] = []
        let sings = #"^ (the |that |a |this )?(song|one|track|tune) (that |which |where |with |when )?((it|he|she|they|the singer|the lyrics|the words|lyrics|words) )?(is |just |kind of |sort of )?(goes|went|going|go|says|say|said|sings|sing|sang|has|lyrics|words)( like| something| kind of| sort of| with| the| that| words| lyrics| line| are| is)* "#
        if let r = t.range(of: sings, options: .regularExpression) ?? t.range(of: #"^ (the |with the )?(lyrics|words) "#, options: .regularExpression) {
            let line = t[r.upperBound...].split(separator: " ").map(String.init)
            hits = await sung(line, p, plays: plays)
            if hits.isEmpty { hits = names(line, p, plays) }
            if !hits.isEmpty { return neat(hits) }
        }
        hits = names(q, p, plays)
        // Siri may leave out "the song that goes" and pass on just the words
        if q.count >= 3 && (hits.map(\.score).max() ?? 0) < 0.93 { hits += await sung(q, p, plays: plays).map { Hit(found: $0.found, score: $0.score * 0.93) } }
        return neat(hits)
    }

    private func top(_ p: Player, _ unit: Calendar.Component?) -> Song? {
        let stats = Stats(History.shared.all, unit.map { Stats.range($0) } ?? DateInterval(start: .distantPast, end: .distantFuture))
        return stats.songs.lazy.filter { $0.plays > 0 }.compactMap { p.library[Playlist.music.path + "/" + $0.path] }.first
    }

    private func names(_ said: [String], _ p: Player, _ plays: [String: Int]) -> [Hit] {
        var q = said, only = ""
        // "the album X" or "X playlist"
        for kind in ["album", "playlist", "artist", "song"] where q.count > 1 {
            if q.last == kind { only = kind; q.removeLast(); break }
            let head = q.first == "the" || q.first == "my" ? 1 : 0
            if q.count > head + 1, q[head] == kind { only = kind; q.removeFirst(head + 1); break }
        }
        if only == "playlist", q.count > 1, q.first == "my" { q.removeFirst() }
        // "X by Y", and "something by Y"
        var ways: [(what: [String], who: [String])] = [(q, [])]
        for i in q.indices where q[i] == "by" && i + 1 < q.count { ways.append((Array(q[..<i]), Array(q[(i + 1)...]))) }
        let vague = Set("songs song music something anything some stuff everything all tracks the a".split(separator: " ").map(String.init))
        var hits: [Hit] = []
        let known = Set(p.library.values.map(\.artist)), artists = Artist.all(p.library)
        func plain(_ title: String) -> [String] { Words.split(title.replacingOccurrences(of: #"\s*[(\[].*?[)\]]"#, with: "", options: .regularExpression)) }
        func name(_ said: [String], _ title: String) -> Double { let short = plain(title); return max(Words.match(said, Words.split(title)), short.isEmpty ? 0 : Words.match(said, short) - 0.005) }
        for (what, who) in ways {
            if what.allSatisfy(vague.contains) && !who.isEmpty { for a in artists { hits.append(Hit(found: .artist(a.name), score: name(who, a.name))) }; continue }
            func mixed(_ title: String, _ artist: String) -> Double {
                let alone = name(what, title)
                if !who.isEmpty { let a = max(name(who, artist), Stats.split(artist, known).map { name(who, $0) }.max() ?? 0); return alone > 0.55 && a > 0.55 ? min(1, (alone + a) / 2 + 0.03) : 0 }
                // "Golden Huntrix": the title and the artist in one go
                let both = Words.match(what, plain(title) + Words.split(artist)) - 0.08
                return max(alone, Words.match(plain(title), what) > 0.6 ? both : 0)
            }
            if only.isEmpty || only == "song" { for s in p.library.values { hits.append(Hit(found: .song(s), score: mixed(s.title, s.artist))) } }
            if only.isEmpty || only == "album" { var seen = Set<String>(); for s in p.library.values where !s.album.isEmpty { let a = Stats.split(s.artist, known).first ?? s.artist; if seen.insert(s.album + "|" + a).inserted { hits.append(Hit(found: .album(s.album, a), score: mixed(s.album, s.artist) - (only.isEmpty ? 0.03 : 0))) } } }
            if who.isEmpty, only.isEmpty || only == "artist" { for a in artists { hits.append(Hit(found: .artist(a.name), score: name(what, a.name) + (only.isEmpty ? 0.002 : 0))) } }
            if who.isEmpty, only.isEmpty || only == "playlist" {
                for l in p.playlists { hits.append(Hit(found: .list(l.name), score: name(what, l.name) + 0.004)) }
                for s in Smart.shown { hits.append(Hit(found: .smart(s), score: name(what, s.title) + 0.003)) }
            }
        }
        func rank(_ h: Hit) -> Int { if case .song(let s) = h.found { return (plays[Playlist.short(s.id)] ?? 0) * 4 + (s.lossless ? 1 : 0) + (s.atmos == true ? 2 : 0) }; return 0 }
        return hits.filter { $0.score >= Finder.enough }.sorted { $0.score != $1.score ? $0.score > $1.score : rank($0) != rank($1) ? rank($0) > rank($1) : $0.found.name < $1.found.name }
    }

    // One of each, only the ones that are close, and just one if it's clear
    private func neat(_ hits: [Hit]) -> [Hit] {
        var seen = Set<String>()
        let all = hits.sorted { $0.score > $1.score }.filter { seen.insert($0.found.name.lowercased() + "|" + $0.found.detail.lowercased()).inserted }
        guard let best = all.first else { return [] }
        return best.score >= 0.97 ? [best] : Array(all.prefix { $0.score > best.score - 0.08 }.prefix(5))
    }
}

extension Player {
    // The order of the Songs tab
    var everySong: [Song] {
        library.values.sorted {
            for (a, b) in [($0.artist, $1.artist), ($0.album, $1.album)] { let c = a.localizedStandardCompare(b); if c != .orderedSame { return c == .orderedAscending } }
            return $0.trackNo != $1.trackNo ? $0.trackNo < $1.trackNo : $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    enum Slot { case now, next, last }
    // Plays what was found. False when there's nothing in it.
    @discardableResult func play(_ f: Found, shuffled: Bool = false, _ slot: Slot = .now) -> Bool {
        let songs = f.songs(self)
        guard let first = songs.first else { return false }
        bySiri = true; defer { bySiri = false }
        if slot == .now { try? AVAudioSession.sharedInstance().setActive(true) }      // not done yet when Siri started the app
        switch slot {
        case .next: playNext(songs)
        case .last: playLast(songs)
        case .now:
            if shuffled || f == .anything { shuffle = true }
            // After a single song the music goes on, like when you tap one in the list
            if case .song(let s) = f { let all = everySong, i = all.firstIndex(of: s) ?? 0; start(s, from: Array(all[i...] + all[..<i])) } else { start(shuffle ? songs.randomElement()! : first, from: songs) }
        }
        return true
    }
}

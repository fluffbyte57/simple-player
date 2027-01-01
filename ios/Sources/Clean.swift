import SwiftUI

// Finds swear words in lyrics, for the E and the bleep.
enum Swears {
    // A word that begins like one of these is one
    private static let stems = ["fuck", "motherfuck", "shit", "bullshit", "horseshit", "dipshit", "bitch", "asshole", "cunt", "pussy", "pussies", "whore", "slut", "nigga", "nigger", "faggot", "goddamn", "dickhead", "cocksuck", "twat", "jackass", "dumbass", "badass",
                                "fick", "gefickt", "verfickt", "scheiß", "scheiss", "beschissen", "arschloch", "arschlöcher", "hurensohn", "hurensöhne", "fotze", "wichs", "schlampe", "nutte",
                                "mierda", "pendej", "cabron", "cabrón", "chinga", "coño", "culero"]
    private static let whole: Set<String> = ["dick", "dicks", "cock", "cocks", "fag", "fags", "tits", "hure", "huren", "arsch", "hoe", "hoes", "thot", "wank", "wanker", "wankers", "puta", "putas", "puto", "putos", "verga", "joder"]
    // These count anywhere in a word, as in "batshit"
    private static let inside = ["fuck", "shit", "bitch", "nigga", "nigger"]
    private static let fine = ["shiitake", "shitake", "fickle", "matsushita"]
    private static let german: Set<String> = ["und", "ich", "nicht", "der", "die", "das", "ist", "mir", "dich", "mich", "auf", "ein", "eine", "wir"]

    private static func plain(_ word: String) -> String { word.lowercased().trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "*")).inverted) }
    // In German "dick" is just a big person
    static func isGerman(_ text: String) -> Bool { let w = text.lowercased().split { !$0.isLetter }.map(String.init); return Double(w.filter(german.contains).count) > Double(w.count) * 0.06 }

    static func has(_ word: String, german: Bool = false) -> Bool {
        let w = plain(word)
        if w.count > 1, !w.contains(where: { $0.isLetter }) || w.hasPrefix("**") { return true }                                  // "****", hidden by whoever wrote it down
        guard w.count > 2, !fine.contains(where: w.hasPrefix) else { return false }
        if w.contains("*"), let f = w.first, "fsbcpn".contains(f), w.dropFirst().contains("*") { return true }            // already starred out by whoever wrote it down
        return stems.contains(where: w.hasPrefix) || inside.contains(where: w.contains) || (whole.contains(w) && !(german && (w == "dick" || w == "hoe")))
    }
    static func any(in text: String) -> Bool { let g = isGerman(text); return text.split(whereSeparator: { $0.isWhitespace || "-–—/".contains($0) }).contains { has(String($0), german: g) } }

    static func starred(_ word: String) -> String { var first = true; return String(word.map { c in guard c.isLetter else { return c }; defer { first = false }; return first ? c : "*" }) }
    static func clean(_ lines: [LyricLine]) -> [LyricLine] {
        let g = isGerman(lines.map(\.text).joined(separator: " "))
        return lines.map { l in
            guard l.text.split(whereSeparator: { " -–—/".contains($0) }).contains(where: { has(String($0), german: g) }) else { return l }
            var text = "", part = ""
            func done() { text += has(part, german: g) ? starred(part) : part; part = "" }
            for c in l.text { if " -–—/".contains(c) { done(); text.append(c) } else { part.append(c) } }
            done()
            var words = l.words; for i in words.indices where has(words[i].text, german: g) { words[i].text = starred(words[i].text) }
            return LyricLine(id: l.id, time: l.time, text: text, words: words, exact: l.exact, tuned: l.tuned)
        }
    }

    // About how many syllables; a hidden word counts as two
    static func sounds(_ w: String) -> Int { let l = Array(w.lowercased()); if !l.contains(where: { $0.isLetter }) { return 2 }; return max(1, l.indices.filter { "aeiouyäöü".contains(l[$0]) && ($0 == 0 || !"aeiouyäöü".contains(l[$0 - 1])) }.count) }
    static func join(_ all: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        all.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { out, r in if let o = out.last, r.lowerBound <= o.upperBound + 0.05 { out[out.count - 1] = o.lowerBound...max(o.upperBound, r.upperBound) } else { out.append(r) } }
    }

    // When to bleep. Most lyrics only have a time for the line, so the later a word comes, the more room it gets.
    static func bleeps(_ lines: [LyricLine], careful: Bool) -> [ClosedRange<Double>] {
        let g = isGerman(lines.map(\.text).joined(separator: " "))
        var out: [ClosedRange<Double>] = []
        for (n, l) in lines.enumerated() {
            guard let time = l.time, let last = l.words.last else { continue }
            let next = lines[(n + 1)...].first { ($0.time ?? 0) > time + 0.01 }?.time ?? .infinity
            for (i, w) in l.words.enumerated() where has(w.text, german: g) {
                // The last word of a line is often held; the swear in it isn't
                var from = w.start, to = l.tuned ? min(w.end, w.start + 0.12 + 0.17 * Double(Swears.sounds(w.text))) : w.end
                if careful && !l.exact { from = time - 0.05; to = min(next + 0.1, last.end + 0.3) } else {
                    let far = l.words.count > 1 ? Double(i) / Double(l.words.count - 1) : 0, room = l.exact ? 0.05 : l.tuned ? (w.vague ? 0.15 : 0.05) : 0.18, guess = !l.exact && !l.tuned
                    from = max(time - 0.05, from - room - (guess ? far * 0.22 : 0)); to = min(next + 0.1, to + room + (guess ? far * 0.15 : 0))
                    if to - from < (guess ? 0.35 : 0.22) { to = from + (guess ? 0.35 : 0.22) }
                }
                if let o = out.last, from <= o.upperBound + 0.05 { out[out.count - 1] = min(o.lowerBound, from)...max(o.upperBound, to) } else { out.append(from...to) }
            }
        }
        return out
    }
}

// Which songs are explicit: the file says so, or the lyrics do.
@MainActor
final class Explicit: ObservableObject {
    static let shared = Explicit()
    @Published private(set) var songs = Set<String>()
    private struct Known: Codable { var stamp: Double, explicit: Bool }
    nonisolated private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("explicit-3.json")     // a new number when the rules change

    func has(_ s: Song) -> Bool { songs.contains(Playlist.short(s.id)) }

    func refresh(_ library: [String: Song]) async {
        let all = library.values.map { ($0.url, Playlist.short($0.id)) }
        let found = await Task.detached(priority: .utility) { () -> Set<String> in
            let old = (try? Data(contentsOf: Explicit.file)).flatMap { try? JSONDecoder().decode([String: Known].self, from: $0) } ?? [:]
            func changed(_ u: URL) -> Double { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0 }
            var new: [String: Known] = [:]
            for (url, path) in all {
                let lyrics = url.deletingPathExtension().appendingPathExtension("lrc"), stamp = changed(url) + changed(lyrics)
                if let k = old[path], abs(k.stamp - stamp) < 1 { new[path] = k; continue }
                let told = Explicit.rating(url), said = told == 1 || told == 4 || (Lyrics.forSong(url).map { Swears.any(in: $0.map(\.text).joined(separator: "\n")) } ?? false)
                new[path] = Known(stamp: stamp, explicit: said)
            }
            try? JSONEncoder().encode(new).write(to: Explicit.file, options: .atomic)
            return Set(new.filter(\.value.explicit).keys)
        }.value
        if found != songs { songs = found }
    }

    // The advisory in an MP4 file: 1 or 4 is explicit, 2 is a clean version. It sits in moov > udta > meta > ilst > rtng > data.
    nonisolated static func rating(_ url: URL) -> Int? {
        guard ["m4a", "mp4", "m4b"].contains(url.pathExtension.lowercased()), let f = try? FileHandle(forReadingFrom: url), let end = try? f.seekToEnd() else { return nil }
        defer { try? f.close() }
        func find(_ name: String, _ from: UInt64, _ to: UInt64) -> (UInt64, UInt64)? {
            var at = from
            while at + 8 <= to {
                guard (try? f.seek(toOffset: at)) != nil, let h = try? f.read(upToCount: 16), h.count >= 8 else { return nil }
                let b = [UInt8](h); func number(_ i: Int, _ n: Int) -> UInt64 { b[i..<i + n].reduce(0) { $0 << 8 | UInt64($1) } }
                var size = number(0, 4), head: UInt64 = 8
                if size == 1, b.count == 16 { size = number(8, 8); head = 16 } else if size == 0 { size = to - at }
                guard size >= head, at + size <= to else { return nil }
                if b[4..<8].elementsEqual(name.utf8) { return (at + head, at + size) }
                at += size
            }
            return nil
        }
        var spot: (UInt64, UInt64)? = (0, end)
        for name in ["moov", "udta", "meta", "ilst", "rtng", "data"] { spot = spot.flatMap { find(name, $0.0 + (name == "ilst" ? 4 : 0), $0.1) } }        // "meta" begins with 4 bytes of its own
        guard let s = spot, s.1 >= s.0 + 9, (try? f.seek(toOffset: s.0 + 8)) != nil, let d = try? f.read(upToCount: 1) else { return nil }
        return d.first.map(Int.init)
    }
}

// The switches, which are also in the Settings app
@MainActor
final class Clean: ObservableObject {
    static let shared = Clean()
    @Published var on = UserDefaults.standard.bool(forKey: "bleep") { didSet { if UserDefaults.standard.bool(forKey: "bleep") != on { UserDefaults.standard.set(on, forKey: "bleep") }; if on != oldValue { changed?() } } }
    @Published private(set) var careful = UserDefaults.standard.bool(forKey: "bleep careful") { didSet { if careful != oldValue { changed?() } } }
    // What covers the word: a record scratch, or the classic beep
    @Published private(set) var scratch = UserDefaults.standard.string(forKey: "bleep sound") != "beep" { didSet { if scratch != oldValue { changed?() } } }
    var changed: (() -> Void)?
    init() {
        // Changed in the Settings app while this one was in the background
        for n in [UIApplication.didBecomeActiveNotification, UserDefaults.didChangeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        }
    }
    private func look() {
        let a = UserDefaults.standard.bool(forKey: "bleep"), b = UserDefaults.standard.bool(forKey: "bleep careful")
        if a != on { on = a }; if b != careful { careful = b }
        let s = UserDefaults.standard.string(forKey: "bleep sound") != "beep"; if s != scratch { scratch = s }
    }
}

struct EMark: View {
    var size = 9.0
    var body: some View { Text("E").font(.system(size: size, weight: .heavy)).foregroundColor(Color(0x17191D)).frame(width: size * 1.55, height: size * 1.55).background(Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: size * 0.32)).accessibilityLabel("Explicit") }
}

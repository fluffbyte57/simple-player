import Foundation

struct LyricLine: Identifiable, Equatable {
    struct Word: Equatable { var text: String, start: Double, end: Double; var glued = false, vague = false }      // glued: the next one follows without a space. vague: listened for, but not clearly heard
    let id: Int; let time: Double?; let text: String
    var words: [Word] = []                          // when each word is sung; empty without times
    var exact = false                               // the file said so, instead of working it out
    var tuned = false                               // found by listening to the singer
}

enum Lyrics {
    // The .lrc with the same name, next to the song. Nil when there isn't one (or it's empty).
    static func forSong(_ url: URL) -> [LyricLine]? {
        guard let data = try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("lrc")) else { return nil }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(data: data, encoding: .windowsCP1252) else { return nil }
        return parse(text)
    }

    static func parse(_ text: String) -> [LyricLine]? {
        let stamp = try! NSRegularExpression(pattern: #"\G\s*\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
        let tag = try! NSRegularExpression(pattern: #"^\s*\[([a-zA-Z#]+):(.*)\]\s*$"#)
        var timed: [(Double, String, [LyricLine.Word])] = [], plain: [String] = [], offset = 0.0
        for raw in text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines) {
            let line = raw as NSString
            var at = 0, times: [Double] = []
            while let m = stamp.firstMatch(in: raw, range: NSRange(location: at, length: line.length - at)) {
                var s = Double(line.substring(with: m.range(at: 1)))! * 60 + Double(line.substring(with: m.range(at: 2)))!
                if m.range(at: 3).location != NSNotFound { s += Double("0." + line.substring(with: m.range(at: 3)))! }
                times.append(s)
                at = m.range.location + m.range.length
            }
            if !times.isEmpty {
                let rest = line.substring(from: at)
                let words = rest.replacingOccurrences(of: wordStamp, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                let exact = times.count == 1 ? exactWords(rest, times[0]) : []
                timed += times.map { ($0, words, exact) }
            } else if let m = tag.firstMatch(in: raw, range: NSRange(location: 0, length: line.length)) {
                if line.substring(with: m.range(at: 1)).lowercased() == "offset" { offset = Double(line.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)) ?? 0 }
            } else { plain.append(raw.trimmingCharacters(in: .whitespaces)) }
        }
        if timed.contains(where: { !$0.1.isEmpty }) {
            // A positive offset means the lyrics should show up sooner.
            let sorted = timed.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element)
            let shift = offset / 1000
            return withWords(sorted.enumerated().map { n, l in
                LyricLine(id: n, time: max(0, l.0 - shift), text: l.1, words: l.2.map { .init(text: $0.text, start: max(0, $0.start - shift), end: max(0, $0.end - shift)) })
            })
        }
        return plain.contains { !$0.isEmpty } ? plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) } : nil
    }

    // MARK: When each word is sung

    private static let wordStamp = #"[<\[]\d+:\d{1,2}(?:[.:]\d{1,3})?[>\]]"#

    // Some files have a time in front of every word. An end of 0 means it wasn't given.
    private static func exactWords(_ text: String, _ start: Double) -> [LyricLine.Word] {
        let s = text as NSString, stamps = try! NSRegularExpression(pattern: wordStamp).matches(in: text, range: NSRange(location: 0, length: s.length))
        guard !stamps.isEmpty else { return [] }
        func seconds(_ r: NSRange) -> Double {
            let p = s.substring(with: NSRange(location: r.location + 1, length: r.length - 2)).split(whereSeparator: { $0 == ":" || $0 == "." }).map(String.init)
            return (Double(p[0]) ?? 0) * 60 + (Double(p[1]) ?? 0) + (p.count > 2 ? Double("0." + p[2]) ?? 0 : 0)
        }
        var parts: [(Double, String)] = [(start, s.substring(to: stamps[0].range.location))]
        for (i, m) in stamps.enumerated() {
            let from = m.range.location + m.range.length, to = i + 1 < stamps.count ? stamps[i + 1].range.location : s.length
            parts.append((seconds(m.range), s.substring(with: NSRange(location: from, length: to - from))))
        }
        var words: [LyricLine.Word] = [], joined = false
        for (i, p) in parts.enumerated() {
            let word = p.1.trimmingCharacters(in: .whitespaces)
            if word.isEmpty { if !p.1.isEmpty { joined = false }; continue }
            let end = i + 1 < parts.count ? parts[i + 1].0 : 0
            // Parts of one word stay together
            if joined, p.1.first?.isWhitespace == false, let last = words.last, !hasNoSpaces(word) { words[words.count - 1] = .init(text: last.text + word, start: last.start, end: end) } else {
                if joined && !words.isEmpty { words[words.count - 1].glued = true }
                words.append(.init(text: word, start: p.0, end: end))
            }
            joined = p.1.last?.isWhitespace == false
        }
        return words
    }

    // Most files only say when a line starts. The lines around it show how fast this part is sung,
    // and long words get more of the time than short ones.
    private static let hold = 2.6                   // singers hold the last word of a line, by about this many syllables (measured on real songs)
    private static func withWords(_ lines: [LyricLine]) -> [LyricLine] {
        var lines = lines
        let split = lines.map { pieces($0.text) }, sizes = split.map { $0.map { beats($0.text) } }, totals = sizes.map { $0.reduce(hold, +) }
        // The time until the next line. Two lines at the same moment (a translation) share it.
        var room = [Double?](repeating: nil, count: lines.count)
        for i in lines.indices.reversed() where i + 1 < lines.count {
            let gap = lines[i + 1].time! - lines[i].time!
            room[i] = gap > 0.01 ? gap : room[i + 1]
        }
        let paces: [Double?] = lines.indices.map { i in lines[i].text.isEmpty ? nil : room[i].map { $0 / totals[i] } }
        func middle(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.sorted()[a.count / 2] }
        let usual = middle(paces.compactMap { $0 }) ?? 0.35
        for i in lines.indices where !lines[i].text.isEmpty {
            let near = (max(0, i - 4)...min(lines.count - 1, i + 4)).filter { $0 != i }.compactMap { paces[$0] }
            let pace = min(middle(near) ?? usual, usual * 1.6), limit = room[i].map { $0 * 0.94 } ?? .infinity
            if let last = lines[i].words.last {
                lines[i].exact = true
                if last.end <= last.start { lines[i].words[lines[i].words.count - 1].end = max(last.start + 0.1, min(last.start + beats(last.text) * pace, lines[i].time! + limit)) }
                continue
            }
            let whole = min(limit, max(0.6, totals[i] * pace * 1.1))
            var at = lines[i].time!
            for (n, word) in split[i].enumerated() {
                let long = whole * (sizes[i][n] + (n == split[i].count - 1 ? hold : 0)) / totals[i]
                lines[i].words.append(.init(text: word.text, start: at, end: at + long, glued: word.glued)); at += long
            }
        }
        return lines
    }

    // Japanese and Chinese are written without spaces, so there every character counts as a word
    private static func noSpaces(_ c: Character) -> Bool { c.unicodeScalars.first.map { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) } ?? false }
    static func hasNoSpaces(_ s: String) -> Bool { s.contains(where: noSpaces) }
    private static func pieces(_ text: String) -> [(text: String, glued: Bool)] {
        text.split(separator: " ").flatMap { token -> [(text: String, glued: Bool)] in
            let single = token.contains(where: noSpaces)
            var out: [String] = []
            for c in token {
                if !single {                        // "oh-oh-oh" is sung one part at a time
                    if let last = out.last, let end = last.last, "-–—".contains(end), last.contains(where: { $0.isLetter }), c.isLetter { out.append(String(c)) } else if out.isEmpty { out = [String(c)] } else { out[out.count - 1].append(c) }
                    continue
                }
                let alone = noSpaces(c) && !"ゃゅょぁぃぅぇぉっャュョァィゥェォッー".contains(c)
                if out.isEmpty || alone || (c.isLetter && !noSpaces(c) && noSpaces(out[out.count - 1].last!)) { out.append(String(c)) } else { out[out.count - 1].append(c) }
            }
            return out.enumerated().map { ($0.element, $0.offset < out.count - 1) }
        }
    }

    // About how many syllables a word has
    private static let vowels = Set("aeiouyàáâãäåæèéêëìíîïòóôõöøœùúûüýÿąęıőűаеёиоуыэюяіїєαεηιουωάέήίόύώ")
    private static func beats(_ word: String) -> Double {
        var n = 0.0, before = false, letters = 0
        let small = word.lowercased()
        for c in small {
            let v = c.unicodeScalars.first!.value
            if (0x3400...0x9FFF).contains(v) { n += 1.7; before = false } else if (0x3040...0x30FF).contains(v) || (0xAC00...0xD7A3).contains(v) { n += 1; before = false } else {
                let vowel = vowels.contains(c)
                if vowel && !before { n += 1 }
                before = vowel; if c.isLetter { letters += 1 }
            }
        }
        if n == 0 { n = Double(letters) / 3 }
        if n > 1, small.range(of: #"[^aeiouyl]e[^\w]*$"#, options: .regularExpression) != nil { n -= 1 }     // the silent e in "time"
        return max(1, n) + (word.last.map { ",.;:!?".contains($0) } == true ? 0.5 : 0)
    }
}

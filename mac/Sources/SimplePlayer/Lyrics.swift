import Foundation

struct LyricLine: Identifiable { let id: Int; let time: Double?; let text: String }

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
        var timed: [(Double, String)] = [], plain: [String] = [], offset = 0.0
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
                let words = line.substring(from: at).replacingOccurrences(of: #"<\d+:\d{1,2}(?:[.:]\d{1,3})?>"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                timed += times.map { ($0, words) }
            } else if let m = tag.firstMatch(in: raw, range: NSRange(location: 0, length: line.length)) {
                if line.substring(with: m.range(at: 1)).lowercased() == "offset" { offset = Double(line.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)) ?? 0 }
            } else { plain.append(raw.trimmingCharacters(in: .whitespaces)) }
        }
        if timed.contains(where: { !$0.1.isEmpty }) {
            // A positive offset means the lyrics should show up sooner.
            let sorted = timed.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element)
            return sorted.enumerated().map { LyricLine(id: $0.offset, time: max(0, $0.element.0 - offset / 1000), text: $0.element.1) }
        }
        return plain.contains { !$0.isEmpty } ? plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) } : nil
    }
}

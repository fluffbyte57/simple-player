import Foundation

struct Song: Identifiable, Hashable, Codable {
    let url: URL
    var title = "", artist = "", album = "", genre = ""
    var trackNo = 0
    var duration = 0.0

    var codec = ""
    var lossless = false, unreadable = false
    var sampleRate = 0, bits = 0, channels = 0, kbps = 0
    var atmos: Bool?                    // nil = the file doesn't say

    var id: String { url.path }
    static func == (a: Song, b: Song) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var hiRes: Bool { lossless && sampleRate > 48000 }
    var losslessText: String { hiRes ? "Hi-Res Lossless" : lossless ? "Lossless" : unreadable ? "Unknown" : "Lossy" }
    var atmosText: String { atmos == nil ? "Unknown" : atmos! ? "Yes" : "No" }
    var timeText: String { Song.time(duration) }
    private var rateText: String { String(format: "%g kHz", Double(sampleRate) / 1000) }

    var qualityText: String {
        if lossless && bits > 0 && sampleRate > 0 { return "\(codec) \(bits)-bit / \(rateText)" }
        let name = codec.replacingOccurrences(of: "Dolby Digital Plus", with: "DD+").replacingOccurrences(of: "Dolby Digital", with: "DD")
        return kbps > 0 ? "\(name) \(kbps) kbps" : name
    }
    var fullQualityText: String {
        var p = [codec]
        if lossless && bits > 0 { p.append("\(bits)-bit") }
        if sampleRate > 0 { p.append(rateText) }
        if kbps > 0 { p.append("\(kbps) kbps") }
        if channels > 0 { p.append([1: "Mono", 2: "Stereo", 6: "5.1", 8: "7.1"][channels] ?? "\(channels) ch") }
        return p.joined(separator: "  ·  ")
    }
    var qualityRank: Int { lossless ? 1 << 40 + sampleRate * bits : kbps }
    var losslessRank: Int { hiRes ? 2 : lossless ? 1 : 0 }

    static func time(_ seconds: Double) -> String {
        let s = seconds.isFinite ? Int(max(0, seconds)) : 0
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

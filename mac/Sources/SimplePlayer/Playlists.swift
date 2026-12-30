import Foundation

// A playlist is a plain .m3u8 file, the same as in the Windows version.
struct Playlist: Identifiable, Hashable {
    var url: URL
    var songs: [String] = []            // paths; songs that are missing right now are kept
    var id: String { url.path }
    var name: String { url.deletingPathExtension().lastPathComponent }

    static let folder = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Playlists")

    static func loadAll(_ folder: URL = folder) -> [Playlist] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "m3u8" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.compactMap(load)
    }

    static func load(_ url: URL) -> Playlist? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var p = Playlist(url: url), seen = Set<String>()
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let path = line.contains("://") ? line : URL(fileURLWithPath: line, relativeTo: url.deletingLastPathComponent()).standardizedFileURL.path
            if seen.insert(path).inserted { p.songs.append(path) }
        }
        return p
    }

    func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ((["#EXTM3U"] + songs).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}

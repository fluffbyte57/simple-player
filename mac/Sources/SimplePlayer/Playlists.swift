import Foundation

// A playlist is a plain .m3u8 file, the same as in the Windows version.
struct Playlist: Identifiable, Hashable {
    var url: URL
    var songs: [String] = []            // paths; songs that are missing right now are kept
    var id: String { url.path }
    var name: String { url.deletingPathExtension().lastPathComponent }

    #if os(macOS)
    static let folder = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Playlists")
    #else
    static let music = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].plain
    static let folder = music.appendingPathComponent("Playlists")
    #endif

    // A song's path that stays the same: on the iPhone the app's folder moves with every update
    static func short(_ path: String) -> String {
        #if os(iOS)
        return path.replacingOccurrences(of: music.path + "/", with: "")
        #else
        return path
        #endif
    }

    // For the same reason songs are written relative to the playlist there
    private func written(_ path: String) -> String {
        #if os(iOS)
        let root = Playlist.music.path + "/"
        if path.hasPrefix(root) { return "../" + path.dropFirst(root.count) }
        #endif
        return path
    }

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
            let path = line.contains("://") ? line : URL(fileURLWithPath: line, relativeTo: url.deletingLastPathComponent()).standardizedFileURL.plain.path
            if seen.insert(path).inserted { p.songs.append(path) }
        }
        return p
    }

    func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ((["#EXTM3U"] + songs.map(written)).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}

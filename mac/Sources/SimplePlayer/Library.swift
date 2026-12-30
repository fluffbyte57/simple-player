import AppKit
import AVFoundation

// Finds songs and reads their tags and quality.
enum Library {
    static let extensions: Set<String> = ["m4a", "mp4", "flac", "mp3", "wav", "aac", "ec3", "eac3", "ac3"]

    static func scan(_ folder: URL, known: [String: Song]) async -> [Song] {
        let files = find(folder)
        var songs = files.compactMap { known[$0.path] }
        let fresh = files.filter { known[$0.path] == nil }
        let quality = Helper.info(fresh)
        // A few at a time: plenty fast, without opening hundreds of files at once
        await withTaskGroup(of: Song.self) { group in
            var next = fresh.makeIterator()
            for _ in 0..<8 { if let f = next.next() { group.addTask { await read(f, quality[f.path]) } } }
            while let song = await group.next() {
                songs.append(song)
                if let f = next.next() { group.addTask { await read(f, quality[f.path]) } }
            }
        }
        return songs
    }

    static func find(_ folder: URL) -> [URL] {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        return all.compactMap { $0 as? URL }.filter { extensions.contains($0.pathExtension.lowercased()) }.map { $0.standardizedFileURL }
    }

    static func read(_ url: URL, _ quality: Song?) async -> Song {
        var s = quality ?? Song(url: url, codec: url.pathExtension.uppercased(), unreadable: true)
        let asset = AVURLAsset(url: url)
        if s.duration == 0, let d = try? await asset.load(.duration), d.isNumeric { s.duration = d.seconds }
        if let tags = try? await asset.load(.commonMetadata) {
            for t in tags {
                guard let key = t.commonKey, let value = try? await t.load(.stringValue) else { continue }
                if key == .commonKeyTitle { s.title = value } else if key == .commonKeyArtist { s.artist = value } else if key == .commonKeyAlbumName { s.album = value }
            }
        }
        s.trackNo = await trackNumber(asset)
        if s.sampleRate == 0 || s.channels == 0, let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let format = try? await track.load(.formatDescriptions).first, let d = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            s.sampleRate = Int(d.mSampleRate); s.channels = Int(d.mChannelsPerFrame)
        }
        if s.kbps == 0 || s.codec == "ALAC" || s.codec == "FLAC", s.duration > 1,
           let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber {
            s.kbps = Int(size.doubleValue * 8 / s.duration / 1000)
        }
        if s.title.trimmingCharacters(in: .whitespaces).isEmpty {
            s.title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: #"^\d{1,3}[\s._-]+(?=\S)"#, with: "", options: .regularExpression)
        }
        if s.artist.isEmpty { s.artist = "Unknown artist" }
        return s
    }

    private static func trackNumber(_ asset: AVURLAsset) async -> Int {
        for (format, id) in [(AVMetadataFormat.iTunesMetadata, AVMetadataIdentifier.iTunesMetadataTrackNumber), (.id3Metadata, .id3MetadataTrackNumber)] {
            guard let items = try? await asset.loadMetadata(for: format), let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first else { continue }
            if let d = try? await item.load(.dataValue), format == .iTunesMetadata, d.count >= 4 { return Int(d[d.startIndex + 2]) << 8 | Int(d[d.startIndex + 3]) }
            if let s = try? await item.load(.stringValue), let n = Int(s.split(separator: "/").first ?? "") { return n }
        }
        return 0
    }

    static func cover(_ url: URL) async -> NSImage? {
        guard let tags = try? await AVURLAsset(url: url).load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .commonIdentifierArtwork).first,
              let data = try? await item.load(.dataValue) else { return nil }
        return NSImage(data: data)
    }
}

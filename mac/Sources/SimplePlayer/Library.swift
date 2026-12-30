import AVFoundation
import SwiftUI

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
        return all.compactMap { $0 as? URL }.filter { extensions.contains($0.pathExtension.lowercased()) }.map(\.plain)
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
        s.genre = await genre(asset)
        if s.codec == "FLAC", let tags = Flac.read(url)?.tags {      // the Mac plays FLAC but doesn't read its tags
            s.title = tags["TITLE"] ?? s.title; s.artist = tags["ARTIST"] ?? s.artist; s.album = tags["ALBUM"] ?? s.album
            s.genre = tags["GENRE"] ?? s.genre
            s.trackNo = Int((tags["TRACKNUMBER"] ?? "").split(separator: "/").first ?? "") ?? s.trackNo
        }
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

    private static func genre(_ asset: AVURLAsset) async -> String {
        for (format, id) in [(AVMetadataFormat.iTunesMetadata, AVMetadataIdentifier.iTunesMetadataUserGenre), (.id3Metadata, .id3MetadataContentType)] {
            guard let items = try? await asset.loadMetadata(for: format), let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first else { continue }
            if let s = try? await item.load(.stringValue), !s.isEmpty { return s }
        }
        return ""
    }

    static func cover(_ url: URL) async -> PlatformImage? {
        if url.pathExtension.lowercased() == "flac" { return Flac.read(url)?.picture.flatMap(PlatformImage.init(data:)) }
        guard let tags = try? await AVURLAsset(url: url).load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .commonIdentifierArtwork).first,
              let data = try? await item.load(.dataValue) else { return nil }
        return PlatformImage(data: data)
    }
}

// Titles and cover art from a FLAC file's own header.
enum Flac {
    static func read(_ url: URL) -> (tags: [String: String], picture: Data?)? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func take(_ n: Int) -> [UInt8]? { guard n > 0, let d = try? file.read(upToCount: n), d.count == n else { return nil }; return [UInt8](d) }
        guard let start = take(4), start == Array("fLaC".utf8) else { return nil }
        var tags: [String: String] = [:], picture: Data?
        while let head = take(4) {
            let size = Int(head[1]) << 16 | Int(head[2]) << 8 | Int(head[3]), kind = head[0] & 127
            if kind == 4 || kind == 6 {
                guard let b = take(size) else { break }
                var at = 0
                func number(big: Bool) -> Int? {
                    guard at + 4 <= b.count else { return nil }
                    let q = b[at..<at + 4].map(Int.init)
                    at += 4
                    return big ? q[0] << 24 | q[1] << 16 | q[2] << 8 | q[3] : q[3] << 24 | q[2] << 16 | q[1] << 8 | q[0]
                }
                func bytes(_ n: Int?) -> ArraySlice<UInt8>? { guard let n, n >= 0, at + n <= b.count else { return nil }; at += n; return b[at - n..<at] }
                if kind == 4 {
                    _ = bytes(number(big: false))
                    for _ in 0..<(number(big: false) ?? 0) {
                        guard let raw = bytes(number(big: false)) else { break }
                        let text = String(decoding: raw, as: UTF8.self)
                        guard let eq = text.firstIndex(of: "=") else { continue }
                        let name = text[..<eq].uppercased(), value = String(text[text.index(after: eq)...])
                        tags[name] = tags[name].map { name == "ARTIST" ? $0 + ", " + value : $0 } ?? value
                    }
                } else if picture == nil {
                    _ = number(big: true); _ = bytes(number(big: true)); _ = bytes(number(big: true))      // kind, type, description
                    at += 16                                                                                // width, height, depth, colours
                    if let raw = bytes(number(big: true)) { picture = Data(raw) }
                }
            } else if size > 0 { guard let here = try? file.offset(), (try? file.seek(toOffset: here + UInt64(size))) != nil else { break } }
            if head[0] & 128 != 0 { break }
        }
        return (tags, picture)
    }
}

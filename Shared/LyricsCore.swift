import Foundation

struct LyricLine: Codable, Hashable, Sendable {
    let time: TimeInterval
    let text: String
}

struct LyricSelection: Equatable {
    let current: String
    let next: String
}

enum LRCParser {
    // Supports multiple timestamps per line, optional fractions and file offsets.
    static func parse(_ raw: String) -> [LyricLine] {
        let source = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        let offsetPattern = try! NSRegularExpression(pattern: #"\[offset\s*:\s*([+-]?\d+)\s*\]"#, options: .caseInsensitive)
        let fullRange = NSRange(source.startIndex..., in: source)
        let rawOffset = offsetPattern.firstMatch(in: source, range: fullRange)
            .flatMap { Range($0.range(at: 1), in: source) }
            .flatMap { Double(source[$0]) } ?? 0
        let offset = rawOffset.isFinite ? min(3_600_000, max(-3_600_000, rawOffset)) : 0
        // A positive LRC offset advances the lyrics.
        let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):([0-5]?\d)(?:[.:](\d{1,3}))?\]"#)
        // Enhanced LRC adds per-word <mm:ss.xx> tags that must not appear as lyric text.
        let wordTag = #"\s*<\d{1,3}:[0-5]?\d(?:[.:]\d{1,3})?>\s*"#
        var result: [LyricLine] = []
        for line in source.components(separatedBy: .newlines) {
            let matches = stamp.matches(in: line, range: NSRange(line.startIndex..., in: line))
            guard let last = matches.last, let lastRange = Range(last.range, in: line) else { continue }
            let content = String(line[lastRange.upperBound...])
                .replacingOccurrences(of: wordTag, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for match in matches {
                guard let mr = Range(match.range(at: 1), in: line),
                      let sr = Range(match.range(at: 2), in: line),
                      let minutes = Double(line[mr]), let seconds = Double(line[sr]) else { continue }
                var fraction = 0.0
                if let fr = Range(match.range(at: 3), in: line), let value = Double(line[fr]) {
                    fraction = value / pow(10.0, Double(line[fr].count))
                }
                // Keep negative times: clamping to 0 would merge every early line into one.
                let time = minutes * 60 + seconds + fraction - offset / 1000
                result.append(LyricLine(time: time, text: content))
            }
        }
        // Preserve file order for simultaneous lines and combine translations/duplicates.
        let sorted = result.enumerated().sorted {
            $0.element.time == $1.element.time ? $0.offset < $1.offset : $0.element.time < $1.element.time
        }.map { $0.element }
        var merged: [LyricLine] = []
        for entry in sorted {
            if let previous = merged.last, abs(previous.time - entry.time) < 0.0001 {
                let texts = [previous.text, entry.text].filter { !$0.isEmpty }
                let combined = texts.count == 2 && texts[0] == texts[1] ? texts[0] : texts.joined(separator: " · ")
                merged[merged.count - 1] = LyricLine(time: previous.time, text: combined)
            } else {
                merged.append(entry)
            }
        }
        return merged
    }
}

enum LyricTimeline {
    static func select(lines: [LyricLine], position: TimeInterval, offset: TimeInterval) -> LyricSelection {
        guard !lines.isEmpty else { return .init(current: "No synced lyrics", next: "") }
        let adjusted = position + offset
        var low = 0
        var high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].time <= adjusted { low = middle + 1 } else { high = middle }
        }
        let current = low == 0 ? "♪" : (lines[low - 1].text.isEmpty ? "♪" : lines[low - 1].text)
        let next = low < lines.count ? lines[low].text : ""
        return .init(current: current, next: next)
    }
}

struct Track: Codable, Hashable, Sendable {
    let id: String
    let title: String
    let artists: [String]
    let album: String
    let duration: TimeInterval
    let spotifyURL: URL?

    var artistLabel: String { artists.joined(separator: ", ") }
}

struct PlaybackSnapshot: Sendable {
    let track: Track
    let progress: TimeInterval
    let playing: Bool
    let observedAt: Date

    func position(at now: Date = .now) -> TimeInterval {
        let elapsed = playing ? max(0, now.timeIntervalSince(observedAt)) : 0
        return min(track.duration, max(0, progress + elapsed))
    }
}

struct LyricsRecord: Codable, Sendable {
    let id: Int
    let trackName: String
    let artistName: String
    let albumName: String
    let duration: Double?
    let instrumental: Bool
    let syncedLyrics: String?
}

extension LyricsRecord {
    // One incomplete catalog row must not fail decoding of the whole search response.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(Int.self, forKey: .id) ?? 0
        trackName = try values.decodeIfPresent(String.self, forKey: .trackName) ?? ""
        artistName = try values.decodeIfPresent(String.self, forKey: .artistName) ?? ""
        albumName = try values.decodeIfPresent(String.self, forKey: .albumName) ?? ""
        duration = try values.decodeIfPresent(Double.self, forKey: .duration)
        instrumental = try values.decodeIfPresent(Bool.self, forKey: .instrumental) ?? false
        syncedLyrics = try values.decodeIfPresent(String.self, forKey: .syncedLyrics)
    }
}

enum TrackMatcher {
    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
    }

    // App Remote exposes only the primary artist, while LRCLIB often lists collaborators too.
    private static func hasPrimaryArtist(_ primary: String, in credit: String) -> Bool {
        let name = fold(primary).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let pattern = "^\\s*" + NSRegularExpression.escapedPattern(for: name)
            + "(?:\\s*[,،;&/+(]|\\s+(?:feat|ft|featuring|with|and|x)\\b)"
        return fold(credit).range(of: pattern, options: .regularExpression) != nil
    }

    static func normalize(_ value: String) -> String {
        fold(value)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func matches(_ record: LyricsRecord, track: Track) -> Bool {
        guard let duration = record.duration, duration.isFinite,
              abs(duration - track.duration) <= 2.5,
              normalize(record.trackName) == normalize(track.title),
              !track.album.isEmpty, !record.albumName.isEmpty,
              normalize(record.albumName) == normalize(track.album),
              !track.artists.isEmpty else { return false }
        let candidates = [track.artistLabel, track.artists.joined(separator: " & "),
                          track.artists.joined(separator: " ")]
        let normalized = normalize(record.artistName)
        if candidates.map(normalize).contains(normalized) { return true }
        // Accept a primary-artist-only or collaboration record if all the other identifiers match.
        guard let primary = track.artists.first else { return false }
        return normalize(primary) == normalized || hasPrimaryArtist(primary, in: record.artistName)
    }
}

enum DemoContent {
    // Original practice text; no third-party lyrics or audio are included.
    static let lrc = """
    [00:00.00]A little light inside the night
    [00:03.00]نسمة هدوء تمرّ من هنا
    [00:06.00]The morning opens like a door
    [00:09.00]والوقت يمضي خطوةً خطوة
    [00:12.00]♪
    [00:15.00]A new horizon comes in view
    [00:18.00]في كل لحظة بداية
    [00:21.00]We leave the quiet sky behind
    [00:24.00]هنا تنتهي تجربة المزامنة
    """
    static let track = Track(id: "demo", title: "Morning Light", artists: ["NotchLyrics Demo"],
                             album: "Original practice text", duration: 27, spotifyURL: nil)
}

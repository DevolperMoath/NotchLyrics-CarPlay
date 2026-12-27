import CryptoKit
import Foundation

enum LyricsResult: Codable, Equatable {
    case synced([LyricLine])
    case missing
    case instrumental
}

@MainActor
final class LyricsRepository {
    private struct CacheEntry: Codable {
        let createdAt: Date
        let result: LyricsResult
    }

    private let network = HTTP.session()
    private let retryGate = RetryGate(key: "lrclib")
    private var blockedUntil: Date { retryGate.until }
    private var lastRequest = Date.distantPast
    private var cacheGeneration = UUID()

    private var directory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchLyrics-Lyrics-v1", isDirectory: true)
    }

    private func cacheURL(for track: Track) -> URL {
        let signature = [track.id, track.title, track.artistLabel, track.album, String(track.duration)]
            .joined(separator: "\u{001F}")
        let name = SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".json")
    }

    private func cached(_ track: Track) -> LyricsResult? {
        let url = cacheURL(for: track)
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(CacheEntry.self, from: data) else { return nil }
        let ttl: Double
        switch entry.result {
        case .synced: ttl = 30 * 24 * 3600
        case .missing, .instrumental: ttl = 20 * 60
        }
        if Date().timeIntervalSince(entry.createdAt) >= ttl {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return entry.result
    }

    private func store(_ result: LyricsResult, track: Track) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(CacheEntry(createdAt: .now, result: result))
            try data.write(to: cacheURL(for: track), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let files = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
            if files.count > 250 {
                let ordered = files.sorted { first, second in
                    let a = (try? first.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let b = (try? second.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return a < b
                }
                for old in ordered.prefix(files.count - 250) { try? FileManager.default.removeItem(at: old) }
            }
        } catch {
            // A cache failure must not prevent foreground use.
        }
    }

    func clear() throws {
        cacheGeneration = UUID()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func lyrics(for track: Track, force: Bool = false) async throws -> LyricsResult {
        guard Configuration.approvedSpotifyIntegration else {
            throw ServiceError.notConfigured("Spotify integration requires permission.")
        }
        guard Configuration.lrclibConfigured else {
            throw ServiceError.notConfigured("Set LRCLIBContact in App/Info.plist before using LRCLIB.")
        }
        if !force, let result = cached(track) { return result }
        let generation = cacheGeneration
        guard track.duration >= 1, track.duration <= 3600 else { return .missing }
        let query: [URLQueryItem] = [
            .init(name: "track_name", value: track.title),
            .init(name: "artist_name", value: track.artistLabel),
            .init(name: "album_name", value: track.album),
            .init(name: "duration", value: String(Int(track.duration.rounded())))
        ]
        if let response: LyricsRecord = try await fetch(path: "/api/get", query: query, allowNotFound: true),
           TrackMatcher.matches(response, track: track) {
            let result = convert(response)
            if result != .missing {
                guard generation == cacheGeneration else { throw CancellationError() }
                try Task.checkCancellation()
                store(result, track: track)
                return result
            }
        }
        // Search the catalog only after an exact lookup misses. Never accept a merely similar title.
        let search: [URLQueryItem] = [
            .init(name: "track_name", value: track.title),
            .init(name: "artist_name", value: track.artists.first ?? track.artistLabel),
            .init(name: "album_name", value: track.album)
        ]
        let candidates: [LyricsRecord] = try await fetch(path: "/api/search", query: search, allowNotFound: true) ?? []
        let matches = candidates.filter { TrackMatcher.matches($0, track: track) }
            .sorted { abs(($0.duration ?? 0) - track.duration) < abs(($1.duration ?? 0) - track.duration) }
        let results = matches.map(convert)
        let result = results.first { if case .synced = $0 { return true }; return false }
            ?? (results.contains(.instrumental) ? .instrumental : .missing)
        guard generation == cacheGeneration else { throw CancellationError() }
        try Task.checkCancellation()
        store(result, track: track)
        return result
    }

    private func convert(_ record: LyricsRecord) -> LyricsResult {
        if record.instrumental { return .instrumental }
        guard let raw = record.syncedLyrics, raw.utf8.count <= 1_000_000 else { return .missing }
        let lines = LRCParser.parse(raw)
        return lines.contains(where: { !$0.text.isEmpty }) ? .synced(lines) : .missing
    }

    private func fetch<T: Decodable>(path: String, query: [URLQueryItem], allowNotFound: Bool) async throws -> T? {
        guard Date() >= blockedUntil else {
            throw ServiceError.rateLimited(service: "LRCLIB", until: blockedUntil, quota: false)
        }
        let gap = Date().timeIntervalSince(lastRequest)
        if gap < 0.4 {
            try await Task.sleep(for: .seconds(0.4 - gap))
        }
        try Task.checkCancellation()
        guard Date() >= blockedUntil else {
            throw ServiceError.rateLimited(service: "LRCLIB", until: blockedUntil, quota: false)
        }
        lastRequest = .now
        var parts = URLComponents(string: "https://lrclib.net")!
        parts.path = path
        parts.queryItems = query
        var request = URLRequest(url: parts.url!)
        request.setValue("NotchLyrics/1.0 (\(Configuration.lrclibContact))", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !Configuration.lrclibAppID.isEmpty {
            request.setValue(Configuration.lrclibAppID, forHTTPHeaderField: "Lrclib-App-Id")
        }
        let (data, rawResponse) = try await network.data(for: request)
        try Task.checkCancellation()
        let response = try HTTP.response(rawResponse)
        if response.statusCode == 404 && allowNotFound { return nil }
        if response.statusCode == 429 || response.statusCode == 503 {
            retryGate.block(until: HTTP.retryDate(response, fallback: 60, jitter: true))
            throw ServiceError.rateLimited(service: "LRCLIB", until: blockedUntil, quota: false)
        }
        guard response.statusCode == 200 else {
            throw ServiceError.http(service: "LRCLIB", status: response.statusCode)
        }
        guard data.count <= 8_000_000 else { throw ServiceError.invalidResponse }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

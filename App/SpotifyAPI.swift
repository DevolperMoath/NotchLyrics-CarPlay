import Foundation

@MainActor
final class SpotifyAPI {
    private let network = HTTP.session()
    private let auth: SpotifyAuth
    private let retryGate = RetryGate(key: "spotify-api")
    private var blockedUntil: Date { retryGate.until }

    init(auth: SpotifyAuth) { self.auth = auth }

    private struct Response: Decodable {
        struct Item: Decodable {
            struct Artist: Decodable { let name: String }
            struct Album: Decodable { let name: String }
            let id: String?
            let type: String?
            let name: String?
            let artists: [Artist]?
            let album: Album?
            let durationMs: Double?
            let externalUrls: [String: String]?
            let isLocal: Bool?
        }
        let item: Item?
        let progressMs: Double?
        let isPlaying: Bool?
        let currentlyPlayingType: String?
    }

    func playback(clientID: String) async throws -> PlaybackSnapshot? {
        guard Configuration.approvedSpotifyIntegration else {
            throw ServiceError.notConfigured("Spotify integration requires permission.")
        }
        guard Date() >= blockedUntil else {
            throw ServiceError.rateLimited(service: "Spotify", until: blockedUntil, quota: false)
        }
        var token = try await auth.accessToken(clientID: clientID)
        for attempt in 0...1 {
            try Task.checkCancellation()
            var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player")!)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let started = Date()
            let (data, rawResponse) = try await network.data(for: request)
            let received = Date()
            try Task.checkCancellation()
            let response = try HTTP.response(rawResponse)
            switch response.statusCode {
            case 204: return nil
            case 401:
                if attempt == 0 {
                    token = try await auth.accessToken(clientID: clientID, forceRefresh: true)
                    continue
                }
                try auth.disconnect()
                throw ServiceError.authorization("Spotify authorization expired. Reconnect.")
            case 403: throw ServiceError.forbidden
            case 429:
                retryGate.block(until: HTTP.retryDate(response))
                let quota = String(data: data, encoding: .utf8)?.localizedCaseInsensitiveContains("quota") ?? false
                throw ServiceError.rateLimited(service: "Spotify", until: blockedUntil, quota: quota)
            case 200:
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                let result = try decoder.decode(Response.self, from: data)
                guard result.currentlyPlayingType == nil || result.currentlyPlayingType == "track",
                      let item = result.item, item.type == "track", item.isLocal != true,
                      let id = item.id, let name = item.name,
                      let artists = item.artists?.map(\.name), !artists.isEmpty,
                      let album = item.album?.name, let durationMS = item.durationMs,
                      durationMS > 0, durationMS.isFinite,
                      let progressMS = result.progressMs, progressMS.isFinite,
                      let playing = result.isPlaying else { return nil }
                let suppliedURL = item.externalUrls?["spotify"].flatMap { URL(string: $0) }
                let safeURL = suppliedURL?.scheme == "https" && suppliedURL?.host == "open.spotify.com" ? suppliedURL : nil
                let track = Track(id: id, title: name, artists: artists, album: album,
                                  duration: durationMS / 1000, spotifyURL: safeURL)
                // Spotify's timestamp is a playback-state-change timestamp, not a position anchor.
                // Estimate the network transit time; never add multiple seconds of stale API timestamp.
                let transit = min(1, max(0, received.timeIntervalSince(started) / 2))
                return PlaybackSnapshot(track: track, progress: progressMS / 1000, playing: playing,
                                        observedAt: received.addingTimeInterval(-transit))
            default: throw ServiceError.http(service: "Spotify", status: response.statusCode)
            }
        }
        throw ServiceError.authorization("Reconnect Spotify.")
    }
}

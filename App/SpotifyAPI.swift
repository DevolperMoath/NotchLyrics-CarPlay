import Foundation
import SpotifyiOS

// Experimental official SDK transport. Playback metadata never uses Web API.
@MainActor
final class SpotifyAPI: NSObject, SPTAppRemoteDelegate {
    private let auth: SpotifyAuth
    private var remote: SPTAppRemote?
    private var currentClient = ""
    private var currentToken = ""
    private var connecting = false
    private var lastAttempt = Date.distantPast
    private var connectionError = ""

    init(auth: SpotifyAuth) { self.auth = auth; super.init() }

    func suspend() {
        remote?.delegate = nil
        remote?.disconnect()
        remote = nil
        currentToken = ""
        connecting = false
        lastAttempt = .distantPast
    }

    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        guard remote === appRemote else { return }
        connecting = false
        connectionError = ""
    }
    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        guard remote === appRemote else { return }
        connecting = false
        connectionError = error?.localizedDescription ?? "Spotify disconnected."
    }
    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        guard remote === appRemote else { return }
        connecting = false
        connectionError = error?.localizedDescription ?? "Spotify refused the connection."
    }

    func playback(clientID: String) async throws -> PlaybackSnapshot? {
        let token = try await auth.accessToken(clientID: clientID)
        if remote == nil || currentClient != clientID || currentToken != token {
            suspend()
            let config = SPTConfiguration(clientID: clientID, redirectURL: URL(string: Configuration.redirectURI)!)
            let instance = SPTAppRemote(configuration: config, logLevel: .none)
            instance.delegate = self
            instance.connectionParameters.accessToken = token
            remote = instance
            currentClient = clientID
            currentToken = token
        }
        guard let remote else { throw ServiceError.unavailable("App Remote unavailable.") }
        if !remote.isConnected {
            if Date().timeIntervalSince(lastAttempt) >= 8 {
                connecting = true
                lastAttempt = .now
                remote.connect()
            }
            throw ServiceError.unavailable(connectionError.isEmpty ? "Connecting to Spotify. Start music in Spotify, then return here." : "App Remote: " + connectionError)
        }
        guard let api = remote.playerAPI else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            api.getPlayerState { value, error in
                if let error { continuation.resume(throwing: error); return }
                guard let state = value as? SPTAppRemotePlayerState else { continuation.resume(returning: nil); return }
                let t = state.track
                guard !t.isAdvertisement, !t.isEpisode, t.duration > 0 else { continuation.resume(returning: nil); return }
                let track = Track(id: t.uri, title: t.name, artists: [t.artist.name], album: t.album.name,
                                  duration: Double(t.duration) / 1000, spotifyURL: nil)
                continuation.resume(returning: PlaybackSnapshot(track: track, progress: Double(state.playbackPosition) / 1000,
                                                                 playing: !state.isPaused, observedAt: .now))
            }
        }
    }
}

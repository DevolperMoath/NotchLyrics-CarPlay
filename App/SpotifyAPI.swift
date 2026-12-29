import Foundation
import SpotifyiOS
import UIKit

// Resumes a player-state request once, whether the SDK answers, fails or never replies.
private final class PlayerStateRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<PlaybackSnapshot?, Error>?

    init(_ continuation: CheckedContinuation<PlaybackSnapshot?, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func finish(_ result: Result<PlaybackSnapshot?, Error>) -> Bool {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
        return pending != nil
    }
}

// Experimental official SDK transport. Playback metadata never uses Web API.
@MainActor
final class SpotifyAPI: NSObject, SPTAppRemoteDelegate {
    private var remote: SPTAppRemote?
    private var currentClient = ""
    private var currentToken = ""
    private var tokenReceivedAt = Date.distantPast
    private let tokenLifetime: TimeInterval = 3600
    private var connecting = false
    private var lastAttempt = Date.distantPast
    private var connectionError = ""

    private var pendingAuthorization = false
    private var authorizationError: String?
    private var authorizationDeadline = Date.distantPast
    private var leftForAuthorization = false

    override init() { super.init() }

    func authorized(clientID: String) -> Bool {
        currentClient == clientID && !currentToken.isEmpty
    }

    func clearAuthorization() {
        pendingAuthorization = false
        authorizationError = nil
        suspend()
        currentToken = ""
        currentClient = ""
    }

    func authorize(clientID: String) async throws {
        clearAuthorization()
        guard UIApplication.shared.canOpenURL(URL(string: "spotify:")!) else {
            throw ServiceError.unavailable("Install the official Spotify app first.")
        }
        currentClient = clientID
        let config = SPTConfiguration(clientID: clientID, redirectURL: URL(string: Configuration.redirectURI)!)
        let instance = SPTAppRemote(configuration: config, logLevel: .none)
        instance.delegate = self
        remote = instance
        pendingAuthorization = true
        leftForAuthorization = false
        authorizationDeadline = Date().addingTimeInterval(120)
        defer { pendingAuthorization = false }
        // Empty URI resumes the last track if Spotify is not already playing.
        instance.authorizeAndPlayURI("") { [weak self] installed in
            Task { @MainActor in
                guard let self, self.pendingAuthorization, self.remote === instance else { return }
                if !installed { self.authorizationError = "Spotify could not open for authorization." }
            }
        }
        while Date() < authorizationDeadline {
            try Task.checkCancellation()
            if let authorizationError { throw ServiceError.unavailable(authorizationError) }
            if authorized(clientID: clientID) { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw ServiceError.unavailable("Spotify authorization timed out. Return to NotchLyrics after approving access.")
    }

    // Time spent approving access inside Spotify must not count against the deadline.
    func applicationEnteredBackground() {
        guard pendingAuthorization else { return }
        leftForAuthorization = true
        authorizationDeadline = .distantFuture
    }

    // Returning without a callback means the user cancelled; do not lock the UI for two minutes.
    func applicationBecameActive() {
        guard pendingAuthorization, leftForAuthorization else { return }
        leftForAuthorization = false
        authorizationDeadline = Date().addingTimeInterval(8)
    }

    func handleCallback(_ url: URL) {
        guard pendingAuthorization, Date() < authorizationDeadline,
              let expected = URL(string: Configuration.redirectURI),
              url.scheme == expected.scheme, url.host == expected.host, url.path == expected.path,
              let remote else { return }
        let parameters = remote.authorizationParameters(from: url)
        if let error = parameters?[SPTAppRemoteErrorDescriptionKey] {
            authorizationError = error
        } else if let token = parameters?[SPTAppRemoteAccessTokenKey], !token.isEmpty {
            currentToken = token
            tokenReceivedAt = .now
            remote.connectionParameters.accessToken = token
        } else {
            authorizationError = "Spotify returned no authorization token."
        }
    }

    var isConnected: Bool { remote?.isConnected == true }

    private func describe(_ error: Error?) -> String {
        guard let error else { return "Spotify did not provide an error." }
        let ns = error as NSError
        var detail = "\(ns.localizedDescription) [\(ns.domain):\(ns.code)]"
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            detail += " / \(underlying.localizedDescription) [\(underlying.domain):\(underlying.code)]"
        }
        return detail
    }

    func suspend() {
        // Keep the SDK object alive during the explicit app-switch authorization.
        guard !pendingAuthorization else { return }
        remote?.delegate = nil
        remote?.disconnect()
        remote = nil
        connecting = false
        lastAttempt = .distantPast
        connectionError = ""
    }

    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        guard remote === appRemote else { return }
        connecting = false
        connectionError = ""
    }
    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        guard remote === appRemote else { return }
        connecting = false
        connectionError = describe(error)
    }
    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        guard remote === appRemote else { return }
        connecting = false
        connectionError = describe(error)
    }

    func playback(clientID: String) async throws -> PlaybackSnapshot? {
        guard UIApplication.shared.canOpenURL(URL(string: "spotify:")!) else {
            throw ServiceError.unavailable("Install the official Spotify app first.")
        }
        guard authorized(clientID: clientID) else { throw ServiceError.authorization("Reconnect Spotify using the native sign-in.") }
        let token = currentToken
        try Task.checkCancellation()
        if remote == nil {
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
            // Shorter than the 4 s minimum backoff, so every retry makes a real attempt.
            if !connecting && Date().timeIntervalSince(lastAttempt) >= 3 {
                connecting = true
                connectionError = ""
                lastAttempt = .now
                remote.connect()
            }
            // Connection is asynchronous. Do not report failure while the SDK is handshaking.
            let deadline = Date().addingTimeInterval(15)
            while connecting && !remote.isConnected && Date() < deadline {
                try await Task.sleep(for: .milliseconds(250))
                guard self.remote === remote else { throw CancellationError() }
            }
            if !remote.isConnected {
                let detail = connectionError.isEmpty ? "Connection timed out." : connectionError
                if connecting { suspend() }
                if Date().timeIntervalSince(tokenReceivedAt) >= tokenLifetime {
                    // App Remote has no refresh token, so retrying an expired token can never succeed.
                    clearAuthorization()
                    throw ServiceError.authorization("Spotify sign-in expired. Authorize Spotify again in Settings.")
                }
                throw ServiceError.unavailable("App Remote: " + detail + " Open Spotify, play a song on this iPhone, then return and retry. Spotify account eligibility may also affect access.")
            }
        }
        guard let api = remote.playerAPI else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            let request = PlayerStateRequest(continuation)
            // The SDK may never call back if the connection drops mid-request.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(6))
                let timedOut = request.finish(.failure(ServiceError.unavailable("Spotify stopped responding. Reconnecting.")))
                if timedOut, let self, self.remote === remote { self.suspend() }
            }
            api.getPlayerState { value, error in
                if let error { request.finish(.failure(error)); return }
                guard let state = value as? SPTAppRemotePlayerState else { request.finish(.success(nil)); return }
                let t = state.track
                guard !t.isAdvertisement, !t.isEpisode, t.duration > 0 else { request.finish(.success(nil)); return }
                let track = Track(id: t.uri, title: t.name, artists: [t.artist.name], album: t.album.name,
                                  duration: Double(t.duration) / 1000, spotifyURL: nil)
                request.finish(.success(PlaybackSnapshot(track: track, progress: Double(state.playbackPosition) / 1000,
                                                         playing: !state.isPaused, observedAt: .now)))
            }
        }
    }
}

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

enum SpotifyCallback: Equatable {
    case token(String)
    case failure(String)

    // Spotify may return "scheme://callback" or "scheme://callback/"; both are the same redirect.
    static func isCallback(_ url: URL, redirect: URL) -> Bool {
        func path(_ value: URL) -> String { value.path == "/" ? "" : value.path }
        return url.scheme?.lowercased() == redirect.scheme?.lowercased()
            && url.host?.lowercased() == redirect.host?.lowercased()
            && path(url) == path(redirect)
    }

    // The token can arrive in the query or in the fragment.
    static func parse(_ url: URL, sdkToken: String? = nil, sdkError: String? = nil) -> Self {
        var values: [String: String] = [:]
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var fragment = URLComponents()
        fragment.percentEncodedQuery = parts?.percentEncodedFragment
        for item in (parts?.queryItems ?? []) + (fragment.queryItems ?? []) {
            if let value = item.value, !value.isEmpty { values[item.name] = value }
        }
        if let token = sdkToken ?? values["access_token"], !token.isEmpty { return .token(token) }
        if let reason = sdkError ?? values["error_description"] ?? values["error"], !reason.isEmpty {
            return .failure("Spotify refused authorization: "
                + reason.replacingOccurrences(of: "+", with: " ")
                + ". Check the Client ID, callback URL, Bundle ID (\(Bundle.main.bundleIdentifier ?? "unknown")) and authorized users in the Spotify Dashboard.")
        }
        // Name the parameters only; never show their values.
        let names = values.keys.sorted().joined(separator: ", ")
        return .failure("Spotify returned without a token (received: \(names.isEmpty ? "nothing" : names)). Check the Bundle ID (\(Bundle.main.bundleIdentifier ?? "unknown")) and callback URL in the Spotify Dashboard.")
    }
}

// Remembers a sign-in the user started, so its callback survives app termination.
enum PendingSpotifyLogin {
    private static let clientKey = "pendingSpotifyLogin.client"
    private static let dateKey = "pendingSpotifyLogin.date"

    static func begin(clientID: String) {
        UserDefaults.standard.set(clientID, forKey: clientKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: dateKey)
    }

    static func clientID(now: Date = .now) -> String? {
        let age = now.timeIntervalSince1970 - UserDefaults.standard.double(forKey: dateKey)
        guard age >= 0, age < 600 else { return nil }
        return UserDefaults.standard.string(forKey: clientKey)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: clientKey)
        UserDefaults.standard.removeObject(forKey: dateKey)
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
        PendingSpotifyLogin.clear()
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
        let instance = makeRemote(clientID: clientID)
        remote = instance
        PendingSpotifyLogin.begin(clientID: clientID)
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
        throw ServiceError.unavailable("NotchLyrics received no reply from Spotify. Approve access in Spotify, and check that the callback URL is registered exactly in the Spotify Dashboard.")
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

    // Returns nil when the URL is not a Spotify callback this app asked for.
    // Works even if authorize() is no longer waiting: iOS may have terminated the app while
    // Spotify was open, or the user may have approved after the wait ended.
    func handleCallback(_ url: URL) -> SpotifyCallback? {
        guard let redirect = URL(string: Configuration.redirectURI),
              SpotifyCallback.isCallback(url, redirect: redirect),
              let clientID = PendingSpotifyLogin.clientID() else { return nil }
        if remote == nil || currentClient != clientID {
            suspend()
            remote = makeRemote(clientID: clientID)
            currentClient = clientID
        }
        let parameters = remote?.authorizationParameters(from: url)
        let result = SpotifyCallback.parse(url, sdkToken: parameters?[SPTAppRemoteAccessTokenKey],
                                           sdkError: parameters?[SPTAppRemoteErrorDescriptionKey])
        PendingSpotifyLogin.clear()
        switch result {
        case .token(let token):
            currentToken = token
            tokenReceivedAt = .now
            remote?.connectionParameters.accessToken = token
        case .failure(let reason):
            authorizationError = reason
        }
        return result
    }

    private func makeRemote(clientID: String) -> SPTAppRemote {
        let config = SPTConfiguration(clientID: clientID, redirectURL: URL(string: Configuration.redirectURI)!)
        let instance = SPTAppRemote(configuration: config, logLevel: .none)
        instance.delegate = self
        return instance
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
            let instance = makeRemote(clientID: clientID)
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

import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

@MainActor
final class SpotifyAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let network = HTTP.session()
    private var webSession: ASWebAuthenticationSession?
    private var pendingWebAuth: CheckedContinuation<URL, Error>?
    private var webRequestID: UUID?
    private var generation = UUID()
    private let retryGate = RetryGate(key: "spotify-auth")
    private var blockedUntil: Date { retryGate.until }
    private var tokens: SpotifyTokens?

    private struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String?
        let expiresIn: Double
    }

    override init() {
        super.init()
        tokens = try? TokenKeychain.read()
    }

    func connected(clientID: String) -> Bool {
        tokens?.clientID == clientID && !clientID.isEmpty
    }

    private func randomString(bytes: Int) throws -> String {
        var values = [UInt8](repeating: 0, count: bytes)
        let status = values.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw ServiceError.authorization("Secure random generator failed.")
        }
        return base64URL(Data(values))
    }

    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func login(clientID: String) async throws {
        guard Configuration.approvedSpotifyIntegration else {
            throw ServiceError.notConfigured("Spotify integration requires permission.")
        }
        guard clientID.count == 32,
              clientID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw ServiceError.notConfigured("Enter the 32-character Spotify Client ID.")
        }
        guard Date() >= blockedUntil else {
            throw ServiceError.rateLimited(service: "Spotify sign-in", until: blockedUntil, quota: false)
        }
        let thisGeneration = generation
        let verifier = try randomString(bytes: 64)
        let state = try randomString(bytes: 32)
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Configuration.redirectURI),
            .init(name: "scope", value: Configuration.spotifyScope),
            .init(name: "state", value: state),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge)
        ]
        let callback = try await launchWebSession(url: components.url!)
        try Task.checkCancellation()
        let result = URLComponents(url: callback, resolvingAgainstBaseURL: false)
        guard result?.scheme == Configuration.callbackScheme,
              result?.host == "callback", result?.path == "" || result?.path == "/",
              result?.user == nil, result?.password == nil, result?.port == nil,
              result?.fragment == nil, let query = result?.queryItems else {
            throw ServiceError.authorization("Invalid Spotify callback. Check the registered redirect URI.")
        }
        // Report denial without accepting any authorization code or token.
        if query.contains(where: { $0.name == "error" }) {
            throw ServiceError.authorization("Spotify denied authorization. Check your app's eligibility, Premium requirement, and user access.")
        }
        guard query.filter({ $0.name == "state" }).count == 1,
              query.first(where: { $0.name == "state" })?.value == state else {
            throw ServiceError.authorization("Invalid OAuth state. Try signing in again.")
        }
        guard query.filter({ $0.name == "code" }).count == 1,
              let code = query.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw ServiceError.authorization("Spotify did not return an authorization code.")
        }
        let response = try await exchange([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Configuration.redirectURI,
            "client_id": clientID,
            "code_verifier": verifier
        ])
        guard let refresh = response.refreshToken, !refresh.isEmpty else {
            throw ServiceError.authorization("Spotify did not provide a refresh token.")
        }
        guard thisGeneration == generation else { throw CancellationError() }
        try Task.checkCancellation()
        try persist(response, clientID: clientID, refresh: refresh)
    }

    private func launchWebSession(url: URL) async throws -> URL {
        guard pendingWebAuth == nil else {
            throw ServiceError.authorization("A sign-in session is already open.")
        }
        let requestID = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            pendingWebAuth = continuation
            webRequestID = requestID
            let session = ASWebAuthenticationSession(url: url,
                callback: .customScheme(Configuration.callbackScheme)) { [weak self] callback, error in
                Task { @MainActor in
                    if let callback {
                        self?.finishWebAuth(id: requestID, result: .success(callback))
                    } else {
                        self?.finishWebAuth(id: requestID, result: .failure(error ?? ServiceError.cancelled))
                    }
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            if !session.start() {
                finishWebAuth(id: requestID,
                              result: .failure(ServiceError.authorization("Could not open Spotify sign-in.")))
            }
        }
    }

    private func finishWebAuth(id: UUID, result: Result<URL, Error>) {
        guard id == webRequestID, let continuation = pendingWebAuth else { return }
        pendingWebAuth = nil
        webRequestID = nil
        webSession = nil
        continuation.resume(with: result)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
            .flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }

    private func exchange(_ body: [String: String]) async throws -> TokenResponse {
        guard Date() >= blockedUntil else {
            throw ServiceError.rateLimited(service: "Spotify sign-in", until: blockedUntil, quota: false)
        }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = HTTP.form(body)
        let (data, rawResponse) = try await network.data(for: request)
        try Task.checkCancellation()
        let response = try HTTP.response(rawResponse)
        if response.statusCode == 429 {
            retryGate.block(until: HTTP.retryDate(response))
            throw ServiceError.rateLimited(service: "Spotify sign-in", until: blockedUntil, quota: false)
        }
        if response.statusCode == 403 {
            throw ServiceError.authorization("Spotify denied access to this app. Check its eligibility and Premium requirement in the Developer Dashboard.")
        }
        if response.statusCode == 400 || response.statusCode == 401 {
            struct OAuthError: Decodable { let error: String }
            let code = (try? JSONDecoder().decode(OAuthError.self, from: data))?.error
            if code == "invalid_grant" {
                throw ServiceError.authorization("Spotify authorization expired or was revoked. Reconnect.")
            }
            throw ServiceError.authorization("Spotify rejected the login. Check the Client ID and redirect URI.")
        }
        guard response.statusCode == 200 else {
            throw ServiceError.http(service: "Spotify sign-in", status: response.statusCode)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(TokenResponse.self, from: data)
        guard !result.accessToken.isEmpty, result.expiresIn > 0, result.expiresIn.isFinite else {
            throw ServiceError.invalidResponse
        }
        return result
    }

    private func persist(_ response: TokenResponse, clientID: String, refresh: String) throws {
        let newTokens = SpotifyTokens(clientID: clientID, accessToken: response.accessToken,
            refreshToken: refresh, expiresAt: Date().addingTimeInterval(response.expiresIn))
        try TokenKeychain.save(newTokens)
        tokens = newTokens
    }

    func accessToken(clientID: String, forceRefresh: Bool = false) async throws -> String {
        guard Configuration.approvedSpotifyIntegration else {
            throw ServiceError.notConfigured("Spotify integration requires permission.")
        }
        guard let old = tokens, old.clientID == clientID else {
            throw ServiceError.authorization("Connect Spotify first.")
        }
        if !forceRefresh && old.expiresAt.timeIntervalSinceNow > 60 { return old.accessToken }
        let thisGeneration = generation
        let result: TokenResponse
        do {
            result = try await exchange([
                "grant_type": "refresh_token",
                "refresh_token": old.refreshToken,
                "client_id": clientID
            ])
        } catch let error as ServiceError {
            if case .authorization = error, generation == thisGeneration {
                tokens = nil
                try TokenKeychain.clear()
            }
            throw error
        }
        try Task.checkCancellation()
        guard thisGeneration == generation else { throw CancellationError() }
        let refresh = result.refreshToken.flatMap { $0.isEmpty ? nil : $0 } ?? old.refreshToken
        try persist(result, clientID: clientID, refresh: refresh)
        return result.accessToken
    }

    func disconnect() throws {
        generation = UUID()
        webSession?.cancel()
        if let id = webRequestID {
            finishWebAuth(id: id, result: .failure(CancellationError()))
        }
        webSession = nil
        tokens = nil
        try TokenKeychain.clear()
    }
}

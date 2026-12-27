import Foundation

enum Configuration {
    static let redirectURI = "com.moath.notchlyrics.oauth://callback"
    static let callbackScheme = "com.moath.notchlyrics.oauth"
    static let spotifyScope = "user-read-playback-state"
    static let pollInterval: TimeInterval = 4
    static let pausedPollInterval: TimeInterval = 7

    // Keep disabled unless Spotify and relevant rights holders permit this integration.
    static var approvedSpotifyIntegration: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NotchSpotifyIntegrationApproved") as? Bool ?? false
    }

    static var lrclibContact: String {
        (Bundle.main.object(forInfoDictionaryKey: "LRCLIBContact") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var lrclibAppID: String {
        (Bundle.main.object(forInfoDictionaryKey: "LRCLIBAppID") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var lrclibConfigured: Bool {
        !lrclibContact.isEmpty && !lrclibContact.contains("REPLACE_ME")
    }
}

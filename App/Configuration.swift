import Foundation

enum Configuration {
    static let redirectURI = "com.moath.notchlyrics.oauth://callback"
    static let callbackScheme = "com.moath.notchlyrics.oauth"
    static let spotifyScope = "user-read-playback-state"
    static let pollInterval: TimeInterval = 4
    static let pausedPollInterval: TimeInterval = 7

    // The build makes the integration available; the user must separately confirm
    // that Spotify and the relevant rights holders permit their intended use.
    private static let authorizedUseKey = "spotifyLyricsAuthorizedUse.v1"

    static var spotifyIntegrationAvailable: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NotchSpotifyIntegrationAvailable") as? Bool ?? false
    }

    static var approvedSpotifyIntegration: Bool {
        spotifyIntegrationAvailable && UserDefaults.standard.bool(forKey: authorizedUseKey)
    }

    static func setSpotifyAuthorizedUse(_ enabled: Bool) {
        UserDefaults.standard.set(enabled && spotifyIntegrationAvailable, forKey: authorizedUseKey)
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

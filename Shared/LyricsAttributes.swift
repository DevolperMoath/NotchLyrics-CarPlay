import ActivityKit
import Foundation

enum SyncStatus: String, Codable, Hashable, Sendable {
    case idle, connecting, waiting, loading, playing, paused, noLyrics, instrumental
    case offline, rateLimited, reconnect, background, finished, error

    var title: String {
        switch self {
        case .idle: "Ready"
        case .connecting: "Connecting"
        case .waiting: "Waiting for track"
        case .loading: "Finding lyrics"
        case .playing: "Synced"
        case .paused: "Paused"
        case .noLyrics: "No synced lyrics"
        case .instrumental: "Instrumental"
        case .offline: "Offline / retrying"
        case .rateLimited: "Rate limited"
        case .reconnect: "Reconnect Spotify"
        case .background: "Sync paused in background"
        case .finished: "Track ended"
        case .error: "Unavailable"
        }
    }

    var symbol: String {
        switch self {
        case .playing: "waveform"
        case .paused: "pause.fill"
        case .offline: "wifi.slash"
        case .rateLimited: "clock.badge.exclamationmark"
        case .reconnect, .error: "exclamationmark.circle"
        case .background: "arrow.up.forward.app"
        case .instrumental: "music.note"
        case .finished: "checkmark.circle"
        default: "quote.bubble"
        }
    }
}

struct LyricsAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var title: String
        var artist: String
        var currentLine: String
        var nextLine: String
        var status: SyncStatus
        var source: String

        static let initial = Self(title: "NotchLyrics", artist: "", currentLine: "Waiting for track",
                                  nextLine: "", status: .waiting, source: "")

        // Bound payload size well below ActivityKit's combined 4 KB limit.
        func bounded() -> Self {
            func clip(_ value: String, maxBytes: Int) -> String {
                var result = ""
                var bytes = 0
                for character in value {
                    let safeCharacter: Character = character.unicodeScalars.contains {
                        $0.properties.generalCategory == .control
                    } ? " " : character
                    let count = String(safeCharacter).utf8.count
                    if bytes + count > maxBytes { return result + "…" }
                    result.append(safeCharacter)
                    bytes += count
                }
                return result
            }
            return .init(title: clip(title, maxBytes: 150), artist: clip(artist, maxBytes: 120),
                         currentLine: clip(currentLine, maxBytes: 240),
                         nextLine: clip(nextLine, maxBytes: 200), status: status,
                         source: clip(source, maxBytes: 60))
        }
    }

    let sessionID: String
}

enum LyricDirection {
    // Inspect strong script characters, not the device language or punctuation.
    static func isRTL(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where CharacterSet.letters.contains(scalar) {
            let value = scalar.value
            return (0x0590...0x08FF).contains(value)
                || (0xFB1D...0xFDFF).contains(value)
                || (0xFE70...0xFEFF).contains(value)
                || (0x1EE00...0x1EEFF).contains(value)
        }
        return false
    }
}

import ActivityKit
import Combine
import Foundation
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum Mode: String { case idle, local, spotify }

    @Published private(set) var mode: Mode = .idle
    @Published private(set) var state = LyricsAttributes.ContentState.initial
    @Published private(set) var track: Track?
    @Published private(set) var position: TimeInterval = 0
    @Published private(set) var offset: Double = 0
    @Published private(set) var connected = false
    @Published private(set) var playerConnected = false
    @Published private(set) var busy = false
    @Published private(set) var liveActive = false
    @Published private(set) var localPlaying = false
    @Published private(set) var message = ""
    @Published private(set) var liveMessage = ""
    @Published private(set) var spotifyClientID: String
    @Published private(set) var keepScreenAwake: Bool

    @Published private(set) var spotifyApproved = Configuration.approvedSpotifyIntegration
    let spotifyIntegrationAvailable = Configuration.spotifyIntegrationAvailable
    let lrclibConfigured = Configuration.lrclibConfigured
    private let auth: SpotifyAuth
    private let spotify: SpotifyAPI
    private let repository = LyricsRepository()
    private let live = LiveActivityController()
    private var sessionID = UUID()
    private var snapshot: PlaybackSnapshot?
    private var lyrics: LyricsResult?
    private var playbackOverride: SyncStatus?
    private var lyricsOverride: SyncStatus?
    private var playbackMessage = ""
    private var lyricsMessage = ""
    private var foreground = false
    private var tickTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var lyricTask: Task<Void, Never>?
    private var pollAt = Date.distantPast
    private var lyricsAt = Date.distantPast
    private var spotifyRateUntil = Date.distantPast
    private var lyricsRateUntil = Date.distantPast
    private var pollFailures = 0
    private var lyricsFailures = 0
    private var pollHalted = false
    private var lyricsHalted = false
    private var forceLyricsLookup = false
    private var notice = ""
    private var noticeUntil = Date.distantPast
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    init() {
        let auth = SpotifyAuth()
        self.auth = auth
        self.spotify = SpotifyAPI()
        let defaults = UserDefaults.standard
        let clientID = defaults.string(forKey: "spotifyClientID") ?? ""
        spotifyClientID = clientID
        keepScreenAwake = defaults.object(forKey: "keepScreenAwake") as? Bool ?? true
        connected = false
        let saved = defaults.double(forKey: "syncOffset")
        offset = saved.isFinite ? min(10, max(-10, saved)) : 0
    }

    func prepare() async {
        if mode == .idle && !busy { await live.clearPreviousSessions() }
    }

    func setKeepScreenAwake(_ enabled: Bool) {
        keepScreenAwake = enabled
        UserDefaults.standard.set(enabled, forKey: "keepScreenAwake")
        updateIdleTimer()
    }

    private func updateIdleTimer() {
        // This only prevents auto-lock while the app is foregrounded. It cannot prevent
        // suspension if the user presses the lock button or switches to another app.
        UIApplication.shared.isIdleTimerDisabled = foreground && mode != .idle && keepScreenAwake
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func phaseChanged(active: Bool, background: Bool) {
        if background { spotify.applicationEnteredBackground() }
        if active { spotify.applicationBecameActive() }
        if background && foreground {
            foreground = false
            spotify.suspend()
            playerConnected = false
            updateIdleTimer()
            if mode == .local { position = snapshot?.position() ?? position }
            snapshot = nil
            cancelLoops()
            if mode != .idle {
                playbackOverride = .background
                playbackMessage = "iOS suspends this app in the background. Reopen it to resume live sync."
                render()
                let id = sessionID
                let finalState = state
                // This is a short best-effort state update, not a continuous background mode.
                // Without the assertion iOS can suspend the app before the update is delivered.
                endBackgroundTask()
                backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
                    MainActor.assumeIsolated { self?.endBackgroundTask() }
                }
                Task { @MainActor in
                    defer { endBackgroundTask() }
                    guard id == sessionID, !foreground else { return }
                    await live.publish(finalState, force: true)
                }
            }
        } else if active && !foreground {
            foreground = true
            updateIdleTimer()
            guard mode != .idle, !busy else { return }
            if mode == .local, let track {
                snapshot = PlaybackSnapshot(track: track, progress: position,
                                            playing: localPlaying, observedAt: .now)
                playbackOverride = nil
                playbackMessage = ""
            } else if mode == .spotify {
                // Never extrapolate a stale Spotify position after returning to the foreground.
                playbackOverride = .connecting
                playbackMessage = ""
                pollAt = max(Date(), spotifyRateUntil)
                if pollHalted {
                    playbackOverride = connected ? .error : .reconnect
                    playbackMessage = "Refresh or reconnect Spotify to resume."
                }
            }
            render()
            startLoops()
        }
    }

    func setOffset(_ value: Double) {
        offset = min(10, max(-10, (value * 4).rounded() / 4))
        UserDefaults.standard.set(offset, forKey: "syncOffset")
        render()
    }

    func enableSpotifyIntegration() {
        guard !busy, spotifyIntegrationAvailable else { return }
        Configuration.setSpotifyAuthorizedUse(true)
        spotifyApproved = Configuration.approvedSpotifyIntegration
        connected = spotifyApproved && spotify.authorized(clientID: spotifyClientID)
        message = "Enter your Spotify Client ID, then sign in."
    }

    func disableSpotifyIntegration() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        // Revoke the local authorization before stopping requests and deleting data.
        Configuration.setSpotifyAuthorizedUse(false)
        spotify.clearAuthorization()
        UserDefaults.standard.set(false, forKey: "remoteAuthorized.v1")
        spotifyApproved = false
        connected = false
        await resetSession()
        var failures: [String] = []
        do { try auth.disconnect() } catch { failures.append(error.localizedDescription) }
        do { try repository.clear() } catch { failures.append(error.localizedDescription) }
        message = failures.isEmpty ? "Spotify integration disabled. Tokens and cached lyrics removed."
            : "Integration disabled. Cleanup issue: " + failures.joined(separator: "; ")
    }

    var spotifyClientIDDraft: String {
        UserDefaults.standard.string(forKey: "spotifyClientIDDraft") ?? spotifyClientID
    }

    func saveClientID(_ value: String) {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count == 32, cleaned.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return }
        UserDefaults.standard.set(cleaned, forKey: "spotifyClientIDDraft")
    }

    func connect(clientID: String) async {
        await authorizeSpotify(clientID: clientID)
        if connected { await startAfterAuthorization() }
    }

    // Connect to the player immediately: a token alone does not prove Spotify accepts this app.
    private func startAfterAuthorization() async {
        for _ in 0..<20 where !foreground { try? await Task.sleep(for: .milliseconds(150)) }
        guard mode == .idle else { return }
        await startSpotify()
    }

    private func authorizeSpotify(clientID: String) async {
        guard !busy, spotifyApproved else { return }
        busy = true
        defer { busy = false }
        let cleaned = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count == 32, cleaned.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            message = "Enter the 32-character Spotify Client ID."
            return
        }
        saveClientID(cleaned)
        UserDefaults.standard.set(false, forKey: "remoteAuthorized.v1")
        connected = false
        do {
            await resetSession()
            try auth.disconnect() // Remove legacy web OAuth credentials.
            if cleaned != spotifyClientID {
                try repository.clear()
            }
            spotifyClientID = cleaned
            UserDefaults.standard.set(cleaned, forKey: "spotifyClientID")
            try await spotify.authorize(clientID: cleaned)
            connected = true
            message = "Spotify authorized for this session. Start sync when a track is playing."
        } catch {
            connected = spotify.authorized(clientID: spotifyClientID)
            message = error.localizedDescription
        }
    }

    func disconnect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await resetSession()
        // Drop the in-memory App Remote token too, not only the legacy Keychain credentials.
        spotify.clearAuthorization()
        connected = false
        UserDefaults.standard.set(false, forKey: "remoteAuthorized.v1")
        do {
            try auth.disconnect()
            try repository.clear()
            message = "Spotify disconnected and cached lyrics removed."
        } catch {
            message = error.localizedDescription
        }
    }

    func clearCache() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await resetSession()
        do {
            try repository.clear()
            message = "Local lyric cache cleared."
        } catch { message = error.localizedDescription }
    }

    func startSpotify() async {
        guard !busy, connected, spotifyApproved, lrclibConfigured else { return }
        busy = true
        await resetSession()
        mode = .spotify
        playbackOverride = foreground ? .connecting : .background
        pollAt = max(Date(), spotifyRateUntil)
        render()
        await startActivity()
        busy = false
        resumeAfterStart()
    }

    func startDemo() async {
        await startLocal(title: DemoContent.track.title, raw: DemoContent.lrc, demo: true)
    }

    func importLRC(url: URL) async {
        guard !busy else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 1_000_000 else { throw ServiceError.unavailable("LRC file exceeds 1 MB.") }
            let data = try Data(contentsOf: url)
            guard data.count <= 1_000_000,
                  let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                throw ServiceError.unavailable("Use a UTF-8 or UTF-16 .lrc text file.")
            }
            await startLocal(title: url.deletingPathExtension().lastPathComponent, raw: raw, demo: false)
        } catch { message = error.localizedDescription }
    }

    private func startLocal(title: String, raw: String, demo: Bool) async {
        guard !busy else { return }
        let lines = LRCParser.parse(raw)
        guard let last = lines.last, lines.contains(where: { !$0.text.isEmpty }) else {
            message = "No timed lyrics found in this file."
            return
        }
        busy = true
        await resetSession()
        let selected = demo ? DemoContent.track : Track(id: UUID().uuidString, title: title,
            artists: ["Local LRC"], album: "User-provided file", duration: max(1, last.time + 5), spotifyURL: nil)
        mode = .local
        track = selected
        lyrics = .synced(lines)
        localPlaying = true
        snapshot = foreground ? PlaybackSnapshot(track: selected, progress: 0, playing: true, observedAt: .now) : nil
        playbackOverride = foreground ? nil : .background
        render()
        await startActivity()
        busy = false
        resumeAfterStart()
    }

    private func resumeAfterStart() {
        guard foreground else { return }
        if mode == .local, snapshot == nil, let track {
            snapshot = PlaybackSnapshot(track: track, progress: position,
                                        playing: localPlaying, observedAt: .now)
            playbackOverride = nil
            playbackMessage = ""
        } else if mode == .spotify, playbackOverride == .background {
            playbackOverride = .connecting
            playbackMessage = ""
        }
        render()
        updateIdleTimer()
        startLoops()
    }

    private func startActivity() async {
        do {
            try await live.start(state)
            liveActive = live.isActive
            liveMessage = "Live Activity started. Available surfaces are chosen by iOS."
        } catch {
            liveActive = false
            liveMessage = error.localizedDescription
        }
    }

    func restartActivity() async {
        guard mode != .idle, !busy, foreground else { return }
        busy = true
        await startActivity()
        busy = false
        // The app may have left and returned while busy, which cancels the sync loops.
        resumeAfterStart()
    }

    func stop() async {
        guard !busy else { return }
        busy = true
        await resetSession()
        busy = false
    }

    private func resetSession() async {
        spotify.suspend()
        playerConnected = false
        sessionID = UUID()
        cancelLoops()
        mode = .idle
        updateIdleTimer()
        track = nil
        snapshot = nil
        lyrics = nil
        localPlaying = false
        playbackOverride = nil
        lyricsOverride = nil
        pollHalted = false
        lyricsHalted = false
        forceLyricsLookup = false
        pollFailures = 0
        lyricsFailures = 0
        pollAt = .distantPast
        lyricsAt = .distantPast
        position = 0
        playbackMessage = ""
        lyricsMessage = ""
        notice = ""
        noticeUntil = .distantPast
        message = ""
        liveMessage = ""
        state = .initial
        liveActive = false
        await live.clearPreviousSessions()
    }

    private func cancelLoops() {
        tickTask?.cancel()
        pollingTask?.cancel()
        lyricTask?.cancel()
        tickTask = nil
        pollingTask = nil
        lyricTask = nil
    }

    func toggleLocalPlayback() {
        guard mode == .local, let track, foreground else { return }
        let current = snapshot?.position() ?? position
        let willPlay = !localPlaying || current >= track.duration
        let restart = willPlay && current >= track.duration
        localPlaying = willPlay
        snapshot = PlaybackSnapshot(track: track, progress: restart ? 0 : current, playing: willPlay, observedAt: .now)
        playbackOverride = nil
        render()
    }

    func seekLocal(_ value: Double) {
        guard mode == .local, let track, foreground else { return }
        playbackOverride = nil
        snapshot = PlaybackSnapshot(track: track, progress: min(track.duration, max(0, value)),
                                    playing: localPlaying, observedAt: .now)
        render()
    }

    func handleSpotifyCallback(_ url: URL) {
        guard spotifyApproved else { return }
        guard let result = spotify.handleCallback(url) else { return }
        // While connect() is waiting it reports the outcome itself.
        guard !busy else { return }
        switch result {
        case .token:
            connected = spotify.authorized(clientID: spotifyClientID)
            if connected { Task { await startAfterAuthorization() } }
        case .failure(let reason):
            connected = false
            message = reason
        }
    }

    func openSpotify() {
        guard let url = URL(string: "spotify:"), UIApplication.shared.canOpenURL(url) else {
            // render() rewrites `message` every tick, so keep this one visible for a few seconds.
            notice = "Install the official Spotify app first."
            noticeUntil = Date().addingTimeInterval(6)
            message = notice
            return
        }
        UIApplication.shared.open(url)
    }

    func retryNow() {
        guard mode == .spotify, foreground else { return }
        pollHalted = false
        lyricsHalted = false
        pollFailures = 0
        lyricsFailures = 0
        pollAt = max(Date(), spotifyRateUntil)
        lyricsAt = max(Date(), lyricsRateUntil)
        if lyrics == .missing || lyrics == .instrumental {
            lyrics = nil
            forceLyricsLookup = true
            if let track { startLyrics(track) }
        }
    }

    private func startLoops() {
        guard mode != .idle, foreground else { return }
        let id = sessionID
        if tickTask == nil {
            tickTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.sessionID == id, self.foreground else { return }
                    self.render()
                    let wasActive = self.liveActive
                    self.liveActive = self.live.isActive
                    if wasActive && !self.liveActive {
                        self.liveMessage = "Live Activity ended. Start it again if needed."
                    }
                    if self.liveActive { await self.live.publish(self.state) }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        if mode == .spotify, pollingTask == nil {
            pollingTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.sessionID == id, self.foreground else { return }
                    if !self.pollHalted && Date() >= self.pollAt {
                        await self.sampleSpotify(id: id)
                    }
                    if let track = self.track, self.snapshot != nil, self.lyrics == nil,
                       self.lyricTask == nil, !self.lyricsHalted, Date() >= self.lyricsAt {
                        self.startLyrics(track)
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }
    }

    private func sampleSpotify(id: UUID) async {
        do {
            let new = try await spotify.playback(clientID: spotifyClientID)
            guard !Task.isCancelled, sessionID == id, foreground else { return }
            pollFailures = 0
            playerConnected = spotify.isConnected
            connected = spotify.authorized(clientID: spotifyClientID)
            playbackMessage = ""
            let interval = (new?.playing == true) ? Configuration.pollInterval : Configuration.pausedPollInterval
            pollAt = Date().addingTimeInterval(interval)
            if let new {
                if track != new.track {
                    lyricTask?.cancel()
                    lyricTask = nil
                    track = new.track
                    lyrics = nil
                    lyricsOverride = Date() < lyricsRateUntil ? .rateLimited : .loading
                    lyricsMessage = ""
                    lyricsFailures = 0
                    lyricsHalted = false
                    forceLyricsLookup = false
                    lyricsAt = max(Date(), lyricsRateUntil)
                }
                playbackOverride = nil
                snapshot = new
                if lyrics == nil, lyricTask == nil, !lyricsHalted, Date() >= lyricsAt {
                    startLyrics(new.track)
                }
            } else {
                lyricTask?.cancel()
                lyricTask = nil
                track = nil
                snapshot = nil
                lyrics = nil
                position = 0
                lyricsOverride = nil
                lyricsMessage = ""
                playbackOverride = .waiting
                playbackMessage = "Play a song in the official Spotify app on an active device. Ads and podcasts are not supported."
            }
        } catch {
            guard !Task.isCancelled, sessionID == id, foreground else { return }
            if let snapshot { position = snapshot.position() }
            snapshot = nil
            playerConnected = spotify.isConnected
            pollFailures += 1
            pollAt = Date().addingTimeInterval(min(60, 4 * pow(2, Double(min(4, pollFailures - 1)))))
            playbackMessage = error.localizedDescription
            connected = spotify.authorized(clientID: spotifyClientID)
            playbackOverride = HTTP.isOffline(error) ? .offline : .error
            if let service = error as? ServiceError {
                switch service {
                case .rateLimited(_, let until, let quota):
                    spotifyRateUntil = until
                    pollAt = until
                    playbackOverride = .rateLimited
                    pollHalted = quota || pollFailures >= 4
                case .authorization:
                    playbackOverride = .reconnect
                    pollHalted = true
                case .forbidden, .notConfigured:
                    playbackOverride = .error
                    pollHalted = true
                default: break
                }
            }
        }
        render()
    }

    private func startLyrics(_ selected: Track) {
        guard foreground, mode == .spotify, lyricTask == nil, Date() >= lyricsRateUntil else { return }
        let id = sessionID
        let force = forceLyricsLookup
        forceLyricsLookup = false
        lyricsOverride = .loading
        lyricsMessage = ""
        lyricTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.repository.lyrics(for: selected, force: force)
                guard !Task.isCancelled, self.sessionID == id, self.track == selected, self.foreground else { return }
                self.lyrics = fetched
                self.lyricsOverride = nil
                self.lyricsFailures = 0
            } catch {
                guard !Task.isCancelled, self.sessionID == id, self.track == selected, self.foreground else { return }
                self.forceLyricsLookup = force
                self.lyricsFailures += 1
                self.lyricsMessage = error.localizedDescription
                self.lyricsOverride = HTTP.isOffline(error) ? .offline : .error
                self.lyricsAt = Date().addingTimeInterval(min(60, 5 * pow(2, Double(min(4, self.lyricsFailures - 1)))))
                if let service = error as? ServiceError {
                    switch service {
                    case .rateLimited(_, let until, _):
                        self.lyricsRateUntil = until
                        self.lyricsAt = until
                        self.lyricsOverride = .rateLimited
                        self.lyricsHalted = self.lyricsFailures >= 4
                    case .notConfigured:
                        self.lyricsHalted = true
                    default: break
                    }
                }
            }
            self.lyricTask = nil
            self.render()
        }
    }

    private func render() {
        guard mode != .idle else { return }
        if let snapshot { position = snapshot.position() }
        let source = mode == .spotify ? "Spotify · Lyrics: LRCLIB" : "Local LRC"
        let title = track?.title ?? "NotchLyrics"
        let artist = track?.artistLabel ?? ""
        let status: SyncStatus
        let selection: LyricSelection

        if let override = playbackOverride {
            status = override
            let subtitle = override == .background ? "Open NotchLyrics to resume" : ""
            selection = .init(current: override.title, next: subtitle)
        } else if let track, position >= track.duration {
            status = .finished
            selection = .init(current: "Track ended", next: mode == .spotify ? "Waiting for next track" : "")
            if mode == .local { localPlaying = false }
        } else if let override = lyricsOverride {
            status = override
            selection = .init(current: override.title, next: "")
        } else {
            switch lyrics {
            case .some(.synced(let lines)):
                status = snapshot?.playing == true ? .playing : .paused
                selection = LyricTimeline.select(lines: lines, position: position, offset: offset)
            case .some(.instrumental):
                status = .instrumental
                selection = .init(current: "Instrumental", next: "")
            case .some(.missing):
                status = .noLyrics
                selection = .init(current: "No synced lyrics", next: "")
            case nil:
                status = .loading
                selection = .init(current: "Finding lyrics", next: "")
            }
        }
        let newState = LyricsAttributes.ContentState(title: title, artist: artist, currentLine: selection.current,
                                                   nextLine: selection.next, status: status, source: source)
        if state != newState { state = newState }
        let detail = Date() < noticeUntil ? notice : !playbackMessage.isEmpty ? playbackMessage : lyricsMessage
        if message != detail { message = detail }
    }
}

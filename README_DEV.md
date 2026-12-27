# NotchLyrics 1.2

Native iPhone application, iOS deployment target 26.0, no third-party SDKs or packages.

## Project map
- `App/NotchLyricsApp.swift`, `ContentView.swift`: SwiftUI app, local demo, file import, settings.
- `App/AppModel.swift`: foreground lifecycle, playback clock, cancellation, polling, seek/pause/skip and error states.
- `App/SpotifyAuth.swift`: ASWebAuthenticationSession, S256 PKCE, cryptographically random verifier and state, token refresh.
- `App/Keychain.swift`: per-install access and refresh tokens, device-only Keychain accessibility.
- `App/SpotifyAPI.swift`: read-only official GET /v1/me/player. Ignores ads, episodes and local files. No playback controls or audio.
- `App/LyricsRepository.swift`: LRCLIB lookup, exact metadata validation, fallback search, locally bounded cache.
- `App/Network.swift`: ephemeral URLSession, form encoding, persistent Retry-After gates, error types.
- `App/LiveActivityController.swift`: start/update/end, duplicate prevention, bounded content and stale dates.
- `Shared/LyricsCore.swift`: LRC parser, binary-search lyric selection, playback snapshot, strict catalog matching, original demo.
- `Shared/LyricsAttributes.swift`: ActivityKit data contract and RTL detection. Included in both app and widget targets.
- `Widget/NotchLyricsWidget.swift`: native WidgetKit Live Activity, small CarPlay/Watch layout, Lock Screen and expanded/compact/minimal Dynamic Island layouts.
- `Tests/LyricsTests.swift`: XCTest fixtures and local assertions.
- `App/Info.plist`: Live Activities flag, URL scheme, explicit integration permission gate and LRCLIB identification.
- `App/PrivacyInfo.xcprivacy`: no tracking; required-reason declarations for local defaults and file metadata.

## Sync design
A fresh playback snapshot anchors progress at receipt minus a conservative half-RTT estimate (not Spotify's state-change timestamp). Progress is extrapolated only while playing and while foreground polling is healthy. Every successful poll replaces the anchor, so backward/forward seeks and pauses are corrected. On a track change, in-flight lyric work is cancelled; session and track guards prevent stale results being displayed. Known network failure invalidates the clock. Selection uses binary search and a persisted ±10 second user offset in 250 ms steps.

The lyrics cache lives in Caches with hashed track identities, device file protection, a 250-entry cap, a 30-day successful-entry TTL, and a 20-minute negative-entry TTL. No song lyrics are shipped apart from original example text. Track title, artists, album and duration must match normalized fields with a 2.5-second duration tolerance. An instrumental response is distinct from a missing synced lyric. Strict matching intentionally favors no result over a wrong version.

A Live Activity receives only track metadata and the current/next line, not the full LRC or credentials. ActivityKit updates are deduplicated, have a 15-second stale date, and receive a freshness heartbeat every 10 seconds while the foreground is active. The system may defer or throttle updates. Upon background transition, local tasks stop; a best-effort status update and stale date prevent stale lyrics being represented as live. No background audio, CarPlay app, CarPlay entitlement, private API or push server is included.

## Integration gate and privacy
Spotify + LRCLIB is available in the build, but requests require the user to confirm authorized use in Settings. Spotify Developer Policy restricts integrations with third-party lyrics; the local confirmation is not a grant of approval. Disable integration clears tokens and cached lyrics. An OAuth client ID is public configuration; the app never requests a client secret. Tokens are stored in Keychain with AfterFirstUnlockThisDeviceOnly, never in the widget or cache. Authorized track metadata is transmitted to LRCLIB; no access or refresh tokens leave the Apple device except to the official Spotify token/API endpoints. Disconnect ends local activity and deletes tokens and cached lyrics. There is no analytics or custom server.

## Cloud build
The GitHub Actions workflow builds the physical-device app and WidgetKit extension without code signing, then packages both into an unsigned IPA for personal-device signing. See README_WINDOWS_AR.md. The app defaults to preventing auto-lock during a foreground session, without claiming continuous background execution.

## Validation status
The project and source files were authored and statically checked in a Linux environment. The archive structure, plist/XML/JSON and Xcode project object references can be verified locally. No Swift compiler, Apple SDK, Xcode installation, physical iPhone, Spotify account credentials, or CarPlay vehicle was available. Compilation, tests and device behavior must be validated by opening the Xcode project on Mac.

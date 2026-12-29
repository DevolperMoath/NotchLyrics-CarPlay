import XCTest
@testable import NotchLyrics

final class LyricsTests: XCTestCase {
    func testMultipleTimestampsAndFractions() {
        let lines = LRCParser.parse("[ar:Demo]\n[00:03.5][00:01.250]Hello\n[00:02]مرحبا\n[00:04.00]")
        XCTAssertEqual(lines.map(\.time), [1.25, 2, 3.5, 4])
        XCTAssertEqual(lines.map(\.text), ["Hello", "مرحبا", "Hello", ""])
    }

    func testLRCFileOffset() {
        let lines = LRCParser.parse("[offset:+250]\n[00:01.50]Later")
        XCTAssertEqual(lines.first!.time, 1.25, accuracy: 0.001)
    }

    func testSelectionBeforeStartAndManualOffset() {
        let lines = LRCParser.parse("[00:01.00]First\n[00:03.00]Second\n[00:05.00]")
        XCTAssertEqual(LyricTimeline.select(lines: lines, position: 0, offset: 0),
                       LyricSelection(current: "♪", next: "First"))
        XCTAssertEqual(LyricTimeline.select(lines: lines, position: 0.75, offset: 0.25).current, "First")
        XCTAssertEqual(LyricTimeline.select(lines: lines, position: 3.1, offset: -0.25).current, "First")
        XCTAssertEqual(LyricTimeline.select(lines: lines, position: 5, offset: 0).current, "♪")
        XCTAssertEqual(LyricTimeline.select(lines: lines, position: 2, offset: 0).next, "Second")
        // Backward seeking uses the same binary search, not a forward-only index.
        XCTAssertEqual(LyricTimeline.select(lines: lines, position: 1.5, offset: 0).current, "First")
    }

    func testNoTimedLyricsAndSimultaneousLines() {
        XCTAssertTrue(LRCParser.parse("Metadata only").isEmpty)
        let lines = LRCParser.parse("[00:01]Original\n[00:01]ترجمة")
        XCTAssertEqual(lines, [LyricLine(time: 1, text: "Original · ترجمة")])
    }

    func testPlaybackPositionAndPause() {
        let baseline = Date(timeIntervalSince1970: 100)
        let track = DemoContent.track
        let moving = PlaybackSnapshot(track: track, progress: 5, playing: true, observedAt: baseline)
        let paused = PlaybackSnapshot(track: track, progress: 5, playing: false, observedAt: baseline)
        XCTAssertEqual(moving.position(at: baseline.addingTimeInterval(4)), 9)
        XCTAssertEqual(paused.position(at: baseline.addingTimeInterval(4)), 5)
        XCTAssertEqual(moving.position(at: baseline.addingTimeInterval(100)), track.duration)
    }

    func testStrictCatalogMatch() {
        let track = Track(id: "fixture", title: "Café Lights!", artists: ["Example Artist"],
                          album: "Practice Album", duration: 100, spotifyURL: nil)
        func record(title: String = "Cafe Lights", artist: String = "Example Artist",
                    album: String = "Practice Album", duration: Double = 101) -> LyricsRecord {
            LyricsRecord(id: 1, trackName: title, artistName: artist, albumName: album,
                         duration: duration, instrumental: false, syncedLyrics: "[00:01]Practice")
        }
        XCTAssertTrue(TrackMatcher.matches(record(), track: track))
        XCTAssertFalse(TrackMatcher.matches(record(title: "Different"), track: track))
        XCTAssertFalse(TrackMatcher.matches(record(artist: "Another Artist"), track: track))
        XCTAssertFalse(TrackMatcher.matches(record(album: "Live Album"), track: track))
        XCTAssertFalse(TrackMatcher.matches(record(duration: 104), track: track))
    }

    func testCollaborationMatchesPrimaryArtist() {
        // App Remote reports one artist per track.
        let track = Track(id: "fixture", title: "Lights", artists: ["Example Artist"],
                          album: "Album", duration: 100, spotifyURL: nil)
        func matches(_ artist: String) -> Bool {
            TrackMatcher.matches(LyricsRecord(id: 1, trackName: "Lights", artistName: artist, albumName: "Album",
                duration: 100, instrumental: false, syncedLyrics: nil), track: track)
        }
        for artist in ["Example Artist, Guest", "Example Artist & Guest", "Example Artist feat. Guest",
                       "éxample artist ft Guest", "Example Artist x Guest"] {
            XCTAssertTrue(matches(artist), artist)
        }
        XCTAssertFalse(matches("Example Artists"))
        XCTAssertFalse(matches("Example Artist Tribute Band"))
        XCTAssertFalse(matches("Guest, Example Artist"))
    }

    func testLargeOffsetKeepsEarlyLinesSeparate() {
        let lines = LRCParser.parse("[offset:5000]\n[00:01]One\n[00:03]Two\n[00:07]Three")
        XCTAssertEqual(lines.map(\.text), ["One", "Two", "Three"])
        XCTAssertEqual(LyricTimeline.select(lines: lines, position: 0, offset: 0),
                       LyricSelection(current: "Two", next: "Three"))
    }

    func testEnhancedWordTagsAreRemoved() {
        let lines = LRCParser.parse("[00:01.00]<00:01.00> Hello <00:01.50> world\n[00:03]I <3 you")
        XCTAssertEqual(lines.map(\.text), ["Hello world", "I <3 you"])
    }

    func testIncompleteCatalogRowDoesNotFailSearch() throws {
        let json = #"[{"id":1,"trackName":"A","artistName":"B","albumName":null,"duration":null,"instrumental":false,"syncedLyrics":null},{"id":2,"trackName":"A","artistName":"B","albumName":"C","duration":100,"instrumental":false,"syncedLyrics":"[00:01]Hi"}]"#
        let records = try JSONDecoder().decode([LyricsRecord].self, from: Data(json.utf8))
        XCTAssertEqual(records.map(\.albumName), ["", "C"])
    }

    func testRTLDirectionAndBoundedActivityState() throws {
        XCTAssertTrue(LyricDirection.isRTL("♪ مرحباً"))
        XCTAssertTrue(LyricDirection.isRTL("... بالعربي"))
        XCTAssertFalse(LyricDirection.isRTL("Hello مرحبا"))
        let large = String(repeating: "🌙", count: 4000)
        let state = LyricsAttributes.ContentState(title: large, artist: large, currentLine: large,
            nextLine: large, status: .playing, source: large)
        let bounded = state.bounded()
        XCTAssertTrue(bounded.currentLine.hasSuffix("…"))
        XCTAssertLessThan(try JSONEncoder().encode(bounded).count, 4096)
    }

    func testSpotifyCallbackVariants() {
        let redirect = URL(string: Configuration.redirectURI)!
        func url(_ suffix: String) -> URL { URL(string: Configuration.redirectURI + suffix)! }
        for suffix in ["?access_token=abc", "/?access_token=abc", "#access_token=abc", "/?spotify_version=9#access_token=abc&expires_in=3600"] {
            XCTAssertTrue(SpotifyCallback.isCallback(url(suffix), redirect: redirect), suffix)
            XCTAssertEqual(SpotifyCallback.parse(url(suffix)), .token("abc"), suffix)
        }
        XCTAssertFalse(SpotifyCallback.isCallback(URL(string: "other.app://callback?access_token=abc")!, redirect: redirect))
        XCTAssertFalse(SpotifyCallback.isCallback(url("/other?access_token=abc"), redirect: redirect))
        guard case .failure(let denied) = SpotifyCallback.parse(url("?error=access_denied")) else { return XCTFail() }
        XCTAssertTrue(denied.contains("access_denied"))
        guard case .failure(let code) = SpotifyCallback.parse(url("?code=secret")) else { return XCTFail() }
        XCTAssertTrue(code.contains("code"))
        XCTAssertFalse(code.contains("secret"))
    }

    func testPendingSpotifyLoginExpires() {
        PendingSpotifyLogin.begin(clientID: "client")
        XCTAssertEqual(PendingSpotifyLogin.clientID(), "client")
        XCTAssertNil(PendingSpotifyLogin.clientID(now: Date().addingTimeInterval(601)))
        PendingSpotifyLogin.clear()
        XCTAssertNil(PendingSpotifyLogin.clientID())
    }

    func testOAuthFormEncoding() {
        let body = HTTP.form(["a": "a+b & c", "redirect_uri": Configuration.redirectURI])
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("a=a%2Bb%20%26%20c"))
        XCTAssertTrue(text.contains("redirect_uri=com.moath.notchlyrics.oauth%3A%2F%2Fcallback"))
    }
}

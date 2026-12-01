import XCTest
#if SWIFT_PACKAGE
@testable import AlbumerCore
#endif

final class PlaybackIdentityTests: XCTestCase {
    private let artist = Artist(name: "Fixture Artist", id: "artist")
    private var record: Album {
        Album(id: "record", name: "Full Album", artists: [artist], albumType: "album",
              images: [SpotifyImage(url: URL(string: "https://example.test/album.png")!, width: 640, height: 640)],
              releaseDate: "2021", totalTracks: 10)
    }
    private var single: Album {
        Album(id: "single", name: "Single Release", artists: [artist], albumType: "single",
              images: [SpotifyImage(url: URL(string: "https://example.test/single.png")!, width: 640, height: 640)],
              releaseDate: "2020", totalTracks: 1)
    }
    private var tracks: [AlbumTrack] {
        (1...10).map { AlbumTrack(spotifyID: "song-\($0)", name: "Song \($0)", artists: [artist],
                                  durationMS: 180000, trackNumber: $0, discNumber: 1) }
    }
    private func state(id: String = "song-5", name: String = "Song 5", linked: String? = nil) -> PlaybackSnapshot {
        PlaybackSnapshot(isPlaying: true, item: PlaybackTrack(id: id, name: name, artists: [artist], durationMS: 180500,
            trackNumber: 1, discNumber: 1, album: single, linkedFromID: linked),
            context: PlaybackContext(type: "album", uri: record.albumID.uri))
    }

    func testSingleReleaseInsideAlbumUsesAlbumCoverAndActualTrackPosition() {
        let state = state()
        XCTAssertEqual(PlaybackIdentity.albumID(for: state, contextTracks: tracks), record.albumID)
        XCTAssertEqual(PlaybackIdentity.trackIndex(state.item!, in: tracks, albumID: record.albumID), 4)
        let toast = TrackAnnouncement(state: state, album: record, tracks: tracks)
        XCTAssertEqual(toast?.album, record)
        XCTAssertEqual(toast?.albumID, record.albumID)
        XCTAssertEqual(toast?.artworkURL, record.artwork)
        XCTAssertEqual(toast?.counter, "5/10")
        let dock = DockPlaybackInfo(playback: state, album: record, tracks: tracks, connected: true, busy: false)
        XCTAssertEqual(dock.album, record.name)
        XCTAssertEqual(dock.year, 2021)
        XCTAssertEqual(dock.counter, "5/10")
    }

    func testRelinkingUsesOriginalIdentifierBeforeTrackNumber() {
        let state = state(id: "market-relinked", name: "Different localized title", linked: "song-5")
        XCTAssertEqual(PlaybackIdentity.trackIndex(state.item!, in: tracks, albumID: record.albumID), 4)
        XCTAssertEqual(TrackAnnouncement(state: state, album: record, tracks: tracks)?.counter, "5/10")
    }

    func testDifferentReleaseIdentifiersRequireUniqueMetadataMatch() {
        let item = state(id: "single-edition").item!
        XCTAssertEqual(PlaybackIdentity.trackIndex(item, in: tracks, albumID: record.albumID), 4)
        var ambiguous = tracks
        ambiguous.append(AlbumTrack(spotifyID: "duplicate", name: "Song 5", artists: [artist], durationMS: 180500, trackNumber: 11, discNumber: 1))
        XCTAssertNil(PlaybackIdentity.trackIndex(item, in: ambiguous, albumID: record.albumID))
        let unrelated = state(id: "different", name: "Unrelated Song")
        XCTAssertEqual(PlaybackIdentity.albumID(for: unrelated, contextTracks: tracks), single.albumID)
    }

    func testVisualiserReleaseMatchesAlbumTrackAndTimeline() throws {
        var state = state(id: "visualiser-single", name: "Song 5 - Visualiser")
        state.progressMS = 42000
        XCTAssertEqual(PlaybackIdentity.trackIndex(state.item!, in: tracks, albumID: record.albumID), 4)
        XCTAssertEqual(PlaybackIdentity.albumID(for: state, contextTracks: tracks), record.albumID)
        XCTAssertEqual(TrackAnnouncement(state: state, album: record, tracks: tracks)?.counter, "5/10")
        let dock = DockPlaybackInfo(playback: state, album: record, tracks: tracks, connected: true, busy: false)
        XCTAssertEqual(dock.album, record.name)
        XCTAssertEqual(dock.counter, "5/10")
        let timeline = try XCTUnwrap(AlbumTimeline(tracks: tracks, expectedTrackCount: 10))
        XCTAssertEqual(timeline.positionMS(for: state, albumID: record.albumID, at: state.receivedAt), 762000)
    }

    func testVisualiserSuffixVariantsAreMatchedInEitherRelease() {
        for name in ["Song 5 - Visualiser", "Song 5 (Visualizer)", "Song 5 [Visualiser]",
                     "  SONG 5 – Official Visualizer  ", "Song 5 — Visualiser"] {
            let item = state(id: "visualiser-single", name: name).item!
            XCTAssertEqual(PlaybackIdentity.trackIndex(item, in: tracks, albumID: record.albumID), 4, name)
            let alternate = AlbumTrack(spotifyID: "album-visualiser", name: name, artists: [artist],
                                       durationMS: 180000, trackNumber: 5, discNumber: 1)
            XCTAssertEqual(PlaybackIdentity.trackIndex(state(id: "single-edition").item!, in: [alternate],
                                                       albumID: record.albumID), 0, name)
        }
    }

    func testVisualiserMatchStillRequiresArtistsDurationAndUniqueCandidate() {
        let item = state(id: "visualiser-single", name: "Song 5 - Visualiser").item!
        for (artists, duration) in [([artist], 183000), ([artist], 0), ([], 180000),
                                    ([Artist(name: "Other Artist")], 180000),
                                    ([artist, Artist(name: "Guest")], 180000)] {
            let candidate = AlbumTrack(spotifyID: "candidate", name: "Song 5", artists: artists,
                                       durationMS: duration, trackNumber: 1, discNumber: 1)
            XCTAssertNil(PlaybackIdentity.trackIndex(item, in: [candidate], albumID: record.albumID))
        }
        let duplicate = AlbumTrack(spotifyID: "duplicate", name: "Song 5 (Visualizer)", artists: [artist],
                                   durationMS: 180000, trackNumber: 11, discNumber: 1)
        XCTAssertNil(PlaybackIdentity.trackIndex(item, in: tracks + [duplicate], albumID: record.albumID))
        XCTAssertEqual(PlaybackIdentity.albumID(for: state(id: "visualiser-single", name: item.name),
                                                contextTracks: tracks + [duplicate]), single.albumID)
    }

    func testExactTitleWinsBeforeVisualiserFallback() {
        let exact = AlbumTrack(spotifyID: "album-visualiser", name: "Song 5 - Visualiser", artists: [artist],
                               durationMS: 180000, trackNumber: 11, discNumber: 1)
        let item = state(id: "visualiser-single", name: exact.name).item!
        XCTAssertEqual(PlaybackIdentity.trackIndex(item, in: tracks + [exact], albumID: record.albumID), 10)
    }

    func testRecordingVersionsAndMeaningfulTitlePartsRemainDistinct() {
        for name in ["Song 5 - Live", "Song 5 (Remix)", "Song 5 - Acoustic", "Song 5 (Radio Edit)",
                     "Song 5 - Remastered", "Song 5 (Instrumental)", "Song 5 - Sped Up",
                     "Song 5 - Live Visualiser", "Song 5 (Live) - Visualiser", "Song 5 - Visualiser Remix",
                     "Song 5 (Part II)", "Song 5 - Visualiser Theme"] {
            let state = state(id: "other-version", name: name)
            XCTAssertNil(PlaybackIdentity.trackIndex(state.item!, in: tracks, albumID: record.albumID), name)
            XCTAssertEqual(PlaybackIdentity.albumID(for: state, contextTracks: tracks), single.albumID, name)
        }
    }

    func testVisualiserSingleWithoutAlbumContextDoesNotBecomeBrowsedAlbum() {
        for context in [nil, PlaybackContext(type: "playlist", uri: "spotify:playlist:mix"),
                        PlaybackContext(type: "album", uri: single.albumID.uri)] {
            var state = state(id: "visualiser-single", name: "Song 5 - Visualiser")
            state.context = context
            XCTAssertEqual(PlaybackIdentity.albumID(for: state), single.albumID)
            XCTAssertEqual(TrackAnnouncement(state: state, album: single, tracks: [])?.counter, "1/1")
            let timeline = AlbumTimeline(tracks: tracks, expectedTrackCount: 10)
            state.progressMS = 42000
            XCTAssertNil(timeline?.positionMS(for: state, albumID: record.albumID))
        }
    }

    func testUnknownContextDoesNotBorrowSingleCoverOrTrackOne() {
        let toast = TrackAnnouncement(state: state(), album: nil, tracks: [])
        XCTAssertEqual(toast?.albumID, record.albumID)
        XCTAssertNil(toast?.artworkURL)
        XCTAssertNil(toast?.position)
        XCTAssertNil(toast?.total)
    }

    func testPlaylistSingleRemainsItsOwnRelease() {
        var state = state()
        state.context = PlaybackContext(type: "playlist", uri: "spotify:playlist:mix")
        XCTAssertEqual(PlaybackIdentity.albumID(for: state), single.albumID)
        let toast = TrackAnnouncement(state: state, album: single, tracks: [])
        XCTAssertEqual(toast?.counter, "1/1")
        XCTAssertEqual(toast?.artworkURL, single.artwork)
    }

    func testExactIdentifierWinsOverEarlierRowWithSameDiscPosition() {
        let item = PlaybackTrack(id: "song-5", name: "Song 5", artists: [artist], durationMS: 180000,
                                 trackNumber: 1, discNumber: 1, album: record)
        XCTAssertEqual(PlaybackIdentity.trackIndex(item, in: tracks, albumID: record.albumID), 4)
    }

    func testLinkedFromDecodesInBothEndpoints() throws {
        let base = #"{"id":"replacement","name":"Song","artists":[],"duration_ms":180000,"track_number":1,"disc_number":1,"linked_from":{"id":"original"}}"#
        let data = Data(base.utf8)
        XCTAssertEqual(try JSONDecoder().decode(PlaybackTrack.self, from: data).linkedFromID, "original")
        XCTAssertEqual(try JSONDecoder().decode(AlbumTrack.self, from: data).linkedFromID, "original")
    }
}

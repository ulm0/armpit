import XCTest
@testable import Armpit

// One malformed element must not take the whole server list with it.
@MainActor final class DecodeRobustnessTests: XCTestCase {
    func testABadSongIsSkippedNotFatal() throws {
        let json = #"{"id":"al1","name":"R - Single","song":[{"id":"s1","title":"Luz"},{"id":"s2"},{"id":"s3","title":"Indonesia"}]}"#
        let a = try JSONDecoder().decode(AlbumDTO.self, from: Data(json.utf8))
        XCTAssertEqual(a.song?.map(\.id), ["s1", "s3"])
    }
    func testAllBadListFailsLoudly() {
        // a schema change (numeric ids) breaks EVERY element: that must be an error, not "no songs"
        let json = #"{"id":"al1","name":"n","song":[{"id":1,"title":"a"},{"id":2,"title":"b"}]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(AlbumDTO.self, from: Data(json.utf8)))
    }
    func testEmptyListIsJustEmpty() throws {
        let a = try JSONDecoder().decode(AlbumDTO.self, from: Data(#"{"id":"a","name":"n","song":[]}"#.utf8))
        XCTAssertEqual(a.song?.count, 0)
    }
    func testMissingOrNullListStaysNil() throws {
        XCTAssertNil(try JSONDecoder().decode(AlbumDTO.self, from: Data(#"{"id":"a","name":"n"}"#.utf8)).song)
        XCTAssertNil(try JSONDecoder().decode(AlbumDTO.self, from: Data(#"{"id":"a","name":"n","song":null}"#.utf8)).song)
    }
    func testUntitledEpisodeKeepsTheChannel() throws {
        let json = #"{"id":"c","title":"Pod","episode":[{"id":"e1"},{"id":"e2","title":"Two"}]}"#
        let c = try JSONDecoder().decode(PodcastChannelDTO.self, from: Data(json.utf8))
        XCTAssertEqual(c.episode?.count, 2)
        XCTAssertNil(c.episode?.first?.title)
    }
    func testRoundTripsThroughEncode() throws {
        let a = try JSONDecoder().decode(AlbumDTO.self, from: Data(#"{"id":"a","name":"n","song":[{"id":"s","title":"t"}]}"#.utf8))
        let b = try JSONDecoder().decode(AlbumDTO.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(b.song?.map(\.id), ["s"])
    }
}

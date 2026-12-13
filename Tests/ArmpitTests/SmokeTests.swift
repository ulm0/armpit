import XCTest
import SwiftUI
import UIKit
@testable import Armpit

final class SmokeTests: XCTestCase {
    @MainActor func testColorHexParses() {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(UIColor(Color(hex: "#ff5500")).getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertEqual(Double(r), 1.0, accuracy: 0.01)
        XCTAssertEqual(Double(g), 0x55 / 255.0, accuracy: 0.01)
        XCTAssertEqual(Double(b), 0.0, accuracy: 0.01)
        XCTAssertEqual(Double(a), 1.0, accuracy: 0.01)
    }

    @MainActor func testColorHexParsesAlpha() {
        // 8-digit form carries alpha in the low byte
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(UIColor(Color(hex: "#ff550080")).getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertEqual(Double(a), 0x80 / 255.0, accuracy: 0.01)
    }
}

final class MultiServerTests: XCTestCase {
    @MainActor func testAllURLsFallsBackToPrimary() {
        var s = Server(id: "a", name: "a", url: "https://x", username: "u", token: "t", salt: "s")
        XCTAssertEqual(s.allURLs, ["https://x"])
        s.urls = ["https://x", "https://y"]
        XCTAssertEqual(s.allURLs, ["https://x", "https://y"])
        s.urls = [] // empty mirror list must never yield an empty candidate set
        XCTAssertEqual(s.allURLs, ["https://x"])
    }

    @MainActor func testOldServerRecordDecodesWithoutUrls() throws {
        let json = #"{"id":"https://x","name":"x","url":"https://x","username":"u","token":"","salt":""}"#
        let s = try JSONDecoder().decode(Server.self, from: Data(json.utf8))
        XCTAssertNil(s.urls)
        XCTAssertEqual(s.allURLs, ["https://x"])
    }

    @MainActor func testOfflineItemServerScope() {
        func item(_ sid: String?) -> OfflineItem {
            OfflineItem(id: "1", title: "", artist: "", sec: 0, coverArt: nil, color: "#000000",
                        path: "/x/1.mp3", size: 0, fmt: nil, bitRate: nil, sampleRate: nil, rgDb: nil, serverId: sid)
        }
        XCTAssertTrue(item(nil).belongs(to: "A"))   // legacy downloads stay visible everywhere
        XCTAssertTrue(item("A").belongs(to: "A"))
        XCTAssertFalse(item("A").belongs(to: "B"))  // foreign server: hidden, not deleted
    }

    @MainActor func testPersistedStateCarriesServersAndPlaylistExtras() throws {
        var p = PersistedState()
        p.servers = [Server(id: "a", name: "A", url: "https://a", username: "u", token: "", salt: "", urls: ["https://a", "https://b"])]
        p.playlistTint = ["pl1": "#ff5500"]
        p.playlistSort = ["pl1": "artist"]
        p.smartServerIds = ["https://a|Mix": "nsp:42"]
        let back = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.servers?.first?.urls, ["https://a", "https://b"])
        XCTAssertEqual(back.playlistTint?["pl1"], "#ff5500")
        XCTAssertEqual(back.playlistSort?["pl1"], "artist")
        XCTAssertEqual(back.smartServerIds?["https://a|Mix"], "nsp:42")
    }
}

final class PlaylistSortTests: XCTestCase {
    private func t(_ id: String, _ title: String, _ artist: String, created: String = "", played: String = "") -> UTrack {
        UTrack(id: id, n: 1, title: title, dur: "", sec: 0, star: false, color: "#000000", coverArt: nil, artist: artist,
               albumId: nil, artistId: nil, fmt: nil, bitRate: nil, sampleRate: nil, rgDb: nil, created: created, played: played)
    }

    @MainActor func testSortKeepsOrderByDefault() {
        let arr = [t("1", "b", "Z"), t("2", "a", "A")]
        XCTAssertEqual(sortPlaylistTracks(arr, "order").map(\.t.id), ["1", "2"])
        XCTAssertEqual(sortPlaylistTracks(arr, "title").map(\.t.id), ["2", "1"])
        XCTAssertEqual(sortPlaylistTracks(arr, "artist").map(\.t.id), ["2", "1"])
    }

    @MainActor func testDateSortsNewestFirstAndNeverPlayedLast() {
        let arr = [t("old", "x", "x", created: "2020-01-01T00:00:00Z", played: ""),
                   t("new", "y", "y", created: "2024-06-01T00:00:00Z", played: "2024-06-02T00:00:00Z")]
        XCTAssertEqual(sortPlaylistTracks(arr, "added").map(\.t.id), ["new", "old"])
        XCTAssertEqual(sortPlaylistTracks(arr, "played").map(\.t.id), ["new", "old"]) // "" sinks last
    }

    @MainActor func testSortCarriesOriginalIndicesForDuplicateEntries() {
        // playlist [A, B, A]: the second A keeps original index 2 — positional server removal
        let arr = [t("A", "same", "same"), t("B", "other", "other"), t("A", "same", "same")]
        let sorted = sortPlaylistTracks(arr, "title")
        XCTAssertEqual(sorted.filter { $0.t.id == "A" }.map(\.orig).sorted(), [0, 2])
    }
}

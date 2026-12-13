import XCTest
@testable import Armpit

// Runnable checks for the cache-safety helpers: filesystem-safe ids (server-controlled values must
// not escape the cache dirs) and content-type validation (HTTP-200 error bodies must not be
// recorded as audio/art).
final class CacheSafetyTests: XCTestCase {
    func testFsSafeNeutralizesTraversal() {
        XCTAssertFalse(fsSafe("../../etc/passwd").contains("/"))
        XCTAssertFalse(fsSafe("a/b").contains("/"))
        XCTAssertFalse(fsSafe("..").contains("."))
    }

    func testFsSafeKeepsTypicalIds() {
        for id in ["al-123", "8f4e02f1", "track_9", "AbC09-_"] {
            XCTAssertEqual(fsSafe(id), id)
        }
    }

    func testFsSafeRoundTrips() {
        for id in ["../../x", "a/b c", " günther", "id.with.dots", "plain123"] {
            XCTAssertEqual(fsUnsafe(fsSafe(id)), id)
        }
    }

    // Navidrome 0.64 ids: an album and its tracks share the art's content hash, and an id gains that
    // hash once the server resolves the art — all of those must land on one cache file
    func testArtCacheKeyUsesContentHash() {
        XCTAssertEqual(artCacheKey("al-4bSidxNW9ARgQpz4qMZ5oG_38d1ab1ee8570d9d"), "38d1ab1ee8570d9d")
        XCTAssertEqual(artCacheKey("mf-3GcByV5VPo1ysqacpsEBZv_38d1ab1ee8570d9d"), "38d1ab1ee8570d9d")
        XCTAssertEqual(artCacheKey("al-4bSidxNW9ARgQpz4qMZ5oG"), "al-4bSidxNW9ARgQpz4qMZ5oG")      // unresolved
        XCTAssertEqual(artCacheKey("al-6dGMsiesuYw9lti9yGIGWY_640a9396"), "al-6dGMsiesuYw9lti9yGIGWY_640a9396") // legacy timestamp
        XCTAssertEqual(artCacheKey("al-x_38D1AB1EE8570D9D"), "al-x_38D1AB1EE8570D9D")              // not the lowercase hash shape
        XCTAssertEqual(artCacheKey("8f4e02f1"), "8f4e02f1")                                          // plain Subsonic id
        XCTAssertEqual(artCacheKey("38d1ab1ee8570d9d@1200"), "38d1ab1ee8570d9d@1200")                // hi-res tier file: hydrate keeps it
    }

    // covers decode at the drawn size, bucketed so nearby sizes share one decode; NSCache cost is bytes
    func testArtDecodeBucketAndCost() {
        XCTAssertEqual(ArtMem.bucket(38, scale: 3), 160)    // row thumb, 114px
        XCTAssertEqual(ArtMem.bucket(80, scale: 2), 160)    // exactly on the edge
        XCTAssertEqual(ArtMem.bucket(150, scale: 2), 512)   // grid tile
        XCTAssertEqual(ArtMem.bucket(236, scale: 3), 1200)  // phone player cover, 708px
        XCTAssertEqual(ArtMem.bucket(800, scale: 3), 1200)  // past the largest: capped
        XCTAssertEqual(ArtMem.cost(width: 512, height: 512), 1_048_576)
    }

    @MainActor func testLooksLikeAudio() {
        XCTAssertTrue(AudioCache.looksLikeAudio(nil))                      // no header → trust the request
        XCTAssertTrue(AudioCache.looksLikeAudio("audio/flac"))
        XCTAssertTrue(AudioCache.looksLikeAudio("audio/mpeg"))
        XCTAssertTrue(AudioCache.looksLikeAudio("application/octet-stream"))
        XCTAssertFalse(AudioCache.looksLikeAudio("text/html"))             // captive portal
        XCTAssertFalse(AudioCache.looksLikeAudio("application/json"))      // Subsonic error envelope
        XCTAssertFalse(AudioCache.looksLikeAudio("text/xml"))
    }

    @MainActor func testLooksLikeImage() {
        XCTAssertTrue(ArtCache.looksLikeImage(nil))
        XCTAssertTrue(ArtCache.looksLikeImage("image/jpeg"))
        XCTAssertFalse(ArtCache.looksLikeImage("text/html"))
        XCTAssertFalse(ArtCache.looksLikeImage("application/json"))
    }

    @MainActor func testExtSanitizesServerSuffix() {
        XCTAssertEqual(AudioCache.ext(mime: "audio/flac", fallback: nil), "flac")
        XCTAssertEqual(AudioCache.ext(mime: nil, fallback: "mp3"), "mp3")
        XCTAssertEqual(AudioCache.ext(mime: nil, fallback: nil), "mp3")
        XCTAssertFalse(AudioCache.ext(mime: nil, fallback: "../evil").contains("/"))
    }
}

import XCTest
@testable import Armpit

// The player's signal card showed the source file (FLAC) while an MP3 transcode played, so users
// couldn't tell their quality setting was applied. deliveredFormat() names what actually plays.
@MainActor final class DeliveredFormatTests: XCTestCase {
    private func with(fmt: String?, bitRate: Int?, wifi: StreamCtx, cellular: StreamCtx? = nil, _ check: () -> Void) {
        let m = AppModel.shared
        let saved = (m.queue, m.queueIndex, m.npOverride, m.stream)
        defer { m.queue = saved.0; m.queueIndex = saved.1; m.npOverride = saved.2; m.stream = saved.3 }
        m.queue = [QTrack(id: "df-\(UUID().uuidString)", title: "t", artist: "", sec: 60, dur: "1:00", color: "#000000",
                          coverArt: nil, star: false, albumId: nil, artistId: nil, fmt: fmt, bitRate: bitRate,
                          sampleRate: 44100, rgDb: nil)]
        m.queueIndex = 0; m.npOverride = nil
        m.stream.wifi = wifi; m.stream.cellular = cellular ?? wifi
        check()
    }

    func testOriginalPlaysUntouched() {
        with(fmt: "flac", bitRate: 1011, wifi: StreamCtx(fmt: .original, rate: "nolimit")) {
            XCTAssertNil(deliveredFormat(AppModel.shared))
        }
    }

    func testMp3TranscodeIsNamed() {
        with(fmt: "flac", bitRate: 1011, wifi: StreamCtx(fmt: .mp3, rate: "192")) {
            XCTAssertEqual(deliveredFormat(AppModel.shared), "MP3 · 192k")
        }
        with(fmt: "flac", bitRate: 1011, wifi: StreamCtx(fmt: .mp3, rate: "nolimit")) {
            XCTAssertEqual(deliveredFormat(AppModel.shared), "MP3")
        }
    }

    func testMp3SourceUnderTheCapIsNotATranscode() {
        with(fmt: "mp3", bitRate: 128, wifi: StreamCtx(fmt: .mp3, rate: "192")) {
            XCTAssertNil(deliveredFormat(AppModel.shared))
        }
        with(fmt: "mp3", bitRate: 320, wifi: StreamCtx(fmt: .mp3, rate: "192")) {
            XCTAssertEqual(deliveredFormat(AppModel.shared), "MP3 · 192k")
        }
    }

    func testServerPicksOnlyWhenOverTheCap() {
        with(fmt: "flac", bitRate: 1011, wifi: StreamCtx(fmt: .server, rate: "256")) {
            XCTAssertEqual(deliveredFormat(AppModel.shared), "≤ 256k")
        }
        with(fmt: "flac", bitRate: 1011, wifi: StreamCtx(fmt: .server, rate: "nolimit")) {
            XCTAssertNil(deliveredFormat(AppModel.shared))
        }
    }

    func testRadioAndUnknownSourceShowNothing() {
        with(fmt: nil, bitRate: nil, wifi: StreamCtx(fmt: .mp3, rate: "192")) {
            XCTAssertNil(deliveredFormat(AppModel.shared))
        }
    }
}

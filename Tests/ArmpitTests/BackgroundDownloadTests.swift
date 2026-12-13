import XCTest
@testable import Armpit

// Background downloads: what a task is for travels in taskDescription, and filing the payload keeps
// every guard the foreground path had (server switch, HTTP error, Subsonic error body).
@MainActor final class BackgroundDownloadTests: XCTestCase {
    private let t = QTrack(id: "bg-\(UUID().uuidString)", title: "Luz", artist: "RUBIO", sec: 200, dur: "3:20", color: "#000000",
                           coverArt: nil, star: false, albumId: nil, artistId: nil, fmt: "flac", bitRate: nil, sampleRate: nil, rgDb: nil)
    private func staged(_ bytes: String = "fLaC....") throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("dl-test-\(UUID().uuidString)")
        try Data(bytes.utf8).write(to: u); return u
    }
    private func resp(_ code: Int, _ mime: String) -> URLResponse {
        HTTPURLResponse(url: URL(string: "https://x/rest/download")!, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": mime])!
    }
    override func tearDown() { Downloads.removeOffline(t.id); super.tearDown() }

    func testJobSurvivesTheTaskDescriptionRoundTrip() {
        let j = DownloadJob(track: t, serverId: "srv")
        let back = DownloadJob.decode(j.encoded)
        XCTAssertEqual(back?.track.id, t.id); XCTAssertEqual(back?.serverId, "srv")
        XCTAssertNil(DownloadJob.decode("not json"))
    }

    func testGoodPayloadIsFiled() throws {
        let job = DownloadJob(track: t, serverId: AppModel.shared.server?.id)
        XCTAssertTrue(Downloads.finish(job, file: try staged(), response: resp(200, "audio/flac")))
        XCTAssertNotNil(Downloads.offlinePath(t.id))
        XCTAssertTrue(Downloads.offlinePath(t.id)!.hasSuffix(".flac"))
    }

    func testALandedDownloadIsPersistedImmediately() throws {
        // the system suspends the app right after the completion handler: no 0.3s debounce
        let saved = Persistence.defaults
        let suite = UserDefaults(suiteName: "armpit-bg-persist")!; suite.removePersistentDomain(forName: "armpit-bg-persist")
        Persistence.defaults = suite; defer { Persistence.defaults = saved; Downloads.appActive = { true } }
        Downloads.appActive = { false } // landed while the app is in the background
        let job = DownloadJob(track: t, serverId: AppModel.shared.server?.id)
        Downloads.landed(taskId: -1, desc: job.encoded, file: try staged(), response: resp(200, "audio/flac"))
        let data = try XCTUnwrap(suite.data(forKey: Persistence.key))
        XCTAssertNotNil(try JSONDecoder().decode(PersistedState.self, from: data).offline?[t.id])
    }

    func testInTheForegroundTheDebouncedSaveIsUsed() throws {
        let saved = Persistence.defaults
        let suite = UserDefaults(suiteName: "armpit-bg-persist-fg")!; suite.removePersistentDomain(forName: "armpit-bg-persist-fg")
        Persistence.defaults = suite; defer { Persistence.defaults = saved; Downloads.appActive = { true } }
        Downloads.appActive = { true }
        let job = DownloadJob(track: t, serverId: AppModel.shared.server?.id)
        Downloads.landed(taskId: -1, desc: job.encoded, file: try staged(), response: resp(200, "audio/flac"))
        XCTAssertNil(suite.data(forKey: Persistence.key), "no synchronous full encode per track in a foreground batch")
        XCTAssertNotNil(AppModel.shared.offline[t.id])
    }

    func testPayloadForAnotherServerIsDropped() throws {
        let job = DownloadJob(track: t, serverId: "some-other-server")
        XCTAssertFalse(Downloads.finish(job, file: try staged(), response: resp(200, "audio/flac")))
        XCTAssertNil(AppModel.shared.offline[t.id])
    }

    func testSubsonicErrorBodyIsNotRecordedAsAudio() throws {
        let job = DownloadJob(track: t, serverId: AppModel.shared.server?.id)
        XCTAssertFalse(Downloads.finish(job, file: try staged(#"{"subsonic-response":{"status":"failed"}}"#), response: resp(200, "application/json")))
        XCTAssertFalse(Downloads.finish(job, file: try staged(), response: resp(404, "audio/flac")))
        XCTAssertNil(AppModel.shared.offline[t.id])
    }
}

/// End to end through the real background URLSession. Needs a local stub answering audio on
/// 127.0.0.1:4561 (any path → 200 audio/flac); skipped when none is running.
@MainActor final class BackgroundDownloadE2ETests: XCTestCase {
    func testDownloadLandsThroughTheBackgroundSession() async throws {
        let probe = URLSession(configuration: .ephemeral)
        guard (try? await probe.data(from: URL(string: "http://127.0.0.1:4561/ping")!)) != nil else {
            throw XCTSkip("no local audio stub on :4561")
        }
        let m = AppModel.shared
        let saved = (m.server, activeClient)
        let srv = Server(id: "stub", name: "stub", url: "http://127.0.0.1:4561", username: "u", token: "t", salt: "s")
        m.server = srv; setActiveClient(srv)
        defer { m.server = saved.0; activeClient = saved.1 }
        let t = QTrack(id: "e2e-\(UUID().uuidString)", title: "t", artist: "a", sec: 1, dur: "0:01", color: "#000000",
                       coverArt: nil, star: false, albumId: nil, artistId: nil, fmt: "flac", bitRate: nil, sampleRate: nil, rgDb: nil)
        defer { Downloads.removeOffline(t.id) }
        // bounded: a stalled transfer daemon must fail the test, not hang CI
        let done = expectation(description: "download lands")
        var ok = false
        Task { ok = await Downloads.downloadTrack(t); done.fulfill() }
        await fulfillment(of: [done], timeout: 30)
        XCTAssertTrue(ok)
        let path = try XCTUnwrap(Downloads.offlinePath(t.id))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)).prefix(4), Data("fLaC".utf8))
        XCTAssertEqual(m.offline[t.id]?.serverId, "stub")
    }
}

/// A server switch cancels transfers queued for any other server (they'd be dropped on landing).
@MainActor final class BackgroundDownloadCancelTests: XCTestCase {
    func testTasksForOtherServersAreCancelledOnSwitch() async throws {
        let session = BGDownloads.shared.session!
        func task(_ sid: String) -> URLSessionDownloadTask {
            let t = session.downloadTask(with: URL(string: "http://127.0.0.1:9/never")!) // unreachable: stays queued
            t.taskDescription = DownloadJob(track: QTrack(id: "c-\(sid)", title: "", artist: "", sec: 0, dur: "", color: "",
                coverArt: nil, star: false, albumId: nil, artistId: nil, fmt: nil, bitRate: nil, sampleRate: nil, rgDb: nil), serverId: sid).encoded
            return t // not resumed: a suspended task is still listed by allTasks
        }
        let keep = task("new"), drop = task("old")
        let m = AppModel.shared, saved = m.server
        defer { keep.cancel(); drop.cancel(); m.server = saved }
        Downloads.cancelTasks()
        // the switch lands after the call (A→B→A races): what counts is the server at cancel time
        m.server = Server(id: "new", name: "n", url: "https://n", username: "u", token: "t", salt: "s")
        for _ in 0..<100 where drop.state != .canceling && drop.state != .completed { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(drop.state == .canceling || drop.state == .completed, "other server's task cancelled")
        XCTAssertEqual(keep.state, .suspended, "the new server's task is left alone")
    }
}

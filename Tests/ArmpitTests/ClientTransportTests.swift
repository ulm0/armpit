import XCTest
@testable import Armpit

/// Answers every request from `handler`; records what was asked.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, String)) = { _ in (200, "") }
    nonisolated(unsafe) static var seen: [(req: URLRequest, body: String)] = []
    nonisolated(unsafe) static var delay: TimeInterval = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = ""
        if let s = request.httpBodyStream { // URLSession hands the body over as a stream
            s.open(); var buf = [UInt8](repeating: 0, count: 65536); let n = s.read(&buf, maxLength: buf.count); s.close()
            body = String(decoding: buf.prefix(max(0, n)), as: UTF8.self)
        }
        StubProtocol.seen.append((request, body))
        let (code, text) = StubProtocol.handler(request)
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        let answer = { [self] in
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        if StubProtocol.delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + StubProtocol.delay, execute: answer) } else { answer() }
    }
    override func stopLoading() {}
}

@MainActor final class ClientTransportTests: XCTestCase {
    private let ok = #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#
    private func client(_ urls: [String]) -> SubsonicClient {
        let c = SubsonicClient(Server(id: "x", name: "x", url: urls[0], username: "u", token: "t", salt: "s", urls: urls))
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubProtocol.self]
        c.session = URLSession(configuration: cfg)
        return c
    }
    override func setUp() { super.setUp(); StubProtocol.seen = []; StubProtocol.delay = 0; serverExtensions = [] }
    override func tearDown() { serverExtensions = []; StubProtocol.delay = 0; activeClient = nil; super.tearDown() }

    func testProbeAnswerFromASwitchedAwayServerIsDropped() async throws {
        let old = client(["https://old"])
        StubProtocol.handler = { _ in (200, #"{"subsonic-response":{"status":"ok","openSubsonicExtensions":[{"name":"formPost","versions":[1]}]}}"#) }
        StubProtocol.delay = 0.05
        activeClient = old
        AppModel().probeCaps()
        activeClient = client(["https://new"]) // user switched before the probe answered
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(serverExtensions.isEmpty, "the old server's extensions must not land on the new one")
    }

    func testPlusAndSemicolonAreEncoded() {
        let q = client(["https://a"]).query([.init(name: "query", value: "C++; live")]) ?? ""
        XCTAssertTrue(q.contains("query=C%2B%2B%3B%20live"), q)
    }

    func testFailsOverOn5xxAndSticksToTheWinner() async throws {
        let c = client(["https://a", "https://b"])
        StubProtocol.handler = { $0.url!.host == "a" ? (502, "Bad Gateway") : (200, self.ok) }
        try await c.ping()
        XCTAssertEqual(c.basesInOrder.first, "https://b")
        c.resetMirror() // network path changed
        XCTAssertEqual(c.basesInOrder.first, "https://a")
    }

    func testProxyPageFailsOverThenNamesTheProblem() async {
        let c = client(["https://a", "https://b"])
        StubProtocol.handler = { _ in (200, "<html>Sign in to your proxy</html>") }
        do { try await c.ping(); XCTFail("an HTML page is not a Subsonic response") }
        catch { XCTAssertEqual(error.localizedDescription, SubsonicClient.notSubsonic.localizedDescription) }
        XCTAssertEqual(StubProtocol.seen.count, 2, "both mirrors tried")
    }

    func testClientErrorDoesNotFailOver() async {
        let c = client(["https://a", "https://b"])
        StubProtocol.handler = { _ in (404, "nope") }
        do { try await c.ping(); XCTFail() } catch {}
        XCTAssertEqual(StubProtocol.seen.count, 1, "the server answered — a mirror would repeat it")
    }

    func testLongListsPostAsAFormWhenTheServerSupportsIt() async throws {
        let c = client(["https://a"])
        StubProtocol.handler = { _ in (200, self.ok) }
        serverExtensions = ["formPost"]
        try await c.savePlayQueue(["1", "2"], current: "2", positionMs: 5)
        let r = try XCTUnwrap(StubProtocol.seen.last)
        XCTAssertEqual(r.req.httpMethod, "POST")
        XCTAssertNil(r.req.url?.query, "nothing in the URL: no 414, no credential in proxy logs")
        XCTAssertTrue(r.body.contains("id=1&id=2&current=2&position=5"), r.body)

        serverExtensions = [] // classic server: GET as before
        try await c.savePlayQueue(["1"], current: nil, positionMs: 0)
        XCTAssertEqual(StubProtocol.seen.last?.req.httpMethod, "GET")
    }

    func testServerURLIsCleaned() {
        XCTAssertEqual(AppModel.cleanServerURL(" music.example.com/ \n"), "https://music.example.com")
        XCTAssertEqual(AppModel.cleanServerURL("http://10.0.0.2:4533//"), "http://10.0.0.2:4533")
        XCTAssertEqual(AppModel.cleanServerURL("  "), "")
    }
}

// Non-idempotent calls (create/add/scan/scrobble) must not run twice: no failover once the
// request may have reached a server (5xx, odd body, timeout) — only on pre-send errors.
@MainActor final class IdempotentFailoverTests: XCTestCase {
    private func client(_ urls: [String]) -> SubsonicClient {
        let c = SubsonicClient(Server(id: "x", name: "x", url: urls[0], username: "u", token: "t", salt: "s", urls: urls))
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubProtocol.self]
        c.session = URLSession(configuration: cfg)
        return c
    }
    override func setUp() { super.setUp(); StubProtocol.seen = [] }

    func testCreateIsNotRetriedOnAnotherMirrorAfterA502() async {
        let c = client(["https://a", "https://b"])
        StubProtocol.handler = { $0.url!.host == "a" ? (502, "Bad Gateway") : (200, #"{"subsonic-response":{"status":"ok","playlist":{"id":"p","name":"n"}}}"#) }
        do { _ = try await c.createPlaylist("Mix"); XCTFail("must surface the 502, not create on b") } catch {}
        XCTAssertEqual(StubProtocol.seen.count, 1)
    }
    func testScrobbleSubmissionIsNotRetriedButNowPlayingIs() async throws {
        let c = client(["https://a", "https://b"])
        StubProtocol.handler = { $0.url!.host == "a" ? (503, "") : (200, #"{"subsonic-response":{"status":"ok"}}"#) }
        do { try await c.scrobble("s", submission: true); XCTFail() } catch {}
        XCTAssertEqual(StubProtocol.seen.count, 1)
        try await c.scrobble("s", submission: false) // idempotent: fails over to b
        XCTAssertEqual(StubProtocol.seen.count, 3)
    }
    func testOnlyPreSendErrorsCountAsSafe() {
        XCTAssertTrue(SubsonicClient.isPreSend(URLError(.cannotConnectToHost)))
        XCTAssertTrue(SubsonicClient.isPreSend(URLError(.dnsLookupFailed)))
        XCTAssertFalse(SubsonicClient.isPreSend(URLError(.timedOut)))
        XCTAssertFalse(SubsonicClient.isPreSend(URLError(.networkConnectionLost)))
    }
}

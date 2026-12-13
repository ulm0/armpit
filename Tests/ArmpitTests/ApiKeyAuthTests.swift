import XCTest
@testable import Armpit

// OpenSubsonic apiKeyAuthentication: with a key, no request URL carries the password-derived token.
@MainActor final class ApiKeyAuthTests: XCTestCase {
    private let base = Server(id: "k-\(UUID().uuidString)", name: "k", url: "https://k", username: "u", token: "tok", salt: "salt")
    override func tearDown() { Credentials.delete(base); super.tearDown() }

    private func items(_ u: URL?) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: u!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    func testKeyReplacesUserTokenSaltEverywhere() {
        var s = base; s.apiKey = "KEY123"
        let c = SubsonicClient(s)
        for u in [c.url("ping"), c.streamURL("song1"), c.coverArtURL("al-1", size: 300), c.downloadURL("song1")] {
            let q = items(u)
            XCTAssertEqual(q["apiKey"], "KEY123")
            XCTAssertNil(q["u"]); XCTAssertNil(q["t"]); XCTAssertNil(q["s"]) // both together = error 43
        }
    }

    func testWithoutKeyTheTokenPathStays() {
        let q = items(SubsonicClient(base).url("ping"))
        XCTAssertEqual(q["u"], "u"); XCTAssertEqual(q["t"], "tok"); XCTAssertNil(q["apiKey"])
    }

    func testKeyIsACredentialStrippedAndKeptInTheKeychain() {
        var s = base; s.apiKey = "KEY123"
        XCTAssertNil(Credentials.sanitized(s)?.apiKey, "never into UserDefaults / iCloud KVS")
        Credentials.store(s)
        XCTAssertEqual(Credentials.attach(Credentials.sanitized(s)!).apiKey, "KEY123")
        Credentials.store(base) // key dropped
        XCTAssertNil(Credentials.attach(Credentials.sanitized(base)!).apiKey)
    }

    func testWatchPushOfTheSameServerWithAKeyIsNoChange() throws {
        var s = base; s.apiKey = "KEY123"
        let stored = try JSONEncoder().encode(Credentials.sanitized(s))
        XCTAssertFalse(Net.isChangedServer(pushed: s, storedRecord: stored))
    }

    func testOlderRecordsWithoutTheFieldStillDecode() throws {
        let old = #"{"id":"a","name":"A","url":"https://a","username":"u","token":"","salt":""}"#
        XCTAssertNil(try JSONDecoder().decode(Server.self, from: Data(old.utf8)).apiKey)
    }
}

/// Against a local OpenSubsonic stub on 127.0.0.1:4562 (advertises apiKeyAuthentication; accepts
/// apiKey=GOOD; error 43 when apiKey and u/t/s are mixed). Skipped when it isn't running.
@MainActor final class ApiKeyStubTests: XCTestCase {
    private func stub() async throws {
        guard (try? await URLSession(configuration: .ephemeral).data(from: URL(string: "http://127.0.0.1:4562/rest/ping")!)) != nil
        else { throw XCTSkip("no OpenSubsonic stub on :4562") }
    }
    private let srv = Server(id: "oss-\(UUID().uuidString)", name: "oss", url: "http://127.0.0.1:4562", username: "u", token: "t", salt: "s")

    func testValidKeyAuthenticatesAlone() async throws {
        try await stub()
        var s = srv; s.apiKey = "GOOD"
        try await SubsonicClient(s).ping() // would be error 43 if u/t/s rode along
    }

    func testRejectedKeyIsNotSaved() async throws {
        try await stub()
        let m = AppModel()
        await m.saveServer(editingId: nil, name: "oss", urls: [srv.url], username: "u", password: "pw", apiKey: "WRONG")
        XCTAssertEqual(m.connectError, SubsonicClient.keyRejected.localizedDescription)
        XCTAssertFalse(m.servers.contains { $0.url == srv.url })
    }
}

// A revoked key must surface as "API key rejected" — never a silent fall back to u/t/s.
@MainActor final class ApiKeyRejectedTests: XCTestCase {
    private func client(key: String?) -> SubsonicClient {
        var s = Server(id: "r", name: "r", url: "https://r", username: "u", token: "t", salt: "s"); s.apiKey = key
        let c = SubsonicClient(s)
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [StubProtocol.self]
        c.session = URLSession(configuration: cfg)
        return c
    }
    private func fail(_ code: Int) -> String { #"{"subsonic-response":{"status":"failed","error":{"code":\#(code),"message":"server says \#(code)"}}}"# }
    override func setUp() { super.setUp(); StubProtocol.seen = [] }

    func testInvalidKeyAndWrongCredentialsWithAKeyMapToKeyRejected() async {
        for code in [44, 40] {
            StubProtocol.handler = { _ in (200, self.fail(code)) }
            do { try await client(key: "K").ping(); XCTFail() }
            catch { XCTAssertEqual(error.localizedDescription, SubsonicClient.keyRejected.localizedDescription, "code \(code)") }
        }
        XCTAssertTrue(StubProtocol.seen.allSatisfy { $0.req.url?.query?.contains("apiKey=K") == true && $0.req.url?.query?.contains("t=") == false },
                      "no retry with the token")
    }
    func testWrongCredentialsWithoutAKeyKeepTheServerMessage() async {
        StubProtocol.handler = { _ in (200, self.fail(40)) }
        do { try await client(key: nil).ping(); XCTFail() } catch { XCTAssertEqual(error.localizedDescription, "server says 40") }
    }

    func testRemovingTheKeyReturnsToTheTokenPath() {
        let m = AppModel()
        var s = Server(id: "rm-\(UUID().uuidString)", name: "rm", url: "https://rm", username: "u", token: "t", salt: "s"); s.apiKey = "K"
        Credentials.store(s); defer { Credentials.delete(s) }
        m.servers = [s]
        m.removeApiKey(s.id)
        XCTAssertNil(m.servers[0].apiKey)
        XCTAssertNil(Credentials.attach(Credentials.sanitized(s)!).apiKey)
        XCTAssertEqual(Credentials.attach(Credentials.sanitized(s)!).token, "t", "the token stays for the fallback")
    }
}

// CloudKit: an apiKey left on the record by a newer phone must not ride along to another server.
@MainActor final class ApiKeyCloudTests: XCTestCase {
    private func list(_ url: String, _ key: String?) throws -> String {
        var s = Server(id: url, name: "n", url: url, username: "u", token: "t", salt: "s"); s.apiKey = key
        return String(data: try JSONEncoder().encode([s]), encoding: .utf8)!
    }
    func testKeyVouchedByTheListIsTaken() throws {
        XCTAssertEqual(CloudServer.vouchedKey("K", url: "https://a", user: "u", serversJson: try list("https://a", "K")), "K")
    }
    func testTwoAccountsOnOneURLKeepTheirOwnKey() throws {
        var a = Server(id: "1", name: "n", url: "https://a", username: "ann", token: "t", salt: "s"); a.apiKey = "KA"
        var b = Server(id: "2", name: "n", url: "https://a", username: "bob", token: "t", salt: "s"); b.apiKey = "KB"
        let json = String(data: try JSONEncoder().encode([a, b]), encoding: .utf8)!
        XCTAssertEqual(CloudServer.vouchedKey("KB", url: "https://a", user: "bob", serversJson: json), "KB")
        XCTAssertNil(CloudServer.vouchedKey("KA", url: "https://a", user: "bob", serversJson: json))
    }
    func testLeftoverKeyForAnotherServerIsDropped() throws {
        XCTAssertNil(CloudServer.vouchedKey("K", url: "https://b", user: "u", serversJson: try list("https://a", "K")))
        XCTAssertNil(CloudServer.vouchedKey("K", url: "https://a", user: "u", serversJson: try list("https://a", nil)), "old peer's list: no key")
        XCTAssertNil(CloudServer.vouchedKey("K", url: "https://a", user: "u", serversJson: nil))
    }
}

@MainActor final class ApiKeyLegacyMigrationTests: XCTestCase {
    func testLegacyCredentialRecordKeepsTheStoredKey() {
        var s = Server(id: "leg-\(UUID().uuidString)", name: "l", url: "https://l", username: "u", token: "t", salt: "s"); s.apiKey = "K"
        Credentials.store(s); defer { Credentials.delete(s) }
        let saved = Persistence.defaults
        Persistence.defaults = UserDefaults(suiteName: "armpit-legacy-mig")!; defer { Persistence.defaults = saved }
        var legacy = PersistedState(); var v = s; v.apiKey = nil; legacy.server = v // RN-era: token inline, no key
        Persistence.apply(legacy, to: AppModel())
        XCTAssertEqual(Credentials.attach(Credentials.sanitized(s)!).apiKey, "K")
    }
}

// An edit keeps the stored key only for the same host and user — never sent to a new URL.
final class ApiKeyEditTests: XCTestCase {
    private var e: Server { var s = Server(id: "e", name: "e", url: "https://old", username: "u", token: "t", salt: "s"); s.apiKey = "K"; return s }
    func testKeptForSameHostAndUser() { XCTAssertEqual(AppModel.keptApiKey(e, primary: "https://old", user: "u"), "K") }
    func testDroppedWhenTheURLMoves() { XCTAssertNil(AppModel.keptApiKey(e, primary: "https://evil", user: "u")) }
    func testDroppedForAnotherUser() { XCTAssertNil(AppModel.keptApiKey(e, primary: "https://old", user: "v")) }
    func testNewServerHasNone() { XCTAssertNil(AppModel.keptApiKey(nil, primary: "https://old", user: "u")) }
    func testDroppedWhenANewMirrorIsAdded() {
        // a freshly typed mirror (typo host, or plain http) would get the key on the first failover
        XCTAssertNil(AppModel.keptApiKey(e, primary: "https://old", user: "u", urls: ["https://old", "http://typo"]))
    }
    func testKeptWhenMirrorsWereAlreadyKnown() {
        var m = e; m.urls = ["https://old", "https://lan"]
        XCTAssertEqual(AppModel.keptApiKey(m, primary: "https://old", user: "u", urls: ["https://lan", "https://old"]), "K")
    }
}

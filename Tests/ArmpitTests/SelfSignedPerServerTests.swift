import XCTest
@testable import Armpit

// Self-signed trust lives on each Server; records from before the move take the old global flag.
@MainActor final class SelfSignedPerServerTests: XCTestCase {
    private var savedDefaults: UserDefaults!
    override func tearDown() { Persistence.defaults = savedDefaults; super.tearDown() }
    override func setUp() {
        super.setUp()
        savedDefaults = Persistence.defaults
        let name = "armpit-tests"
        UserDefaults(suiteName: name)!.removePersistentDomain(forName: name)
        Persistence.defaults = UserDefaults(suiteName: name)!
    }

    func testOldRecordDecodesAndTakesTheLegacyFlag() throws {
        let old = #"{"id":"a","name":"A","url":"https://a","username":"u","token":"","salt":""}"#
        let s = try JSONDecoder().decode(Server.self, from: Data(old.utf8))
        XCTAssertNil(s.selfSigned)
        XCTAssertEqual(s.trusting(legacy: true).selfSigned, true)
        var own = s; own.selfSigned = false
        XCTAssertEqual(own.trusting(legacy: true).selfSigned, false) // its own flag wins
    }

    private func srv(_ id: String, _ flag: Bool?) -> Server {
        var s = Server(id: id, name: id, url: "https://\(id)", username: "u", token: "", salt: ""); s.selfSigned = flag; return s
    }

    func testPreMoveRecordGivesEveryServerTheOldGlobal() {
        let m = AppModel()
        var p = PersistedState(); p.servers = [srv("a", nil), srv("b", nil)]; p.selfSigned = true
        Persistence.apply(p, to: m)
        XCTAssertEqual(m.servers.map(\.selfSigned), [true, true])
    }

    // an old peer drops unknown keys: its round-tripped record must not change this device's flags
    func testOldPeerRoundTripKeepsLocalFlags() {
        let m = AppModel()
        m.servers = [srv("a", true), srv("b", false)]; m.server = srv("a", true)
        var p = PersistedState(); p.servers = [srv("a", nil), srv("b", nil)]; p.server = srv("a", nil)
        p.selfSigned = false // the old peer's own global
        Persistence.apply(p, to: m)
        XCTAssertEqual(m.servers.map(\.selfSigned), [true, false])
        XCTAssertEqual(m.server?.selfSigned, true)
    }

    // a new build's save writes p.selfSigned (the active flag, for old peers): it must never
    // fill a server that has no flag of its own
    func testOwnSaveNeverFillsAnUnflaggedServer() {
        let m = AppModel()
        var p = PersistedState(); p.servers = [srv("a", true), srv("c", nil)]; p.selfSigned = true
        Persistence.apply(p, to: m)
        XCTAssertEqual(m.servers.map(\.selfSigned), [true, nil])
    }

    func testAutoMergeIgnoresAStrippedFlag() {
        var peer = PersistedState(); peer.servers = [srv("a", nil), srv("b", nil)]
        XCTAssertNil(ICloud.forAutoMerge(peer, activeServer: srv("a", true)).server) // not an edit
    }

    func testActiveFlagFollowsTheActiveServer() {
        let m = AppModel()
        var s = Server(id: "a", name: "A", url: "https://a", username: "u", token: "", salt: "")
        m.server = s
        XCTAssertFalse(m.selfSigned)
        s.selfSigned = true; m.server = s
        XCTAssertTrue(m.selfSigned)
    }

    func testMissingStoredFlagIsNotAChangedServer() throws {
        let stored = #"{"id":"a","name":"A","url":"https://a","username":"u","token":"","salt":""}"#
        var pushed = Server(id: "a", name: "A", url: "https://a", username: "u", token: "t", salt: "s")
        pushed.selfSigned = true
        XCTAssertFalse(Net.isChangedServer(pushed: pushed, storedRecord: Data(stored.utf8)))
        let flagged = try JSONEncoder().encode(Server(id: "a", name: "A", url: "https://a", username: "u", token: "", salt: "", selfSigned: false))
        XCTAssertTrue(Net.isChangedServer(pushed: pushed, storedRecord: flagged)) // a real toggle is a change
    }
}

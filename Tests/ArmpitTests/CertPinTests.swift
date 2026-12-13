import XCTest
@testable import Armpit

// Self-signed mode used to accept ANY certificate for the server host. Now: trust on first use.
final class CertPinTests: XCTestCase {
    private var store: UserDefaults!
    override func setUp() {
        super.setUp()
        store = UserDefaults(suiteName: "armpit-pin-tests")!
        store.removePersistentDomain(forName: "armpit-pin-tests")
    }

    func testFirstCertIsPinnedAndOthersRejected() {
        XCTAssertTrue(NetDelegate.pinAccepts("aa", host: "music.lan", port: 443, store: store))
        XCTAssertTrue(NetDelegate.pinAccepts("aa", host: "MUSIC.lan", port: 443, store: store))
        XCTAssertFalse(NetDelegate.pinAccepts("bb", host: "music.lan", port: 443, store: store))
        XCTAssertTrue(NetDelegate.pinAccepts("bb", host: "other.lan", port: 443, store: store)) // per host
        XCTAssertTrue(NetDelegate.pinAccepts("cc", host: "music.lan", port: 4533, store: store)) // per port
    }

    func testResetAcceptsARegeneratedCert() {
        XCTAssertTrue(NetDelegate.pinAccepts("aa", host: "music.lan", port: 443, store: store))
        XCTAssertTrue(NetDelegate.pinAccepts("pp", host: "music.lan", port: 4533, store: store))
        NetDelegate.resetPins(["https://music.lan/navidrome", "https://music.lan:4533"], store: store)
        XCTAssertTrue(NetDelegate.pinAccepts("bb", host: "music.lan", port: 443, store: store))  // URL without port = 443
        XCTAssertTrue(NetDelegate.pinAccepts("qq", host: "music.lan", port: 4533, store: store))
        XCTAssertFalse(NetDelegate.pinAccepts("aa", host: "music.lan", port: 443, store: store))
    }

    func testFingerprintIsSHA256Hex() {
        XCTAssertEqual(NetDelegate.fingerprint(Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

// Watch: a pin may only be reset when the phone pushes a DIFFERENT server — never at launch and
// never for the same server re-sent on reconnect (a reset accepts whatever cert answers next).
@MainActor final class WatchPinResetTests: XCTestCase {
    private let a = Server(id: "a", name: "A", url: "https://a", username: "u", token: "t", salt: "s")
    private func record(_ s: Server) throws -> Data { var x = s; x.token = ""; x.salt = ""; return try JSONEncoder().encode(x) }

    func testSameServerResentDoesNotReset() throws {
        XCTAssertFalse(Net.isChangedServer(pushed: a, storedRecord: try record(a)))
    }
    func testEditedOrNewServerResets() throws {
        var moved = a; moved.url = "https://a2"
        XCTAssertTrue(Net.isChangedServer(pushed: moved, storedRecord: try record(a)))
        XCTAssertTrue(Net.isChangedServer(pushed: a, storedRecord: nil)) // first pairing
    }
    func testSwitchToAnotherServerDoesNotReset() throws {
        let b = Server(id: "b", name: "B", url: "https://b", username: "u", token: "t", salt: "s")
        XCTAssertFalse(Net.isChangedServer(pushed: b, storedRecord: try record(a)))
    }
}

@MainActor final class PinEpochTests: XCTestCase {
    func testEpochIsPerServer() {
        let a = "ep-\(UUID().uuidString)", b = "ep-\(UUID().uuidString)"
        NetDelegate.bumpPinEpoch(a)
        XCTAssertEqual(NetDelegate.pinEpoch(a), 1)
        XCTAssertEqual(NetDelegate.pinEpoch(b), 0)
    }
    func testAFailedSaveDoesNotBump() async {
        // nothing listens on :9 — the ping fails, the Watch must not be told to re-pin
        let m = AppModel()
        let url = "http://127.0.0.1:9"
        await m.saveServer(editingId: nil, name: "x", urls: [url], username: "u", password: "pw")
        XCTAssertFalse(m.connectError.isEmpty)
        XCTAssertEqual(NetDelegate.pinEpoch(url), 0)
    }
    func testPinsMigrateIntoTheNewStoreOnce() {
        let old = UserDefaults(suiteName: "pin-mig-old")!, new = UserDefaults(suiteName: "pin-mig-new")!
        old.removePersistentDomain(forName: "pin-mig-old"); new.removePersistentDomain(forName: "pin-mig-new")
        old.set("aa", forKey: "armpit-pin:h:443"); old.set("x", forKey: "unrelated")
        new.set("bb", forKey: "armpit-pin:other:443")
        NetDelegate.migratePins(from: old, to: new)
        XCTAssertEqual(new.string(forKey: "armpit-pin:h:443"), "aa")
        XCTAssertNil(new.string(forKey: "unrelated"))
        old.set("zz", forKey: "armpit-pin:other:443")
        NetDelegate.migratePins(from: old, to: new)
        XCTAssertEqual(new.string(forKey: "armpit-pin:other:443"), "bb", "never overwrites a pin the new store has")
        XCTAssertNil(old.string(forKey: "armpit-pin:h:443"), "moved, not copied")
    }
    func testResetAfterMigrationSticks() {
        let old = UserDefaults(suiteName: "pin-mig-old2")!, new = UserDefaults(suiteName: "pin-mig-new2")!
        old.removePersistentDomain(forName: "pin-mig-old2"); new.removePersistentDomain(forName: "pin-mig-new2")
        old.set("aa", forKey: "armpit-pin:h:443")
        NetDelegate.migratePins(from: old, to: new)
        NetDelegate.resetPins(["https://h"], store: new)
        NetDelegate.migratePins(from: old, to: new) // next launch
        XCTAssertNil(new.string(forKey: "armpit-pin:h:443"), "a renewed cert's re-save must stick")
    }
}

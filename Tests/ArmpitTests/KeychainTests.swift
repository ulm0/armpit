import XCTest
@testable import Armpit

// writeKV updates in place (it used to delete, then add — a failed add lost the credential).
@MainActor final class KeychainTests: XCTestCase {
    private let s = Server(id: "kc-test-\(UUID().uuidString)", name: "k", url: "https://k", username: "u", token: "t1", salt: "s1")
    override func tearDown() { Credentials.delete(s); super.tearDown() }

    func testRewriteUpdatesAndKeepsOtherFields() {
        Credentials.store(s)                                   // add path (no item yet)
        Credentials.setNd(s.id, password: "pw", token: "jwt1") // update path
        var s2 = s; s2.token = "t2"; s2.salt = "s2"
        Credentials.store(s2)                                  // update path again
        let got = Credentials.attach(Credentials.sanitized(s)!)
        XCTAssertEqual(got.token, "t2"); XCTAssertEqual(got.salt, "s2")
        XCTAssertEqual(Credentials.password(s.id), "pw")
        XCTAssertEqual(Credentials.ndToken(s.id), "jwt1")
    }
}

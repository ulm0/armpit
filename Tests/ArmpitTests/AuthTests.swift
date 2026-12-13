import XCTest
@testable import Armpit

final class AuthTests: XCTestCase {
    func testMD5KnownVectors() {
        XCTAssertEqual(md5hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(md5hex(""), "d41d8cd98f00b204e9800998ecf8427e")
    }

    func testTokenIsMD5OfPasswordPlusSalt() {
        let (salt, token) = makeToken("sesame")
        XCTAssertEqual(salt.count, 16)
        XCTAssertEqual(token, md5hex("sesame" + salt))
    }
}

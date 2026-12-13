import XCTest
@testable import Armpit

/// Connect failures must read as cause + fix, not the bridged NSError text.
@MainActor final class ConnectErrorTests: XCTestCase {
    private func msg(_ c: URLError.Code) -> String { AppModel.connectMessage(URLError(c)) }

    func testCertificateErrorsPointAtSelfSignedToggle() {
        for c in [URLError.Code.serverCertificateUntrusted, .secureConnectionFailed, .serverCertificateHasBadDate,
                  .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot] {
            XCTAssertTrue(msg(c).contains("own certificate"), "\(c)")
        }
    }
    func testHostAndReachability() {
        XCTAssertTrue(msg(.cannotFindHost).contains("Can't find that address"))
        XCTAssertTrue(msg(.dnsLookupFailed).contains("Can't find that address"))
        XCTAssertTrue(msg(.cannotConnectToHost).contains("didn't answer"))
        XCTAssertTrue(msg(.timedOut).contains("didn't answer"))
        XCTAssertEqual(msg(.notConnectedToInternet), "No internet connection.")
    }
    func testServerMessagePassesThrough() {
        XCTAssertEqual(AppModel.connectMessage(SubsonicError.api("Wrong username or password")), "Wrong username or password")
        XCTAssertEqual(AppModel.connectMessage(SubsonicClient.keyRejected), "API key rejected — edit the server")
    }
}

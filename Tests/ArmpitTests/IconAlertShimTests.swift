import XCTest
@testable import Armpit

// The icon-change suppression must only ever swallow the system's notice, never an app alert.
final class IconAlertShimTests: XCTestCase {
    func testMatchesOnlyTheSystemNotice() {
        XCTAssertTrue(IconAlertShim.isIconAlert(title: "You have changed the icon for “Armpit”.", message: nil,
                                                style: .alert, actions: 1, appName: "Armpit"))
        XCTAssertTrue(IconAlertShim.isIconAlert(title: nil, message: "Has cambiado el icono de “Armpit”.",
                                                style: .alert, actions: 0, appName: "Armpit"))
        XCTAssertFalse(IconAlertShim.isIconAlert(title: "Couldn't load", message: "Check connection",
                                                 style: .alert, actions: 1, appName: "Armpit"))
        XCTAssertFalse(IconAlertShim.isIconAlert(title: "Armpit", message: nil, style: .actionSheet,
                                                 actions: 1, appName: "Armpit"))
        XCTAssertFalse(IconAlertShim.isIconAlert(title: "Remove from Armpit?", message: nil, style: .alert,
                                                 actions: 2, appName: "Armpit")) // a confirm dialog
    }
}

import XCTest
@testable import Armpit

// Server prose (Last.fm bios, album notes, podcast feeds) is HTML; screens render plain Text.
final class PlainTextTests: XCTestCase {
    func testStripsTagsAndDecodesEntities() {
        XCTAssertEqual(DataStore.plainText("<p>Tom &amp; Jerry&#8217;s &quot;hit&quot; &#x2014; live</p>"),
                       "Tom & Jerry\u{2019}s \"hit\" \u{2014} live")
    }

    func testAmpIsDecodedLastSoEscapedEntitiesStayLiteral() {
        XCTAssertEqual(DataStore.plainText("write &amp;lt; for <"), "write &lt; for <")
    }

    func testCutsLastFmTail() {
        let bio = "A band from Leeds. <a href=\"https://www.last.fm/music/X\">Read more on Last.fm</a>"
        XCTAssertEqual(DataStore.plainText(bio), "A band from Leeds.")
    }

    func testLineBreaks() {
        XCTAssertEqual(DataStore.plainText("one<br/>two"), "one\ntwo")
    }
}

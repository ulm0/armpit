import XCTest
import SwiftUI
@testable import Armpit

final class IconPathTests: XCTestCase {
    @MainActor func testFilledGlyphParsesBounded() {
        let p = SVGPath.parse("M4 4h6v6H4V4z") // a 6×6 square at (4,4) in 24-space
        XCTAssertFalse(p.isEmpty)
        let r = p.boundingRect
        XCTAssertEqual(r.minX, 4, accuracy: 0.5)
        XCTAssertEqual(r.maxX, 10, accuracy: 0.5)
        XCTAssertEqual(r.maxY, 10, accuracy: 0.5)
    }

    @MainActor func testArcGlyphParses() {
        // search icon uses both relative and absolute arcs
        let p = SVGPath.parse("M10 4a6 6 0 014.8 9.6l4.3 4.3-1.4 1.4-4.3-4.3A6 6 0 1110 4z")
        XCTAssertFalse(p.isEmpty)
        let r = p.boundingRect
        XCTAssertTrue(r.width > 5 && r.width < 24)
        XCTAssertTrue(r.height > 5 && r.height < 24)
    }

    @MainActor func testEveryGlyphParsesNonEmpty() {
        for (name, segs) in ICONS {
            for seg in segs {
                XCTAssertFalse(SVGPath.parse(seg.d).isEmpty, "glyph \(name) parsed empty")
            }
        }
    }
}

import XCTest
@testable import Armpit

// Contrast roles in Sources/Theme/Tokens.swift: every user-pickable accent must stay readable.
final class TokensTests: XCTestCase {
    private let lightSurfaces = [Tok.Light.screenBg, Tok.Light.panel, Tok.Light.tabBg, Tok.Light.playerBg]
    private let darkSurfaces = [Tok.Dark.screenBg, Tok.Dark.panel, Tok.Dark.tabBg, Tok.Dark.playerBg]

    func testContrastMatchesWCAGReferenceValues() {
        XCTAssertEqual(contrast("#000000", "#ffffff"), 21, accuracy: 0.01)
        XCTAssertEqual(contrast("#ffffff", "#ff5500"), 3.21, accuracy: 0.01)
    }

    func testInkOnPicksTheBetterLabelColor() {
        XCTAssertEqual(inkOn("#ff5500"), Tok.darkInk)   // white was 3.21:1 on Signal Orange
        XCTAssertEqual(inkOn("#f2b200"), Tok.darkInk)   // and 1.88:1 on Amber
        XCTAssertEqual(inkOn("#6a3fb0"), "#ffffff")
        for hex in Tok.accents {
            let ink = inkOn(hex), other = ink == "#ffffff" ? Tok.darkInk : "#ffffff"
            XCTAssertGreaterThanOrEqual(contrast(ink, hex), contrast(other, hex), hex)
        }
    }

    func testAccentTextIsAAOnEverySurface() {
        for hex in Tok.accents {
            let light = legible(hex, on: Tok.Light.tabBg), dark = legible(hex, on: Tok.Dark.panel)
            for bg in lightSurfaces { XCTAssertGreaterThanOrEqual(contrast(light, bg), 4.5, "\(hex) on \(bg)") }
            for bg in darkSurfaces { XCTAssertGreaterThanOrEqual(contrast(dark, bg), 4.5, "\(hex) on \(bg)") }
        }
    }

    func testLegibleLeavesPassingColorsAlone() {
        XCTAssertEqual(legible("#f2b200", on: Tok.Dark.panel), "#f2b200")
    }

    func testDangerIsAAAndNotAnAccent() {
        for bg in lightSurfaces { XCTAssertGreaterThanOrEqual(contrast(Tok.Light.danger, bg), 4.5, bg) }
        for bg in darkSurfaces { XCTAssertGreaterThanOrEqual(contrast(Tok.Dark.danger, bg), 4.5, bg) }
        XCTAssertFalse(Tok.accents.contains(Tok.Light.danger))
        XCTAssertFalse(Tok.accents.contains(Tok.Dark.danger))
    }

    // muted/dim carry real 9–10pt text: AA on every surface they land on (mutedHC: 7:1, Increase Contrast)
    func testMutedAndDimAreAAOnEverySurface() {
        let light = [Tok.Light.screenBg, Tok.Light.panel, Tok.Light.tabBg, Tok.Light.chipBg, Tok.Light.playerBg, Tok.Light.playerKey]
        let dark = [Tok.Dark.screenBg, Tok.Dark.panel, Tok.Dark.tabBg, Tok.Dark.chipBg, Tok.Dark.playerBg, Tok.Dark.playerKey, Tok.Dark.lit]
        for bg in light {
            XCTAssertGreaterThanOrEqual(contrast(Tok.Light.muted, bg), 4.5, "light muted on \(bg)")
            XCTAssertGreaterThanOrEqual(contrast(Tok.Light.mutedHC, bg), 7, "light mutedHC on \(bg)")
        }
        for bg in dark {
            XCTAssertGreaterThanOrEqual(contrast(Tok.Dark.muted, bg), 4.5, "dark muted on \(bg)")
            XCTAssertGreaterThanOrEqual(contrast(Tok.Dark.mutedHC, bg), 7, "dark mutedHC on \(bg)")
        }
        // the player palettes (and their inverted mini player) sit only on playerBg / playerKey
        for (fg, bgs) in [(Tok.Light.playerMuted, [Tok.Light.playerBg, Tok.Light.playerKey]), (Tok.Light.playerDim, [Tok.Light.playerBg, Tok.Light.playerKey]),
                          (Tok.Dark.playerMuted, [Tok.Dark.playerBg, Tok.Dark.playerKey]), (Tok.Dark.playerDim, [Tok.Dark.playerBg, Tok.Dark.playerKey])] {
            for bg in bgs { XCTAssertGreaterThanOrEqual(contrast(fg, bg), 4.5, "\(fg) on \(bg)") }
        }
    }
}

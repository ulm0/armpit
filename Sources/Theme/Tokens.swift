import Foundation

// Shared TE design tokens: the one palette source for iPhone/iPad/Mac (Theme.swift), Apple TV (TV/TVUI.swift)
// and Watch (Watch/WatchUI.swift). Hex strings only, no UIKit, so every target compiles it.

nonisolated enum Tok {
    enum Light {
        static let screenBg = "#e2e0da", panel = "#f2f0ec", tabBg = "#d6d4cf"
        static let ink = "#1a1a1a"
        // muted carries real 9–10pt label text: AA on EVERY light surface, tabBg (darkest) included —
        // #605d57 was 4.43:1 there. mutedHC: Increase Contrast, 7:1 on every surface
        static let muted = "#5e5b55", mutedHC = "#413f3b"
        static let danger = "#a3241a"
        static let trackOff = "#cfcdc7", chipBg = "#e8e6e1"
        // player (and, inverted, the dark theme's mini player): dim is information (lyrics state,
        // queue headers/indices), not decoration, so it clears AA on playerBg and playerKey too
        static let playerBg = "#e6e4de", playerKey = "#f4f2ed", playerIcon = "#4a4843"
        static let playerMuted = "#68655f", playerDim = "#69665d"
    }
    enum Dark {
        static let screenBg = "#161512", panel = "#26241f", tabBg = "#0f0e0c"
        // muted: AA on every dark surface, TV focused `lit` (lightest) included — #8a877f was 4.32 on panel
        static let ink = "#f2f0ec", muted = "#9d9a93", mutedHC = "#c2c1bc"
        static let danger = "#ff7a66"
        static let trackOff = "#3a3730", chipBg = "#1a1814"
        static let lit = "#35322b" // TV focused panel
        static let playerBg = "#100f0c", playerKey = "#1f1d18", playerIcon = "#cfcdc7"
        static let playerMuted = "#8a877f", playerDim = "#8a877f"
    }
    /// Orange, Blue, Green, Red, Amber, Purple, Magenta, Cyan: the user-pickable accents
    static let accents = ["#ff5500", "#2f6df0", "#1f8a4c", "#e23b1e", "#f2b200", "#6a3fb0", "#d6336c", "#13b5b1"]
    static let darkInk = "#161514"
    static let scrim = "#16151480" // darkInk at 50%: under bottom sheets
    static let cream = "#e9e5dc" // app-icon cream
    /// placeholder-art swatches (DESIGN.md "Placeholder art"); "#d6d3cb" = Swatch Putty
    static let artPalette = [accents[0], darkInk, "#d6d3cb", accents[1], accents[2], accents[3], accents[4], accents[5]]
    /// deterministic swatch per id (matches data.ts `swatch`)
    static func swatch(_ id: String) -> String {
        var h: UInt32 = 0
        for c in id.unicodeScalars { h = h &* 31 &+ c.value }
        return artPalette[Int(h % UInt32(artPalette.count))]
    }
}

// MARK: - contrast (WCAG 2 relative luminance)

nonisolated private func rgb(_ hex: String) -> (Double, Double, Double) {
    let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    let v = UInt32(h.prefix(6), radix: 16) ?? 0
    return (Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255))
}

nonisolated func luminance(_ hex: String) -> Double {
    let (r, g, b) = rgb(hex)
    func lin(_ c: Double) -> Double { let s = c / 255; return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
}

nonisolated func contrast(_ a: String, _ b: String) -> Double {
    let la = luminance(a), lb = luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

/// True when dark ink reads better than white on this fill (accent labels, generated covers).
nonisolated func hexIsLight(_ hex: String) -> Bool { contrast(hex, Tok.darkInk) > contrast(hex, "#ffffff") }

/// Label ink for text/glyphs drawn ON a fill: white or the TE near-black, whichever contrasts more.
nonisolated func inkOn(_ hex: String) -> String { hexIsLight(hex) ? Tok.darkInk : "#ffffff" }

/// `fg` pushed toward black (light bg) or white (dark bg) in 5% steps until it reaches `minRatio` on `bg`.
/// Used for accent-colored text and glyphs; accent FILLS keep the raw hex.
nonisolated func legible(_ fg: String, on bg: String, minRatio: Double = 4.5) -> String {
    let target = luminance(bg) > 0.18 ? (0.0, 0.0, 0.0) : (255.0, 255.0, 255.0)
    let (r, g, b) = rgb(fg)
    var k = 0.0, out = fg
    while contrast(out, bg) < minRatio && k < 1 {
        k += 0.05
        func m(_ c: Double, _ t: Double) -> Int { Int((c + (t - c) * k).rounded()) }
        out = String(format: "#%02x%02x%02x", m(r, target.0), m(g, target.1), m(b, target.2))
    }
    return out
}

import SwiftUI
import UIKit

// Active window scene metrics (UIScreen.main is deprecated in iOS 26).
@MainActor private var keyScene: UIWindowScene? {
    // connectedScenes is unordered: with a second iPad window (or a background one) `.first` sized the
    // UI off whichever came first - prefer the window the user is in
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
}
// WINDOW bounds, not screen: iPadOS 26 windowing (UIRequiresFullScreen is deprecated/ignored) and
// Catalyst resize freely — anything sized "to the screen" must track the window.
@MainActor var screenSize: CGSize { keyScene?.windows.first?.bounds.size ?? CGSize(width: 393, height: 852) }
@MainActor var safeTop: CGFloat { keyScene?.windows.first?.safeAreaInsets.top ?? 47 }
/// width of the app's layout column — the phone-designed shell caps at 700pt on iPad,
/// so anything sized "to the screen" must size to this instead
let UI_MAX_WIDTH: CGFloat = 700
/// (the wide shell sizes its column off the pane's own geometry — see MacContentPane)
@MainActor var uiWidth: CGFloat { min(screenSize.width, UI_MAX_WIDTH) }

/// true on the Mac idiom only — for desktop-only controls (the app volume slider), not layout
@MainActor var isMacIdiom: Bool { UIDevice.current.userInterfaceIdiom == .mac }

/// the sidebar desktop shell (MacShell.swift): always on the Mac, and on iPad windows at least this
/// wide (landscape, 13" portrait). Phone and narrower iPad windows keep the tab-bar column —
/// the 700pt phone column floated small in the middle of a big iPad.
let WIDE_MIN_WIDTH: CGFloat = 900
@MainActor func wideLayout(width: CGFloat) -> Bool {
    isMacIdiom || (UIDevice.current.userInterfaceIdiom == .pad && width >= WIDE_MIN_WIDTH)
}
@MainActor var isWideLayout: Bool { wideLayout(width: screenSize.width) }

/// fixed art size for album tiles in the wide shell (adaptive grids size the cells)
let MAC_TILE: CGFloat = 180
/// 2-up phone tile from the MEASURED column width (onGeometryChange): uiWidth is a body-time
/// snapshot nothing observes, so an iPad resize/split view left tiles at the launch size.
/// 0 = not measured yet → the snapshot, minus the screens' 22pt side padding.
@MainActor func gridTile(_ colW: CGFloat) -> CGFloat {
    isWideLayout ? MAC_TILE : ((colW > 0 ? colW : uiWidth - 44) - 16) / 2
}

/// album-grid columns — the phone's fixed 2-up, adaptive tiles in the wide shell.
/// adaptive minimum matches MAC_TILE so a cell never clips the fixed tile art.
@MainActor var albumGridCols: [GridItem] {
    isWideLayout ? [GridItem(.adaptive(minimum: MAC_TILE, maximum: 220), spacing: 16)]
               : [GridItem(.flexible(), spacing: 16), GridItem(.flexible())]
}

// Port of src/theme/index.ts — TE palette, type ramp, accents.
// Colors derive from the live accent at render time (SwiftUI re-renders on AppModel.accentColor).

extension Color {
    init(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var v: UInt64 = 0
        Scanner(string: h).scanHexInt64(&v)
        let r, g, b, a: Double
        if h.count == 8 {
            r = Double((v >> 24) & 0xff)/255; g = Double((v >> 16) & 0xff)/255
            b = Double((v >> 8) & 0xff)/255;  a = Double(v & 0xff)/255
        } else {
            r = Double((v >> 16) & 0xff)/255; g = Double((v >> 8) & 0xff)/255
            b = Double(v & 0xff)/255;         a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

func shade(_ hex: String, _ factor: Double) -> Color {
    let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    func c(_ i: Int) -> Double {
        let s = h.index(h.startIndex, offsetBy: i), e = h.index(h.startIndex, offsetBy: i+2)
        return min(255, max(0, Double(UInt8(h[s..<e], radix: 16) ?? 0) * factor))/255
    }
    return Color(.sRGB, red: c(0), green: c(2), blue: c(4), opacity: 1)
}

struct Accent: Identifiable { let name: String; let hex: String; var id: String { hex }; var color: Color { Color(hex: hex) } }

let ACCENTS: [Accent] = zip(["Orange", "Blue", "Green", "Red", "Amber", "Purple", "Magenta", "Cyan"], Tok.accents)
    .map { Accent(name: $0, hex: $1) }

/// Hairline/border alpha that strengthens under Increase Contrast (resolved by UIKit per trait, no plumbing):
/// at 6–9% these lines are the only edge on chips, panels and secondary keys.
// nonisolated + @Sendable provider: SwiftUI resolves dynamic colors on its async render thread; a
// MainActor-inferred closure traps there (dispatch_assert_queue) — crashed on opening the player
nonisolated private func edge(white: CGFloat, _ normal: CGFloat, high: CGFloat) -> Color {
    Color(UIColor { @Sendable in $0.accessibilityContrast == .high ? UIColor(white: white, alpha: high) : UIColor(white: white, alpha: normal) })
}

/// Text token that steps up to its 7:1 twin under Increase Contrast (resolved per trait, like edge()).
private func hc(_ normal: String, _ high: String) -> Color {
    let n = UIColor(Color(hex: normal)), h = UIColor(Color(hex: high))
    return Color(UIColor { @Sendable in $0.accessibilityContrast == .high ? h : n })
}

struct Palette {
    let screenBg, panel, tabBg, ink, muted, hair, keyBorder: Color
    static let light = Palette(
        screenBg: Color(hex: Tok.Light.screenBg), panel: Color(hex: Tok.Light.panel), tabBg: Color(hex: Tok.Light.tabBg),
        ink: Color(hex: Tok.Light.ink), muted: hc(Tok.Light.muted, Tok.Light.mutedHC), hair: edge(white: 0, 0.09, high: 0.3),
        keyBorder: edge(white: 0, 0.07, high: 0.3))
    static let dark = Palette(
        screenBg: Color(hex: Tok.Dark.screenBg), panel: Color(hex: Tok.Dark.panel), tabBg: Color(hex: Tok.Dark.tabBg),
        ink: Color(hex: Tok.Dark.ink), muted: hc(Tok.Dark.muted, Tok.Dark.mutedHC), hair: edge(white: 1, 0.08, high: 0.3),
        keyBorder: edge(white: 1, 0.06, high: 0.3))
}

struct PlayerPalette {
    let bg, ink, muted, dim, hair, btn, btnIcon, track, key: Color
    static let light = PlayerPalette(
        bg: Color(hex: Tok.Light.playerBg), ink: Color(hex: Tok.Light.ink),
        muted: hc(Tok.Light.playerMuted, Tok.Light.mutedHC), dim: hc(Tok.Light.playerDim, Tok.Light.mutedHC),
        hair: edge(white: 0, 0.08, high: 0.3), btn: Color(.sRGB, white: 0, opacity: 0.05), btnIcon: Color(hex: Tok.Light.playerIcon),
        track: Color(.sRGB, white: 0, opacity: 0.12), key: Color(hex: Tok.Light.playerKey))
    static let dark = PlayerPalette(
        bg: Color(hex: Tok.Dark.playerBg), ink: Color(hex: Tok.Dark.ink),
        muted: hc(Tok.Dark.playerMuted, Tok.Dark.mutedHC), dim: hc(Tok.Dark.playerDim, Tok.Dark.mutedHC),
        hair: edge(white: 1, 0.06, high: 0.3), btn: Color(.sRGB, white: 1, opacity: 0.06), btnIcon: Color(hex: Tok.Dark.playerIcon),
        track: Color(.sRGB, white: 1, opacity: 0.1), key: Color(hex: Tok.Dark.playerKey))
}

nonisolated let MONO = "JetBrainsMono-Regular" // PostScript name of bundled font

struct Theme {
    let isDark: Bool
    let accent: Color      // FILLS only (buttons, chips, play keys, progress, toggles)
    let accentHex: String
    /// label/glyph color on an accent fill: white or near-black by contrast (Amber, Cyan, Orange take ink)
    var onAccent: Color { Color(hex: inkOn(accentHex)) }
    /// accent as TEXT or GLYPH on this theme's surfaces: shaded to ≥4.5:1 against the darkest light /
    /// lightest dark surface, so it holds on screenBg, panel, tabBg and the player alike
    var accentText: Color { Color(hex: legible(accentHex, on: isDark ? Tok.Dark.panel : Tok.Light.tabBg)) }
    /// accent text on the inverted mini player / desktop player bar (the PM palette)
    var accentTextPM: Color { Color(hex: legible(accentHex, on: isDark ? Tok.Light.playerBg : Tok.Dark.playerBg)) }
    /// errors and destructive actions: never an accent, AA on every surface of its theme
    var danger: Color { Color(hex: isDark ? Tok.Dark.danger : Tok.Light.danger) }
    var onDanger: Color { Color(hex: inkOn(isDark ? Tok.Dark.danger : Tok.Light.danger)) }
    var T: Palette { isDark ? .dark : .light }
    var P: PlayerPalette { isDark ? .dark : .light }   // player + queue follow theme
    var PM: PlayerPalette { isDark ? .light : .dark }  // mini-player inverts to pop
    var trackOff: Color { Color(hex: isDark ? Tok.Dark.trackOff : Tok.Light.trackOff) }
    var chipBg: Color { Color(hex: isDark ? Tok.Dark.chipBg : Tok.Light.chipBg) }
}

/// SF for data text (track/album/artist names, lyrics, form input) that follows Dynamic Type the way
/// mono() labels do; raw `.system(size:)` stayed fixed while its mono captions grew. Root caps the scale.
struct DataFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    init(_ size: CGFloat, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: size >= 22 ? .largeTitle : .body)
        self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}
extension View {
    func dataFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View { modifier(DataFont(size, weight: weight)) }
}

/// Mono text helper (TE mono-labels). Uppercased + tracked by default.
nonisolated func mono(_ s: String, _ size: CGFloat = 10, tracking: CGFloat = 1.5, upper: Bool = true, verbatim: Bool = false) -> Text {
    // localize label text by dynamic key; data (durations, names, urls…) misses the table → passes through.
    // verbatim: server data that CAN hit the table (an artist named "Search") must never be translated
    let t = verbatim ? s : NSLocalizedString(s, comment: "")
    // relativeTo: the whole UI is fixed-point mono otherwise — Dynamic Type had zero effect anywhere.
    // The app root caps the scale so the dense TE rows can't blow up (see MainView).
    return Text(upper ? t.uppercased() : t).font(.custom(MONO, size: size, relativeTo: .caption)).tracking(tracking)
}

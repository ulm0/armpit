import Foundation

// Port of src/data/lib.ts — palette, formatting, smart-playlist rule config.

let PALETTE = Tok.artPalette

func swatch(_ id: String) -> String { Tok.swatch(id) }

/// seconds → "m:ss" ("h:mm:ss" past the hour — podcast episodes read "92:00" otherwise)
func fmt(_ s: Int) -> String {
    let h = s / 3600, m = (s % 3600) / 60, x = s % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, x) }
    return "\(m):\(x < 10 ? "0" : "")\(x)"
}

// Custom playlist art is persisted by FILENAME under Documents/playlistart — iOS moves the app
// container on update/restore, so an absolute file:// URL goes stale. Old records still hold
// absolute URLs; re-anchor them by their filename under the current container.
func resolvedPlaylistArtURL(_ stored: String) -> URL {
    let name = stored.contains("/")
        ? (URL(string: stored)?.lastPathComponent ?? URL(fileURLWithPath: stored).lastPathComponent)
        : stored
    return docDir().appendingPathComponent("playlistart").appendingPathComponent(name)
}
func playlistArtUri(_ stored: String?) -> String? {
    stored.map { resolvedPlaylistArtURL($0).absoluteString }
}

enum SmartKind: String, Codable { case artist, genre, starred, random, recent, frequent }

/// nativeOnly: no Subsonic query can evaluate it (ratings, play counts) — offered only where the
/// Navidrome native API evaluates it server-side; the old local fallback showed favorites/random
struct SmartRule { let id: String; let label: String; var nativeOnly = false }
let SMART_RULES: [SmartRule] = [
    .init(id: "most-played", label: "most played"),
    .init(id: "recently-added", label: "recently added"),
    .init(id: "top-rated", label: "rating ≥ 4", nativeOnly: true),
    .init(id: "never-played", label: "never played", nativeOnly: true),
    .init(id: "favorites", label: "favorites only"),
    .init(id: "custom", label: "+ custom rule"),
]

struct SmartField { let id: String; let label: String; let vals: [String] }
let SMART_FIELDS: [SmartField] = [
    .init(id: "artist", label: "artist", vals: []),
    .init(id: "genre", label: "genre", vals: ["Electronic", "Ambient", "Indie", "Folk", "Jazz"]),
]

let SMART_OPS = ["contains", "is"]

import Foundation

// Wire model shared by the iOS app and the watchOS app (pure Foundation — compiles on both).
// The phone owns playback; the watch is a remote that renders this snapshot and sends commands.
// `nonisolated` opts these out of the targets' MainActor-default isolation so the WCSession
// delegate callbacks (which run off-main) can touch the keys/types directly.

nonisolated struct WatchNowPlaying: Codable, Equatable, Sendable {
    var hasTrack = false
    var title = ""
    var artist = ""
    var playing = false
    var elapsed = 0.0      // seconds at the moment of the last push (watch interpolates forward)
    var duration = 0.0     // seconds; 0 for live streams
    var star = false
    var accentHex = "#ff5500"
    var upNext: [String] = []
    var trackKey = ""      // changes on track change → drives artwork refresh on the watch
    var volume: Double? = nil  // phone output volume 0...1 (optional: older snapshots lack it)
}

nonisolated enum WatchCommand: String, Codable, Sendable {
    case play, pause, toggle, next, prev, star
}

nonisolated enum WatchKey {
    static let state = "state"    // applicationContext: JSON-encoded WatchNowPlaying
    static let art = "art"        // userInfo: JPEG thumbnail Data (sent on track change)
    static let artKey = "artKey"  // userInfo: the trackKey the art belongs to
    static let command = "cmd"    // message/userInfo: WatchCommand.rawValue, or "seek" (carries a value)
    static let seekFrac = "seekFrac"      // message: Double 0...1 — position for the "seek" command
    static let volume = "volume"          // message: Double 0...1 — level for the "vol" command
    static let sentAt = "sentAt"          // userInfo: TimeInterval since 1970 — the phone drops queued commands that arrive late
    static let server = "server"          // applicationContext: JSON-encoded Server (with token+salt)
    static let selfSigned = "selfSigned"  // applicationContext: Bool — trust the server's self-signed cert
    static let tints = "tints"            // applicationContext: JSON [String:String] — generated playlist covers
    static let sorts = "sorts"            // applicationContext: JSON [String:String] — per-playlist sort keys
    static let pinEpoch = "pinEpoch"      // applicationContext: Int — changes = the user re-accepted the server's cert
}

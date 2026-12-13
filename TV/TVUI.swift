import SwiftUI
import UIKit

// MARK: - TE palette (shared values from Sources/Theme/Tokens.swift; Theme.swift itself is iOS-only)
// dynamic: reads TVPrefs inside view bodies → Observation re-renders on theme/accent change

enum TE {
    /// "system" follows the TV's interface style (TVPrefs.systemDark); unknown values read as light
    static var dark: Bool { let p = TVPrefs.shared; return p.theme == "dark" || (p.theme == "system" && p.systemDark) }
    private static var accentHex: String { TVPrefs.shared.accentHex }
    /// focused-panel fill in dark (light reuses the phone's tabBg)
    static let litDarkHex = Tok.Dark.lit
    /// AppIcon cream for the BrandMark registration crosses
    static let creamHex = Tok.cream

    static var bg: Color { Color(hex: dark ? Tok.Dark.screenBg : Tok.Light.screenBg) }
    static var panel: Color { Color(hex: dark ? Tok.Dark.panel : Tok.Light.panel) }
    static var lit: Color { Color(hex: dark ? litDarkHex : Tok.Light.tabBg) }      // focused panel (light = phone tabBg)
    static var ink: Color { Color(hex: dark ? Tok.Dark.ink : Tok.Light.ink) }
    /// meta text: shaded to 4.5:1 on the focused lit panel (rows keep their muted meta while focused;
    /// raw Tok muted was 3.56:1 on dark lit), like accentText
    static var muted: Color { Color(hex: dark ? legible(Tok.Dark.muted, on: litDarkHex) : legible(Tok.Light.muted, on: Tok.Light.tabBg)) }
    /// strengthens to 30% under Increase Contrast (resolved per trait by UIKit, like the phone's edge())
    static var hair: Color {
        let white: CGFloat = dark ? 1 : 0, normal: CGFloat = dark ? 0.08 : 0.09
        return Color(UIColor { @Sendable in $0.accessibilityContrast == .high ? UIColor(white: white, alpha: 0.3) : UIColor(white: white, alpha: normal) })
    }
    /// FILLS only (keys, chips, progress, markers)
    static var accent: Color { Color(hex: accentHex) }
    /// accent as text/glyph: shaded to 4.5:1 on the least favorable surface (dark: the focused lit panel)
    static var accentText: Color { Color(hex: legible(accentHex, on: dark ? litDarkHex : Tok.Light.tabBg)) }
    /// label/glyph ink on an accent fill
    static var onAccent: Color { Color(hex: inkOn(accentHex)) }
    /// errors and destructive actions: never an accent
    static var danger: Color { Color(hex: dark ? Tok.Dark.danger : Tok.Light.danger) }
    /// sheet scrim: warm near-black at 50% (DESIGN Elevation)
    static var scrim: Color { Color(hex: Tok.darkInk).opacity(0.5) }
    static var cream: Color { Color(hex: creamHex) }
    /// outline that keeps a light swatch dot visible on a light chip
    static var swatchEdge: Color { Color(hex: Tok.darkInk).opacity(0.12) }
}

// hex → Color (port of Sources/Theme/Theme.swift — that file is iOS-only)
extension Color {
    init(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var v: UInt64 = 0
        Scanner(string: h).scanHexInt64(&v)
        self.init(.sRGB, red: Double((v >> 16) & 0xff) / 255,
                  green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255, opacity: 1)
    }
}

/// the iPhone's 8 accents (Sources/Theme/Theme.swift ACCENTS)
let TV_ACCENTS = Tok.accents

func artSwatch(_ id: String) -> String { Tok.swatch(id) }

// MARK: - user prefs (UserDefaults-backed; accent drives TE.accent, stream prefs drive TVPlayer)

@Observable
final class TVPrefs {
    static let shared = TVPrefs()
    var accentHex: String { didSet { UserDefaults.standard.set(accentHex, forKey: "accent"); TVCloudSync.touch() } }
    var theme: String { didSet { UserDefaults.standard.set(theme, forKey: "theme"); TVCloudSync.touch() } } // "system" | "light" | "dark"
    /// the TV's own interface style, fed by the root view's colorScheme (only read when theme == "system")
    var systemDark = UITraitCollection.current.userInterfaceStyle != .light
    var scrobble: Bool { didSet { UserDefaults.standard.set(scrobble, forKey: "scrobble"); TVCloudSync.touch() } }
    // re-arm: the gapless next was queued with the old format's URL
    var streamFmt: String { didSet { UserDefaults.standard.set(streamFmt, forKey: "streamFmt"); TVPlayer.shared.armNext() } } // "mp3" | "raw"
    var streamRate: Int { didSet { UserDefaults.standard.set(streamRate, forKey: "streamRate"); TVPlayer.shared.armNext() } }
    var icloudSync: Bool { didSet { UserDefaults.standard.set(icloudSync, forKey: "icloudSync") } }
    /// the stored (sanitized) server record, observable so the Settings row follows a switch —
    /// a raw defaults read isn't tracked. Written by TVCreds.store / wipe.
    var server: Server? = UserDefaults.standard.data(forKey: "server").flatMap { try? JSONDecoder().decode(Server.self, from: $0) }

    // browse sections (phone Sections struct — songs has no TV surface but still syncs to the phone)
    var secSongs: Bool { didSet { UserDefaults.standard.set(secSongs, forKey: "sections.songs"); TVCloudSync.touch() } }
    var secGenres: Bool { didSet { UserDefaults.standard.set(secGenres, forKey: "sections.genres"); TVCloudSync.touch() } }
    var secRadio: Bool { didSet { UserDefaults.standard.set(secRadio, forKey: "sections.radio"); TVCloudSync.touch() } }
    var secPodcasts: Bool { didSet { UserDefaults.standard.set(secPodcasts, forKey: "sections.podcasts"); TVCloudSync.touch() } }
    var secSmart: Bool { didSet { UserDefaults.standard.set(secSmart, forKey: "sections.smart"); TVCloudSync.touch() } }
    // the phone's "favorite button" toggle (showRatings) — gates the Favorites section + track-menu star
    var showRatings: Bool { didSet { UserDefaults.standard.set(showRatings, forKey: "showRatings"); TVCloudSync.touch() } }
    var recentSearches: [String] { didSet { UserDefaults.standard.set(recentSearches, forKey: "recentSearches"); TVCloudSync.touch() } }
    // per-playlist state synced with the phone: generated cover tints (phone-owned, read here)
    // and sort keys (either side sets them). Keys: playlist id, or name for smart lists.
    var playlistTint: [String: String] { didSet { UserDefaults.standard.set(playlistTint, forKey: "playlistTint"); TVCloudSync.touch() } }
    var playlistSort: [String: String] { didSet { UserDefaults.standard.set(playlistSort, forKey: "playlistSort"); TVCloudSync.touch() } }

    func addRecentSearch(_ q: String) { // phone parity: dedupe case-insensitively, cap 10
        let v = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        recentSearches = ([v] + recentSearches.filter { $0.lowercased() != v.lowercased() }).prefix(10).map { $0 }
    }

    private init() {
        let d = UserDefaults.standard
        accentHex = d.string(forKey: "accent") ?? "#ff5500"
        theme = d.string(forKey: "theme") ?? "system" // new installs follow the TV; a stored light/dark is kept
        scrobble = d.object(forKey: "scrobble") == nil || d.bool(forKey: "scrobble")
        streamFmt = d.string(forKey: "streamFmt") ?? "mp3"
        streamRate = d.object(forKey: "streamRate") == nil ? 320 : d.integer(forKey: "streamRate")
        icloudSync = d.bool(forKey: "icloudSync") // off by default, like the phone
        let on = { (k: String) in d.object(forKey: k) == nil || d.bool(forKey: k) } // default true (phone parity)
        secSongs = on("sections.songs"); secGenres = on("sections.genres"); secRadio = on("sections.radio")
        secPodcasts = on("sections.podcasts"); secSmart = on("sections.smart")
        showRatings = on("showRatings")
        recentSearches = d.stringArray(forKey: "recentSearches") ?? []
        playlistTint = (d.dictionary(forKey: "playlistTint") as? [String: String]) ?? [:]
        playlistSort = (d.dictionary(forKey: "playlistSort") as? [String: String]) ?? [:]
    }
}

// MARK: - iCloud settings sync (same KVS record "armpit" + stamp scheme as Sources/Services/ICloud.swift)
// The record is the phone's full backup, so the TV merges its few fields into the existing JSON
// via JSONSerialization instead of re-encoding a partial struct — the phone's fields survive.

/// Launch-argument tooling hooks (-uiTest*: the simulator takes no remote key events). Always
/// off in Release, so a user's defaults can never trigger them.
func uiTestFlag(_ key: String) -> Bool {
    #if DEBUG
    return UserDefaults.standard.bool(forKey: key)
    #else
    return false
    #endif
}
func uiTestString(_ key: String) -> String? {
    #if DEBUG
    return UserDefaults.standard.string(forKey: key)
    #else
    return nil
    #endif
}

enum TVCloudSync {
    private static let key = "armpit"
    private static let store = NSUbiquitousKeyValueStore.default
    static var available: Bool { FileManager.default.ubiquityIdentityToken != nil }
    private static var prefs: TVPrefs { TVPrefs.shared }
    private static var applying = false // receiving → don't echo-push
    private static var work: DispatchWorkItem?
    private static var stamp: Double { // per-device recency, same defaults key as the phone
        get { UserDefaults.standard.double(forKey: "armpit-stamp") }
        set { UserDefaults.standard.set(newValue, forKey: "armpit-stamp") }
    }

    private static func record() -> [String: Any]? {
        // the phone (RN parity) stores the record as a JSON *string*; fall back to a data record
        let data: Data? = store.string(forKey: key)?.data(using: .utf8) ?? store.data(forKey: key)
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Every field the TV syncs, by record path ([key] or [struct, key]). Tints are phone-owned —
    /// never written from here.
    private static func local() -> [[String]: Any] {
        var d: [[String]: Any] = [
            ["theme"]: prefs.theme, ["accentColor"]: prefs.accentHex, ["autoplay"]: TVPlayer.shared.autoplay,
            ["showRatings"]: prefs.showRatings, ["recentSearches"]: prefs.recentSearches,
            ["sections", "songs"]: prefs.secSongs, ["sections", "genres"]: prefs.secGenres,
            ["sections", "radio"]: prefs.secRadio, ["sections", "podcasts"]: prefs.secPodcasts,
            ["sections", "smart"]: prefs.secSmart,
            ["toggles", "scrobble"]: prefs.scrobble, ["toggles", "gapless"]: TVPlayer.shared.gapless,
            ["toggles", "replaygain"]: TVPlayer.shared.replaygain,
        ]
        for (k, v) in prefs.playlistSort { d[["playlistSort", k]] = v }
        return d
    }
    /// local() as of the last push/apply: only fields that moved since then are the TV's to write.
    /// Writing all of them put the TV's stale copy of every phone-changed field back into iCloud.
    /// Persisted: a pref changed while iCloud was unavailable (or right before quit) must still
    /// count as unsynced on the next launch — rebuilding it from local() there lost the change.
    private static var synced: [[String]: Any] = [:] {
        didSet { UserDefaults.standard.set(encodeSnapshot(synced), forKey: "tvCloudSynced") }
    }
    private static let sep = "\u{1F}" // unit separator: can't occur in a playlist id
    private static func savedSynced() -> [[String]: Any]? {
        UserDefaults.standard.dictionary(forKey: "tvCloudSynced").map(decodeSnapshot)
    }
    // path-keyed snapshot <-> the flat plist dictionary UserDefaults can store
    static func encodeSnapshot(_ s: [[String]: Any]) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: s.map { ($0.key.joined(separator: sep), $0.value) })
    }
    static func decodeSnapshot(_ d: [String: Any]) -> [[String]: Any] {
        Dictionary(uniqueKeysWithValues: d.map { ($0.key.components(separatedBy: sep), $0.value) })
    }
    /// The fields this device must write: every one when `full`, else only those that differ from
    /// the last synced snapshot (a field missing from it counts as changed).
    static func changedFields(_ cur: [[String]: Any], since synced: [[String]: Any], full: Bool) -> [[String]: Any] {
        cur.filter { k, v in full || !((synced[k] as AnyObject?)?.isEqual(v) ?? false) }
    }

    /// full: write every field (first upload / healing an older cloud copy), not just the changed ones
    private static func push(full: Bool = false) {
        guard available else { return }
        let cur = local()
        let changed = changedFields(cur, since: synced, full: full)
        guard !changed.isEmpty else { return }
        applying = true; defer { applying = false } // stamp write below re-triggers the defaults watch otherwise
        var rec = record() ?? [:]
        let now = max(Date().timeIntervalSince1970, stamp + 1) // monotonic (phone parity)
        // merge into the phone's structs — never drop fields the TV doesn't own (offline, …)
        for (path, v) in changed {
            if path.count == 1 { rec[path[0]] = v; continue }
            var sub = rec[path[0]] as? [String: Any] ?? [:]
            sub[path[1]] = v
            rec[path[0]] = sub
        }
        if var tog = rec["toggles"] as? [String: Any], tog["offline"] == nil { // phone's Toggles decode needs all four keys
            tog["offline"] = false; rec["toggles"] = tog
        }
        rec["updatedAt"] = now
        guard let data = try? JSONSerialization.data(withJSONObject: rec),
              let json = String(data: data, encoding: .utf8) else { return }
        store.set(json, forKey: key); store.synchronize()
        stamp = now
        synced = cur
    }

    private static func apply(_ rec: [String: Any]) {
        applying = true; defer { applying = false }
        if let v = rec["theme"] as? String { prefs.theme = v }
        if let v = rec["accentColor"] as? String { prefs.accentHex = v }
        if let v = rec["autoplay"] as? Bool { TVPlayer.shared.autoplay = v }
        if let v = rec["showRatings"] as? Bool { prefs.showRatings = v }
        if let v = rec["recentSearches"] as? [String] { prefs.recentSearches = v }
        if let sec = rec["sections"] as? [String: Any] {
            if let v = sec["songs"] as? Bool { prefs.secSongs = v }
            if let v = sec["genres"] as? Bool { prefs.secGenres = v }
            if let v = sec["radio"] as? Bool { prefs.secRadio = v }
            if let v = sec["podcasts"] as? Bool { prefs.secPodcasts = v }
            if let v = sec["smart"] as? Bool { prefs.secSmart = v }
        }
        if let tog = rec["toggles"] as? [String: Any] {
            if let v = tog["scrobble"] as? Bool { prefs.scrobble = v }
            if let v = tog["gapless"] as? Bool, v != TVPlayer.shared.gapless { TVPlayer.shared.gapless = v }
            if let v = tog["replaygain"] as? Bool, v != TVPlayer.shared.replaygain { TVPlayer.shared.replaygain = v }
        }
        if let v = rec["playlistTint"] as? [String: Any] { prefs.playlistTint = v.compactMapValues { $0 as? String } }
        if let v = rec["playlistSort"] as? [String: Any] { prefs.playlistSort = v.compactMapValues { $0 as? String } }
        // smart-list identity (serverId + name) from the phone's createdLists — drives the
        // "smart playlists" section filter (materialized smart lists are plain server playlists)
        if let lists = rec["createdLists"] as? [[String: Any]] {
            let ids = lists.filter { ($0["smart"] as? Bool) == true }
                .flatMap { [$0["serverId"] as? String, $0["name"] as? String].compactMap { $0 } }
            UserDefaults.standard.set(ids, forKey: "smartListIds")
        }
        synced = local()
    }

    /// drop records at/behind this device's state; heal the cloud when it's older (phone parity)
    private static func applyIfNewer(_ rec: [String: Any]) {
        if let ts = rec["updatedAt"] as? Double, ts <= stamp {
            if ts < stamp, prefs.icloudSync { push(full: true) } // heal: the cloud lags this device
            return
        }
        apply(rec)
        if let ts = rec["updatedAt"] as? Double { stamp = ts }
    }

    /// debounced push on any synced-pref change (no-op while receiving or when sync is off)
    static func touch() {
        guard prefs.icloudSync, !applying else { return }
        work?.cancel()
        let w = DispatchWorkItem { push() }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    /// "sync settings" ON: an existing cloud record wins (explicit pull — stamps don't gate it);
    /// an empty pull may just be a not-yet-downloaded KVS mirror, so wait before uploading defaults.
    static func enable() {
        prefs.icloudSync = true
        store.synchronize()
        if let rec = record() {
            apply(rec)
            if let ts = rec["updatedAt"] as? Double { stamp = ts }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard prefs.icloudSync else { return } // toggled off meanwhile
            if let rec = record() { applyIfNewer(rec) } else { push(full: true) }
        }
    }

    /// launch: apply the cloud copy if newer + follow external changes
    static func start() {
        synced = savedSynced() ?? local() // first launch with this build: assume in sync
        // registered even without iCloud: signing in later must still deliver changes
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: store, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard prefs.icloudSync, let rec = record() else { return }
                applyIfNewer(rec)
            }
        }
        watch = PrefWatch(keys: ["gapless", "replaygain"])
        guard available else { return }
        store.synchronize()
        if prefs.icloudSync, let rec = record() { applyIfNewer(rec) }
        if prefs.icloudSync { push() } // upload what changed while iCloud was unavailable (no-op if nothing)
    }
    private static var watch: PrefWatch?
}

/// gapless/replaygain live on TVPlayer (toggled in the Signal sheet) and don't route through
/// TVPrefs — KVO on their defaults keys folds them into the debounced push. Delivery is
/// synchronous on the writing (main) thread, so the `applying` guard still suppresses echo
/// while a cloud record is being applied. Lives for the app's lifetime — no removeObserver.
private final class PrefWatch: NSObject {
    let keys: [String]
    init(keys: [String]) {
        self.keys = keys
        super.init()
        for k in keys { UserDefaults.standard.addObserver(self, forKeyPath: k, options: [], context: nil) }
    }
    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        MainActor.assumeIsolated { TVCloudSync.touch() }
    }
}

extension View {
    /// flat near-black screen background, TE style
    func teScreen() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).background(TE.bg.ignoresSafeArea())
    }
}

// MARK: - TE focus styles (replace the glossy tvOS defaults: flat fills, radius ≤4, accent focus ring)

/// Flat TE key/row. `filled`: hairline box when idle (keys); false = bare row that lights on focus.
struct TEButtonStyle: ButtonStyle {
    var filled = true
    var scale: CGFloat = 1.04
    func makeBody(configuration: Configuration) -> some View { Focusable(configuration: configuration, filled: filled, scale: scale) }
    private struct Focusable: View {
        let configuration: Configuration
        let filled: Bool
        let scale: CGFloat
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 4).fill(focused ? TE.lit : (filled ? TE.panel : .clear)))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(focused ? TE.accent : (filled ? TE.hair : .clear), lineWidth: focused ? 2 : 1))
                .scaleEffect(focused ? scale : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.spring(duration: 0.2, bounce: 0), value: focused)
        }
    }
}

/// Accent-filled TE key (connect / play). Focused = brighter + white ring + slight scale.
struct TEAccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Focusable(configuration: configuration) }
    private struct Focusable: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 4).fill(TE.accent).brightness(focused ? 0.1 : 0))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(TE.ink.opacity(focused ? 0.9 : 0), lineWidth: 2)) // ink, not white — visible on the light bg too
                .scaleEffect(focused ? 1.02 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.spring(duration: 0.2, bounce: 0), value: focused)
        }
    }
}

/// Album/art card: square art, radius 3, hairline border; focus = accent ring + scale (no tvOS lift).
/// `circle`: artist art, the one round shape.
struct TECardStyle: ButtonStyle {
    var circle = false
    func makeBody(configuration: Configuration) -> some View { Focusable(configuration: configuration, circle: circle) }
    private struct Focusable: View {
        let configuration: Configuration
        let circle: Bool
        @Environment(\.isFocused) private var focused
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: circle ? 9999 : 3)
            configuration.label
                .clipShape(shape)
                .overlay(shape.stroke(focused ? TE.accent : TE.hair, lineWidth: focused ? 2 : 1))
                .scaleEffect(focused ? 1.05 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.spring(duration: 0.2, bounce: 0), value: focused)
        }
    }
}

func mmss(_ s: Double) -> String {
    guard s.isFinite, s >= 0 else { return "0:00" }
    let t = Int(s); return "\(t / 60):" + String(format: "%02d", t % 60)
}

// MARK: - screen header (phone pattern: mono uppercase accent eyebrow + big light lowercase title)

struct TVTitle: View {
    let eyebrow: LocalizedStringKey
    var title: LocalizedStringKey? = nil // fixed word → lowercased
    var name: String? = nil              // data (album/artist names) → verbatim

    init(_ eyebrow: LocalizedStringKey, _ title: LocalizedStringKey) { self.eyebrow = eyebrow; self.title = title }
    init(_ eyebrow: LocalizedStringKey, name: String) { self.eyebrow = eyebrow; self.name = name }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(eyebrow).font(tvMono(22)).tracking(5).textCase(.uppercase).foregroundStyle(TE.accentText)
            Group {
                if let title { Text(title).textCase(.lowercase) } else { Text(verbatim: name ?? "") }
            }
            .font(.system(size: 52, weight: .light)).tracking(-1)
            .foregroundStyle(TE.ink).lineLimit(1)
        }
    }
}

// MARK: - root: custom TE top bar (replaces the system TabView chrome)

struct TVRoot: View {
    var onSignOut: () -> Void = {}
    // argument-domain override ("-initialTab 5") so tooling can open a tab directly; 0 otherwise
    @State private var tab = UserDefaults.standard.integer(forKey: "initialTab")
    @FocusState private var barFocus: Int?
    @Namespace private var barNS
    @Environment(TVPlayer.self) private var player
    private let prefs = TVPrefs.shared
    @State private var offline = !NetPath.isOnline
    @State private var visited: Set<Int> = []
    private let router = TVRouter.shared

    private var tabs: [(id: Int, label: LocalizedStringKey)] {
        var t: [(Int, LocalizedStringKey)] = [(0, "Discover"), (1, "Library"), (2, "Search")]
        if prefs.secRadio { t.append((3, "Radio")) } // sections toggle hides the whole tab
        t += [(4, "Now Playing"), (5, "Settings")]
        return t
    }

    var body: some View {
        let items = tabs
        let active = items.contains { $0.id == tab } ? tab : 0 // hidden tab (radio off) → Discover
        VStack(spacing: 0) {
            topBar(items, active: active)
            // every visited tab stays mounted: a fresh NavigationStack per switch threw away the
            // Library section/path and the search query. Inactive tabs are invisible, disabled
            // (focus can't reach them) and hidden from VoiceOver.
            ZStack {
                ForEach(items.filter { visited.contains($0.id) || $0.id == active }, id: \.id) { t in
                    let on = t.id == active
                    tabContent(t.id)
                        .opacity(on ? 1 : 0)
                        .disabled(!on)
                        .allowsHitTesting(on)
                        .accessibilityHidden(!on)
                }
            }
            .focusSection()
        }
        .background(TE.bg.ignoresSafeArea())
        // ponytail: click-to-select, not select-on-focus — the focus engine's first landing is
        // nondeterministic at launch (it stomped "-initialTab"), and traveling the bar shouldn't
        // load every tab it crosses; the accent underline marks the active tab regardless of focus
        .defaultFocus($barFocus, active)
        .onChange(of: active, initial: true) { _, a in visited.insert(a) }
        // explicit play (row select / radio / episode — not auto-advance) → jump to Now Playing
        // (the phone opens its player on play too); the other tabs keep their state underneath
        .onChange(of: player.playedToken) { _, _ in tab = 4 }
        // a dropped network used to surface only as scattered "Couldn't load" states
        .overlay(alignment: .bottom) {
            if offline {
                Text("No internet connection").font(tvMono(22)).textCase(.uppercase)
                    .foregroundStyle(TE.ink).padding(.horizontal, 28).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 4).fill(TE.panel))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(TE.hair, lineWidth: 1))
                    .padding(.bottom, 40)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NetPath.changed).receive(on: DispatchQueue.main)) { _ in
            offline = !NetPath.isOnline
        }
        .fullScreenCover(isPresented: Binding(get: { router.addToPlaylist != nil }, set: { if !$0 { router.addToPlaylist = nil } })) {
            if let t = router.addToPlaylist {
                TVTrackMenuSheet(song: t, playlistsOnly: true).presentationBackground(.clear)
            }
        }
    }

    @ViewBuilder private func tabContent(_ id: Int) -> some View {
        switch id {
        case 1: tabStack(id) { LibraryView() }
        case 2: tabStack(id) { SearchView() }
        case 3: tabStack(id) { RadioView() }
        case 4: tabStack(id) { NowPlayingScreen() }
        case 5: tabStack(id) { SettingsView(onSignOut: onSignOut) }
        default: tabStack(id) { DiscoverView() }
        }
    }

    /// Menu at a tab's ROOT moves focus to the chip bar instead of quitting — the system TabView's
    /// two-step exit, which a custom bar doesn't get for free. The bar leaves Menu unhandled, so the
    /// second press still exits. onExitCommand rides the stack's ROOT content ONLY: a pushed screen
    /// sits above it in the nav controller (never inside it), so Menu there keeps popping natively.
    private func tabStack<C: View>(_ active: Int, @ViewBuilder _ content: () -> C) -> some View {
        NavigationStack { content().onExitCommand { barFocus = active } }
    }

    /// flat TE bar: brand block, mono uppercase tracked labels, accent underline on the active
    /// tab, hairline below. focusScope + prefersDefaultFocus = focus returns to the active tab.
    private func topBar(_ items: [(id: Int, label: LocalizedStringKey)], active: Int) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 14) {
                BrandMark(side: 40) // corner crosses stop reading below ~40pt from the couch
                Text(verbatim: "ARMPIT").font(tvMono(22)).tracking(5).foregroundStyle(TE.ink)
            }
            .padding(.trailing, 30)
            ForEach(items, id: \.id) { t in
                barItem(t.id, t.label, active: active)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 64)
        .padding(.top, 26).padding(.bottom, 0)
        .background(TE.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
        .focusSection()
        .focusScope(barNS)
    }

    private func barItem(_ id: Int, _ label: LocalizedStringKey, active: Int) -> some View {
        let on = active == id
        return Button { tab = id } label: {
            VStack(spacing: 10) {
                Text(label)
                    .font(tvMono(23)).textCase(.uppercase).tracking(2)
                    .foregroundStyle(on ? TE.ink : TE.muted)
                Rectangle().fill(on ? TE.accent : .clear).frame(height: 4)
            }
            .padding(.horizontal, 18).padding(.top, 12)
        }
        .buttonStyle(TVTabStyle())
        .focused($barFocus, equals: id)
        .prefersDefaultFocus(on, in: barNS)
    }
}

/// The app icon's mark: accent rounded square with a cream "+" registration mark in each corner.
/// Proportions measured off Resources/…/AppIcon-1024.png (520px square): corner radius 11.5%,
/// cross centers 13.4% in from each edge, arms 11.5% long. The old mark was a bare square.
private struct BrandMark: View {
    let side: CGFloat
    var body: some View {
        let inset = side * 0.134, arm = side * 0.115
        RoundedRectangle(cornerRadius: side * 0.115, style: .continuous)
            .fill(TE.accent)
            .overlay {
                Path { p in
                    for cx in [inset, side - inset] {
                        for cy in [inset, side - inset] {
                            p.move(to: CGPoint(x: cx - arm / 2, y: cy)); p.addLine(to: CGPoint(x: cx + arm / 2, y: cy))
                            p.move(to: CGPoint(x: cx, y: cy - arm / 2)); p.addLine(to: CGPoint(x: cx, y: cy + arm / 2))
                        }
                    }
                }
                // icon cream over the accent; min 1.5pt so the marks survive at top-bar size
                .stroke(TE.cream.opacity(0.87), style: StrokeStyle(lineWidth: max(1.5, side * 0.017), lineCap: .round))
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true) // decorative; the ARMPIT wordmark beside it carries the name
    }
}

/// top-bar tab: flat — focus = lit fill; the accent underline marks the active tab
private struct TVTabStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Focusable(configuration: configuration) }
    private struct Focusable: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 4).fill(focused ? TE.lit : .clear))
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.spring(duration: 0.2, bounce: 0), value: focused)
        }
    }
}

// MARK: - track context menu (long-press on any track row)

/// App-level sheet requests from places that can't present one (a contextMenu item). TVRoot presents.
@Observable final class TVRouter {
    static let shared = TVRouter()
    var addToPlaylist: SongDTO?
}

extension View {
    /// Play next / add to queue / song radio / add to playlist / favorite. `onStar` writes the
    /// optimistic starred value back into the caller's local array (reverted on server failure).
    /// The optional handlers only exist where they mean something: queue rows (remove, move) and
    /// a manual playlist's rows (remove from playlist). The same items ride VoiceOver's actions
    /// rotor — a long-press menu is otherwise undiscoverable.
    func trackMenu(_ t: SongDTO, player: TVPlayer, onRemove: (() -> Void)? = nil,
                   onMoveUp: (() -> Void)? = nil, onMoveDown: (() -> Void)? = nil,
                   onRemoveFromPlaylist: (() -> Void)? = nil,
                   onStar: @escaping (Bool) -> Void) -> some View {
        @ViewBuilder func items() -> some View {
            Button { player.playNext(t) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { player.addToQueue(t) } label: { Label("Add to queue", systemImage: "text.append") }
            Button { player.playSimilar(t) } label: { Label("Play similar", systemImage: "dot.radiowaves.left.and.right") }
            Button { TVRouter.shared.addToPlaylist = t } label: { Label("Add to playlist", systemImage: "text.badge.plus") }
            if TVPrefs.shared.showRatings { // the phone's "favorite button" toggle
                Button {
                    let loved = t.starred != nil
                    onStar(!loved)
                    Task {
                        do {
                            if loved { try await getClient().unstar(t.id, type: "song") }
                            else { try await getClient().star(t.id, type: "song") }
                        } catch { onStar(loved) }
                    }
                } label: {
                    Label(t.starred == nil ? "Favorite" : "Remove favorite", systemImage: t.starred == nil ? "star" : "star.fill")
                }
            }
            if let onMoveUp { Button(action: onMoveUp) { Label("Move up", systemImage: "arrow.up") } }
            if let onMoveDown { Button(action: onMoveDown) { Label("Move down", systemImage: "arrow.down") } }
            if let onRemove {
                Button(role: .destructive, action: onRemove) { Label("Remove from queue", systemImage: "minus.circle") }
            }
            if let onRemoveFromPlaylist {
                Button(role: .destructive, action: onRemoveFromPlaylist) { Label("Remove from playlist", systemImage: "minus.circle") }
            }
        }
        return contextMenu { items() }.accessibilityActions { items() }
    }
}

// MARK: - shared bits (section header, chip, long-press hint)

/// The phone's sectionLabel: muted tracked mono, no marker.
func tvSection(_ title: LocalizedStringKey) -> some View {
    Text(title).font(tvMono(22)).textCase(.uppercase).tracking(2).foregroundStyle(TE.muted)
}

/// The one TE chip: selected = accent fill + onAccent label + .isSelected; idle = muted label.
/// Focus ring comes from TEButtonStyle.
struct TEChip: View {
    let label: Text
    let on: Bool
    var height: CGFloat = 56
    let action: () -> Void
    init(_ key: LocalizedStringKey, on: Bool, height: CGFloat = 56, action: @escaping () -> Void) {
        label = Text(key); self.on = on; self.height = height; self.action = action
    }
    init(verbatim s: String, on: Bool, height: CGFloat = 56, action: @escaping () -> Void) {
        label = Text(verbatim: s); self.on = on; self.height = height; self.action = action
    }
    var body: some View {
        Button(action: action) {
            label.font(tvMono(22)).textCase(.uppercase)
                .foregroundStyle(on ? TE.onAccent : TE.muted)
                .padding(.horizontal, 24).frame(height: height)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? TE.accent : .clear))
        }
        .buttonStyle(TEButtonStyle(scale: 1.02))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The track menu is a long-press: say so under every track list.
struct TVHoldHint: View {
    var body: some View {
        Text("hold select for options").font(tvMono(22)).foregroundStyle(TE.muted)
            .padding(.top, 20).padding(.horizontal, 24)
            .accessibilityHidden(true) // VoiceOver gets the same items as row actions
    }
}

// MARK: - track row (track lists, favorites, search, artist top songs)

struct TVSongRow: View {
    let t: SongDTO
    var index: Int? = nil
    var onRemoveFromPlaylist: (() -> Void)? = nil
    let onPlay: () -> Void
    let onStar: (Bool) -> Void
    @Environment(TVPlayer.self) private var player

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 28) {
                if let index {
                    Text(String(format: "%02d", index + 1)).font(tvMono(22)).foregroundStyle(TE.muted)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(.system(size: 28)).foregroundStyle(TE.ink).lineLimit(1)
                    Text(t.artist ?? "").font(tvMono(22)).foregroundStyle(TE.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if player.current?.id == t.id {
                    Rectangle().fill(TE.accent).frame(width: 10, height: 10) // flat TE marker
                }
                Text(mmss(Double(t.duration ?? 0))).font(tvMono(22)).foregroundStyle(TE.muted)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
        .trackMenu(t, player: player, onRemoveFromPlaylist: onRemoveFromPlaylist, onStar: onStar)
    }
}

// MARK: - generated playlist cover (phone-assigned palette tint + mono initials, synced via iCloud)

struct TVGenCover: View {
    let hex: String
    let text: String
    var body: some View {
        let ink = Color(hex: inkOn(hex))
        ZStack {
            Rectangle().fill(Color(hex: hex))
            Text(verbatim: String(text.prefix(2)).uppercased())
                .font(.custom("JetBrainsMono-Regular", size: 24)).tracking(1)
                .foregroundStyle(ink)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// In-playlist sort (phone parity — Sources/API/DataStore.swift sortPlaylistTracks; SongDTO here).
/// "order" = server order; never-played ("") sink last; ISO dates compare lexicographically.
func tvSortTracks(_ arr: [SongDTO], _ key: String) -> [SongDTO] {
    switch key {
    case "title": return arr.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    case "artist": return arr.sorted { ($0.artist ?? "").localizedCompare($1.artist ?? "") == .orderedAscending }
    case "added": return arr.sorted { ($0.created ?? "") > ($1.created ?? "") }
    case "played": return arr.sorted { ($0.played ?? "") > ($1.played ?? "") }
    default: return arr
    }
}
let TV_PLAYLIST_SORTS: [(key: String, label: LocalizedStringKey)] =
    [("order", "Playlist order"), ("title", "A–Z"), ("artist", "Artist"), ("added", "Date added"), ("played", "Last played")]

// MARK: - artwork (ArtStore-backed; AsyncImage would bypass the self-signed trust)

struct TVArt: View {
    let coverArt: String?
    var px: Int = 500
    @State private var img: UIImage?

    var body: some View {
        ZStack {
            // no cover = flat palette swatch, like the phone's Art (DESIGN "Placeholder art")
            Rectangle().fill(Color(hex: artSwatch(coverArt ?? "")))
            if let img { Image(uiImage: img).resizable().scaledToFill() }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .task(id: coverArt) { img = await ArtStore.shared.image(coverArt, size: px) }
    }
}

// MARK: - album card (rails + grid; .card gives the tvOS focus scale for free)

struct AlbumCell: View {
    let album: AlbumDTO
    var width: CGFloat? // fixed for rails; nil fills the grid column
    var focus: FocusState<String?>.Binding? = nil // A–Z jump target (grid only)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let link = NavigationLink { TrackList(source: .album(album.id), title: album.name) } label: {
                TVArt(coverArt: album.coverArt)
                    .overlay(alignment: .topTrailing) { // phone AlbumTile: accent dot when favorited
                        if album.starred != nil {
                            Circle().fill(TE.accent).frame(width: 16, height: 16)
                                .overlay(Circle().stroke(TE.swatchEdge, lineWidth: 2)).padding(12)
                        }
                    }
            }
            .buttonStyle(TECardStyle())
            // the name/artist Texts sit outside the link — without this it announces as a bare "button"
            .accessibilityLabel(Text(verbatim: album.name + (album.artist.map { ", \($0)" } ?? "")))
            .accessibilityValue(album.starred != nil ? Text("Favorite") : Text(verbatim: "")) // the dot is color-only
            if let focus { link.focused(focus, equals: album.id) } else { link }
            Text(album.name)
                .font(.system(size: 22))
                .foregroundStyle(TE.ink).lineLimit(1)
            Text(album.artist ?? "")
                .font(tvMono(22))
                .foregroundStyle(TE.muted).lineLimit(1)
        }
        .frame(width: width)
    }
}

/// A–Z bucket for the jump rows: folded first letter, everything else "#".
func tvLetter(_ s: String) -> String {
    let f = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased().prefix(1)
    return f.count == 1 && f >= "A" && f <= "Z" ? String(f) : "#"
}

/// Letters present in `keys`, A–Z then "#" — the jump row only offers buckets that exist.
/// Alphabetical, not list order: the server sorts by sort-name ("The Butcher's…" under B).
func tvLetters(_ keys: [String]) -> [String] {
    Set(keys.map(tvLetter)).sorted { ($0 == "#" ? "~" : $0) < ($1 == "#" ? "~" : $1) }
}

/// Row of letter keys over a long list: select = scroll to and focus the first item in that bucket.
struct TVJumpRow: View {
    let letters: [String]
    let jump: (String) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(letters, id: \.self) { l in
                Button { jump(l) } label: {
                    Text(verbatim: l).font(tvMono(22)).foregroundStyle(TE.muted).frame(width: 50, height: 50)
                }
                .buttonStyle(TEButtonStyle(filled: false, scale: 1.08))
            }
            Spacer(minLength: 0)
        }
        .focusSection()
    }
}

// MARK: - discover (home: four getAlbumList2 rails)

struct DiscoverView: View {
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                TVTitle("Discover", "home").padding(.horizontal, 64)
                AlbumRail(title: "Jump back in", type: "recent")
                AlbumRail(title: "Most played", type: "frequent")
                AlbumRail(title: "Surprise me", type: "random")
                AlbumRail(title: "Recently added", type: "newest")
            }
            .padding(.vertical, 40)
        }
        .teScreen()
    }
}

/// "Couldn't load" + a focusable Retry: with nothing to land focus on, a failed load was final
/// until the screen was rebuilt.
struct TVLoadFailed: View {
    var size: CGFloat = 28
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Couldn't load").font(.custom("JetBrainsMono-Regular", size: size)).foregroundStyle(TE.muted)
            Button(action: retry) {
                Text("Retry").font(.custom("JetBrainsMono-Regular", size: size)).padding(.horizontal, 28).padding(.vertical, 12)
            }
            .buttonStyle(TEButtonStyle(filled: false))
        }
    }
}

struct AlbumRail: View {
    let title: LocalizedStringKey
    let type: String
    @State private var albums: [AlbumDTO]?
    @State private var failed = false
    @State private var attempt = 0 // Retry bumps it to re-run the .task

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            tvSection(title).padding(.horizontal, 64)
            if failed {
                TVLoadFailed(size: 22) { failed = false; attempt += 1 }
                    .padding(.horizontal, 64).padding(.vertical, 24)
            } else if let albums {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 36) {
                        ForEach(albums, id: \.id) { AlbumCell(album: $0, width: 240) }
                    }
                    .padding(.horizontal, 64)
                    .padding(.vertical, 28) // headroom for the focus scale
                }
                .scrollClipDisabled()
            } else {
                ProgressView().padding(.horizontal, 64).padding(.vertical, 24)
            }
        }
        .task(id: attempt) { do { albums = try await getClient().getAlbumList2(type, size: 20) } catch { failed = true } }
    }
}

// MARK: - albums grid (phone sort options + A–Z jump row)

let TV_ALBUM_SORTS: [(key: String, label: LocalizedStringKey, type: String)] = [
    ("name", "A–Z", "alphabeticalByName"), ("artist", "Artist", "alphabeticalByArtist"), ("newest", "Newest", "newest"),
    ("recent", "Recently played", "recent"), ("frequent", "Most played", "frequent"), ("highest", "Top rated", "highest"),
    ("random", "Random", "random")]

struct AlbumsGrid: View {
    @State private var albums: [AlbumDTO]?
    /// jump row: letters + first album id per letter, rebuilt per load (not per body pass)
    @State private var letters: [String] = []
    @State private var jumpIds: [String: String] = [:]
    @State private var failed = false
    @State private var attempt = 0
    @AppStorage("tvSortAlbums") private var sort = "name"
    @FocusState private var focused: String?
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 36), count: 6)

    /// the jump row's key per album — only the two alphabetical sorts have one
    private func letterKey(_ a: AlbumDTO) -> String? {
        switch sort { case "name": a.name; case "artist": a.artist ?? ""; default: nil }
    }

    private func index() {
        var ids: [String: String] = [:]
        for a in albums ?? [] { if let k = letterKey(a) { let l = tvLetter(k); if ids[l] == nil { ids[l] = a.id } } }
        jumpIds = ids; letters = tvLetters(Array(ids.keys))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ForEach(TV_ALBUM_SORTS, id: \.key) { o in
                    TEChip(o.label, on: sort == o.key) { sort = o.key }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 64).padding(.vertical, 10)
            .focusSection()
            if let albums {
                ScrollViewReader { proxy in
                    if !letters.isEmpty {
                        TVJumpRow(letters: letters) { l in
                            guard let id = jumpIds[l] else { return }
                            proxy.scrollTo(id, anchor: .top)
                            DispatchQueue.main.async { focused = id } // after the lazy grid realizes it
                        }
                        .padding(.horizontal, 64)
                    }
                    ScrollView {
                        LazyVGrid(columns: cols, alignment: .leading, spacing: 44) {
                            ForEach(albums, id: \.id) { AlbumCell(album: $0, focus: $focused) }
                        }
                        .padding(.horizontal, 64)
                        .padding(.vertical, 40)
                    }
                    .scrollClipDisabled()
                }
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .teScreen()
        .task(id: "\(attempt)|\(sort)") {
            albums = nil; failed = false; letters = []; jumpIds = [:]
            let type = TV_ALBUM_SORTS.first { $0.key == sort }?.type ?? "alphabeticalByName"
            do {
                // first page paints at once; the rest append as they land. offset counts what the
                // server returned, not the deduped total (ids can repeat across pages).
                // random: one page — paging a random list just repeats it
                // Paging mirrors DataStore.pageAll: advance by what came back, stop on a page with nothing new
                // (servers cap pages below 500; one ignoring offset would loop forever)
                var page = try await getClient().getAlbumList2(type, size: 500), off = page.count
                albums = page; index()
                var seen = Set(page.map(\.id))
                while type != "random" {
                    page = try await getClient().getAlbumList2(type, size: 500, offset: off); off += page.count
                    let fresh = page.filter { seen.insert($0.id).inserted }
                    if fresh.isEmpty { break }
                    albums? += fresh
                }
                index()
            } catch { if !Task.isCancelled { failed = albums == nil } } // albums already shown win over failed
        }
    }
}

// MARK: - playlists

struct PlaylistsList: View {
    @State private var items: [PlaylistDTO]?
    @State private var failed = false
    @State private var attempt = 0

    /// sections.smart off → hide the phone's materialized smart lists (identified via the synced
    /// createdLists smart ids; without a synced record there's nothing to tell them apart by)
    private func visible(_ items: [PlaylistDTO]) -> [PlaylistDTO] {
        guard !TVPrefs.shared.secSmart,
              let ids = UserDefaults.standard.stringArray(forKey: "smartListIds"), !ids.isEmpty else { return items }
        let hide = Set(ids)
        return items.filter { !hide.contains($0.id) && !hide.contains($0.name) }
    }

    var body: some View {
        let smart = Set(UserDefaults.standard.stringArray(forKey: "smartListIds") ?? [])
        Group {
            if let items {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible(items), id: \.id) { p in
                            NavigationLink { TrackList(source: .playlist(p.id), title: p.name) } label: {
                                HStack(spacing: 24) {
                                    Group { // phone-generated cover tint wins over the server mosaic
                                        if let tint = TVPrefs.shared.playlistTint[p.id] ?? TVPrefs.shared.playlistTint[p.name] {
                                            TVGenCover(hex: tint, text: p.name)
                                        } else {
                                            TVArt(coverArt: p.coverArt, px: 200)
                                        }
                                    }
                                        .frame(width: 80, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.hair, lineWidth: 1))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(p.name)
                                            .font(.system(size: 28))
                                            .foregroundStyle(TE.ink).lineLimit(1)
                                        Text("\(p.songCount ?? 0) tracks")
                                            .font(.custom("JetBrainsMono-Regular", size: 22))
                                            .foregroundStyle(TE.muted)
                                    }
                                    Spacer(minLength: 0)
                                    if smart.contains(p.id) || smart.contains(p.name) { // phone PlaylistDetail badge
                                        Text("✸ smart · auto").font(tvMono(22)).textCase(.uppercase).tracking(2).foregroundStyle(TE.accentText)
                                    }
                                }
                                .padding(.horizontal, 24).padding(.vertical, 14)
                                .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                            }
                            .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
                        }
                    }
                    .padding(.horizontal, 64).padding(.vertical, 40)
                }
                .scrollClipDisabled()
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .teScreen()
        .task(id: attempt) { do { items = try await getClient().getPlaylists() } catch { failed = true } }
    }
}

// MARK: - internet radio (flat rows → live stream, bypasses the queue)

struct RadioView: View {
    @Environment(TVPlayer.self) private var player
    @State private var stations: [RadioStationDTO]?
    @State private var failed = false
    @State private var attempt = 0
    @State private var badURL = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TVTitle("Radio", "stations")
                .padding(.horizontal, 64).padding(.top, 30)
            if badURL {
                Text("Couldn't load").font(.custom("JetBrainsMono-Regular", size: 22)).foregroundStyle(TE.danger)
                    .padding(.horizontal, 64).padding(.top, 12)
            }
            content
        }
        .teScreen()
        .task(id: attempt) { do { stations = try await getClient().getInternetRadioStations() } catch { failed = true } }
    }

    private var content: some View {
        Group {
            if let stations {
                if stations.isEmpty {
                    Text("No radio stations")
                        .font(.custom("JetBrainsMono-Regular", size: 28)).foregroundStyle(TE.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(stations, id: \.id) { st in
                                Button {
                                    // a malformed stream URL used to click into nothing at all
                                    if let u = URL(string: st.streamUrl) { badURL = false; player.playStream(url: u, title: st.name) }
                                    else { badURL = true }
                                } label: {
                                    HStack(spacing: 24) {
                                        Icon(name: "radioBig", size: 30, color: TE.muted).accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(st.name)
                                                .font(.system(size: 28))
                                                .foregroundStyle(TE.ink).lineLimit(1)
                                            Text(verbatim: st.streamUrl)
                                                .font(.custom("JetBrainsMono-Regular", size: 22))
                                                .foregroundStyle(TE.muted).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        if player.radioTitle == st.name {
                                            Rectangle().fill(TE.accent).frame(width: 10, height: 10)
                                        }
                                    }
                                    .padding(.horizontal, 24).padding(.vertical, 16)
                                    .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                                }
                                .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
                            }
                        }
                        .padding(.horizontal, 64).padding(.vertical, 40)
                    }
                    .scrollClipDisabled()
                }
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - track list (album / playlist / favorites); select a row → play from that index

enum TVSource { case album(String), playlist(String), starred, genre(String) }

struct TrackList: View {
    let source: TVSource
    let title: String
    @Environment(TVPlayer.self) private var player
    @State private var songs: [SongDTO]?
    @State private var album: AlbumDTO? // album source: header meta + star
    @State private var albumStarred = false
    @State private var failed = false
    @State private var attempt = 0
    @State private var q = ""
    @State private var searchEditing: Int?
    @State private var removeFailed = false

    private var eyebrow: LocalizedStringKey {
        switch source {
        case .album: "Album"; case .playlist: "Playlist"; case .starred: "Favorites"; case .genre: "Genre"
        }
    }

    private var playlistId: String? { if case .playlist(let id) = source { id } else { nil } }
    private var isSmart: Bool {
        guard let id = playlistId else { return false }
        let smartIds = UserDefaults.standard.stringArray(forKey: "smartListIds") ?? []
        return smartIds.contains(id) || smartIds.contains(title)
    }
    /// phone parity: smart lists key their per-playlist state by NAME, manual ones by id
    private var sortStoreKey: String? {
        guard let id = playlistId else { return nil }
        return isSmart ? title : id
    }
    private var sortKey: String { sortStoreKey.flatMap { TVPrefs.shared.playlistSort[$0] } ?? "order" }

    /// what the list shows for playlists: per-playlist sort, then the search filter. Each entry keeps
    /// its index in the server order — songIndexToRemove is positional.
    private func shown(_ songs: [SongDTO]) -> [(orig: Int, t: SongDTO)] {
        let all = songs.enumerated().map { (orig: $0.offset, t: $0.element) }
        guard playlistId != nil else { return all }
        var arr = all
        if sortKey != "order" { // stable: re-pair the sorted songs with their original slots in order
            var pool = Dictionary(grouping: all, by: { $0.t.id })
            arr = tvSortTracks(songs, sortKey).compactMap { t in pool[t.id]?.isEmpty == false ? pool[t.id]!.removeFirst() : nil }
        }
        let query = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            arr = arr.filter { $0.t.title.localizedCaseInsensitiveContains(query) || ($0.t.artist ?? "").localizedCaseInsensitiveContains(query) }
        }
        return arr
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TVTitle(eyebrow, name: title)
                .padding(.horizontal, 64).padding(.top, 30)
            if let album { albumMeta(album).padding(.horizontal, 64).padding(.top, 6) }
            if let songs {
                let visible = shown(songs)
                let tracks = visible.map(\.t)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if tracks.count > 1 || album != nil { playKeys(tracks) }
                        if playlistId != nil, songs.count > 1 { playlistTools }
                        if removeFailed {
                            Text("Couldn't remove from playlist").font(tvMono(22)).foregroundStyle(TE.danger)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 16)
                        }
                        // \.offset: a playlist can hold the same song twice, and duplicate ids break ForEach
                        ForEach(Array(visible.enumerated()), id: \.offset) { i, e in
                            TVSongRow(t: e.t, index: i,
                                      onRemoveFromPlaylist: playlistId != nil && !isSmart ? { removeFromPlaylist(e.orig) } : nil) {
                                player.play(tracks, at: i)
                            } onStar: { on in
                                // every copy: the same song can sit in the list more than once
                                for j in self.songs?.indices ?? 0..<0 where self.songs?[j].id == e.t.id { self.songs?[j].starred = on ? "1" : nil }
                            }
                        }
                        if visible.isEmpty, !q.isEmpty {
                            Text("no matches").font(tvMono(24)).foregroundStyle(TE.muted).padding(.vertical, 24)
                        }
                        if !visible.isEmpty { TVHoldHint().frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    .padding(.horizontal, 64).padding(.vertical, 40)
                }
                .scrollClipDisabled()
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .teScreen()
        .task(id: attempt) {
            do {
                switch source {
                case .album(let id):
                    let a = try await getClient().getAlbum(id)
                    album = a; albumStarred = a.starred != nil
                    songs = a.song ?? []
                case .playlist(let id): songs = try await getClient().getPlaylist(id).entry ?? []
                case .starred: songs = try await getClient().getStarred2().song
                case .genre(let g): // paged like AlbumsGrid: server offset, deduped append
                    var page = try await getClient().getSongsByGenre(g, count: 200), off = page.count
                    songs = page
                    while page.count == 200 {
                        page = try await getClient().getSongsByGenre(g, count: 200, offset: off); off += page.count
                        let seen = Set((songs ?? []).map(\.id))
                        songs? += page.filter { !seen.contains($0.id) }
                    }
                }
            } catch { failed = true }
        }
    }

    /// phone AlbumDetail meta: artist · year · N tracks · duration
    private func albumMeta(_ a: AlbumDTO) -> some View {
        let secs = a.duration ?? (songs ?? []).reduce(0) { $0 + ($1.duration ?? 0) }
        let n = a.songCount ?? songs?.count ?? 0
        var parts = [a.artist ?? ""]
        if let y = a.year, y > 0 { parts.append("\(y)") }
        parts.append(String(localized: "\(n) tracks"))
        if secs > 0 { parts.append(tvDuration(secs)) }
        return Text(verbatim: parts.filter { !$0.isEmpty }.joined(separator: " · "))
            .font(tvMono(22)).foregroundStyle(TE.muted).lineLimit(1)
    }

    /// start the whole list — the artist hero's accent key, plus the phone's shuffle square
    /// (playShuffled: turn shuffle on, random pick first); albums add star + go-to-artist keys
    private func playKeys(_ visible: [SongDTO]) -> some View {
        HStack(spacing: 16) {
            Button { player.play(visible, at: 0) } label: {
                HStack(spacing: 14) {
                    Icon(name: "play", size: 24, color: TE.onAccent)
                    Text("play all")
                        .font(tvMono(22)).textCase(.uppercase).tracking(2)
                        .foregroundStyle(TE.onAccent)
                }
                .padding(.horizontal, 36).frame(height: 64)
            }
            .buttonStyle(TEAccentButtonStyle())
            .disabled(visible.isEmpty)
            Button { player.playShuffled(visible) } label: {
                Icon(name: "shuffle", size: 24, color: TE.ink).frame(width: 64, height: 64)
            }
            .buttonStyle(TEButtonStyle(scale: 1.04))
            .accessibilityLabel(iconLabel("shuffle"))
            .disabled(visible.count < 2)
            if let album {
                Button { toggleAlbumStar(album.id) } label: {
                    Icon(name: "star", size: 26, color: albumStarred ? TE.accentText : TE.ink, filled: albumStarred)
                        .frame(width: 64, height: 64)
                }
                .buttonStyle(TEButtonStyle(scale: 1.04))
                .accessibilityLabel(iconLabel("star"))
                .accessibilityAddTraits(albumStarred ? .isSelected : [])
                if let aid = album.artistId {
                    NavigationLink { TVArtistView(artist: ArtistDTO(id: aid, name: album.artist ?? "")) } label: {
                        Icon(name: "goArtist", size: 26, color: TE.ink).frame(width: 64, height: 64)
                    }
                    .buttonStyle(TEButtonStyle(scale: 1.04))
                    .accessibilityLabel(iconLabel("goArtist"))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 24)
        .focusSection()
    }

    private func toggleAlbumStar(_ id: String) {
        albumStarred.toggle()
        let v = albumStarred
        Task {
            do { try await (v ? getClient().star(id, type: "album") : getClient().unstar(id, type: "album")) }
            catch { albumStarred = !v } // roll back the optimistic flip
        }
    }

    /// optimistic: drop the row now, put it back where it was if the server refuses
    private func removeFromPlaylist(_ orig: Int) {
        guard let pid = playlistId, let t = songs?[safe: orig] else { return }
        removeFailed = false
        songs?.remove(at: orig)
        Task {
            do { try await getClient().updatePlaylist(playlistId: pid, songIndexToRemove: [orig]) }
            catch {
                if let s = songs, orig <= s.count { songs?.insert(t, at: orig) }
                removeFailed = true
            }
        }
    }

    /// search field + sort chips, playlist screens only
    private var playlistTools: some View {
        VStack(alignment: .leading, spacing: 14) {
            TEField(placeholder: "search in playlist", text: $q, id: 0, editing: $searchEditing)
            HStack(spacing: 12) {
                ForEach(TV_PLAYLIST_SORTS, id: \.key) { s in
                    TEChip(s.label, on: sortKey == s.key, height: 52) {
                        if let k = sortStoreKey { TVPrefs.shared.playlistSort[k] = s.key }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.bottom, 20)
        .focusSection()
    }
}

/// "42:10" under an hour, "1:02:33" past it
func tvDuration(_ secs: Int) -> String {
    secs >= 3600 ? "\(secs / 3600):" + String(format: "%02d:%02d", secs / 60 % 60, secs % 60) : mmss(Double(secs))
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - now playing → TV/TVNowPlaying.swift (rebuilt on the shared engine, iPhone-parity player)

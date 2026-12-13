import SwiftUI
import Observation

// Port of src/store/index.ts — single observable state machine. Singleton mirrors the
// Zustand global so services (Playback, ICloud, ...) reach it like `useAppStore.getState()`.

enum RepeatMode: Int, Codable { case off = 0, all = 1, one = 2 }
enum StreamFmt: String, Codable { case original, mp3, server }

struct StreamCtx: Codable, Hashable { var fmt: StreamFmt; var rate: String } // rate: "nolimit"|"32"…"320"
struct StreamProfiles: Codable, Hashable { var wifi: StreamCtx; var cellular: StreamCtx; var downloads: StreamCtx }
struct Toggles: Codable, Hashable { var scrobble: Bool; var offline: Bool; var gapless: Bool; var replaygain: Bool }
struct Sections: Codable, Hashable { var songs: Bool; var genres: Bool; var radio: Bool; var podcasts: Bool; var smart: Bool }
struct SortState: Codable, Hashable { var albums, artists, songs, genres, favorites, downloads: String }
struct ICloudState: Codable, Hashable { var on: Bool; var last: String; var restored: Bool; var syncing: Bool }
// art: fallback hex swatch (radio has none); coverArt: server cover id, when the source has real artwork
struct NPOverride: Hashable { var title: String; var artist: String; var art: String = ""; var coverArt: String? = nil }

enum Tab: String { case discover, library, search, playlists, settings }
enum LibTab: String, CaseIterable { case favorites, albums, artists, songs, genres, radio, podcasts, downloads }
// A pushed detail screen. The route VALUE carries the screen's parameter, so album → artist →
// album keeps three independent screens (the old single `view` + shared id fields could hold one).
enum Route: Hashable {
    // hero: the zoom source key when it isn't the album id (Discover shows one album in several rows)
    case album(String, hero: String? = nil), artist(String), genre(String), podcast(String)
    case playlist(UPlaylist), downloads, stats
}
enum ObStep { case welcome, connect }

@Observable
final class AppModel {
    static let shared = AppModel()

    // session / nav
    var onboarded = false
    var obStep: ObStep = .welcome
    var server: Server?           // active server (all query/stream traffic goes here)
    var servers: [Server] = []    // every configured server, active included
    var connecting = false
    var connectError = ""
    var tab: Tab = .library
    var libTab: LibTab = .albums
    var path: [Route] = []        // navigation stack, one shared stack across tabs; empty = tab root
    var showPlayer = false        // full-player modal — separate from `path` so it doesn't clobber nav
    var showQueue = false         // up-next modal (over the player)

    // playback
    var playing = false
    var started = false
    var buffering = false // engine is stalled/filling its buffer — "playing" with a frozen scrubber otherwise
    var prog = 0.0
    var rating = 0
    var shuffle = false
    var repeatMode: RepeatMode = .off
    var queue: [QTrack] = []
    var queueIndex = 0
    var npOverride: NPOverride?
    // the queue track that is actually playing; nil while radio/an episode overrides now-playing, so
    // star/rating/menu/lyrics never act on the hidden album track underneath
    var npTrack: QTrack? { npOverride == nil ? queue[safe: queueIndex] : nil }

    // audio config
    var stream = StreamProfiles(wifi: .init(fmt: .original, rate: "nolimit"),
                                cellular: .init(fmt: .mp3, rate: "192"),
                                downloads: .init(fmt: .original, rate: "nolimit"))
    var output = "phone"
    var eqEnabled = false
    var eqGains = Array(repeating: 0.0, count: 10)
    var eqPreset = "Flat"
    // in-app gain stage, macOS only: the Mac's volume keys move the SYSTEM output, not this app's,
    // so the desktop build carries its own slider. iOS/tvOS/watchOS leave it at 1 (hardware owns it).
    var vol = 1.0
    var toggles = Toggles(scrobble: true, offline: false, gapless: true, replaygain: false)
    var autoplay = true
    var sleepMin = 0
    var podcastRate = 1.0 // episode playback speed (music is always 1×)

    // personalization
    var theme = "system"          // "system" | "light" | "dark"; installs that saved "light"/"dark" keep it
    /// OS appearance, mirrored from RootView's colorScheme (not persisted): resolves theme "system"
    var systemDark = false
    var accentColor = "#ff5500"
    var iconSync = true
    var showRatings = true        // show the 5-dot rating + favorite star on the player
    var sections = Sections(songs: true, genres: true, radio: true, podcasts: true, smart: true)
    var sort = SortState(albums: "name", artists: "name", songs: "random", genres: "name", favorites: "name", downloads: "title")

    // library/local
    var starAlbums: [String: Bool] = [:]
    var createdLists: [CreatedList] = []
    var offline: [String: OfflineItem] = [:]
    var playlistArt: [String: String] = [:]
    var playlistTint: [String: String] = [:]   // generated cover color, assigned at creation (key: id, or name for smart)
    var playlistSort: [String: String] = [:]   // per-playlist sort key (same key scheme)
    var smartServerIds: [String: String] = [:] // "\(server.id)|\(name)" → server playlist id ("nsp:" prefix = native)
    var recentSearches: [String] = []

    // iCloud
    var icloud = ICloudState(on: false, last: "never", restored: false, syncing: false)

    // ---- server capabilities (probed once per connect) ----
    // Optimistic defaults: a classic Subsonic server answers none of these probes and must behave
    // exactly as it did before they existed.
    // (the OpenSubsonic extension set itself lives in the global `serverExtensions` — SubsonicClient
    // also compiles into the TV/Watch targets, which have no AppModel)
    var canShare = true                 // getUser shareRole
    var canDownload = true              // getUser downloadRole
    var isAdmin = false                 // getUser adminRole — startScan / radio management
    var canJukebox = false              // getUser jukeboxRole — server-side playback (Output sheet)
    var jukebox = false                 // routing transport to the server's jukebox instead of this device
    var podcastsUnsupported = false     // Navidrome answers every podcast endpoint 501 — hide the tab
    var scanning = false                // server library scan in progress
    var scanCount = 0

    /// Probe what the active server can actually do. Silent failure = old/classic server → defaults.
    func probeCaps() {
        serverExtensions = []; serverExtVersions = [:]; canShare = true; canDownload = true; isAdmin = false; canJukebox = false
        podcastsUnsupported = false; scanning = false; scanCount = 0
        // one client for the whole probe, and its answers only count while it is still the active
        // one: a server switch mid-probe used to stamp the OLD server's extensions/roles on the new
        guard let c = try? getClient() else { return }
        Task {
            if let e = try? await c.getOpenSubsonicExtensions(), activeClient === c { serverExtVersions = e; serverExtensions = Set(e.keys) }
            if let u = try? await c.getUser(), activeClient === c {
                canShare = u.shareRole ?? true; canDownload = u.downloadRole ?? true; isAdmin = u.adminRole ?? false
                canJukebox = u.jukeboxRole ?? false // opt-in, unlike share/download: no role = no jukebox row
            }
        }
    }
    /// Trigger a server-side rescan (adminRole only) and reflect the resulting status.
    func rescanLibrary() {
        Task {
            guard let s = try? await getClient().startScan() else { showToast("Scan failed"); return }
            scanning = s.scanning; scanCount = s.count
            showToast("Scanning library…")
            if s.scanning { refreshScanStatus() }
        }
    }
    private var scanPoll: Task<Void, Never>?
    private var scanGen = 0 // a cancelled poll's defer must not clear a newer poll's handle
    /// Settings disappearing ends the poll — it must not run for as long as the server scans.
    func stopScanPoll() { scanPoll?.cancel(); scanPoll = nil }
    /// Polls while the server scans so the Settings row's count moves and it settles when done.
    func refreshScanStatus() {
        guard scanPoll == nil else { return }
        scanGen += 1
        let gen = scanGen
        scanPoll = Task {
            defer { if scanGen == gen { scanPoll = nil } }
            // capped at ~10 min: a scan that never reports done must not poll forever
            for _ in 0..<300 where !Task.isCancelled {
                guard let s = try? await getClient().getScanStatus(), !Task.isCancelled else { return }
                scanning = s.scanning; scanCount = s.count
                guard s.scanning else { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // transient UI
    var showAddServer = false
    var editServerId: String?    // non-nil → AddServerSheet edits this server instead of adding
    var sortPlaylistKey: String? // non-nil → SortSheet targets this playlist, not the library tab
    var showOutput = false
    var showSignal = false   // playback-chain sheet (signal path)
    var showTrackMenu = false
    var menuTrack: QTrack?
    var menuPlaylistId: String?
    var menuTrackIndex: Int?
    var showPlaylistMenu = false
    var showAddToPlaylist = false
    var showAddSongs = false
    var addTrack: QTrack?
    var showTrackInfo = false
    var addingToPlaylist: (id: String, name: String)?
    var showSleep = false
    var sleepUntil: Date?        // when the armed timer fires — drives the SleepSheet countdown
    var showRadioEdit = false    // add/edit an internet radio station (adminRole only)
    var editRadio: URadio?       // nil → adding
    var showShareEdit = false    // edit a share's description/expiry (creation itself stays one-tap)
    var editShare: (id: String, desc: String)?
    var scrollTop = 0            // bump = the visible tab scroll jumps back to the top
    var showLyrics = false
    var showCreateList = false
    var newListType = "manual"   // "manual"|"smart"
    var newListName = "New Playlist"
    var newSmartRule = "most-played"
    var customField = 0
    var customOp = 0
    var customValText = ""
    var showEq = false
    var showSort = false
    var openList: UPlaylist?     // playlist the playlist sheets act on (menu/rename); the pushed screen carries its own copy
    var scrolled = false
    /// the ACTIVE server's self-signed trust (Server.selfSigned — per server, not global)
    var selfSigned: Bool { server?.selfSigned == true }
    var draftSelfSigned = false // the add/edit-server form's toggle; lands on the server at save
    var dataStamp = 0   // bump to force list refetches (after star/rating/playlist mutations)
    var searchFocus = 0 // ⌘F bumps it to re-raise the search field when already on the tab
    var toast = ""

    func bumpData() { dataStamp += 1 }
    var refreshStamp = 0 // pull-to-refresh only (dataStamp also bumps on mutations): new random samples

    // pull-to-refresh: bumping dataStamp re-runs the visible screen's `.task(id: …dataStamp)` fetch.
    // ponytail: a fixed settle window instead of per-screen completion plumbing — the spinner never
    // hangs; on a slow link it can dismiss before data lands. Wire a real done-signal if that bites.
    func refreshRemote() async {
        refreshStamp += 1
        bumpData()
        try? await Task.sleep(nanoseconds: 800_000_000)
    }

    // computed
    var theme0: Theme { Theme(isDark: isDark, accent: Color(hex: accentColor), accentHex: accentColor) }
    var isDark: Bool { theme == "dark" || (theme == "system" && systemDark) }

    private var toastWork: DispatchWorkItem?
    private var saveWork: DispatchWorkItem?

    init() { Persistence.load(into: self) }

    // ---- persistence debounce ----
    func touch() {
        saveWork?.cancel()
        // save locally AND push the synced subset to iCloud (when sync is on) — otherwise the cloud
        // goes stale and the launch merge reverts local changes (theme/accent, etc.)
        let w = DispatchWorkItem { Persistence.save(self); ICloud.autoPush() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    // ---- connection ----
    /// Trimmed (newlines too — pasted URLs carry them), no trailing slash, https:// when the user
    /// typed a bare host ("music.example.com" failed as an invalid URL).
    nonisolated static func cleanServerURL(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard !s.isEmpty, !s.contains("://") else { return s }
        return "https://" + s
    }
    func connect(url: String, username: String, password: String, name: String?) async {
        await saveServer(editingId: nil, name: name ?? "", urls: [url], username: username, password: password)
    }

    /// Add a new server (editingId nil) or update an existing one. Blank password on edit reuses
    /// the stored token/salt — renames and URL moves never re-ask; a new username needs its
    /// password (the token is derived from the old account's).
    /// The stored key survives an edit only for the same host and account: moved to another URL it
    /// would be sent to that host (a credential leak), under another username it'd act as the old user.
    /// `urls`: every URL the edited server will use (primary + mirrors) — a newly added mirror
    /// would get the key on the first failover, so all of them must have been known before.
    nonisolated static func keptApiKey(_ existing: Server?, primary: String, user: String, urls: [String]? = nil) -> String? {
        guard let e = existing, e.url == primary, e.username == user,
              Set(urls ?? [primary]).isSubset(of: Set(e.allURLs)) else { return nil }
        return e.apiKey
    }
    /// `apiKey`: blank keeps the stored key (none on a new server); a new one is accepted only if the
    /// server advertises apiKeyAuthentication and answers a ping made with it.
    func saveServer(editingId: String?, name: String, urls: [String], username: String, password: String, apiKey: String = "") async {
        connecting = true; connectError = ""
        let cleaned = urls.map(AppModel.cleanServerURL).filter { !$0.isEmpty }
        let user = username.trimmingCharacters(in: .whitespaces)
        guard let primary = cleaned.first else { connectError = String(localized: "Server URL required"); connecting = false; return }
        let existing = editingId.flatMap { id in servers.first { $0.id == id } }
        let salt: String, token: String
        if password.isEmpty, let ex = existing.map(Credentials.attach) {
            guard !ex.token.isEmpty, user == ex.username else {
                connectError = String(localized: "New username — enter its password"); connecting = false; return
            }
            (salt, token) = (ex.salt, ex.token)
        } else if password.isEmpty {
            connectError = String(localized: "Password required"); connecting = false; return
        } else {
            (salt, token) = makeToken(password)
        }
        let newKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // blank = keep: read the stored key straight from the Keychain (the list copy may predate it)
        let keptKey = AppModel.keptApiKey(existing.flatMap(Credentials.sanitized).map(Credentials.attach), primary: primary, user: user, urls: cleaned)
        // new servers keep the historical id-is-URL scheme; suffix only if that URL is already taken
        var newId = existing?.id ?? primary
        if existing == nil { var n = 2; while servers.contains(where: { $0.id == newId }) { newId = "\(primary)·\(n)"; n += 1 } }
        let srv = Server(id: newId,
                         name: name.trimmingCharacters(in: .whitespaces).isEmpty
                             ? primary.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
                             : name.trimmingCharacters(in: .whitespaces),
                         url: primary, username: user, token: token, salt: salt,
                         urls: cleaned.count > 1 ? cleaned : nil, selfSigned: draftSelfSigned,
                         apiKey: newKey.isEmpty ? keptKey : newKey)
        // ping needs the override on every candidate host WITHOUT dropping the active server's —
        // a stream in flight must not lose its cert exception while we test another server
        Net.updateTrust(servers: [srv] + (server.map { [$0] } ?? []))
        Net.resetPins(srv) // saving the server is the user's go to (re)accept its self-signed cert
        Navidrome.forgetAvailability() // re-added/edited: its native-API creds may differ now
        do {
            if !newKey.isEmpty { // only where the server says it takes keys — then the ping below proves this one
                var plain = srv; plain.apiKey = nil
                guard (try await SubsonicClient(plain).getOpenSubsonicExtensions())["apiKeyAuthentication"] != nil else {
                    throw SubsonicError.api(String(localized: "This server doesn't support API keys"))
                }
            }
            try await SubsonicClient(srv).ping()
            if let i = servers.firstIndex(where: { $0.id == srv.id }) { servers[i] = srv } else { servers.append(srv) }
            Credentials.store(srv) // Keychain; the persisted record is sanitized
            if existing == nil || server?.id == srv.id { // new server becomes active; editing the active one refreshes it
                if let old = server, old.id != srv.id { leaveServer(); Downloads.cancelTasks() }
                // the Watch follows (re-pins) only now: the save succeeded and this is its server
                NetDelegate.bumpPinEpoch(srv.id)
                server = srv
                setActiveClient(srv); probeCaps()
                Net.updateTrust(server: srv)
                // Navidrome native API probe — the only moment the password exists in memory. Success
                // unlocks live server-side smart playlists; silent failure = not a Navidrome server.
                if !password.isEmpty { Task { await Navidrome.login(srv, password: password) } }
                // CloudKit private DB (E2E-encrypted fields): the Apple TV picks the sign-in up from
                // here — tvOS has no iCloud Keychain for third-party apps
                let pw = password.isEmpty ? Credentials.password(srv.id) : password
                let all = servers
                Task { await CloudServer.push(srv, all: all, password: pw) }
            } else {
                // non-active edit: keep the candidate trusted until the Navidrome probe finishes,
                // THEN re-arm the active server's override
                Task {
                    if !password.isEmpty { await Navidrome.login(srv, password: password) }
                    Net.updateTrust(server: server)
                }
                // the TV's switch list must see the edit even though the active server is unchanged
                if let active = server { let all = servers
                    Task { await CloudServer.push(active, all: all, password: Credentials.password(active.id)) }
                }
            }
            onboarded = true; connecting = false
            showToast(primary.hasPrefix("http://")
                      ? String(localized: "Connected · \(srv.name) · unencrypted HTTP")
                      : String(localized: "Connected · \(srv.name)")); touch()
        } catch {
            connecting = false
            // URLError/DecodingError don't conform to LocalizedError — fall through to the bridged
            // NSError message instead of a blanket "Connection failed"
            connectError = Self.connectMessage(error)
            AccessibilityNotification.Announcement(connectError).post() // the error line appears below the fold of a long form
            // re-arm the ACTIVE server's override — a failed attempt against another host must not
            // strand the current self-signed connection
            Net.updateTrust(server: server)
        }
    }

    /// A failed connect in plain words: the bridged NSError text ("An SSL error has occurred and a
    /// secure connection to the server cannot be made.") named neither the cause nor the fix.
    /// Anything unmapped keeps the server's / system's own message.
    nonisolated static func connectMessage(_ error: Error) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .serverCertificateUntrusted, .secureConnectionFailed, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                return String(localized: "This server uses its own certificate. Turn on \"Allow self-signed cert\" if you trust it.")
            case .cannotFindHost, .dnsLookupFailed:
                return String(localized: "Can't find that address — check the URL with whoever runs the server.")
            case .cannotConnectToHost, .timedOut:
                return String(localized: "The server didn't answer — is it running and reachable from here?")
            case .notConnectedToInternet:
                return String(localized: "No internet connection.")
            default: break
            }
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    /// Make another configured server the active one. The queue and the id-keyed audio and art
    /// caches belong to the old server — all of them must go. Downloads stay: the user asked for
    /// those, and they are only dropped when their server is removed.
    /// The active server is about to change: its queue (song ids collide across servers — the old
    /// queue would play the new server's unrelated songs) and its id-keyed caches go.
    private func leaveServer() {
        Playback.shared.stopPlayback() // music must not keep playing behind whatever comes next
        started = false; queue = []; npOverride = nil
        AudioCache.clearAll(); ArtCache.clearAll()
    }

    func switchServer(_ id: String) {
        guard id != server?.id, let target = servers.first(where: { $0.id == id }) else { return }
        leaveServer()
        activate(Credentials.attach(target))
        bumpData(); touch()
        showToast(String(localized: "Connected · \(target.name)"))
    }
    /// Drop a server's API key (revoked, or the user wants the token path back): its requests
    /// return to u/t/s at once, and the Keychain/Watch/TV copies follow.
    func removeApiKey(_ id: String) {
        guard let i = servers.firstIndex(where: { $0.id == id }), let bare = Credentials.sanitized(servers[i]) else { return }
        var s = Credentials.attach(bare); s.apiKey = nil
        Credentials.store(s) // kv["k"] removed
        servers[i] = s
        if server?.id == id { activate(s) } // new client without the key; pushes to Watch (serverSig) and CloudKit
        else if let active = server { let all = servers // the TV's switch list must drop the revoked key too
            Task { await CloudServer.push(active, all: all, password: Credentials.password(active.id)) }
        }
        touch()
        showToast("API key removed")
    }

    private func activate(_ srv: Server) {
        server = srv
        Downloads.cancelTasks()
        setActiveClient(srv); probeCaps()
        Net.updateTrust(server: srv)
        let all = servers
        Task { await CloudServer.push(srv, all: all, password: Credentials.password(srv.id)) }
    }

    /// `deleteDownloads` has no default on purpose: a server's downloads go with it, and every
    /// caller must say so out loud rather than inherit a silent keep-or-delete.
    func removeServer(_ id: String, deleteDownloads: Bool) {
        guard let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        if deleteDownloads { Downloads.purge(serverId: id) }
        Credentials.delete(servers[idx]) // the password-equivalent token must not linger in iCloud Keychain
        Net.resetPins(servers[idx])
        Navidrome.forgetAvailability() // the same id re-added later must not inherit a stale "yes"
        servers.remove(at: idx)
        smartServerIds = smartServerIds.filter { !$0.key.hasPrefix("\(id)|") } // its playlist mapping is meaningless now
        if server?.id == id {
            leaveServer()
            if let next = servers.first {
                activate(Credentials.attach(next)) // also pushes the shrunken list to CloudKit
                bumpData()
            } else {
                server = nil; onboarded = false; obStep = .welcome; activeClient = nil
                Downloads.cancelTasks()
                Net.updateTrust(host: nil, allow: false)
                Task { await CloudServer.wipe() } // nothing left for the TV to sign into
            }
        } else if let active = server {
            let all = servers // removed a non-active server — refresh the TV's switch list
            Task { await CloudServer.push(active, all: all, password: Credentials.password(active.id)) }
        }
        touch()
    }

    func openShareEdit(id: String, desc: String) { editShare = (id, desc); showShareEdit = true }
    func openAddServer() { editServerId = nil; connectError = ""; draftSelfSigned = false; showAddServer = true }
    func openEditServer(_ id: String) {
        editServerId = id; connectError = ""
        draftSelfSigned = servers.first { $0.id == id }?.selfSigned == true
        showAddServer = true
    }

    // ---- nav ----
    // the Mac player is a full-window opaque overlay: a menu command that only switches tabs would
    // land behind it, so tab changes dismiss the overlays too (already false when the phone tab bar
    // is reachable, so iPhone/iPad behaviour is unchanged)
    func setTab(_ t: Tab) { tab = t; path = []; showPlayer = false; showQueue = false }
    // every push drops back to the browsing layer: the player's own sheets (⋯ → go to album) used to
    // push the screen UNDERNEATH the still-open player/queue overlay
    private func push(_ r: Route) { showPlayer = false; showQueue = false; path.append(r) }
    func openAlbum(_ id: String, hero: String? = nil) { push(.album(id, hero: hero)) }
    func openArtist(_ id: String) { push(.artist(id)) }
    func openGenre(_ name: String) { push(.genre(name)) }
    func openPodcast(_ id: String) { push(.podcast(id)) }
    func openPlaylist(_ pl: UPlaylist) { openList = pl; push(.playlist(pl)) }
    func openPlayer() { showPlayer = true }
    func openQueue() { showQueue = true }
    func closeQueue() { showQueue = false }
    func goDownloads() { push(.downloads) }
    func goStats() { push(.stats) }
    func goBack() { if !path.isEmpty { path.removeLast() } }
    func closeOverlay() { showPlayer = false } // player minimize — leaves `path` (nav) untouched

    // ---- playback state ----
    // desktop shell: the bar is the now-playing surface — an auto-opened full-window player hid the sidebar and the list you played from
    func startPlayback(_ tracks: [QTrack], _ index: Int) {
        queue = tracks; queueIndex = index; playing = true; prog = 0; rating = tracks[safe: index]?.rating ?? 0; showPlayer = !isWideLayout; started = true; npOverride = nil
    }
    // rating is per-track state seeded from the track's server-side userRating: carrying the old
    // value across a track change both lies visually and makes the next tap send the wrong toggle
    func setQueueIndex(_ i: Int) { queueIndex = i; prog = 0; rating = queue[safe: i]?.rating ?? 0 }
    func setQueueStar(_ id: String, _ val: Bool) { queue = queue.map { $0.id == id ? { var t = $0; t.star = val; return t }($0) : $0 } }
    func setQueueRating(_ id: String, _ val: Int) {
        queue = queue.map { $0.id == id ? { var t = $0; t.rating = val; return t }($0) : $0 }
        DataStore.setPoolRating(id, val)
    }
    func setPlaying(_ v: Bool) { playing = v }
    // the queue SURVIVES an override: one radio tap used to destroy the session queue with no way
    // back. nowPlaying() gives the override precedence, and Playback clears it when the stream ends.
    func playRadioOverride(_ ov: NPOverride) { started = true; playing = true; prog = 0; npOverride = ov }
    func playEpisodeOverride(_ ov: NPOverride) { started = true; playing = true; prog = 0; showPlayer = !isWideLayout; npOverride = ov }
    func setProg(_ p: Double) { prog = p }

    func setTheme(_ t: String) { theme = t; touch() }
    func setAccent(_ c: String) { accentColor = c; touch() }
    func setIconSync(_ v: Bool) { iconSync = v; touch() }
    func setShowRatings(_ v: Bool) { showRatings = v; touch() }
    func setRating(_ n: Int) { rating = rating == n ? 0 : n }
    func toggleShuffle() { shuffle.toggle() }
    func cycleRepeat() { repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3)! }

    func setStreamFmt(_ ctx: WritableKeyPath<StreamProfiles, StreamCtx>, _ fmt: StreamFmt) {
        var s = stream
        var c = s[keyPath: ctx]; c.fmt = fmt
        c.rate = fmt == .original ? "nolimit" : (c.rate == "nolimit" ? "320" : c.rate)
        s[keyPath: ctx] = c; stream = s; touch()
    }
    func setStreamRate(_ ctx: WritableKeyPath<StreamProfiles, StreamCtx>, _ rate: String) {
        if stream[keyPath: ctx].fmt == .original { return }
        var s = stream; s[keyPath: ctx].rate = rate; stream = s; touch()
    }

    func flipToggle(_ kp: WritableKeyPath<Toggles, Bool>) { toggles[keyPath: kp].toggle(); touch() }
    func setEqEnabled(_ on: Bool) { eqEnabled = on; touch() }
    func setEqGains(_ g: [Double]) { eqGains = g; eqPreset = "Custom"; touch() }
    func setEqPreset(_ name: String, _ gains: [Double]) { eqPreset = name; eqGains = gains; touch() }
    func setSort(_ tab: WritableKeyPath<SortState, String>, _ key: String) { sort[keyPath: tab] = key; touch() }
    func toggleAutoplay() { autoplay.toggle(); touch() }
    func setPodcastRate(_ r: Double) { podcastRate = r; touch() }

    func addRecentSearch(_ q: String) {
        let v = q.trimmingCharacters(in: .whitespaces); if v.isEmpty { return }
        recentSearches = ([v] + recentSearches.filter { $0.lowercased() != v.lowercased() }).prefix(10).map { $0 }; touch()
    }
    func clearRecentSearches() { recentSearches = []; touch() }
    func setPlaylistArt(_ key: String, _ uri: String) { playlistArt[key] = uri; touch() }
    /// Drop custom artwork and fall back to the server cover / generated tint (setting it was a one-way door).
    func clearPlaylistArt(_ key: String) {
        if let stored = playlistArt[key] { try? FileManager.default.removeItem(at: resolvedPlaylistArtURL(stored)) }
        playlistArt[key] = nil; touch()
    }
    func setPlaylistTint(_ key: String, _ hex: String) { playlistTint[key] = hex; touch() }
    func setPlaylistSort(_ key: String, _ sort: String) { playlistSort[key] = sort; touch() }
    func openPlaylistSort(_ key: String) { sortPlaylistKey = key; showSort = true }

    func showToast(_ msg: String) {
        toast = NSLocalizedString(msg, comment: "") // labels translate; interpolated toasts arrive pre-localized
        // a toast is the only feedback for "playback failed" / "couldn't update favorite" — VoiceOver
        // users get nothing at all without the announcement
        AccessibilityNotification.Announcement(toast).post()
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = "" }
        toastWork = w
        // the toast is the ONLY surface for some errors — a 60-char message is unreadable in 1.8s
        let dur = min(4.0, 1.8 + Double(toast.count) / 40.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + dur, execute: w)
    }

    // ---- sheets ----
    func openTrackMenu(_ t: QTrack, playlistId: String? = nil, index: Int? = nil) {
        menuTrack = t; menuPlaylistId = playlistId; menuTrackIndex = index; showTrackMenu = true
    }
    func closeTrackMenu() { showTrackMenu = false }
    /// Esc on desktop: close the sheet SheetsView is showing (same precedence order). false = none open.
    func closeTopSheet() -> Bool {
        if showOutput { showOutput = false } else if showSignal { showSignal = false }
        else if showAddSongs { stopAddSongs() } else if showTrackMenu { showTrackMenu = false }
        else if showTrackInfo { showTrackInfo = false } else if showAddToPlaylist { showAddToPlaylist = false }
        else if showPlaylistMenu { showPlaylistMenu = false } else if showSleep { showSleep = false }
        else if showSort { showSort = false } else if showEq { showEq = false }
        else if showCreateList { showCreateList = false } else if showAddServer { showAddServer = false }
        else if showRadioEdit { showRadioEdit = false } else if showShareEdit { showShareEdit = false }
        else { return false }
        return true
    }
    func openAddToPlaylist(_ t: QTrack) { showTrackMenu = false; addTrack = t; showAddToPlaylist = true }
    func openTrackInfo() { showTrackMenu = false; showTrackInfo = true }
    func menuAction(_ label: String) { showTrackMenu = false; showToast(label) }
    // add-songs is a dedicated sheet now — the old flow hijacked the Search tab into an invisible
    // "tap adds instead of plays" mode, which read as broken
    func startAddSongs(_ id: String, _ name: String) { addingToPlaylist = (id, name); showPlaylistMenu = false; showAddSongs = true }
    func stopAddSongs() { addingToPlaylist = nil; showAddSongs = false }
    func renameOpenList(_ name: String) { openList?.name = name }
    func setSleep(_ m: Int) {
        sleepMin = m; showSleep = false; touch()
        sleepUntil = m > 0 ? Date().addingTimeInterval(Double(m) * 60) : nil
        showToast(m > 0 ? String(localized: "Sleep timer · \(m) min") : m < 0 ? "Sleep · end of track" : "Sleep timer off")
    }
    func toggleSection(_ kp: WritableKeyPath<Sections, Bool>, _ libKey: LibTab) {
        sections[keyPath: kp].toggle()
        if libTab == libKey && !sections[keyPath: kp] { libTab = .albums }
        touch()
    }

    func addOffline(_ item: OfflineItem) { offline[item.id] = item; touch() }
    func removeOfflineItem(_ id: String) { offline[id] = nil; touch() }
    /// Downloads scoped to the ACTIVE server (offline mode, disk playback, "downloaded ✓" marks).
    /// Other servers' files stay on disk — see them under Downloads → "all servers".
    var offlineForServer: [String: OfflineItem] { offline.filter { $0.value.belongs(to: server?.id) } }
    func offlineItem(_ id: String) -> OfflineItem? {
        guard let it = offline[id], it.belongs(to: server?.id) else { return nil }
        return it
    }
    func setScrolled(_ v: Bool) { if v != scrolled { scrolled = v } }
    /// The form's toggle only: saving the server (connect) applies it, resets that server's pins
    /// (consent to the cert presented now) and arms its trust.
    func toggleSelfSigned() { draftSelfSigned.toggle() }

    // ---- create list ----
    func openCreateList() { showCreateList = true; newListType = "manual"; newListName = "New Playlist"; newSmartRule = "most-played" }
    // Only smart lists are created locally (manual playlists go to the server via createPlaylist).
    func saveCreateList() {
        let ruleLabel: String
        var kind: SmartKind = .random
        var value: String?
        if newSmartRule == "custom" {
            let f = SMART_FIELDS[customField]
            let v = customValText.trimmingCharacters(in: .whitespaces).isEmpty ? (f.vals.first ?? "…") : customValText.trimmingCharacters(in: .whitespaces)
            ruleLabel = "\(f.label) \(SMART_OPS[customOp]) \(v)"
            kind = f.id == "artist" ? .artist : f.id == "genre" ? .genre : .random
            value = customValText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : v
        } else {
            ruleLabel = SMART_RULES.first { $0.id == newSmartRule }?.label ?? "custom rule"
            // top-rated / never-played: nativeOnly, no local kind — the picker hides them without Navidrome
            let presetKind: [String: SmartKind] = ["most-played": .frequent, "recently-added": .recent, "favorites": .starred]
            kind = presetKind[newSmartRule] ?? .random
        }
        // smart lists are identified by name downstream (UPlaylist.id) — de-dup or ForEach breaks
        var name = newListName, n = 2
        let taken = Set(createdLists.compactMap { c -> String? in if case .smart(let s) = c { return s.name }; return nil })
        while taken.contains(name) { name = "\(newListName) \(n)"; n += 1 }
        createdLists.insert(.smart(SmartList(tag: "✸", name: name, rule: ruleLabel, count: 0, kind: kind, value: value)), at: 0)
        playlistTint[name] = PALETTE.randomElement()! // generated cover, synced with the persisted subset
        showCreateList = false; touch()
        showToast("Smart list created")
        // Navidrome native API: a REAL smart playlist (server evaluates the rules live).
        // Anything else: materialize a static copy and re-sync it on open.
        if Navidrome.available, let rules = ndRules() {
            createNativeSmart(name: name, rules: rules)
        } else {
            materializeSmart(name: name, kind: kind, value: value)
        }
    }

    /// NSP rules for the picked preset/custom rule (Navidrome's criteria JSON, docs: smart-playlists).
    private func ndRules() -> [String: Any]? {
        switch newSmartRule {
        case "most-played": return ["all": [["gt": ["playCount": 0]]], "sort": "playCount", "order": "desc", "limit": 100]
        case "recently-added": return ["all": [["after": ["dateAdded": "1970-01-01"]]], "sort": "dateAdded", "order": "desc", "limit": 100]
        case "top-rated": return ["all": [["inTheRange": ["rating": [4, 5]]]], "sort": "rating", "order": "desc", "limit": 100]
        case "never-played": return ["all": [["is": ["playCount": 0]]], "sort": "dateAdded", "order": "desc", "limit": 500]
        case "favorites": return ["all": [["is": ["loved": true]]], "sort": "dateLoved", "order": "desc"]
        case "custom":
            let f = SMART_FIELDS[customField].id // "artist" / "genre"
            let v = customValText.trimmingCharacters(in: .whitespaces)
            guard !v.isEmpty else { return nil }
            let op = SMART_OPS[safe: customOp] == "is" ? "is" : "contains"
            return ["all": [[op: [f: v]]], "sort": "album", "limit": 500]
        default: return nil
        }
    }
    private func createNativeSmart(name: String, rules: [String: Any]) {
        Task {
            do {
                let id = try await Navidrome.createSmartPlaylist(name: name, rules: rules)
                setSmartServerId(name: name, id: id, native: true)
                bumpData()
            } catch { showToast("Saved locally — server sync failed") }
        }
    }

    // The Subsonic API has no smart-playlist concept, so the rules stay app-local — but the
    // matching tracks are materialized into a real Navidrome playlist (and re-synced whenever the
    // smart list is opened) so it exists server-side for other clients too.
    private func materializeSmart(name: String, kind: SmartKind, value: String?) {
        Task {
            do {
                let tracks = try await DataStore.smartTracks(kind: kind, value: value)
                let created = try await getClient().createPlaylist(name)
                // record the id BEFORE filling it: if the fill fails, the next open re-syncs into
                // this playlist instead of creating a duplicate
                setSmartServerId(name: name, id: created.id)
                if !tracks.isEmpty { try await getClient().replacePlaylist(playlistId: created.id, songIds: tracks.map { $0.id }) }
                bumpData()
            } catch { showToast("Saved locally — server sync failed") }
        }
    }
    // Smart-list ↔ server-playlist mapping is PER SERVER (the same smart list materializes to a
    // different playlist id on each server); "nsp:" prefix marks a native Navidrome smart playlist.
    // SmartList.serverId/native stay as the frozen legacy single-server fields (migrated on load).
    private func smartKey(_ name: String) -> String? { server.map { "\($0.id)|\(name)" } }
    func setSmartServerId(name: String, id: String, native: Bool = false) {
        if let k = smartKey(name) { smartServerIds[k] = (native ? "nsp:" : "") + id }
        touch()
    }
    func smartServerId(name: String) -> String? {
        guard let v = smartKey(name).flatMap({ smartServerIds[$0] }) else { return nil }
        return v.hasPrefix("nsp:") ? String(v.dropFirst(4)) : v
    }
    func smartIsNative(name: String) -> Bool {
        smartKey(name).flatMap { smartServerIds[$0] }?.hasPrefix("nsp:") ?? false
    }

    // ---- artwork pre-download (Settings → download all artwork) ----
    var artWarm: (done: Int, total: Int)?
    @ObservationIgnored private var artWarmTask: Task<Void, Never>?
    @ObservationIgnored private var artWarmGen = 0 // stale run's writes/defer must not clobber a new run
    func toggleArtWarm() {
        if let t = artWarmTask { artWarmGen += 1; t.cancel(); artWarmTask = nil; artWarm = nil; return }
        artWarmGen += 1; let gen = artWarmGen
        artWarm = (0, 0) // "scanning" state while the id sweep runs
        artWarmTask = Task {
            defer { if gen == artWarmGen { artWarmTask = nil; artWarm = nil } }
            // every cover id reachable from the library — albums carry most, artists/playlists the rest
            let albums = (try? await DataStore.albums(sort: "name")) ?? []
            let artists = (try? await DataStore.artists(sort: "name")) ?? []
            let lists = (try? await DataStore.playlists()) ?? []
            var seen = Set<String>(), ids: [String] = []
            for c in albums.compactMap(\.coverArt) + artists.compactMap(\.coverArt) + lists.compactMap(\.coverArt)
            where seen.insert(c).inserted { ids.append(c) }
            guard gen == artWarmGen else { return }
            guard !ids.isEmpty else { showToast("No artwork found"); return }
            artWarm = (0, ids.count)
            var done = 0
            // 4-wide batches: sequential takes minutes on big libraries, unbounded floods the server
            for start in stride(from: 0, to: ids.count, by: 4) {
                if Task.isCancelled || gen != artWarmGen { return }
                let chunk = Array(ids[start..<min(start + 4, ids.count)])
                await withTaskGroup(of: Void.self) { g in
                    for id in chunk { g.addTask { await ArtCache.ensure(id) } }
                }
                done += chunk.count
                if gen == artWarmGen { artWarm = (done, ids.count) }
            }
            if gen == artWarmGen { showToast("Artwork downloaded") }
        }
    }

    // ---- onboarding ----
    func obNext() { obStep = .connect }
    func obBack() { obStep = .welcome }
}

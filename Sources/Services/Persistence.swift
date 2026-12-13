import Foundation

// Port of the Zustand persist+partialize (src/store/index.ts) → Codable + UserDefaults.
// Field names MUST match the RN keys so an iCloud record decodes without migration (C1/FR-029).

struct PersistedState: Codable {
    var server: Server?           // active server (kept for old peers reading the iCloud record)
    var servers: [Server]?        // every configured server
    var onboarded: Bool?
    var theme: String?
    var accentColor: String?
    var iconSync: Bool?
    var showRatings: Bool?
    var sections: Sections?
    var stream: StreamProfiles?
    var toggles: Toggles?
    var createdLists: [CreatedList]?
    var starAlbums: [String: Bool]?
    var sleepMin: Int?
    var output: String?
    var vol: Double?
    var offline: [String: OfflineItem]?
    var icloud: ICloudState?
    var eqEnabled: Bool?
    var eqGains: [Double]?
    var eqPreset: String?
    var sort: SortState?
    var autoplay: Bool?
    var podcastRate: Double?
    var recentSearches: [String]?
    var playlistArt: [String: String]?
    var playlistTint: [String: String]?
    var playlistSort: [String: String]?
    var smartServerIds: [String: String]?
    var selfSigned: Bool?
    // last session's playback (local-only — never in the iCloud subset): restored paused
    var queue: [QTrack]?
    var queueIndex: Int?
    var prog: Double?
    // iCloud record recency (epoch seconds) — receivers ignore records older than their own state
    var updatedAt: Double?

    init() {}

    // Tolerant decode: a single malformed field (e.g. a schema drift) must not fail the whole
    // restore — decode each key independently.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func g<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        server = g(.server); servers = g(.servers); onboarded = g(.onboarded); theme = g(.theme); accentColor = g(.accentColor)
        iconSync = g(.iconSync); showRatings = g(.showRatings); sections = g(.sections); stream = g(.stream); toggles = g(.toggles)
        createdLists = g(.createdLists); starAlbums = g(.starAlbums); sleepMin = g(.sleepMin); output = g(.output)
        // lossy: one malformed download record must not wipe the whole index (the files would orphan)
        vol = g(.vol); offline = (g(.offline) as [String: Lossy<OfflineItem>]?)?.compactMapValues(\.value); icloud = g(.icloud); eqEnabled = g(.eqEnabled); eqGains = g(.eqGains)
        eqPreset = g(.eqPreset); sort = g(.sort); autoplay = g(.autoplay); podcastRate = g(.podcastRate)
        recentSearches = g(.recentSearches); playlistArt = g(.playlistArt); playlistTint = g(.playlistTint)
        playlistSort = g(.playlistSort); smartServerIds = g(.smartServerIds); selfSigned = g(.selfSigned)
        queue = (g(.queue) as [Lossy<QTrack>]?)?.compactMap(\.value); queueIndex = g(.queueIndex); prog = g(.prog)
        updatedAt = g(.updatedAt)
    }
}

enum Persistence {
    static let key = "armpit-store"

    static func snapshot(_ m: AppModel) -> PersistedState {
        var p = PersistedState()
        // credentials live in the Keychain — the UserDefaults/iCloud record carries the server sans token/salt
        p.server = Credentials.sanitized(m.server); p.servers = m.servers.compactMap(Credentials.sanitized)
        p.onboarded = m.onboarded; p.theme = m.theme; p.accentColor = m.accentColor
        p.iconSync = m.iconSync; p.showRatings = m.showRatings; p.sections = m.sections; p.stream = m.stream; p.toggles = m.toggles
        p.createdLists = m.createdLists; p.starAlbums = m.starAlbums; p.sleepMin = m.sleepMin; p.output = m.output
        p.vol = m.vol
        p.offline = m.offline; p.icloud = m.icloud; p.eqEnabled = m.eqEnabled; p.eqGains = m.eqGains
        p.eqPreset = m.eqPreset; p.sort = m.sort; p.autoplay = m.autoplay; p.podcastRate = m.podcastRate
        p.recentSearches = m.recentSearches; p.playlistArt = m.playlistArt; p.playlistTint = m.playlistTint
        p.playlistSort = m.playlistSort; p.smartServerIds = m.smartServerIds; p.selfSigned = m.selfSigned
        // radio/podcast overrides aren't restorable (no queue); cap so an autoplay-grown queue
        // can't bloat UserDefaults
        if m.npOverride == nil, !m.queue.isEmpty {
            p.queue = Array(m.queue.prefix(500)); p.queueIndex = min(m.queueIndex, 499); p.prog = m.prog
        }
        return p
    }

    /// Apply a (possibly partial) state. Missing fields keep current values (defensive decode).
    static func apply(_ p: PersistedState, to m: AppModel) {
        let prevServer = m.server, prevActive = prevServer?.id
        // resolve self-signed flags against THIS device before anything is replaced
        let local = m.servers + (m.server.map { [$0] } ?? [])
        let incoming = (p.servers ?? []) + (p.server.map { [$0] } ?? [])
        let recordHasFlags = incoming.contains { $0.selfSigned != nil }
        func resolved(_ s: Server) -> Server {
            resolvingTrust(s, local: local, legacy: p.selfSigned, recordHasFlags: recordHasFlags)
        }
        if let v = p.server.map(resolved) {
            m.server = Credentials.attach(v)
            // legacy record still carrying the credential (RN/pre-Keychain build) → migrate it
            // the legacy record never carried an API key: keep the stored one, store() would drop it
            if !v.token.isEmpty {
                var s = v
                if s.apiKey == nil, let bare = Credentials.sanitized(v) { s.apiKey = Credentials.attach(bare).apiKey }
                Credentials.store(s)
            }
        }
        if let v = p.servers?.map(resolved), !v.isEmpty { m.servers = v.map(Credentials.attach) }
        // pre-multi-server record (or a peer still writing only `server`) → seed the list
        if let active = m.server {
            if let i = m.servers.firstIndex(where: { $0.id == active.id }) { m.servers[i] = active }
            else { m.servers.insert(active, at: 0) }
        }
        if let v = p.onboarded { m.onboarded = v }
        if let v = p.theme { m.theme = v }
        if let v = p.accentColor { m.accentColor = v }
        if let v = p.iconSync { m.iconSync = v }
        if let v = p.showRatings { m.showRatings = v }
        if let v = p.sections { m.sections = v }
        if let v = p.stream { m.stream = v }
        if let v = p.toggles { m.toggles = v }
        if let v = p.createdLists { m.createdLists = v }
        if let v = p.starAlbums { m.starAlbums = v }
        // sleepMin/output stay in the schema (RN key parity) but are never applied: restoring them
        // resurrects a sleep timer that isn't armed and an output badge no code path can clear
        #if targetEnvironment(macCatalyst)
        // vol only on the Mac, where a slider can undo it. On iOS the gain stage has no UI, so a
        // stale record (old RN build, or a Mac peer) would silently attenuate the phone forever.
        if let v = p.vol { m.vol = min(1, max(0, v)) }
        #endif
        if let v = p.offline { m.offline = v }
        // `syncing` is transient (a restore waiting for the KVS mirror). A persisted true is never
        // valid at launch — it wedges Settings on "Syncing…" AND gates autoPush off forever.
        if var v = p.icloud { v.syncing = false; m.icloud = v }
        if let v = p.eqEnabled { m.eqEnabled = v }
        // exactly 10 bands: an old/foreign record with fewer would crash the EQ sheet's indexing
        if let v = p.eqGains { m.eqGains = Array((v + Array(repeating: 0, count: 10)).prefix(10)) }
        if let v = p.eqPreset { m.eqPreset = v }
        if let v = p.sort { m.sort = v }
        if let v = p.autoplay { m.autoplay = v }
        if let v = p.podcastRate { m.podcastRate = v }
        if let v = p.recentSearches { m.recentSearches = v }
        if let v = p.playlistArt { m.playlistArt = v }
        if let v = p.playlistTint { m.playlistTint = v }
        if let v = p.playlistSort { m.playlistSort = v }
        if let v = p.smartServerIds { m.smartServerIds = v }
        // legacy single-server smart-list mapping → per-server map (see AppModel.setSmartServerId).
        // Per-entry, not gated on map emptiness: an old-version peer's createdLists (legacy
        // serverId inside) can arrive when the map is already populated — skipping it would let
        // the next open materialize a DUPLICATE server playlist.
        if let sid = m.server?.id {
            for c in m.createdLists { if case .smart(let s) = c, let pid = s.serverId {
                let k = "\(sid)|\(s.name)"
                if m.smartServerIds[k] == nil { m.smartServerIds[k] = (s.native == true ? "nsp:" : "") + pid }
            } }
        }
        // restore last session's queue PAUSED — the mini player reappears, play picks up where
        // the user left off. Never from an iCloud record (the subset omits these fields).
        if let q = p.queue, !q.isEmpty, m.queue.isEmpty {
            m.queue = q
            m.queueIndex = min(max(p.queueIndex ?? 0, 0), q.count - 1)
            m.prog = min(max(p.prog ?? 0, 0), 1)
            m.rating = q[safe: m.queueIndex]?.rating ?? 0
            m.started = true
        }
        // a synced active-server change must invalidate like switchServer: the queue and the
        // id-keyed audio and art caches belong to the old server (ids collide across servers)
        if let prev = prevActive, m.server?.id != prev {
            Playback.shared.stopPlayback()
            m.started = false; m.queue = []; m.npOverride = nil
            AudioCache.clearAll(); ArtCache.clearAll()
            Downloads.cancelTasks()
            m.bumpData()
        }
        // m.server has the Keychain-attached credential. probeCaps runs on `m` (never AppModel.shared
        // — apply() runs inside AppModel.init, which would re-enter the singleton's initializer).
        // only on a real change: a new client drops the probed serverExtensions until probeCaps lands
        if p.server != nil, let s = m.server, s != prevServer { setActiveClient(s); m.probeCaps() }
        Net.updateTrust(server: m.server)
    }

    /// An incoming server without a self-signed flag (an old peer drops unknown keys, or the
    /// record predates per-server trust) keeps THIS device's flag for the same id. The old global
    /// is the fallback only for a server unknown here, and only when the record carries no
    /// per-server flags at all — a new build's own save always flags every server, so its
    /// leftover global (the active server's flag, for old peers) never fills another one.
    static func resolvingTrust(_ s: Server, local: [Server], legacy: Bool?, recordHasFlags: Bool) -> Server {
        guard s.selfSigned == nil else { return s }
        if let mine = local.first(where: { $0.id == s.id })?.selfSigned { var t = s; t.selfSigned = mine; return t }
        if !recordHasFlags, let legacy { return s.trusting(legacy: legacy) }
        return s
    }

    static var defaults: UserDefaults = .standard // injectable so tests don't read/clobber real app state

    /// Recency of this device's state: the stamp of its last push, or of the last cloud record it
    /// applied. The iCloud observer compares incoming records against this.
    static var stamp: Double {
        get { defaults.double(forKey: "armpit-stamp") }
        set { defaults.set(newValue, forKey: "armpit-stamp") }
    }

    static func load(into m: AppModel) {
        guard let data = defaults.data(forKey: key),
              let p = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        apply(p, to: m)
    }

    static func save(_ m: AppModel) {
        guard let data = try? JSONEncoder().encode(snapshot(m)) else { return }
        defaults.set(data, forKey: key)
    }
}

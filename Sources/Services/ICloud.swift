import Foundation

// Port of src/services/icloud.ts — NSUbiquitousKeyValueStore sync of the user-pref subset.
// Reuses record key "armpit" + RN field schema (C1/FR-029) for in-place upgrade.

enum ICloud {
    private static let key = "armpit"
    private static let store = NSUbiquitousKeyValueStore.default
    private static var available: Bool { FileManager.default.ubiquityIdentityToken != nil }
    private static var m: AppModel { AppModel.shared }

    // synced subset (not device-local files) — port of icloud.ts SYNCED
    private static func subset() -> PersistedState {
        var p = PersistedState()
        // credential goes via iCloud Keychain, not the KVS record
        p.server = Credentials.sanitized(m.server); p.servers = m.servers.compactMap(Credentials.sanitized)
        p.theme = m.theme; p.accentColor = m.accentColor; p.iconSync = m.iconSync; p.showRatings = m.showRatings
        p.sections = m.sections; p.stream = m.stream; p.toggles = m.toggles; p.createdLists = m.createdLists
        p.starAlbums = m.starAlbums; p.sleepMin = m.sleepMin; p.output = m.output
        p.eqEnabled = m.eqEnabled; p.eqGains = m.eqGains; p.eqPreset = m.eqPreset
        p.sort = m.sort; p.autoplay = m.autoplay; p.recentSearches = m.recentSearches; p.podcastRate = m.podcastRate
        p.playlistTint = m.playlistTint; p.playlistSort = m.playlistSort; p.smartServerIds = m.smartServerIds
        return p
    }
    private static func applyMerge(_ p: PersistedState) { Persistence.apply(keepingLocalOffline(p, m.toggles.offline), to: m) }
    /// Offline mode is per device (the phone on a plane, not the iPad at home): a synced record
    /// must not flip it. The other toggles still sync.
    static func keepingLocalOffline(_ p: PersistedState, _ local: Bool) -> PersistedState {
        var p = p
        p.toggles?.offline = local
        return p
    }

    // RN's RNCloudKV stored the record as a JSON *string* under "armpit" — write/read a string for parity.
    @discardableResult private static func push() -> Bool {
        var p = subset()
        // monotonic per device: after adopting a peer's stamp, a skewed-behind clock would push
        // records everyone else classifies as stale — and this device's edits would silently revert
        let now = max(Date().timeIntervalSince1970, Persistence.stamp + 1)
        p.updatedAt = now // recency stamp — receivers drop records older than their own state
        guard available, let data = try? JSONEncoder().encode(p), let json = String(data: data, encoding: .utf8) else { return false }
        store.set(json, forKey: key); store.synchronize()
        Persistence.stamp = now
        return true
    }

    /// Automatic applies only (observer + launch): drop records older than this device's state —
    /// a long-offline device's blob must not roll back everything done since — and heal the cloud
    /// by pushing back. Explicit user pulls (enable/restore) bypass this: pressing the button IS
    /// the intent to take the cloud copy. Legacy records without a stamp apply once (migration).
    private static func applyIfNewer(_ c: PersistedState) {
        // equal stamps = our own last push echoing back — re-applying it would revert local edits
        // still inside the save debounce (force-quit right after a change)
        if let ts = c.updatedAt, ts <= Persistence.stamp {
            if ts < Persistence.stamp { autoPush() } // cloud is behind — heal it
            return
        }
        applyMerge(forAutoMerge(c, activeServer: m.server))
        if let ts = c.updatedAt { Persistence.stamp = ts }
    }
    /// An automatic merge never switches THIS device's active server: applying a peer's `server`
    /// switched it here too, stopped playback and wiped the id-keyed caches. The servers list still
    /// syncs. A device with no server yet (fresh install restoring) adopts it.
    /// The one exception: the synced list's own copy of THIS device's server — an edit made
    /// elsewhere (urls, name) applies, and a removal moves to the list's first server, like a local
    /// removeServer would.
    static func forAutoMerge(_ c: PersistedState, activeServer: Server?) -> PersistedState {
        var c = c
        guard let active = activeServer else { return c }
        c.server = nil
        guard let list = c.servers, !list.isEmpty else { return c } // legacy peer: no list to read
        if var copy = list.first(where: { $0.id == active.id }) {
            // an old peer strips the per-server flag: that is not an edit (and must not drop trust)
            if copy.selfSigned == nil { copy.selfSigned = active.selfSigned }
            if copy != Credentials.sanitized(active) { c.server = copy } // edited elsewhere
        } else {
            c.server = list[0] // removed elsewhere
        }
        return c
    }
    private static func pull() -> PersistedState? {
        guard available else { return nil }
        store.synchronize()
        // prefer the RN string record; fall back to a data record (older Swift writes)
        let data: Data? = store.string(forKey: key)?.data(using: .utf8) ?? store.data(forKey: key)
        guard let data else { return nil }
        return try? JSONDecoder().decode(PersistedState.self, from: data)
    }

    /// Onboarding "Restore from iCloud".
    @discardableResult static func restoreFromCloud() -> Bool {
        if !available { m.showToast("iCloud unavailable on this device"); return false }
        // turn sync on BEFORE pulling (RN parity): on a fresh device the KVS mirror often hasn't
        // downloaded yet — with icloud.on set, the didChangeExternally observer applies the backup
        // when it lands instead of discarding it
        m.icloud.on = true; m.icloud.syncing = true
        guard let cloud = pull() else {
            // stay in `syncing`: autoPush is gated on it, so this device's fresh-install defaults
            // can't overwrite the not-yet-downloaded backup; the observer completes the restore
            m.touch(); m.showToast("No iCloud backup found")
            // …but only for a while: with no backup at all (or a KVS that never fires) `syncing`
            // would stick forever and kill every future push — sync silently dead across relaunches.
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                guard m.icloud.syncing else { return } // the observer got there first
                m.icloud.syncing = false; m.touch()
            }
            return false
        }
        applyMerge(cloud)
        if let ts = cloud.updatedAt { Persistence.stamp = ts }
        m.icloud = ICloudState(on: true, last: "just now", restored: true, syncing: false)
        // a backup without a server restores settings only — the user still has to connect
        m.onboarded = m.server != nil
        if !m.onboarded { m.obStep = .connect }
        m.touch()
        m.showToast(m.onboarded ? "Restored from iCloud" : "Settings restored — connect your server")
        return true
    }

    static func enable() {
        m.icloud.on = true; m.icloud.syncing = true
        if let cloud = pull() {
            restored(cloud)
            return
        }
        m.touch()
        // an empty pull may just mean the KVS mirror hasn't finished its initial download — give it
        // a beat before concluding the cloud is empty; pushing right away would overwrite another
        // device's backup with this device's (possibly fresh-install-default) state
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard m.icloud.on, m.icloud.syncing else { return } // user toggled off meanwhile
            if let cloud = pull() { restored(cloud); return }
            let ok = push()
            m.icloud = ICloudState(on: true, last: ok ? "just now" : "never", restored: false, syncing: false)
            m.showToast(ok ? "Uploaded to iCloud" : "iCloud unavailable")
            m.touch()
        }
    }
    private static func restored(_ cloud: PersistedState) {
        applyMerge(cloud)
        if let ts = cloud.updatedAt { Persistence.stamp = ts }
        m.icloud = ICloudState(on: true, last: "just now", restored: true, syncing: false)
        m.showToast("Restored from iCloud")
        m.touch()
    }
    static func disable() { m.icloud.on = false; m.touch(); m.showToast("iCloud sync off") }
    static func toggle() { m.icloud.on ? disable() : enable() }

    /// Push the synced subset on any local change (when sync is on). Called from AppModel.touch's
    /// debounce so an edit actually reaches the KVS — previously only manual sync/enable pushed, so
    /// the cloud went stale and reverted local changes on the next launch merge.
    static func autoPush() {
        // never push while `syncing` (waiting for the KVS mirror): pushing local state there would
        // overwrite another device's backup before it ever downloads
        guard m.icloud.on, !m.icloud.syncing, available, push() else { return }
        if m.icloud.last != "just now" { m.icloud.last = "just now" }
    }

    static func syncNow() {
        guard m.icloud.on else { return }
        m.icloud.syncing = true
        let ok = push()
        m.icloud.syncing = false; if ok { m.icloud.last = "just now" }; m.touch()
        m.showToast(ok ? "Synced to iCloud" : "iCloud unavailable")
    }

    static func deleteCloud() {
        if !available { m.showToast("iCloud unavailable on this device"); return }
        m.icloud.syncing = true
        store.removeObject(forKey: key); store.synchronize()
        m.icloud = ICloudState(on: m.icloud.on, last: "never", restored: false, syncing: false); m.touch()
        m.showToast("iCloud data deleted")
    }
    static func resetToLocal() {
        if !available { m.showToast("iCloud unavailable on this device"); return }
        m.icloud.on = true; m.icloud.syncing = true
        store.removeObject(forKey: key)
        let ok = push()
        m.icloud = ICloudState(on: true, last: ok ? "just now" : "never", restored: false, syncing: false); m.touch()
        m.showToast(ok ? "iCloud reset to this device" : "iCloud unavailable")
    }

    static func initObserver() {
        guard available else { return }
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard m.icloud.on, let c = pull() else { return }
                if m.icloud.syncing { // a pending restore just completed (see restoreFromCloud)
                    applyMerge(c) // explicit restore — take the cloud copy regardless of stamps
                    if let ts = c.updatedAt { Persistence.stamp = ts }
                    m.icloud = ICloudState(on: true, last: "just now", restored: true, syncing: false)
                    m.onboarded = m.server != nil
                } else {
                    applyIfNewer(c)
                }
                m.touch() // persist locally, or a relaunch reverts to pre-sync state
            }
        }
        if m.icloud.on, let c = pull() { applyIfNewer(c); m.touch() }
    }
}

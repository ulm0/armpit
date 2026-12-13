import Foundation
import WatchConnectivity
import Observation

// watchOS side of the companion link: receives now-playing state + artwork from the phone and
// sends transport commands back. Progress is interpolated locally between pushes for smooth UI.
@Observable
final class WatchConnector: NSObject, WCSessionDelegate {
    var np = WatchNowPlaying()
    var artData: Data?
    var artKey = ""
    var reachable = false
    // bumped whenever the phone pushes credentials — reachability doesn't change on a creds-only
    // push, so the library has no other signal that it just came online
    private(set) var credsToken = 0
    // bumped when a push repoints the watch at a DIFFERENT server: the library drill-down holds the
    // old server's ids, so the root pops it
    private(set) var serverGen = 0
    // the iPhone's shuffle / repeat (0 off, 1 all, 2 one), sent beside the state blob (the shared
    // WatchNowPlaying has no fields for them; older phone builds send neither → nil, tiles hidden)
    var phoneShuffle: Bool?
    var phoneRepeat: Int?
    private var syncedAt = Date()  // last state RECEIVED from the phone — drives staleness only
    private var anchor = Date()    // epoch of np.elapsed — drives interpolation
    private var volumeSentAt = Date.distantPast // last crown write to the phone

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        s.delegate = self
        s.activate()
    }

    func send(_ cmd: WatchCommand) {
        let s = WCSession.default
        // queued: a late relative toggle is dropped by the phone, leaving the echo below a lie
        // forever. The absolute form it stands for is always applied.
        let cmd = cmd == .toggle && !s.isReachable ? (np.playing ? .pause : .play) : cmd
        var payload: [String: Any] = [WatchKey.command: cmd.rawValue]
        if s.isReachable {
            s.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else {
            // out of live range (phone app suspended, link flapping): queue instead of dropping the
            // tap silently. play/pause are absolute; the rest carry a timestamp and the phone
            // discards them if they arrive late, so a skip never fires minutes after the fact.
            payload[WatchKey.sentAt] = Date().timeIntervalSince1970
            s.transferUserInfo(payload)
        }
        // materialize the interpolated position BEFORE the echo — switching np.playing changes how
        // `elapsed` is computed, and losing the interpolation makes the bar jump backwards.
        // snapshot first, then re-anchor adjacently so interpolation never mixes epochs.
        // syncedAt is NOT touched: only a received state proves the phone is alive — updating it
        // here would let button retries mask a dead phone forever.
        let e = elapsed
        np.elapsed = e
        anchor = Date()
        // optimistic local echo so the button reacts instantly
        if cmd == .toggle { np.playing.toggle() }
        if cmd == .play { np.playing = true }
        if cmd == .pause { np.playing = false }
    }

    /// Scrub the phone. Not a WatchCommand — it carries a value, and a queued seek delivered
    /// arbitrarily late would yank a track the user has since moved on from; reachable-only.
    func sendSeek(_ frac: Double) {
        let s = WCSession.default
        let f = max(0, min(frac, 1))
        guard s.isReachable, np.duration > 0 else { return }
        s.sendMessage([WatchKey.command: "seek", WatchKey.seekFrac: f], replyHandler: nil, errorHandler: nil)
        np.elapsed = f * np.duration   // optimistic echo; re-anchor so interpolation restarts here
        anchor = Date()
    }

    /// Toggle the phone's shuffle / cycle its repeat ("shuffle" / "repeat"). Relative, so
    /// reachable-only: a queued toggle landing late would flip the mode back under the user.
    func sendMode(_ cmd: String) {
        let s = WCSession.default
        guard s.isReachable else { return }
        s.sendMessage([WatchKey.command: cmd], replyHandler: nil, errorHandler: nil)
        // optimistic echo; the next state push confirms
        if cmd == "shuffle", let v = phoneShuffle { phoneShuffle = !v }
        if cmd == "repeat", let v = phoneRepeat { phoneRepeat = (v + 1) % 3 }
    }

    /// Set the phone's output volume (0...1). Absolute + reachable-only, like seek: a queued level
    /// arriving late would jump the volume under the user.
    func sendVolume(_ v: Double) {
        let s = WCSession.default
        let f = max(0, min(v, 1))
        guard s.isReachable else { return }
        s.sendMessage([WatchKey.command: "vol", WatchKey.volume: f], replyHandler: nil, errorHandler: nil)
        np.volume = f
        volumeSentAt = Date()
    }

    // a persisted applicationContext outlives the phone app — after a long silence a "playing"
    // snapshot is a dead session, not a live one
    var stale: Bool { np.playing && Date().timeIntervalSince(syncedAt) > 60 }

    // elapsed interpolated forward from the last elapsed write while playing
    var elapsed: Double {
        guard np.playing, !stale else { return np.elapsed }
        let e = np.elapsed + Date().timeIntervalSince(anchor)
        return np.duration > 0 ? min(e, np.duration) : e
    }

    private func ingestState(_ data: Data) {
        guard var s = try? JSONDecoder().decode(WatchNowPlaying.self, from: data) else { return }
        // the phone reads outputVolume before our level lands: a push right after a crown turn
        // carries the old level and would yank the crown back mid-rotation
        if Date().timeIntervalSince(volumeSentAt) < 1 { s.volume = np.volume }
        if s.trackKey != artKey { artData = nil } // never show the previous track's art after reconnect
        np = s
        if s.accentHex != WatchTheme.accentHex { WatchTheme.accentHex = s.accentHex }
        let now = Date()
        anchor = now; syncedAt = now
    }

    // extract Sendable values (Data/String/Bool) in the nonisolated callback BEFORE hopping to main —
    // the raw [String: Any] is non-Sendable and can't cross the actor boundary under Swift 6.
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        let stateData = ctx[WatchKey.state] as? Data
        let serverData = ctx[WatchKey.server] as? Data
        let selfSigned = ctx[WatchKey.selfSigned] as? Bool
        let epoch = ctx[WatchKey.pinEpoch] as? Int
        let tints = ctx[WatchKey.tints] as? Data
        let sorts = ctx[WatchKey.sorts] as? Data
        let shuffle = ctx["shuffle"] as? Bool, rep = ctx["repeat"] as? Int
        let r = session.isReachable
        Task { @MainActor in
            self.reachable = r
            if let stateData { self.ingestState(stateData) }
            if WatchCreds.ingest(serverData, selfSigned, hasState: stateData != nil, pinEpoch: epoch) { self.serverGen += 1 }
            WatchPrefs.ingest(tints: tints, sorts: sorts)
            if stateData != nil { self.phoneShuffle = shuffle; self.phoneRepeat = rep }
            self.credsToken += 1
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let stateData = applicationContext[WatchKey.state] as? Data
        let serverData = applicationContext[WatchKey.server] as? Data
        let selfSigned = applicationContext[WatchKey.selfSigned] as? Bool
        let epoch = applicationContext[WatchKey.pinEpoch] as? Int
        let tints = applicationContext[WatchKey.tints] as? Data
        let sorts = applicationContext[WatchKey.sorts] as? Data
        let shuffle = applicationContext["shuffle"] as? Bool, rep = applicationContext["repeat"] as? Int
        Task { @MainActor in
            if let stateData { self.ingestState(stateData) }
            if WatchCreds.ingest(serverData, selfSigned, hasState: stateData != nil, pinEpoch: epoch) { self.serverGen += 1 }
            WatchPrefs.ingest(tints: tints, sorts: sorts)
            if stateData != nil { self.phoneShuffle = shuffle; self.phoneRepeat = rep }
            self.credsToken += 1
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let art = userInfo[WatchKey.art] as? Data
        let key = userInfo[WatchKey.artKey] as? String
        Task { @MainActor in if let art, let key { self.artData = art; self.artKey = key } }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let r = session.isReachable
        Task { @MainActor in self.reachable = r }
    }
}

// The phone's accent colour, mirrored for the whole watch UI (TE.accent reads it). Observable:
// any view body that reads TE.accent re-renders on a change, so the root no longer rebuilds the
// whole TabView (which reset scroll positions and the library drill-down).
@Observable
final class WatchTheme {
    static let shared = WatchTheme()
    private var hex = UserDefaults.standard.string(forKey: "accentHex") ?? Tok.accents[0] {
        didSet { UserDefaults.standard.set(hex, forKey: "accentHex") }
    }
    static var accentHex: String {
        get { shared.hex }
        set { shared.hex = newValue }
    }
}

// Credentials for standalone playback: the phone pushes the full Server via applicationContext;
// token+salt go to the Keychain, the sanitized rest to UserDefaults. hydrate() restores the active
// client at launch so the watch works with the phone absent.
enum WatchCreds {
    // last applied push, in memory only (it carries the token): every state tick re-sends the
    // server, and re-storing it each time churned the Keychain and rebuilt the client every ~5s
    private static var last: (server: Data, selfSigned: Bool?, epoch: Int?)?

    /// `pinEpoch`: the phone's cert-acceptance counter (nil = old phone build / local seed).
    /// Returns true when the push switched to a different server than the stored one.
    @discardableResult
    static func ingest(_ serverData: Data?, _ selfSigned: Bool?, hasState: Bool, pinEpoch: Int? = nil) -> Bool {
        // the phone always sends the server with its state while signed in: state alone = signed out
        guard let serverData else { if hasState { signOut() }; return false }
        if let last, last.server == serverData, last.selfSigned == selfSigned, last.epoch == pinEpoch { return false }
        // an older phone build sends no per-server flag: its global one (or the stored one) applies
        guard let pushed = try? JSONDecoder().decode(Server.self, from: serverData) else { return false }
        let srv = pushed.trusting(legacy: selfSigned ?? UserDefaults.standard.bool(forKey: "selfSigned"))
        last = (serverData, selfSigned, pinEpoch)
        // server switch pushed from the phone: the streaming queue's track ids belong to the
        // old server — stop before repointing the client (downloads keep playing, they're tagged)
        let stored = UserDefaults.standard.data(forKey: "server")
        let oldId = (stored.flatMap { try? JSONDecoder().decode(Server.self, from: $0) })?.id
        let switched = oldId != nil && oldId != srv.id
        if switched, WatchPlayer.shared.current != nil {
            WatchPlayer.shared.stop()
            WatchPlayer.shared.stopNote = "Server changed on iPhone" // else playback just vanishes
        }
        // a new/edited server from the phone: accept its cert afresh (the phone reset its pin too).
        // Only here — never at launch, where a reset would accept whatever cert answers first
        let moved = epochMoved(pinEpoch, serverId: srv.id) // always evaluated: it records the epoch it saw
        if Net.isChangedServer(pushed: srv, storedRecord: stored) || moved { Net.resetPins(srv) }
        Credentials.store(srv)
        UserDefaults.standard.set(try? JSONEncoder().encode(Credentials.sanitized(srv)), forKey: "server")
        UserDefaults.standard.removeObject(forKey: "selfSigned") // legacy global: the record carries it now
        apply(srv)
        return switched
    }
    /// The phone re-accepted its server's cert (re-saved it) since the last push: follow.
    /// First sight of a server's epoch (watch update, reset, newly paired server) only records it:
    /// resetting there would re-pin on a push nobody asked for. Any later CHANGE counts — a lower
    /// one too (the phone app was reinstalled and its counter restarted): intended, it's a re-save.
    static func epochMoved(_ e: Int?, serverId: String, store: UserDefaults = .standard) -> Bool {
        guard let e else { return false }
        let k = "pinEpochSeen:\(serverId)"
        let seen = store.object(forKey: k) as? Int
        store.set(e, forKey: k)
        return seen != nil && seen != e
    }
    private static func signOut() {
        last = nil
        guard let data = UserDefaults.standard.data(forKey: "server") else { return } // already out
        WatchPlayer.shared.stop() // the streaming queue belongs to the account just removed
        Credentials.delete(try? JSONDecoder().decode(Server.self, from: data))
        UserDefaults.standard.removeObject(forKey: "server")
        activeClient = nil
    }
    static func hydrate() {
        guard let data = UserDefaults.standard.data(forKey: "server"),
              let srv = try? JSONDecoder().decode(Server.self, from: data) else { return }
        apply(Credentials.attach(srv).trusting(legacy: UserDefaults.standard.bool(forKey: "selfSigned")))
    }
    private static func apply(_ srv: Server) {
        guard !srv.token.isEmpty else { return }
        setActiveClient(srv)
        Net.updateTrust(server: srv)
    }
}

// Per-playlist state pushed from the phone: generated cover tints + sort keys. Persisted so the
// watch renders them phone-absent; keys are playlist id (manual) or name (smart) — phone scheme.
enum WatchPrefs {
    static func ingest(tints: Data?, sorts: Data?) {
        if let tints, let d = try? JSONDecoder().decode([String: String].self, from: tints) {
            UserDefaults.standard.set(d, forKey: "playlistTint")
        }
        if let sorts, let d = try? JSONDecoder().decode([String: String].self, from: sorts) {
            UserDefaults.standard.set(d, forKey: "playlistSort")
        }
    }
    static var playlistTint: [String: String] { (UserDefaults.standard.dictionary(forKey: "playlistTint") as? [String: String]) ?? [:] }
    static var playlistSort: [String: String] { (UserDefaults.standard.dictionary(forKey: "playlistSort") as? [String: String]) ?? [:] }
}

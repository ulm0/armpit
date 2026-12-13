import Foundation
import Network
import CryptoKit

// Shared URLSession for all server traffic, backing the "Allow self-signed cert" toggle: when the
// toggle is on, server-trust challenges from the configured server's host (and only that host) are
// accepted. Note: AudioStreaming playback uses its own session and is not covered — Playback
// falls back to fetching through this session when the override is active.
nonisolated final class NetDelegate: NSObject, URLSessionDelegate {
    nonisolated(unsafe) private static var trustedHosts: Set<String> = []
    private static let lock = NSLock()
    static func setTrustedHosts(_ hs: Set<String>) { lock.lock(); trustedHosts = hs; lock.unlock() }
    static func setTrustedHost(_ h: String?) { setTrustedHosts(h.map { [$0] } ?? []) }
    private static func isTrusted(_ host: String) -> Bool { lock.lock(); defer { lock.unlock() }; return trustedHosts.contains(host) }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let p = challenge.protectionSpace
        if p.authenticationMethod == NSURLAuthenticationMethodServerTrust, Self.isTrusted(p.host), let trust = p.serverTrust,
           !SecTrustEvaluateWithError(trust, nil) { // a CA-valid cert needs no override — and must not be pinned (it rotates)
            // trust on first use: accept the self-signed leaf seen first for this host, then only
            // that one — "any certificate" let anyone on the path impersonate the server
            guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
                  Self.pinAccepts(Self.fingerprint(SecCertificateCopyData(leaf) as Data), host: p.host, port: p.port) else {
                Self.mismatch(p.host, p.port)
                completionHandler(.cancelAuthenticationChallenge, nil); return
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    // MARK: self-signed pin (leaf SHA-256 per host, UserDefaults — a fingerprint is not a secret)
    // host:port — two services on one host (a reverse proxy and the raw server) present different certs
    private static func pinKey(_ host: String, _ port: Int) -> String { "armpit-pin:\(host.lowercased()):\(port)" }
    /// The rejected request surfaces only as URLError.cancelled — the app hooks this to tell the user
    /// why (and that re-saving the server accepts the new certificate). Once per endpoint per 30s.
    nonisolated(unsafe) static var onPinMismatch: ((String) -> Void)?
    nonisolated(unsafe) private static var lastMismatch: [String: Date] = [:]
    private static func mismatch(_ host: String, _ port: Int) {
        let k = pinKey(host, port)
        lock.lock()
        let fire = lastMismatch[k].map { Date().timeIntervalSince($0) > 30 } ?? true
        if fire { lastMismatch[k] = Date() }
        lock.unlock()
        if fire { onPinMismatch?(host) }
    }
    static func fingerprint(_ der: Data) -> String { SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined() }
    /// First sight pins `fp`; later only an equal fingerprint passes.
    /// Where pins live. tvOS: the app group, so the TV app and its Top Shelf extension (separate
    /// processes, separate .standard) share one pin per host — a cert renewal accepted in the app
    /// was otherwise still rejected by Top Shelf, which has no way to reset it.
    nonisolated(unsafe) static let pinStore: UserDefaults = { // UserDefaults is thread-safe
        #if os(tvOS)
        // a group the build isn't entitled to (unsigned/test builds) drops every write — that
        // would re-pin on every request, i.e. no pinning at all: probe, else stay per-process
        guard let g = UserDefaults(suiteName: "group.com.ulm0.armpit.tv") else { return .standard }
        g.set(true, forKey: "armpit-pin-probe")
        guard g.bool(forKey: "armpit-pin-probe") else { return .standard }
        migratePins(from: .standard, to: g) // builds before the group kept them per process
        return g
        #else
        return .standard
        #endif
    }()
    /// Bumped by the phone on every server save — its "accept the current cert" moment. The Watch
    /// gets it with the server push and resets its own pins when it changes: re-saving the SAME
    /// server (a renewed cert) changes nothing else the Watch could see.
    /// Per server: the Watch only follows its active server, and another server's save must not
    /// open a re-pin window there.
    static func pinEpoch(_ serverId: String) -> Int { pinStore.integer(forKey: "armpit-pin-epoch:\(serverId)") }
    static func bumpPinEpoch(_ serverId: String) { pinStore.set(pinEpoch(serverId) + 1, forKey: "armpit-pin-epoch:\(serverId)") }
    /// Copy pins the old store has and the new one lacks (idempotent): without it, moving the store
    /// re-pinned every host on first contact after the update — a silent TOFU window.
    static func migratePins(from old: UserDefaults, to new: UserDefaults) {
        // a move, not a copy: a later resetPins in the new store must not be undone by the next launch
        for (k, v) in old.dictionaryRepresentation() where k.hasPrefix("armpit-pin:") {
            if new.object(forKey: k) == nil { new.set(v, forKey: k) }
            old.removeObject(forKey: k)
        }
    }

    static func pinAccepts(_ fp: String, host: String, port: Int, store: UserDefaults = pinStore) -> Bool {
        let k = pinKey(host, port)
        guard let pinned = store.string(forKey: k) else { store.set(fp, forKey: k); return true }
        return pinned == fp
    }
    /// Forget the pins of these hosts — the user re-saving or removing a server is the moment a
    /// regenerated certificate gets accepted again.
    static func resetPins(_ urls: [String], store: UserDefaults = pinStore) {
        for case let u? in urls.map(URL.init(string:)) {
            guard let h = u.host else { continue }
            // the challenge's protectionSpace.port is the effective port: 443/80 when the URL omits it
            store.removeObject(forKey: pinKey(h, u.port ?? (u.scheme == "http" ? 80 : 443)))
        }
    }
}

enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        // every request URL carries the auth token+salt as query params — keep those URLs out of
        // the shared on-disk URLCache (Cache.db); the app has its own art/audio disk caches
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        // idle (inter-byte) timeout — the 60s default froze every list on "loading…" against a
        // sleeping/firewalled host. Long audio/art transfers are unaffected; failover kicks in 4x sooner.
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c, delegate: NetDelegate(), delegateQueue: nil)
    }()
    static func updateTrust(host: String?, allow: Bool) { NetDelegate.setTrustedHost(allow ? host : nil) }
    /// Trust every mirror host of a multi-URL server (failover must survive the cert override),
    /// per the server's own selfSigned flag.
    static func updateTrust(server: Server?) {
        updateTrust(servers: server.map { [$0] } ?? [])
    }
    static func resetPins(_ server: Server) { NetDelegate.resetPins(server.allURLs) }
    /// Did the phone push a different server than the one this device stored (sanitized record)?
    /// The phone re-sends the same server on every reconnect — that must not reset a pin.
    static func isChangedServer(pushed: Server, storedRecord: Data?) -> Bool {
        var stored = storedRecord.flatMap { try? JSONDecoder().decode(Server.self, from: $0) }
        // a record from before per-server trust has no flag: that alone is not a different server
        // a switch to another server is not a re-accept: pins are per host:port, so a known server keeps its trust
        if let stored, stored.id != pushed.id { return false }
        if stored?.selfSigned == nil { stored?.selfSigned = pushed.selfSigned }
        var p = pushed; p.token = ""; p.salt = ""; p.apiKey = nil // compare like the stored record: no credential
        return stored != p
    }
    /// Several servers at once — testing a candidate must not drop the active server's override.
    /// Only the hosts of servers that allow a self-signed cert are trusted.
    static func updateTrust(servers: [Server]) {
        NetDelegate.setTrustedHosts(Set(servers.filter { $0.selfSigned == true }.flatMap(\.allURLs).compactMap { URL(string: $0)?.host }))
    }
}

// Cheap network-type probe so streaming can honor the cellular quality profile.
nonisolated final class NetPath {
    nonisolated(unsafe) private static var monitor: NWPathMonitor?
    nonisolated(unsafe) private static var expensive = false
    nonisolated(unsafe) private static var online = true
    nonisolated(unsafe) private static var lastSig: String?
    private static let lock = NSLock()
    /// posted (off-main) when isOnline flips — the TV's offline banner listens
    static let changed = Notification.Name("armpit.netpath.changed")

    static func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        monitor = m
        m.pathUpdateHandler = { path in
            let up = path.status == .satisfied
            // new network (wifi ↔ cellular, VPN): the primary URL may be reachable again — a LAN
            // address that failed over to the public mirror away from home must come back at home.
            // Only on a real change: the handler also fires for updates that change nothing.
            let sig = "\(path.status)|" + path.availableInterfaces.map(\.name).joined(separator: ",")
            lock.lock()
            expensive = path.isExpensive
            let flipped = online != up; online = up
            let moved = lastSig != nil && lastSig != sig; lastSig = sig
            lock.unlock()
            if flipped { NotificationCenter.default.post(name: changed, object: nil) }
            if moved { Task { @MainActor in activeClient?.resetMirror() } }
        }
        m.start(queue: DispatchQueue(label: "armpit.netpath"))
    }
    /// true on cellular / personal hotspot (NWPath.isExpensive)
    static var isExpensive: Bool { lock.lock(); defer { lock.unlock() }; return expensive }
    static var isOnline: Bool { lock.lock(); defer { lock.unlock() }; return online }
}

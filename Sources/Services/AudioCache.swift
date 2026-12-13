import Foundation

// Port of src/services/cache.ts — stream-on-play disk cache for non-downloaded tracks.
// ponytail: FIFO-by-mtime, 512 MB cap; double-bandwidth on first play is accepted.
//
// Files carry their REAL audio extension (flac/mp3/…): AudioStreaming derives the codec from the
// file extension alone, so a generic ".audio" name made it misparse FLAC as guess-the-format —
// the offline glitch. Extension comes from the response MIME, falling back to the track suffix.

enum AudioCache {
    private static let cap = 512 * 1_000_000
    private static let dir = cachesPath("cache/audio") // the legacy-location move runs in hydrate, off main
    private static let budget = CacheBudget(dir, cap: cap)
    // "<id>.<profile>" → cached file (any extension). The stream profile is part of the key: a copy
    // fetched at 128k mp3 must not keep playing after the user picked original quality.
    private static var files: [String: URL] = [:]
    /// The quality profile streamURL uses right now (fmt + rate; no '.' — it separates the key).
    static func profileTag() -> String {
        let s = AppModel.shared.stream, p = NetPath.isExpensive ? s.cellular : s.wifi
        return p.fmt == .original ? "original" : "\(p.fmt.rawValue)-\(p.rate)"
    }
    private static func key(_ id: String, _ tag: String = profileTag()) -> String { "\(id).\(tag)" }
    private static var inflight = Set<String>()
    private static var gen = 0 // bumped by clearAll: a fetch that started before belongs to the old server

    static func cachedPath(_ id: String) -> String? { files[key(id)]?.path }

    static let mimeExt: [String: String] = [
        "audio/flac": "flac", "audio/x-flac": "flac",
        "audio/mpeg": "mp3", "audio/mp3": "mp3",
        "audio/mp4": "m4a", "audio/x-m4a": "m4a", "audio/aac": "aac",
        "audio/ogg": "ogg", "application/ogg": "ogg", "audio/x-wav": "wav", "audio/wav": "wav",
    ]
    /// Real extension for a downloaded payload: response MIME wins (transcodes change the format),
    /// then the track's own suffix (sanitized — it is server-supplied), then mp3.
    static func ext(mime: String?, fallback: String?) -> String {
        if let mime, let e = mimeExt[mime.lowercased()] { return e }
        if let f = fallback, !f.isEmpty { return fsSafe(f) }
        return "mp3"
    }

    /// Subsonic errors and captive portals answer HTTP 200 with a text body — recording one as
    /// audio poisons the track until the cache/download is manually cleared.
    static func looksLikeAudio(_ mime: String?) -> Bool {
        guard let m = mime?.lowercased() else { return true } // no header → trust the request
        if mimeExt[m] != nil || m.hasPrefix("audio/") || m.hasPrefix("video/") { return true }
        return !(m.hasPrefix("text/") || m.contains("json") || m.contains("xml") || m.contains("html"))
    }

    static func streamURL(_ id: String) -> URL? {
        // honor the cellular quality profile when the path is metered (cellular / hotspot)
        let s = AppModel.shared.stream
        let p = NetPath.isExpensive ? s.cellular : s.wifi
        let rate = p.rate == "nolimit" ? 0 : Int(p.rate) ?? 0
        switch p.fmt {
        case .original: return try? getClient().streamURL(id, format: "raw", maxBitRate: 0)
        case .mp3:      return try? getClient().streamURL(id, format: "mp3", maxBitRate: rate)
        case .server:   return try? getClient().streamURL(id, maxBitRate: rate)
        }
    }

    /// Ensure a complete local copy; return its raw path (no file://).
    static func fetchToCache(_ t: QTrack?) async -> String? {
        guard let t else { return nil }
        return await fetchToCache(id: t.id, fmt: t.fmt)
    }

    static func fetchToCache(id: String, fmt: String?) async -> String? {
        guard !id.isEmpty else { return nil }
        await hydration?.value // the launch scan may already know this file
        let tag = profileTag(), k = key(id, tag) // the profile the request below is built with
        if let f = files[k] { return f.path }
        if inflight.contains(k) {
            for _ in 0..<80 where inflight.contains(k) { try? await Task.sleep(nanoseconds: 250_000_000) }
            return files[k]?.path
        }
        guard let url = streamURL(id) else { return nil }
        inflight.insert(k); defer { inflight.remove(k) }
        let g = gen
        do {
            try ensureCacheDir(dir)
            let (tmp, resp) = try await Net.session.download(from: url)
            defer { try? FileManager.default.removeItem(at: tmp) } // no-op once moved into place
            guard g == gen else { return nil }
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw SubsonicError.http(h.statusCode) }
            guard looksLikeAudio(resp.mimeType) else { throw SubsonicError.api("Non-audio response") }
            let dest = dir.appendingPathComponent("\(fsSafe(id)).\(tag).\(ext(mime: resp.mimeType, fallback: fmt))")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            files[k] = dest
            budget.added(dest) { files[$0] = nil }
            return dest.path
        } catch { return nil }
    }

    /// Wipe the whole cache — ids collide across servers, so a server switch must not serve the
    /// old server's audio for a new server's track id.
    static func clearAll() {
        gen += 1
        files = [:]; budget.cleared()
        try? FileManager.default.removeItem(at: dir)
    }

    /// Launch scan off main (see ArtCache.hydrate). `files` is assigned in one go; fetchToCache
    /// waits for it so a copy already on disk isn't downloaded twice.
    private static var hydration: Task<Void, Never>?
    @discardableResult
    static func hydrate() -> Task<Void, Never> {
        let g = gen
        let t = Task {
            let (found, bytes) = await Task.detached(priority: .utility) { scan(cachesDir("cache/audio")) }.value
            guard g == gen else { return } // cleared meanwhile: the scan describes the old cache
            files.merge(found) { cur, _ in cur }
            budget.hydrated(bytes)
        }
        hydration = t
        return t
    }
    nonisolated private static func scan(_ dir: URL) -> ([String: URL], Int) {
        guard let found = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return ([:], 0) }
        var files: [String: URL] = [:]
        for f in found {
            let name = f.deletingPathExtension().lastPathComponent
            // legacy ".audio" names predate the extension fix and misparse, and untagged names
            // predate the profile key (unknown quality) — the cache is disposable, drop them
            if f.pathExtension == "audio" || !name.contains(".") { try? FileManager.default.removeItem(at: f); continue }
            files[fsUnsafe(name)] = f
        }
        return (files, dirBytes(dir))
    }
}

import Foundation

// Port of src/services/artcache.ts — persistent disk cache for cover art (512px, plus a hi-res tier
// for the desktop player's window-height cover).
// ponytail: FIFO-by-mtime eviction; lift to settings if asked.
// 512 MB cap (~8k covers) so "download all artwork" isn't evicting its own tail on big libraries.

enum ArtCache {
    static let size = 512
    /// the desktop player's cover is ~600pt on a 1440pt display (1200px on retina) — 512px upscales
    /// visibly soft there. Only that cover asks for this tier.
    static let hiSize = 1200
    private static let cap = 512 * 1_000_000
    private static let dir = cachesPath("cache/art") // the legacy-location move runs in hydrate, off main
    private static let budget = CacheBudget(dir, cap: cap)
    private static var ready = Set<String>()
    private static var inflight = Set<String>()

    // files, `ready` and `inflight` all use artCacheKey(id); only the request URL takes the full id
    private static func path(_ key: String) -> URL { dir.appendingPathComponent("\(fsSafe(key)).img") }
    // tier files are "<key>@<size>": '@' never occurs in a Subsonic id, and hydrate's artCacheKey
    // leaves those names as they are (no "_<hash>" suffix)
    private static func tierKey(_ id: String, _ size: Int) -> String { size == Self.size ? artCacheKey(id) : "\(artCacheKey(id))@\(size)" }

    /// Error pages / JSON envelopes must not be recorded as cover art — they'd blank the cover forever.
    static func looksLikeImage(_ mime: String?) -> Bool {
        guard let m = mime?.lowercased() else { return true } // no header → trust the request
        return m.hasPrefix("image/") || m == "application/octet-stream"
    }

    /// file URL for a disk-cached cover, or nil.
    static func localArt(_ id: String?, size: Int = ArtCache.size) -> URL? {
        guard let id, ready.contains(tierKey(id, size)) else { return nil }
        return path(tierKey(id, size))
    }

    /// Download the cover to disk once (best-effort) so the next view comes off disk.
    static func ensure(_ id: String?, size: Int = ArtCache.size) async {
        guard let id else { return }
        let key = tierKey(id, size)
        guard !ready.contains(key), !inflight.contains(key), let url = coverArtURL(id, size) else { return }
        inflight.insert(key); defer { inflight.remove(key) }
        await hydration?.value // the launch scan may already know this file
        guard !ready.contains(key) else { return }
        do {
            try ensureCacheDir(dir)
            let (tmp, resp) = try await Net.session.download(from: url)
            defer { try? FileManager.default.removeItem(at: tmp) } // error paths leaked it; no-op once moved
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw SubsonicError.http(h.statusCode) }
            guard looksLikeImage(resp.mimeType) else { throw SubsonicError.api("Non-image response") }
            let dest = path(key)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            ready.insert(key)
            budget.added(dest) { ready.remove($0) }
        } catch { if !ready.contains(key) { try? FileManager.default.removeItem(at: path(key)) } }
    }


    /// Wipe the whole cache — cover-art ids collide across servers, so a server switch must not
    /// serve the old server's cover for a new server's art id.
    /// ponytail: an `ensure` already in flight can land one stale cover after the wipe; add a
    /// generation counter if that ever shows up in practice.
    private static var gen = 0 // bumped by clearAll: a launch scan still running describes the old cache
    static func clearAll() {
        gen += 1
        ready.removeAll(); budget.cleared()
        try? FileManager.default.removeItem(at: dir)
    }

    /// Launch scan + legacy-name migration, off main: on a big library it's thousands of files.
    /// `ready` is assigned in one go, so a reader sees all of it or none; `ensure` waits for it
    /// first, so a cover already on disk isn't fetched again in the meantime.
    private static var hydration: Task<Void, Never>?
    @discardableResult
    static func hydrate() -> Task<Void, Never> {
        let g = gen
        let t = Task {
            let (keys, bytes) = await Task.detached(priority: .utility) { scan(cachesDir("cache/art")) }.value
            guard g == gen else { return } // cleared meanwhile: the scan describes the old cache
            ready.formUnion(keys)
            budget.hydrated(bytes)
        }
        hydration = t
        return t
    }
    nonisolated private static func scan(_ dir: URL) -> (Set<String>, Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return ([], 0) }
        func path(_ key: String) -> URL { dir.appendingPathComponent("\(fsSafe(key)).img") }
        var keys = Set<String>()
        for f in files where f.pathExtension == "img" {
            let name = fsUnsafe(f.deletingPathExtension().lastPathComponent), key = artCacheKey(name)
            if key != name { // cached under a full hashed id before hash keys — adopt it, don't refetch
                if (try? fm.moveItem(at: f, to: path(key))) == nil {
                    try? fm.removeItem(at: f) // a sibling with the same image got there first
                }
                guard fm.fileExists(atPath: path(key).path) else { continue }
            }
            keys.insert(key)
        }
        return (keys, dirBytes(dir))
    }
}

func docDir() -> URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

import Foundation

// Server-supplied ids/suffixes go into filenames. They are attacker-controlled (a hostile or buggy
// server): "../x" style values must not escape the cache directory, and '/' must not split paths.
// Alphanumerics, '-' and '_' (the shapes real Subsonic/Navidrome ids take) pass through untouched,
// so existing cached files keep matching.
nonisolated private let fsAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
nonisolated func fsSafe(_ id: String) -> String {
    id.addingPercentEncoding(withAllowedCharacters: fsAllowed) ?? id
}
nonisolated func fsUnsafe(_ name: String) -> String { name.removingPercentEncoding ?? name }

/// Disk-cache key for a cover-art id. Navidrome ≥0.64 suffixes ids with the image's content hash
/// (`al-<id>_<16 lowercase hex>`) — but only once it has resolved that item's art, so the same
/// album is `al-X` one day and `al-X_<hash>` the next, and every track of an album carries its own
/// `mf-` id with the album art's hash. Keyed by full id, each of those was a fresh download: the
/// cache looked empty on every launch. Keyed by the hash, one image is one file. Anything else
/// (unresolved ids, older servers' `_<hex timestamp>`) keys as the full id.
nonisolated func artCacheKey(_ id: String) -> String {
    guard let sep = id.lastIndex(of: "_") else { return id }
    let hash = id[id.index(after: sep)...]
    let isHash = hash.count == 16 && hash.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    return isHash ? String(hash) : id
}

/// Create a cache dir if needed and exclude it from iCloud/device backups (re-downloadable data).
nonisolated func ensureCacheDir(_ dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var d = dir
    var v = URLResourceValues(); v.isExcludedFromBackup = true
    try? d.setResourceValues(v)
}

/// Re-downloadable caches live in Library/Caches, not Documents: iOS reclaims Caches under storage
/// pressure (only while the app isn't running — hydrate re-reads the dir at launch) and the files
/// stop counting as the user's data. A copy left in Documents by older builds moves over once.
nonisolated func cachesDir(_ sub: String) -> URL {
    let fm = FileManager.default
    let new = cachesPath(sub)
    let old = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(sub)
    if fm.fileExists(atPath: old.path) {
        if fm.fileExists(atPath: new.path) { try? fm.removeItem(at: old) } else {
            try? fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.moveItem(at: old, to: new)) == nil { try? fm.removeItem(at: old) }
        }
    }
    return new
}

/// Library/Caches/<sub> without the legacy move — no disk I/O, safe on main.
nonisolated func cachesPath(_ sub: String) -> URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(sub)
}

nonisolated func fileBytes(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
nonisolated func dirBytes(_ dir: URL) -> Int {
    ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []).reduce(0) { $0 + fileBytes($1) }
}

/// FIFO-by-mtime eviction: delete the oldest files in `dir` until total size ≤ `cap`. Touches no
/// app state, so it runs off main; returns the removed ids (decoded back from the fsSafe filename)
/// and the bytes left. ponytail: not true LRU (no per-hit touch).
nonisolated func fifoEvict(_ dir: URL, cap: Int) -> (removed: [String], total: Int) {
    guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return ([], 0) }
    var entries = files.compactMap { u -> (URL, Int, Date)? in
        let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return (u, v?.fileSize ?? 0, v?.contentModificationDate ?? .distantPast)
    }
    var total = entries.reduce(0) { $0 + $1.1 }
    guard total > cap else { return ([], total) }
    entries.sort { $0.2 < $1.2 } // oldest first
    var removed: [String] = []
    for e in entries where total > cap {
        // only drop the id/total on a successful delete, or the in-memory set desyncs from disk
        guard (try? FileManager.default.removeItem(at: e.0)) != nil else { continue }
        removed.append(fsUnsafe(e.0.deletingPathExtension().lastPathComponent))
        total -= e.1
    }
    return (removed, total)
}

/// Byte budget of one cache dir: a running total (no directory scan per write), and the eviction
/// scan off main, only once the total is over the cap.
/// shortcut: files written while an eviction runs aren't in its returned total, so the count runs
/// a little low until the next launch's hydrate — upgrade to a size per id if that ever matters.
final class CacheBudget {
    private let dir: URL, cap: Int
    private(set) var bytes = 0
    private var evicting = false
    init(_ dir: URL, cap: Int) { self.dir = dir; self.cap = cap }
    /// `total` = dirBytes(dir), measured off main by the launch scan
    func hydrated(_ total: Int) { bytes = total }
    private var gen = 0 // bumped by cleared(): an eviction that started before reports a dir that's gone
    func cleared() { bytes = 0; gen += 1 }
    func added(_ file: URL, onRemove: @escaping (String) -> Void) {
        bytes += fileBytes(file)
        guard bytes > cap, !evicting else { return }
        evicting = true
        let dir = dir, cap = cap, g = gen
        Task {
            let r = await Task.detached(priority: .utility) { fifoEvict(dir, cap: cap) }.value
            evicting = false
            guard g == gen else { return } // cleared meanwhile: its total and ids describe the old cache
            r.removed.forEach(onRemove)
            bytes = r.total
        }
    }
}

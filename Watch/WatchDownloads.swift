import Foundation
import Observation

// Track model for on-watch playback + the offline index (subset of SongDTO the watch needs).
// MainActor like the DTOs — everything that touches it (player, downloads, UI) is MainActor.
struct WatchTrack: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var artist = ""
    var sec = 0
    var coverArt: String?
    var star = false
    // optionals: old persisted index.json entries decode without them
    var created: String?   // library add date (playlist sort)
    var played: String?    // last played (playlist sort)
    var serverId: String?  // which server a DOWNLOAD came from; nil = streamed row / legacy download

    init(id: String, title: String, artist: String = "", sec: Int = 0, coverArt: String? = nil, star: Bool = false) {
        self.id = id; self.title = title; self.artist = artist; self.sec = sec; self.coverArt = coverArt; self.star = star
    }
    init(_ s: SongDTO) {
        self.init(id: s.id, title: s.title, artist: s.artist ?? "", sec: s.duration ?? 0, coverArt: s.coverArt, star: s.starred != nil)
        created = s.created; played = s.played
    }
}

// Background-session downloader for phone-free playback: wrist-down no longer kills transfers.
// One URLSessionDownloadTask per track, enqueued up front; a persisted pending map lets a relaunch
// finish the bookkeeping. Files land in Application Support/offline/<id>.mp3 with a JSON index +
// one small cover jpeg per album.
@Observable
final class WatchDownloads {
    static let shared = WatchDownloads()
    static let sessionId = "armpit.watch.downloads"

    private(set) var index: [WatchTrack] = []
    var progress: (done: Int, total: Int)?   // nil = idle
    var lastError = ""
    // in-flight batch, persisted so a relaunch can finish bookkeeping (or drop dead entries)
    private var pending: [String: WatchTrack] = [:]
    // index.json exists but didn't decode: its files are NOT orphans — never delete them as such
    private var indexUnreadable = false

    nonisolated static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    private nonisolated static var pendingURL: URL { dir.appendingPathComponent("pending.json") }

    // background session: survives wrist-down and app suspension on real hardware. Recreating it
    // with the same identifier (init or the .backgroundTask handler) reattaches to running tasks.
    let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionId)
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        session = URLSession(configuration: cfg, delegate: DLDelegate(), delegateQueue: nil)

        (index, indexUnreadable) = Self.loadIndex(dir: Self.dir)
        if let data = try? Data(contentsOf: Self.pendingURL),
           let saved = try? JSONDecoder().decode([WatchTrack].self, from: data) {
            pending = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        // finish bookkeeping for downloads that landed while the app was dead.
        // REPLACE by id, never skip: a cross-server re-download overwrote the file, and keeping
        // the old server's entry would misattribute the audio forever
        // only when no entry claims the id: otherwise the file may be the OLD server's copy that
        // this download never got to overwrite — the delegate event / sweep below decides
        for (id, t) in pending where Self.localFile(id) != nil && !index.contains(where: { $0.id == id }) {
            pending.removeValue(forKey: id)
            index.removeAll { $0.id == id }
            index.append(t)
        }
        saveIndex(); savePending()
        reconcile()
        if !pending.isEmpty {
            progress = (0, pending.count) // ponytail: bar restarts relative to what's left after a relaunch
            // safety net, run once the session has replayed its queued events (didFinishEvents) — a
            // task that completed while the app was dead is no longer listed, yet its file move is
            // still to be delivered. shortcut: a foreground launch may never get didFinishEvents, so
            // a delayed sweep backs it up; 5s is a guess, revisit if relaunch deliveries run longer.
            Task { try? await Task.sleep(for: .seconds(5)); sweepDead() }
        }
    }

    /// Drop pending entries whose task didn't survive the relaunch.
    func sweepDead() {
        guard !pending.isEmpty else { return }
        session.getAllTasks { tasks in
            let live = Set(tasks.compactMap(\.taskDescription))
            Task { @MainActor in
                let dl = WatchDownloads.shared
                for id in Array(dl.pending.keys) where !live.contains(id) {
                    // a file under an id the index already claims can't be told apart from the
                    // old copy: count it failed rather than retag possibly-wrong audio
                    dl.taskFinished(id, failed: dl.has(id) ? String(localized: "Download failed") : nil)
                }
            }
        }
    }

    // disk and index diverge if the app dies between the file move and saveIndex — an unindexed
    // file is undeletable from the UI, an indexed entry without a file is unplayable. Drop both.
    private func reconcile() {
        let n = index.count
        index = Self.reconcileFiles(dir: Self.dir, index: index, unreadable: indexUnreadable)
        indexUnreadable = false
        if index.count != n { saveIndex(); pruneCovers() }
    }

    // MARK: on-disk library (static, directory-parameterized so tests can run it on a temp dir)

    /// index.json in `dir`. One that exists but can't be read (transient I/O error, a background
    /// relaunch before first unlock) is NOT an empty one: it comes back `unreadable` (treating it as
    /// absent would delete every download), and is copied once to index.unreadable.json before the
    /// bare-entry rebuild overwrites it. On a later readable launch, that backup restores the
    /// metadata of the bare entries (title == id) and is removed.
    static func loadIndex(dir: URL) -> (index: [WatchTrack], unreadable: Bool) {
        let indexURL = dir.appendingPathComponent("index.json")
        let backupURL = dir.appendingPathComponent("index.unreadable.json")
        let fm = FileManager.default
        var index: [WatchTrack] = []
        if fm.fileExists(atPath: indexURL.path) {
            if let data = try? Data(contentsOf: indexURL),
               let saved = try? JSONDecoder().decode([WatchTrack].self, from: data) { index = saved }
            else {
                // keep the original once before the bare-entry rebuild overwrites it (a transient
                // read failure would otherwise cost every title); never overwrite an older backup
                if !fm.fileExists(atPath: backupURL.path) { try? fm.copyItem(at: indexURL, to: backupURL) }
                return ([], true)
            }
        }
        if fm.fileExists(atPath: backupURL.path) {
            if let data = try? Data(contentsOf: backupURL),
               let old = try? JSONDecoder().decode([WatchTrack].self, from: data) {
                let byId = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                index = index.map { t in t.title == t.id ? byId[t.id] ?? t : t }
                writeIndex(index, dir: dir) // persist before the backup goes (reconcile saves only on a count change)
            }
            // restored, or truly corrupt (undecodable now that the index reads): either way done
            try? fm.removeItem(at: backupURL)
        }
        return (index, false)
    }

    /// Disk and index diverge if the app dies between the file move and saveIndex — an unindexed
    /// file is undeletable from the UI, an indexed entry without a file is unplayable. Drop both.
    /// Returns the repaired index.
    static func reconcileFiles(dir: URL, index: [WatchTrack], unreadable: Bool) -> [WatchTrack] {
        var index = index
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let known = Set(index.map { fsSafe($0.id) })
        for f in files where f.pathExtension == "mp3" && !known.contains(f.deletingPathExtension().lastPathComponent) {
            // legacy name from before fsSafe (raw id): it belongs to a known entry — rename, don't delete
            let safe = fsSafe(f.deletingPathExtension().lastPathComponent)
            if known.contains(safe) {
                let dest = dir.appendingPathComponent("\(safe).mp3")
                // both exist (the move fails): the fsSafe copy is the indexed one, the raw one is a leftover
                if (try? fm.moveItem(at: f, to: dest)) == nil,
                   fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: f) }
            } else if unreadable {
                // the index was lost, not the downloads: keep the file as a bare entry (playable and
                // deletable) instead of wiping the whole library
                let id = fsUnsafe(f.deletingPathExtension().lastPathComponent)
                index.append(WatchTrack(id: id, title: id))
            } else {
                try? fm.removeItem(at: f)
            }
        }
        index.removeAll { !fm.fileExists(atPath: dir.appendingPathComponent("\(fsSafe($0.id)).mp3").path) }
        return index
    }

    static func writeIndex(_ index: [WatchTrack], dir: URL) {
        // atomic: a torn index.json would read as "no downloads" and reconcile would drop the files
        if let data = try? JSONEncoder().encode(index) { try? data.write(to: dir.appendingPathComponent("index.json"), options: .atomic) }
    }

    nonisolated static func localFile(_ id: String) -> URL? {
        let u = dir.appendingPathComponent("\(fsSafe(id)).mp3")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    nonisolated static func localCover(_ coverArt: String) -> URL? {
        let u = dir.appendingPathComponent("cover-\(fsSafe(coverArt)).jpg")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func has(_ id: String) -> Bool { index.contains { $0.id == id } }
    /// downloaded FOR THE CURRENT SERVER (legacy untagged counts) — drives the ✓ marks and the
    /// skip-already-downloaded logic; a colliding id from another server must re-download
    func hasForActiveServer(_ id: String) -> Bool {
        let sid = activeClient?.server.id
        return index.contains { $0.id == id && ($0.serverId == nil || $0.serverId == sid) }
    }
    /// local file ONLY when it's safe for this queued track: rows queued from the downloads list
    /// carry their tag; streamed rows fall back to the index tag vs the active server
    func playableLocal(_ t: WatchTrack) -> URL? {
        guard let f = Self.localFile(t.id) else { return nil }
        if t.serverId != nil { return f }
        return hasForActiveServer(t.id) ? f : nil
    }

    /// Queue a batch (album/playlist/favorites). Already-downloaded tracks are skipped.
    func download(_ tracks: [WatchTrack]) {
        let todo = tracks.filter { !hasForActiveServer($0.id) }
        guard !todo.isEmpty, pending.isEmpty else { return } // one batch at a time
        #if DEBUG
        print("WatchDownloads: todo=\(todo.count) freeBytes=\(freeBytes())")
        #endif
        // ~2 MB per 128kbps track + 50 MB floor — a flat 500 MB guard blocked near-full watches
        let free = freeBytes()
        let need = Int64(max(50, todo.count * 2)) * 1024 * 1024
        guard free > need else { lastError = String(localized: "Not enough space (\(Self.bytesLabel(free)) free)"); return }
        guard let client = try? getClient() else { lastError = String(localized: "Server unreachable"); return }
        lastError = ""
        var batch: [String: WatchTrack] = [:]
        var tasks: [URLSessionDownloadTask] = []
        for t in todo {
            // estimate: false — Navidrome's estimated Content-Length overshoots on cold
            // transcodes and URLSession fails the download with -1005 (connection lost)
            guard batch[t.id] == nil, let u = client.streamURL(t.id, format: "mp3", maxBitRate: 128, estimate: false) else { continue }
            let task = session.downloadTask(with: u)
            task.taskDescription = t.id
            var tagged = t; tagged.serverId = client.server.id // downloads belong to a server
            batch[t.id] = tagged
            tasks.append(task)
        }
        guard !batch.isEmpty else { lastError = String(localized: "Server unreachable"); return }
        pending = batch
        savePending()
        progress = (0, batch.count)
        tasks.forEach { $0.resume() }
    }

    /// Per-task bookkeeping (delegate hop, or dead-entry cleanup with failed == nil).
    /// Per-track failure never cancels the rest — the batch just counts it and moves on.
    func taskFinished(_ id: String, failed: String?) {
        guard let t = pending.removeValue(forKey: id) else { return } // cancelled/duplicate callback
        savePending()
        if let failed {
            lastError = failed
        } else if Self.localFile(id) != nil {
            // replace, never skip: a cross-server re-download just overwrote <id>.mp3 — the old
            // server's entry must not keep claiming the file (wrong audio + endless re-downloads)
            index.removeAll { $0.id == id }
            index.append(t)
            saveIndex()
            Task { await fetchCover(t.coverArt) }
        }
        // clear only on a CLEAN finish — `failed` is the message this very callback just stored
        if pending.isEmpty { progress = nil; if failed == nil { lastError = "" } }
        else if let p = progress { progress = (p.total - pending.count, p.total) }
    }

    private func fetchCover(_ coverArt: String?) async {
        guard let coverArt, Self.localCover(coverArt) == nil,
              let u = coverArtURL(coverArt, 180) else { return }
        guard let (data, resp) = try? await Net.session.data(from: u),
              (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true else { return }
        try? data.write(to: Self.dir.appendingPathComponent("cover-\(fsSafe(coverArt)).jpg"), options: .atomic)
    }

    func cancel() {
        guard !pending.isEmpty else { return }
        // snapshot: getAllTasks answers later, and a batch started meanwhile must survive it
        let ids = Set(pending.keys)
        pending = [:]; savePending() // clear first — late delegate callbacks then no-op
        progress = nil
        lastError = "" // a deliberate cancel isn't an error: the row disappearing IS the feedback
        session.getAllTasks { $0.filter { ids.contains($0.taskDescription ?? "") }.forEach { $0.cancel() } }
    }

    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent("\(fsSafe(id)).mp3"))
        index.removeAll { $0.id == id }
        saveIndex()
        pruneCovers()
    }
    func deleteAll() {
        cancel()
        try? FileManager.default.removeItem(at: Self.dir)
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        index = []
        saveIndex()
    }
    private func pruneCovers() {
        let live = Set(index.compactMap { $0.coverArt.map(fsSafe) })
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix("cover-") {
            let id = String(f.deletingPathExtension().lastPathComponent.dropFirst("cover-".count))
            if live.contains(id) { continue }
            // legacy pre-fsSafe name of a live cover: rename instead of deleting
            if live.contains(fsSafe(id)) {
                let dest = Self.dir.appendingPathComponent("cover-\(fsSafe(id)).jpg")
                if (try? FileManager.default.moveItem(at: f, to: dest)) == nil,
                   FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: f) }
            } else { try? FileManager.default.removeItem(at: f) }
        }
    }

    private func saveIndex() { Self.writeIndex(index, dir: Self.dir) }
    private func savePending() {
        if pending.isEmpty { try? FileManager.default.removeItem(at: Self.pendingURL) }
        else if let data = try? JSONEncoder().encode(Array(pending.values)) { try? data.write(to: Self.pendingURL, options: .atomic) }
    }

    func usedBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }
    private func freeBytes() -> Int64 {
        // volumeAvailableCapacityForImportantUsage is unavailable on watchOS — plain capacity it is
        let v = try? Self.dir.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(v?.volumeAvailableCapacity ?? .max)
    }

    nonisolated static func bytesLabel(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
}

// URLSession calls these on its own queue — validate + move the file synchronously (the temp file
// dies when the callback returns), then hop to MainActor for the bookkeeping.
private nonisolated final class DLDelegate: NSObject, URLSessionDownloadDelegate {
    private let trust = NetDelegate() // same self-signed host trust as Net.session

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        let http = downloadTask.response as? HTTPURLResponse
        var fail: String?
        if let code = http?.statusCode, code >= 400 {
            fail = String(localized: "HTTP \(code)")
        } else {
            // Navidrome can 200 a stale id with a JSON error body — don't index garbage
            let size = ((try? FileManager.default.attributesOfItem(atPath: location.path)[.size]) as? Int64) ?? 0
            if size < 100_000, (http?.mimeType ?? "").hasPrefix("audio/") == false {
                fail = String(localized: "Download failed")
            } else {
                let dest = WatchDownloads.dir.appendingPathComponent("\(fsSafe(id)).mp3")
                try? FileManager.default.removeItem(at: dest)
                do { try FileManager.default.moveItem(at: location, to: dest) }
                catch { fail = String(localized: "Download failed") }
            }
        }
        let f = fail
        Task { @MainActor in WatchDownloads.shared.taskFinished(id, failed: f) }
    }

    // every event queued while the app was dead has been delivered: now absent tasks are truly dead
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in WatchDownloads.shared.sweepDead() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return } // success handled above
        #if DEBUG
        // the code only: the error's userInfo holds the request URL — with its credential
        print("WatchDownloads: failed \(id): \((error as NSError).domain) \((error as NSError).code)")
        #endif
        let msg = (error as? URLError)?.code == .cancelled
            ? String(localized: "Cancelled") : String(localized: "Server unreachable")
        Task { @MainActor in WatchDownloads.shared.taskFinished(id, failed: msg) }
    }
}

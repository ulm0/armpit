import Foundation
import UIKit
import Observation

// Port of src/services/downloads.ts — offline downloads (audio + cover art) via FileManager.

enum Downloads {
    private static let dir = docDir().appendingPathComponent("offline")
    private static let artDir = docDir().appendingPathComponent("offline/art")
    private static var artIds = Set<String>()
    private static var inflight = Set<String>()
    private static var artInflight = Set<String>()

    private static func artPath(_ id: String) -> URL { artDir.appendingPathComponent("\(fsSafe(id)).art") }

    static func localCoverURL(_ id: String?) -> URL? {
        guard let id, artIds.contains(id) else { return nil }
        return artPath(id)
    }
    static func offlineArtPath(_ id: String?) -> String? {
        guard let id, artIds.contains(id) else { return nil }
        return artPath(id).path
    }
    // derive the path from the current container: iOS moves the app container on update/restore,
    // so the absolute path persisted in OfflineItem.path goes stale — only its filename (which
    // carries the real audio extension; see the hydrate migration) is reused
    static func offlinePath(_ id: String) -> String? {
        // active-server scope: a colliding id from another server must stream, not play the
        // wrong server's file from disk
        guard let item = AppModel.shared.offlineItem(id) else { return nil }
        let p = dir.appendingPathComponent(URL(fileURLWithPath: item.path).lastPathComponent).path
        // offline/ is excluded from backup: a restored device has the index but not the files —
        // stream those instead of failing (the record stays; re-downloading it overwrites)
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }
    private static func filePath(_ item: OfflineItem) -> String {
        dir.appendingPathComponent(URL(fileURLWithPath: item.path).lastPathComponent).path
    }

    private static func offlineStreamURL(_ id: String) -> URL? {
        let p = AppModel.shared.stream.downloads
        let rate = p.rate == "nolimit" ? 0 : Int(p.rate) ?? 0
        switch p.fmt {
        // original = the untouched file: `download` serves it straight from disk (exact
        // Content-Length, no transcode decision at all), which `stream&format=raw` only approximates
        case .original: return try? getClient().downloadURL(id)
        case .mp3:      return try? getClient().streamURL(id, format: "mp3", maxBitRate: rate, estimate: false)
        case .server:   return try? getClient().streamURL(id, maxBitRate: rate, estimate: false)
        }
    }

    /// ≥ 500 MB free for "important" data (what the system would free up for a user-initiated save).
    static func hasRoom(minBytes: Int64 = 500_000_000) -> Bool {
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return (v?.volumeAvailableCapacityForImportantUsage).map { $0 >= minBytes } ?? true // unknown: don't block
    }

    @discardableResult
    static func downloadTrack(_ t: QTrack) async -> Bool {
        let m = AppModel.shared
        if m.server == nil { m.showToast("Downloads need a server"); return false }
        // only skip if THIS server already has it — a colliding id from another server is
        // different audio and gets overwritten (file name is the shared id)
        // …and only if the FILE is there: a restored device has the record but not the audio
        if offlinePath(t.id) != nil { return true }
        if inflight.contains(t.id) { return false } // another batch is already fetching it
        // a full disk made every track of a batch fail mid-write (and iOS then purges other apps'
        // caches under pressure) — stop while there is still headroom. Callers tell the user once.
        guard hasRoom() else { return false }
        // a server switch during the download makes the payload another server's: the job
        // carries the server it was asked of, checked when the file lands
        let job = DownloadJob(track: t, serverId: m.server?.id)
        guard let url = offlineStreamURL(t.id), let desc = job.encoded else { return false }
        try? ensureCacheDir(dir) // also excluded from backup: re-downloadable, and it can be gigabytes
        inflight.insert(t.id)
        let task = BGDownloads.shared.session.downloadTask(with: url)
        task.taskDescription = desc // survives a relaunch: what this task is for
        return await withCheckedContinuation { c in
            waiting[task.taskIdentifier] = c
            task.resume()
        }
    }

    /// Server switch: queued/running transfers for any other server would only be dropped when
    /// they land (finish's server check) — cancel them now instead of spending the bandwidth.
    /// Compared against the server active WHEN the list arrives, not one captured at the call: a
    /// quick A→B→A switch plus a Download tap must not cancel the fresh A transfers. No server =
    /// every transfer goes.
    static func cancelTasks() {
        Task {
            let tasks = await BGDownloads.shared.session.allTasks
            let current = AppModel.shared.server?.id
            for t in tasks where DownloadJob.decode(t.taskDescription).map({ $0.serverId != current }) ?? false { t.cancel() }
        }
    }

    static var appActive: () -> Bool = { UIApplication.shared.applicationState == .active } // injectable for tests

    // MARK: background transfer results (BGDownloads hops here, on main)
    private static var waiting: [Int: CheckedContinuation<Bool, Never>] = [:]

    /// The audio arrived (`file` = staged copy, nil if staging failed). Also runs after a relaunch
    /// for tasks started in an earlier run — there is no continuation then, only the filing.
    static func landed(taskId: Int, desc: String?, file: URL?, response: URLResponse?) {
        let job = DownloadJob.decode(desc)
        let ok = job.flatMap { j in file.map { finish(j, file: $0, response: response) } } ?? false
        if let file { try? FileManager.default.removeItem(at: file) } // no-op once moved into place
        if let id = job?.track.id { inflight.remove(id) }
        let resume = waiting.removeValue(forKey: taskId)
        guard ok, let job else { resume?.resume(returning: false); return }
        // in the background persist NOW, not on touch()'s 0.3s debounce: the system suspends the app
        // right after the completion handler — the file would be on disk with no record of it. In
        // the foreground the debounce is safe and spares a 50-track batch 50 full encodes.
        if appActive() { AppModel.shared.touch() } else { Persistence.save(AppModel.shared) }
        // the cover follows the audio (foreground session — hydrate retries any that missed)
        Task { await saveArt(job.track.coverArt); resume?.resume(returning: true) }
    }
    static func failed(taskId: Int, desc: String?) {
        if let id = DownloadJob.decode(desc)?.track.id { inflight.remove(id) }
        waiting.removeValue(forKey: taskId)?.resume(returning: false)
    }

    /// File a downloaded payload: validate it, move it into offline/, record it. False = dropped.
    static func finish(_ job: DownloadJob, file: URL, response: URLResponse?) -> Bool {
        let m = AppModel.shared, t = job.track
        guard m.server?.id == job.serverId else { return false } // filed under the new server's ids it would be wrong audio
        if let h = response as? HTTPURLResponse, h.statusCode >= 400 { return false }
        // Subsonic errors arrive as HTTP 200 with a text body — recording one as a completed
        // download would poison the track until manually removed
        guard AudioCache.looksLikeAudio(response?.mimeType) else { return false }
        // real extension: AudioStreaming derives the codec from it (".audio" misparsed FLAC)
        let dest = dir.appendingPathComponent("\(fsSafe(t.id)).\(AudioCache.ext(mime: response?.mimeType, fallback: t.fmt))")
        try? ensureCacheDir(dir)
        try? FileManager.default.removeItem(at: dest)
        guard (try? FileManager.default.moveItem(at: file, to: dest)) != nil else { return false }
        let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // colliding id from another server: addOffline replaces the record, but the old file
        // (extension can differ) and its sole-referent cover would orphan on disk
        let old = m.offline[t.id]
        if let old, filePath(old) != dest.path { try? FileManager.default.removeItem(atPath: filePath(old)) }
        m.addOffline(OfflineItem(id: t.id, title: t.title, artist: t.artist, sec: t.sec, coverArt: t.coverArt,
                                 color: t.color, path: dest.path, size: size, fmt: t.fmt, bitRate: t.bitRate,
                                 sampleRate: t.sampleRate, rgDb: t.rgDb, serverId: job.serverId))
        if let old, let art = old.coverArt, art != t.coverArt,
           !m.offline.values.contains(where: { $0.coverArt == art }) {
            try? FileManager.default.removeItem(at: artPath(art)); artIds.remove(art)
        }
        return true
    }

    /// In-flight batch progress for the Downloads screen (a toast every 10 tracks was the only sign).
    /// Batches add up; both reset once everything queued has landed or failed.
    static let progress = DownloadProgress()

    /// Stop every queued/running transfer (the Downloads screen's CANCEL). Each cancelled task
    /// reports through failed(), so the batches finish and tell the user how far they got.
    static func cancelAll() {
        Task { for t in await BGDownloads.shared.session.allTasks { t.cancel() } }
    }

    static func downloadTracks(_ tracks: [QTrack]) async {
        let m = AppModel.shared
        guard hasRoom() else { m.showToast("Not enough storage for downloads"); return } // once, not per track
        m.showToast(String(localized: "Downloading \(tracks.count) tracks…"))
        progress.total += tracks.count
        defer { if progress.done >= progress.total { progress.done = 0; progress.total = 0 } }
        var ok = 0, done = 0
        // every track is handed to the background session up front: the batch keeps going while
        // the app is suspended (one-at-a-time stopped at whichever track was current)
        await withTaskGroup(of: Bool.self) { g in
            for t in tracks { g.addTask { await downloadTrack(t) } }
            for await r in g {
                if r { ok += 1 }
                done += 1; progress.done += 1
                // a 100-track album on cellular runs for minutes — a single 1.8s toast at the start
                // reads as "nothing is happening"
                if done % 10 == 0, done < tracks.count { m.showToast(String(localized: "Downloading… \(done)/\(tracks.count)")) }
            }
        }
        // partial failures used to report as plain success — the missing tracks were discovered offline
        if ok == 0 { m.showToast("Download failed") }
        else if ok < tracks.count { m.showToast(String(localized: "Downloaded \(ok) of \(tracks.count) tracks")) }
        else { m.showToast(String(localized: "Downloaded \(ok) tracks")) }
    }

    private static func saveArt(_ id: String?) async {
        guard let id, !artIds.contains(id), !artInflight.contains(id), let url = coverArtURL(id, 600) else { return }
        artInflight.insert(id); defer { artInflight.remove(id) }
        let sid = AppModel.shared.server?.id
        do {
            try ensureCacheDir(artDir)
            let (tmp, resp) = try await Net.session.download(from: url)
            defer { try? FileManager.default.removeItem(at: tmp) } // no-op once moved into place
            guard AppModel.shared.server?.id == sid else { return } // another server's cover for this art id
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw SubsonicError.http(h.statusCode) }
            guard ArtCache.looksLikeImage(resp.mimeType) else { throw SubsonicError.api("Non-image response") }
            let dest = artPath(id)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            artIds.insert(id)
        } catch {
            // don't clobber a good file another batch just saved for the same cover
            if !artIds.contains(id) { try? FileManager.default.removeItem(at: artPath(id)) }
        }
    }

    static func removeOffline(_ id: String) {
        let m = AppModel.shared
        if let item = m.offline[id] { delete(item) } else { m.removeOfflineItem(id) }
        m.showToast("Removed from offline")
    }

    private static func delete(_ item: OfflineItem) {
        let m = AppModel.shared
        try? FileManager.default.removeItem(atPath: filePath(item))
        m.removeOfflineItem(item.id)
        if let art = item.coverArt, !m.offline.values.contains(where: { $0.coverArt == art }) {
            try? FileManager.default.removeItem(at: artPath(art)); artIds.remove(art)
        }
    }

    /// Delete every download tagged with this server (Settings → remove server → delete downloads).
    static func purge(serverId: String) {
        for item in AppModel.shared.offline.values where item.serverId == serverId { delete(item) }
    }

    /// Locale-aware units and decimal separator for free ("1,2 GB" in de/fr).
    static func bytesLabel(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// Launch scan, off main: the directory listings and the legacy-name moves run detached and
    /// their results are applied here in one step, so nothing reads a half-filled `artIds`.
    @discardableResult
    static func hydrate() -> Task<Void, Never> {
        // reattach to the background session: transfers from a previous run keep going (and their
        // results get filed); mark them in flight so a re-tap doesn't start a second copy
        Task {
            // only live transfers: a completed/cancelled task can linger in the list and would
            // block a re-tap of its track for the whole run
            let tasks = await BGDownloads.shared.session.allTasks.filter { $0.state == .running || $0.state == .suspended }
            inflight.formUnion(tasks.compactMap { DownloadJob.decode($0.taskDescription)?.track.id })
        }
        let dir = dir, artDir = artDir
        let fmts = AppModel.shared.offline.compactMapValues(\.fmt) // what the legacy migration needs, as Sendable values
        return Task {
            let r = await Task.detached(priority: .utility) { scan(dir: dir, artDir: artDir, fmts: fmts) }.value
            let m = AppModel.shared
            artIds.formUnion(r.artIds)
            // migrated legacy "<id>.audio" files: point their records at the new name
            for (id, path) in r.moved {
                guard var item = m.offline[id] else { continue }
                item.path = path; m.offline[id] = item; m.touch()
            }
            // covers that didn't follow their audio (app suspended when it landed): fetch them now
            let missingArt = Set(m.offline.values.compactMap(\.coverArt)).subtracting(artIds)
            if !missingArt.isEmpty { Task { for id in missingArt { await saveArt(id) } } }
            // offline/ is excluded from backup: after a restore the index survives but the files don't.
            // Drop those records so the UI stops calling them downloaded (re-downloading adds them back).
            // No dir = no files; a dir that exists but can't be listed = don't prune on a guess.
            if let present = r.present {
                // re-check on disk: a download that landed while the scan ran isn't in `present`
                let missing = m.offline.values.filter { !present.contains(URL(fileURLWithPath: $0.path).lastPathComponent) && !FileManager.default.fileExists(atPath: filePath($0)) }.map(\.id)
                if !missing.isEmpty { missing.forEach { m.offline[$0] = nil }; m.touch() }
            }
        }
    }
    nonisolated private static func scan(dir: URL, artDir: URL, fmts: [String: String]) -> (artIds: Set<String>, moved: [(String, String)], present: Set<String>?) {
        let fm = FileManager.default
        let artIds = Set(((try? fm.contentsOfDirectory(at: artDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "art" }.map { fsUnsafe($0.deletingPathExtension().lastPathComponent) })
        // migrate legacy "<id>.audio" downloads to their real extension (from the stored track
        // suffix): AudioStreaming picks the codec by extension, and ".audio" misparses FLAC
        var moved: [(String, String)] = []
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "audio" {
            let id = fsUnsafe(f.deletingPathExtension().lastPathComponent)
            guard let fmt = fmts[id], !fmt.isEmpty else { continue }
            let dest = dir.appendingPathComponent("\(fsSafe(id)).\(fsSafe(fmt))")
            guard (try? fm.moveItem(at: f, to: dest)) != nil else { continue }
            moved.append((id, dest.path))
        }
        let present: Set<String>? = (try? fm.contentsOfDirectory(atPath: dir.path)).map(Set.init) ?? (fm.fileExists(atPath: dir.path) ? nil : [])
        return (artIds, moved, present)
    }
}

/// What a background download is for. Travels in the task's taskDescription, so a transfer that
/// finishes after a relaunch can still be filed — and only for the server it was asked of.
struct DownloadJob: Codable {
    var track: QTrack
    var serverId: String?
    var encoded: String? { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } }
    static func decode(_ s: String?) -> DownloadJob? { s.flatMap { try? JSONDecoder().decode(DownloadJob.self, from: Data($0.utf8)) } }
}

/// Offline downloads on a background URLSession: they continue while the app is suspended or
/// killed, and the system relaunches it to deliver the results (AppDelegate hands over the
/// completion handler). Callbacks arrive off-main and hop to Downloads on main.
nonisolated final class BGDownloads: NSObject, URLSessionDownloadDelegate {
    static let shared = BGDownloads()
    static let identifier = "com.ulm0.armpit.downloads"
    private let trust = NetDelegate() // same self-signed rules (and pins) as Net.session
    // set once in init (a background session id may only be attached once per process)
    nonisolated(unsafe) private(set) var session: URLSession!
    private override init() {
        super.init()
        let c = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false            // the user asked for it now
        c.httpMaximumConnectionsPerHost = 2  // each may be a server-side transcode
        c.urlCache = nil                     // request URLs carry the credential
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }
    /// from application(_:handleEventsForBackgroundURLSession:) (main); taken by
    /// urlSessionDidFinishEvents (delegate queue) — behind a lock, the two run on different threads
    private let lock = NSLock()
    nonisolated(unsafe) private var _eventsDone: (() -> Void)?
    var eventsDone: (() -> Void)? {
        get { lock.withLock { _eventsDone } }
        set { lock.withLock { _eventsDone = newValue } }
    }
    private func takeEventsDone() -> (() -> Void)? { lock.withLock { defer { _eventsDone = nil }; return _eventsDone } }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // `location` is deleted when this returns: stage the file synchronously, file it on main
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)")
        let ok = (try? FileManager.default.moveItem(at: location, to: staged)) != nil
        let id = downloadTask.taskIdentifier, desc = downloadTask.taskDescription, resp = downloadTask.response
        // main queue, not Task: strict FIFO, so urlSessionDidFinishEvents' done() is queued behind every landed()
        DispatchQueue.main.async { MainActor.assumeIsolated { Downloads.landed(taskId: id, desc: desc, file: ok ? staged : nil, response: resp) } }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return } // a success already went through didFinishDownloadingTo
        let id = task.taskIdentifier, desc = task.taskDescription
        DispatchQueue.main.async { MainActor.assumeIsolated { Downloads.failed(taskId: id, desc: desc) } }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let done = takeEventsDone()
        // main queue FIFO: runs after every landed()/failed() hop queued before it; one more save
        // covers anything still on touch()'s debounce, then the system may suspend the app
        DispatchQueue.main.async { MainActor.assumeIsolated { Persistence.save(AppModel.shared) }; done?() }
    }
}

@Observable final class DownloadProgress {
    var done = 0
    var total = 0
}

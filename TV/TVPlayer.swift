import Foundation
import MediaPlayer
import Observation
import UIKit

// Standalone tvOS playback on the shared AudioStreaming engine (Sources/Audio/AudioEngine.swift) —
// the same graph the iPhone uses: gapless queueing, 10-band EQ, ReplayGain, and real original-format
// decode (FLAC works now; the AVQueuePlayer era transcoded everything). Queue orchestration is a
// compact port of Sources/Audio/Playback.swift minus downloads/cache and the self-signed stream
// workaround (AudioStreaming owns its connection — a self-signed server still can't stream; the API
// and artwork honor the trust toggle. Known v1 limitation, unchanged from the AVPlayer era).
//
// System integration ceiling on tvOS with a custom AVAudioEngine pipeline:
// MPNowPlayingInfoCenter + MPRemoteCommandCenter + an active .playback session (all wired inside
// AudioEngine.configure()/play()) — that yields Siri Remote play/pause/skip, the Control Center
// audio card, and the system now-playing overlay when info is current. MPNowPlayingSession — the
// API that opts into the *automatic* overlay + per-scene routing — only accepts AVPlayer instances,
// so a custom engine cannot adopt it; the info-center route is as far as tvOS allows here.
/// mirrors Sources/Model/AppModel.swift (AppModel isn't in the TV target)
enum RepeatMode: Int { case off = 0, all = 1, one = 2 }

@Observable
final class TVPlayer {
    static let shared = TVPlayer()

    private(set) var queue: [SongDTO] = []
    private(set) var index = 0
    /// bumps on every explicit start (play/playEpisode/playStream — never auto-advance);
    /// TVRoot observes it to switch to the Now Playing tab
    private(set) var playedToken = 0
    var playing = false
    var elapsed = 0.0
    /// last playback attempt died (bad URL / dead server) — the TV had no on-screen sign at all
    var loadFailed = false
    /// non-nil = internet radio stream mode: no queue, no next/prev, no autoplay
    private(set) var radioTitle: String?
    private(set) var sleepMinutes = 0
    var autoplay = UserDefaults.standard.object(forKey: "autoplay") == nil || UserDefaults.standard.bool(forKey: "autoplay") {
        didSet { UserDefaults.standard.set(autoplay, forKey: "autoplay"); TVCloudSync.touch() } // autoplay is in the iCloud subset
    }
    // shuffle + repeat (phone semantics: Sources/Audio/Playback.swift)
    private(set) var shuffle = UserDefaults.standard.bool(forKey: "shuffle") {
        didSet { UserDefaults.standard.set(shuffle, forKey: "shuffle") }
    }
    private(set) var repeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeatMode")) ?? .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode"); armNext() } // .one disarms the gapless next inside armNext
    }
    /// queue order before shuffle reordered it — restored when shuffle turns off
    private var unshuffled: [SongDTO]?
    // playback prefs (iPhone defaults: gapless on, replaygain off)
    var gapless = UserDefaults.standard.object(forKey: "gapless") == nil || UserDefaults.standard.bool(forKey: "gapless") {
        didSet { UserDefaults.standard.set(gapless, forKey: "gapless"); armNext() } // off → disarm inside armNext
    }
    var replaygain = UserDefaults.standard.bool(forKey: "replaygain") {
        didSet { UserDefaults.standard.set(replaygain, forKey: "replaygain"); applyRg() }
    }
    // EQ (persisted; applied to the engine at init and on every change)
    private(set) var eqEnabled = UserDefaults.standard.bool(forKey: "eqEnabled")
    private(set) var eqGains = (UserDefaults.standard.array(forKey: "eqGains") as? [Double]) ?? Array(repeating: 0.0, count: 10)
    private(set) var eqPreset = UserDefaults.standard.string(forKey: "eqPreset") ?? "Flat"

    var current: SongDTO? { queue.indices.contains(index) ? queue[index] : nil }

    private let engine = AudioEngine()
    private var radioURL: URL?
    private var sleepTimer: Timer?
    private var toppingUp = false
    // podcast episode currently playing (nil for music/radio) — drives server bookmarks
    private var episodeId: String?
    private var lastBookmark = 0.0
    // engine reached a terminal stop (natural end / error): resume() on the stopped player is a
    // silent no-op — the next "play" must reload instead
    private var ended = false
    private var failStreak = 0

    private init() {
        engine.configure() // session + interruption/route observers + MPRemoteCommandCenter targets
        eqGains = Array((eqGains + Array(repeating: 0.0, count: 10)).prefix(10)) // heal a short persisted array
        engine.setEqEnabled(eqEnabled)
        engine.setEqGains(eqGains)
        engine.onProgress = { [weak self] pos, _ in
            guard let self else { return }
            elapsed = pos
            // episode resume point, every 30s (cross-device via the server's bookmarks)
            if let eid = episodeId, pos > 5, Date().timeIntervalSince1970 - lastBookmark > 30 {
                lastBookmark = Date().timeIntervalSince1970
                Task { try? await getClient().createBookmark(eid, positionMs: Int(pos * 1000)) }
            }
        }
        engine.onState = { [weak self] on in self?.playing = on }
        engine.onEnded = { [weak self] in self?.endedNaturally() }
        engine.onError = { [weak self] in self?.failed() }
        engine.onAdvance = { [weak self] in self?.advanced() }
        engine.onRemote = { [weak self] a in self?.remote(a) }
        UIApplication.shared.beginReceivingRemoteControlEvents() // now-playing eligibility on tvOS
    }

    // MARK: transport

    func play(_ tracks: [SongDTO], at i: Int) {
        guard tracks.indices.contains(i) else { return }
        radioTitle = nil; radioURL = nil; episodeId = nil
        failStreak = 0
        if shuffle, tracks.count > 1 { // like the phone: picked track first, rest shuffled
            unshuffled = tracks
            queue = [tracks[i]] + tracks.enumerated().filter { $0.offset != i }.map(\.element).shuffled()
            index = 0
        } else {
            unshuffled = nil
            queue = tracks; index = i
        }
        playedToken += 1
        startCurrent()
    }

    /// Jump within the existing queue (queue-sheet row) — unlike play() it never reshuffles.
    func jump(to i: Int) {
        guard radioTitle == nil, queue.indices.contains(i) else { return }
        failStreak = 0
        index = i
        playedToken += 1
        startCurrent()
    }

    func cycleRepeat() { repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3)! }

    /// ON: current stays put, upcoming reshuffles (order snapshotted). OFF: snapshot order restored.
    func toggleShuffle() {
        shuffle.toggle()
        guard radioTitle == nil, episodeId == nil, !queue.isEmpty else { return }
        if shuffle {
            guard queue.count > index + 1 else { unshuffled = queue; return }
            unshuffled = queue
            queue = Array(queue[0...index]) + Array(queue[(index + 1)...]).shuffled()
        } else {
            guard let base = unshuffled else { return }
            unshuffled = nil
            // reorder the LIVE entries (they carry star edits) by the snapshot; tracks added
            // while shuffled (autoplay/playNext) keep their relative order at the tail
            let curId = current?.id
            var pos: [String: Int] = [:]
            for (i, t) in base.enumerated() where pos[t.id] == nil { pos[t.id] = i }
            queue = queue.enumerated()
                .sorted { (pos[$0.element.id] ?? base.count + $0.offset) < (pos[$1.element.id] ?? base.count + $1.offset) }
                .map(\.element)
            index = queue.firstIndex(where: { $0.id == curId }) ?? 0
        }
        engine.setNext(nil, nil) // the armed target is likely no longer the next track
        armNext()
    }

    /// Drop everything after the current track (the phone's Playback.clearUpNext).
    func clearUpNext() {
        guard radioTitle == nil, index + 1 < queue.count else { return }
        queue = Array(queue.prefix(index + 1))
        engine.setNext(nil, nil) // the armed gapless target no longer exists
    }

    /// Drop one upcoming track (queue row menu). Ahead of the cursor only — dropping the playing
    /// track would mean deciding what plays instead. The unshuffled snapshot keeps the entry, but
    /// restoring order only reorders LIVE rows, so the removal survives a shuffle toggle.
    func remove(at i: Int) {
        guard radioTitle == nil, i > index, queue.indices.contains(i) else { return }
        let wasNext = i == index + 1
        queue.remove(at: i)
        if wasNext { engine.setNext(nil, nil); armNext() } // the armed gapless target just vanished
    }

    /// Reorder an upcoming track (queue row menu: move up/down). Upcoming only — the playing track
    /// stays put. Re-arms when the slot right after the cursor changed hands (the gapless target).
    func move(from i: Int, to j: Int) {
        guard radioTitle == nil, i > index, j > index, i != j,
              queue.indices.contains(i), queue.indices.contains(j) else { return }
        let t = queue.remove(at: i)
        queue.insert(t, at: j)
        if i == index + 1 || j == index + 1 { engine.setNext(nil, nil); armNext() }
    }

    /// One-off shuffled start (album/playlist "shuffle" key — the phone's playShuffled):
    /// turn shuffle on, then play() does picked-first-then-shuffled from a random pick.
    func playShuffled(_ tracks: [SongDTO]) {
        guard !tracks.isEmpty else { return }
        if !shuffle { shuffle = true }
        play(tracks, at: Int.random(in: 0..<tracks.count))
    }

    /// Insert after the current track; falls back to plain play when nothing is loaded.
    func playNext(_ t: SongDTO) {
        guard radioTitle == nil, episodeId == nil, !queue.isEmpty else { play([t], at: 0); return }
        queue.insert(t, at: min(index + 1, queue.count))
        engine.setNext(nil, nil) // the previously armed gapless target is stale now
        armNext()
    }

    func addToQueue(_ t: SongDTO) {
        guard radioTitle == nil, episodeId == nil, !queue.isEmpty else { play([t], at: 0); return }
        queue.append(t)
        armNext() // no-op unless it just became the (unarmed) next
    }

    /// Song radio: seed track first, then the similar run (like the phone's "Play similar").
    func playSimilar(_ t: SongDTO) {
        let token = playedToken
        Task {
            // the user started something else during the fetch: don't yank it away
            guard let similar = try? await getClient().getSimilarSongs2(t.id, count: 50) else {
                if token == playedToken { loadFailed = true }
                return
            }
            guard token == playedToken else { return }
            play([t] + similar.filter { $0.id != t.id }, at: 0)
        }
    }

    /// Podcast episode: single synthetic queue entry (transport/now-playing just work),
    /// plus the server bookmark resume + 30s cadence the phone does.
    func playEpisode(_ e: PodcastEpisodeDTO, channel: String?) {
        guard let sid = e.streamId else { return }
        var t = SongDTO(id: sid, title: e.title ?? "")
        t.artist = channel; t.coverArt = e.coverArt; t.duration = e.duration
        radioTitle = nil; radioURL = nil
        failStreak = 0
        unshuffled = nil // the snapshot belonged to the replaced music queue
        queue = [t]; index = 0
        episodeId = sid; lastBookmark = Date().timeIntervalSince1970
        playedToken += 1
        startCurrent()
        Task { // resume where any device left off
            guard let bm = (try? await getClient().getBookmarks())?.first(where: { $0.id == sid }),
                  bm.positionMs > 5000, self.episodeId == sid else { return }
            let s = Double(bm.positionMs) / 1000
            engine.seek(s)
            elapsed = s
        }
    }

    /// Optimistic star write-back for a queue row (context menu in QueueView).
    func setStarred(_ id: String, _ on: Bool) {
        if let i = queue.firstIndex(where: { $0.id == id }) { queue[i].starred = on ? "1" : nil }
    }

    /// Internet radio: one live stream, bypassing the queue (next/prev/autoplay disabled).
    func playStream(url: URL, title: String) {
        queue = []; index = 0; elapsed = 0
        episodeId = nil
        radioTitle = title; radioURL = url
        ended = false; failStreak = 0; loadFailed = false
        playedToken += 1
        engine.setNext(nil, nil)
        engine.setRate(1); engine.setVolume(1)
        engine.play(url, TrackMeta(title: title, artist: "", duration: 0))
    }

    func toggle() {
        guard current != nil || radioTitle != nil else { return }
        if playing {
            engine.pause()
            // pausing an episode saves the spot right away — the 30s cadence alone would lose
            // up to half a minute on quit
            if let eid = episodeId, elapsed > 0 {
                Task { try? await getClient().createBookmark(eid, positionMs: Int(elapsed * 1000)) }
            }
            return
        }
        failStreak = 0
        if ended { // resume() after a terminal stop silently no-ops — reload instead
            if let radioURL, let rt = radioTitle { playStream(url: radioURL, title: rt) } // reconnect, not a stale buffer
            else { startCurrent() }
            return
        }
        engine.resume()
    }

    func next() {
        guard radioTitle == nil, !queue.isEmpty else { return }
        // repeat-all wraps past the end (episodes are a single synthetic entry — never wrap them)
        let ni = index + 1 < queue.count ? index + 1 : (repeatMode == .all && episodeId == nil ? 0 : -1)
        guard ni >= 0 else { return }
        failStreak = 0
        index = ni
        startCurrent()
    }

    func prev() {
        guard radioTitle == nil else { return }
        if elapsed > 3 { engine.seek(0); elapsed = 0; return }
        if index == 0 {
            if repeatMode == .all, episodeId == nil, queue.count > 1 { // wrap to the last track
                failStreak = 0
                index = queue.count - 1
                startCurrent()
            } else {
                engine.seek(0); elapsed = 0
            }
            return
        }
        failStreak = 0
        index -= 1
        startCurrent()
    }

    /// Absolute seek (scrubber). No-op for radio — a live stream is unseekable.
    func seek(_ seconds: Double) {
        guard radioTitle == nil, let d = current?.duration, d > 0 else { return }
        let s = min(Double(d), max(0, seconds))
        engine.seek(s)
        elapsed = s
    }

    /// Star/unstar the current track, optimistically; revert on server failure.
    func toggleStar() {
        guard queue.indices.contains(index) else { return }
        let id = queue[index].id
        let loved = queue[index].starred != nil
        queue[index].starred = loved ? nil : "1"
        Task {
            do {
                if loved { try await getClient().unstar(id, type: "song") }
                else { try await getClient().star(id, type: "song") }
            } catch {
                if let i = queue.firstIndex(where: { $0.id == id }) { queue[i].starred = loved ? "1" : nil }
            }
        }
    }

    /// 5-dot rating on the playing track, optimistic with rollback (phone Player.setRating).
    /// Picking the current value clears it.
    func setRating(_ n: Int) {
        guard queue.indices.contains(index) else { return }
        let id = queue[index].id, old = queue[index].userRating ?? 0
        let v = n == old ? 0 : n
        setQueueRating(id, v)
        Task {
            do { try await getClient().setRating(id, rating: v) }
            catch { setQueueRating(id, old) }
        }
    }
    private func setQueueRating(_ id: String, _ v: Int) {
        for i in queue.indices where queue[i].id == id { queue[i].userRating = v }
    }

    /// Sleep timer (session-only): 0 cancels; -1 stops at the end of the current track;
    /// otherwise pause after `min` minutes.
    func setSleep(_ min: Int) {
        sleepTimer?.invalidate(); sleepTimer = nil
        sleepMinutes = min
        armNext() // end-of-track disarms the gapless next (and turning it off re-arms)
        guard min > 0 else { return }
        sleepTimer = Timer.scheduledTimer(withTimeInterval: Double(min) * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sleepMinutes = 0; self.sleepTimer = nil
                if self.playing { self.toggle() } // toggle's pause also saves the episode bookmark
            }
        }
    }

    /// Full reset (sign out): stop audio, drop queue + radio + timers + system now-playing.
    func stop() {
        engine.setNext(nil, nil)
        engine.stop()
        queue = []; index = 0; playing = false; elapsed = 0
        unshuffled = nil
        radioTitle = nil; radioURL = nil; episodeId = nil
        sleepTimer?.invalidate(); sleepTimer = nil; sleepMinutes = 0
        ended = true; loadFailed = false; failStreak = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: EQ (persisted; the engine's AVAudioUnitEQ sits in its graph like on the phone)

    func setEqEnabled(_ on: Bool) {
        eqEnabled = on
        UserDefaults.standard.set(on, forKey: "eqEnabled")
        engine.setEqEnabled(on)
    }

    func setEqGains(_ g: [Double], preset: String) {
        eqGains = Array((g + Array(repeating: 0.0, count: 10)).prefix(10))
        eqPreset = preset
        UserDefaults.standard.set(eqGains, forKey: "eqGains")
        UserDefaults.standard.set(preset, forKey: "eqPreset")
        engine.setEqGains(eqGains)
    }

    // MARK: internals

    private func urlFor(_ t: SongDTO) -> URL? {
        // Format/bitrate follow Settings; "raw" = original quality — the engine decodes FLAC,
        // so raw really works now (the AVPlayer-era caveat is gone).
        let p = TVPrefs.shared
        return p.streamFmt == "raw"
            ? (try? getClient())?.streamURL(t.id, format: "raw")
            : (try? getClient())?.streamURL(t.id, format: "mp3", maxBitRate: p.streamRate)
    }

    private func meta(_ t: SongDTO) -> TrackMeta {
        TrackMeta(title: t.title, artist: t.artist ?? "", duration: Double(t.duration ?? 0),
                  artworkURL: coverArtURL(t.coverArt, 600))
    }

    /// ReplayGain attenuation on the engine's gain stage (identical to the phone's setRg).
    private func applyRg() {
        let db = replaygain ? current?.replayGain?.trackGain : nil
        engine.setVolume(db.map { min(1, pow(10, $0 / 20)) } ?? 1)
    }

    private func startCurrent() {
        guard let t = current else { return }
        loadFailed = false
        engine.setNext(nil, nil) // drop any armed gapless target before switching tracks
        guard let u = urlFor(t) else { playing = false; ended = true; loadFailed = true; return }
        ended = false
        elapsed = 0
        applyRg()
        engine.setRate(1)
        engine.play(u, meta(t)) // engine arms the session + publishes now-playing info
        if TVPrefs.shared.scrobble, episodeId == nil { // "now playing" ping (music only)
            Task { try? await getClient().scrobble(t.id, submission: false) }
        }
        armNext()
        topUpAutoplay()
    }

    /// Keep the next track queued in the engine so it advances gaplessly (pref-gated).
    /// Repeat-one disarms: an armed next would gapless-advance past the track we must replay.
    /// Repeat-all arms queue[0] on the last track (count > 1: a lone track would arm its own URL).
    /// Queue index to arm as the gapless next: the following track, or queue[0] on the last track
    /// under repeat all (count > 1: a lone track replays via endedNaturally). nil = nothing to arm.
    static func armIndex(after i: Int, count: Int, repeat r: RepeatMode) -> Int? {
        i + 1 < count ? i + 1 : (r == .all && count > 1 ? 0 : nil)
    }
    /// Index after a gapless takeover: the armed track was the next one, or the repeat-all wrap.
    static func indexAfterTakeover(_ i: Int, count: Int) -> Int { i + 1 < count ? i + 1 : 0 }

    func armNext() {
        let n = Self.armIndex(after: index, count: queue.count, repeat: repeatMode)
        guard gapless, repeatMode != .one, sleepMinutes != -1, radioTitle == nil, episodeId == nil,
              let n, let u = urlFor(queue[n]) else { engine.setNext(nil, nil); return }
        engine.setNext(u, meta(queue[n]))
    }

    // MARK: autoplay (port of iOS Playback.topUpAutoplay/autoplayMore)

    /// Similar-first batch; getSimilarSongs2 is sparse without Last.fm on the server → pad with random.
    private func autoplayBatch() async -> [SongDTO] {
        guard let last = queue.last else { return [] }
        let seen = Set(queue.map(\.id))
        var out = ((try? await getClient().getSimilarSongs2(last.id, count: 30)) ?? []).filter { !seen.contains($0.id) }
        if out.count < 15 {
            let have = Set(out.map(\.id))
            let pad = ((try? await getClient().getRandomSongs(30)) ?? []).filter { !seen.contains($0.id) && !have.contains($0.id) }
            out += pad.prefix(30 - out.count)
        }
        return out
    }

    /// Extend the queue while the LAST track is still playing. Appends only — never moves the index.
    private func topUpAutoplay() {
        guard autoplay, repeatMode == .off, radioTitle == nil, episodeId == nil, !queue.isEmpty, index == queue.count - 1, !toppingUp else { return }
        toppingUp = true
        let lastId = queue[index].id
        Task {
            let add = await autoplayBatch()
            toppingUp = false
            // a user-initiated load during the fetch invalidates the append point
            guard queue.last?.id == lastId, !add.isEmpty else { return }
            queue += add
            armNext() // arm the gapless target now that a next track exists
        }
    }

    // MARK: engine events

    /// Gapless takeover: the engine already switched to the armed next track.
    private func advanced() {
        failStreak = 0
        if TVPrefs.shared.scrobble, let t = current { Task { try? await getClient().scrobble(t.id) } }
        index = Self.indexAfterTakeover(index, count: queue.count); elapsed = 0 // repeat-all wraps (see armNext)
        applyRg()
        if TVPrefs.shared.scrobble, let t = current { Task { try? await getClient().scrobble(t.id, submission: false) } }
        armNext()
        topUpAutoplay()
    }

    /// Natural end with nothing armed (gapless off, last track, radio, or episode).
    private func endedNaturally() {
        failStreak = 0
        if radioTitle != nil { playing = false; ended = true; return }
        if let eid = episodeId { // episode finished — clear the resume point, never autoplay after it
            episodeId = nil
            Task { try? await getClient().deleteBookmark(eid) }
            playing = false; elapsed = 0; ended = true
            if sleepMinutes == -1 { sleepMinutes = 0 }
            return
        }
        if TVPrefs.shared.scrobble, let t = current { Task { try? await getClient().scrobble(t.id) } }
        if sleepMinutes == -1 { // sleep "end of track": stop here (play restarts this track)
            sleepMinutes = 0
            playing = false; elapsed = 0; ended = true
            return
        }
        if repeatMode == .one { startCurrent(); return } // replay in place (armNext stayed disarmed)
        if index + 1 < queue.count { index += 1; startCurrent(); return } // gapless off / arm failed
        if repeatMode == .all, !queue.isEmpty { index = 0; startCurrent(); return } // wrap
        playing = false; elapsed = 0; ended = true
        // autoplay batch didn't land before the track ended → wait it out / fetch, then continue
        guard autoplay, let lastId = current?.id else { return }
        Task {
            while toppingUp { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard !playing, radioTitle == nil, queue.last?.id == lastId else { return } // user moved on
            if index + 1 >= queue.count {
                let add = await autoplayBatch()
                guard !playing, radioTitle == nil, queue.last?.id == lastId else { return }
                queue += add
            }
            if index + 1 < queue.count { index += 1; startCurrent() }
        }
    }

    private func failed() {
        playing = false
        loadFailed = true
        if radioTitle != nil || episodeId != nil { ended = true; return }
        // cap consecutive failures: a dead server must not cascade through the whole queue
        failStreak += 1
        if failStreak >= 3 { ended = true; return }
        if index + 1 < queue.count { index += 1; startCurrent() } else { ended = true }
    }

    private func remote(_ a: String) {
        switch a {
        case "play": if !playing { toggle() }
        case "pause": if playing { toggle() }
        case "toggle": toggle()
        case "next": next()
        case "prev": prev()
        default: break
        }
    }
}

// Artwork cache fed through Net.session (NEVER AsyncImage — self-signed certs): memory over disk.
// It was memory-only, so every launch refetched every cover, and past 300 covers the whole map was
// dropped and refetched while scrolling. The disk tier lives in Caches (tvOS has no persistent
// Documents; the system may purge it, which only costs a refetch).
final class ArtStore {
    static let shared = ArtStore()
    private let mem: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 300; return c }()
    private var inflight: [String: Task<UIImage?, Never>] = [:]   // rails repeat albums — one fetch per key
    private let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("art")
    private let cap = 256 * 1_000_000
    private var writes = 0

    func image(_ coverArt: String?, size: Int = 500) async -> UIImage? {
        guard let coverArt, let client = activeClient else { return nil }
        dropIfServerChanged(client.server)
        let key = "\(artCacheKey(coverArt))-\(size)" // content hash when present — see artCacheKey
        if let hit = mem.object(forKey: key as NSString) { return hit }
        if let running = inflight[key] { return await running.value }
        let file = dir.appendingPathComponent(fsSafe(key)) // server-supplied id: no path escapes
        let url = client.coverArtURL(coverArt, size: size)
        let task = Task { () -> UIImage? in
            let cached = await Task.detached(priority: .utility) { try? Data(contentsOf: file) }.value
            // decode off main once, before caching: a raw UIImage decodes lazily on first draw (main)
            if let cached, let ui = UIImage(data: cached) { return await ui.byPreparingForDisplay() ?? ui }
            guard let url, let (data, resp) = try? await Net.session.data(from: url) else { return nil }
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { return nil }
            guard let ui = UIImage(data: data) else { return nil } // an error envelope must not be stored as art
            writes += 1
            let (dir, cap, evict) = (dir, cap, writes % 20 == 0) // eviction scans the dir: every 20th write
            Task.detached(priority: .utility) { // disk I/O off the main thread
                try? ensureCacheDir(dir)
                try? data.write(to: file, options: .atomic)
                if evict { _ = fifoEvict(dir, cap: cap) }
            }
            return await ui.byPreparingForDisplay() ?? ui
        }
        inflight[key] = task
        let ui = await task.value
        inflight[key] = nil
        if let ui { mem.setObject(ui, forKey: key as NSString) }
        return ui
    }

    /// Cover ids collide across servers, so a different active server drops both tiers (INV-14).
    /// Keyed on url+username, not Server.id: the TV's stored record uses local ids ("tv").
    /// ponytail: a fetch in flight across the switch can land one stale file; generation counter if seen.
    private func dropIfServerChanged(_ srv: Server) {
        let owner = "\(srv.url)|\(srv.username)"
        guard UserDefaults.standard.string(forKey: "artCacheServer") != owner else { return }
        mem.removeAllObjects()
        // rename is instant and keeps new writes out of the old tree; the slow delete runs off main
        let trash = dir.deletingLastPathComponent().appendingPathComponent("art-old-\(UUID().uuidString)")
        if (try? FileManager.default.moveItem(at: dir, to: trash)) != nil {
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: trash) }
        }
        UserDefaults.standard.set(owner, forKey: "artCacheServer")
    }
}

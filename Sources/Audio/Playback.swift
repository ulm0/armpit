import SwiftUI // move(fromOffsets:)/remove(atOffsets:) — the queue-reorder helpers live in SwiftUI

// Port of src/services/audio.ts — queue orchestration over the in-process AudioEngine.

final class Playback {
    static let shared = Playback()
    let engine = AudioEngine()
    private var m: AppModel { AppModel.shared }

    private(set) var loadToken = 0
    private(set) var playedToken = 0 // token of the last load that reached engine.play; != loadToken while a load is in flight
    private var curRg = 1.0
    private var lastNP = 0.0
    private var bound = false
    private var sleepTimer: Timer?
    private var sleepAtEnd = false
    // podcast episode currently playing (nil for music/radio) — drives bookmarks + playback speed
    private var episodeId: String?
    private var lastBookmark = 0.0
    private var lastSave = 0.0
    var isEpisode: Bool { episodeId != nil }
    // engine reached a terminal stop (natural end / error / sign-out): resume() on the stopped
    // player is a silent no-op — the next "play" must reload instead
    private var ended = false
    private var failStreak = 0
    // seconds already skipped by a server-side transcode seek: the engine restarted at 0 on a
    // stream that begins there, so every reported position is offBase + engine position
    private var offBase = 0.0
    private var seekWork: DispatchWorkItem?

    // MARK: setup
    func setup() {
        engine.configure()
        engine.setEqEnabled(m.eqEnabled)
        engine.setEqGains(m.eqGains)
        applyVolume() // radio/podcast streams play before the first loadIndex would apply the saved volume
        bind()
        // nothing restored locally → adopt the queue another device saved on the server
        if m.queue.isEmpty, m.npOverride == nil { Task { await restoreServerQueue() } }
    }

    // MARK: entry-point trace (wrong-song-on-tap hunt)
    /// `.notice` is persisted in release builds: a device repro reads back via Console.app or
    /// `log show --predicate 'subsystem == "com.ulm0.armpit"'`. gen = loadToken (bumped by every
    /// load), played = token of the last load that reached the engine (gen != played: a load is in
    /// flight), q0+n identify WHICH queue is live. Song ids only — never URLs (they carry auth).
    private func trace(_ what: String, _ src: String = "auto", _ i: Int? = nil) {
        let idx = i ?? m.queueIndex, q = m.queue
        let id = q[safe: idx]?.id ?? "-", q0 = q.first?.id ?? "-", gen = loadToken, played = playedToken
        AudioEngine.alog.notice("pb \(what, privacy: .public) src=\(src, privacy: .public) id=\(id, privacy: .public) idx=\(idx) n=\(q.count) q0=\(q0, privacy: .public) gen=\(gen) played=\(played)")
    }

    // MARK: url + meta resolution (progressive — no download-then-play stall)
    // offline/cached → the local file; otherwise the stream URL played progressively while it caches
    // in the background for next time.
    private func urlFor(_ t: QTrack) -> URL? {
        if let p = Downloads.offlinePath(t.id) { return URL(fileURLWithPath: p) }
        if let p = AudioCache.cachedPath(t.id) { return URL(fileURLWithPath: p) }
        return AudioCache.streamURL(t.id)
    }
    private func metaFor(_ t: QTrack) -> TrackMeta {
        TrackMeta(title: t.title, artist: t.artist, duration: Double(t.sec),
                  artworkPath: Downloads.offlineArtPath(t.coverArt), artworkURL: coverArtURL(t.coverArt, 512))
    }

    // MARK: ReplayGain + volume
    // the engine gain stage carries ReplayGain attenuation times the app volume. On iOS loudness is
    // the system volume (hardware buttons) and m.vol stays 1; the Mac has no per-app hardware
    // volume, so its player bar drives m.vol through setVolume below.
    private func applyVolume() { engine.setVolume(curRg * m.vol) }
    func setVolume(_ v: Double) {
        m.vol = min(1, max(0, v))
        if m.jukebox { jb("setGain", gain: m.vol) } else { applyVolume() }
        m.touch()
    }
    private func setRg(_ t: QTrack?) {
        let db = m.toggles.replaygain ? t?.rgDb : nil
        curRg = db.map { min(1, pow(10, $0 / 20)) } ?? 1
        applyVolume()
    }

    // MARK: scrobble
    private func pingNowPlaying() {
        guard let cur = m.queue[safe: m.queueIndex], m.toggles.scrobble, m.server != nil else { return }
        Task { try? await getClient().scrobble(cur.id, submission: false) }
        lastNP = Date().timeIntervalSince1970
    }
    private func scrobbleFinished(_ t: QTrack?) {
        guard let t, m.toggles.scrobble, m.server != nil else { return }
        Task { try? await getClient().scrobble(t.id, submission: true) }
    }

    // MARK: playback timeline (OpenSubsonic playbackReport)
    // A channel of its own beside scrobble/nowPlaying: real transport transitions only. Rides the
    // scrobble toggle — a user who turned play reporting off must not get every pause shipped
    // either. Fire-and-forget; nothing here may block the transport.
    private var reportedId: String?   // media id the last non-terminal report was for
    private func report(_ state: String, id: String? = nil) {
        guard serverExtensions.contains("playbackReport"), m.toggles.scrobble, m.server != nil,
              // under a radio override the queue track is hidden, not playing — radio reports nothing
              let mid = id ?? episodeId ?? (m.npOverride == nil ? m.queue[safe: m.queueIndex]?.id : nil), !mid.isEmpty else { return }
        let pos = Int((engine.currentPosition() + (m.npOverride == nil ? offBase : 0)) * 1000)
        reportedId = state == "stopped" ? nil : mid
        let rate = isEpisode ? m.podcastRate : 1 // episodes play at the podcast speed, music never does
        Task { try? await getClient().reportPlayback(mid, positionMs: pos, state: state, rate: rate) }
    }
    /// Terminal report for whatever is still open — end of track, skip, stop. Clears the outstanding
    /// id, so overlapping paths (onEnded → stopEnded) can't report the same stop twice.
    private func reportStop() { if let id = reportedId { report("stopped", id: id) } }

    // MARK: core load
    /// `owner` = the loadToken the caller bumped for this load (beginLoad, cold-start toggle).
    private func loadIndex(_ i: Int, resumeFrac: Double? = nil, owner: Int? = nil) async {
        // nothing will reach the engine: settle the tokens the caller bumped, or every later
        // onEnded/onFailed is swallowed and toggle() waits forever on a load that never lands —
        // but only while that bump is still the latest: a newer load in flight owns them then
        let settle = { if owner == self.loadToken { self.playedToken = self.loadToken } }
        guard let t = m.queue[safe: i] else { settle(); return }
        if m.jukebox { settle(); jbSync(start: true); return } // the server plays it — the local engine stays stopped
        loadToken += 1; let token = loadToken
        offBase = 0; seekWork?.cancel()
        engine.setNext(nil, nil)
        guard var url = urlFor(t) else { playedToken = token; ended = true; m.showToast("Playback failed"); return }
        // no parallel cache download of the same track: it competes with the live stream for
        // bandwidth and doubles the server transcode load — the underrun/glitch recipe
        if !url.isFileURL { m.showToast("Buffering…") }
        // the self-signed trust override lives on Net.session only — AudioStreaming's own session
        // would reject the cert, so fetch through Net.session and play the local file instead
        if !url.isFileURL, m.selfSigned {
            guard let p = await AudioCache.fetchToCache(id: t.id, fmt: t.fmt) else {
                guard token == loadToken else { return } // superseded while downloading
                playedToken = token; ended = true; m.showToast("Playback failed"); return
            }
            guard token == loadToken else { return }
            url = URL(fileURLWithPath: p)
        }
        // server-managed transcoding: one decision per track, then stream the JWT-signed URL
        if !url.isFileURL, let tu = await transcodeURL(t) {
            guard token == loadToken else { return } // superseded while the decision was in flight
            url = tu
        }
        setRg(t)
        ended = false
        episodeId = nil; engine.setRate(1) // music always plays at 1× — the rate is a podcast thing
        engine.setSkipMode(false)          // back to track skip on the lock screen
        engine.play(url, metaFor(t))
        trace("load", "-", i) // the load that actually reached the engine
        // session restore: seek right at start — post-await guards die on loadToken's own bump,
        // and waiting for prefetchNext would make the jump audible
        if let f = resumeFrac, f > 0.01, t.sec > 0 { engine.seek(Double(t.sec) * f) }
        playedToken = token
        report("starting")
        pingNowPlaying()
        saveServerQueue()
        await prefetchNext(i)
    }

    private func prefetchNext(_ i: Int) async {
        if m.repeatMode == .one || sleepAtEnd { engine.setNext(nil, nil); return }
        // autoplay tops the queue up BEFORE the last track ends — waiting for onEnded made autoplay
        // race the gapless machinery and a slow similar-songs fetch left a gap (or nothing at all).
        // Runs even with gapless off: it's what keeps the queue from running dry.
        if m.queue[safe: i + 1] == nil { await topUpAutoplay(i) }
        // the persisted (and iCloud-synced) gapless toggle was never honored — arming nothing IS
        // "gapless off": onEnded then streams the next track normally
        guard m.toggles.gapless else { engine.setNext(nil, nil); return }
        guard let nt = m.queue[safe: i + 1] else { engine.setNext(nil, nil); return }
        ArtMem.prefetch(nt.coverArt) // have the next cover cached before it becomes now-playing
        // arm gapless with a LOCAL file only. Queueing a second live stream while the current one
        // plays doubles bandwidth + server transcodes; download once to cache instead, and if it
        // isn't ready by track end, onEnded streams it.
        var path = Downloads.offlinePath(nt.id) ?? AudioCache.cachedPath(nt.id)
        if path == nil { path = await AudioCache.fetchToCache(nt) }
        // re-check identity, not just index: a shuffle/queue edit during the download must not
        // arm a stale gapless target
        if m.queueIndex == i, m.queue[safe: i + 1]?.id == nt.id, let path {
            engine.setNext(URL(fileURLWithPath: path), metaFor(nt))
        }
    }

    // MARK: public transport
    func play(_ tracks: [QTrack], _ index: Int, src: String = "app") {
        guard !tracks.isEmpty, tracks.indices.contains(index) else { return }
        var list = tracks, start = index
        preShuffle = nil
        if m.shuffle, tracks.count > 1 {
            preShuffle = tracks // un-shuffle restores THIS order (album/playlist order, else it's lost)
            var rest = tracks.enumerated().filter { $0.offset != index }.map { $0.element }.shuffled()
            rest.insert(tracks[index], at: 0); list = rest; start = 0
        }
        // warm the cover into the image cache BEFORE the player view renders → no swatch-placeholder
        // flash when a song starts (any art you've browsed is already on disk)
        ArtMem.warm(list[start].coverArt); ArtMem.prefetch(list[start].coverArt)
        m.startPlayback(list, start)
        trace("play", src, start)
        beginLoad(start)
    }

    // user-initiated load: bump the token and disarm the gapless target synchronously so engine
    // events from the still-playing old track can't advance the queue while the target buffers
    private func beginLoad(_ i: Int) {
        loadToken += 1
        failStreak = 0
        reportStop() // the outgoing track is done as far as the server's timeline is concerned
        engine.setNext(nil, nil)
        let owner = loadToken
        Task { await loadIndex(i, owner: owner) }
    }
    func playShuffled(_ tracks: [QTrack]) {
        guard !tracks.isEmpty else { return }
        if !m.shuffle { m.toggleShuffle() }
        play(tracks, Int.random(in: 0..<tracks.count))
    }
    func cycleRepeat() { m.cycleRepeat(); Task { await prefetchNext(m.queueIndex) } }
    // pre-shuffle queue order, so turning shuffle OFF restores it instead of leaving the album
    // permanently scrambled (nil = nothing to restore: no snapshot, or the queue was rebuilt since)
    private var preShuffle: [QTrack]?
    func toggleShuffle() {
        m.toggleShuffle()
        guard m.npOverride == nil, !m.queue.isEmpty else { return }
        if m.shuffle {
            guard m.queue.count > m.queueIndex + 1 else { return }
            preShuffle = m.queue
            let head = Array(m.queue[0...m.queueIndex])
            let tail = Array(m.queue[(m.queueIndex + 1)...]).shuffled()
            m.queue = head + tail
        } else {
            guard let orig = preShuffle, let cur = m.queue[safe: m.queueIndex] else { return }
            preShuffle = nil
            // autoplay may have appended past the snapshot — keep those, in order, after it
            let known = Set(orig.map(\.id))
            let rebuilt = orig + m.queue.filter { !known.contains($0.id) }
            guard let i = rebuilt.firstIndex(where: { $0.id == cur.id }) else { return }
            m.queue = rebuilt; m.queueIndex = i // not setQueueIndex: the track keeps playing, prog must stand
        }
        queueEdited()
    }

    /// Where every queue EDIT lands: the armed gapless target describes an order that no longer
    /// exists, and a running server jukebox holds its own copy of the queue.
    private func queueEdited() {
        engine.setNext(nil, nil)
        if m.jukebox { jbSync(start: false) }
        Task { await prefetchNext(m.queueIndex) }
    }
    /// Queue reorder/removal from Up Next — ABSOLUTE m.queue indices (the playing track is off limits).
    func moveInQueue(from: IndexSet, to: Int) {
        guard from.allSatisfy({ $0 > m.queueIndex }), to > m.queueIndex, to <= m.queue.count else { return }
        m.queue.move(fromOffsets: from, toOffset: to)
        preShuffle = nil // the snapshot describes an order the user just overrode by hand
        queueEdited()
    }
    func removeFromQueue(at offsets: IndexSet) {
        let valid = IndexSet(offsets.filter { $0 > m.queueIndex && $0 < m.queue.count })
        guard !valid.isEmpty else { return }
        m.queue.remove(atOffsets: valid)
        preShuffle = nil
        queueEdited()
    }

    /// Every pause path — UI, lock screen, interruption, Siri — must land here: pausing an episode
    /// saves the spot right away (the 30s cadence alone would lose up to half a minute on quit).
    func pause() {
        if m.jukebox { jb("stop"); m.setPlaying(false); return } // the jukebox has no pause — stop keeps the index
        engine.pause()
        report("paused")
        Persistence.save(m) // pause-then-kill must resume at the pause, not at the last 10s save
        if let eid = episodeId {
            let ms = Int(engine.currentPosition() * 1000)
            if ms > 0 { Task { try? await getClient().createBookmark(eid, positionMs: ms) } }
        }
        saveServerQueue()
    }

    func toggle(src: String = "app") {
        trace(m.playing ? "toggle.pause" : "toggle.play", src)
        if m.playing { pause(); return }
        if m.jukebox { jb("start"); m.setPlaying(true); return }
        // a load is in flight (tap, double tap, remote play racing it): it starts playback itself —
        // a second reload here was the double `play` ~100ms apart
        guard loadToken == playedToken else { return }
        // cold start on a RESTORED session (nothing ever loaded this launch): load the persisted
        // track and pick up at the saved position — resume() would silently no-op
        if playedToken == 0, m.npOverride == nil, !m.queue.isEmpty {
            let frac = m.prog
            loadToken += 1 // synchronously, like beginLoad: a double tap must see the load in flight
            let owner = loadToken
            Task { await loadIndex(m.queueIndex, resumeFrac: frac, owner: owner) }
            return
        }
        // after a terminal stop the underlying player is .stopped, and resume() would be a silent
        // no-op that still flips the UI to "playing" — reload the current track instead
        if ended {
            if m.npOverride != nil { m.setPlaying(false); return } // dead stream — nothing to reload
            if !m.queue.isEmpty { beginLoad(m.queueIndex) }
            return
        }
        engine.resume()
        report("playing")
    }

    /// Full stop for sign-out: the music must not keep playing behind the onboarding screen.
    func stopPlayback() {
        // sign-out/server switch: the SERVER's speakers must fall silent too
        if m.jukebox { jb("stop"); m.jukebox = false; jbSyncTask?.cancel(); jbTimer?.invalidate(); jbTimer = nil }
        reportStop()
        loadToken += 1; playedToken = loadToken
        sleepTimer?.invalidate(); sleepTimer = nil; sleepAtEnd = false
        m.sleepMin = 0 // direct, not setSleep: no toast on sign-out — but the UI must not show a timer that no longer exists
        engine.stop()
        ended = true
        preShuffle = nil
        tc = nil; tcRetryId = nil // the transcode JWT belongs to the old server/session
        m.npOverride = nil; m.queue = []; m.queueIndex = 0; m.setPlaying(false)
    }

    /// ±seconds inside the current item (podcast skip, lock-screen skip commands).
    func skip(_ secs: Double) { engine.seek(max(0, engine.currentPosition() + secs)) }

    func next(src: String = "app") {
        trace("next", src)
        // an override has no queue of its own: for an episode "next" is the +30s skip, radio can't
        // skip at all. Falling through would beginLoad a track that isn't playing and desync the
        // load tokens permanently (onEnded/onFailed silently swallowed from then on).
        if m.npOverride != nil { if isEpisode { skip(30) }; return }
        // last.fm rule of thumb: a skip only counts as played past half (or 4 minutes) — an
        // unconditional submit inflates play counts with every tap
        if m.jukebox { jbSkip(m.queueIndex + 1); return } // the server scrobbles its own playback
        let cur = m.queue[safe: m.queueIndex]
        let played = m.prog * Double(cur?.sec ?? 0)
        if played >= Double(cur?.sec ?? 0) / 2 || played >= 240 { scrobbleFinished(cur) }
        let ni = m.queueIndex + 1 < m.queue.count ? m.queueIndex + 1 : (m.repeatMode == .all ? 0 : -1)
        // skipping past the last track with autoplay on must keep the music going — this was the
        // "sometimes autoplay does nothing" path (only the natural-end callback triggered it)
        if ni < 0 { if m.autoplay, m.npOverride == nil { autoplayThenContinue() }; return }
        m.setQueueIndex(ni); beginLoad(ni)
    }
    func prev(src: String = "app") {
        trace("prev", src)
        // same override guard as next(): −15s for an episode, restart for radio
        if m.npOverride != nil {
            if isEpisode { skip(-15) } else { engine.seek(0); m.setProg(0) }
            return
        }
        if m.jukebox { jbSkip(m.queueIndex - 1); return }
        let sec = m.queue[safe: m.queueIndex]?.sec ?? 0
        if m.prog * Double(sec) > 3 { engine.seek(0); m.setProg(0); return }
        let pi = m.queueIndex - 1 >= 0 ? m.queueIndex - 1 : (m.repeatMode == .all ? m.queue.count - 1 : 0)
        m.setQueueIndex(pi); beginLoad(pi)
    }
    /// `id` = the song the caller showed at `i`. A snapshot list (CarPlay Up Next) outlives queue
    /// edits/autoplay appends, so the index alone can name another song or none at all.
    func jumpTo(_ i: Int, id: String? = nil, src: String = "app") {
        trace("jumpTo", src, i)
        guard let i = Playback.resolveJump(i, id: id, in: m.queue) else { return }
        if m.jukebox { jbSkip(i); return }
        m.setQueueIndex(i); beginLoad(i)
    }
    /// `i` if it still holds `id`; else the copy of `id` nearest to `i` (a song can sit in the queue
    /// twice); nil when it is gone. No id: bounds check only.
    static func resolveJump(_ i: Int, id: String?, in q: [QTrack]) -> Int? {
        guard let id else { return q.indices.contains(i) ? i : nil }
        if q[safe: i]?.id == id { return i }
        return q.indices.filter { q[$0].id == id }.min { abs($0 - i) < abs($1 - i) }
    }
    func clearUpNext() {
        guard m.queueIndex + 1 < m.queue.count else { return }
        m.queue.removeSubrange((m.queueIndex + 1)...)
        preShuffle = nil // the snapshot describes a queue that no longer exists
        engine.setNext(nil, nil) // the armed gapless target no longer exists
        // no prefetchNext (queueEdited) here: with autoplay on it would refill the queue the user just cleared
        if m.jukebox { jbSync(start: false) }
    }
    func playNext(_ t: QTrack) {
        guard m.started, m.npOverride == nil, !m.queue.isEmpty else { play([t], 0); return }
        m.queue.insert(t, at: min(m.queueIndex + 1, m.queue.count))
        preShuffle = nil
        // disarm NOW: if the current track ends while the new target is still downloading, the
        // stale armed track (the old next) would play instead of the inserted one
        queueEdited()
    }
    func addToQueue(_ t: QTrack) {
        guard m.started, m.npOverride == nil, !m.queue.isEmpty else { play([t], 0); return }
        m.queue.append(t)
        if m.jukebox { jbSync(start: false) }
        else if m.queueIndex + 2 == m.queue.count { Task { await prefetchNext(m.queueIndex) } } // it became the next track
    }
    func seekFrac(_ f: Double) {
        // an override (podcast/radio) is not the hidden queue track: seek by the engine's own duration
        let sec = m.npOverride == nil ? m.queue[safe: m.queueIndex]?.sec ?? 0 : 0
        if m.jukebox { if sec > 0 { jb("skip", index: m.queueIndex, offset: Int(Double(sec) * f)); m.setProg(f) }; return }
        if sec > 0, let t = m.queue[safe: m.queueIndex], transcodedStream(t) { serverSeek(t, Double(sec) * f); m.setProg(f) }
        else if sec > 0 { engine.seek(Double(sec) * f); m.setProg(f) }
        // override streams (podcasts) carry no queue duration — seek by the engine's own duration;
        // live radio reports 0 and stays unseekable
        else if engine.seekFraction(f) { m.setProg(f) }
    }

    // MARK: server-side seek inside a transcoded stream (transcoding / transcodeOffset extensions)
    /// A live transcode has no byte↔time mapping, so the engine's own seek lands anywhere (or
    /// re-downloads from zero). Only true for a REMOTE, non-original stream on a server that
    /// advertises either seek mechanism — cached/downloaded/original files seek directly as before.
    private func transcodedStream(_ t: QTrack) -> Bool {
        guard m.npOverride == nil, Downloads.offlinePath(t.id) == nil, AudioCache.cachedPath(t.id) == nil,
              serverExtensions.contains("transcoding") || serverExtensions.contains("transcodeOffset") else { return false }
        return (NetPath.isExpensive ? m.stream.cellular : m.stream.wifi).fmt != .original
    }

    /// Server-managed transcoding: one getTranscodeDecision per track, then every stream (and every
    /// seek, via its native `offset`) rides the returned JWT. nil = not applicable, server chose
    /// direct play, or the decision failed → the caller keeps the plain /rest/stream URL.
    private var tc: (id: String, jwt: String)?
    private var tcRetryId: String?  // track we already re-decided once after a stream failure
    private func transcodeURL(_ t: QTrack, offset: Double = 0) async -> URL? {
        guard serverExtensions.contains("transcoding"), transcodedStream(t) else { return nil }
        if tc?.id != t.id {
            let p = NetPath.isExpensive ? m.stream.cellular : m.stream.wifi
            let kbps = p.rate == "nolimit" ? 0 : Int(p.rate) ?? 0
            // the decision profile speaks BPS, the quality setting is in kbps
            guard let d = try? await getClient().getTranscodeDecision(t.id, maxBps: kbps * 1000),
                  d.canDirectPlay != true, let jwt = d.transcodeParams else { return nil }
            tc = (t.id, jwt)
        }
        guard let jwt = tc?.jwt else { return nil }
        return try? getClient().transcodeStreamURL(t.id, params: jwt, offset: Int(offset))
    }

    /// Re-request the stream from `target` seconds and remember the skipped seconds: the native
    /// `offset` of the transcoding extension when the server negotiated one, else the timeOffset
    /// hack. Debounced — a scrub gesture must not stack one server transcode per intermediate spot.
    /// ponytail: the lock screen still counts from the re-request (engine-relative elapsed); only
    /// the in-app scrubber is offset-corrected. Feed offBase into updateElapsed if that bites.
    private func serverSeek(_ t: QTrack, _ target: Double) {
        seekWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task {
                let built = await self.transcodeURL(t, offset: target) ?? self.offsetStreamURL(t, target)
                // the queue moved on while the decision was in flight — that seek is meaningless now
                guard self.m.queue[safe: self.m.queueIndex]?.id == t.id else { return }
                // no server-side seek to be had (decision failed, no transcodeOffset): an approximate
                // engine seek beats a scrubber that does nothing at all
                guard let url = built else { self.engine.seek(target - self.offBase); return }
                let wasPlaying = self.m.playing
                self.offBase = target
                self.ended = false
                self.engine.play(url, self.metaFor(t))
                if !wasPlaying { self.engine.pause() } // seeking while paused must not start playback
                await self.prefetchNext(self.m.queueIndex) // play() dropped the armed gapless target
            }
        }
        seekWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }
    /// Classic fallback: the transcodeOffset extension's `timeOffset` bolted onto the stream URL.
    private func offsetStreamURL(_ t: QTrack, _ target: Double) -> URL? {
        guard serverExtensions.contains("transcodeOffset"), let base = AudioCache.streamURL(t.id),
              var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        // append to the ENCODED query — re-serializing queryItems would undo the client's own escaping
        let q = c.percentEncodedQuery ?? ""
        c.percentEncodedQuery = q + "&timeOffset=\(Int(target))"
        return c.url
    }

    // MARK: server jukebox (jukeboxControl — audio comes out of the SERVER's sound card)
    // ponytail: the whole queue is re-sent on every edit, position comes from a 1s status poll, and
    // there is no per-track ReplayGain (jukeboxControl only has one global gain). Fine for a remote;
    // if it ever needs to be smooth, diff the playlist with add/remove instead of set.
    private var jbTimer: Timer?
    private var jbSyncTask: Task<Void, Never>?
    private func jb(_ action: String, index: Int? = nil, offset: Int? = nil, gain: Double? = nil) {
        Task { try? await getClient().jukeboxControl(action, index: index, offset: offset, gain: gain) }
    }
    /// Enter/leave jukebox mode. Entering hands the current queue to the server; leaving stops it
    /// and returns to this device, paused.
    func setJukebox(_ on: Bool) {
        m.jukebox = on
        jbTimer?.invalidate(); jbTimer = nil
        if on {
            engine.stop(); ended = true // local engine is done — toggle() reloads it when jukebox goes off
            jbSync(start: m.playing)
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.jbPoll() } }
            RunLoop.main.add(t, forMode: .common); jbTimer = t
        } else {
            jbSyncTask?.cancel()
            jb("stop"); m.setPlaying(false); m.setProg(0)
        }
        m.showToast(on ? "Playing on server jukebox" : "Playing on this device")
    }
    /// Hand the queue over: set (clear+add) the first chunk, add the rest, skip to the playing
    /// track, optionally start. ponytail: 200-track cap in 50-id chunks — jukeboxControl is a GET
    /// and a full 500-track queue would blow the URL length.
    private func jbSync(start: Bool) {
        jbSyncTask?.cancel()
        let ids = Array(m.queue.prefix(200).map(\.id)), idx = m.queueIndex
        jbSyncTask = Task {
            guard let c = try? getClient(), !ids.isEmpty else { return }
            for from in stride(from: 0, to: ids.count, by: 50) {
                let part = Array(ids[from..<min(from + 50, ids.count)])
                guard !Task.isCancelled,
                      (try? await c.jukeboxControl(from == 0 ? "set" : "add", ids: part)) != nil else { return }
            }
            guard !Task.isCancelled else { return }
            _ = try? await c.jukeboxControl("skip", index: idx)
            if start { _ = try? await c.jukeboxControl("start") }
        }
    }
    private func jbSkip(_ i: Int) {
        guard m.queue.indices.contains(i) else { return }
        m.setQueueIndex(i); jb("skip", index: i)
    }
    /// The server owns the transport state now — mirror it back into the UI once a second.
    private func jbPoll() {
        Task {
            guard let s = try? await getClient().jukeboxControl("status"), m.jukebox else { return }
            m.setPlaying(s.playing ?? false)
            if let i = s.currentIndex, i != m.queueIndex, m.queue.indices.contains(i) { m.setQueueIndex(i) }
            let sec = m.queue[safe: m.queueIndex]?.sec ?? 0
            if let p = s.position, sec > 0 { m.setProg(min(1, Double(p) / Double(sec))) }
        }
    }

    func playRadio(_ r: URadio) {
        // resolve the URL FIRST: flipping the UI to a "playing" override for a station with no
        // stream would strand a phantom session (old audio keeps going, controls do nothing)
        guard let s = r.streamUrl, let url = URL(string: s) else { m.showToast("Station has no stream URL"); return }
        reportStop() // whatever was playing is over — the override takes the transport
        loadToken += 1; playedToken = loadToken // a still-buffering track load must not hijack the stream
        m.playRadioOverride(NPOverride(title: r.name, artist: r.sub.isEmpty ? "live radio" : r.sub))
        ended = false
        episodeId = nil; engine.setRate(1); engine.setSkipMode(false)
        engine.play(url, TrackMeta(title: r.name, artist: r.sub, duration: 0))
    }
    /// `art` is the podcast's cover-art id ("" when the channel has none).
    func playEpisode(title: String, podTitle: String, art: String, streamId: String?) {
        guard let streamId, let url = try? getClient().streamURL(streamId) else { m.showToast("Episode unavailable"); return }
        reportStop()
        loadToken += 1; playedToken = loadToken
        let token = loadToken
        m.playEpisodeOverride(NPOverride(title: title, artist: podTitle, coverArt: art.isEmpty ? nil : art))
        // artwork everywhere an episode plays: player, mini player, lock screen, watch
        let meta = TrackMeta(title: title, artist: podTitle, duration: 0, artworkURL: coverArtURL(art.isEmpty ? nil : art, 512))
        episodeId = streamId; lastBookmark = 0
        if m.selfSigned { // same Net.session fallback as loadIndex
            m.showToast("Buffering…")
            Task {
                let p = await AudioCache.fetchToCache(id: streamId, fmt: nil)
                guard token == self.loadToken else { return }
                if let p { self.ended = false; self.engine.play(URL(fileURLWithPath: p), meta); self.startEpisode(streamId, token) }
                else { self.stopEnded(); self.m.showToast("Playback failed") }
            }
            return
        }
        ended = false
        engine.play(url, meta)
        startEpisode(streamId, token)
    }
    /// speed + server bookmark resume, right after an episode starts
    private func startEpisode(_ id: String, _ token: Int) {
        engine.setRate(m.podcastRate)
        report("starting", id: id)
        engine.setSkipMode(true) // lock screen: ±15/30s instead of dead track-skip buttons
        Task {
            guard let bm = (try? await getClient().getBookmarks())?.first(where: { $0.id == id }),
                  bm.positionMs > 5000, token == self.loadToken else { return }
            engine.seek(Double(bm.positionMs) / 1000)
            m.showToast(String(localized: "Resumed from \(fmt(bm.positionMs / 1000))"))
        }
    }
    func cyclePodcastRate() {
        let steps: [Double] = [1, 1.25, 1.5, 2]
        let i = steps.firstIndex(where: { abs($0 - m.podcastRate) < 0.01 }) ?? 0
        m.setPodcastRate(steps[(i + 1) % steps.count])
        if isEpisode { engine.setRate(m.podcastRate) }
    }

    // MARK: cross-device queue (Subsonic savePlayQueue/getPlayQueue)
    private var qSaveWork: DispatchWorkItem?
    /// Debounced push of the current music queue so another device can pick it up. Music only, and
    /// never an empty queue — savePlayQueue with no ids WIPES the queue every other client sees.
    private func saveServerQueue() {
        guard m.server != nil, m.npOverride == nil, !m.queue.isEmpty else { return }
        let ids = m.queue.prefix(500).map(\.id)
        let cur = m.queue[safe: m.queueIndex]?.id
        let ms = Int((engine.currentPosition() + offBase) * 1000)
        qSaveWork?.cancel()
        let w = DispatchWorkItem { Task { try? await getClient().savePlayQueue(ids, current: cur, positionMs: ms) } }
        qSaveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }
    /// Cold start with nothing persisted locally: adopt the server's queue, paused, like a restored
    /// session (toggle() then resumes it from m.prog). Silent no-op on servers without the endpoint.
    private func restoreServerQueue() async {
        guard m.server != nil, let q = try? await getClient().getPlayQueue(), !q.songs.isEmpty,
              m.queue.isEmpty, m.npOverride == nil else { return } // user started something during the fetch
        let tracks = q.songs.map(songToQ)
        let i = q.current.flatMap { id in tracks.firstIndex { $0.id == id } } ?? 0
        m.queue = tracks; m.queueIndex = i; m.started = true
        trace("restoreServerQueue", "server")
        m.rating = tracks[i].rating
        m.prog = tracks[i].sec > 0 ? min(1, Double(q.positionMs) / 1000 / Double(tracks[i].sec)) : 0
    }

    // MARK: sleep
    func setSleepTimer(_ min: Int) {
        sleepTimer?.invalidate(); sleepTimer = nil
        sleepAtEnd = min < 0
        if sleepAtEnd { engine.setNext(nil, nil) } // a gapless advance would slide past the end of the track
        m.setSleep(min)
        if min > 0 { sleepTimer = Timer.scheduledTimer(withTimeInterval: Double(min) * 60, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.sleepNow() } } }
    }
    private func sleepNow() {
        sleepTimer?.invalidate(); sleepTimer = nil; sleepAtEnd = false
        engine.pause(); report("paused"); m.setPlaying(false); m.setSleep(0)
    }

    // MARK: autoplay
    private func songToQ(_ s: SongDTO) -> QTrack {
        let sec = s.duration ?? 0
        return QTrack(id: s.id, title: s.title, artist: s.artist ?? "", sec: sec, dur: fmt(sec), color: "#161514",
                      coverArt: s.coverArt, star: s.starred != nil, albumId: s.albumId, artistId: s.artistId,
                      fmt: s.suffix, bitRate: s.bitRate, sampleRate: s.samplingRate, rgDb: s.replayGain?.trackGain,
                      rating: s.userRating ?? 0)
    }
    private func autoplayMore() async -> [QTrack] {
        guard let last = m.queue.last else { return [] }
        let seen = Set(m.queue.map { $0.id })
        // similar first; getSimilarSongs2 is sparse without Last.fm on the server (a handful of
        // songs, or none) — pad with random so autoplay queues a real batch, not 3-4 tracks
        var out = ((try? await getClient().getSimilarSongs2(last.id, count: 30)) ?? []).map(songToQ).filter { !seen.contains($0.id) }
        if out.count < 15 {
            let have = Set(out.map { $0.id })
            let pad = ((try? await getClient().getRandomSongs(30)) ?? []).map(songToQ)
                .filter { !seen.contains($0.id) && !have.contains($0.id) }
            out += pad.prefix(30 - out.count)
        }
        return out
    }
    private var toppingUp = false
    /// Extend the queue with similar songs while the LAST track is still playing (Spotify-style).
    /// Appends only — never touches the playing index; onEnded/gapless then advance normally.
    private func topUpAutoplay(_ i: Int) async {
        guard m.autoplay, m.repeatMode == .off, m.npOverride == nil, !m.queue.isEmpty,
              i == m.queue.count - 1, !toppingUp else { return }
        toppingUp = true; defer { toppingUp = false }
        let token = loadToken
        let add = await autoplayMore()
        // a user-initiated load or queue edit during the fetch invalidates the append point
        guard token == loadToken, m.npOverride == nil, i == m.queue.count - 1 else { return }
        if !add.isEmpty { m.queue += add; trace("autoplay.topUp +\(add.count)", "auto", i) }
    }

    private func autoplayThenContinue() {
        Task {
            let token = loadToken
            // a proactive top-up may be mid-flight — let it land instead of double-fetching
            // (two concurrent appends raced and the index math skipped a whole batch)
            while toppingUp { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard token == loadToken, m.npOverride == nil else { return }
            let ni = m.queueIndex + 1
            if ni < m.queue.count { m.setQueueIndex(ni); await loadIndex(ni); return } // top-up landed
            let add = await autoplayMore()
            // user started something else during the fetch — don't touch their queue
            guard token == loadToken, m.npOverride == nil else { return }
            if !add.isEmpty {
                m.queue += add
                trace("autoplay.append +\(add.count)")
                // index derived from add.count AFTER the append — immune to interleaved appends
                let idx = m.queue.count - add.count
                m.setQueueIndex(idx); await loadIndex(idx)
            } else { stopEnded(); m.showToast("Autoplay: nothing more to play") } // silent stop reads as a bug
        }
    }

    // MARK: engine events
    private func stopEnded() { reportStop(); ended = true; m.setPlaying(false) }
    private func advance() {
        trace("advance")
        let ni = m.queueIndex + 1
        if ni < m.queue.count { m.setQueueIndex(ni); Task { await loadIndex(ni) } }
        else if m.repeatMode == .all, !m.queue.isEmpty { m.setQueueIndex(0); Task { await loadIndex(0) } }
        else if m.autoplay { autoplayThenContinue() }
        else { stopEnded() }
    }
    /// A radio/podcast stream is over: drop the override so the mini player falls back to the
    /// (preserved) music queue instead of stranding a play button that does nothing forever.
    private func endOverride() {
        if let eid = episodeId { episodeId = nil; Task { try? await getClient().deleteBookmark(eid) } } // finished — clear the resume point
        engine.setSkipMode(false)
        // 'end of track' armed during an override would otherwise survive into the NEXT music
        // session and stop it after its first track, with gapless silently disarmed
        if sleepAtEnd { sleepAtEnd = false; m.sleepMin = 0 }
        m.npOverride = nil; m.setProg(0)
    }
    private func onEnded() {
        trace("ended") // gen != played here = swallowed (a user load is buffering)
        // a user-initiated load is buffering: the old track's end must not advance the queue again
        guard loadToken == playedToken else { return }
        failStreak = 0
        if m.npOverride != nil { // a radio/podcast stream ended — no queue to advance
            endOverride(); stopEnded(); return
        }
        scrobbleFinished(m.queue[safe: m.queueIndex])
        reportStop()
        if sleepAtEnd { sleepNow(); ended = true; return }
        if m.repeatMode == .one { Task { await loadIndex(m.queueIndex) }; return }
        advance()
    }
    private func onFailed() {
        trace("failed")
        guard loadToken == playedToken else { return }
        if m.npOverride != nil { endOverride(); stopEnded(); m.showToast("Playback failed"); return }
        // getTranscodeStream answers 410 Gone on a stale/invalid token and the engine surfaces no
        // HTTP status — re-run the decision once per track before calling the stream dead (the
        // extension's documented recovery). Once per id, so a broken server can't loop us.
        if let cur = m.queue[safe: m.queueIndex], tc?.id == cur.id, tcRetryId != cur.id {
            tcRetryId = cur.id; tc = nil; beginLoad(m.queueIndex); return
        }
        // cap consecutive failures: with a dead server (or wholesale TLS/codec trouble) an
        // unconditional advance would cascade through the whole queue — and with autoplay on,
        // keep fetching and failing forever
        failStreak += 1
        if failStreak >= 3 { stopEnded(); m.showToast("Playback failed"); return }
        advance()
    }
    private func onCrossfadeAdvance() {
        trace("gapless")
        guard loadToken == playedToken else { return }
        failStreak = 0
        scrobbleFinished(m.queue[safe: m.queueIndex])
        reportStop()
        let ni = m.queueIndex + 1
        if ni >= m.queue.count { return }
        offBase = 0 // gapless took over a fresh stream without going through loadIndex
        m.setQueueIndex(ni); setRg(m.queue[safe: ni]); report("starting"); pingNowPlaying()
        Task { await prefetchNext(ni) }
    }
    private func onRemote(_ a: String) {
        switch a {
        case "play": trace("remote.play", "remote"); if ended { toggle(src: "remote") } else { engine.resume(); report("playing") }
        case "pause": trace("remote.pause", "remote"); pause() // NOT engine.pause(): the episode bookmark has to be saved here too
        case "toggle": toggle(src: "remote")
        case "next": next(src: "remote")
        case "prev": prev(src: "remote")
        case "skipFwd": skip(30)
        case "skipBack": skip(-15)
        default: break
        }
    }

    private func bind() {
        if bound { return }; bound = true
        engine.onProgress = { [weak self] pos, dur in
            guard let self else { return }
            // after a server-side transcode seek the stream starts at offBase and only carries what
            // is left of the track — measure the absolute position against the track's own duration
            let base = self.m.npOverride == nil ? self.offBase : 0
            let total = base > 0 ? Double(self.m.queue[safe: self.m.queueIndex]?.sec ?? 0) : dur
            self.m.setProg(total > 0 ? min(1, (pos + base) / total) : 0)
            // the resume point: a swipe-away from the app switcher (or a kill while playing in the
            // background) gives the app no background transition to save on — the queue and
            // position persisted at track start (prog 0) came back as "start over"
            if Date().timeIntervalSince1970 - self.lastSave > 10 { self.lastSave = Date().timeIntervalSince1970; Persistence.save(self.m) }
            if Date().timeIntervalSince1970 - self.lastNP > 30 { self.pingNowPlaying() }
            // episode resume point, every 30s (cross-device via the server's bookmarks)
            if let eid = self.episodeId, pos > 5, Date().timeIntervalSince1970 - self.lastBookmark > 30 {
                self.lastBookmark = Date().timeIntervalSince1970
                Task { try? await getClient().createBookmark(eid, positionMs: Int(pos * 1000)) }
            }
        }
        engine.onState = { [weak self] playing in self?.m.setPlaying(playing) }
        engine.onBuffering = { [weak self] b in self?.m.buffering = b }
        engine.onEnded = { [weak self] in self?.onEnded() }
        engine.onError = { [weak self] in self?.onFailed() }
        engine.onAdvance = { [weak self] in self?.onCrossfadeAdvance() }
        engine.onRemote = { [weak self] a in self?.onRemote(a) }
        engine.onRoute = { [weak self] out in self?.m.output = out }
        m.output = AudioEngine.describeRoute() // seed — a BT device may already be connected at launch
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

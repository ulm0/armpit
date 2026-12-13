import Foundation
import AVFoundation
import MediaPlayer
import Observation
import UIKit
import WatchKit

enum WatchRepeat: Int { case off = 0, all = 1, one = 2 } // phone's RepeatMode (AppModel is iOS-only)

/// AVPlayerItems queued by the current start: only their ends may advance the queue (the late
/// didPlayToEnd of a song a tap replaced must not skip the newly tapped one)
struct OwnedItems {
    private var ids = Set<ObjectIdentifier>()
    mutating func add(_ o: AnyObject) { ids.insert(ObjectIdentifier(o)) }
    /// true once per owned item (its end counts), false for anything else
    mutating func claim(_ o: AnyObject) -> Bool { ids.remove(ObjectIdentifier(o)) != nil }
    mutating func reset() { ids.removeAll() }
}

// Standalone on-watch playback: AVQueuePlayer over local downloads or transcoded server streams
// (mp3 @ 128k — never the original FLAC). Long-form audio on watchOS is Bluetooth-headphones-only;
// the session activation shows the system route picker on first play.
@Observable
final class WatchPlayer {
    static let shared = WatchPlayer()

    private(set) var queue: [WatchTrack] = []
    private(set) var index = 0
    var playing = false
    var elapsed = 0.0
    var needsRoute = false   // session activation failed/cancelled → "Connect Bluetooth headphones"
    var streamError = false  // the item never played (404 / expired token / untrusted self-signed cert)
    // bumped on every explicit play(_:at:) — the app root observes it to surface the player page
    private(set) var playedToken = 0
    // why playback stopped without the user asking (localization key, "" = none) — shown in the
    // empty player instead of a silent "Pick something in Library"
    var stopNote = ""

    var shuffle = false
    var repeatMode = WatchRepeat(rawValue: UserDefaults.standard.integer(forKey: "repeatMode")) ?? .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode") }
    }
    // keep going with similar songs when the queue runs out (default on, like the other platforms)
    var autoplay = UserDefaults.standard.object(forKey: "autoplay") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoplay, forKey: "autoplay") }
    }
    private var unshuffled: [WatchTrack]?  // pre-shuffle order, restored when shuffle turns off

    var current: WatchTrack? { queue.indices.contains(index) ? queue[index] : nil }

    private let player = AVQueuePlayer()

    private init() {
        // periodic progress; callback is off-actor by contract → queue .main + assumeIsolated
        _ = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                // the observer also fires when playback starts/stops, which is the single place all
                // the ways the UI can end up lying converge: a stream that never loaded (404,
                // expired token, self-signed cert AVPlayer won't trust), and anything that paused
                // the player underneath us (headphones route loss, Siri, Control Center). A route
                // change is NOT an interruption, so watching interruptionNotification missed it.
                if self.player.currentItem?.status == .failed {
                    self.streamError = true; self.playing = false; self.updateNowPlaying(); return
                }
                if self.player.timeControlStatus == .paused {
                    self.playing = false; self.updateNowPlaying(); return
                }
                self.elapsed = t.seconds
            }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            let ended = n.object as? AVPlayerItem // Sendable item only (see below)
            MainActor.assumeIsolated {
                // only items inserted since the last start may advance: the stale end of the song a
                // tap replaced would otherwise skip the newly tapped one. (Not `=== currentItem`:
                // AVQueuePlayer has already moved on to the next item when this is handled.)
                guard let self, let ended, self.owned.claim(ended) else { return }
                self.itemEnded()
            }
        }
        // mid-stream death: the item stalls instead of going .failed, so the tick above can't see it
        NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            // hoisted out of assumeIsolated: sending the non-Sendable Notification across the
            // actor boundary is a Swift 6 error; the (Sendable) item alone crosses fine
            let failed = n.object as? AVPlayerItem
            MainActor.assumeIsolated {
                // object: nil also catches the gapless PRELOAD failing — only the playing item counts
                guard let self, failed === self.player.currentItem else { return }
                self.streamError = true; self.playing = false; self.updateNowPlaying()
            }
        }
        setupRemoteCommands()
    }

    // MARK: transport

    // start requests carry a generation: a rapid second tap supersedes an in-flight start (the
    // session activation await is a suspension point) instead of double-starting the player
    private var startGen = 0
    private var owned = OwnedItems() // items queued by the current start (startCurrent/topUp)
    private func requestStart() {
        // drop the old item NOW, not after the activation await: if it ended during that wait,
        // itemEnded would advance the NEW queue's index past the track just picked
        player.pause(); player.removeAllItems(); owned.reset()
        startGen += 1; Task { [gen = startGen] in await startCurrent(gen) }
    }

    func play(_ tracks: [WatchTrack], at i: Int) {
        guard tracks.indices.contains(i) else { return }
        if shuffle, tracks.count > 1 { // phone semantics: picked track first, rest shuffled
            unshuffled = tracks
            var rest = tracks.enumerated().filter { $0.offset != i }.map(\.element).shuffled()
            rest.insert(tracks[i], at: 0)
            queue = rest; index = 0
        } else {
            unshuffled = nil
            queue = tracks; index = i
        }
        playedToken += 1
        stopNote = ""
        requestStart()
    }

    func toggle() {
        guard current != nil else { return }
        if playing {
            player.pause(); playing = false; updateNowPlaying()
        } else if player.items().isEmpty || streamError || player.currentItem?.status == .failed {
            // queue ran out (end of list), or the item failed (expired token, network blip): a
            // failed AVPlayerItem never recovers, so play() alone would do nothing — rebuild it
            requestStart()
        } else {
            player.play(); playing = true; updateNowPlaying()
        }
    }

    func next() {
        if index + 1 < queue.count { index += 1; requestStart() }
        else if repeatMode == .all, !queue.isEmpty { index = 0; requestStart() }
        // skipping past the last track with autoplay on keeps the music going (phone semantics)
        else if autoplay, repeatMode == .off { autoplayThenContinue() }
    }

    func prev() {
        if elapsed > 3 || (index == 0 && repeatMode != .all) {
            player.seek(to: .zero); elapsed = 0; updateNowPlaying()
        } else {
            index = index > 0 ? index - 1 : queue.count - 1 // repeat all wraps to the end
            requestStart()
        }
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        requestStart()
    }

    /// Drop one queued track (not the playing one).
    func remove(at i: Int) {
        guard queue.indices.contains(i), i != index else { return }
        let t = queue.remove(at: i)
        if i < index { index -= 1 }
        // keep the pre-shuffle order restorable, minus this track
        if let u = unshuffled, let j = u.firstIndex(where: { $0.id == t.id }) { unshuffled?.remove(at: j) }
        rearmNext()
    }

    func clearUpNext() {
        guard index + 1 < queue.count else { return }
        queue.removeSubrange((index + 1)...)
        unshuffled = nil // the original order no longer matches — don't resurrect cleared tracks
        rearmNext()
    }

    func toggleShuffle() {
        shuffle.toggle()
        if shuffle {
            unshuffled = queue
            if queue.count > index + 1 { // current stays put, upcoming reshuffles (phone semantics)
                queue = Array(queue[0...index]) + Array(queue[(index + 1)...]).shuffled()
            }
        } else {
            if let orig = unshuffled, let cur = current, let i = orig.firstIndex(where: { $0.id == cur.id }) {
                queue = orig; index = i
            }
            unshuffled = nil
        }
        rearmNext()
    }

    func cycleRepeat() {
        repeatMode = WatchRepeat(rawValue: (repeatMode.rawValue + 1) % 3)!
        rearmNext() // repeat one suppresses the gapless preload; leaving it re-arms
    }

    func stop() {
        startGen += 1 // an in-flight start or autoplay fetch must not resume the stopped player
        player.pause(); player.removeAllItems(); owned.reset()
        queue = []; index = 0; playing = false; elapsed = 0; unshuffled = nil; streamError = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func toggleStar() {
        guard let t = current else { return }
        let (id, v) = (t.id, !t.star)
        setStar(id, v)
        // ↑ every copy (a song queued twice), and the pre-shuffle order too, or turning shuffle off
        // resurrects the old state
        Task {
            do {
                try await (v ? getClient().star(id, type: "song") : getClient().unstar(id, type: "song"))
                WKInterfaceDevice.current().play(.success)
            } catch {
                // offline / server error: revert instead of showing the wrong state forever. By id —
                // the index may have moved (shuffle, autoplay append) while the call was in flight.
                setStar(id, !v)
                WKInterfaceDevice.current().play(.failure) // the revert alone is easy to miss
            }
        }
    }
    private func setStar(_ id: String, _ v: Bool) {
        for i in queue.indices where queue[i].id == id { queue[i].star = v }
        if let u = unshuffled { unshuffled = u.map { var t = $0; if t.id == id { t.star = v }; return t } }
    }

    /// Scrub within the current track (0...1). Duration comes from the track, not the item — a
    /// still-loading AVPlayerItem reports an indefinite duration.
    func seek(frac: Double) {
        guard let t = current, t.sec > 0 else { return }
        let s = max(0, min(frac, 1)) * Double(t.sec)
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600))
        elapsed = s
        updateNowPlaying()
    }

    // MARK: internals

    private func activateSession() async -> Bool {
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            _ = try await s.activate(options: [])
            needsRoute = false
            return true
        } catch {
            needsRoute = true; playing = false
            return false
        }
    }

    private func item(for t: WatchTrack) -> AVPlayerItem? {
        // scoped: a colliding id downloaded from ANOTHER server must stream, not play its file
        if let local = WatchDownloads.shared.playableLocal(t) { return AVPlayerItem(url: local) }
        // note: AVPlayer uses its own connection — self-signed servers can't stream, downloads only
        // one retry: client hydration can race the first URL ask, and a failed preload means a gap
        guard let u = (try? getClient())?.streamURL(t.id, format: "mp3", maxBitRate: 128)
                  ?? (try? getClient())?.streamURL(t.id, format: "mp3", maxBitRate: 128) else { return nil }
        return AVPlayerItem(url: u)
    }

    private func startCurrent(_ gen: Int) async {
        guard gen == startGen, let t = current else { return }
        // requestStart already stopped the old song: a cancelled route picker must not leave "playing"
        guard await activateSession() else { playing = false; updateNowPlaying(); return }
        guard gen == startGen else { return } // superseded while the route picker was up
        player.removeAllItems()
        guard let it = item(for: t) else { playing = false; streamError = true; return }
        player.insert(it, after: nil); owned.add(it)
        topUp()
        elapsed = 0; streamError = false
        player.play(); playing = true
        updateNowPlaying()
        Task { try? await getClient().scrobble(t.id, submission: false) } // "now playing" ping
    }

    // keep the next track preloaded so AVQueuePlayer advances gaplessly
    private func topUp() {
        guard repeatMode != .one else { return } // repeat one: no gapless advance past the current
        if let p = Self.preloadIndex(after: index, count: queue.count, repeat: repeatMode),
           player.items().count < 2, let n = item(for: queue[p]) { player.insert(n, after: nil); owned.add(n) }
        if index == queue.count - 1 { topUpAutoplay() } // last track playing → extend early (no-op unless repeat is off)
    }

    /// Queue index to preload for the gapless advance: the following track, or the repeat-all wrap
    /// target queue[0] on the last track (count > 1: a lone track replays via itemEnded). nil = none.
    static func preloadIndex(after i: Int, count: Int, repeat r: WatchRepeat) -> Int? {
        // i < count: a stale index (queue shrank under it) arms nothing, like the old topUp
        guard r != .one, count > 0, i >= 0, i < count else { return nil }
        if i + 1 < count { return i + 1 }
        return r == .all && count > 1 ? 0 : nil
    }
    /// Where a natural end goes: the same track (repeat one), the next, the repeat-all wrap to 0, or
    /// nil = queue exhausted (autoplay / end quietly).
    static func indexAfterEnd(_ i: Int, count: Int, repeat r: WatchRepeat) -> Int? {
        if r == .one { return i }
        if i + 1 < count { return i + 1 }
        return r == .all && count > 0 ? 0 : nil
    }

    // drop the armed preload (stale after shuffle/repeat/queue edits) and re-arm
    private func rearmNext() {
        while player.items().count > 1, let last = player.items().last { player.remove(last) }
        topUp()
    }

    private func itemEnded() {
        if let t = current { Task { try? await getClient().scrobble(t.id) } }
        guard let next = Self.indexAfterEnd(index, count: queue.count, repeat: repeatMode) else {
            if autoplay, (try? getClient()) != nil { autoplayThenContinue() } else { endQuietly() } // offline: end quietly
            return
        }
        if repeatMode == .one { elapsed = 0; requestStart(); return } // replay current
        index = next; elapsed = 0
        // nothing preloaded (next item failed to preload / lone track under repeat all)
        if player.items().isEmpty { requestStart(); return }
        topUp()          // AVQueuePlayer already moved to the preloaded item (next, or the queue[0] wrap)
        updateNowPlaying()
        if let t = current { Task { try? await getClient().scrobble(t.id, submission: false) } }
    }

    private func endQuietly() {
        playing = false; elapsed = 0
        player.removeAllItems()
        updateNowPlaying()
    }

    // MARK: autoplay (compact port of the phone's topUpAutoplay/autoplayThenContinue)

    private var toppingUp = false

    private func autoplayMore() async -> [WatchTrack] {
        guard let client = try? getClient(), let last = queue.last else { return [] }
        let seen = Set(queue.map(\.id))
        // similar first; sparse without Last.fm on the server → pad with random for a real batch
        var out = ((try? await client.getSimilarSongs2(last.id, count: 30)) ?? []).map(WatchTrack.init).filter { !seen.contains($0.id) }
        if out.count < 15 {
            let have = Set(out.map(\.id))
            let pad = ((try? await client.getRandomSongs(30)) ?? []).map(WatchTrack.init)
                .filter { !seen.contains($0.id) && !have.contains($0.id) }
            out += pad.prefix(30 - out.count)
        }
        return out
    }

    /// Extend the queue with similar songs while the LAST track is still playing. Append-only —
    /// never touches the playing index; topUp then arms the gapless advance normally.
    private func topUpAutoplay() {
        guard autoplay, repeatMode == .off, !queue.isEmpty, !toppingUp, (try? getClient()) != nil else { return }
        toppingUp = true
        let gen = startGen, lastId = queue.last?.id
        Task {
            defer { toppingUp = false }
            let add = await autoplayMore()
            // a user-initiated start or queue edit during the fetch invalidates the append point
            guard gen == startGen, queue.last?.id == lastId, !add.isEmpty else { return }
            queue += add
            unshuffled?.append(contentsOf: add)
            topUp() // there is a next track now — arm the preload
        }
    }

    private func autoplayThenContinue() {
        let gen = startGen
        Task {
            // a proactive top-up may be mid-flight — let it land instead of double-fetching
            while toppingUp { try? await Task.sleep(for: .milliseconds(50)) }
            guard gen == startGen else { return }
            if index + 1 < queue.count { index += 1; elapsed = 0; requestStart(); return } // top-up landed
            let add = await autoplayMore()
            guard gen == startGen else { return } // user started something else during the fetch
            guard !add.isEmpty else { endQuietly(); return }
            queue += add
            unshuffled?.append(contentsOf: add)
            index = queue.count - add.count // derived AFTER the append — immune to interleaving
            elapsed = 0
            requestStart()
        }
    }

    // MARK: system now-playing / remote commands

    private func updateNowPlaying() {
        let c = MPNowPlayingInfoCenter.default()
        guard let t = current else { c.nowPlayingInfo = nil; return }
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyPlaybackDuration: Double(t.sec),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        c.nowPlayingInfo = info
        let key = t.id
        Task {
            guard let ui = await ArtStore.shared.image(t.coverArt, size: 240), self.current?.id == key else { return }
            var full = info
            // @Sendable: MediaPlayer calls this on its own queue when serializing now-playing
            // info — a MainActor-inferred closure trips the executor check and SIGTRAPs
            full[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: ui.size) { @Sendable _ in ui }
            c.nowPlayingInfo = full
        }
    }

    private func setupRemoteCommands() {
        let rc = MPRemoteCommandCenter.shared()
        rc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.playing == false { self?.toggle() } }; return .success
        }
        rc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.playing == true { self?.toggle() } }; return .success
        }
        rc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }; return .success
        }
        rc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }; return .success
        }
        rc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.prev() }; return .success
        }
        rc.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let pos = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in
                guard let self, let t = self.current, t.sec > 0 else { return }
                self.seek(frac: pos / Double(t.sec))
            }
            return .success
        }
    }
}

/// The watch's system output volume, observed (AVAudioSession.outputVolume is KVO-compliant). Feeds
/// the on-screen volume bar; the crown itself moves the volume through SystemVolume.
@Observable
final class WatchVolume {
    static let shared = WatchVolume()
    private(set) var level = Double(AVAudioSession.sharedInstance().outputVolume)
    private var obs: NSKeyValueObservation?
    private init() {
        obs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            let v = Double(change.newValue ?? 0)
            Task { @MainActor in self?.level = v }
        }
    }
}

// Tiny in-memory artwork cache fed through Net.session (NEVER AsyncImage — self-signed certs),
// with the offline cover jpeg as first fallback.
final class ArtStore {
    static let shared = ArtStore()
    private let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 60; return c }()
    // rows sharing a cover (an album's tracks) await one fetch instead of each starting their own
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    func image(_ coverArt: String?, size: Int = 96) async -> UIImage? {
        guard let coverArt else { return nil }
        // server-scoped: cover ids collide across servers, and a switch must not show the old art
        let key = "\(activeClient?.server.id ?? "")|\(coverArt)-\(size)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let t = inFlight[key] { return await t.value }
        let t = Task { () -> UIImage? in
            if let local = WatchDownloads.localCover(coverArt), let ui = UIImage(contentsOfFile: local.path) { return ui }
            guard let u = coverArtURL(coverArt, size),
                  let (data, resp) = try? await Net.session.data(from: u),
                  (resp as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true else { return nil }
            return UIImage(data: data)
        }
        inFlight[key] = t
        let ui = await t.value
        inFlight[key] = nil
        if let ui { cache.setObject(ui, forKey: key as NSString) }
        return ui
    }
}

import Foundation
import WatchConnectivity
import UIKit
import AVFAudio
import MediaPlayer

// Companion Apple Watch bridge (iOS side). Pushes now-playing state to the watch and applies the
// transport commands it sends back. The phone stays the audio source.
//   - state  → updateApplicationContext (latest-wins, tiny JSON), on events + ~5s progress buckets
//   - art    → transferUserInfo (queued, reliable), only when the track changes
//   - command← sendMessage / transferUserInfo from the watch
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()
    private var m: AppModel { AppModel.shared }
    private var lastSig = ""
    private var lastArtKey = ""

    func start() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        s.delegate = self
        s.activate()
        // progress changes in 5s buckets (see sig) → this naturally throttles to ~event-rate pushes
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pushIfChanged() } }
        RunLoop.main.add(t, forMode: .common)
    }

    private func snapshot() -> WatchNowPlaying {
        let np = nowPlaying(m)
        var s = WatchNowPlaying()
        s.hasTrack = m.started
        s.title = np.title
        s.artist = np.artist
        s.playing = m.playing
        s.duration = Double(np.sec)
        s.elapsed = m.prog * Double(np.sec)
        s.star = m.npTrack?.star ?? false
        s.accentHex = m.accentColor
        s.upNext = Array(m.queue.dropFirst(m.queueIndex + 1).prefix(12)).map { $0.title }
        s.trackKey = (np.coverArt ?? "") + "|" + np.title
        s.volume = Double(AVAudioSession.sharedInstance().outputVolume)
        return s
    }

    // ignores fine elapsed (5s buckets) so we push on events, not every tick. upNext by content
    // hash, not count — a same-length queue edit while paused must still push.
    private func sig(_ s: WatchNowPlaying) -> String {
        "\(s.hasTrack)|\(s.title)|\(s.artist)|\(s.playing)|\(Int(s.duration))|\(s.star)|\(s.accentHex)|\(Int(s.elapsed / 5))|\(s.upNext.hashValue)|\(s.trackKey)|\(Int((s.volume ?? 0) * 16))|\(m.shuffle)|\(m.repeatMode.rawValue)|\(serverSig())"
    }
    // credential changes (server switch, re-auth, self-signed toggle) must push too — and the
    // per-playlist covers/sorts the watch renders (hashValue is session-stable; lastSig resets
    // on every (re)activation so a fresh launch always pushes once)
    private func serverSig() -> String {
        (m.server.map { "\($0.id)|\($0.username)|\($0.token)|\($0.apiKey ?? "")" } ?? "") + "|\(m.selfSigned)|\(m.playlistTint.hashValue)|\(m.playlistSort.hashValue)|\(m.server.map { NetDelegate.pinEpoch($0.id) } ?? 0)"
    }

    func pushIfChanged() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let snap = snapshot()
        let newSig = sig(snap)
        guard newSig != lastSig else { return }
        lastSig = newSig
        if let data = try? JSONEncoder().encode(snap) {
            // shuffle/repeat ride beside the state blob (raw keys: WatchNowPlaying in Shared/ has no
            // fields for them) so the watch remote can show and flip them
            var ctx: [String: Any] = [WatchKey.state: data, "shuffle": m.shuffle, "repeat": m.repeatMode.rawValue]
            // full Server (incl. token+salt) so the watch can talk to Subsonic on its own
            if let srv = m.server, let srvData = try? JSONEncoder().encode(srv) {
                ctx[WatchKey.server] = srvData
                ctx[WatchKey.selfSigned] = m.selfSigned
                ctx[WatchKey.pinEpoch] = NetDelegate.pinEpoch(srv.id)
            }
            if let t = try? JSONEncoder().encode(m.playlistTint) { ctx[WatchKey.tints] = t }
            if let s = try? JSONEncoder().encode(m.playlistSort) { ctx[WatchKey.sorts] = s }
            try? session.updateApplicationContext(ctx)
        }
        if snap.trackKey != lastArtKey {
            // commit lastArtKey only once a thumbnail was actually sent — if the cover isn't on
            // disk yet (still downloading), the next push retries instead of never sending it
            if let jpeg = artThumb(nowPlaying(m).coverArt) {
                lastArtKey = snap.trackKey
                // only the newest cover matters: queued ones for skipped tracks would arrive late
                // and in a burst, each a whole JPEG over a slow link
                session.outstandingUserInfoTransfers.filter { $0.userInfo[WatchKey.art] != nil }.forEach { $0.cancel() }
                session.transferUserInfo([WatchKey.art: jpeg, WatchKey.artKey: snap.trackKey])
            }
        }
    }

    private func artThumb(_ id: String?) -> Data? {
        guard let id, let url = Downloads.localCoverURL(id) ?? ArtCache.localArt(id),
              let img = UIImage(contentsOfFile: url.path) else { return nil }
        let target: CGFloat = 180
        let scale = min(target / max(img.size.width, 1), target / max(img.size.height, 1), 1)
        let sz = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let small = UIGraphicsImageRenderer(size: sz).image { _ in img.draw(in: CGRect(origin: .zero, size: sz)) }
        return small.jpegData(compressionQuality: 0.7)
    }

    private func apply(_ cmd: WatchCommand) {
        let p = Playback.shared
        switch cmd {
        case .toggle: p.toggle(src: "watch")
        case .play:   if !m.playing { p.toggle(src: "watch") }
        case .pause:  if m.playing { p.toggle(src: "watch") }
        case .next:   p.next(src: "watch")
        case .prev:   p.prev(src: "watch")
        case .star:   toggleStar()
        }
        pushIfChanged()
    }
    // iOS has no public volume setter: the hidden slider inside an MPVolumeView is the one route
    // (it moves the system output volume, same as the hardware buttons). Kept alive off-screen in
    // the key window — a detached view's slider silently ignores writes.
    private var volumeView: MPVolumeView?
    private func setSystemVolume(_ v: Double) {
        // (re)attach while detached: with no key window (app in background) a cached view would
        // stay windowless and swallow every later write until relaunch
        if volumeView?.window == nil {
            volumeView?.removeFromSuperview(); volumeView = nil
            guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: { $0.isKeyWindow }) else { return }
            let vv = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
            vv.alpha = 0.01
            window.addSubview(vv)
            volumeView = vv
        }
        let slider = volumeView?.subviews.compactMap { $0 as? UISlider }.first
        slider?.value = Float(max(0, min(v, 1)))
    }
    private func toggleStar() {
        guard let cur = m.npTrack else { return }
        let v = !cur.star
        m.setQueueStar(cur.id, v)
        Task {
            do { try await (v ? getClient().star(cur.id, type: "song") : getClient().unstar(cur.id, type: "song")); m.bumpData() } // bump-on-confirm (see PlayerView.toggleStar)
            catch { m.setQueueStar(cur.id, !v); m.showToast("Couldn't update favorite"); self.pushIfChanged() }
        }
    }

    // MARK: WCSessionDelegate (called off-main by WCSession → hop to main; the class is MainActor)
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.lastSig = ""; self.lastArtKey = ""; self.pushIfChanged() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        // resync state AND artwork on (re)connect — a relaunched watch app lost its in-memory art
        Task { @MainActor in self.lastSig = ""; self.lastArtKey = ""; self.pushIfChanged() }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let raw = message[WatchKey.command] as? String
        // "seek" carries a value, so it isn't a WatchCommand case — matched by string
        if raw == "seek", let frac = message[WatchKey.seekFrac] as? Double {
            Task { @MainActor in Playback.shared.seekFrac(frac); self.pushIfChanged() }
            return
        }
        if raw == "vol", let v = message[WatchKey.volume] as? Double {
            Task { @MainActor in self.setSystemVolume(v); self.pushIfChanged() }
            return
        }
        // relative mode toggles from the watch remote: reachable-only on the watch side, so never queued
        if raw == "shuffle" || raw == "repeat" {
            Task { @MainActor in
                if raw == "shuffle" { Playback.shared.toggleShuffle() } else { Playback.shared.cycleRepeat() }
                self.pushIfChanged()
            }
            return
        }
        if let raw, let cmd = WatchCommand(rawValue: raw) {
            Task { @MainActor in self.apply(cmd) }
        }
    }
    nonisolated static func isFresh(_ sentAt: TimeInterval?, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        sentAt.map { now - $0 < 20 } ?? false
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let raw = userInfo[WatchKey.command] as? String, let cmd = WatchCommand(rawValue: raw) {
            // queued while the phone was out of reach: a stale command fires arbitrarily late — a
            // "play" from an hour ago started music with no one touching anything — so only
            // commands sent moments ago count, play/pause included
            guard WatchBridge.isFresh(userInfo[WatchKey.sentAt] as? TimeInterval) else { return }
            Task { @MainActor in self.apply(cmd) }
        }
    }
}

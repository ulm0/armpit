import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import AudioStreaming
import os

// AudioStreaming-backed player (github.com/dimitris-c/AudioStreaming, the engine Amperfy uses).
// Progressive URL playback — plays a file:// (cached/offline) or an http stream URL directly, no
// download-then-play. Gapless via the library's queue. A 10-band AVAudioUnitEQ is attached to its
// graph (rateNode → eq → mainMixer); ReplayGain is the mixer output volume.
//
// The library owns its own AVAudioEngine in manual-rendering mode and rides route/config changes
// internally, so — unlike the old hand-rolled AVAudioPlayerNode graph — there is no
// AVAudioEngineConfigurationChange rebuild here (that churn was the glitch source). It does NOT
// manage AVAudioSession; configure() owns that.

struct TrackMeta {
    var title: String, artist: String, duration: Double
    var artworkPath: String?
    var artworkURL: URL?
}

final class AudioEngine {
    static let bandFreqs: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    // events → Playback
    var onProgress: ((Double, Double) -> Void)?
    var onEnded: (() -> Void)?
    var onError: (() -> Void)?   // player died (bad stream/TLS/codec) — distinct from a natural end
    var onAdvance: (() -> Void)?
    var onRemote: ((String) -> Void)?
    var onState: ((Bool) -> Void)?
    var onRoute: ((String) -> Void)?  // "phone" or the external device's name (AirPods, HomePod, …)
    var onBuffering: ((Bool) -> Void)?  // stalled/filling — otherwise "playing" with a frozen scrubber

    nonisolated static let alog = os.Logger(subsystem: "com.ulm0.armpit", category: "audio")

    // 30s decompressed buffer (default 10s underruns on slow links/server transcodes); resume after
    // 3s post-underrun instead of 7 so a stall recovers fast.
    private static func makePlayer() -> AudioStreaming.AudioPlayer {
        #if DEBUG
        let logs = true   // AudioStreaming internal logs (underruns, engine state) in the Xcode console
        #else
        let logs = false
        #endif
        return AudioStreaming.AudioPlayer(configuration: .init(
            flushQueueOnSeek: false, bufferSizeInSeconds: 30, secondsRequiredToStartPlaying: 1,
            gracePeriodAfterSeekInSeconds: 0.5, secondsRequiredToStartPlayingAfterBufferUnderrun: 3,
            enableLogs: logs))
    }
    // lazy: AudioStreaming starts its AVAudioEngine at init (~100-300ms). Creating it during app
    // boot blocked the first frame's presentation — part of the black-screen-at-launch. First play
    // (a user tap) absorbs the one-time cost instead.
    private var _player: AudioStreaming.AudioPlayer?
    private var player: AudioStreaming.AudioPlayer {
        if let p = _player { return p }
        let p = AudioEngine.makePlayer()
        p.delegate = self
        // a node still owned by a previous engine makes attachNode raise an NSException (crash
        // reports, tvOS 1.4: error → rebuild → next track). rebuild() detaches it; this covers any path that doesn't
        eq.engine?.detach(eq)
        p.attach(node: eq)
        p.volume = Float(rgVolume) // set before it existed (setVolume no longer builds it)
        _player = p
        return p
    }
    private let eq = AVAudioUnitEQ(numberOfBands: 10)

    // entry-id bookkeeping lives in EntryIds (pure, tested); these forward to it
    private var ids = EntryIds()
    private var currentUrl: URL? { get { ids.current } set { ids.current = newValue } }
    private var nextUrl: URL? { get { ids.next } set { ids.next = newValue } }
    private var currentStarted: Bool { get { ids.currentStarted } set { ids.currentStarted = newValue } }
    // AudioStreaming drops a seek issued before the new entry is playing (seek(to:) guards on
    // audioPlayingEntry, which play(url:) only sets asynchronously). A session resume seeks right
    // after play — it was silently lost and the restored track restarted at 0:00. Park it here and
    // apply it when the entry starts.
    private var pendingSeek: Double?
    private var currentMeta: TrackMeta?
    private var nextMeta: TrackMeta?
    private var rgVolume = 1.0   // ReplayGain attenuation (system volume is the hardware loudness)
    private var tick: Timer?

    init() {
        for i in 0..<10 {
            let b = eq.bands[i]
            b.filterType = .parametric; b.frequency = AudioEngine.bandFreqs[i]; b.bandwidth = 1.0; b.gain = 0; b.bypass = false
        }
        eq.globalGain = 0; eq.bypass = true
        // eq attaches when the lazy player is created; toggled via eq.bypass, no reconnect churn
    }

    // MARK: session + remote
    // Activating the session claims audio focus (silences Music/Podcasts/…). Do it on first
    // play/resume — NOT at app launch, where it would cut off whatever the user was listening to.
    // The activation itself stays off-main: it's a blocking XPC to mediaserverd (can take seconds).
    private var sessionArmed = false
    private func armSession() {
        guard !sessionArmed else { return }
        sessionArmed = true
        Task.detached(priority: .userInitiated) {
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.playback, mode: .default)
            try? s.setActive(true)
        }
    }

    func configure() {
        let s = AVAudioSession.sharedInstance()
        // interruptions + remote commands can arrive off-main → hop with Task { @MainActor } (never
        // MainActor.assumeIsolated, which traps off-main → the _dispatch_assert_queue_fail crash).
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: s, queue: nil) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            switch type {
            case .began:
                AudioEngine.alog.notice("remote interruption began")
                // the system deactivated our session: the next play/resume must activate it again
                Task { @MainActor in self?.sessionArmed = false; self?.pause(); self?.onRemote?("pause") }
            case .ended:
                // resume only when the system says so (it sets the flag iff we were playing)
                let opts = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                AudioEngine.alog.notice("remote interruption ended shouldResume=\(opts.contains(.shouldResume))")
                if opts.contains(.shouldResume) { Task { @MainActor in self?.onRemote?("play") } }
            default: break
            }
        }
        // headphones unplugged / BT device dropped → pause instead of blasting the speaker.
        // every reason also refreshes the output label — the user picking a device in the
        // AVRoutePickerView arrives here as .categoryChange/.override, not just device add/remove.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: s, queue: nil) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            let out = AudioEngine.describeRoute()
            Task { @MainActor in
                self?.onRoute?(out)
                if reason == .oldDeviceUnavailable { AudioEngine.alog.notice("remote route lost → pause"); self?.pause(); self?.onRemote?("pause") }
            }
        }
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.isEnabled = true; cc.pauseCommand.isEnabled = true; cc.togglePlayPauseCommand.isEnabled = true
        cc.nextTrackCommand.isEnabled = true; cc.previousTrackCommand.isEnabled = true; cc.changePlaybackPositionCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in AudioEngine.alog.notice("remote cmd play"); Task { @MainActor in self?.onRemote?("play") }; return .success }
        cc.pauseCommand.addTarget { [weak self] _ in AudioEngine.alog.notice("remote cmd pause"); Task { @MainActor in self?.onRemote?("pause") }; return .success }
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in AudioEngine.alog.notice("remote cmd toggle"); Task { @MainActor in self?.onRemote?("toggle") }; return .success }
        cc.nextTrackCommand.addTarget { [weak self] _ in AudioEngine.alog.notice("remote cmd next"); Task { @MainActor in self?.onRemote?("next") }; return .success }
        cc.previousTrackCommand.addTarget { [weak self] _ in AudioEngine.alog.notice("remote cmd prev"); Task { @MainActor in self?.onRemote?("prev") }; return .success }
        cc.changePlaybackPositionCommand.addTarget { [weak self] e in
            let pos = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime
            if let pos { Task { @MainActor in self?.seek(pos) } }
            return .success
        }
        // podcast transport: enabled only during an episode (see setSkipMode) — the lock screen
        // showed dead next/prev buttons there, the one control an episode actually needs
        cc.skipBackwardCommand.preferredIntervals = [15]; cc.skipForwardCommand.preferredIntervals = [30]
        cc.skipBackwardCommand.isEnabled = false; cc.skipForwardCommand.isEnabled = false
        cc.skipBackwardCommand.addTarget { [weak self] _ in AudioEngine.alog.notice("remote cmd skipBack"); Task { @MainActor in self?.onRemote?("skipBack") }; return .success }
        cc.skipForwardCommand.addTarget { [weak self] _ in AudioEngine.alog.notice("remote cmd skipFwd"); Task { @MainActor in self?.onRemote?("skipFwd") }; return .success }
    }

    /// Swap the lock-screen transport between track skip (music) and ±seconds (podcast episodes).
    func setSkipMode(_ on: Bool) {
        let cc = MPRemoteCommandCenter.shared()
        cc.skipBackwardCommand.isEnabled = on; cc.skipForwardCommand.isEnabled = on
        cc.nextTrackCommand.isEnabled = !on; cc.previousTrackCommand.isEnabled = !on
    }

    // MARK: entry identity
    // AudioStreaming ids an entry by url.absoluteString, and a song's stream/cache URL is stable.
    // Replaying the SAME url (tap the playing track, prev on track 1, repeat-all on 1 track) made
    // the replaced entry's finish callback match the NEW current entry → missed-takeover/onEnded →
    // the queue advanced to the next song (wrong-song-on-tap). Every url handed to the player gets
    // a per-call fragment: never sent over HTTP, ignored by url.path/pathExtension for files.
    private var entryGen = 0
    private func fresh(_ url: URL) -> URL { entryGen += 1; return AudioEngine.tagged(url, entryGen) }
    /// `url` with fragment `armpit-<gen>`; nil gen strips it back to the caller's url.
    nonisolated static func tagged(_ url: URL, _ gen: Int?) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        c.fragment = gen.map { "armpit-\($0)" }
        return c.url ?? url
    }

    // MARK: transport
    func play(_ url: URL, _ meta: TrackMeta) {
        let url = fresh(url)
        armSession()
        let s = AVAudioSession.sharedInstance()
        AudioEngine.alog.notice("play \(url.isFileURL ? "FILE" : "STREAM", privacy: .public) ext=\(url.pathExtension, privacy: .public) hwRate=\(s.sampleRate) ioBuf=\(s.ioBufferDuration) eqBypass=\(self.eq.bypass)")
        ids.play(url); currentMeta = meta; nextMeta = nil; pendingSeek = nil
        player.volume = Float(rgVolume)
        player.play(url: url)
        updateNowPlaying(meta); startTick(); onState?(true)
    }

    // gapless preload of the next track (nil disarms). The library plays it seamlessly when the
    // current one ends; the advance surfaces via the delegate as onAdvance.
    func setNext(_ url: URL?, _ meta: TrackMeta?) {
        if url == nextUrl.map({ AudioEngine.tagged($0, nil) }) { nextMeta = meta; return }
        if let old = ids.arm(url.map(fresh)) { player.removeFromQueue(url: old) }
        nextMeta = meta
        if let nextUrl { player.queue(url: nextUrl) }
    }

    func pause() { player.pause(); stopTick(); setNowPlayingRate(0); onState?(false) }
    func resume() { armSession(); player.resume(); startTick(); setNowPlayingRate(1); onState?(true) }
    func stop() { nextUrl = nil; nextMeta = nil; currentUrl = nil; _player?.stop(); stopTick(); onState?(false) }
    func seek(_ seconds: Double) {
        if currentStarted { player.seek(to: seconds) } else { pendingSeek = seconds }
        updateElapsed(seconds, durationSeconds()) // paused: no tick runs — lockscreen must not snap back
        // …and neither must the in-app scrubber: a lock-screen scrub while paused never ticks, so
        // m.prog would keep the pre-seek value until playback resumes
        onProgress?(seconds, durationSeconds())
    }
    /// Seek by fraction of the ENGINE's duration — for override streams (podcasts) where the queue
    /// carries no duration metadata. Returns false when the stream is unseekable (live radio).
    @discardableResult func seekFraction(_ f: Double) -> Bool {
        let d = durationSeconds()
        guard d > 0 else { return false }
        seek(d * min(1, max(0, f)))
        return true
    }

    // _player, not player: launch's applyVolume must not build the engine (the black-screen cost)
    func setVolume(_ v: Double) { rgVolume = min(1, max(0, v)); _player?.volume = Float(rgVolume) }
    /// playback speed (podcasts) — AudioStreaming pitch-corrects internally
    func setRate(_ r: Double) { player.rate = Float(r) }
    func currentPosition() -> Double { position() }
    /// Engine-reported duration — the only source for override streams (episodes carry no queue metadata).
    func duration() -> Double { durationSeconds() }

    // MARK: output route
    /// "phone" for the built-in speaker/receiver, otherwise the external device's display name.
    nonisolated static func describeRoute() -> String {
        #if os(tvOS)
        // no built-in "phone" route on a TV — surface the actual output (HDMI/AirPlay/BT)
        return AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "Apple TV"
        #else
        guard let out = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return "phone" }
        switch out.portType {
        case .builtInSpeaker, .builtInReceiver: return "phone"
        default: return out.portName
        }
        #endif
    }

    // MARK: EQ
    func setEqEnabled(_ on: Bool) { eq.bypass = !on }
    func setEqGains(_ gains: [Double]) { for i in 0..<min(10, gains.count) { eq.bands[i].gain = Float(min(24, max(-24, gains[i]))) } }

    // MARK: progress tick
    private func startTick() {
        stopTick()
        // play()/resume() can run inside an async Task (off the run loop) — add to the main run loop
        // explicitly so the tick fires.
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.onTick() } }
        RunLoop.main.add(t, forMode: .common)
        tick = t
    }
    private func stopTick() { tick?.invalidate(); tick = nil }

    private func position() -> Double { player.progress }
    private func durationSeconds() -> Double {
        let d = player.duration
        if d.isFinite, d > 0 { return d }
        return currentMeta?.duration ?? 0   // library reports 0 for live streams
    }
    private func onTick() {
        let pos = position(), dur = durationSeconds()
        onProgress?(pos, dur)
        updateElapsed(pos, dur)
    }

    // MARK: AudioStreaming delegate (called on main by the library; marked nonisolated to satisfy the
    // non-isolated protocol under the app's MainActor-default isolation, then hopped back to main).
    private func started(_ id: String) {
        switch ids.started(id) {
        case .stopGhost:
            AudioEngine.alog.notice("disarmed gapless target started — stopped")
            _player?.stop() // the library only: currentUrl/nextUrl stay for the pending finish path
        case .adopt(let duplicate):
            // the queue edit re-armed the SAME song: the promoted copy is the takeover — drop the
            // re-armed duplicate instead of stopping, so the edit costs no gap and no restart
            player.removeFromQueue(url: duplicate)
            tookOver()
        case .takeover:
            tookOver() // the gapless-queued next track just took over
        case .current:
            if let t = pendingSeek { pendingSeek = nil; player.seek(to: t) }
            setNowPlayingRate(1)
        case .unknown:
            setNowPlayingRate(1)
        }
    }
    private func tookOver() {
        currentMeta = nextMeta; nextMeta = nil
        pendingSeek = nil // already playing — seeks go straight through
        if let m = currentMeta { updateNowPlaying(m) }
        onAdvance?()
    }
    private func finished(_ id: String, eof: Bool) {
        switch ids.finished(id) {
        case .stale: return // superseded entry (a newer play, or a replaced/disarmed one)
        case .naturalEnd: break
        case .missedCheck(let cu, let nu):
            // Gapless: the takeover is normally reported via started(), which clears nextUrl. But the
            // library can finish the current entry WITHOUT ever starting the armed next, and then
            // started() never comes and playback hangs dead:
            //   • it lands .stopped (tvOS, two live streams: a near-end seek requeues the preloaded
            //     entry via requeueBufferingEntries and the finish path misses it), OR
            //   • it sits in .bufferring/.playing with the next stuck mid-promotion — the entry is in
            //     the reading slot but wasn't dequeued as the playing one, so processFinishPlaying
            //     fires finish-without-start and processSource can't recover (reading != nil). Seen on
            //     iPhone/Mac when a fresh (uncached) playlist arms a local file late: playback stopped
            //     after the first song.
            // The player STATE can't tell a missed takeover from a real one — a genuine gapless
            // takeover is ALSO .bufferring at this instant — so don't gate on it (the old `== .stopped`
            // guard missed the .bufferring variant). started() is the only reliable signal: it clears
            // nextUrl. Defer one main-actor hop; started()'s hop is already queued ahead of this one, so
            // if it was coming it has run and cleared nextUrl by now. If the next is STILL armed on the
            // same track, the takeover was missed — advance manually. A sub-second gap beats a dead stop.
            Task { @MainActor in
                guard self.currentUrl == cu, self.nextUrl == nu else { return } // started() took over, or user superseded
                AudioEngine.alog.notice("gapless takeover missed — manual advance")
                let m = self.nextMeta ?? TrackMeta(title: "", artist: "", duration: 0)
                self.nextUrl = nil; self.nextMeta = nil
                self.play(nu, m)
                self.onAdvance?()
            }
            return
        }
        // Natural end of the last/only track. Do NOT gate on `eof`: AudioStreaming frequently hasn't
        // set stopReason to .eof yet at this callback, which swallowed the end — autoplay, repeat-all
        // and the "stopped" state never fired and playback hung silently. currentUrl is nil'd on an
        // explicit stop and mismatches on a user-initiated new track, so reaching here means natural end.
        stopTick(); onEnded?()
    }
    private func failed() {
        // recreate the player so it's usable again (the library recommends this on error), then let
        // Playback decide — onError, not onEnded: an error must not scrobble, and Playback caps
        // consecutive failures so a dead server can't cascade through the whole queue forever.
        rebuild(); stopTick(); onError?()
    }
    private func rebuild() {
        _player?.delegate = nil; _player?.stop()
        _player?.detach(node: eq) // a node attached to the old engine can't be attached to the new one
        _player = nil // recreated lazily on the next play
        currentUrl = nil; nextUrl = nil; nextMeta = nil
    }

    // MARK: now playing
    private func updateNowPlaying(_ meta: TrackMeta) {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = meta.title
        info[MPMediaItemPropertyArtist] = meta.artist
        if meta.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = meta.duration }
        info[MPNowPlayingInfoPropertyPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = 0.0
        if let path = meta.artworkPath, let img = UIImage(contentsOfFile: path) {
            // @Sendable: MediaRemote calls this handler on a background queue — a MainActor-inherited
            // closure here trips the runtime queue assert (_dispatch_assert_queue_fail) at play start
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { @Sendable _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if meta.artworkPath == nil, let url = meta.artworkURL { loadArtwork(url) }
    }
    // reflect play/pause via the now-playing rate, not MPNowPlayingInfoCenter.playbackState (that
    // needs a private entitlement 3rd-party apps can't hold).
    private func setNowPlayingRate(_ r: Double) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyPlaybackRate] = r
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
    private func loadArtwork(_ url: URL) {
        Net.session.dataTask(with: url) { data, _, _ in
            guard let data, let img = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { @Sendable _ in img }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }.resume()
    }
    private func updateElapsed(_ pos: Double, _ dur: Double) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = pos
        if dur > 0 { info[MPMediaItemPropertyPlaybackDuration] = dur }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

extension AudioEngine: AudioStreaming.AudioPlayerDelegate {
    nonisolated func audioPlayerDidStartPlaying(player: AudioStreaming.AudioPlayer, with entryId: AudioEntryId) {
        let id = entryId.id
        Task { @MainActor in self.started(id) }
    }
    nonisolated func audioPlayerDidFinishPlaying(player: AudioStreaming.AudioPlayer, entryId: AudioEntryId,
                                                 stopReason: AudioPlayerStopReason, progress: Double, duration: Double) {
        let id = entryId.id, eof = stopReason == .eof
        Task { @MainActor in self.finished(id, eof: eof) }
    }
    nonisolated func audioPlayerUnexpectedError(player: AudioStreaming.AudioPlayer, error: AudioPlayerError) {
        AudioEngine.alog.error("player error: \(error.localizedDescription, privacy: .public)")
        Task { @MainActor in self.failed() }
    }
    nonisolated func audioPlayerDidFinishBuffering(player: AudioStreaming.AudioPlayer, with entryId: AudioEntryId) {
        AudioEngine.alog.info("finished buffering")
    }
    nonisolated func audioPlayerStateChanged(player: AudioStreaming.AudioPlayer, with newState: AudioPlayerState, previous: AudioPlayerState) {
        AudioEngine.alog.info("state \(String(describing: previous), privacy: .public) → \(String(describing: newState), privacy: .public)")
        let buffering = newState == .bufferring
        Task { @MainActor in self.onBuffering?(buffering) }
    }
    nonisolated func audioPlayerDidCancel(player: AudioStreaming.AudioPlayer, queuedItems: [AudioEntryId]) {}
    nonisolated func audioPlayerDidReadMetadata(player: AudioStreaming.AudioPlayer, metadata: [String: String]) {}
}

/// Which AudioStreaming entry is which. Ids are the tagged urls (see AudioEngine.tagged), unique per
/// play/arm. Pure — the engine applies the decisions, the tests drive it directly.
struct EntryIds {
    var current: URL?
    var next: URL?
    var currentStarted = false
    /// disarmed gapless targets the library may still promote: removeFromQueue only searches its
    /// .upcoming list, and once the current FILE is fully read the next entry sits in .buffering
    /// with its samples appended — no API takes it back
    var disarmed = Set<String>()

    mutating func play(_ url: URL) {
        current = url; next = nil; currentStarted = false
        disarmed = [] // player.play(url:) drops every queued/buffering entry
    }
    /// Arm `url` as the next target (nil disarms). Returns the replaced target to remove from the player.
    mutating func arm(_ url: URL?) -> URL? {
        let old = next
        if let old { disarmed.insert(old.absoluteString) }
        next = url
        return old
    }

    enum Started: Equatable { case takeover, adopt(duplicate: URL), stopGhost, current, unknown }
    mutating func started(_ id: String) -> Started {
        if let n = next, n.absoluteString == id {
            current = n; next = nil; currentStarted = true
            return .takeover
        }
        // a disarmed target started. currentStarted false = a newer play() is pending (its start
        // hop comes later) — leave that alone, the library already dropped this entry
        if currentStarted, disarmed.remove(id) != nil {
            // re-armed the same song (queue edit that kept the next track): adopt the promoted copy
            if let n = next, let g = URL(string: id), AudioEngine.tagged(g, nil) == AudioEngine.tagged(n, nil) {
                current = g; next = nil
                return .adopt(duplicate: n)
            }
            // otherwise stop it. The outgoing track's finish was dispatched BEFORE this start and
            // runs the normal end path (onEnded / missed-takeover to a re-armed next): Playback picks
            return .stopGhost
        }
        if let c = current, c.absoluteString == id { currentStarted = true; return .current }
        return .unknown
    }

    enum Finished: Equatable { case stale, missedCheck(current: URL, next: URL), naturalEnd }
    func finished(_ id: String) -> Finished {
        guard let c = current, c.absoluteString == id else { return .stale }
        if let n = next { return .missedCheck(current: c, next: n) }
        return .naturalEnd
    }
}

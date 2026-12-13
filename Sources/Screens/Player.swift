import SwiftUI

// Port of src/screens/Player.tsx + Queue.tsx

private let LOSSLESS: Set<String> = ["flac", "alac", "wav", "aiff", "aif", "ape", "wv", "dsf", "dff"]
private let WIDE_COL: CGFloat = 420 // desktop control column
private let WIDE_GAP: CGFloat = 56
private let WIDE_ART_MIN: CGFloat = 360 // about the control column's height

struct PlayerView: View {
    /// set by the desktop shell (Mac, wide iPad): cover and controls side by side
    var wide = false
    private var m: AppModel { AppModel.shared }
    @State private var lyrics: [DataStore.LyricLine] = []
    @State private var synced = false
    @State private var lyricsLoading = false

    var body: some View {
        let th = m.theme0
        let P = th.P
        let np = nowPlaying(m)
        let cur = m.npTrack

        VStack(spacing: 0) {
            // header stays minimal (ARC-style): minimize + track menu; everything else lives in
            // the action row above the signal card — seven chip buttons up here read bloated
            HStack {
                hbtn("chevDown", P) { m.closeOverlay() }
                Spacer()
                if cur != nil { hbtn("menuDots", P) { if let c = cur { m.openTrackMenu(c) } } }
            }.padding(.vertical, -5) // the 44pt hit areas overhang the 34pt keys; the row keeps its old height
            .padding(.horizontal, 24).padding(.top, 6)

            if wide {
                // desktop (Mac, wide iPad): cover left, controls in a column right — the phone column
                // capped at 700pt read as a strip in a desktop window
                GeometryReader { geo in
                    // relative to the window: 45% of its height (~600pt full screen on a 1440pt
                    // display — the full height dwarfed the controls), not below the column's
                    // height, and never past what the window fits
                    let side = max(0, min(geo.size.height, geo.size.width - WIDE_COL - WIDE_GAP, max(WIDE_ART_MIN, geo.size.height * 0.45)))
                    HStack(spacing: WIDE_GAP) {
                        // lyrics take the cover's place, as on the phone, so the column never moves
                        if m.showLyrics {
                            lyricsView(th, height: side).frame(width: side)
                        } else {
                            Art(color: np.color, coverArt: np.coverArt, size: side, hiRes: true)
                        }
                        VStack(spacing: 0) { controls(np, th); footer(np, th) }.frame(width: WIDE_COL)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 48).padding(.vertical, 24)
            } else {
                // short windows (iPad Stage Manager, split view) can't fit the column: scroll it
                // there. Wherever it fits (every iPhone) the first, unchanged layout wins.
                ViewThatFits(in: .vertical) {
                    phoneColumn(np, th, spacers: true)
                    ScrollView { phoneColumn(np, th, spacers: false).padding(.vertical, 12) }
                        .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .frame(maxWidth: wide ? .infinity : UI_MAX_WIDTH) // keep the phone column on iPad now the shell is full-width
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(P.bg.ignoresSafeArea())
        // the player stays mounted while minimized (offset offscreen) — don't fetch lyrics for
        // every track change nobody is looking at; reopening re-runs the task via the id
        .task(id: np.titleId(m) + (m.showPlayer ? "·open" : "")) {
            lyrics = []; synced = false // clear the previous track's lyrics; a failed fetch must not leave them showing
            guard m.showPlayer else { return }
            lyricsLoading = true
            if let r = try? await DataStore.lyrics(songId: m.npTrack?.id ?? "", artist: np.artist, title: np.title) { lyrics = r.lines; synced = r.synced }
            lyricsLoading = false
        }
    }

    @ViewBuilder private func phoneColumn(_ np: NP, _ th: Theme, spacers: Bool) -> some View {
        VStack(spacing: 0) {
            if spacers { Spacer() }
            if m.showLyrics {
                lyricsView(th, height: isWideLayout ? 440 : 236).padding(.bottom, 22)
            } else {
                Art(color: np.color, coverArt: np.coverArt, size: isWideLayout ? 320 : 236).padding(.bottom, 22)
            }
            controls(np, th)
            if spacers { Spacer() }
            footer(np, th)
        }.padding(.horizontal, 30)
    }

    /// title → transport: shared by the phone column and the desktop column
    @ViewBuilder private func controls(_ np: NP, _ th: Theme) -> some View {
        let P = th.P
        let cur = m.npTrack
        let edge = m.isDark ? Color.black.opacity(0.5) : Color.black.opacity(0.16)
        // title owns the full row — the favorite moved to the header (it collided with
        // long titles here)
        VStack(spacing: 6) {
            Text(np.title).dataFont(24).foregroundStyle(P.ink).lineLimit(1)
            // buffering rides the artist line (same as the mini player): "playing" with a
            // frozen scrubber and no other feedback reads as a dead player
            mono(m.buffering && m.playing ? String(localized: "Buffering…") : np.artist, 11, tracking: 0.4, upper: false, verbatim: true).foregroundStyle(P.muted)
        }.frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.bottom, 24)

        // 5-dot rating — plumbed end to end (QTrack.rating, setRating) but never rendered
        if m.showRatings, cur != nil {
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { n in
                    Button { setRating(n) } label: {
                        RoundedRectangle(cornerRadius: 2).fill(n <= m.rating ? th.accent : P.track)
                            // P.track alone is far below 3:1 non-text contrast — empty dots get a dim outline
                            .overlay { if n > m.rating { RoundedRectangle(cornerRadius: 2).strokeBorder(P.dim, lineWidth: 1) } }
                            .frame(width: 11, height: 11).frame(width: 34, height: 34).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            // one adjustable VoiceOver stop instead of five buttons
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Rating"))
            .accessibilityValue(m.rating > 0 ? Text("\(m.rating) of 5") : Text("not rated"))
            .accessibilityAdjustableAction { d in
                let n = min(5, max(0, m.rating + (d == .increment ? 1 : -1)))
                guard n != m.rating else { return }
                setRating(n == 0 ? m.rating : n) // setRating(current) clears to 0
            }
            .padding(.bottom, 14)
        }

        // scrubber — overrides carry no queue duration (np.sec == 0): the engine is the only
        // source for both labels, and live radio reports no duration at all
        PlayerScrubber(np: np, th: th).padding(.bottom, 7) // 34 + 7 == the old 15 + 26: nothing below the scrubber moves

        // transport — flexible gaps: fixed 14pt spacing overflowed the padded width
        // (50+62+80+62+50+4·14 = 360 > 342 on a 402pt screen), which leading-aligned the
        // overflow and pushed the whole player column off-center
        let ep = Playback.shared.isEpisode // prev/next already skip ±15/30 during an episode
        HStack(spacing: 0) {
            transportSide("shuffle", P, th, active: m.shuffle) { Playback.shared.toggleShuffle() }
            Spacer(minLength: 2)
            transportKey(ep ? "gobackward.15" : "prev", P, edge: edge, label: ep ? "Back 15 seconds" : iconLabel("prev")) { Playback.shared.prev() }
            Spacer(minLength: 2)
            Button { Playback.shared.toggle() } label: {
                Icon(name: m.playing ? "pause" : "play", size: 34, color: th.onAccent).frame(width: 80, height: 80)
                    .background(RoundedRectangle(cornerRadius: 5).fill(th.accent))
                    .overlay(alignment: .bottom) { shade(m.accentColor, 0.55).frame(height: 4).clipShape(RoundedRectangle(cornerRadius: 5)) }
            }.buttonStyle(.plain).accessibilityLabel(m.playing ? Text("Pause") : Text("Play"))
            Spacer(minLength: 2)
            transportKey(ep ? "goforward.30" : "next", P, edge: edge, label: ep ? "Forward 30 seconds" : iconLabel("next")) { Playback.shared.next() }
            Spacer(minLength: 2)
            ZStack {
                transportSide("repeat", P, th, active: m.repeatMode != .off) { Playback.shared.cycleRepeat() }
                    .accessibilityValue(repeatValue(m.repeatMode)) // repeat-one vs all was a tiny "1" only
                if m.repeatMode == .one { mono("1", 9, tracking: 0, upper: false).foregroundStyle(th.accentText).offset(y: -8) }
            }
        }.padding(.bottom, 26)
    }

    /// action row → signal card: shared by the phone column and the desktop column
    @ViewBuilder private func footer(_ np: NP, _ th: Theme) -> some View {
        let P = th.P
        let cur = m.npTrack
        let ep = Playback.shared.isEpisode
        // action row (ARC-style): plain glyphs, no chips — favorite, lyrics, sleep, queue
        // (episodes swap the favorite slot for playback speed)
        HStack(spacing: 0) {
            if m.showRatings, cur != nil {
                actionBtn("star", active: np.star, filled: np.star, P, th) { toggleStar() }
            }
            if ep {
                Button { Playback.shared.cyclePodcastRate() } label: {
                    mono(rateLabel(m.podcastRate), 13, tracking: 0.5, upper: false)
                        .foregroundStyle(m.podcastRate != 1 ? th.accentText : P.muted)
                        .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            actionBtn("lyrics", active: m.showLyrics, P, th) { m.showLyrics.toggle() }
            ZStack { // "end of track" is sleepMin == -1: `> 0` rendered an armed timer as off
                actionBtn("sleep", active: m.sleepMin != 0, P, th) { m.showSleep = true }
                if let until = m.sleepUntil { // minutes left, same badge treatment as repeat-one
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        mono("\(max(0, Int(until.timeIntervalSinceNow / 60) + 1))", 9, tracking: 0, upper: false).foregroundStyle(th.accentText).offset(y: -10)
                    }.allowsHitTesting(false)
                }
            }
            actionBtn("list", active: false, P, th) { m.openQueue() }
        }.padding(.bottom, 6)

        // the maximized player covers the Mac player bar — carry its volume slider along,
        // or opening the player loses the only app-level volume control on the desktop
        if isMacIdiom {
            VolumeSlider(fill: th.accent, muted: P.muted, track: P.track, width: 150).padding(.bottom, 12)
        }

        // signal path card (Roon ARC-style): source quality → output device, tap = the
        // full playback chain. (volume is the system volume — hardware buttons own it)
        Button { m.showSignal = true } label: {
            let external = m.output != "phone"
            let delivered = deliveredFormat(m)
            let lossless = delivered == nil && ((np.fmt?.lowercased()).map { LOSSLESS.contains($0) } ?? false)
            HStack(spacing: 12) {
                Circle().fill(np.fmt == nil || lossless ? th.accent : P.muted).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 3) {
                    mono(signalLine(np, delivered), 10, tracking: 0.5, upper: false).foregroundStyle(P.ink).lineLimit(1)
                    if np.fmt != nil {
                        mono(delivered != nil ? "transcoded" : lossless ? "lossless" : "lossy", 9, tracking: 1.5).foregroundStyle(lossless ? th.accentText : P.muted)
                    }
                }
                Spacer(minLength: 10)
                Icon(name: "airplay", size: 16, color: external ? th.accentText : P.muted)
                mono(external ? m.output : deviceShort, 9.5, tracking: 0.5, upper: false, verbatim: external)
                    .foregroundStyle(external ? th.accentText : P.muted).lineLimit(1)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 4).fill(P.btn))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(P.hair, lineWidth: 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.bottom, 10)
    }

    private func rateLabel(_ r: Double) -> String { r == r.rounded() ? "\(Int(r))×" : "\(r)×" }

    /// "WAV · 44.1kHz · 1411k" — everything known about the source; "FLAC → MP3 · 192k" when what
    /// plays is a transcode; "live stream" for overrides.
    private func signalLine(_ np: NP, _ delivered: String?) -> String {
        guard let f = np.fmt else { return String(localized: "live stream") }
        if let delivered { return "\(f.uppercased()) → \(delivered)" }
        var parts = [f.uppercased()]
        if let sr = np.sampleRate { parts.append("\(Double(Int(Double(sr) / 100)) / 10)kHz") }
        if let br = np.bitRate { parts.append("\(br)k") }
        return parts.joined(separator: " · ")
    }

    private func lyricsView(_ th: Theme, height: CGFloat) -> some View {
        LyricsPane(lyrics: lyrics, synced: synced, loading: lyricsLoading, th: th, height: height)
    }

    // every helper below draws a glyph and nothing else — without the label VoiceOver reads "button",
    // and shuffle/repeat/favorite state is carried by colour alone, which the trait restores
    private func actionBtn(_ icon: String, active: Bool, filled: Bool = false, _ P: PlayerPalette, _ th: Theme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(name: icon, size: 21, color: active ? th.accentText : P.muted, filled: filled)
                .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(iconLabel(icon)).accessibilityAddTraits(active ? .isSelected : [])
    }
    private func hbtn(_ icon: String, _ P: PlayerPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(name: icon, size: 19, color: P.btnIcon).frame(width: 40, height: 34).background(RoundedRectangle(cornerRadius: 3).fill(P.btn)).teHit() }.buttonStyle(.plain).accessibilityLabel(iconLabel(icon))
    }
    private func transportSide(_ icon: String, _ P: PlayerPalette, _ th: Theme, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(name: icon, size: 20, color: active ? th.accentText : P.muted).frame(width: 50, height: 50).background(RoundedRectangle(cornerRadius: 4).fill(active ? th.accent.opacity(0.18) : P.key)) }.buttonStyle(.plain).accessibilityLabel(iconLabel(icon)).accessibilityAddTraits(active ? .isSelected : [])
    }
    private func transportKey(_ icon: String, _ P: PlayerPalette, edge: Color, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // the TE glyph set has no ± skip icons — episodes fall back to SF Symbols (as the mini player does)
            Group { if icon.contains(".") { Image(systemName: icon).font(.system(size: 25, weight: .medium)).foregroundStyle(P.ink) } else { Icon(name: icon, size: 28, color: P.ink) } }
                .frame(width: 62, height: 62).background(RoundedRectangle(cornerRadius: 4).fill(P.key)).overlay(alignment: .bottom) { edge.frame(height: 2).clipShape(RoundedRectangle(cornerRadius: 4)) }
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func toggleStar() {
        guard let cur = m.npTrack else { return }
        let v = !cur.star
        m.setQueueStar(cur.id, v)
        Task {
            // bump-on-confirm: bumping alongside the optimistic flip re-ran the detail screens'
            // dataStamp-keyed fetch while the write was still in flight, so they read back the old
            // server value and the star flipped itself off. Rollback needs no bump — nothing changed.
            do { try await (v ? getClient().star(cur.id, type: "song") : getClient().unstar(cur.id, type: "song")); m.bumpData() }
            catch { m.setQueueStar(cur.id, !v); m.showToast("Couldn't update favorite") } // roll back — the UI must not lie about server state
        }
    }

    /// Same optimistic-with-rollback shape as toggleStar — m.setRating alone never reached the server.
    private func setRating(_ n: Int) {
        guard let cur = m.npTrack else { return }
        let old = m.rating
        m.setRating(n) // tapping the current value clears it
        let v = m.rating
        m.setQueueRating(cur.id, v)
        Task {
            do { try await getClient().setRating(cur.id, rating: v); m.bumpData() } // bump-on-confirm (see toggleStar)
            catch { m.rating = old; m.setQueueRating(cur.id, old); m.showToast("Couldn't update rating") }
        }
    }
}

/// The scrubber row reads m.prog (ticks every 0.5s): as its own view only this row re-renders,
/// not the whole PlayerView — which stays mounted while minimized.
private struct PlayerScrubber: View {
    let np: NP
    let th: Theme
    @State private var scrub: Double?   // in-drag scrubber position (nil = follow playback)
    private var m: AppModel { AppModel.shared }

    var body: some View {
        let P = th.P
        let engDur = np.sec == 0 ? Playback.shared.engine.duration() : 0
        let live = np.sec == 0 && engDur <= 0
        let elapsed = np.sec > 0 ? Int(m.prog * Double(np.sec)) : Int(Playback.shared.engine.currentPosition())
        HStack(spacing: 10) {
            mono(fmt(elapsed), 11, tracking: 0, upper: false).foregroundStyle(th.accentText).frame(width: 38)
            if live {
                // seekFraction() refuses on a live stream: a draggable thumb that snaps back
                // with no feedback is a control that lies
                Capsule().fill(P.track).frame(height: 6).frame(maxWidth: .infinity, minHeight: 34).accessibilityHidden(true)
            } else {
            GeometryReader { geo in
                // `scrub` is the in-drag position: m.prog only moves once the seek lands, so
                // without it the thumb sits still under your finger for the whole drag
                let pos = scrub ?? m.prog
                ZStack(alignment: .leading) {
                    Capsule().fill(P.track).frame(height: 6)
                    Capsule().fill(th.accent).frame(width: geo.size.width * pos, height: 6)
                    Circle().fill(.white).frame(width: 15, height: 15).offset(x: geo.size.width * pos - 7.5).shadow(radius: 4)
                }
                .frame(maxHeight: .infinity) // fill the taller reader so the hit area grows with it
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in scrub = min(1, max(0, g.location.x / geo.size.width)) }
                    .onEnded { g in
                        Playback.shared.seekFrac(min(1, max(0, g.location.x / geo.size.width)))
                        scrub = nil
                    })
            }
            .frame(height: 34) // 15pt of capsule is a miss-prone target for a destructive seek
            .accessibilityElement()
            .accessibilityLabel(Text("Playback position"))
            .accessibilityValue(Text(fmt(elapsed)))
            .accessibilityAdjustableAction { d in
                Playback.shared.seekFrac(min(1, max(0, m.prog + (d == .increment ? 0.05 : -0.05))))
            }
            }
            mono(live ? String(localized: "LIVE") : (np.sec > 0 ? np.dur : fmt(Int(engDur))), 11, tracking: 0, upper: false)
                .foregroundStyle(live ? th.accentText : P.muted).frame(width: 38, alignment: .trailing)
        }
    }
}

/// Lyrics read m.prog for the active line: as their own view only they re-render on the 0.5s
/// tick, not PlayerView.
private struct LyricsPane: View {
    let lyrics: [DataStore.LyricLine]
    let synced: Bool
    let loading: Bool
    let th: Theme
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var m: AppModel { AppModel.shared }

    var body: some View {
        let curMs = m.prog * Double(nowPlaying(m).sec) * 1000
        let activeIdx: Int = synced ? lyrics.lastIndex(where: { $0.time >= 0 && Double($0.time) <= curMs }) ?? -1 : -1
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if lyrics.isEmpty { mono(loading ? "loading lyrics…" : "no lyrics", 11, tracking: 1).foregroundStyle(th.P.dim) }
                    ForEach(Array(lyrics.enumerated()), id: \.offset) { i, l in
                        // desktop reads at arm's length — bigger box + line size in the wide shell.
                        // the active line sweeps word by word when the server sent karaoke cues
                        (i == activeIdx && !l.cues.isEmpty ? karaoke(l, curMs, th) : Text(l.text).foregroundStyle(i == activeIdx ? th.accentText : th.P.muted))
                            .dataFont(isWideLayout ? 24 : 19).opacity(i == activeIdx ? 1 : 0.5).id(i)
                    }
                }.padding(.horizontal, 4).padding(.top, 28)
            }
            .frame(height: height)
            .onChange(of: activeIdx) { _, idx in if synced, idx >= 0 { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(idx, anchor: .center) } } }
        }
    }

    /// songLyrics v2 karaoke: colour the words of the active line that have already been sung.
    /// Cue offsets are UTF-8 BYTE positions into the line, so the slicing runs over the utf8 view —
    /// a Character-index walk would land mid-glyph on anything non-ASCII.
    private func karaoke(_ l: DataStore.LyricLine, _ ms: Double, _ th: Theme) -> Text {
        let b = Array(l.text.utf8)
        func seg(_ lo: Int, _ hi: Int) -> String {
            guard lo >= 0, hi <= b.count, lo < hi else { return "" }
            return String(decoding: b[lo..<hi], as: UTF8.self)
        }
        var out = AttributedString(), cursor = 0
        func append(_ lo: Int, _ hi: Int, _ color: Color) {
            guard !seg(lo, hi).isEmpty else { return }
            var run = AttributedString(seg(lo, hi)); run.foregroundColor = color; out += run
        }
        for c in l.cues.sorted(by: { ($0.byteStart ?? 0) < ($1.byteStart ?? 0) }) {
            let s = c.byteStart ?? cursor, e = c.byteEnd ?? s
            append(cursor, s, th.P.muted)   // spaces/punctuation between cues
            append(s, e, Double(c.start ?? 0) <= ms ? th.accentText : th.P.muted)
            cursor = max(cursor, e)
        }
        append(cursor, b.count, th.P.muted)
        return Text(out)
    }
}

struct QueueView: View {
    private var m: AppModel { AppModel.shared }
    @State private var confirmClear = false   // Clear is irreversible (autoplay may have built the list)
    var body: some View {
        let th = m.theme0; let P = th.P
        let np = nowPlaying(m)
        let base = m.queueIndex + 1                       // Up Next row 0 == m.queue[base]
        let upNext = Array(m.queue.dropFirst(base))
        VStack(spacing: 0) {
            HStack {
                Button { m.closeQueue() } label: { Text("‹").dataFont(20).foregroundStyle(P.btnIcon).frame(width: 40, height: 34).background(RoundedRectangle(cornerRadius: 3).fill(P.btn)).teHit() }.buttonStyle(.plain).accessibilityLabel(Text("Close queue"))
                Spacer(); mono("Up Next", 10, tracking: 2).foregroundStyle(P.ink); Spacer()
                // clearing the queue off a ~40×11pt muted label is a near-miss away from the title —
                // two-tap confirm, disarmed on a timer like Settings' iCloud delete
                Button {
                    if confirmClear { Playback.shared.clearUpNext(); confirmClear = false }
                    else { confirmClear = true; Task { try? await Task.sleep(for: .seconds(3)); confirmClear = false } }
                } label: {
                    mono(confirmClear ? String(localized: "Clear · sure?") : String(localized: "Clear"), 9, tracking: 1).foregroundStyle(th.danger)
                        .padding(.horizontal, 10).frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 14)

            // a List (not the old ScrollView/VStack) so Up Next gets real onMove/onDelete —
            // rows keep the TE look via cleared insets/separators/backgrounds
            List {
                VStack(alignment: .leading, spacing: 0) {
                    mono("Now", 9, tracking: 2).foregroundStyle(P.dim).padding(.bottom, 9)
                    HStack(spacing: 14) {
                        Art(color: np.color, coverArt: np.coverArt, size: 42, radius: 3)
                        VStack(alignment: .leading) { Text(np.title).dataFont(15).foregroundStyle(P.ink).lineLimit(1); mono(np.artist, 10, tracking: 0, upper: false, verbatim: true).foregroundStyle(th.accentText) }
                        Spacer(); EqBars(accent: th.accent, playing: m.playing)
                    }
                    .padding(.vertical, 11).padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 4).fill(th.accent.opacity(0.12))).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.accent.opacity(0.3), lineWidth: 1)).padding(.bottom, 18)
                    mono(String(localized: "Queue · \(upNext.count) tracks"), 9, tracking: 2).foregroundStyle(P.dim).padding(.bottom, 9)
                }.qRow()

                // identity is the POSITION, not the track id — the same song can sit in the queue twice
                ForEach(Array(upNext.enumerated()), id: \.offset) { off, t in
                    let i = off + base
                    Button { Playback.shared.jumpTo(i) } label: {
                        HStack(spacing: 14) {
                            mono(String(format: "%02d", i + 1), 11, tracking: 0, upper: false).foregroundStyle(P.dim).frame(width: 20)
                            Art(color: t.color, coverArt: t.coverArt, size: 38, radius: 3)
                            VStack(alignment: .leading) { Text(t.title).dataFont(14).foregroundStyle(P.ink).lineLimit(1); mono(t.artist, 10, tracking: 0, upper: false, verbatim: true).foregroundStyle(P.muted) }
                            Spacer(minLength: 6)
                            Icon(name: "list", size: 13, color: P.dim).accessibilityHidden(true) // press-and-drag to reorder
                            Button { Playback.shared.removeFromQueue(at: IndexSet(integer: i)) } label: {
                                Text("✕").dataFont(13).foregroundStyle(P.dim).frame(width: 44, height: 38).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(Text("Remove from queue"))
                        }.padding(.vertical, 10).overlay(alignment: .bottom) { P.hair.frame(height: 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .contextMenu { // the track menu was unreachable from the queue on every surface
                        Button("Play next") { moveNext(i) }
                        if i > base { Button("Move up") { move(i, by: -1) } }
                        if i < m.queue.count - 1 { Button("Move down") { move(i, by: 1) } }
                        Button("Remove") { Playback.shared.removeFromQueue(at: IndexSet(integer: i)) }
                        Button("More…") { m.openTrackMenu(t) }
                    }
                    // the platform's row gestures; they replace onDelete's swipe on this row (edit mode keeps it)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { Playback.shared.removeFromQueue(at: IndexSet(integer: i)) } label: { Label("Remove", systemImage: "trash") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { moveNext(i) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }.tint(th.accent)
                    }
                    // drag-to-reorder has no VoiceOver path
                    .accessibilityActions {
                        if i > base { Button("Move up") { move(i, by: -1) } }
                        if i < m.queue.count - 1 { Button("Move down") { move(i, by: 1) } }
                    }
                    .qRow()
                }
                // rows are offset by `base`: the ForEach never shows the playing track or anything before it
                .onMove { src, dst in Playback.shared.moveInQueue(from: IndexSet(src.map { $0 + base }), to: dst + base) }
                .onDelete { idx in Playback.shared.removeFromQueue(at: IndexSet(idx.map { $0 + base })) }

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) { Text("AutoPlay").dataFont(14).foregroundStyle(P.ink); mono("when the queue ends, keep playing similar songs", 9, tracking: 0.5, upper: false).foregroundStyle(P.muted) }
                    Spacer()
                    TEToggle(value: m.autoplay, trackOff: th.trackOff, accent: th.accent, label: "AutoPlay") { m.toggleAutoplay() }
                }.padding(.vertical, 16).padding(.top, 18).overlay(alignment: .top) { P.hair.frame(height: 1) }
                    .padding(.bottom, 30).qRow()
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1) // the header/footer rows are their own height
        }
        .frame(maxWidth: UI_MAX_WIDTH) // keep the phone column on iPad now the shell is full-width
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(P.bg.ignoresSafeArea())
    }

    /// "Play next" is a move to the front of Up Next — moveInQueue re-arms gapless and re-syncs
    /// the jukebox for us.
    private func moveNext(_ i: Int) { Playback.shared.moveInQueue(from: IndexSet(integer: i), to: m.queueIndex + 1) }
    /// one step; toOffset is pre-removal (List.onMove semantics), hence +2 to go down one
    private func move(_ i: Int, by d: Int) { Playback.shared.moveInQueue(from: IndexSet(integer: i), to: d < 0 ? i - 1 : i + 2) }
}

private extension View {
    /// TE rows inside a List: the sheet's own 22pt gutter, no separator, no cell background.
    func qRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
            .listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}

struct EqBars: View {
    let accent: Color
    var playing = true // paused: dancing bars claimed audio was running
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion // a static mid-height chord instead of the bounce
    var body: some View {
        let go = on && playing && !reduceMotion
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(accent).frame(width: 3, height: 18)
                    .scaleEffect(y: reduceMotion && playing ? [0.6, 1, 0.45][i] : (go ? 1 : 0.3), anchor: .bottom)
                    .animation(.easeInOut(duration: 0.3 + Double(i) * 0.09).repeatForever(autoreverses: true), value: go)
            }
        }.frame(height: 18).onAppear { on = true }.accessibilityHidden(true) // three unlabeled decorative rects
    }
}

/// VoiceOver value for the repeat key — shared with the desktop bar
func repeatValue(_ r: RepeatMode) -> Text {
    switch r { case .off: Text("off"); case .all: Text("all"); case .one: Text("one") }
}

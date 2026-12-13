import SwiftUI

// Now Playing rebuilt to mirror the iPhone player (Sources/Screens/Player.swift): art (or an
// immersive floor-to-ceiling lyrics view), title row, scrubber, transport with the EXACT iPhone
// glyphs (ported Icon component — no SF Symbols), then a minimal plain-glyph action row.
// Queue/autoplay/sleep/EQ/signal/options live behind their glyphs instead of stacked panel rows.

/// JetBrains Mono at a size — every text in the player speaks TE mono.
func tvMono(_ size: CGFloat) -> Font { .custom("JetBrainsMono-Regular", size: size) }

struct NowPlayingScreen: View {
    @Environment(TVPlayer.self) private var player
    // argument-domain hooks ("-uiTestLyrics 1", "-uiTestQueue 1", "-uiTestSheet eq|signal|sleep|menu"):
    // the simulator takes no remote key events, so tooling forces these surfaces at launch
    @State private var showLyrics = uiTestFlag("uiTestLyrics")
    @State private var showQueue = uiTestFlag("uiTestQueue")
    @State private var showEq = uiTestString("uiTestSheet") == "eq"
    @State private var showSignal = uiTestString("uiTestSheet") == "signal"
    @State private var showSleep = uiTestString("uiTestSheet") == "sleep"
    @State private var showMenu = uiTestString("uiTestSheet") == "menu"
    // options-sheet jumps: the sheet dismisses, then these push (same pattern as SearchView's autoArtist)
    @State private var goAlbum: (id: String, title: String)?
    @State private var goArtist: ArtistDTO?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Reduce Motion: art/lyrics crossfade in place, no scale
        let swap: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98))
        Group {
            if let t = player.current {
                HStack(spacing: 60) {
                    // left region: art or floor-to-ceiling lyrics — fixed split, no layout jump
                    ZStack {
                        if showLyrics {
                            TVLyricsImmersive(trackId: t.id, artist: t.artist ?? "", title: t.title)
                                .transition(swap)
                        } else {
                            TVArt(coverArt: t.coverArt, px: 1200) // 560pt on a 4K (@2x) TV ≈ 1120px
                                .frame(width: 560, height: 560)
                                .overlay(Rectangle().stroke(TE.hair, lineWidth: 1))
                                .transition(swap)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(.easeInOut(duration: 0.22), value: showLyrics)

                    VStack(alignment: .leading, spacing: 22) {
                        Text(t.title)
                            .font(.system(size: 32)).foregroundStyle(TE.ink).lineLimit(2)
                        Text((t.artist ?? "") + (t.album.map { " — \($0)" } ?? ""))
                            .font(tvMono(24)).foregroundStyle(TE.muted).lineLimit(1)
                        TVScrubber()
                        transport
                        actions(t)
                        if TVPrefs.shared.showRatings { rating(t) }
                    }
                    .frame(width: 640, alignment: .leading)
                    .padding(.trailing, 40)
                }
            } else if let rt = player.radioTitle {
                radio(rt)
            } else {
                VStack(spacing: 16) {
                    TVArt(coverArt: nil).frame(width: 160).accessibilityHidden(true)
                    Text("Nothing playing").font(tvMono(28)).foregroundStyle(TE.ink)
                    Text("Pick something in Library").font(tvMono(22)).foregroundStyle(TE.muted)
                    // Top Shelf deep link that couldn't fetch its album lands here with nothing to show
                    if player.loadFailed {
                        Text("Couldn't load").font(tvMono(22)).foregroundStyle(TE.danger)
                    }
                }
            }
        }
        .teScreen()
        .navigationDestination(isPresented: $showQueue) { QueueView() }
        // .fullScreenCover, not .sheet: the tvOS sheet card clipped the flat TE panels.
        // Clear presentation background → our own scrim + centered panel render unclipped.
        .fullScreenCover(isPresented: $showEq) { TVEqSheet().presentationBackground(.clear) }
        .fullScreenCover(isPresented: $showSignal) {
            TVSignalSheet(onEq: { showSignal = false; showEq = true }).presentationBackground(.clear)
        }
        .fullScreenCover(isPresented: $showSleep) { TVSleepSheet().presentationBackground(.clear) }
        .fullScreenCover(isPresented: $showMenu) {
            TVTrackMenuSheet(onGoAlbum: { goAlbum = ($0, $1) }, onGoArtist: openArtist).presentationBackground(.clear)
        }
        .navigationDestination(isPresented: Binding(get: { goAlbum != nil }, set: { if !$0 { goAlbum = nil } })) {
            if let goAlbum { TrackList(source: .album(goAlbum.id), title: goAlbum.title) }
        }
        .navigationDestination(isPresented: Binding(get: { goArtist != nil }, set: { if !$0 { goArtist = nil } })) {
            if let goArtist { TVArtistView(artist: goArtist) }
        }
    }

    /// the track only carries an artist id — TVArtistView renders its hero from the DTO, so fetch one
    private func openArtist(_ id: String) {
        Task {
            guard let a = try? await getClient().getArtist(id) else { return }
            goArtist = ArtistDTO(id: a.id, name: a.name, coverArt: a.coverArt, starred: a.starred)
        }
    }

    // MARK: transport — the iPhone's glyphs, TE keys

    private var transport: some View {
        HStack(spacing: 16) {
            transportSide("shuffle", active: player.shuffle) { player.toggleShuffle() }
            transportKey("prev") { player.prev() }
            Button { player.toggle() } label: {
                Icon(name: player.playing ? "pause" : "play", size: 30, color: TE.onAccent)
                    .frame(width: 140, height: 76)
            }
            .buttonStyle(TEAccentButtonStyle())
            .accessibilityLabel(iconLabel(player.playing ? "pause" : "play"))
            transportKey("next") { player.next() }
            ZStack { // the phone's repeat-one badge: tiny mono "1" above the glyph
                transportSide("repeat", active: player.repeatMode != .off) { player.cycleRepeat() }
                if player.repeatMode == .one {
                    Text(verbatim: "1").font(tvMono(22)).foregroundStyle(TE.accentText).offset(y: -26)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    // glyph-only keys: VoiceOver has no Text to derive a name from without the label
    private func transportKey(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(name: icon, size: 26, color: TE.ink).frame(width: 104, height: 76)
        }
        .buttonStyle(TEButtonStyle())
        .accessibilityLabel(iconLabel(icon))
    }

    /// the phone's transportSide (Player.swift): smaller key, accent when active
    private func transportSide(_ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(name: icon, size: 22, color: active ? TE.accentText : TE.muted).frame(width: 82, height: 76)
        }
        .buttonStyle(TEButtonStyle())
        .accessibilityLabel(iconLabel(icon))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: action row — minimal plain glyphs like the phone (ARC-style, no chips)

    private func actions(_ t: SongDTO) -> some View {
        HStack(spacing: 8) {
            if TVPrefs.shared.showRatings { actionBtn("star", active: t.starred != nil, filled: t.starred != nil) { player.toggleStar() } }
            actionBtn("lyrics", active: showLyrics) { showLyrics.toggle() }
            actionBtn("sleep", active: player.sleepMinutes != 0) { showSleep = true } // -1 = end of track
            actionBtn("list", active: false) { showQueue = true }
            actionBtn("airplay", active: false) { showSignal = true }
            actionBtn("eq", active: player.eqEnabled) { showEq = true }
            actionBtn("menuDots", active: false) { showMenu = true }
        }
    }

    private func actionBtn(_ icon: String, active: Bool, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(name: icon, size: 26, color: active ? TE.accentText : TE.muted, filled: filled)
                .frame(width: 76, height: 56)
        }
        .buttonStyle(TEButtonStyle(filled: false))
        .accessibilityLabel(iconLabel(icon))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// phone Player 5-dot rating: flat squares, accent when at/below the rating; picking the
    /// current value clears it (TVPlayer.setRating, optimistic with rollback)
    private func rating(_ t: SongDTO) -> some View {
        let r = t.userRating ?? 0
        return HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { n in
                Button { player.setRating(n) } label: {
                    RoundedRectangle(cornerRadius: 2).fill(n <= r ? TE.accent : TE.hair)
                        .frame(width: 16, height: 16).frame(width: 56, height: 48)
                }
                .buttonStyle(TEButtonStyle(filled: false))
                .accessibilityLabel(Text("Rate \(n)"))
                .accessibilityAddTraits(n <= r ? .isSelected : [])
            }
        }
        .focusSection()
    }

    private func radio(_ rt: String) -> some View {
        VStack(spacing: 24) {
            Icon(name: "radioBig", size: 64, color: TE.accentText).accessibilityHidden(true)
            Text(rt).font(.system(size: 32)).foregroundStyle(TE.ink).lineLimit(2)
            Text("Radio").font(tvMono(22)).textCase(.uppercase).foregroundStyle(TE.muted)
            // a dead station otherwise looks identical to a live one (the play key just retries)
            if player.loadFailed {
                Text("Couldn't load").font(tvMono(22)).foregroundStyle(TE.danger)
            }
            Button { player.toggle() } label: {
                Icon(name: player.playing ? "pause" : "play", size: 30, color: TE.onAccent)
                    .frame(width: 150, height: 76)
            }
            .buttonStyle(TEAccentButtonStyle())
            .accessibilityLabel(iconLabel(player.playing ? "pause" : "play"))
            .padding(.top, 16)
        }
    }
}

// MARK: - scrubber (click = seek mode, ◀ ▶ = ±10s, click/menu = done)
// A permanently attached onMoveCommand would swallow every direction and trap focus on the bar,
// hence the two-state dance: idle = plain focusable row, seeking = arrows seek.

private struct TVScrubber: View {
    @Environment(TVPlayer.self) private var player
    @State private var seeking = false
    @FocusState private var focused: Bool

    var body: some View {
        let d = Double(player.current?.duration ?? 0)
        let bar = Button { if d > 0 { seeking.toggle() } } label: {
            VStack(spacing: 10) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(TE.hair)
                        Rectangle().fill(TE.accent)
                            .frame(width: d > 0 ? g.size.width * min(player.elapsed / d, 1) : 0)
                    }
                }
                .frame(height: seeking ? 8 : 4)
                HStack {
                    Text(mmss(player.elapsed))
                    Spacer()
                    // the hint used to appear only after you had already found the gesture.
                    // Typed LocalizedStringKey: a ternary of literals is a String — Text(String)
                    // renders verbatim and never reaches the .strings tables.
                    Text(hint(d)); Spacer()
                    Text(mmss(d))
                }
                .font(tvMono(22)).foregroundStyle(seeking ? TE.accentText : TE.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.0))
        .focused($focused)

        Group {
            if seeking {
                bar
                    .onMoveCommand { dir in
                        switch dir {
                        case .left: player.seek(player.elapsed - 10)
                        case .right: player.seek(player.elapsed + 10)
                        default: seeking = false
                        }
                    }
                    .onExitCommand { seeking = false }
            } else {
                bar
            }
        }
        .onChange(of: seeking) { _, _ in focused = true } // the branch swap must not drop focus
    }

    private func hint(_ d: Double) -> LocalizedStringKey {
        if player.loadFailed { return "Couldn't load" }
        if seeking { return "◀ ▶ ±10s" }
        return d > 0 ? "click to seek" : ""
    }
}

// MARK: - lyrics (same endpoints/parsing as the iPhone's DataStore.lyrics)

struct TVLyricLine: Identifiable { let id = UUID(); let time: Int; let text: String }

/// OpenSubsonic synced lyrics first (classic servers error there — must not kill the fallback),
/// then plain getLyrics split into lines.
private func fetchLyrics(songId: String, artist: String, title: String) async -> (synced: Bool, lines: [TVLyricLine]) {
    guard let c = try? getClient() else { return (false, []) }
    if !songId.isEmpty, let s = try? await c.getLyricsBySongId(songId), !s.lines.isEmpty {
        return (s.synced, s.lines.map { TVLyricLine(time: $0.time, text: $0.text) })
    }
    let plain = (try? await c.getLyrics(artist, title)) ?? []
    return (false, plain.filter { !$0.isEmpty }.map { TVLyricLine(time: -1, text: $0) })
}

// MARK: - immersive lyrics: no box, no panel — large type directly on TE.bg, floor to ceiling.
// Synced: big active line (accent square marker), neighbors dim with distance, auto-centered.
// Plain: large focus-walkable text (a tvOS ScrollView only scrolls via focus).
// A hairline rail on the left edge carries an accent segment tracking playback progress.

struct TVLyricsImmersive: View {
    let trackId: String
    let artist: String
    let title: String
    @Environment(TVPlayer.self) private var player
    @State private var lines: [TVLyricLine] = []
    @State private var synced = false
    @State private var loading = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                progressRail(g.size.height)
                if lines.isEmpty {
                    Text(loading ? "loading lyrics…" : "no lyrics")
                        .font(tvMono(28)).foregroundStyle(TE.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if synced {
                    syncedLyrics(height: g.size.height)
                } else {
                    plainLyrics
                }
            }
        }
        .task(id: trackId) {
            lines = []; synced = false; loading = true // stale lyrics must not survive a track change
            var r = await fetchLyrics(songId: trackId, artist: artist, title: title)
            // "-uiTestLyricsSynced 1": synthesize timestamps over plain lyrics so tooling can
            // screenshot the synced rendering against servers that only carry unsynced lyrics
            if uiTestFlag("uiTestLyricsSynced"), !r.synced, !r.lines.isEmpty {
                r = (true, r.lines.enumerated().map { TVLyricLine(time: $0.offset * 3000, text: $0.element.text) })
            }
            lines = r.lines; synced = r.synced; loading = false
        }
    }

    private var activeIdx: Int {
        guard synced else { return -1 }
        let ms = player.elapsed * 1000
        return lines.lastIndex(where: { $0.time >= 0 && Double($0.time) <= ms }) ?? -1
    }

    private func syncedLyrics(height: CGFloat) -> some View {
        // once per render: each line used to rescan all lines for it (twice, with fade) every tick
        let active = activeIdx
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 34) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { i, l in
                        lyricLine(l.text, index: i, activeIdx: active)
                    }
                }
                .padding(.leading, 56).padding(.trailing, 32)
                .padding(.vertical, height / 2) // first/last lines can still center
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollClipDisabled()
            .onChange(of: active) { _, idx in
                guard idx >= 0 else { return }
                if reduceMotion { proxy.scrollTo(idx, anchor: .center) } // jump, no animated scroll
                else { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(idx, anchor: .center) } }
            }
            .onChange(of: lines.count) { _, _ in // fresh fetch mid-song → snap to the live line
                if active >= 0 { proxy.scrollTo(active, anchor: .center) }
            }
        }
    }

    /// 40pt active line in ink with an accent square; neighbors scale to 0.75 (≈30pt) and fade
    /// with distance. scaleEffect (not a font swap) keeps layout stable and animates smoothly.
    private func lyricLine(_ text: String, index i: Int, activeIdx: Int) -> some View {
        let active = i == activeIdx
        return HStack(alignment: .firstTextBaseline, spacing: 26) {
            Rectangle().fill(TE.accent).frame(width: 16, height: 16)
                .opacity(active ? 1 : 0)
            Text(text)
                .font(.system(size: 40))
                .foregroundStyle(active ? TE.ink : TE.muted)
                .fixedSize(horizontal: false, vertical: true)
                .scaleEffect(active || reduceMotion ? 1 : 0.75, anchor: .leading) // Reduce Motion: opacity only
                .opacity(active ? 1 : fade(i, activeIdx))
        }
        .id(i)
        .animation(.easeInOut(duration: 0.25), value: activeIdx)
    }

    private func fade(_ i: Int, _ activeIdx: Int) -> Double {
        let ref = activeIdx < 0 ? 0 : activeIdx
        return max(0.2, 0.7 - 0.12 * Double(abs(i - ref)))
    }

    private var plainLyrics: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { _, l in
                    Button {} label: {
                        Text(l.text).font(.system(size: 30)).foregroundStyle(TE.ink.opacity(0.85))
                            .lineSpacing(10)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                    }
                    .buttonStyle(TEButtonStyle(filled: false, scale: 1.0))
                    .accessibilityRemoveTraits(.isButton) // focusable only so the list scrolls; nothing to press
                }
            }
            .padding(.leading, 44).padding(.trailing, 32).padding(.vertical, 56)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func progressRail(_ h: CGFloat) -> some View {
        let d = Double(player.current?.duration ?? 0)
        let frac = d > 0 ? min(player.elapsed / d, 1) : 0
        let seg: CGFloat = 110
        return ZStack(alignment: .top) {
            Rectangle().fill(TE.hair).frame(width: 2)
            Rectangle().fill(TE.accent).frame(width: 2, height: seg)
                .offset(y: CGFloat(frac) * max(h - seg, 0))
        }
        .frame(width: 2)
        .animation(reduceMotion ? nil : .linear(duration: 0.4), value: frac)
    }
}

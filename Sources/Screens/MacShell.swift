import SwiftUI
import UIKit

// Desktop shell for Mac Catalyst and wide iPad windows (see isWideLayout) — TE-flat sidebar +
// wide content pane + full-width player bar.
// The phone screens are reused untouched; this file only re-hosts them. Mirrors Main.swift's
// wiring: same detail routing, player/queue overlay, sheets, toast, scroll-edge fade,
// over-pull refresh. The phone TabBar/MiniPlayer never mount here — the sidebar and the
// bottom bar replace them.

private let SIDEBAR_W: CGFloat = 220
/// list/form column cap in the wide pane (grids keep the full width)
private let LIST_MAX_W: CGFloat = 1100

struct MacShellView: View {
    private var m: AppModel { AppModel.shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion // player/queue crossfade instead of sliding
    @State private var playerDrag: CGFloat = 0
    @State private var queueDrag: CGFloat = 0

    var body: some View {
        let th = m.theme0
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                MacSidebar()
                // up through the hidden titlebar too, or the divider stops short of the window edge
                th.T.hair.frame(width: 1).ignoresSafeArea(.container, edges: .top)
                MacContentPane()
            }
            OfflineBar()
            if m.started { MacPlayerBar() }
        }
        .background(th.T.screenBg.ignoresSafeArea())
        // player + queue overlay — same wiring as MainView. Swipe-down dismiss on touch iPad only
        // (on the Mac the chevron / back chip / Esc close it). A matching backdrop sits behind the
        // width-capped QueueView so it still reads full-screen.
        .overlay {
            GeometryReader { geo in
                let off = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
                ZStack {
                    if m.started || m.showPlayer {
                        PlayerView(wide: true)
                            .offset(y: (m.showPlayer || reduceMotion ? 0 : off) + playerDrag)
                            .opacity(reduceMotion && !m.showPlayer ? 0 : 1)
                            .allowsHitTesting(m.showPlayer)
                            .accessibilityHidden(!m.showPlayer)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                            .gesture(dismissDrag($playerDrag, active: m.showPlayer && !m.showQueue) { m.closeOverlay() }, including: isMacIdiom ? .subviews : .all)
                    }
                    if m.showQueue {
                        ZStack { th.P.bg.ignoresSafeArea(); QueueView().frame(maxWidth: 560) }
                            .offset(y: queueDrag)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                            .gesture(dismissDrag($queueDrag, active: m.showQueue) { m.closeQueue() }, including: isMacIdiom ? .subviews : .all)
                    }
                }
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0), value: m.showPlayer)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0), value: m.started)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0), value: m.showQueue)
            }
            .ignoresSafeArea(.keyboard)
        }
        .overlay { SheetsView() }
        .onChange(of: m.path) { if !m.path.isEmpty { hideKeyboard() } }
        .onChange(of: m.showPlayer) { if m.showPlayer { hideKeyboard() } }
        .overlay {
            // 120 is the player bar's height — it only mounts once something has played
            if m.toast != "" { VStack { Spacer(); ToastView(message: m.toast).padding(.bottom, m.started ? 120 : 32) }.allowsHitTesting(false) }
        }
        // Esc closes the topmost overlay — the chevron / back chip were the only way out on desktop
        .background {
            Button { if !m.closeTopSheet() { if m.showQueue { m.closeQueue() } else if m.showPlayer { m.closeOverlay() } else if !m.path.isEmpty { m.goBack() } } }
                label: { Color.clear.frame(width: 0, height: 0) }
                .keyboardShortcut(.escape, modifiers: []).accessibilityHidden(true)
        }
        // same ceiling as the phone shell: the dense TE rows break past accessibility1
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        #if targetEnvironment(macCatalyst)
        .onAppear {
            // Catalyst ignores SwiftUI min frames for window resizing — clamp the scene itself. (A
            // SwiftUI min frame only laid the shell out taller than a minimum window's content
            // area, below the titlebar, and cut the player bar off at the bottom.)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            scene?.sizeRestrictions?.minimumSize = CGSize(width: 900, height: 600)
            // the native titlebar drew its own lighter strip, the window title and a hairline across
            // the top of the TE chrome — hide all three so the sidebar and pane run to the window edge
            scene?.titlebar?.titleVisibility = .hidden
            scene?.titlebar?.toolbar = nil
            scene?.titlebar?.separatorStyle = .none
        }
        #endif
    }
}

// ---- sidebar ----

private struct MacSidebar: View {
    private var m: AppModel { AppModel.shared }
    @ScaledMetric(relativeTo: .body) private var glyph: CGFloat = 14 // follows Dynamic Type like the labels beside it
    // same sections + glyphs as the phone TabBar (labels already in the localization tables)
    private let items: [(Tab, String, String)] = [
        (.discover, "Home", "sparkles"), (.library, "Library", "square.grid.2x2.fill"),
        (.search, "Search", "magnifyingglass"), (.playlists, "Lists", "music.note.list"),
        (.settings, "Settings", "gearshape.fill")]

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                mono(m.server?.name ?? String(localized: "music"), 9, tracking: 3, verbatim: true).foregroundStyle(th.accentText).lineLimit(1)
                displayText("armpit", 27).foregroundStyle(th.T.ink)
            }
            .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 24)

            ForEach(items, id: \.0) { t in
                let on = m.tab == t.0
                // clicking the active section at its root scrolls to top, like re-tapping a phone tab
                Button { if on && m.path.isEmpty { m.scrollTop += 1 } else { m.setTab(t.0) } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: t.2).font(.system(size: glyph, weight: .medium))
                            .foregroundStyle(on ? th.accentText : th.T.muted).frame(width: 20)
                        mono(t.1, 10, tracking: 2).foregroundStyle(on ? th.accentText : th.T.muted)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent.opacity(m.isDark ? 0.16 : 0.10) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverTint(th.accent) // pointer shell: nothing read as clickable until it was clicked
                .accessibilityAddTraits(on ? [.isSelected] : []) // active section was colour alone
                .padding(.horizontal, 10).padding(.vertical, 1)
            }
            Spacer()
        }
        .frame(width: SIDEBAR_W)
        .background(th.T.screenBg)
    }
}

// ---- content pane (tab root + pushed detail, same stack as MainView) ----

private struct MacContentPane: View {
    @Bindable private var m = AppModel.shared   // @Bindable only for $m.path

    var body: some View {
        // the column is the pane's own width minus its margins. A GeometryReader that never reads
        // its proxy is not re-run on resize: the column kept the width it had at launch (or full
        // screen) and pushed the whole shell — grid, player bar, player — past a smaller window.
        GeometryReader { geo in
            let w = max(0, geo.size.width - 80)
            // same shared stack the phone uses; the sidebar replaces the tab bar, Esc replaces the swipe
            NavigationStack(path: $m.path) {
                // Settings/Stats have nothing remote to refresh — the over-pull toast read like a glitch there
                // tile grids use the full pane; lists and forms cap so rows don't run 2000pt wide full screen
                MacPane(width: tabIsGrid ? w : min(w, LIST_MAX_W), refreshable: m.tab != .settings) { tabContent() }
                    .id(m.tab) // a fresh scroll view per tab: the next tab opened at the old one's offset
                    .background(PopGestureShim())          // iPad: edge-swipe back under the hidden bar
                    .toolbar(.hidden, for: .navigationBar) // the desktop chrome is the sidebar, not a bar
                    .navigationDestination(for: Route.self) { r in
                        MacPane(width: Self.isGrid(r) ? w : min(w, LIST_MAX_W), refreshable: r != .stats && r != .downloads) { detailScreen(r) }
                            .toolbar(.hidden, for: .navigationBar)
                    }
            }
        }
    }

    /// Library is a grid only on its tile sub-tabs; songs/artists/radio/downloads/favorites are rows
    private var tabIsGrid: Bool {
        switch m.tab {
        case .discover: true
        case .library: !m.toggles.offline && [.albums, .genres, .podcasts].contains(m.libTab)
        default: false
        }
    }

    private static func isGrid(_ r: Route) -> Bool {
        switch r { case .artist, .genre: true; default: false }
    }

    @ViewBuilder private func tabContent() -> some View {
        switch m.tab {
        case .discover: DiscoverView()
        case .search: SearchView()
        case .playlists: ListsView()
        case .settings: SettingsView()
        default: LibraryView()
        }
    }
}

/// One scrolling layer: screen background + width-pinned content + scroll-edge fade +
/// over-pull refresh (same thresholds as the phone shell; fires on trackpad elastic scroll).
private struct MacPane<Content: View>: View {
    let width: CGFloat
    var refreshable = true
    @ViewBuilder var content: () -> Content
    private var m: AppModel { AppModel.shared }
    @State private var scrolled = false
    @State private var refreshing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let th = m.theme0
        ZStack {
            th.T.screenBg.ignoresSafeArea() // iPad: the stack's white showed in the status bar / home indicator strips
            ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Color.clear.frame(width: 0, height: 0).id("top") // sidebar re-click target (see MainView)
                    content()
                        .padding(.top, 28)
                        .padding(.bottom, 48)
                        .frame(width: width)
                        .frame(maxWidth: .infinity) // center the pinned column in the pane
                }
            }
            // the system's own scroll-edge effect under the (hidden) titlebar lit a strip across the
            // top of the pane whenever the window lost focus — the TE ScrollEdgeBlur below owns that edge
            .scrollEdgeEffectHidden(true, for: .top)
            .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                let s = y > 6
                if s != scrolled { scrolled = s }
                if y < -95, !refreshing, refreshable {
                    refreshing = true; m.showToast("Refreshing…")
                    Task { await m.refreshRemote(); refreshing = false }
                }
            }
            // the over-pull is a gesture VoiceOver can't perform
            .accessibilityActions { if refreshable { Button("Refresh") { m.showToast("Refreshing…"); Task { await m.refreshRemote() } } } }
            // only the visible root pane: a pushed detail pane can't receive it (the click pops to root)
            .onChange(of: m.scrollTop) { if m.path.isEmpty { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo("top", anchor: .top) } } }
            }
            VStack { ScrollEdgeBlur(color: th.T.screenBg, top: 0).opacity(scrolled ? 1 : 0); Spacer() }
                .allowsHitTesting(false)
        }
    }
}

// ---- bottom player bar (Spotify-desktop style, TE-flat, inverted PM palette like MiniPlayer) ----

private let LOSSLESS_FMTS: Set<String> = ["flac", "alac", "wav", "aiff", "aif", "ape", "wv", "dsf", "dff"]

/// the only reader of m.prog in the bar: the 0.5s tick re-renders this, not the whole MacPlayerBar
private struct MacBarScrubber: View {
    let np: NP
    let th: Theme
    private var m: AppModel { AppModel.shared }
    @State private var dragFrac: Double?   // in-drag scrubber position (nil = follow playback)
    var body: some View {
        let PM = th.PM
        // overrides (episodes/radio) carry no queue duration — same engine fallback as PlayerView
        let engDur = np.sec == 0 ? Playback.shared.engine.duration() : 0
        let elapsed = np.sec > 0 ? Int(m.prog * Double(np.sec)) : Int(Playback.shared.engine.currentPosition())
        let durLabel = np.sec > 0 ? np.dur : (engDur > 0 ? fmt(Int(engDur)) : String(localized: "LIVE"))
        HStack(spacing: 10) {
            mono(fmt(elapsed), 9.5, tracking: 0, upper: false).foregroundStyle(PM.muted).frame(width: 36, alignment: .trailing)
            GeometryReader { geo in
                // dragFrac tracks the pointer: the fill used to sit still until mouse-up
                let pos = dragFrac ?? max(0, min(1, m.prog))
                ZStack(alignment: .leading) {
                    Capsule().fill(PM.track).frame(height: 4)
                    Capsule().fill(th.accent).frame(width: pos * geo.size.width, height: 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in dragFrac = min(1, max(0, g.location.x / geo.size.width)) }
                    .onEnded { g in Playback.shared.seekFrac(min(1, max(0, g.location.x / geo.size.width))); dragFrac = nil })
            }
            .frame(height: isMacIdiom ? 14 : 34) // touch iPad: a 14pt strip is a miss-prone seek target; the bar stays 4pt
            // the bar's buttons got labels; the seek bar stayed a bare gesture — invisible to VoiceOver
            .accessibilityElement()
            .accessibilityLabel(Text("Playback position"))
            .accessibilityValue(Text("\(fmt(elapsed)) / \(durLabel)"))
            .accessibilityAdjustableAction { d in
                Playback.shared.seekFrac(min(1, max(0, m.prog + (d == .increment ? 0.05 : -0.05))))
            }
            mono(durLabel, 9.5, tracking: 0, upper: false).foregroundStyle(PM.muted).frame(width: 36, alignment: .leading)
        }
    }
}

private struct MacPlayerBar: View {
    private var m: AppModel { AppModel.shared }
    @State private var hoverNP = false     // "click the bar to open the player" was undiscoverable

    var body: some View {
        let th = m.theme0
        let PM = th.PM
        let np = nowPlaying(m)
        let ep = Playback.shared.isEpisode
        HStack(spacing: 12) {
            // left: whole now-playing cluster (artwork + track) opens the full player
            Button { m.openPlayer() } label: {
                HStack(spacing: 12) {
                    Art(color: np.color, coverArt: np.coverArt, size: 46, radius: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(np.title).dataFont(13.5).foregroundStyle(PM.ink).lineLimit(1)
                        // the scrubber freezes while the engine refills — same cue as the mini player
                        mono(m.buffering && m.playing ? String(localized: "Buffering…") : np.artist, 9.5, tracking: 0.5, upper: false, verbatim: true).foregroundStyle(th.accentTextPM).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoverNP = $0 }
            .background(RoundedRectangle(cornerRadius: 3).fill(th.accent.opacity(hoverNP ? 0.10 : 0)).padding(-6))
            .frame(maxWidth: 250, alignment: .leading) // both side clusters give way in a narrow window

            Spacer(minLength: 8)

            // center: transport + click-to-seek scrubber
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    tbtn("shuffle", 14, m.shuffle ? th.accentTextPM : PM.muted, active: m.shuffle) { Playback.shared.toggleShuffle() }
                    // episodes: prev/next skip -15/+30 s (Playback) - say so, like the phone players
                    tbtn(ep ? "gobackward.15" : "prev", 17, PM.btnIcon, label: ep ? "Back 15 seconds" : nil) { Playback.shared.prev() }
                    Button { Playback.shared.toggle() } label: {
                        Icon(name: m.playing ? "pause" : "play", size: 16, color: th.onAccent)
                            .frame(width: isMacIdiom ? 36 : 44, height: isMacIdiom ? 36 : 44) // touch iPad: 44pt floor
                            .background(RoundedRectangle(cornerRadius: 3).fill(th.accent))
                    }.buttonStyle(.plain).accessibilityLabel(m.playing ? Text("Pause") : Text("Play"))
                    tbtn(ep ? "goforward.30" : "next", 17, PM.btnIcon, label: ep ? "Forward 30 seconds" : nil) { Playback.shared.next() }
                    ZStack {
                        tbtn("repeat", 14, m.repeatMode != .off ? th.accentTextPM : PM.muted, active: m.repeatMode != .off) { Playback.shared.cycleRepeat() }
                            .accessibilityValue(repeatValue(m.repeatMode))
                        if m.repeatMode == .one { mono("1", 9, tracking: 0, upper: false).foregroundStyle(th.accentTextPM).offset(x: 9, y: -9).allowsHitTesting(false) }
                    }
                }
                MacBarScrubber(np: np, th: th)
            }
            .frame(maxWidth: 480)

            Spacer(minLength: 8)

            // quick actions — the player's action row (favorite / lyrics / sleep / queue) in the bar
            HStack(spacing: 2) {
                if m.showRatings, m.npTrack != nil {
                    tbtn("star", 15, np.star ? th.accentTextPM : PM.muted, filled: np.star, active: np.star) { toggleStar() }
                }
                if ep { // playback speed lived only in the maximized player
                    let r = m.podcastRate
                    Button { Playback.shared.cyclePodcastRate() } label: {
                        mono(r == r.rounded() ? "\(Int(r))×" : "\(r)×", 11, tracking: 0.5, upper: false)
                            .foregroundStyle(r != 1 ? th.accentTextPM : PM.muted)
                            .frame(minWidth: hit, minHeight: hit).contentShape(Rectangle())
                    }.buttonStyle(.plain).hoverTint(th.accent)
                }
                tbtn("lyrics", 15, m.showLyrics ? th.accentTextPM : PM.muted, active: m.showLyrics) { m.openPlayer(); m.showLyrics = true }
                ZStack {
                    tbtn("sleep", 15, m.sleepMin != 0 ? th.accentTextPM : PM.muted, active: m.sleepMin != 0) { m.showSleep = true } // -1 == end of track, also armed
                    if let until = m.sleepUntil { // minutes left, same badge as the player's action row
                        TimelineView(.periodic(from: .now, by: 60)) { _ in
                            mono("\(max(0, Int(until.timeIntervalSinceNow / 60) + 1))", 9, tracking: 0, upper: false).foregroundStyle(th.accentTextPM).offset(x: 9, y: -9)
                        }.allowsHitTesting(false)
                    }
                }
                tbtn("list", 15, PM.muted) { m.openQueue() }
            }

            // Mac only: on iPad the hardware buttons own volume, and iOS never restores this gain
            if isMacIdiom { VolumeSlider(fill: th.accent, muted: PM.muted, track: PM.track).padding(.leading, 6) }

            // right: signal path (Roon-style) → full chain sheet
            Button { m.showSignal = true } label: {
                let delivered = deliveredFormat(m)
                let lossless = delivered == nil && ((np.fmt?.lowercased()).map { LOSSLESS_FMTS.contains($0) } ?? false)
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    Circle().fill(np.fmt == nil || lossless ? th.accent : PM.muted).frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        mono(signalText(np, delivered), 9.5, tracking: 0.5, upper: false).foregroundStyle(PM.ink).lineLimit(1)
                        mono(m.output == "phone" ? thisDevice : m.output, 9, tracking: 1.5, verbatim: m.output != "phone").foregroundStyle(m.output == "phone" ? PM.muted : th.accentTextPM).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 250, alignment: .trailing)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(PM.bg)
        .overlay(alignment: .top) { PM.hair.frame(height: 1) }
        // clicking ANY dead space on the bar maximizes the player; buttons/scrubber keep priority
        .contentShape(Rectangle())
        .onTapGesture { if m.started { m.openPlayer() } }
    }

    /// pointer: compact 30pt keys; touch iPad: the 44pt floor
    private var hit: CGFloat { isMacIdiom ? 30 : 44 }

    private func tbtn(_ icon: String, _ size: CGFloat, _ color: Color, filled: Bool = false, active: Bool = false, label: LocalizedStringKey? = nil, action: @escaping () -> Void) -> some View {
        // glyph-only: without the label VoiceOver announces the whole player bar as six bare "button"s
        Button(action: action) {
            Group {
                // dotted names are SF Symbols (the episode skip glyphs), the rest house icons
                if icon.contains(".") { Image(systemName: icon).font(.system(size: size - 2, weight: .medium)).foregroundStyle(color) }
                else { Icon(name: icon, size: size, color: color, filled: filled) }
            }.frame(width: hit, height: hit).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverTint(m.theme0.accent)
        .accessibilityLabel(label.map { Text($0) } ?? Text(iconLabel(icon)))
        .accessibilityAddTraits(active ? [.isSelected] : []) // shuffle/repeat/lyrics/sleep state was colour alone
    }

    // same optimistic star flip as PlayerView.toggleStar — roll back on server failure
    private func toggleStar() {
        guard let cur = m.npTrack else { return }
        let v = !cur.star
        m.setQueueStar(cur.id, v)
        Task {
            do { try await (v ? getClient().star(cur.id, type: "song") : getClient().unstar(cur.id, type: "song")); m.bumpData() } // bump-on-confirm (see PlayerView.toggleStar)
            catch { m.setQueueStar(cur.id, !v); m.showToast("Couldn't update favorite") }
        }
    }

    /// "FLAC · 44.1kHz · 1411k" — same shape as the player's signal card; "live stream" for overrides.
    private func signalText(_ np: NP, _ delivered: String?) -> String {
        guard let f = np.fmt else { return String(localized: "live stream") }
        if let delivered { return "\(f.uppercased()) → \(delivered)" }
        var parts = [f.uppercased()]
        if let sr = np.sampleRate { parts.append("\(Double(Int(Double(sr) / 100)) / 10)kHz") }
        if let br = np.bitRate { parts.append("\(br)k") }
        return parts.joined(separator: " · ")
    }
}

/// Pointer hover: the accent at 10% behind a 3pt key, like the bar's now-playing cluster —
/// `.hoverEffect` does nothing on the Mac idiom.
struct HoverTint: ViewModifier {
    let color: Color
    @State private var on = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 3).fill(color.opacity(on ? 0.10 : 0)))
            .onHover { on = $0 }
    }
}
extension View {
    func hoverTint(_ color: Color) -> some View { modifier(HoverTint(color: color)) }
    /// hoverTint on the Mac idiom only (content rows/tiles shared with touch layouts)
    @ViewBuilder func macHover(_ color: Color) -> some View {
        if isMacIdiom { hoverTint(color) } else { self }
    }
}

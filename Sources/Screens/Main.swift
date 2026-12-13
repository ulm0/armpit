import SwiftUI

// Port of src/Main.tsx — shell: tab bar, mini-player, overlay routing, scroll-edge fade, toast.

struct MainView: View {
    @Bindable private var m = AppModel.shared   // @Bindable only for $m.path (the NavigationStack binding)
    @State private var scrolled = false   // local — writing the model from the scroll callback caused an AttributeGraph cycle
    @State private var refreshing = false
    @State private var playerDrag: CGFloat = 0
    @State private var queueDrag: CGFloat = 0
    @Namespace private var heroNS   // album tile → album screen zoom (see heroSource/heroZoom)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion // player/queue crossfade instead of sliding
    // SF Symbols — the hand-drawn tab glyphs (ported SVG paths) read off next to the system ones
    private let tabs: [(Tab, String, String)] = [(.discover, "Home", "sparkles"), (.library, "Library", "square.grid.2x2.fill"), (.search, "Search", "magnifyingglass"), (.playlists, "Lists", "music.note.list"), (.settings, "Settings", "gearshape.fill")]

    var body: some View {
        let th = m.theme0
        ZStack(alignment: .bottom) {
            th.T.screenBg.ignoresSafeArea()

            // one shared stack across tabs (setTab clears it) — detail screens are real pushes, so
            // album → artist → album keeps three live screens and back walks them one at a time
            NavigationStack(path: $m.path) {
            ZStack {
            th.T.screenBg.ignoresSafeArea() // the stack paints system white behind its root otherwise
            ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    // zero-size anchor (no layout effect): re-tapping the active tab jumps to the top
                    Color.clear.frame(width: 0, height: 0).id("top")
                    content()
                        .padding(.top, safeTop)   // content sits below the notch at rest, scrolls under it
                        .padding(.bottom, 120)
                        // pin content to the column width: a vertical ScrollView otherwise adopts an
                        // over-wide child's width and stretches the whole shell (tab bar, mini player).
                        // maxWidth, not an explicit uiWidth: uiWidth is a body-time snapshot of the
                        // window nothing observes, so an iPad resize/split-view change left the column
                        // frozen at the launch width. Not containerRelativeFrame — that resolves to the
                        // WINDOW on iPad and blew the 700pt column back up to full screen.
                        .frame(maxWidth: UI_MAX_WIDTH)
                }
            }
            // observe the raw offset DIRECTLY on the ScrollView (before the wrapping modifiers below,
            // which otherwise detach the observer from the scroll view and it never fires — that was
            // the dead scroll-edge blur). Drives the top blur AND a custom pull-to-refresh.
            // offset + top inset = scroll distance from rest, regardless of whether the system
            // applied an automatic safe-area inset (raw contentOffset rests at -inset on device,
            // which kept `y > 6` from ever firing — the invisible scroll-edge blur)
            .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                let s = y > 6
                if s != scrolled { scrolled = s }
                if y < -95, !refreshing { // firm over-pull past the top → refetch the visible screen
                    refreshing = true; m.showToast("Refreshing…")
                    Task { await m.refreshRemote(); refreshing = false }
                }
            }
            // the over-pull is a gesture VoiceOver can't perform
            .accessibilityAction(named: Text("Refresh")) { m.showToast("Refreshing…"); Task { await m.refreshRemote() } }
            .contentMargins(.top, 0, for: .scrollContent) // cancel auto safe-area inset; our padding owns it
            .scrollDismissesKeyboard(.interactively) // long result lists were unreachable under the search keyboard
            .ignoresSafeArea(.container, edges: .top)      // content slides under the status bar
            .onChange(of: m.scrollTop) { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo("top", anchor: .top) } }
            // one scroll view serves every tab: the next tab opened at the previous one's offset
            .onChange(of: m.tab) { proxy.scrollTo("top", anchor: .top) }
            }

            // always present, opacity-driven → no layout change feeding back into the scroll geometry
            // (DetailPane carries its own copy — this one serves the tab layer beneath)
            VStack { ScrollEdgeBlur(color: th.T.screenBg, top: safeTop).opacity(scrolled ? 1 : 0); Spacer() }
                .ignoresSafeArea().allowsHitTesting(false)
            }
            .background(PopGestureShim())          // the hidden bar disables the system pop swipe
            .toolbar(.hidden, for: .navigationBar) // the TE header + ‹ chip ARE the chrome
            .navigationDestination(for: Route.self) { DetailPane(route: $0) }
            }
            .environment(\.heroNS, heroNS) // sources (tiles) and destinations must share one namespace

            VStack(spacing: 0) {
                Spacer()
                // always present (not gated on the nav stack) so the player slide reveals/covers a stable
                // bottom bar instead of the mini player popping in/out mid-transition
                OfflineBar()
                if m.started { MiniPlayer() }
                TabBar(tabs: tabs)
            }
            // respects the bottom safe area: tab labels sit above the home indicator; only the tab
            // bar's background spills under it (see TabBar)
            .ignoresSafeArea(.keyboard) // bars stay pinned; the keyboard slides over them (search)
        }
        .overlay {
            // scope the slide animation to the player/queue layer only — animating the whole
            // view tree on navigation changes caused the janky transition.
            GeometryReader { geo in
                // fully offscreen incl. the safe-area-ignoring background spill
                let off = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
                ZStack {
                    // mounted from first playback, slid via offset: an insertion/removal transition
                    // re-inserts the view on minimize and its ignoresSafeArea background pops
                    // mid-flight — that was the weird-looking minimize
                    if m.started || m.showPlayer {
                        PlayerView()
                            .offset(y: (m.showPlayer || reduceMotion ? 0 : off) + playerDrag)
                            .opacity(reduceMotion && !m.showPlayer ? 0 : 1)
                            .allowsHitTesting(m.showPlayer)
                            .accessibilityHidden(!m.showPlayer)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom)) // very first open still slides up
                            // drag down anywhere (scrubber/lyrics keep their own gestures) to minimize
                            .gesture(dismissDrag($playerDrag, active: m.showPlayer && !m.showQueue) { m.closeOverlay() })
                    }
                    if m.showQueue {
                        QueueView()
                            .offset(y: queueDrag)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                            .gesture(dismissDrag($queueDrag, active: m.showQueue) { m.closeQueue() })
                    }
                }
                // bounce 0: a bouncy spring overshoots the offset and flashes a gap at the screen
                // bottom on maximize — critically damped keeps both directions clean
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0), value: m.showPlayer)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0), value: m.started)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0), value: m.showQueue)
            }
            .ignoresSafeArea(.keyboard) // keyboard must not resize the player layer (offset math)
        }
        .overlay { SheetsView() }
        // leaving a screen with the search keyboard up must close it — navigating with a live
        // keyboard left it floating over the destination
        .onChange(of: m.path) { if !m.path.isEmpty { hideKeyboard() } }
        .onChange(of: m.showPlayer) { if m.showPlayer { hideKeyboard() } }
        // toast last, above player/queue/sheets — "Buffering…"/"Playback failed" fire exactly
        // when the player overlay is covering the screen
        .overlay {
            if m.toast != "" { VStack { Spacer(); ToastView(message: m.toast).padding(.bottom, 150) }.allowsHitTesting(false) }
        }
        // mono() now scales with Dynamic Type; the dense TE rows (fixed 60pt bars, 2-up tiles) break
        // past accessibility1, so the app root caps the ramp instead of every call site opting out.
        // ponytail: one global ceiling — per-surface caps only if a screen actually needs more.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder private func content() -> some View {
        switch m.tab {
        case .discover: DiscoverView()
        case .search: SearchView()
        case .playlists: ListsView()
        case .settings: SettingsView()
        default: LibraryView()
        }
    }
}

/// Downward drag that follows the finger and dismisses past a threshold (player/queue) — the phone
/// shell and the touch iPad desktop shell.
func dismissDrag(_ drag: Binding<CGFloat>, active: Bool, dismiss: @escaping () -> Void) -> some Gesture {
    DragGesture(minimumDistance: 18)
        .onChanged { g in
            guard active else { return }
            let dy = g.translation.height
            if dy > 0, abs(g.translation.width) < dy { drag.wrappedValue = dy }
        }
        .onEnded { g in
            if active, drag.wrappedValue > 110 || g.predictedEndTranslation.height > 260 { dismiss() }
            withAnimation(.spring(duration: 0.28, bounce: 0)) { drag.wrappedValue = 0 }
        }
}

/// No network and not in offline mode: every screen just failed to load with no reason given.
/// One tap switches to offline mode (downloads only); hides itself once back online or switched.
struct OfflineBar: View {
    private var m: AppModel { AppModel.shared }
    @State private var offline = !NetPath.isOnline
    var body: some View {
        let th = m.theme0
        VStack(spacing: 0) { // a real (zero-height) container: modifiers on an empty Group may never attach
            if offline && !m.toggles.offline {
                Button { m.flipToggle(\.offline) } label: {
                    HStack(spacing: 8) {
                        Circle().fill(th.danger).frame(width: 6, height: 6)
                        mono("no connection · play downloads", 9.5, tracking: 1.5).foregroundStyle(th.T.ink)
                        Spacer(minLength: 0)
                        mono("›", 11, tracking: 0, upper: false).foregroundStyle(th.T.muted).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 20).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(th.T.panel)
                .overlay(alignment: .top) { th.T.hair.frame(height: 1) }
                .accessibilityHint(Text("offline mode"))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NetPath.changed).receive(on: DispatchQueue.main)) { _ in
            offline = !NetPath.isOnline
        }
    }
}

/// The screen a pushed route renders — shared by the phone stack and the Mac content pane.
@ViewBuilder func detailScreen(_ route: Route) -> some View {
    switch route {
    case .album(let id, _): AlbumDetailView(id: id)
    case .artist(let id): ArtistDetailView(id: id)
    case .genre(let name): GenreDetailView(name: name)
    case .podcast(let id): PodcastDetailView(id: id)
    case .playlist(let pl): PlaylistDetailView(pl0: pl)
    case .downloads: DownloadsView()
    case .stats: StatsView()
    }
}

// One pushed detail screen: its OWN scroll view (fresh @State per destination, so a stacked
// album → artist → album never shares scroll position), same edge blur + over-pull refresh as the
// tab layer. Fresh per push means "back" also lands the tab scroll exactly where it was.
private struct DetailPane: View {
    let route: Route
    private var m: AppModel { AppModel.shared }
    @State private var scrolled = false
    @State private var refreshing = false

    /// Album screens zoom back to their tile; every other route is a plain push.
    private var zoomID: String? { if case .album(let id, let hero) = route { hero ?? id } else { nil } }

    var body: some View {
        let th = m.theme0
        ZStack {
            th.T.screenBg.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                detailScreen(route)
                    .padding(.top, safeTop)
                    .padding(.bottom, 120)
                    .frame(maxWidth: UI_MAX_WIDTH) // same column pin as the tab layer (see MainView)
            }
            .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                let s = y > 6
                if s != scrolled { scrolled = s }
                // no over-pull refresh on a zoom route: the zoom transition owns the same gesture
                // (drag down at scroll-top interactively dismisses back to the tile), so both would
                // fire together and toast "Refreshing…" on a screen that is already leaving
                if y < -95, !refreshing, zoomID == nil {
                    refreshing = true; m.showToast("Refreshing…")
                    Task { await m.refreshRemote(); refreshing = false }
                }
            }
            .accessibilityAction(named: Text("Refresh")) { m.showToast("Refreshing…"); Task { await m.refreshRemote() } }
            .contentMargins(.top, 0, for: .scrollContent)
            .ignoresSafeArea(.container, edges: .top)

            VStack { ScrollEdgeBlur(color: th.T.screenBg, top: safeTop).opacity(scrolled ? 1 : 0); Spacer() }
                .ignoresSafeArea().allowsHitTesting(false)
        }
        .toolbar(.hidden, for: .navigationBar)
        .heroZoom(zoomID)
    }
}

/// UIKit switches the interactive pop gesture off whenever the nav bar is hidden, and the TE
/// chrome hides it everywhere — that would cost the edge-swipe-back the old hand-rolled
/// DragGesture provided. Hand the recognizer a permissive delegate instead of re-implementing it.
struct PopGestureShim: UIViewControllerRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController { Host(context.coordinator) }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        // at the tab root there is nothing to pop — UIKit would strand the stack mid-transition
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { !AppModel.shared.path.isEmpty }
    }
    private final class Host: UIViewController {
        private let coord: Coordinator   // the recognizer's delegate is weak; this holds it alive
        init(_ c: Coordinator) { coord = c; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = coord
        }
    }
}

/// only reader of m.prog in the mini player: the 0.5s tick redraws this line, not the whole bar
private struct MiniProgress: View {
    let color: Color
    var body: some View {
        GeometryReader { geo in
            Rectangle().fill(color).frame(width: geo.size.width * AppModel.shared.prog, height: 2)
        }.frame(height: 2)
    }
}

private struct MiniPlayer: View {
    private var m: AppModel { AppModel.shared }
    var body: some View {
        let th = m.theme0
        let np = nowPlaying(m)
        let ep = Playback.shared.isEpisode
        VStack(spacing: 0) {
            MiniProgress(color: th.accent)
            // transport buttons are siblings of the open-player button, not nested in it: nested, VoiceOver
            // read the whole bar as one element and prev/play/next were unreachable
            HStack(spacing: 12) {
                Button { m.openPlayer() } label: {
                    HStack(spacing: 12) {
                        Art(color: np.color, coverArt: np.coverArt, size: 40, radius: 3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(np.title).dataFont(13.5).foregroundStyle(th.PM.ink).lineLimit(1)
                            // the scrubber freezes while the engine refills — without this the bar just looks stuck
                            mono(m.buffering && m.playing ? String(localized: "Buffering…") : np.artist, 9.5, tracking: 0.5, upper: false, verbatim: true).foregroundStyle(th.accentTextPM).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                    }.frame(height: 60).contentShape(Rectangle())
                }.buttonStyle(.plain)
                // 44pt: a near-miss used to land on the row button and maximize the player instead
                Button { Playback.shared.prev() } label: { skipGlyph(ep ? "gobackward.15" : "prev", th.PM.btnIcon).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(ep ? Text("Back 15 seconds") : Text(iconLabel("prev")))
                Button { Playback.shared.toggle() } label: { Icon(name: m.playing ? "pause" : "play", size: 18, color: th.onAccent).frame(width: 40, height: 40).background(RoundedRectangle(cornerRadius: 3).fill(th.accent)).teHit() }.buttonStyle(.plain).accessibilityLabel(m.playing ? Text("Pause") : Text("Play"))
                Button { Playback.shared.next() } label: { skipGlyph(ep ? "goforward.30" : "next", th.PM.btnIcon).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(ep ? Text("Forward 30 seconds") : Text(iconLabel("next")))
            }
            .padding(.horizontal, 20).frame(height: 60) // align artwork inset nearer the screen content margin
        }
        .background(th.PM.bg)
        .overlay(alignment: .top) { th.PM.hair.frame(height: 1) }
    }
    // prev/next double as ±15/30 during an episode (Playback already skips) — only the glyph was wrong
    @ViewBuilder private func skipGlyph(_ name: String, _ color: Color) -> some View {
        if name.contains(".") { Image(systemName: name).font(.system(size: 17, weight: .medium)).foregroundStyle(color) }
        else { Icon(name: name, size: 18, color: color) }
    }
}

private struct TabBar: View {
    let tabs: [(Tab, String, String)]
    private var m: AppModel { AppModel.shared }
    @State private var bottomInset: CGFloat = 0
    var body: some View {
        let th = m.theme0
        HStack {
            ForEach(tabs, id: \.0) { t in
                let on = m.tab == t.0 && m.path.isEmpty
                // re-tapping the active tab is the universal "back to top" — it did nothing at tab root
                Button { if on { m.scrollTop += 1 } else { m.setTab(t.0) } } label: {
                    VStack(spacing: 5) {
                        Image(systemName: t.2).font(.system(size: 20, weight: .medium))
                            .foregroundStyle(on ? th.accentText : th.T.muted).frame(height: 24)
                        mono(t.1, 9, tracking: 1).foregroundStyle(on ? th.accentText : th.T.muted)
                    }.frame(maxWidth: .infinity).padding(.top, 4)
                }.buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : []) // active tab was conveyed by color alone
            }
        }
        // the real inset carries the home-indicator gap; home-button phones (inset 0) get a small floor
        .padding(.top, 10).padding(.horizontal, 18).padding(.bottom, bottomInset > 0 ? 0 : 10)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .background(th.T.tabBg.ignoresSafeArea(.container, edges: .bottom))
        .overlay(alignment: .top) { th.T.hair.frame(height: 1) }
    }
}

// now-playing resolution (port of hooks.ts useNowPlaying)
struct NP { var title: String; var artist: String; var color: String; var coverArt: String?; var sec: Int; var dur: String; var star: Bool; var fmt: String?; var bitRate: Int?; var sampleRate: Int? }
/// What actually reaches the decoder when it isn't the source file: "MP3 · 192k" for an mp3 transcode,
/// "≤ 192k" when the server transcodes past a bitrate cap, the container of a transcoded download or
/// cache copy. nil = the original plays untouched. (A FLAC shown while an MP3 plays read as "not transcoding".)
func deliveredFormat(_ m: AppModel) -> String? {
    guard m.npOverride == nil, let t = m.queue[safe: m.queueIndex], let src = t.fmt?.lowercased() else { return nil }
    if let path = Downloads.offlinePath(t.id) ?? AudioCache.cachedPath(t.id) {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let same: Set<String> = ["m4a", "alac", "aac", "mp4"] // one container, several codec names
        return ext.isEmpty || ext == src || (same.contains(ext) && same.contains(src)) ? nil : ext.uppercased()
    }
    let p = NetPath.isExpensive ? m.stream.cellular : m.stream.wifi
    let rate = Int(p.rate) // nil = "nolimit"
    switch p.fmt {
    case .original: return nil
    case .mp3:
        if src == "mp3", rate.map({ (t.bitRate ?? 0) <= $0 }) ?? true { return nil }
        return "MP3" + (rate.map { " · \($0)k" } ?? "")
    case .server:
        guard let rate, let br = t.bitRate, br > rate else { return nil }
        return "≤ \(rate)k"
    }
}

func nowPlaying(_ m: AppModel) -> NP {
    // coverArt: episodes carry real artwork; `art` stays the hex swatch fallback (radio has none)
    if let ov = m.npOverride { return NP(title: ov.title, artist: ov.artist, color: ov.art.isEmpty ? "#161514" : ov.art, coverArt: ov.coverArt, sec: 0, dur: "", star: false, fmt: nil, bitRate: nil, sampleRate: nil) }
    if let c = m.queue[safe: m.queueIndex] { return NP(title: c.title, artist: c.artist, color: c.color, coverArt: c.coverArt, sec: c.sec, dur: c.dur, star: c.star, fmt: c.fmt, bitRate: c.bitRate, sampleRate: c.sampleRate) }
    return NP(title: "", artist: "", color: "#161514", coverArt: nil, sec: 0, dur: "", star: false, fmt: nil, bitRate: nil, sampleRate: nil)
}

import SwiftUI
import UIKit

// Port of src/components/ui.tsx — TE primitives.

/// big light lowercase screen title (TE tell)
func displayText(_ s: String, _ size: CGFloat = 34, verbatim: Bool = false) -> some View {
    // a String Text is verbatim: look the key up, or the translations never show (data opts out)
    Text((verbatim ? s : NSLocalizedString(s, comment: "")).lowercased()).tracking(-1).dataFont(size, weight: .light)
}

/// artwork swatch with cached cover (override → offline → disk cache → network). Backed by a
/// synchronous in-memory image cache (ArtMem): a re-created Art view — e.g. the player artwork after
/// a maximize/minimize transition, or a recycled list cell — renders the decoded cover INSTANTLY
/// instead of flashing the swatch-color placeholder while AsyncImage reloads.
struct Art: View {
    let color: String
    var coverArt: String? = nil
    var size: CGFloat? = nil
    var width: CGFloat? = nil
    var height: CGFloat? = nil
    var radius: CGFloat = 4
    var uriOverride: String? = nil
    /// swap in ArtCache's hi-res tier once the regular cover shows (the desktop player's big cover)
    var hiRes = false
    @State private var loaded: UIImage?
    @Environment(\.displayScale) private var scale

    private var key: String? { uriOverride ?? coverArt }
    /// decode size for what's drawn: a 38pt row thumb decodes at 160px, not the file's full size.
    /// A flexible width (full-bleed hero) takes the largest bucket.
    private var bucket: Int {
        let w = height == nil ? (width ?? size ?? 40) : (width ?? size), h = height ?? size ?? 40
        guard let w else { return ArtMem.buckets.last! }
        return ArtMem.bucket(max(w, h), scale: scale)
    }
    private func fileURL() -> URL? {
        if let o = uriOverride { return URL(string: o) ?? URL(fileURLWithPath: o) }
        return Downloads.localCoverURL(coverArt) ?? ArtCache.localArt(coverArt)
    }

    var body: some View {
        // nil width with an explicit height = flexible, the parent decides (full-bleed hero art).
        // Every other caller passes size or width, so nothing else changes.
        let w = height == nil ? (width ?? size ?? 40) : (width ?? size), h = height ?? size ?? 40
        let img = loaded ?? key.flatMap { ArtMem.get($0, bucket) }   // sync mem-cache read → no flash on recreate
        RoundedRectangle(cornerRadius: radius).fill(Color(hex: color))
            .frame(width: w, height: h)
            .overlay { if let img { Image(uiImage: img).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .task(id: key) { await load() }
    }

    private func load() async {
        guard key != nil else { loaded = nil; return }
        await attempt()
        if loaded == nil {
            // an offline blip used to pin the swatch for the life of the view (pinned header, player
            // artwork) — one bounded retry; the .task dies with the view or a key change
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await attempt()
        }
        if hiRes, loaded != nil { await sharpen() }
    }

    /// best-effort: a failed hi-res fetch leaves the regular cover showing
    private func sharpen() async {
        guard let coverArt, uriOverride == nil else { return }
        let k = coverArt + "@hi"
        if let c = ArtMem.get(k, ArtCache.hiSize) { loaded = c; return }
        await ArtCache.ensure(coverArt, size: ArtCache.hiSize)
        guard let url = ArtCache.localArt(coverArt, size: ArtCache.hiSize), let img = await ArtMem.decode(url, maxPixel: ArtCache.hiSize) else { return }
        ArtMem.set(k, ArtCache.hiSize, img); loaded = img
    }

    private func attempt() async {
        guard let key else { return }
        // assign unconditionally: on a key CHANGE (recycled view, mini-player track advance) a stale
        // `loaded` from the previous track must be replaced, not kept because it's non-nil
        let b = bucket
        if let c = ArtMem.get(key, b) { loaded = c; return }
        loaded = nil                                         // show the swatch, not the old track's art
        await ArtCache.ensure(coverArt)                      // download to disk (no-op if already local / in-flight)
        // prefer the on-disk file; fall back to the network URL so art still shows when ensure
        // deferred (another Art holds the same id in-flight) or failed — decode() handles both
        let url = fileURL() ?? (uriOverride == nil ? coverArtURL(coverArt, ArtCache.size) : nil)
        guard let url else { return }
        if let img = await ArtMem.decode(url, maxPixel: b) { ArtMem.set(key, b, img); loaded = img }
    }
}

/// process-wide decoded-image cache so Art renders synchronously on view recreation (see Art).
enum ArtMem {
    /// decode sizes (max pixel edge): row thumbs, grid tiles / mini player, player covers. Bucketed so
    /// a cover drawn at 38pt and 42pt shares one decode.
    nonisolated static let buckets = [160, 512, 1200]
    nonisolated static func bucket(_ pt: CGFloat, scale: CGFloat) -> Int { buckets.first { CGFloat($0) >= pt * scale } ?? buckets.last! }
    /// bytes a decoded RGBA bitmap holds — the NSCache cost, so the limit is memory, not a count
    nonisolated static func cost(width: Int, height: Int) -> Int { width * height * 4 }
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 64 * 1024 * 1024; return c
    }()
    private static func k(_ id: String, _ b: Int) -> NSString { "\(id)#\(b)" as NSString }
    /// this bucket or a sharper one: drawing a bigger decode smaller is fine, the reverse is soft
    static func get(_ id: String, _ b: Int = buckets.last!) -> UIImage? {
        for x in buckets where x >= b { if let i = cache.object(forKey: k(id, x)) { return i } }
        return nil
    }
    static func set(_ id: String, _ b: Int, _ img: UIImage) {
        cache.setObject(img, forKey: k(id, b), cost: cost(width: Int(img.size.width * img.scale), height: Int(img.size.height * img.scale)))
    }

    /// Cache an already-on-disk cover ahead of a view that will display it (e.g. opening the player
    /// on play). The file read and decode run off main: a synchronous read here stalled the tap that
    /// started playback. The player opens with its cover a frame or two later at worst.
    static func warm(_ id: String?) {
        guard let id, get(id) == nil,
              let url = Downloads.localCoverURL(id) ?? ArtCache.localArt(id) else { return }
        Task { if let img = await decode(url) { set(id, buckets.last!, img) } } // player-cover bucket; smaller draws reuse it
    }
    /// Download + decode a cover into the cache in the background (for art not yet on disk).
    static func prefetch(_ id: String?) {
        guard let id, get(id) == nil else { return }
        Task {
            await ArtCache.ensure(id)
            guard let url = Downloads.localCoverURL(id) ?? ArtCache.localArt(id), let img = await decode(url) else { return }
            set(id, buckets.last!, img)
        }
    }
    /// Decoded fully off main (byPreparingForDisplay): a plain UIImage decodes lazily on its first
    /// draw, on the main thread, which hitched scrolling through a grid of fresh covers. Downsampled to
    /// `maxPixel` at decode (never upscaled), so a row thumb doesn't hold a full-size bitmap.
    static func decode(_ url: URL, maxPixel: Int = buckets.last!) async -> UIImage? {
        let data: Data
        if url.isFileURL {
            // read bytes off-main (Data is Sendable)
            guard let d = await Task.detached(priority: .utility, operation: { try? Data(contentsOf: url) }).value else { return nil }
            data = d
        } else {
            // remote fallback: go through Net.session — Data(contentsOf:) would block a cooperative-pool
            // thread for the whole transfer and bypass the self-signed-trust override
            guard let (d, resp) = try? await Net.session.data(from: url) else { return nil }
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { return nil }
            data = d
        }
        guard let img = await Task.detached(priority: .utility, operation: { downsample(data, maxPixel) }).value else { return nil }
        return await img.byPreparingForDisplay() ?? img
    }
    nonisolated private static func downsample(_ data: Data, _ maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary)
        else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }
}

/// Generated playlist cover — a palette tint picked at creation + mono initials (TE). The tint hex
/// rides the synced persisted subset, so every device renders the same art without an image file.
struct GenCover: View {
    let hex: String
    let text: String
    var size: CGFloat = 40
    var radius: CGFloat = 4
    var body: some View {
        let ink = Color(hex: inkOn(hex))
        RoundedRectangle(cornerRadius: radius).fill(Color(hex: hex))
            .frame(width: size, height: size)
            .overlay(mono(String(text.prefix(2)), max(9, size * 0.26), tracking: 1).foregroundStyle(ink))
            // theme-adaptive hairline: a near-black tint must not vanish into the dark screen bg
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color.primary.opacity(0.15), lineWidth: 1))
    }
}

/// TE squared switch
struct TEToggle: View {
    let value: Bool
    let trackOff: Color
    let accent: Color
    var label: LocalizedStringKey = ""   // adjacent row text — the switch is pure shapes to VoiceOver
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack(alignment: value ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(value ? accent : trackOff)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(value ? 0.18 : 0.12), lineWidth: 1))
                    .frame(width: 50, height: 26)
                HStack(spacing: 2) {
                    Capsule().fill(Color.black.opacity(value ? 0.3 : 0.22)).frame(width: 1.5, height: 8)
                    Capsule().fill(Color.black.opacity(value ? 0.3 : 0.22)).frame(width: 1.5, height: 8)
                }
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 2).fill(Color(hex: Tok.Light.panel))) // paper in both themes
                .padding(3)
            }
            .frame(width: 50, height: 26)
            .animation(.easeOut(duration: 0.15), value: value)
            .frame(minHeight: 44).contentShape(Rectangle()) // sole tap surface on several rows; visual size unchanged
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value ? Text("On") : Text("Off"))
        .accessibilityAddTraits(.isToggle)
    }
}


/// toast pill
struct ToastView: View {
    let message: String
    var body: some View {
        // inverted like the mini player (PM palette): dark chip in light mode, light chip in dark
        let PM = AppModel.shared.theme0.PM
        mono(message, 10, tracking: 1).foregroundStyle(PM.ink)
            .padding(.vertical, 11).padding(.horizontal, 18)
            .background(RoundedRectangle(cornerRadius: 4).fill(PM.bg))
    }
}

/// top scroll-edge fade under the status bar
struct ScrollEdgeBlur: View {
    let color: Color
    let top: CGFloat
    var body: some View {
        // solid through the status bar / Dynamic Island, then a short fade just below it
        LinearGradient(stops: [.init(color: color, location: 0), .init(color: color, location: 0.62), .init(color: color.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: top + 24)
            .allowsHitTesting(false)
    }
}

/// bottom sheet (scrim + slide-up panel)
struct BottomSheet<Content: View>: View {
    let panelBg: Color
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var shown = false
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion // fade in place, no rise
    var body: some View {
        // the window's own height: screenSize is a body-time snapshot that a resize never refreshes
        GeometryReader { geo in
        ZStack(alignment: .bottom) {
            Color(hex: Tok.scrim)
                .opacity(shown ? 1 : 0).ignoresSafeArea()
                .onTapGesture { onClose() }
            ScrollView(showsIndicators: false) { content().padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 34) }
                // short sheets must not claim vertical drags — that's the swipe-to-close gesture
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: UI_MAX_WIDTH) // sheets keep the phone column on iPad; scrim spans the window
                .background(panelBg)
                .clipShape(.rect(topLeadingRadius: 5, topTrailingRadius: 5))
                .frame(maxHeight: geo.size.height * 0.9, alignment: .bottom)
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: (shown || reduceMotion ? 0 : 40) + drag)
                .opacity(shown ? 1 : 0)
                .gesture(DragGesture(minimumDistance: 15)
                    .onChanged { g in if g.translation.height > 0 { drag = g.translation.height } }
                    .onEnded { g in
                        if drag > 90 || g.predictedEndTranslation.height > 220 { onClose() }
                        withAnimation(.spring(duration: 0.25, bounce: 0)) { drag = 0 }
                    })
                // scrim tap and swipe-down are both unreachable with VoiceOver: without these,
                // focus wanders into the obscured screen with no way back out
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { onClose() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        // container only: the keyboard region still applies, so the keyboard lifts the sheet and
        // geo (hence the 90% cap) shrinks to the space above it — the add-server fields were hidden
        .ignoresSafeArea(.container, edges: .bottom)
        .onAppear { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { shown = true } }
    }
}

/// App volume — macOS only (the Mac's volume keys drive the system output, not this app). Same
/// flat capsule as the scrubber, but continuous: the gain follows the drag instead of the release.
struct VolumeSlider: View {
    let fill: Color, muted: Color, track: Color
    var width: CGFloat = 78
    private var m: AppModel { AppModel.shared }

    var body: some View {
        HStack(spacing: 8) {
            Icon(name: m.vol <= 0 ? "volumeOff" : "volume", size: 15, color: muted)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(track).frame(height: 4)
                    Capsule().fill(fill).frame(width: max(0, min(1, m.vol)) * geo.size.width, height: 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in Playback.shared.setVolume(g.location.x / geo.size.width) })
            }
            .frame(width: width, height: 14)
        }
        // drag-only otherwise: on the Mac this is the ONLY app-gain control, so VoiceOver /
        // Full Keyboard Access had no way to change volume at all
        .accessibilityElement()
        .accessibilityLabel(Text("Volume"))
        .accessibilityValue("\(Int(m.vol * 100))%")
        .accessibilityAdjustableAction { d in Playback.shared.setVolume(m.vol + (d == .increment ? 0.0625 : -0.0625)) }
    }
}

// MARK: - zoom hero
// Album art → album screen zoom. The namespace is injected by whoever owns the NavigationStack
// (MainView); anything rendered outside it — the Mac shell, previews — gets nil and both halves
// fall back to the plain push, so no call site needs to know which shell it is in.
extension EnvironmentValues {
    @Entry var heroNS: Namespace.ID?
}

private struct HeroSource: ViewModifier {
    let id: String
    @Environment(\.heroNS) private var ns
    @ViewBuilder func body(content: Content) -> some View {
        if let ns { content.matchedTransitionSource(id: id, in: ns) } else { content }
    }
}
private struct HeroZoom: ViewModifier {
    let id: String?
    @Environment(\.heroNS) private var ns
    @ViewBuilder func body(content: Content) -> some View {
        if let ns, let id { content.navigationTransition(.zoom(sourceID: id, in: ns)) } else { content }
    }
}
extension View {
    /// 44pt hit floor for controls that draw smaller (DESIGN: every key keeps a 44pt target).
    /// Grows the frame around the visual, so the drawing itself is unchanged.
    func teHit() -> some View { frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
    /// A failed-load label becomes a retry: tap (or VoiceOver activate) refetches through the same
    /// dataStamp bump pull-to-refresh uses. Only for screens whose .task is keyed on dataStamp.
    @ViewBuilder func retryOnTap(_ failed: Bool) -> some View {
        if failed {
            // the retry was invisible: only VoiceOver heard the hint
            HStack(spacing: 6) { self; mono("· tap to retry", 9, tracking: 1).foregroundStyle(AppModel.shared.theme0.accentText) }
                .contentShape(Rectangle()).onTapGesture { AppModel.shared.bumpData() }
                .accessibilityAddTraits(.isButton).accessibilityHint(Text("Retry"))
        } else { self }
    }
    /// Marks this view as the zoom origin for the detail screen of `id`.
    func heroSource(_ id: String) -> some View { modifier(HeroSource(id: id)) }
    /// Pushed screen half: zooms from the matching `heroSource`; nil id = standard push.
    func heroZoom(_ id: String?) -> some View { modifier(HeroZoom(id: id)) }
}

/// Resign whatever text field holds the keyboard (navigating away must not leave it floating).
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

// device-aware labels — "This iPhone" on a Mac reads broken
@MainActor var thisDevice: String {
    #if targetEnvironment(macCatalyst)
    String(localized: "This Mac")
    #else
    UIDevice.current.userInterfaceIdiom == .pad ? String(localized: "This iPad") : String(localized: "This iPhone")
    #endif
}
@MainActor var deviceShort: String {
    #if targetEnvironment(macCatalyst)
    "Mac"
    #else
    UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    #endif
}

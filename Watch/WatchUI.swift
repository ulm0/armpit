import SwiftUI
import UIKit
import WatchKit

// MARK: - TE design tokens (dark palette from the shared Sources/Theme/Tokens.swift;
// Theme.swift itself is iOS-only)

let WMONO = "JetBrainsMono-Regular"

enum TE {
    static let bg = Color(hexW: Tok.Dark.screenBg)
    static let panel = Color(hexW: Tok.Dark.panel)
    static let ink = Color(hexW: Tok.Dark.ink)
    static let muted = Color(hexW: Tok.Dark.muted)
    static let hair = Color(.sRGB, white: 1, opacity: 0.08)
    static let track = Color(hexW: Tok.Dark.trackOff)
    static let danger = Color(hexW: Tok.Dark.danger)
    // phone-chosen (WatchTheme, observable). accent = FILLS only (keys, bars, dots); accentText =
    // text/glyphs, pushed to 4.5:1 on the screen bg (dark blue/purple accents fail raw);
    // onAccent = glyphs drawn ON an accent fill
    static var accent: Color { Color(hexW: WatchTheme.accentHex) }
    static var accentText: Color { Color(hexW: legible(WatchTheme.accentHex, on: Tok.Dark.screenBg)) }
    static var onAccent: Color { Color(hexW: inkOn(WatchTheme.accentHex)) }
}

func artSwatch(_ id: String) -> String { Tok.swatch(id) }

/// JetBrains Mono that follows Dynamic Type (data lines: artists, numbers).
func wmono(_ size: CGFloat) -> Font { .custom(WMONO, size: size, relativeTo: .caption) }

/// TE mono label: JetBrains Mono, uppercased + tracked by default. Localizes label keys like the
/// phone's mono() — data strings miss the table and pass through.
func mono(_ s: String, _ size: CGFloat = 10, tracking: CGFloat = 1.2, upper: Bool = true) -> Text {
    let t = NSLocalizedString(s, comment: "")
    return Text(upper ? t.uppercased() : t).font(wmono(size)).tracking(tracking)
}

/// System-font text that scales with Dynamic Type from a design size (the phone's dataFont).
struct DataFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    init(_ size: CGFloat, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}
extension View {
    func dataFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View { modifier(DataFont(size, weight: weight)) }
}

func mmss(_ s: Double) -> String {
    guard s.isFinite, s >= 0 else { return "0:00" }
    let t = Int(s); return "\(t / 60):" + String(format: "%02d", t % 60)
}

// MARK: - TE building blocks

/// screen header: mono accent eyebrow + lowercase light title (the TVTitle pattern, watch scale)
struct TEHeader: View {
    let eyebrow: String
    var title: String? = nil   // fixed word → localized + lowercased
    var name: String? = nil    // data (album/playlist names) → verbatim

    init(_ eyebrow: String, title: String) { self.eyebrow = eyebrow; self.title = title }
    init(_ eyebrow: String, name: String) { self.eyebrow = eyebrow; self.name = name }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            mono(eyebrow, 9, tracking: 2).foregroundStyle(TE.accentText)
            Text(name ?? NSLocalizedString(title ?? "", comment: "").lowercased())
                .dataFont(18, weight: .light).foregroundStyle(TE.ink).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }
}

/// hairline nav row: glyph (or flat accent square) + mono uppercase label
struct TERowLabel: View {
    let title: String
    var icon: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            if let icon { Icon(name: icon, size: 13, color: TE.muted) }
            else { Rectangle().fill(TE.accent).frame(width: 6, height: 6) }
            mono(title, 12, tracking: 1.5).foregroundStyle(TE.ink)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
        .contentShape(Rectangle())
    }
}

/// flat TE progress bar
func teBar(_ frac: Double, _ tint: Color = TE.accent) -> some View {
    GeometryReader { g in
        ZStack(alignment: .leading) {
            Rectangle().fill(TE.track)
            Rectangle().fill(tint).frame(width: g.size.width * max(0, min(frac, 1)))
        }
    }.frame(height: 3)
}

/// loading / failure footer for lists. A blip on the wrist is common — the failure is a retry
/// button, not a dead end (the caller re-runs its .task by bumping an attempt counter).
@ViewBuilder func teStatus(failed: Bool, retry: @escaping () -> Void) -> some View {
    if failed {
        VStack(spacing: 0) {
            Button(action: retry) {
                VStack(spacing: 6) {
                    mono("Couldn't load", 10, upper: false).foregroundStyle(TE.muted)
                    mono("Retry", 10, tracking: 1.5).foregroundStyle(TE.accentText)
                }
                .frame(maxWidth: .infinity).padding(.top, 20).padding(.bottom, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // offline is the usual cause: what's on the watch still plays
            NavigationLink(value: LibRoute.downloads) {
                mono("Downloads", 10, tracking: 1.5).foregroundStyle(TE.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    } else { ProgressView().tint(TE.accent).padding(.vertical, 20) }
}

extension View {
    /// flat TE screen background filling the whole page
    func teScreen() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).background(TE.bg.ignoresSafeArea())
    }
}

// MARK: - artwork thumbnail (ArtStore-backed; AsyncImage would bypass the self-signed trust)

struct ArtThumb: View {
    let coverArt: String?
    var size: CGFloat = 30
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            // no cover = flat palette swatch, like the phone's Art (DESIGN "Placeholder art")
            RoundedRectangle(cornerRadius: 3).fill(Color(hexW: artSwatch(coverArt ?? "")))
            if let img { Image(uiImage: img).resizable().scaledToFill() }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.hair, lineWidth: 1))
        // clear first: rows are reused by offset, so the previous cover would show until the fetch lands
        .task(id: coverArt) { img = nil; img = await ArtStore.shared.image(coverArt, size: Int(size * 3)) }
    }
}

// MARK: - library navigation (value-based so the root can pop the stack when playback starts)

enum SongSource: Hashable {
    case playlist(String), album(String), starred
}

enum LibRoute: Hashable {
    case discover
    case search
    case playlists
    case artists
    case artist(String, String)     // artist id, name
    case albums(String, String)     // getAlbumList2 type, display title
    case songs(SongSource, String)  // source, display title
    case downloads
}

// MARK: - library root

struct LibraryView: View {
    @Environment(WatchConnector.self) private var link
    @Binding var path: [LibRoute]
    @State private var online = false
    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    TEHeader("Armpit", title: "Library")
                    if online {
                        NavigationLink(value: LibRoute.search) { TERowLabel(title: "Search", icon: "search") }.buttonStyle(.plain)
                        NavigationLink(value: LibRoute.discover) { TERowLabel(title: "Discover", icon: "radioBig") }.buttonStyle(.plain)
                        NavigationLink(value: LibRoute.playlists) { TERowLabel(title: "Playlists", icon: "listFill") }.buttonStyle(.plain)
                        NavigationLink(value: LibRoute.artists) { TERowLabel(title: "Artists", icon: "goArtist") }.buttonStyle(.plain)
                        NavigationLink(value: LibRoute.albums("newest", String(localized: "Albums").lowercased())) { TERowLabel(title: "Albums", icon: "lib") }.buttonStyle(.plain)
                        NavigationLink(value: LibRoute.songs(.starred, String(localized: "Favorites").lowercased())) { TERowLabel(title: "Favorites", icon: "star") }.buttonStyle(.plain)
                    } else {
                        VStack(alignment: .leading, spacing: 3) {
                            mono("Offline", 10).foregroundStyle(TE.muted)
                            // never-set-up watch is a dead end without this; a returning user who is
                            // merely out of range keeps the terse "Offline"
                            if UserDefaults.standard.data(forKey: "server") == nil {
                                mono("Open Armpit on iPhone to set up", 9, upper: false).foregroundStyle(TE.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                        .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                    }
                    NavigationLink(value: LibRoute.downloads) { TERowLabel(title: "Downloads", icon: "dl") }.buttonStyle(.plain)
                }
                .padding(.horizontal, 2)
            }
            .teScreen()
            .navigationDestination(for: LibRoute.self) { r in
                switch r {
                case .discover: DiscoverList()
                case .search: SearchList()
                case .playlists: PlaylistsList()
                case .artists: ArtistsList()
                case .artist(let id, let name): AlbumsList(artistId: id, title: name)
                case .albums(let type, let title): AlbumsList(type: type, title: title)
                case .songs(let src, let title): SongsList(source: src, title: title)
                case .downloads: DownloadsList()
                }
            }
        }
        // client presence can change after launch (phone pushes credentials) → re-check on appear
        // and when the phone (re)connects. "-uiTestOnline 1" fakes it for headless screenshots.
        .onAppear { online = activeClient != nil || uiTestFlag("uiTestOnline") }
        .onChange(of: link.reachable) { online = activeClient != nil }
        // a creds-only push doesn't flip reachability — without this the first run stays "Offline"
        .onChange(of: link.credsToken) { online = activeClient != nil }
    }
}

// Discover: each rail is a getAlbumList2 type, reusing AlbumsList
struct DiscoverList: View {
    private let rails: [(String, String)] = [
        ("recent", String(localized: "jump back in")),
        ("frequent", String(localized: "most played")),
        ("random", String(localized: "surprise me")),
        ("newest", String(localized: "recently added"))]
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                TEHeader("Library", title: "Discover")
                ForEach(rails, id: \.0) { type, title in
                    NavigationLink(value: LibRoute.albums(type, title)) { TERowLabel(title: title) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
        .teScreen()
    }
}

/// generated playlist cover (phone-assigned tint + mono initials, pushed via WatchPrefs)
struct WGenCover: View {
    let hex: String
    let text: String
    var size: CGFloat = 30
    var body: some View {
        let ink = Color(hexW: inkOn(hex))
        RoundedRectangle(cornerRadius: 3).fill(Color(hexW: hex))
            .frame(width: size, height: size)
            .overlay(Text(verbatim: String(text.prefix(2)).uppercased()).font(.custom(WMONO, size: size * 0.3)).foregroundStyle(ink))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.hair, lineWidth: 1))
    }
}

struct PlaylistsList: View {
    @State private var items: [PlaylistDTO]?
    @State private var failed = false
    @State private var attempt = 0
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                TEHeader("Library", title: "Playlists")
                if let items, !items.isEmpty {
                    ForEach(items, id: \.id) { p in
                        NavigationLink(value: LibRoute.songs(.playlist(p.id), p.name)) {
                            HStack(spacing: 8) {
                                if let tint = WatchPrefs.playlistTint[p.id] ?? WatchPrefs.playlistTint[p.name] {
                                    WGenCover(hex: tint, text: p.name)
                                } else {
                                    ArtThumb(coverArt: p.coverArt)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.name).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                                    mono(String(localized: "\(p.songCount ?? 0) tracks"), 9, upper: false).foregroundStyle(TE.muted)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 7)
                            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else if items != nil {
                    mono("Nothing here", 10, upper: false).foregroundStyle(TE.muted).padding(.vertical, 20)
                } else {
                    teStatus(failed: failed) { attempt += 1 }
                }
            }
            .padding(.horizontal, 2)
        }
        .teScreen()
        .task(id: attempt) {
            failed = false
            do { items = try await getClient().getPlaylists() } catch { failed = true }
        }
    }
}

struct ArtistsList: View {
    @State private var items: [ArtistDTO]?
    @State private var failed = false
    @State private var attempt = 0
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                TEHeader("Library", title: "Artists")
                if let items, !items.isEmpty {
                    ForEach(items, id: \.id) { a in
                        NavigationLink(value: LibRoute.artist(a.id, a.name)) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(a.name).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                                    if let n = a.albumCount {
                                        mono(String(localized: "\(n) albums"), 9, upper: false).foregroundStyle(TE.muted)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 7)
                            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else if items != nil {
                    mono("Nothing here", 10, upper: false).foregroundStyle(TE.muted).padding(.vertical, 20)
                } else {
                    teStatus(failed: failed) { attempt += 1 }
                }
            }
            .padding(.horizontal, 2)
        }
        .teScreen()
        .task(id: attempt) {
            failed = false
            do { items = try await getClient().getArtists() } catch { failed = true }
        }
    }
}

struct AlbumsList: View {
    var type = "newest"
    var artistId: String? = nil // set: this artist's albums (one fetch, no paging)
    var title = String(localized: "Albums").lowercased()
    @State private var items: [AlbumDTO]?
    @State private var failed = false
    @State private var attempt = 0
    @State private var loadingMore = false
    // rows the SERVER has returned — the deduped count runs short ("random" repeats), which
    // refetched overlapping pages and hid "More" after the first duplicate
    @State private var offset = 0
    @State private var done = false // an empty page came back: offset stays a page multiple, so hide "More"
    private static let page = 50
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                TEHeader(artistId == nil ? "Library" : "Artist", name: title)
                if let items, !items.isEmpty {
                    ForEach(items, id: \.id) { a in
                        NavigationLink(value: LibRoute.songs(.album(a.id), a.name)) {
                            HStack(spacing: 8) {
                                ArtThumb(coverArt: a.coverArt)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(a.name).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                                    Text(a.artist ?? "").font(wmono(9)).foregroundStyle(TE.muted).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 7)
                            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    // a full page means there is probably more — the only album browser on the
                    // watch used to silently stop at 50
                    if !done, offset > 0, offset % Self.page == 0 {
                        Button { Task { await loadMore() } } label: {
                            if loadingMore { ProgressView().tint(TE.accent).padding(.vertical, 10) }
                            else { TERowLabel(title: "More") }
                        }
                        .buttonStyle(.plain).disabled(loadingMore)
                    }
                } else if items != nil {
                    mono("Nothing here", 10, upper: false).foregroundStyle(TE.muted).padding(.vertical, 20)
                } else {
                    teStatus(failed: failed) { attempt += 1 }
                }
            }
            .padding(.horizontal, 2)
        }
        .teScreen()
        .task(id: attempt) {
            failed = false
            do {
                if let artistId { items = try await getClient().getArtist(artistId).album ?? []; done = true; return }
                let r = try await getClient().getAlbumList2(type, size: Self.page); items = r; offset = r.count; done = false
            } catch { failed = true }
        }
    }

    private func loadMore() async {
        guard !loadingMore, let have = items else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let more = try? await getClient().getAlbumList2(type, size: Self.page, offset: offset) else { return }
        offset += more.count
        if more.isEmpty { done = true }
        // "random" pages repeat rows — a duplicate id breaks ForEach. ponytail: O(n²) dedupe, fine
        // at watch-sized page counts
        let known = Set(have.map(\.id))
        items = have + more.filter { !known.contains($0.id) }
    }
}

// MARK: - song list (playlist / album / favorites) with tap-to-play + download-all

private let W_PLAYLIST_SORTS: [(key: String, label: String)] =
    [("order", "order"), ("title", "a–z"), ("artist", "artist"), ("added", "added"), ("played", "played")]

struct SongsList: View {
    let source: SongSource
    let title: String
    @Environment(WatchPlayer.self) private var player
    @State private var tracks: [WatchTrack]?
    @State private var failed = false
    @State private var q = ""
    @State private var sortKey = "order"
    @State private var attempt = 0
    private var dl: WatchDownloads { WatchDownloads.shared }

    private var eyebrow: String {
        switch source {
        case .playlist: "Playlist"; case .album: "Album"; case .starred: "Library"
        }
    }
    private var isPlaylist: Bool { if case .playlist = source { true } else { false } }

    /// per-playlist sort (phone scheme: keyed by id, name for smart), then the search filter
    private func shown(_ tracks: [WatchTrack]) -> [WatchTrack] {
        guard isPlaylist else { return tracks }
        var arr: [WatchTrack]
        switch sortKey {
        case "title": arr = tracks.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case "artist": arr = tracks.sorted { $0.artist.localizedCompare($1.artist) == .orderedAscending }
        case "added": arr = tracks.sorted { ($0.created ?? "") > ($1.created ?? "") }
        case "played": arr = tracks.sorted { ($0.played ?? "") > ($1.played ?? "") }
        default: arr = tracks
        }
        let query = q.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            arr = arr.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query) }
        }
        return arr
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                TEHeader(eyebrow, name: title)
                if let tracks, !tracks.isEmpty {
                    if isPlaylist, tracks.count > 1 { playlistTools }
                    downloadRow(tracks)
                    let visible = shown(tracks)
                    // \.offset: a playlist can hold the same song twice, and duplicate ids break ForEach
                    ForEach(Array(visible.enumerated()), id: \.offset) { i, t in
                        Button { player.play(visible, at: i) } label: {
                            HStack(spacing: 6) {
                                Text(String(format: "%02d", i + 1)).font(wmono(10)).foregroundStyle(TE.muted)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(t.title).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                                    Text(t.artist).font(wmono(9)).foregroundStyle(TE.muted).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if dl.hasForActiveServer(t.id) { Icon(name: "dl", size: 10, color: TE.muted) }
                            }
                            .padding(.vertical, 7)
                            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if visible.isEmpty, !q.isEmpty {
                        mono("no matches", 9, upper: false).foregroundStyle(TE.muted).padding(.vertical, 10)
                    }
                } else if tracks != nil {
                    mono("Nothing here", 10, upper: false).foregroundStyle(TE.muted).padding(.vertical, 20)
                } else {
                    teStatus(failed: failed) { attempt += 1 }
                }
            }
            .padding(.horizontal, 2)
        }
        .teScreen()
        .task(id: attempt) {
            failed = false
            do {
                switch source {
                case .playlist(let id):
                    tracks = (try await getClient().getPlaylist(id).entry ?? []).map(WatchTrack.init)
                    sortKey = WatchPrefs.playlistSort[id] ?? WatchPrefs.playlistSort[title] ?? "order"
                case .album(let id):    tracks = (try await getClient().getAlbum(id).song ?? []).map(WatchTrack.init)
                case .starred:          tracks = try await getClient().getStarred2().song.map(WatchTrack.init)
                }
            } catch { failed = true }
        }
    }

    /// search field + sort cycle (session-local; starts from the phone-synced default)
    private var playlistTools: some View {
        HStack(spacing: 6) {
            TextField(String(localized: "search"), text: $q)
                .dataFont(12)
            let label = NSLocalizedString(W_PLAYLIST_SORTS.first { $0.key == sortKey }?.label ?? "order", comment: "")
            Button {
                let keys = W_PLAYLIST_SORTS.map(\.key)
                sortKey = keys[((keys.firstIndex(of: sortKey) ?? 0) + 1) % keys.count]
            } label: {
                // localize the label BEFORE concatenating — the glued "↕ x" never matches the table
                mono("↕ " + label, 9, upper: false)
                    .foregroundStyle(TE.accentText).lineLimit(1)
                    .padding(.horizontal, 6).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 3).fill(TE.panel))
                    .contentShape(Rectangle().inset(by: -4)) // 36pt tall target, 28pt visual
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(Text("Sort")).accessibilityValue(Text(label))
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func downloadRow(_ tracks: [WatchTrack]) -> some View {
        Group {
            if let p = dl.progress {
                // progress is singleton state shown under EVERY list — not a button here, or a tap on
                // a list the user never downloaded cancels someone else's batch (cancel lives on the
                // Downloads page)
                VStack(alignment: .leading, spacing: 4) {
                    mono(String(localized: "Downloading \(p.done)/\(p.total)"), 9).foregroundStyle(TE.muted)
                    teBar(Double(p.done) / Double(max(p.total, 1)))
                }
                .padding(.vertical, 8)
            } else if tracks.allSatisfy({ dl.hasForActiveServer($0.id) }) {
                HStack(spacing: 6) {
                    Icon(name: "check", size: 11, color: TE.muted)
                    mono("Downloaded", 10, tracking: 1.5).foregroundStyle(TE.muted)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
            } else {
                Button { dl.download(tracks) } label: {
                    HStack(spacing: 6) {
                        Icon(name: "dl", size: 12, color: TE.accentText)
                        mono("Download", 10, tracking: 1.5).foregroundStyle(TE.accentText)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
        if !dl.lastError.isEmpty { mono(dl.lastError, 9, upper: false).foregroundStyle(TE.danger) }
    }
}

// MARK: - search (dictation/scribble beats scrolling on a 44mm screen)

struct SearchList: View {
    @Environment(WatchPlayer.self) private var player
    @State private var q = ""
    @State private var songs: [WatchTrack] = []
    @State private var albums: [AlbumDTO] = []
    @State private var attempt = 0   // watchOS commits the whole field at once — submit, no debounce
    @State private var failed = false
    @State private var searched = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                TEHeader("Library", title: "Search")
                TextField(String(localized: "search"), text: $q)
                    .dataFont(12)
                    .onSubmit { attempt += 1 }
                    .padding(.bottom, 4)
                ForEach(albums, id: \.id) { a in
                    NavigationLink(value: LibRoute.songs(.album(a.id), a.name)) {
                        HStack(spacing: 8) {
                            ArtThumb(coverArt: a.coverArt)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.name).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                                Text(a.artist ?? "").font(wmono(9)).foregroundStyle(TE.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 7)
                        .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(songs.enumerated()), id: \.offset) { i, t in
                    Button { player.play(songs, at: i) } label: {
                        HStack(spacing: 8) {
                            ArtThumb(coverArt: t.coverArt)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                                Text(t.artist).font(wmono(9)).foregroundStyle(TE.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if WatchDownloads.shared.hasForActiveServer(t.id) { Icon(name: "dl", size: 10, color: TE.muted) }
                        }
                        .padding(.vertical, 7)
                        .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if failed {
                    teStatus(failed: true) { attempt += 1 }
                } else if searched, songs.isEmpty, albums.isEmpty {
                    mono("no matches", 9, upper: false).foregroundStyle(TE.muted).padding(.vertical, 20)
                }
            }
            .padding(.horizontal, 2)
        }
        .teScreen()
        .task(id: attempt) {
            let query = q.trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { songs = []; albums = []; searched = false; return }
            failed = false
            do {
                let r = try await getClient().search3(query)
                albums = r.album; songs = r.song.map(WatchTrack.init); searched = true
            } catch { failed = true }
        }
    }
}

// MARK: - downloads (List kept for native swipe-to-delete; TE via listRowBackground panels)

struct DownloadsList: View {
    @Environment(WatchPlayer.self) private var player
    @State private var confirmWipe = false
    // swipe-to-delete fights the paged TabView's horizontal swipe; Edit makes a row tap delete
    @State private var editing = false
    private var dl: WatchDownloads { WatchDownloads.shared }

    var body: some View {
        List {
            TEHeader("Library", title: "Downloads")
                .listRowBackground(Color.clear)
            if let p = dl.progress {
                // the row IS the cancel button — without a visible affordance a stray scroll-tap
                // killed the batch, and anyone who wanted to cancel couldn't find how
                Button { dl.cancel() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            mono(String(localized: "Downloading \(p.done)/\(p.total)"), 9).foregroundStyle(TE.muted)
                            Spacer(minLength: 0)
                            mono("✕ " + NSLocalizedString("Cancel", comment: ""), 9).foregroundStyle(TE.accentText)
                        }
                        teBar(Double(p.done) / Double(max(p.total, 1)))
                    }
                }
                .accessibilityLabel(Text("Cancel"))
                .listRowBackground(RoundedRectangle(cornerRadius: 3).fill(TE.panel))
            }
            if !dl.lastError.isEmpty {
                mono(dl.lastError, 9, upper: false).foregroundStyle(TE.danger)
                    .listRowBackground(Color.clear)
            }
            if dl.index.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Rectangle().fill(TE.accent).frame(width: 6, height: 6)
                    mono("No downloads yet", 10, upper: false).foregroundStyle(TE.muted)
                }
                .padding(.vertical, 6)
                .listRowBackground(Color.clear)
            } else {
                ForEach(Array(dl.index.enumerated()), id: \.element.id) { i, t in
                    Button { if editing { dl.delete(t.id) } else { player.play(dl.index, at: i) } } label: {
                        HStack(spacing: 6) {
                            Text(String(format: "%02d", i + 1)).font(wmono(10)).foregroundStyle(TE.muted)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                                Text(t.artist).font(wmono(9)).foregroundStyle(TE.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if editing { Icon(name: "trash", size: 12, color: TE.danger) }
                        }
                    }
                    .accessibilityHint(editing ? Text("Delete") : Text(""))
                    .listRowBackground(RoundedRectangle(cornerRadius: 3).fill(TE.panel))
                }
                .onDelete { idx in
                    let ids = idx.map { dl.index[$0].id } // resolve ids first — deleting shifts indices
                    for id in ids { dl.delete(id) }
                }
                Section {
                    mono(String(localized: "\(WatchDownloads.bytesLabel(dl.usedBytes())) used"), 9, upper: false).foregroundStyle(TE.muted)
                        .listRowBackground(Color.clear)
                    Button { editing.toggle() } label: {
                        mono(editing ? "Done" : "Edit", 10, tracking: 1.5).foregroundStyle(editing ? TE.accentText : TE.ink)
                    }
                    .listRowBackground(RoundedRectangle(cornerRadius: 3).fill(TE.panel))
                    // unconfirmed, this destroys hundreds of MB that took a long BT/Wi-Fi fetch
                    Button(role: .destructive) { confirmWipe = true } label: {
                        HStack(spacing: 6) {
                            Icon(name: "trash", size: 12, color: TE.danger)
                            mono("Delete all", 10, tracking: 1.5).foregroundStyle(TE.danger)
                        }
                    }
                    .listRowBackground(RoundedRectangle(cornerRadius: 3).fill(TE.panel))
                }
            }
        }
        .teScreen()
        .confirmationDialog(Text("Delete all downloads?"), isPresented: $confirmWipe) {
            Button(String(localized: "Delete all"), role: .destructive) { dl.deleteAll() }
        }
    }
}

// MARK: - local (on-watch) player

/// Crown → system volume. WatchKit only routes the Digital Crown to the watch's volume through
/// WKInterfaceVolumeControl; kept 1pt and transparent (its own drawing is a ring over the page), so
/// it is only the input. The level is drawn by VolumeHUD. Needs the crown free: horizontal pages.
struct SystemVolume: WKInterfaceObjectRepresentable {
    func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl {
        let v = WKInterfaceVolumeControl(origin: .local)
        v.focus()
        return v
    }
    func updateWKInterfaceObject(_ obj: WKInterfaceVolumeControl, context: Context) {}
}

/// Volume indicator modelled on the native Now Playing: a vertical capsule on the trailing edge by
/// the crown, filling green from the bottom, speaker glyph beside it; shows for a moment on change.
struct VolumeHUD: View {
    let level: Double
    @Environment(\.isLuminanceReduced) private var dim // Always-On: no transient HUD
    // "-uiTestVolumeHUD 1" pins it visible for screenshots (the simulator can't turn the crown)
    @State private var shown = uiTestFlag("uiTestVolumeHUD")
    @State private var ready = false // ignore the level the page opens with
    @State private var hide: Task<Void, Never>?
    var body: some View {
        let l = max(0, min(level, 1))
        // measured off the native HUD (46mm): top ~42pt from the screen edge, 5×52pt, ~1pt from the edge
        HStack(alignment: .center, spacing: 5) {
            // system green, not the accent: it is the watchOS volume convention, deliberately off-palette
            Image(systemName: l <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13)).foregroundStyle(.green)
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(Color.green).frame(height: 52 * l)
            }
            .frame(width: 5, height: 52)
        }
        .padding(.trailing, 1).padding(.top, 42)
        .opacity(shown && !dim ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: shown)
        .animation(.easeOut(duration: 0.1), value: l)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { try? await Task.sleep(for: .seconds(0.6)); ready = true }
        .onChange(of: level) {
            guard ready else { return }
            shown = true
            hide?.cancel()
            hide = Task {
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { shown = false }
            }
        }
    }
}

/// Which session the Player (and Queue) page follows.
enum PlayerSource {
    case watch, phone

    /// What the pages actually show: the phone only while it has a track, and always when the watch
    /// has nothing (an empty watch player over a live iPhone session was a dead end).
    static func shown(_ s: PlayerSource?, _ player: WatchPlayer, _ link: WatchConnector) -> PlayerSource {
        guard link.np.hasTrack else { return .watch }
        if player.current == nil { return .phone }
        return s ?? initial(player, link)
    }

    static func initial(_ player: WatchPlayer, _ link: WatchConnector) -> PlayerSource {
        if player.playing { return .watch }
        if phoneLive(link) { return .phone }
        if player.current != nil { return .watch }
        return link.np.hasTrack ? .phone : .watch
    }

    // a persisted "playing" snapshot outlives the phone app: only a fresh one (not stale) is live
    static func phoneLive(_ link: WatchConnector) -> Bool { link.np.hasTrack && link.np.playing && !link.stale }
}

/// The player page: ONE page for whatever is playing. On-watch playback wins while it is live;
/// otherwise the iPhone's session is shown (the old separate "remote" page was a second, near-empty
/// player that only made sense once you were already looking at the phone).
struct PlayerPage: View {
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchConnector.self) private var link
    // Sticky: pausing a session keeps its page (and its play button); only the OTHER side starting to
    // play moves it, or the source tag. nil until decided at first appearance. Owned by the root so
    // the Queue page follows the same session.
    @Binding var source: PlayerSource?

    var body: some View {
        let shown = PlayerSource.shown(source, player, link)
        // both sides hold a track: the source tag becomes the switch
        let flip: (() -> Void)? = player.current != nil && link.np.hasTrack
            ? { source = shown == .phone ? .watch : .phone } : nil
        Group {
            if shown == .phone {
                RemoteView(flip: flip)
            } else {
                LocalPlayerView(flip: flip) // also the empty state ("Pick something in Library")
            }
        }
        .onAppear { if source == nil { source = PlayerSource.initial(player, link) } }
        .onChange(of: player.playing) { _, on in if on { source = .watch } }
        .onChange(of: player.playedToken) { source = .watch }
        .onChange(of: PlayerSource.phoneLive(link)) { _, live in if live && !player.playing { source = .phone } }
    }
}

/// Mono tag in the art row's corner: which device this screen plays on. With both sessions live it
/// lists both (the inactive one muted) and a tap switches.
struct SourceTag: View {
    let active: PlayerSource
    let flip: (() -> Void)?
    var body: some View {
        let label = active == .watch ? Text("Playing on Watch") : Text("Controlling iPhone")
        if let flip {
            Button(action: flip) {
                tags.padding(.trailing, 10).padding(.bottom, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityHint(active == .watch ? Text("Show iPhone") : Text("Show Watch"))
        } else {
            tags.accessibilityElement(children: .ignore).accessibilityLabel(label)
        }
    }
    private var tags: some View {
        VStack(alignment: .leading, spacing: 2) {
            if flip != nil || active == .watch {
                mono("Watch", 8, tracking: 1.5).foregroundStyle(active == .watch ? TE.accentText : TE.muted)
            }
            if flip != nil || active == .phone {
                mono("iPhone", 8, tracking: 1.5).foregroundStyle(active == .phone ? TE.accentText : TE.muted)
            }
        }
    }
}

/// Favorite toggle beside the artist line: small glyph, finger-sized target.
struct StarKey: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Icon(name: "star", size: 12, color: on ? TE.accentText : TE.muted, filled: on)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle().inset(by: -8)) // 42×38 target without growing the row
        }
        .buttonStyle(.plain).accessibilityLabel(iconLabel("star")).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Shuffle / repeat as the iPhone player's tiles (panel square, accent wash when active). Full: side
/// by side on the Queue page. Compact: a small stack in the remote player's art row.
struct ModeTiles: View {
    let shuffle: Bool
    let repeatMode: Int // 0 off, 1 all, 2 one
    var compact = false
    let toggleShuffle: () -> Void
    let cycleRepeat: () -> Void
    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            tile("shuffle", on: shuffle, one: false, action: toggleShuffle)
            tile("repeat", on: repeatMode != 0, one: repeatMode == 2, action: cycleRepeat)
        }
    }
    private func tile(_ icon: String, on: Bool, one: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Icon(name: icon, size: compact ? 12 : 16, color: on ? TE.accentText : TE.muted)
                if one { Text("1").font(wmono(7)).foregroundStyle(TE.accentText).offset(y: compact ? -9 : -11) }
            }
            .frame(width: compact ? 28 : nil, height: compact ? 28 : 34)
            .frame(maxWidth: compact ? nil : .infinity)
            .background(RoundedRectangle(cornerRadius: compact ? 3 : 4).fill(on ? TE.accent.opacity(0.18) : TE.panel))
            .contentShape(Rectangle().inset(by: compact ? -5 : 0)) // compact: 38pt target
        }
        .buttonStyle(.plain).accessibilityLabel(iconLabel(icon)).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Armpit transport: flat prev / next around the accent play square (the app's own look), with the
/// flat TE progress bar above it — tap it to seek.
struct TransportRow: View {
    let playing: Bool
    let frac: Double
    let duration: Double
    let prev: () -> Void
    let toggle: () -> Void
    let next: () -> Void
    let seek: (Double) -> Void
    @Environment(\.isLuminanceReduced) private var dim // Always-On: outline key, dimmed accent
    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { g in
                teBar(frac, dim ? TE.accent.opacity(0.5) : TE.accent)
                    .frame(maxHeight: .infinity, alignment: .center)
                    .contentShape(Rectangle()) // the whole band taps, not the 3pt bar
                    // a tap, not a drag: a zero-distance drag also caught the start of every page swipe
                    .onTapGesture { p in seek(p.x / max(g.size.width, 1)) }
            }
            .frame(height: 18)
            .accessibilityElement()
            .accessibilityLabel(Text("Seek"))
            .accessibilityAdjustableAction { dir in
                guard duration > 0 else { return }
                seek(frac + (dir == .increment ? 15 : -15) / duration)
            }
            HStack(spacing: 12) {
                Button(action: prev) {
                    Icon(name: "prev", size: 16, color: TE.ink).frame(width: 40, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(iconLabel("prev"))
                Button(action: toggle) {
                    Icon(name: playing ? "pause" : "play", size: 18, color: dim ? TE.accentText : TE.onAccent)
                        .frame(width: 44, height: 40)
                        .background {
                            let key = RoundedRectangle(cornerRadius: 5) // DESIGN: main play key
                            if dim { key.stroke(TE.accent, lineWidth: 1) } else { key.fill(TE.accent) }
                        }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(playing ? Text("Pause") : Text("Play"))
                Button(action: next) {
                    Icon(name: "next", size: 16, color: TE.ink).frame(width: 40, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(iconLabel("next"))
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// The on-watch player is one fixed screen (no scrolling), like Apple Music's: art, title, artist,
/// transport. The Digital Crown belongs to the volume, so nothing on this page may scroll.
struct LocalPlayerView: View {
    @Environment(WatchPlayer.self) private var player
    var flip: (() -> Void)? = nil // non-nil when the iPhone also has a session to switch to

    var body: some View {
        Group {
            if let t = player.current {
                VStack(spacing: 3) {
                    ArtThumb(coverArt: t.coverArt, size: 60)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .topLeading) { SourceTag(active: .watch, flip: flip) }
                    Text(t.title).dataFont(13).foregroundStyle(TE.ink)
                        .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                    if player.needsRoute {
                        mono("Connect Bluetooth headphones", 9, upper: false)
                            .foregroundStyle(TE.muted).lineLimit(1).minimumScaleFactor(0.8)
                    } else if player.streamError {
                        // otherwise a dead stream renders as a "playing" player frozen at 0:00
                        mono("Can't stream — check server", 9, upper: false)
                            .foregroundStyle(TE.danger).lineLimit(1).minimumScaleFactor(0.8)
                    } else {
                        HStack(spacing: 4) {
                            Text(t.artist).font(wmono(10)).foregroundStyle(TE.accentText).lineLimit(1).minimumScaleFactor(0.85)
                            StarKey(on: t.star) { player.toggleStar() }
                        }
                    }
                    Spacer(minLength: 0)
                    TransportRow(playing: player.playing, frac: t.sec > 0 ? player.elapsed / Double(t.sec) : 0, duration: Double(t.sec),
                                 prev: { player.prev() }, toggle: { player.toggle() }, next: { player.next() },
                                 seek: { player.seek(frac: $0) })
                }
                .padding(.horizontal, 6).padding(.bottom, 2)
                .background { SystemVolume().frame(width: 1, height: 1).opacity(0.01) }
            } else {
                VStack(spacing: 6) {
                    Rectangle().fill(TE.accent).frame(width: 10, height: 10)
                    mono("Nothing playing", 11, tracking: 2).foregroundStyle(TE.ink)
                    // a stop nobody asked for (server switched on the phone) names its reason
                    if !player.stopNote.isEmpty {
                        mono(player.stopNote, 9, upper: false).foregroundStyle(TE.ink).multilineTextAlignment(.center)
                    }
                    mono(player.needsRoute ? "Connect Bluetooth headphones" : "Pick something in Library", 9, upper: false)
                        .foregroundStyle(TE.muted).multilineTextAlignment(.center)
                }
                .padding()
            }
        }
        .teScreen()
        // screen-relative (by the crown), not content-relative: spans the safe area like the native HUD
        .overlay(alignment: .topTrailing) {
            if player.current != nil { VolumeHUD(level: WatchVolume.shared.level).ignoresSafeArea() }
        }
    }
}

// MARK: - queue (replaces the system NowPlayingView page)

struct QueueView: View {
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchConnector.self) private var link
    let source: PlayerSource? // the Player page's session: this page lists the same one
    @State private var editing = false // tap a row to remove it (no swipe: it fights the page swipe)

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(spacing: 0) {
                TEHeader("Queue", title: "Up Next")
                if PlayerSource.shown(source, player, link) == .phone { phoneQueue } else { watchQueue }
            }
            .padding(.horizontal, 2)
        }
        .teScreen()
        // "what's next?" is the whole point of this page — a 30-track queue shouldn't need scrolling
        .onAppear { proxy.scrollTo(max(player.index - 1, 0), anchor: .top) }
        }
    }

    /// The iPhone's session: its modes (sent to the phone) and the titles it pushes. Jump, remove,
    /// AutoPlay and Clear act on the watch queue only, so they stay off this view.
    @ViewBuilder private var phoneQueue: some View {
        if let sh = link.phoneShuffle, let rp = link.phoneRepeat {
            ModeTiles(shuffle: sh, repeatMode: rp,
                      toggleShuffle: { link.sendMode("shuffle") }, cycleRepeat: { link.sendMode("repeat") })
                .disabled(!link.reachable).opacity(link.reachable ? 1 : 0.4)
                .padding(.bottom, 6)
        }
        mono("on iPhone", 9, upper: false).foregroundStyle(TE.accentText)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 2)
        if link.np.upNext.isEmpty {
            mono("Nothing here", 10, upper: false).foregroundStyle(TE.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
        } else {
            ForEach(Array(link.np.upNext.enumerated()), id: \.offset) { i, title in
                HStack(spacing: 6) {
                    Text(String(format: "%02d", i + 1)).font(wmono(10))
                        .foregroundStyle(TE.muted).frame(width: 16, alignment: .leading)
                    Text(title).dataFont(12).foregroundStyle(TE.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
                .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
            }
        }
    }

    @ViewBuilder private var watchQueue: some View {
        ModeTiles(shuffle: player.shuffle, repeatMode: player.repeatMode.rawValue,
                  toggleShuffle: { player.toggleShuffle() }, cycleRepeat: { player.cycleRepeat() })
            .padding(.bottom, 6)
        if player.queue.isEmpty {
            mono("Nothing playing", 10, tracking: 2).foregroundStyle(TE.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
        } else {
            ForEach(Array(player.queue.enumerated()), id: \.offset) { i, t in
                let removable = editing && i != player.index
                Button { if removable { player.remove(at: i) } else { player.jump(to: i) } } label: {
                    HStack(spacing: 6) {
                        if i == player.index {
                            Rectangle().fill(TE.accent).frame(width: 6, height: 6)
                                .frame(width: 16, alignment: .leading)
                        } else {
                            Text(String(format: "%02d", i + 1)).font(wmono(10))
                                .foregroundStyle(TE.muted).frame(width: 16, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title).dataFont(12)
                                .foregroundStyle(i == player.index ? TE.accentText : TE.ink).lineLimit(1)
                            Text(t.artist).font(wmono(9)).foregroundStyle(TE.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if removable { Icon(name: "trash", size: 12, color: TE.danger) }
                    }
                    .padding(.vertical, 7)
                    .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(removable ? Text("Remove") : Text(""))
                .id(i)
            }
        }
        // autoplay keeps the music going with similar songs after the queue ends;
        // the accent square is the on/off state — no room for an On/Off label
        Button { player.autoplay.toggle() } label: {
            HStack(spacing: 8) {
                Rectangle().fill(player.autoplay ? TE.accent : TE.track).frame(width: 6, height: 6)
                mono("AutoPlay", 12, tracking: 1.5).foregroundStyle(player.autoplay ? TE.ink : TE.muted)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(player.autoplay ? .isSelected : []) // state is colour-only otherwise
        if player.queue.count > 1 {
            Button { editing.toggle() } label: {
                HStack(spacing: 8) {
                    Icon(name: "list", size: 12, color: editing ? TE.accentText : TE.muted)
                    mono(editing ? "Done" : "Edit", 12, tracking: 1.5).foregroundStyle(editing ? TE.accentText : TE.muted)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        if player.index + 1 < player.queue.count {
            Button { player.clearUpNext() } label: {
                HStack(spacing: 8) {
                    Icon(name: "trash", size: 12, color: TE.muted)
                    mono("Clear", 12, tracking: 1.5).foregroundStyle(TE.muted)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

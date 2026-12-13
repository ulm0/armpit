import SwiftUI

// Port of src/screens/Library.tsx — 8 sub-views with sort + section hiding.

private let LIB_PAD: CGFloat = 22

struct LibraryView: View {
    private var m: AppModel { AppModel.shared }
    @State private var albums: [UAlbum] = []
    @State private var artists: [UArtist] = []
    @State private var songs: [UTrack] = []
    @State private var genres: [UGenre] = []
    @State private var radios: [URadio] = []
    @State private var podcasts: [UPodcast] = []
    @State private var favAlbums: [UAlbum] = []
    @State private var favSongs: [UTrack] = []
    @State private var loading = false
    @State private var loadError = false
    @State private var colW: CGFloat = 0
    @State private var deleting: URadio? // station delete asks first: there is no undo
    private var TILE: CGFloat { gridTile(colW) }

    private var offline: Bool { m.toggles.offline }
    private var tab: String { offline ? "downloads" : m.libTab.rawValue }
    private var downloads: [UTrack] {
        DataStore.sortTracks(DataStore.mapOffline(m.offlineForServer), m.sort.downloads == "artist" ? "artist" : "title")
    }

    private var segs: [(String, String)] {
        let all: [(String, String)] = [("favorites", "Favorites"), ("albums", "Albums"), ("artists", "Artists"),
            ("songs", "Songs"), ("genres", "Genres"), ("radio", "Radio"), ("podcasts", "Podcasts"), ("downloads", "Downloads")]
        if offline { return [("downloads", "Downloads")] }
        return all.filter { id, _ in
            ["favorites", "albums", "artists", "downloads"].contains(id) ||
            (id == "songs" && m.sections.songs) || (id == "genres" && m.sections.genres) ||
            // podcastsUnsupported: Navidrome answers every podcast endpoint 501 — the tab can never load
            (id == "radio" && m.sections.radio) || (id == "podcasts" && m.sections.podcasts && !m.podcastsUnsupported)
        }
    }

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    mono(offline ? "Library · Offline" : "Library", 10, tracking: 3).foregroundStyle(th.accentText)
                    displayText(offline ? "downloads" : "browse").foregroundStyle(th.T.ink)
                }
                Spacer()
                if SORT_OPTS[tab] != nil {
                    Button { m.showSort = true } label: {
                        mono("↕ " + sortLabel(tab, sortKey(tab)), 9, tracking: 1, upper: false).foregroundStyle(th.T.muted)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }

            // wide: a mouse wheel can't scroll sideways — the indicator is the way across
            ScrollView(.horizontal, showsIndicators: isWideLayout) {
                HStack(spacing: 6) {
                    ForEach(segs, id: \.0) { id, label in
                        let on = tab == id
                        Button { m.libTab = LibTab(rawValue: id) ?? .albums } label: {
                            mono(label, 10, tracking: 1.5).foregroundStyle(on ? th.onAccent : th.T.muted)
                                .padding(.horizontal, 14).frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.T.panel))
                                .overlay(on ? nil : RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                        }.buttonStyle(.plain)
                        .accessibilityAddTraits(on ? [.isSelected] : []) // active segment was conveyed by color alone
                    }
                }
            }.padding(.vertical, 18)

            content(th)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { colW = $0 }
        .padding(.horizontal, LIB_PAD).padding(.top, 4)
        .task(id: tab + sortKey(tab) + (offline ? "1" : "0") + "\(m.dataStamp)") { await load() }
    }

    private func sortKey(_ t: String) -> String {
        switch t { case "albums": return m.sort.albums; case "artists": return m.sort.artists
        case "songs": return m.sort.songs; case "genres": return m.sort.genres
        case "favorites": return m.sort.favorites; case "downloads": return m.sort.downloads; default: return "" }
    }

    @ViewBuilder private func content(_ th: Theme) -> some View {
        switch tab {
        case "favorites": favorites(th)
        case "albums":
            LazyVGrid(columns: cols2, spacing: 16) {
                ForEach(Array(albums.enumerated()), id: \.1.id) { i, a in AlbumTile(a: a, index: i, tile: TILE, theme: th) { m.openAlbum(a.id) } }
            }
            if albums.isEmpty { emptyLabel("no albums", th) }
        case "artists":
            LazyVStack(spacing: 0) { ForEach(artists) { a in ArtistRow(a: a, theme: th) { m.openArtist(a.id) } } }
            if artists.isEmpty { emptyLabel("no artists", th) }
        case "songs": songList(songs, th, empty: "no songs")
        case "downloads": songList(downloads, th, empty: "nothing downloaded")
        case "genres":
            LazyVGrid(columns: isWideLayout ? [GridItem(.adaptive(minimum: 200), spacing: 10)] : [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(genres) { g in
                    Button { m.openGenre(g.name) } label: {
                        VStack(alignment: .leading) {
                            Text(g.name.lowercased()).dataFont(15).foregroundStyle(th.T.ink)
                            Spacer()
                            mono(String(localized: "\(g.count) albums"), 9, tracking: 1).foregroundStyle(th.T.muted)
                        }.padding(14).frame(height: 74, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }
            if genres.isEmpty { emptyLabel("no genres", th) }
        case "radio":
            // station management is an admin-only endpoint on every server that implements it
            if m.isAdmin {
                Button { m.editRadio = nil; m.showRadioEdit = true } label: {
                    HStack(spacing: 7) { Text("+").dataFont(16).foregroundStyle(th.accentText); mono("New station", 10, tracking: 1.5).foregroundStyle(th.accentText) }
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                }.buttonStyle(.plain).padding(.bottom, 8)
            }
            VStack(spacing: 0) {
                ForEach(radios) { r in
                    Button { Playback.shared.playRadio(r) } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 3).fill(Color(hex: Tok.Light.ink)).frame(width: 40, height: 40).overlay(Icon(name: "radioBig", size: 18, color: Color(hex: legible(th.accentHex, on: Tok.Light.ink))))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1)
                                mono(r.sub, 10, tracking: 0.5, verbatim: true).foregroundStyle(th.T.muted)
                            }
                            Spacer()
                        }.padding(.vertical, 13).padding(.horizontal, 4).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .contextMenu { if m.isAdmin {
                        Button("Edit") { m.editRadio = r; m.showRadioEdit = true }
                        Button("Delete", role: .destructive) { deleting = r }
                    } }
                }
            }
            if radios.isEmpty { emptyLabel("no stations", th) }
            Color.clear.frame(height: 0)
                .confirmationDialog(Text(String(localized: "Delete \"\(deleting?.name ?? "")\"? This can't be undone.")),
                                    isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { if let r = deleting { deleteRadio(r) }; deleting = nil }
                }
        case "podcasts":
            LazyVGrid(columns: cols2, spacing: 16) { ForEach(podcasts) { p in podcastTile(p, th) } }
            if podcasts.isEmpty { emptyLabel("no podcasts", th) }
        default: EmptyView()
        }
    }

    private var cols2: [GridItem] { albumGridCols }

    @ViewBuilder private func favorites(_ th: Theme) -> some View {
        if !favAlbums.isEmpty {
            LazyVGrid(columns: cols2, spacing: 16) {
                ForEach(Array(favAlbums.enumerated()), id: \.1.id) { i, a in AlbumTile(a: a, index: i, tile: TILE, theme: th) { m.openAlbum(a.id) } }
            }
        }
        if !favSongs.isEmpty {
            sectionLabel("Songs", th).padding(.top, favAlbums.isEmpty ? 0 : 14).padding(.bottom, 6)
            LazyVStack(spacing: 0) {
                ForEach(Array(favSongs.enumerated()), id: \.1.id) { i, s in
                    TrackRow(t: s, theme: th, onTap: { Playback.shared.play(favSongs.map(DataStore.toQ), i) }, onMenu: { m.openTrackMenu(DataStore.toQ(s)) })
                }
            }
        }
        if favAlbums.isEmpty && favSongs.isEmpty { emptyLabel("nothing starred", th) }
    }

    @ViewBuilder private func songList(_ items: [UTrack], _ th: Theme, empty: String) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.1.id) { i, s in
                TrackRow(t: s, theme: th, onTap: { Playback.shared.play(items.map(DataStore.toQ), i) }, onMenu: { m.openTrackMenu(DataStore.toQ(s)) })
            }
        }
        if items.isEmpty { emptyLabel(empty, th) }
    }

    @ViewBuilder private func podcastTile(_ p: UPodcast, _ th: Theme) -> some View {
        Button { m.openPodcast(p.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Art(color: p.color, coverArt: p.coverArt, width: TILE, height: TILE, radius: 4)
                Text(p.title).dataFont(13.5).foregroundStyle(th.T.ink).lineLimit(1).padding(.top, 8)
                mono(String(localized: "\(p.eps) episodes"), 10, tracking: 0.3, upper: false).foregroundStyle(th.T.muted).padding(.top, 1)
            }
        }.buttonStyle(.plain)
    }

    private func deleteRadio(_ r: URadio) {
        Task {
            do { try await getClient().deleteInternetRadioStation(r.id); m.bumpData(); m.showToast("Station deleted") }
            catch { m.showToast("Delete failed") }
        }
    }

    private func emptyLabel(_ s: String, _ th: Theme) -> some View {
        // a failed fetch must not masquerade as a genuinely empty library
        mono(loading ? "loading…" : (loadError ? "couldn't load — check connection · or turn on offline mode" : s), 10, tracking: 1).foregroundStyle(th.T.muted).padding(.vertical, 24).retryOnTap(!loading && loadError)
    }

    private func load() async {
        if offline || m.server == nil { return }
        loading = true; loadError = false; defer { loading = false }
        do {
            switch tab {
            case "favorites": let r = try await DataStore.starred(sort: m.sort.favorites); favAlbums = r.albums; favSongs = r.songs
            case "albums": albums = try await DataStore.libraryAlbums(sort: m.sort.albums, key: "\(m.server?.id ?? "")|\(m.sort.albums)|\(m.refreshStamp)")
            case "artists": artists = try await DataStore.artists(sort: m.sort.artists)
            case "songs": songs = try await DataStore.librarySongs(sort: m.sort.songs, key: "\(m.server?.id ?? "")|\(m.refreshStamp)")
            case "genres": genres = try await DataStore.genres(sort: m.sort.genres)
            case "radio": radios = try await DataStore.radios()
            case "podcasts": podcasts = try await DataStore.podcasts()
            default: break
            }
        } catch { if !Task.isCancelled { loadError = true } } // a tab switch cancels the old fetch — not an error
    }
}

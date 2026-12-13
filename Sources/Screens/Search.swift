import SwiftUI

// Port of src/screens/Search.tsx

struct SearchView: View {
    private var m: AppModel { AppModel.shared }
    @State private var q = ""
    @State private var artists: [UArtist] = []
    @State private var albums: [UAlbum] = []
    @State private var songs: [UTrack] = []
    @State private var loading = false
    @State private var loadingMore = false
    @State private var lastPage = 0 // songs the server returned last time: dedupe makes songs.count lie
    @State private var loadError = false
    @FocusState private var focused: Bool
    private static var seenFocus = 0 // last ⌘F request already honoured (see onAppear)

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            mono("Search", 10, tracking: 3).foregroundStyle(th.accentText)
            displayText("find").foregroundStyle(th.T.ink).padding(.bottom, 16)

            HStack(spacing: 10) {
                Icon(name: "search", size: 18, color: th.T.muted)
                TextField("artists, songs…", text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .dataFont(16).foregroundStyle(th.T.ink).tint(th.accentText)
                    .focused($focused)
                    .submitLabel(.search)
                    // a query answered by just reading the list was never remembered
                    .onSubmit { m.addRecentSearch(q); focused = false }
                if !q.isEmpty {
                    Button { q = "" } label: { mono("CLEAR", 9, tracking: 1).foregroundStyle(th.T.muted).padding(.leading, 10).teHit() }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))

            if q.trimmingCharacters(in: .whitespaces).isEmpty && !m.recentSearches.isEmpty {
                HStack { sectionLabel("Recent", th); Spacer(); Button { m.clearRecentSearches() } label: { mono("CLEAR", 9, tracking: 1).foregroundStyle(th.accentText) }.buttonStyle(.plain) }
                    .padding(.top, 22).padding(.bottom, 8)
                ForEach(m.recentSearches, id: \.self) { term in
                    Button { q = term } label: {
                        HStack(spacing: 12) { Icon(name: "search", size: 15, color: th.T.muted); Text(term).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1); Spacer(); Text("↑").foregroundStyle(th.T.muted).accessibilityHidden(true) }
                            .padding(.vertical, 10).padding(.horizontal, 4).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } else if q.trimmingCharacters(in: .whitespaces).isEmpty {
                // first visit: an empty field over a blank screen read as broken
                mono("type to search your library", 9.5, tracking: 0.5, upper: false).foregroundStyle(th.T.muted).padding(.top, 22)
            }

            if !artists.isEmpty {
                sectionLabel("Artists", th).padding(.top, 22).padding(.bottom, 8)
                ForEach(artists) { a in ArtistRow(a: a, theme: th) { m.addRecentSearch(q); m.openArtist(a.id) } }
            }
            if !albums.isEmpty {
                sectionLabel("Albums", th).padding(.top, 22).padding(.bottom, 8)
                ForEach(albums) { a in
                    Button { m.addRecentSearch(q); m.openAlbum(a.id) } label: {
                        HStack(spacing: 12) {
                            Art(color: a.color, coverArt: a.coverArt, size: 42, radius: 3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1)
                                mono(a.artist + (a.year.isEmpty ? "" : " · \(a.year)"), 10, tracking: 0, upper: false, verbatim: true).foregroundStyle(th.T.muted).lineLimit(1)
                            }
                            Spacer(); Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true)
                        }.padding(.vertical, 9).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .contextMenu { albumActions(a) } // same long-press actions as the album tiles
                }
            }
            if !songs.isEmpty {
                sectionLabel("Songs", th).padding(.top, 22).padding(.bottom, 8)
                LazyVStack(spacing: 0) {
                    ForEach(Array(songs.enumerated()), id: \.1.id) { i, sg in
                        TrackRow(t: sg, theme: th, onTap: { m.addRecentSearch(q); Playback.shared.play(songs.map(DataStore.toQ), i) },
                                 onMenu: { m.openTrackMenu(DataStore.toQ(sg)) })
                    }
                }
                // full page back = there is probably more; the server pages songs only
                if !m.toggles.offline && lastPage == SONG_PAGE {
                    Button { Task { await more() } } label: {
                        mono(loadingMore ? "loading…" : "Load more", 10, tracking: 1.5).foregroundStyle(th.accentText)
                            .frame(maxWidth: .infinity).frame(height: 44)
                    }.buttonStyle(.plain).disabled(loadingMore)
                }
            }
            if !q.trimmingCharacters(in: .whitespaces).isEmpty && artists.isEmpty && albums.isEmpty && songs.isEmpty {
                // a dead connection used to read as "no results" — indistinguishable from a real miss;
                // and the first keystroke used to render a blank screen for debounce + network time
                mono(loading ? "searching…" : loadError ? "couldn't load — check connection" : "no results", 10, tracking: 1)
                    .foregroundStyle(th.T.muted).padding(.vertical, 24)
            }
        }
        .padding(.horizontal, 22).padding(.top, 4)
        .task(id: q) { await run() }
        // ⌘F switches to this tab; raising the keyboard on every tab entry would be a phone regression
        #if targetEnvironment(macCatalyst)
        .onAppear { focused = true }
        #else
        // iPad + hardware keyboard: ⌘F mounts this tab AFTER bumping searchFocus, so onChange never
        // sees it - consume the pending request on appear instead
        .onAppear { if m.searchFocus != Self.seenFocus { Self.seenFocus = m.searchFocus; focused = true } }
        #endif
        // ⌘F while already on this tab: re-raise the field (onAppear won't re-fire)
        .onChange(of: m.searchFocus) { Self.seenFocus = m.searchFocus; focused = true }
    }

    private func run() async {
        let query = q.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, m.server != nil else { artists = []; albums = []; songs = []; loadError = false; return }
        // offline is a mode the user chose, not an empty library: search what's on disk
        if m.toggles.offline {
            artists = []; albums = []; loadError = false
            songs = DataStore.mapOffline(m.offlineForServer).filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
            }
            return
        }
        loading = true; defer { loading = false }
        try? await Task.sleep(nanoseconds: 250_000_000) // debounce
        if q.trimmingCharacters(in: .whitespaces) != query { return }
        loadError = false
        // the arrays are NOT cleared up front: that flashes the list empty on every keystroke, and the
        // 250ms debounce above already drops stale queries
        do { let r = try await DataStore.search(query, songCount: SONG_PAGE); artists = r.artists; albums = r.albums; songs = r.songs; lastPage = r.songs.count }
        catch { if !Task.isCancelled { loadError = true } }
    }

    private func more() async {
        let query = q.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !loadingMore else { return }
        loadingMore = true; defer { loadingMore = false }
        // ids can repeat across pages when the index shifts mid-browse — dedupe or ForEach breaks
        let r = try? await DataStore.search(query, songOffset: songs.count, songCount: SONG_PAGE)
        // the user typed a new query during the fetch: this page belongs to the old one
        guard q.trimmingCharacters(in: .whitespaces) == query else { return }
        guard let r else { m.showToast("Couldn't load more"); return }
        let seen = Set(songs.map(\.id))
        songs += r.songs.filter { !seen.contains($0.id) }
        lastPage = r.songs.count
    }
}

private let SONG_PAGE = 20

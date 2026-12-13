import SwiftUI

// Search: flat field (HiddenEntry keyboard, same pattern as TVConnect) → search3 in three
// sections: Artists (→ artist detail), Albums (→ TrackList), Songs (play from that index).
// Recent searches sync with the phone (PersistedState.recentSearches).

struct SearchView: View {
    @Environment(TVPlayer.self) private var player
    @State private var query = ""
    @State private var editing = false
    @State private var found: (artist: [ArtistDTO], album: [AlbumDTO], song: [SongDTO])?
    @State private var failed = false
    // argument-domain hook ("-uiTestArtist <name>"): the sim takes no key events, so tooling
    // reaches the artist screen by pre-searching and pushing the first artist hit
    @State private var autoArtist: ArtistDTO?
    @State private var confirmClear = false
    private let prefs = TVPrefs.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                TVTitle("Search", "find")
                    .padding(.horizontal, 64)
                field
                    .padding(.horizontal, 64)
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !prefs.recentSearches.isEmpty {
                    recents
                }
                if failed {
                    Text("Couldn't load")
                        .font(.custom("JetBrainsMono-Regular", size: 28)).foregroundStyle(TE.muted)
                        .padding(.horizontal, 64)
                } else if found == nil, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // the previous result set used to stay on screen for the whole request — the TV
                    // looked frozen while the server worked
                    ProgressView().padding(.horizontal, 64)
                } else if let f = found {
                    if f.artist.isEmpty, f.album.isEmpty, f.song.isEmpty {
                        Text("No results")
                            .font(.custom("JetBrainsMono-Regular", size: 28)).foregroundStyle(TE.muted)
                            .padding(.horizontal, 64)
                    }
                    if !f.artist.isEmpty {
                        header("Artists")
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 36) {
                                ForEach(f.artist, id: \.id) { a in
                                    VStack(alignment: .leading, spacing: 10) {
                                        NavigationLink { TVArtistView(artist: a) } label: {
                                            TVArt(coverArt: a.coverArt)
                                        }
                                        .buttonStyle(TECardStyle(circle: true))
                                        .accessibilityLabel(Text(verbatim: a.name)) // art-only link
                                        Text(a.name)
                                            .font(.system(size: 22))
                                            .foregroundStyle(TE.ink).lineLimit(1)
                                    }
                                    .frame(width: 240)
                                }
                            }
                            .padding(.horizontal, 64).padding(.vertical, 28)
                        }
                        .scrollClipDisabled()
                    }
                    if !f.album.isEmpty {
                        header("Albums")
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 36) {
                                ForEach(f.album, id: \.id) { AlbumCell(album: $0, width: 240) }
                            }
                            .padding(.horizontal, 64).padding(.vertical, 28)
                        }
                        .scrollClipDisabled()
                    }
                    if !f.song.isEmpty {
                        header("Songs")
                        LazyVStack(spacing: 0) {
                            ForEach(Array(f.song.enumerated()), id: \.offset) { i, t in
                                TVSongRow(t: t) {
                                    player.play(f.song, at: i)
                                } onStar: { on in
                                    for j in f.song.indices where f.song[j].id == t.id { found?.song[j].starred = on ? "1" : nil }
                                }
                            }
                            TVHoldHint().frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 64)
                    }
                }
            }
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .teScreen()
        .alert("Clear recent searches?", isPresented: $confirmClear) {
            Button("clear", role: .destructive) { prefs.recentSearches = [] }
            Button("Cancel", role: .cancel) {}
        }
        .navigationDestination(isPresented: Binding(get: { autoArtist != nil },
                                                    set: { if !$0 { autoArtist = nil } })) {
            if let autoArtist { TVArtistView(artist: autoArtist) }
        }
        .task {
            guard let q = uiTestString("uiTestArtist"), !q.isEmpty else { return }
            if let f = try? await getClient().search3(q), let a = f.artist.first { autoArtist = a }
        }
        .task(id: query) {
            failed = false
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { found = nil; return }
            found = nil
            do {
                found = try await getClient().search3(q)
                prefs.addRecentSearch(q) // query only changes on keyboard commit / chip tap
            } catch { failed = true }
        }
    }

    // recent-search chips (phone parity: tap re-runs the search, CLEAR wipes)
    private var recents: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                header("Recent")
                Spacer(minLength: 0)
                Button { confirmClear = true } label: {
                    Text("clear")
                        .font(.custom("JetBrainsMono-Regular", size: 22)).textCase(.uppercase)
                        .foregroundStyle(TE.accentText)
                        .padding(.horizontal, 24).frame(height: 52)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))
                .padding(.trailing, 64)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(prefs.recentSearches, id: \.self) { term in
                        Button { query = term } label: {
                            Text(verbatim: term)
                                .font(.system(size: 22))
                                .foregroundStyle(TE.ink).lineLimit(1)
                                .padding(.horizontal, 28).frame(height: 56)
                        }
                        .buttonStyle(TEButtonStyle(scale: 1.02))
                    }
                }
                .padding(.horizontal, 64).padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
    }

    private var field: some View {
        Button { editing = true } label: {
            HStack(spacing: 16) {
                Image(systemName: "magnifyingglass").font(.body).foregroundStyle(TE.muted)
                if query.isEmpty {
                    Text("Search").foregroundStyle(TE.muted)
                } else {
                    Text(verbatim: query).foregroundStyle(TE.ink)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 28))
            .lineLimit(1)
            .padding(.horizontal, 24)
            .frame(height: 72)
        }
        .buttonStyle(TEButtonStyle(scale: 1.01))
        .background(
            HiddenEntry(label: "Search", text: $query, editing: $editing)
                .frame(width: 1, height: 1)
                .opacity(0.02)
        )
    }

    private func header(_ title: LocalizedStringKey) -> some View { tvSection(title).padding(.horizontal, 64) }
}

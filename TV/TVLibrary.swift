import SwiftUI

// Library: phone-style section chips (Albums · Artists · Playlists · Favorites · Songs · Genres · Podcasts)
// switching the content below — one tab instead of five.

struct LibraryView: View {
    private enum Section: String, CaseIterable {
        case albums = "Albums", artists = "Artists", playlists = "Playlists", favorites = "Favorites",
             songs = "Songs", genres = "Genres", podcasts = "Podcasts"
    }
    // argument-domain override ("-libSection favorites") so tooling can open a section directly
    @State private var section: Section =
        Section(rawValue: (UserDefaults.standard.string(forKey: "libSection") ?? "").capitalized) ?? .albums
    private let prefs = TVPrefs.shared

    /// browse-sections toggles hide their chip (favorites rides the phone's "favorite button")
    private var visible: [Section] {
        Section.allCases.filter {
            switch $0 {
            case .favorites: prefs.showRatings
            case .songs: prefs.secSongs
            case .genres: prefs.secGenres
            case .podcasts: prefs.secPodcasts
            default: true
            }
        }
    }

    var body: some View {
        let chips = visible
        let active = chips.contains(section) ? section : .albums // section hidden mid-session → albums
        VStack(alignment: .leading, spacing: 0) {
            TVTitle("Library", "browse")
                .padding(.horizontal, 64).padding(.top, 30)
            HStack(spacing: 14) {
                ForEach(chips, id: \.self) { s in
                    TEChip(LocalizedStringKey(s.rawValue), on: active == s) { section = s }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 64).padding(.top, 20).padding(.bottom, 10)
            .focusSection()

            switch active {
            case .albums: AlbumsGrid()
            case .artists: ArtistsListView()
            case .playlists: PlaylistsList()
            case .favorites: FavoritesView()
            case .songs: SongsView()
            case .genres: GenresView()
            case .podcasts: PodcastsView()
            }
        }
        .teScreen()
    }
}

// MARK: - favorites (getStarred2: starred ALBUMS grid + starred songs below — phone composition)

struct FavoritesView: View {
    @Environment(TVPlayer.self) private var player
    @State private var albums: [AlbumDTO]?
    @State private var songs: [SongDTO] = []
    @State private var failed = false
    @State private var attempt = 0
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 36), count: 6)

    var body: some View {
        Group {
            if let albums {
                if albums.isEmpty && songs.isEmpty {
                    Text("nothing starred")
                        .font(.custom("JetBrainsMono-Regular", size: 28)).foregroundStyle(TE.muted)
                        .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if !albums.isEmpty {
                                tvSection("Albums")
                                LazyVGrid(columns: cols, alignment: .leading, spacing: 44) {
                                    ForEach(albums, id: \.id) { AlbumCell(album: $0) }
                                }
                                .padding(.vertical, 20)
                            }
                            if !songs.isEmpty {
                                tvSection("Songs").padding(.top, albums.isEmpty ? 0 : 16)
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(songs.enumerated()), id: \.offset) { i, t in
                                        TVSongRow(t: t, index: i) {
                                            player.play(songs, at: i)
                                        } onStar: { on in
                                            for j in songs.indices where songs[j].id == t.id { songs[j].starred = on ? "1" : nil }
                                        }
                                    }
                                    TVHoldHint().frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .padding(.horizontal, 64).padding(.vertical, 40)
                    }
                    .scrollClipDisabled()
                }
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .teScreen()
        .task(id: attempt) {
            do { let r = try await getClient().getStarred2(); songs = r.song; albums = r.album }
            catch { failed = true }
        }
    }
}

// MARK: - songs (phone Library > Songs: a random sample, sorted locally)

struct SongsView: View {
    @Environment(TVPlayer.self) private var player
    @State private var pool: [SongDTO]?
    @State private var failed = false
    @State private var attempt = 0
    @AppStorage("tvSortSongs") private var sort = "random"
    private let sorts: [(key: String, label: LocalizedStringKey)] = [("random", "Random"), ("title", "Title"), ("artist", "Artist")]

    private var songs: [SongDTO] {
        let p = pool ?? []
        switch sort {
        case "title": return p.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case "artist": return p.sorted { ($0.artist ?? "").localizedCompare($1.artist ?? "") == .orderedAscending }
        default: return p
        }
    }

    var body: some View {
        Group {
            if pool != nil {
                let list = songs
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 12) {
                            ForEach(sorts, id: \.key) { o in TEChip(o.label, on: sort == o.key) { sort = o.key } }
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, 20)
                        .focusSection()
                        if list.isEmpty {
                            Text("no songs").font(tvMono(28)).foregroundStyle(TE.muted)
                        }
                        ForEach(Array(list.enumerated()), id: \.offset) { i, t in
                            TVSongRow(t: t, index: i) {
                                player.play(list, at: i)
                            } onStar: { on in
                                for j in (pool ?? []).indices where pool?[j].id == t.id { pool?[j].starred = on ? "1" : nil }
                            }
                        }
                        if !list.isEmpty { TVHoldHint() }
                    }
                    .padding(.horizontal, 64).padding(.vertical, 30)
                }
                .scrollClipDisabled()
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .teScreen()
        .task(id: attempt) { do { pool = try await getClient().getRandomSongs(60) } catch { failed = true } }
    }
}

// MARK: - artists (getArtists → artist detail; phone sort options + A–Z jump row)

struct ArtistsListView: View {
    @State private var all: [ArtistDTO]?
    @State private var failed = false
    @State private var attempt = 0
    @AppStorage("tvSortArtists") private var sort = "name"
    @FocusState private var focused: String?

    private var artists: [ArtistDTO]? {
        all.map { a in sort == "albums" ? a.sorted { ($0.albumCount ?? 0) > ($1.albumCount ?? 0) }
                                        : a.sorted { $0.name.localizedCompare($1.name) == .orderedAscending } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                TEChip("A–Z", on: sort == "name") { sort = "name" }
                TEChip("Most albums", on: sort == "albums") { sort = "albums" }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 64).padding(.vertical, 10)
            .focusSection()
            if let artists {
                if artists.isEmpty {
                    Text("no artists")
                        .font(tvMono(28)).foregroundStyle(TE.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        if sort == "name" {
                            TVJumpRow(letters: tvLetters(artists.map(\.name))) { l in
                                guard let id = artists.first(where: { tvLetter($0.name) == l })?.id else { return }
                                proxy.scrollTo(id, anchor: .top)
                                DispatchQueue.main.async { focused = id } // after the lazy stack realizes it
                            }
                            .padding(.horizontal, 64)
                        }
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(artists, id: \.id) { a in row(a) }
                            }
                            .padding(.horizontal, 64).padding(.vertical, 30)
                        }
                        .scrollClipDisabled()
                    }
                }
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .teScreen()
        // ponytail: the whole index in one shot, like AlbumsGrid — getArtists has no paging anyway
        .task(id: attempt) { do { all = try await getClient().getArtists() } catch { failed = true } }
    }

    /// phone ArtistRow: circular art, name, mono album count
    private func row(_ a: ArtistDTO) -> some View {
        NavigationLink { TVArtistView(artist: a) } label: {
            HStack(spacing: 24) {
                TVArt(coverArt: a.coverArt, px: 200)
                    .frame(width: 72, height: 72)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(TE.hair, lineWidth: 1))
                Text(verbatim: a.name)
                    .font(.system(size: 28))
                    .foregroundStyle(TE.ink).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(a.albumCount ?? 0) albums")
                    .font(tvMono(22))
                    .foregroundStyle(TE.muted)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
        .focused($focused, equals: a.id)
    }
}

// MARK: - genres (getGenres → songs by genre)

struct GenresView: View {
    @State private var genres: [GenreDTO]?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let genres {
                if genres.isEmpty {
                    Text("no genres")
                        .font(.custom("JetBrainsMono-Regular", size: 28)).foregroundStyle(TE.muted)
                        .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(genres, id: \.value) { g in
                                NavigationLink { TrackList(source: .genre(g.value), title: g.value) } label: {
                                    HStack(spacing: 24) {
                                        Text(verbatim: g.value)
                                            .font(.system(size: 28))
                                            .foregroundStyle(TE.ink).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text("\(g.songCount ?? 0) tracks")
                                            .font(.custom("JetBrainsMono-Regular", size: 22))
                                            .foregroundStyle(TE.muted)
                                    }
                                    .padding(.horizontal, 24).padding(.vertical, 16)
                                    .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                                }
                                .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
                            }
                        }
                        .padding(.horizontal, 64).padding(.vertical, 40)
                    }
                    .scrollClipDisabled()
                }
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .teScreen()
        .task(id: attempt) {
            do { genres = try await getClient().getGenres().sorted { ($0.songCount ?? 0) > ($1.songCount ?? 0) } }
            catch { failed = true }
        }
    }
}

// MARK: - podcasts (getPodcasts → episodes → TVPlayer.playEpisode with server bookmark resume)

struct PodcastsView: View {
    @State private var channels: [PodcastChannelDTO]?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let channels {
                if channels.isEmpty {
                    Text("no podcasts")
                        .font(.custom("JetBrainsMono-Regular", size: 28)).foregroundStyle(TE.muted)
                        .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(channels, id: \.id) { ch in
                                NavigationLink { EpisodeList(channel: ch) } label: {
                                    HStack(spacing: 24) {
                                        TVArt(coverArt: ch.coverArt, px: 200)
                                            .frame(width: 80, height: 80)
                                            .clipShape(RoundedRectangle(cornerRadius: 3))
                                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.hair, lineWidth: 1))
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(verbatim: ch.title ?? "—")
                                                .font(.system(size: 28))
                                                .foregroundStyle(TE.ink).lineLimit(1)
                                            Text("\(ch.episode?.count ?? 0) episodes")
                                                .font(.custom("JetBrainsMono-Regular", size: 22))
                                                .foregroundStyle(TE.muted)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 24).padding(.vertical, 14)
                                    .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                                }
                                .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
                            }
                        }
                        .padding(.horizontal, 64).padding(.vertical, 40)
                    }
                    .scrollClipDisabled()
                }
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .teScreen()
        .task(id: attempt) { do { channels = try await getClient().getPodcasts() } catch { failed = true } }
    }
}

struct EpisodeList: View {
    let channel: PodcastChannelDTO
    @Environment(TVPlayer.self) private var player

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TVTitle("Podcast", name: channel.title ?? "—")
                .padding(.horizontal, 64).padding(.top, 30)
            if (channel.episode ?? []).isEmpty {
                Text("no episodes")
                    .font(.custom("JetBrainsMono-Regular", size: 28)).foregroundStyle(TE.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(channel.episode ?? [], id: \.id) { e in
                            Button { player.playEpisode(e, channel: channel.title) } label: {
                                HStack(spacing: 28) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(e.title ?? "")
                                            .font(.system(size: 28))
                                            .foregroundStyle(TE.ink).lineLimit(1)
                                        Text(verbatim: String((e.publishDate ?? "").prefix(10)))
                                            .font(.custom("JetBrainsMono-Regular", size: 22))
                                            .foregroundStyle(TE.muted)
                                    }
                                    Spacer(minLength: 0)
                                    if player.current?.id == e.streamId {
                                        Rectangle().fill(TE.accent).frame(width: 10, height: 10)
                                    }
                                    Text(mmss(Double(e.duration ?? 0)))
                                        .font(.custom("JetBrainsMono-Regular", size: 22)).foregroundStyle(TE.muted)
                                }
                                .padding(.horizontal, 24).padding(.vertical, 16)
                                .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                            }
                            .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
                            .disabled(e.streamId == nil) // still downloading on the server
                            .opacity(e.streamId == nil ? 0.4 : 1) // …and focus skips it, so say so
                        }
                    }
                    .padding(.horizontal, 64).padding(.vertical, 40)
                }
                .scrollClipDisabled()
            }
        }
        .teScreen()
    }
}

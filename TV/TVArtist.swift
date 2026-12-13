import SwiftUI

// Artist detail — the phone's ArtistDetail for the room: hero (art + eyebrow + name + play
// all/star), albums grid, top songs, bio, similar artists rail.

struct TVArtistView: View {
    let artist: ArtistDTO
    @Environment(TVPlayer.self) private var player
    @State private var albums: [AlbumDTO]?
    @State private var top: [SongDTO] = []
    @State private var bio = ""
    @State private var similar: [ArtistDTO] = []
    @State private var starred = false
    @State private var failed = false
    @State private var attempt = 0
    @State private var cover: String? // the server's artist cover (a DTO built from an id has none)
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 36), count: 6)

    var body: some View {
        Group {
            if let albums {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        hero
                        tvSection("\(albums.count) albums")
                        LazyVGrid(columns: cols, alignment: .leading, spacing: 44) {
                            ForEach(albums, id: \.id) { AlbumCell(album: $0) }
                        }
                        .padding(.vertical, 16)
                        if !top.isEmpty {
                            tvSection("Top songs").padding(.top, 12)
                            LazyVStack(spacing: 0) {
                                ForEach(Array(top.enumerated()), id: \.offset) { i, t in
                                    TVSongRow(t: t, index: i) {
                                        player.play(top, at: i)
                                    } onStar: { on in
                                        for j in top.indices where top[j].id == t.id { top[j].starred = on ? "1" : nil }
                                    }
                                }
                                TVHoldHint().frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        if !bio.isEmpty {
                            tvSection("About").padding(.top, 12)
                            Text(verbatim: bio)
                                .font(.system(size: 24)).foregroundStyle(TE.muted).lineSpacing(6)
                                .frame(maxWidth: 1200, alignment: .leading)
                                .padding(.horizontal, 8)
                        }
                        if !similar.isEmpty {
                            tvSection("Similar artists").padding(.top, 12)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 36) {
                                    ForEach(similar, id: \.id) { sa in
                                        VStack(alignment: .leading, spacing: 10) {
                                            NavigationLink { TVArtistView(artist: sa) } label: {
                                                TVArt(coverArt: sa.coverArt)
                                            }
                                            .buttonStyle(TECardStyle(circle: true))
                                            .accessibilityLabel(Text(verbatim: sa.name)) // art-only link
                                            Text(sa.name)
                                                .font(.system(size: 22))
                                                .foregroundStyle(TE.ink).lineLimit(1)
                                        }
                                        .frame(width: 240)
                                    }
                                }
                                .padding(.vertical, 28)
                            }
                            .scrollClipDisabled()
                        }
                    }
                    .padding(.horizontal, 64).padding(.vertical, 40)
                }
                .scrollClipDisabled()
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .teScreen()
        .task(id: attempt) { await load() }
    }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 44) {
            TVArt(coverArt: cover ?? artist.coverArt)
                .frame(width: 300, height: 300)
                .clipShape(Circle()) // artist art is the one circle (phone ArtistRow)
                .overlay(Circle().stroke(TE.hair, lineWidth: 1))
            VStack(alignment: .leading, spacing: 8) {
                TVTitle("Artist", name: artist.name)
                HStack(spacing: 16) {
                    let dead = top.isEmpty && (albums?.isEmpty ?? true)
                    Button { playAll() } label: {
                        HStack(spacing: 14) {
                            Icon(name: "play", size: 24, color: TE.onAccent)
                            Text("play all")
                                .font(tvMono(22)).textCase(.uppercase).tracking(2)
                                .foregroundStyle(TE.onAccent)
                        }
                        .padding(.horizontal, 36).frame(height: 64)
                    }
                    .buttonStyle(TEAccentButtonStyle())
                    .disabled(dead).opacity(dead ? 0.4 : 1)
                    Button { toggleStar() } label: {
                        Icon(name: "star", size: 28, color: starred ? TE.accentText : TE.ink, filled: starred)
                            .frame(width: 64, height: 64)
                    }
                    .buttonStyle(TEButtonStyle(scale: 1.04))
                    .accessibilityLabel(iconLabel("star"))
                    .accessibilityAddTraits(starred ? .isSelected : [])
                }
                .padding(.top, 16)
            }
            Spacer(minLength: 0)
        }
        .focusSection()
    }

    private func load() async {
        do {
            let a = try await getClient().getArtist(artist.id)
            starred = a.starred != nil
            cover = a.coverArt
            async let infoT = try? getClient().getArtistInfo2(artist.id)
            async let topT = try? getClient().getTopSongs(a.name, count: 10)
            top = (await topT) ?? []
            let info = await infoT
            bio = (info?.biography ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            similar = Array((info?.similarArtist ?? []).prefix(8))
            albums = a.album ?? []
        } catch { failed = true }
    }

    /// getTopSongs is empty without Last.fm on the server (plain Navidrome) — the most prominent
    /// key on the screen used to click into nothing; fall back to the first album's tracks.
    private func playAll() {
        if !top.isEmpty { player.play(top, at: 0); return }
        guard let id = albums?.first?.id else { return }
        Task {
            if let songs = try? await getClient().getAlbum(id).song, !songs.isEmpty { player.play(songs, at: 0) }
        }
    }

    private func toggleStar() {
        starred.toggle()
        let v = starred
        Task {
            do { try await (v ? getClient().star(artist.id, type: "artist") : getClient().unstar(artist.id, type: "artist")) }
            catch { starred = !v } // roll back the optimistic flip
        }
    }
}

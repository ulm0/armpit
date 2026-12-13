import SwiftUI

// Port of src/screens/ArtistDetail.tsx

struct ArtistDetailView: View {
    let id: String                // route parameter (see AlbumDetailView)
    private var m: AppModel { AppModel.shared }
    @State private var a: DataStore.ArtistView?
    @State private var starred = false
    @State private var loading = true
    @State private var loadError = false
    @State private var colW: CGFloat = 0
    private var tile: CGFloat { gridTile(colW) }

    var body: some View {
        let th = m.theme0
        // wide shell: the pane has no status bar to bleed under — a full-bleed safeTop hero floated
        // a gap above it and the 0pt corners read as a broken card
        let wide = isWideLayout
        let top: CGFloat = wide ? 0 : safeTop
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Art(color: a?.color ?? swatch(id), coverArt: a?.coverArt, height: 200 + top, radius: wide ? 4 : 0).frame(maxWidth: .infinity)
                LinearGradient(colors: [th.T.screenBg, th.T.screenBg.opacity(0)], startPoint: .bottom, endPoint: .top).frame(height: 200 + top)
                Button { m.goBack() } label: { Text("‹").foregroundStyle(.white).dataFont(18).frame(width: 38, height: 38).background(RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.45))).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel(Text("Back")).padding(.leading, 15).frame(maxHeight: .infinity, alignment: .top).padding(.top, top + 3)
                VStack(alignment: .leading, spacing: 2) {
                    // sits on the gradient's screenBg end: white vanished on light putty
                    mono("Artist", 9, tracking: 2).foregroundStyle(th.T.muted)
                    Text(a?.name ?? "").dataFont(32).foregroundStyle(th.T.ink)
                }.padding(.leading, 22).padding(.bottom, 14)
            }
            .frame(maxWidth: .infinity).frame(height: 200 + top) // parent-driven: uiWidth is a stale launch-time snapshot on iPad/Mac
            .clipShape(RoundedRectangle(cornerRadius: wide ? 4 : 0))
            .padding(.top, -top) // bleed under the status bar (cancels the content top inset)

            VStack(alignment: .leading, spacing: 0) {
                let noTop = a?.top.isEmpty ?? true
                HStack(spacing: 10) {
                    primaryKey("PLAY ALL", th) { if let t = a?.top, !t.isEmpty { Playback.shared.play(t.map(DataStore.toQ), 0) } }
                    // no top songs (server without Last.fm): the button did nothing on tap
                    .disabled(noTop).opacity(noTop ? 0.4 : 1)
                    Button { toggleStar() } label: {
                        Icon(name: "star", size: 20, color: starred ? th.accentText : th.T.ink, filled: starred).frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
                    }.buttonStyle(.plain).accessibilityLabel(iconLabel("star")).accessibilityAddTraits(starred ? .isSelected : [])
                }.padding(.bottom, noTop && !loading && a != nil ? 6 : 22)
                // a dimmed PLAY ALL with no reason read as broken
                if noTop && !loading && a != nil {
                    mono("no top songs on this server", 9, tracking: 1).foregroundStyle(th.T.muted).padding(.bottom, 16)
                }

                // a failed fetch must not read "0 albums" forever (same idiom as Library.emptyLabel)
                sectionLabel(loading ? String(localized: "loading…")
                             : loadError ? String(localized: "couldn't load — check connection")
                             : String(localized: "\(a?.albums.count ?? 0) albums"), th).padding(.bottom, 12).retryOnTap(!loading && loadError)
                LazyVGrid(columns: albumGridCols, spacing: 16) {
                    // the shared tile: context menu, favorite dot and zoom hero, like every other album grid
                    ForEach(Array((a?.albums ?? []).enumerated()), id: \.1.id) { i, al in
                        AlbumTile(a: al, index: i, tile: tile, theme: th) { m.openAlbum(al.id) }
                    }
                }

                if let bio = a?.bio, !bio.isEmpty {
                    sectionLabel("About", th).padding(.top, 26).padding(.bottom, 8)
                    Text(bio).dataFont(13.5).foregroundStyle(th.T.muted).lineSpacing(4)
                }

                if let top = a?.top, !top.isEmpty {
                    sectionLabel("Top songs", th).padding(.top, 26).padding(.bottom, 6)
                    ForEach(Array(top.enumerated()), id: \.1.id) { i, t in
                        Button { Playback.shared.play(top.map(DataStore.toQ), i) } label: {
                            HStack(spacing: 14) {
                                mono(String(format: "%02d", i + 1), 12, tracking: 0, upper: false).foregroundStyle(th.T.muted).frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1)
                                    if !t.plays.isEmpty { mono(String(localized: "\(t.plays) plays"), 9.5, tracking: 0.5).foregroundStyle(th.T.muted) }
                                }
                                Spacer(minLength: 6)
                                if t.explicit { explicitBadge(th) }
                                mono(t.dur, 11, tracking: 0, upper: false).foregroundStyle(th.T.muted)
                                // parity with the album/playlist rows: queue, download, playlist and share were unreachable here
                                Button { m.openTrackMenu(DataStore.toQ(t)) } label: { Icon(name: "menuDots", size: 18, color: th.T.muted).frame(width: 44, height: 44).contentShape(Rectangle()).padding(.vertical, -9) }.buttonStyle(.plain).accessibilityLabel(iconLabel("menuDots"))
                            }.padding(.vertical, 10).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityAction(named: Text("More")) { m.openTrackMenu(DataStore.toQ(t)) } // nested menu button is unreachable to VoiceOver
                        .contextMenu { trackActions(DataStore.toQ(t)) { m.openTrackMenu(DataStore.toQ(t)) } }
                    }
                }

                if let sim = a?.similar, !sim.isEmpty {
                    sectionLabel("Similar artists", th).padding(.top, 26).padding(.bottom, 10)
                    // wide: a mouse wheel can't scroll sideways — the indicator is the way across
                    ScrollView(.horizontal, showsIndicators: wide) {
                        HStack(spacing: 14) {
                            ForEach(sim) { sa in
                                Button { m.openArtist(sa.id) } label: {
                                    VStack(spacing: 8) {
                                        Art(color: sa.color, coverArt: sa.coverArt, size: 86, radius: 43)
                                        Text(sa.name).dataFont(12).foregroundStyle(th.T.ink).lineLimit(1).frame(width: 86)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding(.bottom, 4)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { colW = $0 }
            .padding(.horizontal, 22).padding(.top, 14)
        }
        .task(id: id + "\(m.dataStamp)") { // dataStamp: see AlbumDetailView (bump-on-confirm makes it safe)
            loading = true; loadError = false
            do { a = try await DataStore.artist(id); starred = a?.starred ?? false }
            catch { if !Task.isCancelled { loadError = true } }
            loading = false
        }
    }

    private func toggleStar() {
        starred.toggle()
        let v = starred
        Task {
            // bump-on-confirm (see PlayerView.toggleStar) — bumping here re-runs this screen's own fetch
            do { try await (v ? getClient().star(id, type: "artist") : getClient().unstar(id, type: "artist")); m.bumpData() }
            catch { starred = !v; m.showToast("Couldn't update favorite") } // roll back the optimistic flip
        }
    }
}

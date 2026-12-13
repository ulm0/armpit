import SwiftUI

// Port of src/screens/AlbumDetail.tsx

struct AlbumDetailView: View {
    let id: String                // route parameter — two stacked albums must not share one model field
    private var m: AppModel { AppModel.shared }
    @State private var view: DataStore.AlbumView?
    @State private var starred = false
    @State private var loading = true
    @State private var loadError = false
    @State private var notesOpen = false

    var body: some View {
        let th = m.theme0
        let album = view?.album
        let tracks = view?.tracks ?? []
        let np = nowPlaying(m)
        let totSec = tracks.reduce(0) { $0 + $1.sec }
        let durStr = totSec > 0 ? fmt(totSec) : ""

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                squareKey("‹", th, label: "Back") { m.goBack() }
                Spacer()
                Button { toggleStar(album) } label: {
                    Icon(name: "star", size: 18, color: starred ? th.accentText : th.T.muted, filled: starred).frame(width: 38, height: 38)
                        .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(iconLabel("star")).accessibilityAddTraits(starred ? .isSelected : [])
            }.padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 14)

            HStack(alignment: .bottom, spacing: 16) {
                Art(color: album?.color ?? swatch(id), coverArt: album?.coverArt, size: 128)
                VStack(alignment: .leading, spacing: 0) {
                    if let g = album?.genre, !g.isEmpty { mono(g, 9, tracking: 2, verbatim: true).foregroundStyle(th.accentText).padding(.bottom, 4) }
                    Text(album?.title ?? (loading ? "…" : "")).dataFont(23).foregroundStyle(th.T.ink)
                    Button { if let a = view?.artistId { m.openArtist(a) } } label: {
                        Text(album?.artist ?? "").dataFont(14).foregroundStyle(th.T.muted).padding(.top, 5)
                    }.buttonStyle(.plain)
                    mono(String(localized: "\(album?.songs ?? 0) tracks") + (durStr.isEmpty ? "" : " · \(durStr)") + ((album?.year.isEmpty ?? true) ? "" : " · \(album!.year)"), 10, tracking: 0.5, upper: false)
                        .foregroundStyle(th.T.muted).padding(.top, 6)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 22).padding(.bottom, 18)

            let allOff = !tracks.isEmpty && tracks.allSatisfy { m.offlineItem($0.id) != nil }
            HStack(spacing: 10) {
                // dimmed while tracks load: these drew at full accent and silently no-opped on tap
                primaryKey("PLAY", th) { if !tracks.isEmpty { Playback.shared.play(tracks.map(DataStore.toQ), 0) } }
                    .disabled(tracks.isEmpty).opacity(tracks.isEmpty ? 0.5 : 1)
                squareAction("shuffle", th) { if !tracks.isEmpty { Playback.shared.playShuffled(tracks.map(DataStore.toQ)) } }
                    .disabled(tracks.isEmpty).opacity(tracks.isEmpty ? 0.5 : 1)
                downloadKey(tracks.map(DataStore.toQ), allOff: allOff, th)
                    .disabled(tracks.isEmpty).opacity(tracks.isEmpty ? 0.5 : 1)
                if m.canShare { // getUser shareRole — every tap ran "Creating share…" then "Share failed" otherwise
                    squareKey("↗", th, size: 48, label: "Share") { // public share link for the whole album
                        m.showToast("Creating share…")
                        Task {
                            if let url = try? await getClient().createShare(id) {
                                UIPasteboard.general.string = url; m.showToast("Share link copied")
                            } else { m.showToast("Share failed") }
                        }
                    }
                }
            }.padding(.horizontal, 22).padding(.bottom, 18)

            LazyVStack(spacing: 0) { // long albums/box sets: build rows on demand
                ForEach(Array(tracks.enumerated()), id: \.1.id) { i, t in
                    let cur = m.started && t.id == np.titleId(m)
                    Button { Playback.shared.play(tracks.map(DataStore.toQ), i) } label: {
                        HStack(spacing: 14) {
                            mono(cur ? "▶" : "\(t.n)", 12, tracking: 0, upper: false).foregroundStyle(cur ? th.accentText : th.T.muted).frame(width: 22)
                            Text(t.title).dataFont(15).foregroundStyle(cur ? th.accentText : th.T.ink).lineLimit(1)
                            Spacer(minLength: 6)
                            if t.star { Circle().fill(th.accent).frame(width: 7, height: 7) }
                            if t.explicit { explicitBadge(th) }
                            mono(t.dur, 11, tracking: 0, upper: false).foregroundStyle(th.T.muted)
                            Button { m.openTrackMenu(DataStore.toQ(t)) } label: { Icon(name: "menuDots", size: 18, color: th.T.muted).frame(width: 44, height: 44).contentShape(Rectangle()).padding(.vertical, -9) }.buttonStyle(.plain).accessibilityLabel(iconLabel("menuDots"))
                        }
                        .padding(.vertical, 11).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityValue(t.star ? Text("Favorite") : Text("")) // the accent dot is color-only
                    .accessibilityAction(named: Text("More")) { m.openTrackMenu(DataStore.toQ(t)) } // nested menu button is unreachable to VoiceOver
                    .contextMenu { trackActions(DataStore.toQ(t)) { m.openTrackMenu(DataStore.toQ(t)) } }
                }
                if tracks.isEmpty { mono(loading ? "loading…" : (loadError ? "couldn't load — check connection" : "no tracks"), 10, tracking: 1).foregroundStyle(th.T.muted).padding(.vertical, 24).retryOnTap(!loading && loadError) }
            }.padding(.horizontal, 22)

            // album notes (getAlbumInfo2, "" without server external integrations) — collapsed:
            // label copy can run for paragraphs and would bury the track list on reopen
            if let notes = view?.notes, !notes.isEmpty {
                Button { withAnimation { notesOpen.toggle() } } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionLabel("About", th)
                        Text(notes).dataFont(13.5).foregroundStyle(th.T.muted).lineSpacing(4).lineLimit(notesOpen ? nil : 4)
                        mono(notesOpen ? "less" : "more", 9, tracking: 1).foregroundStyle(th.accentText)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.horizontal, 22).padding(.top, 24)
            }
        }
        // dataStamp in the id so pull-to-refresh and post-mutation bumps (star here, from the player,
        // from the track menu) refetch. Safe only because every optimistic write now bumps on
        // confirm — a bump fired alongside the flip refetched the pre-write server state and undid it.
        .task(id: id + "\(m.dataStamp)") {
            loading = true; loadError = false
            do { view = try await DataStore.album(id); starred = view?.album.starred ?? false }
            catch { if !Task.isCancelled { loadError = true } } // an empty list must not read as "no tracks"
            loading = false
        }
    }

    private func toggleStar(_ album: UAlbum?) {
        guard let album else { return }
        starred.toggle()
        let v = starred
        Task {
            // bump-on-confirm (see PlayerView.toggleStar) — bumping here re-runs this screen's own fetch
            do { try await (v ? getClient().star(album.id, type: "album") : getClient().unstar(album.id, type: "album")); m.bumpData() }
            catch { starred = !v; m.showToast("Couldn't update favorite") } // roll back the optimistic flip
        }
    }
}

// shared small key buttons for detail headers
// label: the glyph ("‹", "⤓", "↗") would otherwise be read out literally by VoiceOver
func squareKey(_ glyph: String, _ th: Theme, size: CGFloat = 38, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(glyph).dataFont(18).foregroundStyle(th.T.ink).frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size > 40 ? 4 : 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: size > 40 ? 4 : 3).stroke(th.T.keyBorder, lineWidth: 1))
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) // 44pt hit, visual size unchanged
    }.buttonStyle(.plain).accessibilityLabel(label)
}
/// the one primary key on detail screens (album, playlist, artist): 48pt, 3pt corners, accent fill
func primaryKey(_ label: String, _ th: Theme, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 8) { Icon(name: "play", size: 18, color: th.onAccent); mono(label, 11, tracking: 1.5).foregroundStyle(th.onAccent) }
            .frame(maxWidth: .infinity).frame(height: 48).background(RoundedRectangle(cornerRadius: 3).fill(th.accent))
    }.buttonStyle(.plain)
}
/// header ⤓ key: turns ✓ once every track is offline, so "is this saved?" has an answer
func downloadKey(_ tracks: [QTrack], allOff: Bool, _ th: Theme) -> some View {
    squareKey(allOff ? "✓" : "⤓", th, size: 48, label: allOff ? "Downloaded" : "Download") {
        if allOff { AppModel.shared.showToast("Already downloaded") }
        else if !tracks.isEmpty { Task { await Downloads.downloadTracks(tracks) } }
    }
}
func squareAction(_ icon: String, _ th: Theme, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Icon(name: icon, size: 18, color: th.T.ink).frame(width: 48, height: 48)
            .background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
    }.buttonStyle(.plain).accessibilityLabel(iconLabel(icon))
}

extension NP { func titleId(_ m: AppModel) -> String { m.npOverride != nil ? "override" : (m.queue[safe: m.queueIndex]?.id ?? "") } }

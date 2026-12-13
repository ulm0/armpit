import SwiftUI
import PhotosUI

// Port of src/screens/PlaylistDetail.tsx

struct PlaylistDetailView: View {
    let pl0: UPlaylist            // route parameter (see AlbumDetailView)
    private var m: AppModel { AppModel.shared }
    @State private var tracks: [UTrack] = []
    @State private var loading = true
    @State private var loadError = false
    @State private var loadErrorDetail: String? // the real failure (HTTP code, server message) — "check connection" alone hid it
    @State private var saving = false
    @State private var q = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false

    // openList is the sheets' target; read it only while it IS this list, so a sheet rename shows
    // through here but a second playlist pushed on top doesn't retitle the one underneath
    private var pl: UPlaylist { m.openList?.id == pl0.id ? m.openList! : pl0 }
    private var artKey: String { pl.id.isEmpty ? pl.name : pl.id }

    // what the list shows: per-playlist sort, then the in-playlist search filter.
    // pairs carry the ORIGINAL index — server-side removal is positional.
    private var shown: [(orig: Int, t: UTrack)] {
        var arr = sortPlaylistTracks(tracks, m.playlistSort[artKey] ?? "order")
        let query = q.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            arr = arr.filter { $0.t.title.localizedCaseInsensitiveContains(query) || $0.t.artist.localizedCaseInsensitiveContains(query) }
        }
        return arr
    }

    var body: some View {
        let th = m.theme0
        let np = nowPlaying(m)
        let p = pl                          // resolve main-actor computed props once, here, on main
        let artUri = playlistArtUri(m.playlistArt[artKey])
        let tint = m.playlistTint[artKey] // hoisted like `p` — the picker label closure is nonisolated
        let smart = p.smart
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                squareKey("‹", th, label: "Back") { m.goBack() }
                Spacer()
                // smart lists too: rename/delete had no way in (the sheet branches on openList.smart)
                if smart || !pl.id.isEmpty { Button { m.openList = p; m.showPlaylistMenu = true } label: { Icon(name: "menuDots", size: 18, color: th.T.ink).frame(width: 38, height: 38).background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(iconLabel("menuDots")) }
            }.padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 14)

            HStack(alignment: .bottom, spacing: 16) {
                // a plain Button + .photosPicker, not PhotosPicker { label }: that label closure is
                // @Sendable and nonisolated, and Art's init is main-actor (its @State)
                Button { showPicker = true } label: {
                    Group {
                        if artUri == nil, let tint {
                            GenCover(hex: tint, text: p.name, size: 104)
                        } else {
                            Art(color: smart ? Tok.Light.ink : p.color, coverArt: p.coverArt, size: 104, uriOverride: artUri)
                                .overlay { if smart && artUri == nil { mono(p.tag ?? "✸", 13, tracking: 0, upper: false, verbatim: true).foregroundStyle(th.accentText) } }
                        }
                    }
                    .overlay(alignment: .bottom) { mono("EDIT", 9, tracking: 1).foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 2).background(.black.opacity(0.65)) } // white on 65% black: ≥7:1 even over white art
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }.buttonStyle(.plain).accessibilityLabel(Text("Change cover"))
                .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
                VStack(alignment: .leading, spacing: 0) {
                    mono("Playlist", 9, tracking: 2).foregroundStyle(th.accentText).padding(.bottom, 4)
                    Text(pl.name).dataFont(23).foregroundStyle(th.T.ink)
                    mono(metaLabel, 10, tracking: 0.5, upper: false).foregroundStyle(th.T.muted).padding(.top, 6).retryOnTap(tracks.isEmpty && !loading && loadError)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 22).padding(.bottom, 18)

            // hoisted: `shown` sorts and filters the whole list, and the six emptiness checks below
            // would each re-run it on every re-render
            let empty = shown.isEmpty
            HStack(spacing: 10) {
                primaryKey("PLAY", th) { let t = shown; if !t.isEmpty { Playback.shared.play(t.map { DataStore.toQ($0.t) }, 0) } }
                    .disabled(empty).opacity(empty ? 0.5 : 1)
                squareAction("shuffle", th) { let t = shown; if !t.isEmpty { Playback.shared.playShuffled(t.map { DataStore.toQ($0.t) }) } }
                    .disabled(empty).opacity(empty ? 0.5 : 1)
                downloadKey(shown.map { DataStore.toQ($0.t) }, allOff: !empty && shown.allSatisfy { m.offlineItem($0.t.id) != nil }, th)
                    .disabled(empty).opacity(empty ? 0.5 : 1)
                if smart { Button { saveAsPlaylist() } label: { Icon(name: "addPlaylist", size: 18, color: th.T.ink).frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1)) }.buttonStyle(.plain).accessibilityLabel(Text("Save as playlist")).disabled(saving).opacity(saving ? 0.5 : 1) }
            }.padding(.horizontal, 22).padding(.bottom, 12)

            if !tracks.isEmpty {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Icon(name: "search", size: 16, color: th.T.muted)
                        TextField(String(localized: "search in playlist"), text: $q)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .dataFont(14).foregroundStyle(th.T.ink).tint(th.accentText)
                        if !q.isEmpty { Button { q = "" } label: { Text("✕").dataFont(12).foregroundStyle(th.T.muted).teHit() }.buttonStyle(.plain).accessibilityLabel(Text("Clear search")) }
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                    Button { m.openPlaylistSort(artKey) } label: {
                        mono("↕ " + sortLabel("playlist", m.playlistSort[artKey] ?? "order"), 9, tracking: 1, upper: false).foregroundStyle(th.T.muted)
                            .padding(.horizontal, 12).frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                    }.buttonStyle(.plain)
                }.padding(.horizontal, 22).padding(.bottom, 14)
            }

            if smart {
                HStack(spacing: 0) { mono("rule · ", 9, tracking: 1).foregroundStyle(th.T.muted); mono(pl.rule ?? String(localized: "custom rule"), 9, tracking: 1, verbatim: true).foregroundStyle(th.accentText) }
                    .padding(.vertical, 11).padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.hair, lineWidth: 1))
                    .padding(.horizontal, 22).padding(.bottom, 16)
            }

            let visible = shown
            LazyVStack(spacing: 0) { // large playlists: don't build every row (each spawns art tasks) up front
                ForEach(Array(visible.enumerated()), id: \.offset) { i, pair in
                    let t = pair.t
                    let cur = m.started && t.id == np.titleId(m)
                    Button { Playback.shared.play(visible.map { DataStore.toQ($0.t) }, i) } label: {
                        HStack(spacing: 14) {
                            mono(cur ? "▶" : String(format: "%02d", i + 1), 12, tracking: 0, upper: false).foregroundStyle(cur ? th.accentText : th.T.muted).frame(width: 22)
                            Art(color: t.color, coverArt: t.coverArt, size: 38, radius: 3)
                            VStack(alignment: .leading, spacing: 1) { Text(t.title).dataFont(15).foregroundStyle(cur ? th.accentText : th.T.ink).lineLimit(1); mono(t.artist, 10, tracking: 0, upper: false, verbatim: true).foregroundStyle(th.T.muted).lineLimit(1) }
                            Spacer(minLength: 6)
                            mono(t.dur, 11, tracking: 0, upper: false).foregroundStyle(th.T.muted)
                            // server removal is by ORIGINAL index — sorted/filtered row position is meaningless there
                            Button { m.openTrackMenu(DataStore.toQ(t), playlistId: smart ? nil : pl.id, index: pair.orig) } label: { Icon(name: "menuDots", size: 18, color: th.T.muted).frame(width: 44, height: 38).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(iconLabel("menuDots"))
                        }.padding(.vertical, 11).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityAction(named: Text("More")) { m.openTrackMenu(DataStore.toQ(t), playlistId: smart ? nil : pl.id, index: pair.orig) } // nested menu button is unreachable to VoiceOver
                    .contextMenu { trackActions(DataStore.toQ(t)) { m.openTrackMenu(DataStore.toQ(t), playlistId: smart ? nil : pl.id, index: pair.orig) } }
                }
                if visible.isEmpty && !q.isEmpty { mono("no matches", 10, tracking: 1).foregroundStyle(th.T.muted).padding(.vertical, 16) }
            }.padding(.horizontal, 22)
        }
        // include dataStamp: removing a track (TrackMenuSheet) bumps it, and without the reload the
        // stale list keeps sending shifted songIndexToRemove values to the server
        .task(id: pl.id + pl.name + "·\(m.dataStamp)") { await load() }
        .onChange(of: pickerItem) { _, item in if let item { Task { await saveArt(item) } } }
    }

    private var metaLabel: String {
        // a failed fetch used to read "empty · add tracks" — indistinguishable from a real empty list
        if tracks.isEmpty { return loading ? "loading…" : loadError ? "couldn't load — check connection" + (loadErrorDetail.map { " (\($0))" } ?? "") : "empty · add tracks" }
        return String(localized: "\(tracks.count) tracks")
    }

    private func load() async {
        loading = true; loadError = false; loadErrorDetail = nil; defer { loading = false }
        do {
            if pl.smart {
                // native Navidrome smart playlist: the SERVER evaluates the rules — just fetch its
                // tracks (the fetch itself triggers re-evaluation server-side)
                if m.smartIsNative(name: pl.name), let sid = m.smartServerId(name: pl.name) {
                    // the server failing to evaluate/serve its rules (rejected NSP, stale id) must not
                    // blank the list — fall through to the client-side evaluation below
                    do { tracks = try await DataStore.playlistTracks(sid); return }
                    catch { if Task.isCancelled { return } }
                    let kind = SmartKind(rawValue: pl.kind ?? "random") ?? .random
                    tracks = try await DataStore.smartTracks(kind: kind, value: pl.value)
                    return // don't materialize over a native playlist
                }
                let kind = SmartKind(rawValue: pl.kind ?? "random") ?? .random
                tracks = try await DataStore.smartTracks(kind: kind, value: pl.value)
                syncSmartToServer()
            } else if !pl.id.isEmpty {
                tracks = try await DataStore.playlistTracks(pl.id)
            }
        } catch { if !Task.isCancelled { loadError = true; loadErrorDetail = error.localizedDescription } } // keep any stale rows; the meta label tells the truth
    }

    // keep the materialized Navidrome playlist matching the freshly evaluated rules; creates it if
    // it doesn't exist yet (pre-feature smart lists, or the create-time sync failed offline)
    private func syncSmartToServer() {
        guard !tracks.isEmpty else { return }
        let ids = tracks.map { $0.id }, name = pl.name
        Task {
            let client = try? getClient()
            guard let client else { return }
            if let sid = m.smartServerId(name: name) {
                if (try? await client.replacePlaylist(playlistId: sid, songIds: ids)) != nil { return }
                // recreate ONLY when the playlist is actually gone server-side — a transient
                // failure (timeout, 5xx) must not spawn a duplicate
                guard (try? await client.getPlaylist(sid)) == nil else { return }
            }
            guard let created = try? await client.createPlaylist(name) else { return } // offline — next open retries
            m.setSmartServerId(name: name, id: created.id) // before the fill, same reason as materializeSmart
            try? await client.replacePlaylist(playlistId: created.id, songIds: ids)
        }
    }

    private func saveAsPlaylist() {
        guard !tracks.isEmpty, !saving else { return } // a second tap used to create a duplicate playlist
        saving = true
        m.showToast("Saving…")
        Task {
            defer { saving = false }
            do {
                let created = try await getClient().createPlaylist(pl.name)
                try await getClient().updatePlaylist(playlistId: created.id, songIdToAdd: tracks.map { $0.id })
                m.setPlaylistTint(created.id, PALETTE.randomElement()!) // generated cover for the new list
                m.bumpData() // surface the new server playlist in Lists without a manual refresh
                m.showToast("Saved as playlist")
            } catch { m.showToast("Save failed") }
        }
    }

    private func saveArt(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let dir = docDir().appendingPathComponent("playlistart")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let old = m.playlistArt[artKey] { try? FileManager.default.removeItem(at: resolvedPlaylistArtURL(old)) } // replaced art must not leak
        let name = "\(artKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "art")-\(Int(Date().timeIntervalSince1970)).jpg"
        try? data.write(to: dir.appendingPathComponent(name))
        m.setPlaylistArt(artKey, name) // filename only — the container path changes on app update/restore
        m.showToast("Artwork updated")
    }
}

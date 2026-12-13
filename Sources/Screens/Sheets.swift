import SwiftUI
import UIKit

// Port of src/screens/sheets.tsx — all bottom sheets + dispatcher.


struct SheetsView: View {
    private var m: AppModel { AppModel.shared }
    var body: some View {
        Group {
            if m.showOutput { OutputSheet() }
            else if m.showSignal { SignalSheet() }
            else if m.showAddSongs { AddSongsSheet() }
            else if m.showTrackMenu { TrackMenuSheet() }
            else if m.showTrackInfo { TrackInfoSheet() }
            else if m.showAddToPlaylist { AddToPlaylistSheet() }
            else if m.showPlaylistMenu { PlaylistMenuSheet() }
            else if m.showSleep { SleepSheet() }
            else if m.showSort { SortSheet() }
            else if m.showEq { EqSheet() }
            else if m.showCreateList { CreateListSheet() }
            else if m.showAddServer { AddServerSheet() }
            else if m.showRadioEdit { RadioSheet() }
            else if m.showShareEdit { ShareEditSheet() }
        }
    }
}

private struct SheetHeader: View {
    let eyebrow: String, title: String
    var verbatimTitle = false // data titles (a playlist name) must not hit the string table
    let onClose: () -> Void
    private var m: AppModel { AppModel.shared }
    var body: some View {
        let th = m.theme0
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) { mono(eyebrow, 9, tracking: 3).foregroundStyle(th.accentText); Text((verbatimTitle ? title : NSLocalizedString(title, comment: "")).lowercased()).dataFont(24).foregroundStyle(th.T.ink) }
            Spacer()
            Button(action: onClose) { Text("✕").dataFont(15).foregroundStyle(th.T.muted).frame(width: 34, height: 34).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(Text("Close"))
        }.padding(.bottom, 18)
    }
}

private func actionRow(_ icon: String, _ label: String, _ th: Theme, color: Color? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 16) { Icon(name: icon, size: 19, color: color ?? th.T.muted); Text(NSLocalizedString(label, comment: "")).dataFont(15).foregroundStyle(color ?? th.T.ink); Spacer() }
            .padding(.vertical, 12).padding(.horizontal, 8).contentShape(Rectangle())
    }.buttonStyle(.plain)
}

private struct OutputSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var fireRoute = false
    var body: some View {
        let th = m.theme0
        BottomSheet(panelBg: th.T.panel, onClose: { m.showOutput = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Audio output", title: "play to") { m.showOutput = false }
                let phone = m.output == "phone"
                HStack(spacing: 14) {
                    Icon(name: m.jukebox ? "radioBig" : phone ? "phone" : "airplay", size: 20, color: th.accentText).frame(width: 36, height: 36).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg))
                    // the card claims to be the active output — with the jukebox on, this device isn't
                    VStack(alignment: .leading, spacing: 2) { Text(m.jukebox ? String(localized: "server jukebox") : phone ? thisDevice : m.output).dataFont(15).foregroundStyle(th.T.ink); mono("Active output", 9.5, tracking: 0.5).foregroundStyle(th.T.muted) }
                    Spacer(); Icon(name: "check", size: 18, color: th.accentText)
                }.padding(13).background(RoundedRectangle(cornerRadius: 4).fill(th.accent.opacity(0.1))).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.accent.opacity(0.35), lineWidth: 1)).padding(.bottom, 8)
                Button { fireRoute = true } label: {
                    HStack(spacing: 14) {
                        Icon(name: "airplay", size: 20, color: th.accentText).frame(width: 36, height: 36).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg))
                        VStack(alignment: .leading, spacing: 2) { Text("AirPlay & Bluetooth").dataFont(15).foregroundStyle(th.T.ink); mono("Tap to choose a device", 9.5, tracking: 0.5).foregroundStyle(th.T.muted) }
                        Spacer(); Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true)
                    }.padding(13).background(RoundedRectangle(cornerRadius: 4).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.hair, lineWidth: 1)).contentShape(Rectangle())
                }.buttonStyle(.plain)
                // jukeboxRole only (getUser): without it every jukeboxControl call is a 50x
                if m.canJukebox {
                    Button { Playback.shared.setJukebox(!m.jukebox) } label: {
                        HStack(spacing: 14) {
                            Icon(name: "radioBig", size: 20, color: m.jukebox ? th.accentText : th.T.muted).frame(width: 36, height: 36).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg))
                            VStack(alignment: .leading, spacing: 2) { Text("Server jukebox").dataFont(15).foregroundStyle(th.T.ink); mono(m.jukebox ? "Playing on the server" : "Play through the server's speakers", 9.5, tracking: 0.5).foregroundStyle(th.T.muted) }
                            Spacer(); if m.jukebox { Icon(name: "check", size: 18, color: th.accentText) } else { Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true) }
                        }.padding(13).background(RoundedRectangle(cornerRadius: 4).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 4).stroke(m.jukebox ? th.accent.opacity(0.35) : th.T.hair, lineWidth: 1)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(m.jukebox ? .isSelected : []).padding(.top, 8)
                }
                mono("Picks AirPlay speakers, AirPods, Bluetooth, or a TV — same as Control Center, right from here.", 9, tracking: 0.5, upper: false).foregroundStyle(th.T.muted).lineSpacing(2).padding(.top, 6)
                RoutePickerTrigger(fire: $fireRoute).frame(width: 0, height: 0)
            }
        }
    }
}

// Playback chain (Roon ARC "signal path", TE-flat): source → delivery → loudness → tone → output.
// Every stage is real state — nothing decorative. EQ and output rows jump to their sheets.
private struct SignalSheet: View {
    private var m: AppModel { AppModel.shared }
    private let LOSSLESS: Set<String> = ["flac", "alac", "wav", "aiff", "aif", "ape", "wv", "dsf", "dff"]

    var body: some View {
        let th = m.theme0
        let np = nowPlaying(m)
        let cur = m.npTrack
        let lossless = (np.fmt?.lowercased()).map { LOSSLESS.contains($0) } ?? false
        BottomSheet(panelBg: th.T.panel, onClose: { m.showSignal = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Signal path", title: "playback chain") { m.showSignal = false }

                row(th, dot: np.fmt == nil || lossless ? th.accent : th.T.muted,
                    title: sourceTitle(np),
                    sub: np.fmt == nil ? String(localized: "source")
                        : String(localized: "source") + " · " + String(localized: lossless ? "lossless" : "lossy"))
                if let cur { row(th, dot: th.T.muted, title: deliveryTitle(cur), sub: String(localized: "delivery")) }
                row(th, dot: m.toggles.replaygain ? th.accent : th.T.muted,
                    title: rgTitle(cur), sub: String(localized: "loudness"))
                row(th, dot: m.eqEnabled ? th.accent : th.T.muted,
                    title: String(localized: "equalizer") + " · " + (m.eqEnabled ? m.eqPreset : String(localized: "off")),
                    sub: String(localized: "tone · tap to edit")) { m.showSignal = false; m.showEq = true }
                row(th, dot: m.jukebox || m.output != "phone" ? th.accent : th.T.muted,
                    title: m.jukebox ? String(localized: "server jukebox") : m.output == "phone" ? thisDevice : m.output,
                    sub: String(localized: "output · tap to change"), last: true) { m.showSignal = false; m.showOutput = true }
            }
        }
    }

    private func sourceTitle(_ np: NP) -> String {
        guard let f = np.fmt else { return String(localized: "live stream") }
        var parts = [f.uppercased()]
        if let sr = np.sampleRate { parts.append("\(Double(Int(Double(sr) / 100)) / 10)kHz") }
        if let br = np.bitRate { parts.append("\(br)k") }
        return parts.joined(separator: " · ")
    }
    private func deliveryTitle(_ t: QTrack) -> String {
        if Downloads.offlinePath(t.id) != nil { return String(localized: "downloaded · plays from disk") }
        if AudioCache.cachedPath(t.id) != nil { return String(localized: "cached · plays from disk") }
        let p = NetPath.isExpensive ? m.stream.cellular : m.stream.wifi
        switch p.fmt {
        case .original: return String(localized: "stream · original quality")
        case .mp3:      return String(localized: "stream · mp3 transcode") + (p.rate == "nolimit" ? "" : " · \(p.rate)k")
        case .server:   return String(localized: "stream · server transcode") + (p.rate == "nolimit" ? "" : " · \(p.rate)k")
        }
    }
    private func rgTitle(_ t: QTrack?) -> String {
        guard m.toggles.replaygain else { return String(localized: "replaygain · off") }
        if let db = t?.rgDb { return String(localized: "replaygain") + String(format: " · %+.1fdB", db) }
        return String(localized: "replaygain · no RG tags")
    }

    @ViewBuilder private func row(_ th: Theme, dot: Color, title: String, sub: String, last: Bool = false, action: (() -> Void)? = nil) -> some View {
        Button { action?() } label: {
            HStack(alignment: .top, spacing: 14) {
                // timeline column: square node + connecting hairline (ARC's rail, TE squares)
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2).fill(dot).frame(width: 10, height: 10).padding(.top, 3)
                    if !last { th.T.hair.frame(width: 1, height: 34) }
                }.frame(width: 12)
                VStack(alignment: .leading, spacing: 3) {
                    mono(title, 10, tracking: 0.5, upper: false).foregroundStyle(th.T.ink)
                    mono(sub, 9, tracking: 1.5).foregroundStyle(th.T.muted)
                }
                Spacer()
                if action != nil { Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(action == nil)
    }
}

// Search-and-add scoped to one playlist: tap a result to add it (✓ sticks), keep tapping, close
// when done. Replaces the old flow that flipped the Search tab into a hidden add-mode.
private struct AddSongsSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var q = ""
    @State private var songs: [UTrack] = []
    @State private var added = Set<String>()
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        let th = m.theme0
        BottomSheet(panelBg: th.T.panel, onClose: { m.stopAddSongs() }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Add songs", title: m.addingToPlaylist?.name ?? "", verbatimTitle: true) { m.stopAddSongs() }
                HStack(spacing: 10) {
                    Icon(name: "search", size: 18, color: th.T.muted)
                    TextField("artists, songs…", text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .dataFont(16).foregroundStyle(th.T.ink).tint(th.accentText)
                }
                .padding(.horizontal, 14).frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 4).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
                .padding(.bottom, 8)

                if songs.isEmpty {
                    // a dead connection used to read as "your library has no matches"
                    mono(loading ? "loading…" : q.trimmingCharacters(in: .whitespaces).isEmpty ? "type to search your library" : failed ? "couldn't search — check connection" : "no results", 9.5, tracking: 0.5, upper: false)
                        .foregroundStyle(th.T.muted).padding(.vertical, 18)
                }
                ForEach(songs) { sg in
                    let done = added.contains(sg.id)
                    Button { add(sg) } label: {
                        HStack(spacing: 12) {
                            Art(color: sg.color, coverArt: sg.coverArt, size: 38, radius: 3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(sg.title).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1)
                                mono(sg.artist, 10, tracking: 0, upper: false, verbatim: true).foregroundStyle(th.T.muted).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if done { Icon(name: "check", size: 18, color: th.accentText) }
                            else { Text("+").dataFont(22).foregroundStyle(th.accentText) }
                        }
                        .padding(.vertical, 9).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(done)
                }
            }
            .task(id: q) {
                let query = q.trimmingCharacters(in: .whitespaces)
                guard !query.isEmpty else { songs = []; failed = false; return }
                loading = true; defer { loading = false }
                try? await Task.sleep(nanoseconds: 250_000_000) // debounce
                guard q.trimmingCharacters(in: .whitespaces) == query else { return }
                if let r = try? await DataStore.search(query) { songs = r.songs; failed = false }
                else if !Task.isCancelled { failed = true }
            }
        }
    }

    private func add(_ sg: UTrack) {
        guard let adding = m.addingToPlaylist else { return }
        added.insert(sg.id) // optimistic — the ✓ must not wait on the round-trip
        Task {
            do { try await getClient().updatePlaylist(playlistId: adding.id, songIdToAdd: [sg.id]); m.bumpData() }
            catch { added.remove(sg.id); m.showToast("Add failed") }
        }
    }
}

private struct TrackMenuSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var sharesUnsupported = false
    @State private var armRemove = false // removing is positional and has no undo: two taps
    private let menu: [(String, String, String?)] = [("playNext", "Play next", nil), ("addQueue", "Add to queue", nil), ("shuffle", "Play similar", nil), ("eq", "Sonic mix", nil), ("addPlaylist", "Add to playlist", nil), ("goAlbum", "Go to album", "album"), ("goArtist", "Go to artist", "artist"), ("dl", "Download", nil), ("share", "Share", nil), ("info", "Track info", nil)]
    var body: some View {
        let th = m.theme0
        let mt = m.menuTrack ?? QTrack(id: "", title: "", artist: "", sec: 0, dur: "", color: Tok.darkInk, star: false)
        let downloaded = m.offlineItem(mt.id) != nil
        BottomSheet(panelBg: th.T.panel, onClose: { m.closeTrackMenu() }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) { Art(color: mt.color, coverArt: mt.coverArt, size: 46, radius: 3); VStack(alignment: .leading, spacing: 3) { Text(mt.title).dataFont(16).foregroundStyle(th.T.ink).lineLimit(1); mono(mt.artist, 10, tracking: 0.5, verbatim: true).foregroundStyle(th.T.muted).lineLimit(1) }; Spacer() }
                    .padding(.horizontal, 6).padding(.bottom, 16).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.padding(.bottom, 6)
                // starring a song was reachable only from the player — not from a list row
                actionRow("star", mt.star ? "Unfavorite" : "Favorite", th, color: mt.star ? th.accentText : nil) { toggleStar(mt) }
                ForEach(Array(menu.enumerated()), id: \.offset) { _, item in
                    if visible(item.1, sharesUnsupported) {
                        let lbl = item.1 == "Download" && downloaded ? "Downloaded ✓" : item.1
                        actionRow(item.0, lbl, th, color: item.1 == "Download" && downloaded ? th.accentText : nil) { tap(item, mt, downloaded) }
                    }
                }
                if let plId = m.menuPlaylistId {
                    // no drag UI: the custom VStack layout precludes List .onMove, and replacePlaylist
                    // only needs the original indices the row already carries
                    if let idx = m.menuTrackIndex, (m.playlistSort[plId] ?? "order") == "order" {
                        if idx > 0 { actionRow("moveUp", "Move up", th) { move(plId, from: idx, to: idx - 1) } }
                        actionRow("moveDown", "Move down", th) { move(plId, from: idx, to: idx + 1) }
                    }
                    actionRow("trash", armRemove ? "Tap again to remove" : "Remove from playlist", th, color: th.danger) {
                        if armRemove { removeFromPlaylist(plId) }
                        else { armRemove = true; Task { try? await Task.sleep(for: .seconds(4)); armRemove = false } }
                    }
                }
            }
        }
        .task { sharesUnsupported = await DataStore.shares().unsupported }
    }
    /// getUser roles: a user without shareRole/downloadRole gets a 50x on every attempt — hide the row.
    private func visible(_ label: String, _ sharesUnsupported: Bool) -> Bool {
        if label == "Share" { return m.canShare && !sharesUnsupported }
        if label == "Download" { return m.canDownload }
        // sonicSimilarity is plugin-gated: the server only advertises it when a provider is loaded,
        // and without one the endpoint answers a bare 404. The extension list is the only gate.
        if label == "Sonic mix" { return serverExtensions.contains("sonicSimilarity") }
        return true
    }
    private func toggleStar(_ mt: QTrack) {
        let v = !mt.star
        m.closeTrackMenu()
        m.setQueueStar(mt.id, v) // optimistic, like the player's star
        Task {
            do { try await (v ? getClient().star(mt.id, type: "song") : getClient().unstar(mt.id, type: "song")); m.bumpData() } // bump-on-confirm (see PlayerView.toggleStar)
            catch { m.setQueueStar(mt.id, !v); m.showToast("Couldn't update favorite") }
        }
    }
    /// Menu-driven reorder: refetch the server order, move one id, replace. Costs a round-trip but
    /// never writes a stale list back.
    private func move(_ plId: String, from: Int, to: Int) {
        m.closeTrackMenu()
        Task {
            do {
                var ids = try await DataStore.playlistTracks(plId).map(\.id)
                guard ids.indices.contains(from), to >= 0, to < ids.count else { return }
                ids.insert(ids.remove(at: from), at: to)
                try await getClient().replacePlaylist(playlistId: plId, songIds: ids)
                m.bumpData()
            } catch { m.showToast("Move failed") }
        }
    }
    private func tap(_ item: (String, String, String?), _ mt: QTrack, _ downloaded: Bool) {
        switch item.1 {
        case "Download":
            m.closeTrackMenu()
            if downloaded { m.showToast("Already downloaded"); return }
            guard Downloads.hasRoom() else { m.showToast("Not enough storage for downloads"); return }
            m.showToast("Downloading…"); Task { let ok = await Downloads.downloadTrack(mt); m.showToast(ok ? "Downloaded" : "Download failed") }
        case "Go to album": m.closeTrackMenu(); if let a = mt.albumId { m.openAlbum(a) } else { m.showToast("No album info for this track") }
        case "Go to artist": m.closeTrackMenu(); if let a = mt.artistId { m.openArtist(a) } else { m.showToast("No artist info for this track") }
        case "Add to playlist": m.openAddToPlaylist(mt)
        case "Track info": m.openTrackInfo()
        case "Play next": m.closeTrackMenu(); Playback.shared.playNext(mt); m.showToast("Playing next")
        case "Play similar":
            m.closeTrackMenu(); m.showToast("Finding similar…")
            Task {
                let songs = (try? await getClient().getSimilarSongs2(mt.id, count: 50)) ?? []
                guard !songs.isEmpty else { m.showToast("No similar songs found"); return }
                // seed track first, then the similar run — Spotify's "go to song radio"
                let q = [mt] + songs.enumerated().map { DataStore.toQ(DataStore.mapTrack($1, $0)) }.filter { $0.id != mt.id }
                Playback.shared.play(q, 0)
            }
        case "Sonic mix":
            // same shape as Play similar, but the matches come from audio fingerprints, not tags
            m.closeTrackMenu(); m.showToast("Finding sonic matches…")
            Task {
                let songs = (try? await getClient().getSonicSimilarTracks(mt.id, count: 50)) ?? []
                guard !songs.isEmpty else { m.showToast("No sonic matches found"); return }
                let q = [mt] + songs.enumerated().map { DataStore.toQ(DataStore.mapTrack($1, $0)) }.filter { $0.id != mt.id }
                Playback.shared.play(q, 0)
            }
        case "Add to queue": m.closeTrackMenu(); Playback.shared.addToQueue(mt); m.showToast("Added to queue")
        case "Share":
            m.closeTrackMenu(); m.showToast("Creating share…")
            Task {
                if let url = try? await getClient().createShare(mt.id) {
                    UIPasteboard.general.string = url
                    m.showToast("Share link copied")
                } else { m.showToast("Share failed") }
            }
        default: m.menuAction(item.1)
        }
    }
    private func removeFromPlaylist(_ plId: String) {
        let idx = m.menuTrackIndex ?? 0
        m.closeTrackMenu()
        Task { do { try await getClient().updatePlaylist(playlistId: plId, songIndexToRemove: [idx]); m.bumpData(); m.showToast("Removed from playlist") } catch { m.showToast("Remove failed") } }
    }
}

private struct AddToPlaylistSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var manual: [UPlaylist] = []
    @State private var loading = true
    var body: some View {
        let th = m.theme0
        BottomSheet(panelBg: th.T.panel, onClose: { m.showAddToPlaylist = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Add to", title: "playlist") { m.showAddToPlaylist = false }
                ForEach(manual) { pl in
                    Button { add(pl.id) } label: { HStack(spacing: 16) { Icon(name: "addPlaylist", size: 19, color: th.T.muted); Text(pl.name).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1); Spacer(); mono("\(pl.count)", 10, tracking: 0.5).foregroundStyle(th.T.muted) }.padding(.vertical, 12).padding(.horizontal, 9).contentShape(Rectangle()) }.buttonStyle(.plain)
                }
                if manual.isEmpty { mono(loading ? "loading…" : "no playlists — create one first", 10, tracking: 1).foregroundStyle(th.T.muted).padding(.vertical, 16) }
            }
        }.task {
            // smart lists are materialized server playlists, rebuilt from their rules: a song added by
            // hand would vanish on the next rebuild (same filter as the Playlists tab)
            let smartIds = Set(m.createdLists.compactMap { if case .smart(let s) = $0 { return m.smartServerId(name: s.name) }; return nil })
            manual = ((try? await DataStore.playlists()) ?? []).filter { !smartIds.contains($0.id) }; loading = false
        }
    }
    private func add(_ plId: String) {
        guard let t = m.addTrack else { return }
        Task { do { try await getClient().updatePlaylist(playlistId: plId, songIdToAdd: [t.id]); m.showAddToPlaylist = false; m.bumpData(); m.showToast("Added to playlist") } catch { m.showToast("Add failed") } }
    }
}

private struct PlaylistMenuSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var name = ""
    @State private var confirming = false
    var body: some View {
        let th = m.theme0
        let pl = m.openList ?? UPlaylist(id: "", name: "", count: 0, dur: "", color: Tok.Light.ink, smart: false)
        BottomSheet(panelBg: th.T.panel, onClose: { m.showPlaylistMenu = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Playlist", title: "edit") { m.showPlaylistMenu = false }
                mono("Name", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.bottom, 6)
                TextField("name", text: $name).padding(.horizontal, 14).frame(height: 48).foregroundStyle(th.T.ink).tint(th.accentText).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.accent.opacity(0.35), lineWidth: 1))
                // smart lists rebuild from their rule: a hand-added song would vanish on the next open
                if !pl.smart { actionRow("addPlaylist", "Add songs", th) { m.startAddSongs(pl.id, pl.name) }.padding(.top, 6) }
                // setting custom art was a one-way door — nothing anywhere went back to the server cover
                let artKey = pl.id.isEmpty ? pl.name : pl.id
                if m.playlistArt[artKey] != nil {
                    actionRow("trash", "Remove custom artwork", th) { m.clearPlaylistArt(artKey); m.showToast("Artwork removed") }
                }
                if confirming {
                    mono(String(localized: "Delete \"\(pl.name)\"? This can't be undone."), 9.5, tracking: 0.3, upper: false).foregroundStyle(th.T.muted).padding(.top, 12).padding(.bottom, 10)
                    HStack(spacing: 10) {
                        sheetBtn("CANCEL", th.T.muted, th.T.screenBg, th) { confirming = false }
                        sheetBtn("DELETE", th.onDanger, th.danger, th, flex: 1.4) { if pl.smart { deleteSmart(pl) } else { doDelete(pl) } }
                    }
                } else {
                    HStack(spacing: 10) {
                        Button { confirming = true } label: { HStack(spacing: 8) { Icon(name: "trash", size: 16, color: th.danger); mono("DELETE", 11, tracking: 1.5).foregroundStyle(th.danger) }.frame(maxWidth: .infinity).frame(height: 50).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1)) }.buttonStyle(.plain)
                        sheetBtn("SAVE", th.onAccent, th.accent, th, flex: 1.4) { if pl.smart { saveSmart(pl) } else { save(pl) } }
                    }.padding(.top, 16)
                }
            }
        }.onAppear { name = pl.name }
    }
    private func save(_ pl: UPlaylist) {
        let nm = name.trimmingCharacters(in: .whitespaces)
        if nm.isEmpty || nm == pl.name { m.showPlaylistMenu = false; return }
        Task { do { try await getClient().updatePlaylist(playlistId: pl.id, name: nm); m.renameOpenList(nm); m.showPlaylistMenu = false; m.bumpData(); m.showToast("Renamed") } catch { m.showToast("Rename failed") } }
    }
    private func doDelete(_ pl: UPlaylist) {
        Task { do { try await getClient().deletePlaylist(pl.id); m.showPlaylistMenu = false; m.goBack(); m.bumpData(); m.showToast("Playlist deleted") } catch { m.showToast("Delete failed") } }
    }
    private func isSmart(_ c: CreatedList, _ name: String) -> Bool { if case .smart(let s) = c { return s.name == name }; return false }
    /// Smart lists live in createdLists (synced) and are keyed by NAME everywhere: the per-server
    /// playlist ids, the generated tint and custom art all move with a rename.
    private func saveSmart(_ pl: UPlaylist) {
        let nm = name.trimmingCharacters(in: .whitespaces)
        if nm.isEmpty || nm == pl.name { m.showPlaylistMenu = false; return }
        guard !m.createdLists.contains(where: { isSmart($0, nm) }) else { m.showToast("Name already taken"); return }
        m.createdLists = m.createdLists.map { c in
            if case .smart(var s) = c, s.name == pl.name { s.name = nm; return .smart(s) }
            return c
        }
        for (k, v) in m.smartServerIds where k.hasSuffix("|" + pl.name) {
            m.smartServerIds[k] = nil; m.smartServerIds[String(k.dropLast(pl.name.count)) + nm] = v
        }
        if let t = m.playlistTint.removeValue(forKey: pl.name) { m.playlistTint[nm] = t }
        if let a = m.playlistArt.removeValue(forKey: pl.name) { m.playlistArt[nm] = a }
        if let o = m.playlistSort.removeValue(forKey: pl.name) { m.playlistSort[nm] = o }
        m.touch()
        let sid = m.smartServerId(name: nm)
        // the pushed screen carries the old name as its identity: pop back to the list instead
        m.showPlaylistMenu = false; m.goBack(); m.bumpData(); m.showToast("Renamed")
        if let sid { Task { try? await getClient().updatePlaylist(playlistId: sid, name: nm) } } // best effort: the server copy's name
    }
    private func deleteSmart(_ pl: UPlaylist) {
        let sid = m.smartServerId(name: pl.name) // only the active server's copy is reachable
        m.createdLists.removeAll { isSmart($0, pl.name) }
        for k in m.smartServerIds.keys where k.hasSuffix("|" + pl.name) { m.smartServerIds[k] = nil }
        m.playlistTint[pl.name] = nil; m.playlistSort[pl.name] = nil
        m.clearPlaylistArt(pl.name) // also touch()es
        m.showPlaylistMenu = false; m.goBack(); m.bumpData(); m.showToast("Playlist deleted")
        if let sid { Task { try? await getClient().deletePlaylist(sid) } }
    }
}

private func sheetBtn(_ label: String, _ fg: Color, _ bg: Color, _ th: Theme, flex: CGFloat = 1, action: @escaping () -> Void) -> some View {
    Button(action: action) { mono(label, 11, tracking: 1.5).foregroundStyle(fg).frame(maxWidth: .infinity).frame(height: 50).background(RoundedRectangle(cornerRadius: 3).fill(bg)) }.buttonStyle(.plain).layoutPriority(Double(flex))
}

private struct SleepSheet: View {
    private var m: AppModel { AppModel.shared }
    private let opts: [(Int, String)] = [(0, "Off"), (15, "15 min"), (30, "30 min"), (45, "45 min"), (60, "60 min"), (-1, "End of track")]
    var body: some View {
        let th = m.theme0
        BottomSheet(panelBg: th.T.panel, onClose: { m.showSleep = false }) {
            VStack(alignment: .leading, spacing: 0) {
                mono("Sleep timer", 9, tracking: 3).foregroundStyle(th.accentText)
                Text("stop after").dataFont(24).foregroundStyle(th.T.ink).padding(.top, 3)
                // the picked cell alone can't tell 2 minutes left from 28
                if m.sleepMin > 0, let until = m.sleepUntil {
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        mono(String(localized: "\(max(0, Int(until.timeIntervalSinceNow / 60) + 1)) min left"), 10, tracking: 1).foregroundStyle(th.accentText)
                    }.padding(.top, 6)
                }
                Color.clear.frame(height: 18)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(opts, id: \.0) { o in
                        let on = m.sleepMin == o.0
                        Button { Playback.shared.setSleepTimer(o.0) } label: { mono(o.1, 12, tracking: 1).foregroundStyle(on ? th.onAccent : th.T.ink).frame(maxWidth: .infinity).frame(height: 50).background(RoundedRectangle(cornerRadius: 4).fill(on ? th.accent : th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? .clear : th.T.hair, lineWidth: 1)) }.buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }
}

private struct TrackInfoSheet: View {
    private var m: AppModel { AppModel.shared }
    var body: some View {
        let th = m.theme0
        let t = m.menuTrack ?? QTrack(id: "", title: "", artist: "", sec: 0, dur: "", color: Tok.darkInk, star: false)
        let off = m.offlineItem(t.id)
        let rows: [(String, String)] = [
            ("Artist", t.artist.isEmpty ? "—" : t.artist), ("Duration", t.dur.isEmpty ? (t.sec > 0 ? fmt(t.sec) : "—") : t.dur),
            ("Format", t.fmt?.uppercased() ?? "—"), ("Bitrate", t.bitRate.map { "\($0) kbps" } ?? "—"),
            ("Sample rate", t.sampleRate.map { "\(Double(Int(Double($0)/100))/10) kHz" } ?? "—"),
            ("ReplayGain", t.rgDb.map { String(format: "%+.1f dB", $0) } ?? "—"),
            // values render verbatim (they're mostly data): localize the few literal ones here
            ("Downloaded", off.map { String(format: NSLocalizedString("Yes · %@", comment: ""), Downloads.bytesLabel($0.size)) } ?? String(localized: "No"))]
        BottomSheet(panelBg: th.T.panel, onClose: { m.showTrackInfo = false }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) { Art(color: t.color, coverArt: t.coverArt, size: 46, radius: 3); VStack(alignment: .leading, spacing: 3) { Text(t.title).dataFont(16).foregroundStyle(th.T.ink).lineLimit(1); mono(t.artist, 10, tracking: 0.5, verbatim: true).foregroundStyle(th.T.muted).lineLimit(1) }; Spacer() }
                    .padding(.horizontal, 6).padding(.bottom, 16).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }.padding(.bottom, 6)
                ForEach(rows, id: \.0) { k, v in HStack(spacing: 12) { mono(k, 9, tracking: 1).foregroundStyle(th.T.muted).frame(width: 104, alignment: .leading); Text(v).dataFont(13).foregroundStyle(th.T.ink).lineLimit(1) }.padding(.vertical, 10).padding(.horizontal, 6) }
                // OpenSubsonic credits: "A feat. B" is one label, but each artist is its own page
                if t.artists.count > 1 {
                    ForEach(t.artists, id: \.id) { a in
                        Button { m.showTrackInfo = false; m.openArtist(a.id) } label: {
                            HStack(spacing: 12) {
                                mono("Credit", 9, tracking: 1).foregroundStyle(th.T.muted).frame(width: 104, alignment: .leading)
                                Text(a.name).dataFont(13).foregroundStyle(th.accentText).lineLimit(1)
                                Spacer(); Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true)
                            }.padding(.vertical, 10).padding(.horizontal, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct SortSheet: View {
    private var m: AppModel { AppModel.shared }
    var body: some View {
        let th = m.theme0
        let plKey = m.sortPlaylistKey // non-nil → sorting a playlist, not the library tab
        let tab = plKey != nil ? "playlist" : (m.toggles.offline ? "downloads" : m.libTab.rawValue)
        let opts = SORT_OPTS[tab] ?? []
        let cur = plKey.map { m.playlistSort[$0] ?? "order" } ?? sortKey(tab)
        BottomSheet(panelBg: th.T.panel, onClose: { m.showSort = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: String(format: NSLocalizedString("Sort · %@", comment: ""), NSLocalizedString(tab.capitalized, comment: "")), title: "order by") { m.showSort = false }
                ForEach(opts, id: \.key) { o in
                    Button {
                        if let k = plKey { m.setPlaylistSort(k, o.key) } else { setSort(tab, o.key) }
                        m.showSort = false
                    } label: { HStack(spacing: 16) { Icon(name: "check", size: 18, color: cur == o.key ? th.accentText : .clear); Text(NSLocalizedString(o.label, comment: "")).dataFont(15).foregroundStyle(cur == o.key ? th.accentText : th.T.ink); Spacer() }.padding(.vertical, 12).padding(.horizontal, 8).contentShape(Rectangle()) }.buttonStyle(.plain)
                        .accessibilityAddTraits(cur == o.key ? .isSelected : [])
                }
            }
        }
        .onDisappear { m.sortPlaylistKey = nil } // next open from Library must not target the playlist
    }
    private func sortKey(_ t: String) -> String { switch t { case "albums": return m.sort.albums; case "artists": return m.sort.artists; case "songs": return m.sort.songs; case "genres": return m.sort.genres; case "favorites": return m.sort.favorites; case "downloads": return m.sort.downloads; default: return "" } }
    private func setSort(_ t: String, _ k: String) { switch t { case "albums": m.setSort(\.albums, k); case "artists": m.setSort(\.artists, k); case "songs": m.setSort(\.songs, k); case "genres": m.setSort(\.genres, k); case "favorites": m.setSort(\.favorites, k); case "downloads": m.setSort(\.downloads, k); default: break } }
}

private let EQ_PRESETS: [(String, [Double])] = [
    ("Flat", [0,0,0,0,0,0,0,0,0,0]), ("Bass", [6,5,4,2,0,0,0,0,1,2]), ("Vocal", [-2,-1,0,2,4,4,3,1,0,-1]),
    ("Treble", [0,0,0,0,0,1,2,4,5,6]), ("Rock", [4,3,1,-1,-1,0,2,3,4,4]), ("Electronic", [5,4,1,0,-1,1,0,1,3,4])]

private struct EqSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var sel: Int?   // band under the finger / last touched
    private func freqLabel(_ hz: Float) -> String { hz >= 1000 ? "\(Int(hz/1000))K" : "\(Int(hz))" }
    var body: some View {
        let th = m.theme0
        BottomSheet(panelBg: th.T.panel, onClose: { m.showEq = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Audio", title: "equalizer") { m.showEq = false }
                HStack { VStack(alignment: .leading, spacing: 2) { Text("enable EQ").dataFont(15).foregroundStyle(th.T.ink); mono(m.eqPreset, 9, tracking: 0.5).foregroundStyle(th.T.muted) }; Spacer(); TEToggle(value: m.eqEnabled, trackOff: th.trackOff, accent: th.accent, label: "enable EQ") { toggleEq() } }
                    .padding(.vertical, 14).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }

                // band readout (ARC-style): value of the band being shaped
                HStack {
                    if let s = sel {
                        mono("\(m.eqGains[s] > 0 ? "+" : "")\(Int(m.eqGains[s]))dB · \(freqLabel(AudioEngine.bandFreqs[s]))Hz", 11, tracking: 1, upper: false).foregroundStyle(th.accentText)
                    } else {
                        mono("drag the curve to shape", 9, tracking: 1).foregroundStyle(th.T.muted)
                    }
                    Spacer()
                }.frame(height: 24).padding(.top, 12)

                EqGraph(gains: m.eqGains, sel: sel, th: th,
                        onChange: { i, db in sel = i; setBand(i, db) })
                    .frame(height: 180)
                    .background(RoundedRectangle(cornerRadius: 4).fill(th.T.screenBg))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.hair, lineWidth: 1))
                    .padding(.top, 4)
                HStack {
                    ForEach(Array(AudioEngine.bandFreqs.enumerated()), id: \.offset) { i, hz in
                        mono(freqLabel(hz), 9, tracking: 0).foregroundStyle(sel == i ? th.accentText : th.T.muted).frame(maxWidth: .infinity)
                    }
                }.padding(.top, 6).accessibilityHidden(true) // each band handle carries its own frequency

                mono("Presets", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.top, 16).padding(.bottom, 6)
                FlowChips(EQ_PRESETS.map { $0.0 }, selected: m.eqPreset, th: th) { name in if let p = EQ_PRESETS.first(where: { $0.0 == name }) { pickPreset(p) } }
                mono("EQ applies to library tracks (downloaded or cached); tracks play back-to-back gapless. Live radio is unaffected.", 9, tracking: 0, upper: false).foregroundStyle(th.T.muted).lineSpacing(2).padding(.top, 14)
            }
        }
    }
    private func setBand(_ i: Int, _ v: Double) {
        let nv = min(12, max(-12, v.rounded()))
        guard m.eqGains[i] != nv else { return } // drags fire per-pixel; only 1 dB steps commit
        var g = m.eqGains; g[i] = nv; m.setEqGains(g); Playback.shared.engine.setEqGains(g)
    }
    private func pickPreset(_ p: (String, [Double])) { sel = nil; m.setEqPreset(p.0, p.1); Playback.shared.engine.setEqGains(p.1) }
    private func toggleEq() { let on = !m.eqEnabled; m.setEqEnabled(on); Playback.shared.engine.setEqEnabled(on) }
}

// Frequency-response curve over the 10 fixed bands (Roon ARC-style, flat TE rendering): smooth
// line + soft fill, square handles, drag anywhere — nearest band by x, vertical = gain ±12 dB.
private struct EqGraph: View {
    let gains: [Double]
    let sel: Int?
    let th: Theme
    let onChange: (Int, Double) -> Void
    private let inset: CGFloat = 12   // keeps edge handles inside the frame
    private let maxDb = 12.0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let step = (w - inset * 2) / CGFloat(gains.count - 1)
            let pts = gains.enumerated().map { i, g in CGPoint(x: inset + CGFloat(i) * step, y: y(g, h)) }
            ZStack(alignment: .topLeading) {
                ForEach([12.0, 6, 0, -6, -12], id: \.self) { db in
                    th.T.hair.frame(height: db == 0 ? 1.5 : 1).position(x: w / 2, y: y(db, h))
                    mono(db > 0 ? "+\(Int(db))" : "\(Int(db))", 9, tracking: 0, upper: false)
                        .foregroundStyle(th.T.muted).position(x: 13, y: y(db, h) - 8).accessibilityHidden(true)
                }
                fillPath(pts, h: h).fill(th.accent.opacity(0.10))
                curvePath(pts).stroke(th.accent, lineWidth: 2)
                ForEach(pts.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(sel == i ? th.accent : th.T.panel)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(sel == i ? th.accent : th.T.keyBorder, lineWidth: 1))
                        .frame(width: 12, height: 12)
                        // drag-only otherwise: VoiceOver / Full Keyboard Access could not shape the EQ at all
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: "\(Int(AudioEngine.bandFreqs[safe: i] ?? 0)) Hz"))
                        .accessibilityValue(Text(verbatim: "\(Int(gains[i])) dB"))
                        .accessibilityAdjustableAction { d in onChange(i, gains[i] + (d == .increment ? 1 : -1)) }
                        .position(pts[i])
                }
            }
            .contentShape(Rectangle())
            // high priority: vertical drags on the graph must shape bands, not scroll the sheet
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { g in
                let i = max(0, min(gains.count - 1, Int(((g.location.x - inset) / step).rounded())))
                let db = Double((h / 2 - g.location.y) / (h / 2 - inset)) * maxDb
                onChange(i, db)
            })
        }
    }
    private func y(_ db: Double, _ h: CGFloat) -> CGFloat { h / 2 - CGFloat(db / maxDb) * (h / 2 - inset) }
    /// midpoint-smoothed path through the band points
    private func curvePath(_ pts: [CGPoint]) -> Path {
        var p = Path()
        guard let first = pts.first, let last = pts.last else { return p }
        p.move(to: first)
        var prev = first
        for pt in pts.dropFirst() {
            p.addQuadCurve(to: CGPoint(x: (prev.x + pt.x) / 2, y: (prev.y + pt.y) / 2), control: prev)
            prev = pt
        }
        p.addLine(to: last)
        return p
    }
    private func fillPath(_ pts: [CGPoint], h: CGFloat) -> Path {
        var p = curvePath(pts)
        guard let first = pts.first, let last = pts.last else { return p }
        p.addLine(to: CGPoint(x: last.x, y: h)); p.addLine(to: CGPoint(x: first.x, y: h)); p.closeSubpath()
        return p
    }
}

private struct FlowChips: View {
    let items: [String]; let selected: String; let th: Theme; let onPick: (String) -> Void
    init(_ items: [String], selected: String, th: Theme, onPick: @escaping (String) -> Void) { self.items = items; self.selected = selected; self.th = th; self.onPick = onPick }
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { it in
                let on = selected == it
                Button { onPick(it) } label: { mono(it, 10, tracking: 0.5).foregroundStyle(on ? th.onAccent : th.T.ink).padding(.horizontal, 12).frame(height: 32).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? .clear : th.T.hair, lineWidth: 1)).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct CreateListSheet: View {
    private var m: AppModel { AppModel.shared }
    var body: some View {
        let th = m.theme0
        let smart = m.newListType == "smart"
        BottomSheet(panelBg: th.T.panel, onClose: { m.showCreateList = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "New list", title: "create") { m.showCreateList = false }
                mono("Type", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.bottom, 6)
                HStack(spacing: 6) {
                    ForEach(["manual", "smart"], id: \.self) { id in
                        let on = m.newListType == id
                        Button { m.newListType = id } label: { mono(id, 11, tracking: 1.5).foregroundStyle(on ? th.onAccent : th.T.muted).frame(maxWidth: .infinity).frame(height: 44).background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? .clear : th.T.hair, lineWidth: 1)) }.buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.bottom, 16)
                mono("Name", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.bottom, 6)
                TextField("name", text: Binding(get: { m.newListName }, set: { m.newListName = $0 })).padding(.horizontal, 14).frame(height: 48).foregroundStyle(th.T.ink).tint(th.accentText).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.accent.opacity(0.35), lineWidth: 1))
                if smart {
                    if !Navidrome.available {
                        mono("this list is a copy that refreshes each time you open it. to make it update on its own, re-save your server in settings.", 9, tracking: 0.3, upper: false)
                            .foregroundStyle(th.T.muted).lineSpacing(2).padding(.top, 12)
                    }
                    mono("Rule · auto-updating", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.top, 16).padding(.bottom, 6)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                        ForEach(SMART_RULES.filter { !$0.nativeOnly || Navidrome.available }, id: \.id) { r in
                            let on = m.newSmartRule == r.id
                            Button { m.newSmartRule = r.id } label: { mono(r.label, 10, tracking: 0.5).foregroundStyle(on ? th.onAccent : th.T.ink).frame(maxWidth: .infinity).frame(height: 44).background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? .clear : th.T.hair, lineWidth: 1)) }.buttonStyle(.plain)
                                .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    if m.newSmartRule == "custom" { customBuilder(th) }
                } else {
                    mono("Start empty — add tracks from any album or the track ⋯ menu.", 9.5, tracking: 0, upper: false).foregroundStyle(th.T.muted).lineSpacing(2).padding(.vertical, 16)
                }
                HStack(spacing: 10) {
                    sheetBtn("CANCEL", th.T.muted, th.T.screenBg, th) { m.showCreateList = false }
                    sheetBtn("CREATE", th.onAccent, th.accent, th, flex: 1.4) { create(smart) }
                }.padding(.top, 16)
            }
        }
    }
    @ViewBuilder private func customBuilder(_ th: Theme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            mono("Field", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.bottom, 6)
            chipRow(SMART_FIELDS.map { $0.label }, index: m.customField, th: th) { m.customField = $0; m.customValText = "" }
            mono("Condition", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.top, 12).padding(.bottom, 6)
            chipRow(SMART_OPS, index: m.customOp, th: th) { m.customOp = $0 }
            mono("Value", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.top, 12).padding(.bottom, 6)
            TextField(SMART_FIELDS[m.customField].vals.first.map { "type any value (e.g. \($0))" } ?? "type any value (e.g. Radiohead)", text: Binding(get: { m.customValText }, set: { m.customValText = $0 }))
                .padding(.horizontal, 14).frame(height: 42).foregroundStyle(th.T.ink).tint(th.accentText).background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.accent.opacity(0.35), lineWidth: 1)).padding(.bottom, 8)
            FlowChips(SMART_FIELDS[m.customField].vals, selected: m.customValText, th: th) { m.customValText = $0 }
        }.padding(12).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.hair, lineWidth: 1)).padding(.top, 16)
    }
    private func chipRow(_ items: [String], index: Int, th: Theme, onPick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 5) { ForEach(Array(items.enumerated()), id: \.offset) { i, it in let on = index == i; Button { onPick(i) } label: { mono(it, 10, tracking: 0.5).foregroundStyle(on ? th.onAccent : th.T.ink).padding(.horizontal, 11).frame(height: 30).background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? .clear : th.T.keyBorder, lineWidth: 1)).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []) } }
    }
    private func create(_ smart: Bool) {
        if smart { m.saveCreateList(); m.bumpData(); return }
        let name = m.newListName.trimmingCharacters(in: .whitespaces).isEmpty ? "New Playlist" : m.newListName
        Task { do {
            let created = try await getClient().createPlaylist(name)
            m.setPlaylistTint(created.id, PALETTE.randomElement()!) // generated cover, synced via the persisted subset
            m.showCreateList = false; m.bumpData(); m.showToast("Playlist created")
        } catch { m.showToast("Create failed") } }
    }
}

// Internet radio management (createInternetRadioStation & friends). Admin-only on every server that
// implements it, so the Library entry points are gated on m.isAdmin — this sheet just edits fields.
private struct RadioSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var name = ""
    @State private var url = ""
    @State private var home = ""
    var body: some View {
        let th = m.theme0
        let editing = m.editRadio
        BottomSheet(panelBg: th.T.panel, onClose: { m.showRadioEdit = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Internet radio", title: editing == nil ? "new station" : "edit station") { m.showRadioEdit = false }
                field("Name", $name, "station name", th: th)
                field("Stream URL", $url, "https://stream.example.net/live", th: th)
                field("Home page", $home, "optional", th: th)
                HStack(spacing: 10) {
                    sheetBtn("CANCEL", th.T.muted, th.T.screenBg, th) { m.showRadioEdit = false }
                    sheetBtn("SAVE", th.onAccent, th.accent, th, flex: 1.4) { save(editing) }
                }.padding(.top, 16)
            }
        }.onAppear { if let r = editing { name = r.name; url = r.streamUrl ?? ""; home = r.homeUrl ?? "" } }
    }
    private func save(_ editing: URadio?) {
        let n = name.trimmingCharacters(in: .whitespaces), u = url.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !u.isEmpty else { m.showToast("Name and stream URL required"); return }
        let hp = home.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                if let r = editing { try await getClient().updateInternetRadioStation(id: r.id, name: n, streamUrl: u, homepageUrl: hp.isEmpty ? nil : hp) }
                else { try await getClient().createInternetRadioStation(name: n, streamUrl: u, homepageUrl: hp.isEmpty ? nil : hp) }
                m.showRadioEdit = false; m.bumpData(); m.showToast("Station saved")
            } catch { m.showToast("Save failed") }
        }
    }
    @ViewBuilder private func field(_ label: String, _ value: Binding<String>, _ ph: String, th: Theme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            mono(label, 9, tracking: 1.5).foregroundStyle(th.T.muted)
            TextField(NSLocalizedString(ph, comment: ""), text: value)
                .accessibilityLabel(NSLocalizedString(label, comment: ""))
                .textInputAutocapitalization(.never).autocorrectionDisabled().dataFont(15).foregroundStyle(th.T.ink).tint(th.accentText)
                .keyboardType(label == "Name" ? .default : .URL)
                .padding(.horizontal, 14).frame(minHeight: 48).background(RoundedRectangle(cornerRadius: 4).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.hair, lineWidth: 1))
        }.padding(.bottom, 12)
    }
}

// Edit an existing share's description + expiry (updateShare). Creating one stays a single tap from
// the track menu — this is the "actually, make it expire" afterthought, not a step in the flow.
private struct ShareEditSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var desc = ""
    @State private var expiry = ""   // empty = untouched: the share keeps whatever expiry it has
    private let opts: [(String, Int)] = [("24 hours", 1), ("7 days", 7), ("30 days", 30), ("never", 0)]
    var body: some View {
        let th = m.theme0
        BottomSheet(panelBg: th.T.panel, onClose: { m.showShareEdit = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: "Share", title: "edit link") { m.showShareEdit = false }
                mono("Description", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.bottom, 6)
                TextField("optional", text: $desc)
                    .dataFont(15).foregroundStyle(th.T.ink).tint(th.accentText)
                    .padding(.horizontal, 14).frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(th.accent.opacity(0.35), lineWidth: 1))
                mono("Expires", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.top, 16).padding(.bottom, 6)
                FlowChips(opts.map(\.0), selected: expiry, th: th) { expiry = $0 }
                mono("Pick nothing to keep the current expiry.", 9, tracking: 0, upper: false).foregroundStyle(th.T.muted).padding(.top, 9)
                HStack(spacing: 10) {
                    sheetBtn("CANCEL", th.T.muted, th.T.screenBg, th) { m.showShareEdit = false }
                    sheetBtn("SAVE", th.onAccent, th.accent, th, flex: 1.4) { save() }
                }.padding(.top, 16)
            }
        }.onAppear { desc = m.editShare?.desc ?? "" }
    }
    private func save() {
        guard let sh = m.editShare else { m.showShareEdit = false; return }
        // epoch 0 is how Subsonic says "no expiry"; an untouched picker sends no expires at all
        let when: Date? = expiry.isEmpty ? nil
            : (opts.first { $0.0 == expiry }.map { $0.1 > 0 ? Date().addingTimeInterval(Double($0.1) * 86400) : Date(timeIntervalSince1970: 0) })
        let text = desc.trimmingCharacters(in: .whitespaces)
        m.showShareEdit = false
        Task {
            do { try await getClient().updateShare(sh.id, description: text, expires: when); m.bumpData(); m.showToast("Share updated") }
            catch { m.showToast("Update failed") }
        }
    }
}

private struct AddServerSheet: View {
    private var m: AppModel { AppModel.shared }
    @State private var name = ""; @State private var url = "https://"; @State private var mirrors = ""; @State private var user = ""; @State private var pass = ""
    @State private var apiKey = ""
    @State private var confirmingRemove = false
    @State private var armKeyRemove = false
    var body: some View {
        let th = m.theme0
        let editing = m.editServerId != nil
        BottomSheet(panelBg: th.T.panel, onClose: { m.showAddServer = false }) {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(eyebrow: editing ? "Edit connection" : "New connection", title: editing ? "edit server" : "add server") { m.showAddServer = false }
                field("Display name", $name, "optional", th: th)
                field("Server URL", $url, "https://music.example.net", th: th)
                httpWarning(url, th).padding(.top, -6).padding(.bottom, 12)
                field("Backup URLs", $mirrors, "optional · one per line, tried in order", axis: true, th: th)
                field("Username", $user, "username", th: th)
                field("Password", $pass, editing ? "leave blank to keep current" : "password", secure: true, th: th)
                // OpenSubsonic API key: requests then carry the key instead of the password-derived token
                field("API key", $apiKey, editing ? "optional · blank keeps the current one" : "optional · from your Navidrome profile", secure: true, th: th)
                if let id = m.editServerId, m.servers.first(where: { $0.id == id })?.apiKey != nil {
                    // a revoked key fails every request — this is the way back to the password token
                    // two taps: removing it immediately switches every request back to the password
                    Button {
                        if armKeyRemove { armKeyRemove = false; m.removeApiKey(id) }
                        else { armKeyRemove = true; Task { try? await Task.sleep(for: .seconds(4)); armKeyRemove = false } }
                    } label: {
                        mono(armKeyRemove ? "Tap again to remove" : "Remove API key", 9.5, tracking: 1).foregroundStyle(th.danger).frame(maxWidth: .infinity, alignment: .leading).frame(height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.top, -6).padding(.bottom, 8)
                }
                if !m.connectError.isEmpty { mono(m.connectError, 9.5, tracking: 0.5, upper: false).foregroundStyle(th.danger).padding(.bottom, 10) }
                selfSignedRow(th).padding(.top, 6).padding(.bottom, 18)
                if confirmingRemove {
                    let hasDl = m.editServerId.map { id in m.offline.values.contains { $0.serverId == id } } ?? false
                    mono(String(localized: hasDl ? "Remove \"\(name)\"? You can keep its downloads on this device or delete them too." : "Remove \"\(name)\"?"), 9.5, tracking: 0.3, upper: false).foregroundStyle(th.T.muted).padding(.bottom, 10)
                    HStack(spacing: 10) {
                        sheetBtn("CANCEL", th.T.muted, th.T.screenBg, th) { confirmingRemove = false }
                        sheetBtn(hasDl ? "REMOVE + DELETE DOWNLOADS" : "REMOVE", th.onDanger, th.danger, th, flex: 1.4) { doRemove(deleteDownloads: hasDl) }
                    }
                    if hasDl {
                        // a server's downloads go with it by default; keeping them is the deliberate opt-out
                        sheetBtn("REMOVE · KEEP DOWNLOADS", th.onDanger, th.danger, th) { doRemove(deleteDownloads: false) }.padding(.top, 8)
                    }
                } else {
                    HStack(spacing: 10) {
                        sheetBtn("CANCEL", th.T.muted, th.T.screenBg, th) { m.showAddServer = false }
                        sheetBtn(m.connecting ? "TESTING…" : "TEST & SAVE", th.onAccent, th.accent, th, flex: 1.4) { onSave() }
                    }
                    if editing {
                        Button { confirmingRemove = true } label: {
                            HStack(spacing: 8) { Icon(name: "trash", size: 15, color: th.danger); mono("Remove server", 10, tracking: 1.5).foregroundStyle(th.danger) }
                                .frame(maxWidth: .infinity).frame(height: 44)
                        }.buttonStyle(.plain).padding(.top, 8)
                    }
                }
            }
        }.onAppear {
            if let id = m.editServerId, let s = m.servers.first(where: { $0.id == id }) {
                name = s.name; url = s.url; user = s.username
                mirrors = s.allURLs.dropFirst().joined(separator: "\n")
            }
        }
    }
    private func doRemove(deleteDownloads: Bool) {
        guard let id = m.editServerId else { return }
        m.removeServer(id, deleteDownloads: deleteDownloads)
        m.showAddServer = false
        m.showToast("Server removed")
    }
    private func onSave() {
        let editing = m.editServerId != nil
        if pass.isEmpty && !editing { m.showToast("Password required"); return }
        let urls = [url] + mirrors.split(whereSeparator: \.isNewline).map(String.init)
        Task {
            await m.saveServer(editingId: m.editServerId, name: name, urls: urls, username: user, password: pass, apiKey: apiKey)
            if m.connectError.isEmpty { m.showAddServer = false }
        }
    }
    @ViewBuilder private func field(_ label: String, _ value: Binding<String>, _ ph: String, secure: Bool = false, axis: Bool = false, th: Theme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            mono(label, 9, tracking: 1.5).foregroundStyle(th.T.muted)
            Group {
                if secure { SecureField(NSLocalizedString(ph, comment: ""), text: value) }
                else if axis { TextField(NSLocalizedString(ph, comment: ""), text: value, axis: .vertical).lineLimit(1...4).padding(.vertical, 14) }
                else { TextField(NSLocalizedString(ph, comment: ""), text: value) }
            }
                .accessibilityLabel(NSLocalizedString(label, comment: ""))
                .textInputAutocapitalization(.never).autocorrectionDisabled().dataFont(15).foregroundStyle(th.T.ink).tint(th.accentText)
                // URL keyboard + content types: without these iOS never offers saved Subsonic credentials
                .keyboardType(label == "Server URL" ? .URL : .default)
                // the API key is not a password: .password made the keychain offer (and save over) the login
                .textContentType(label == "Server URL" ? UITextContentType.URL : label == "Username" ? .username : label == "Password" ? .password : nil)
                .padding(.horizontal, 14).frame(minHeight: 48).background(RoundedRectangle(cornerRadius: 4).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.hair, lineWidth: 1))
        }.padding(.bottom, 12)
    }
}

/// Inline note under a server URL field: plain http is fine on a home LAN, not on café Wi-Fi.
/// Muted, not danger: it's information, not an error.
@ViewBuilder func httpWarning(_ url: String, _ th: Theme) -> some View {
    if url.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("http://") {
        mono("http:// isn't encrypted — fine at home, risky on public Wi-Fi", 9.5, tracking: 0.3, upper: false)
            .foregroundStyle(th.T.muted).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Self-signed toggle + its label as ONE control: only the 50pt switch was tappable, and VoiceOver
/// met the label and the switch as two elements.
func selfSignedRow(_ th: Theme) -> some View {
    let m = AppModel.shared
    return Button { m.toggleSelfSigned() } label: {
        HStack(spacing: 10) {
            TEToggle(value: m.draftSelfSigned, trackOff: th.trackOff, accent: th.accent) { m.toggleSelfSigned() }.accessibilityHidden(true)
            mono("Allow self-signed cert", 10, tracking: 0.5).foregroundStyle(th.T.muted)
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Allow self-signed cert"))
    .accessibilityValue(m.draftSelfSigned ? Text("On") : Text("Off"))
    .accessibilityAddTraits(.isToggle)
}

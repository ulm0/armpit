import SwiftUI
import AVFoundation

// TE-styled tvOS sheets for the player: equalizer, signal path, sleep timer, song options.
// Ports of the iPhone's EqSheet / SignalSheet / SleepSheet / TrackMenu+TrackInfoSheet
// (Sources/Screens/Sheets.swift), reshaped for remote-driven focus.

// MARK: - sheet chrome (eyebrow + lowercase title, flat TE fills — Sheets.swift's SheetHeader look)
// Presented via .fullScreenCover(.presentationBackground(.clear)) — the tvOS .sheet card clipped
// and misplaced the panels. Full-screen scrim + a centered flat TE panel sized to its content;
// the cover contains focus for free and Menu dismisses it (inner pages intercept onExitCommand).

private struct TVSheet<Content: View>: View {
    let eyebrow: LocalizedStringKey
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            TE.scrim.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(eyebrow).font(tvMono(22)).tracking(4).textCase(.uppercase).foregroundStyle(TE.accentText)
                Text(title).font(.system(size: 40, weight: .light)).foregroundStyle(TE.ink)
                    .padding(.top, 8).padding(.bottom, 44)
                content
            }
            .padding(48)
            .frame(width: 1100, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(TE.panel))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(TE.hair, lineWidth: 1))
            .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - equalizer (10-band AVAudioUnitEQ via the shared engine, like the phone)
// Remote interaction: click the graph to edit, ◀ ▶ picks a band, ▲ ▼ nudges ±1 dB, menu exits.

private let TV_EQ_PRESETS: [(String, [Double])] = [
    ("Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), ("Bass", [6, 5, 4, 2, 0, 0, 0, 0, 1, 2]),
    ("Vocal", [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1]), ("Treble", [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
    ("Rock", [4, 3, 1, -1, -1, 0, 2, 3, 4, 4]), ("Electronic", [5, 4, 1, 0, -1, 1, 0, 1, 3, 4])]

struct TVEqSheet: View {
    @Environment(TVPlayer.self) private var player
    @State private var editing = false
    @State private var sel = 4
    @FocusState private var graphFocused: Bool

    var body: some View {
        TVSheet(eyebrow: "Audio", title: "equalizer") {
            Button { player.setEqEnabled(!player.eqEnabled) } label: {
                HStack(spacing: 16) {
                    Text("enable EQ").font(tvMono(26)).foregroundStyle(TE.ink)
                    Text(verbatim: player.eqPreset).font(tvMono(22)).foregroundStyle(TE.muted)
                    Spacer(minLength: 0)
                    Rectangle().fill(player.eqEnabled ? TE.accent : TE.hair).frame(width: 12, height: 12)
                    Text(verbatim: player.eqEnabled ? "ON" : "OFF").font(tvMono(22))
                        .foregroundStyle(player.eqEnabled ? TE.accentText : TE.muted)
                }
                .padding(.horizontal, 24).frame(height: 64)
            }
            .buttonStyle(TEButtonStyle(scale: 1.01))
            .padding(.bottom, 20)

            HStack(spacing: 10) {
                ForEach(TV_EQ_PRESETS, id: \.0) { p in
                    TEChip(verbatim: p.0, on: player.eqPreset == p.0, height: 52) { player.setEqGains(p.1, preset: p.0) }
                }
            }
            .padding(.bottom, 28)

            graph
            // typed key: a ternary of literals is a String, and Text(String) renders verbatim
            let hint: LocalizedStringKey = editing ? "◀ ▶ band · ▲ ▼ gain" : "click to edit bands"
            Text(hint)
                .font(tvMono(22)).foregroundStyle(editing ? TE.accentText : TE.muted)
                .padding(.top, 14)
        }
    }

    @ViewBuilder private var graph: some View {
        let base = Button { editing.toggle() } label: {
            HStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { bandColumn($0) }
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(TVEqGraphStyle(editing: editing))
        .focused($graphFocused)

        Group {
            if editing {
                base
                    .onMoveCommand { dir in
                        switch dir {
                        case .left: sel = max(0, sel - 1)
                        case .right: sel = min(9, sel + 1)
                        case .up: bump(1)
                        case .down: bump(-1)
                        @unknown default: break
                        }
                    }
                    .onExitCommand { editing = false }
            } else {
                base
            }
        }
        .onChange(of: editing) { _, _ in graphFocused = true } // the branch swap must not drop focus
    }

    private func bump(_ d: Double) {
        var g = player.eqGains
        g[sel] = min(12, max(-12, g[sel] + d)) // ±12 dB, same range as the phone's graph
        player.setEqGains(g, preset: "Custom")
    }

    private func bandColumn(_ i: Int) -> some View {
        let g = player.eqGains[i]
        let on = editing && sel == i
        let h: CGFloat = 260
        return VStack(spacing: 12) {
            Text(verbatim: g == 0 ? "0" : String(format: "%+.0f", g))
                .font(tvMono(22)).foregroundStyle(on ? TE.accentText : TE.muted)
            ZStack {
                RoundedRectangle(cornerRadius: 2).fill(TE.hair).frame(width: 6, height: h)
                Rectangle().fill(TE.hair).frame(width: 26, height: 1) // 0 dB line
                RoundedRectangle(cornerRadius: 2)
                    .fill(on ? TE.accent : TE.panel)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(on ? TE.accent : TE.muted, lineWidth: 1))
                    .frame(width: 22, height: 22)
                    .offset(y: -CGFloat(g / 12) * (h / 2 - 11))
            }
            Text(verbatim: freqLabel(AudioEngine.bandFreqs[i]))
                .font(tvMono(22)).foregroundStyle(on ? TE.accentText : TE.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private func freqLabel(_ hz: Float) -> String { hz >= 1000 ? "\(Int(hz / 1000))K" : "\(Int(hz))" }
}

private struct TVEqGraphStyle: ButtonStyle {
    let editing: Bool
    func makeBody(configuration: Configuration) -> some View { F(configuration: configuration, editing: editing) }
    private struct F: View {
        let configuration: Configuration
        let editing: Bool
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 4).fill(TE.bg))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .stroke(editing ? TE.accent : (focused ? TE.accent.opacity(0.6) : TE.hair),
                            lineWidth: editing || focused ? 2 : 1))
        }
    }
}

// MARK: - signal path (Roon ARC-style chain, TE timeline rail — port of the iPhone's SignalSheet)
// source → delivery → gapless → tone → loudness → output. Every stage is real state; the
// interactive rows (gapless / tone / loudness) toggle or jump.

private let TV_LOSSLESS: Set<String> = ["flac", "alac", "wav", "aiff", "aif", "ape", "wv", "dsf", "dff"]

struct TVSignalSheet: View {
    @Environment(TVPlayer.self) private var player
    var onEq: () -> Void

    var body: some View {
        TVSheet(eyebrow: "Signal path", title: "playback chain") {
            let t = player.current
            let lossless = (t?.suffix?.lowercased()).map { TV_LOSSLESS.contains($0) } ?? false
            row(dot: t?.suffix == nil || lossless ? TE.accent : TE.muted,
                title: sourceTitle(t),
                sub: t?.suffix == nil ? String(localized: "source")
                    : String(localized: "source") + " · " + String(localized: lossless ? "lossless" : "lossy"))
            row(dot: TE.muted, title: deliveryTitle(), sub: String(localized: "delivery"))
            row(dot: player.gapless ? TE.accent : TE.muted,
                title: "gapless · " + String(localized: player.gapless ? "on" : "off"),
                sub: String(localized: "playback")) { player.gapless.toggle() }
            row(dot: player.eqEnabled ? TE.accent : TE.muted,
                title: String(localized: "equalizer") + " · " + (player.eqEnabled ? player.eqPreset : String(localized: "off")),
                sub: String(localized: "tone")) { onEq() }
            row(dot: player.replaygain ? TE.accent : TE.muted,
                title: rgTitle(t), sub: String(localized: "loudness")) { player.replaygain.toggle() }
            row(dot: TE.accent, title: outputName(), sub: String(localized: "output"), last: true)
        }
    }

    /// "FLAC · 44.1kHz · 1040k" — everything known about the source; "live stream" for radio.
    private func sourceTitle(_ t: SongDTO?) -> String {
        guard let f = t?.suffix else { return String(localized: "live stream") }
        var parts = [f.uppercased()]
        if let sr = t?.samplingRate { parts.append("\(Double(Int(Double(sr) / 100)) / 10)kHz") }
        if let br = t?.bitRate { parts.append("\(br)k") }
        return parts.joined(separator: " · ")
    }

    private func deliveryTitle() -> String {
        let p = TVPrefs.shared
        return p.streamFmt == "raw" ? String(localized: "stream · original quality")
            : String(localized: "stream · mp3 transcode") + " · \(p.streamRate)k"
    }

    private func rgTitle(_ t: SongDTO?) -> String {
        guard player.replaygain else { return String(localized: "replaygain · off") }
        if let db = t?.replayGain?.trackGain { return String(localized: "replaygain") + String(format: " · %+.1fdB", db) }
        return String(localized: "replaygain · no RG tags")
    }

    private func outputName() -> String {
        AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "Apple TV"
    }

    @ViewBuilder private func row(dot: Color, title: String, sub: String, last: Bool = false, action: (() -> Void)? = nil) -> some View {
        Button { action?() } label: {
            HStack(alignment: .top, spacing: 24) {
                // timeline column: square node + connecting hairline (ARC's rail, TE squares)
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2).fill(dot).frame(width: 14, height: 14).padding(.top, 10)
                    if !last { Rectangle().fill(TE.hair).frame(width: 1, height: 50) }
                }
                .frame(width: 16)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title).font(.system(size: 24)).foregroundStyle(TE.ink)
                    Text(verbatim: sub).font(tvMono(22)).textCase(.uppercase).foregroundStyle(TE.muted)
                }
                Spacer(minLength: 0)
                if action != nil { Text(verbatim: "›").font(tvMono(26)).foregroundStyle(TE.muted) }
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
        .disabled(action == nil)
    }
}

// MARK: - sleep timer (compact chip sheet)

struct TVSleepSheet: View {
    @Environment(TVPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    // -1 = stop at the end of the current track (phone SleepSheet)
    private let opts: [(Int, LocalizedStringKey)] = [(0, "Off"), (15, "15 min"), (30, "30 min"), (45, "45 min"), (60, "60 min"), (-1, "End of track")]

    var body: some View {
        TVSheet(eyebrow: "Sleep timer", title: "stop after") {
            HStack(spacing: 10) {
                ForEach(opts, id: \.0) { o in
                    TEChip(o.1, on: player.sleepMinutes == o.0, height: 60) { player.setSleep(o.0); dismiss() }
                }
            }
        }
    }
}

// MARK: - song options (menuDots — port of the phone's TrackMenu subset that makes sense on TV)

struct TVTrackMenuSheet: View {
    // nil (uiTest hook / no destination) = the row stays hidden; the parent owns the push
    var onGoAlbum: ((String, String) -> Void)? = nil
    var onGoArtist: ((String) -> Void)? = nil
    /// a row's track (long-press "Add to playlist"); nil = the playing track
    var song: SongDTO? = nil
    /// opened straight on the playlists page: Menu/Back there closes the sheet
    var playlistsOnly = false
    @Environment(TVPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page
    @State private var playlists: [PlaylistDTO]?
    @State private var playlistsFailed = false
    @State private var playlistsAttempt = 0
    @State private var addError = false
    private enum Page { case menu, playlists, info }
    private var track: SongDTO? { song ?? player.current }

    init(onGoAlbum: ((String, String) -> Void)? = nil, onGoArtist: ((String) -> Void)? = nil,
         song: SongDTO? = nil, playlistsOnly: Bool = false) {
        self.onGoAlbum = onGoAlbum; self.onGoArtist = onGoArtist
        self.song = song; self.playlistsOnly = playlistsOnly
        _page = State(initialValue: playlistsOnly ? .playlists : .menu)
    }

    private func back() { if playlistsOnly { dismiss() } else { page = .menu } }

    /// pages with nothing else focusable still need a focus target (and a visible way out)
    private var backKey: some View {
        Button(action: back) {
            Text("Back").font(tvMono(22)).textCase(.uppercase).foregroundStyle(TE.muted)
                .padding(.horizontal, 28).frame(height: 56)
        }
        .buttonStyle(TEButtonStyle(scale: 1.02))
        .padding(.top, 24)
    }

    var body: some View {
        Group {
            switch page {
            case .menu:
                TVSheet(eyebrow: "Track", title: "options") {
                    if let t = track {
                        header(t)
                        // gated like the phone: the "favorite button" setting claimed to control this
                        if TVPrefs.shared.showRatings {
                            menuRow("star", t.starred == nil ? "Favorite" : "Remove favorite",
                                    filled: t.starred != nil, tint: t.starred != nil ? TE.accentText : nil) { player.toggleStar() }
                        }
                        menuRow("shuffle", "Play similar") { dismiss(); player.playSimilar(t) }
                        if let onGoAlbum, let id = t.albumId {
                            menuRow("goAlbum", "Go to album") { dismiss(); onGoAlbum(id, t.album ?? t.title) }
                        }
                        if let onGoArtist, let id = t.artistId {
                            menuRow("goArtist", "Go to artist") { dismiss(); onGoArtist(id) }
                        }
                        menuRow("addPlaylist", "Add to playlist") { page = .playlists }
                        menuRow("info", "Track info") { page = .info }
                    }
                }
            case .playlists:
                TVSheet(eyebrow: "Add to", title: "playlist") {
                    if playlistsFailed { // a dead fetch used to read as "no playlists — create one"
                        TVLoadFailed(size: 22) { playlistsFailed = false; playlistsAttempt += 1 }
                    } else if let playlists {
                        if playlists.isEmpty {
                            Text("no playlists — create one first").font(tvMono(22)).foregroundStyle(TE.muted)
                            backKey
                        } else {
                            ScrollView(showsIndicators: false) { // long lists must stay inside the panel
                                LazyVStack(spacing: 0) {
                                    ForEach(playlists, id: \.id) { pl in
                                        Button { add(pl.id) } label: {
                                            HStack(spacing: 24) {
                                                Icon(name: "addPlaylist", size: 26, color: TE.muted)
                                                Text(pl.name).font(.system(size: 26)).foregroundStyle(TE.ink).lineLimit(1)
                                                Spacer(minLength: 0)
                                                Text(verbatim: "\(pl.songCount ?? 0)").font(tvMono(22)).foregroundStyle(TE.muted)
                                            }
                                            .padding(.horizontal, 24).frame(height: 72)
                                        }
                                        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
                                    }
                                }
                            }
                            .frame(maxHeight: 560)
                        }
                        if addError { // a failed write used to close the sheet like a success
                            Text("Couldn't add to playlist").font(tvMono(22)).foregroundStyle(TE.danger)
                                .padding(.top, 16)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .task(id: playlistsAttempt) {
                    do { playlists = try await getClient().getPlaylists() } catch { playlistsFailed = true }
                }
                .onExitCommand(perform: back) // menu = back to options, not sheet dismissal
            case .info:
                TVSheet(eyebrow: "Track", title: "info") {
                    if let t = track {
                        header(t)
                        ForEach(Array(infoRows(t).enumerated()), id: \.offset) { _, r in
                            HStack(spacing: 24) {
                                Text(r.0).font(tvMono(22)).textCase(.uppercase)
                                    .foregroundStyle(TE.muted).frame(width: 260, alignment: .leading)
                                Text(verbatim: r.1).font(.system(size: 24)).foregroundStyle(TE.ink).lineLimit(1)
                            }
                            .padding(.vertical, 12).padding(.horizontal, 8)
                            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
                        }
                    }
                    backKey
                }
                .onExitCommand { page = .menu }
            }
        }
    }

    private func header(_ t: SongDTO) -> some View {
        HStack(spacing: 24) {
            TVArt(coverArt: t.coverArt, px: 200)
                .frame(width: 90, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.hair, lineWidth: 1))
            VStack(alignment: .leading, spacing: 6) {
                Text(t.title).font(.system(size: 28)).foregroundStyle(TE.ink).lineLimit(1)
                Text(t.artist ?? "").font(tvMono(22)).foregroundStyle(TE.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 20)
        .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
        .padding(.bottom, 12)
    }

    private func menuRow(_ icon: String, _ label: LocalizedStringKey, filled: Bool = false,
                         tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 24) {
                Icon(name: icon, size: 26, color: tint ?? TE.muted, filled: filled)
                Text(label).font(tvMono(26)).foregroundStyle(tint ?? TE.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24).frame(height: 76)
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
    }

    private func infoRows(_ t: SongDTO) -> [(LocalizedStringKey, String)] {
        [("Artist", t.artist ?? "—"),
         ("Album", t.album ?? "—"),
         ("Duration", t.duration.map { mmss(Double($0)) } ?? "—"),
         ("Format", t.suffix?.uppercased() ?? "—"),
         ("Bitrate", t.bitRate.map { "\($0) kbps" } ?? "—"),
         ("Sample rate", t.samplingRate.map { "\(Double(Int(Double($0) / 100)) / 10) kHz" } ?? "—")]
    }

    private func add(_ plId: String) {
        guard let t = track else { return }
        Task {
            do {
                try await getClient().updatePlaylist(playlistId: plId, songIdToAdd: [t.id])
                dismiss()
            } catch { addError = true }
        }
    }
}

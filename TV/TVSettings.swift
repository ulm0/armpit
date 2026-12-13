import SwiftUI

// Settings: accent, streaming quality, playback toggles, server info, stats, about, sign out —
// the iPhone's Settings sections that make sense on a shared TV.

struct SettingsView: View {
    var onSignOut: () -> Void
    @State private var prefs = TVPrefs.shared
    @State private var player = TVPlayer.shared

    // the stored (sanitized) record — activeClient can be hydrated after this view builds,
    // so read the defaults record directly instead of trusting the global
    private var server: Server? { prefs.server ?? activeClient?.server }

    @FocusState private var icloudFocus: Bool
    @FocusState private var sectionsFocus: Bool
    // argument-domain hook ("-uiTestServerEdit 1"): auto-push the edit form for tooling screenshots
    @State private var autoEdit = uiTestFlag("uiTestServerEdit")
    @State private var confirmSignOut = false
    @State private var showEq = false
    /// phone ACCENTS names, in Tok.accents order (VoiceOver names the swatch, not "button")
    private let accentNames = ["Orange", "Blue", "Green", "Red", "Amber", "Purple", "Magenta", "Cyan"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TVTitle("System", "settings").padding(.bottom, 14)
                header("Appearance")
                HStack(spacing: 12) {
                    themeChip("system", String(localized: "AUTO"), prefs.systemDark ? Tok.Dark.screenBg : Tok.Light.screenBg)
                    themeChip("light", String(localized: "LIGHT"), Tok.Light.screenBg)
                    themeChip("dark", String(localized: "DARK"), Tok.Dark.screenBg)
                }
                .padding(.vertical, 14)

                header("Accent").padding(.top, 18)
                HStack(spacing: 20) {
                    ForEach(Array(TV_ACCENTS.enumerated()), id: \.element) { i, hex in
                        let on = prefs.accentHex == hex
                        Button { prefs.accentHex = hex } label: {
                            RoundedRectangle(cornerRadius: 3).fill(Color(hex: hex))
                                .frame(width: 68, height: 68)
                                .overlay { if on { Icon(name: "check", size: 26, color: Color(hex: inkOn(hex))) } }
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? TE.ink : TE.hair, lineWidth: on ? 2 : 1))
                        }
                        .buttonStyle(SwatchStyle())
                        .accessibilityLabel(Text(LocalizedStringKey(accentNames[safe: i] ?? hex)))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 14)

                header("Streaming quality").padding(.top, 18)
                VStack(alignment: .leading, spacing: 12) {
                    subLabel("Format")
                    HStack(spacing: 12) {
                        TEChip("original", on: prefs.streamFmt == "raw") { prefs.streamFmt = "raw" }
                        TEChip(verbatim: "mp3", on: prefs.streamFmt == "mp3") { prefs.streamFmt = "mp3" }
                    }
                    subLabel("Bitrate").padding(.top, 8)
                    HStack(spacing: 12) {
                        ForEach([128, 192, 256, 320], id: \.self) { r in
                            TEChip(verbatim: "\(r)k", on: prefs.streamFmt == "mp3" && prefs.streamRate == r) { prefs.streamRate = r }
                                .disabled(prefs.streamFmt != "mp3")
                                .opacity(prefs.streamFmt == "mp3" ? 1 : 0.4)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 4).fill(TE.panel))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(TE.hair, lineWidth: 1))

                toggleRow(String(localized: "scrobble to server"), sub: String(localized: "send what you play to your server's stats"), on: prefs.scrobble) {
                    prefs.scrobble.toggle()
                }
                toggleRow("AutoPlay", sub: String(localized: "keep playing similar"), on: player.autoplay) {
                    player.autoplay.toggle()
                }
                // phone Settings "equalizer" row: opens the same EQ sheet as the player
                Button { showEq = true } label: {
                    HStack {
                        Text("equalizer").font(.system(size: 28)).foregroundStyle(TE.ink)
                        Spacer(minLength: 0)
                        Text(verbatim: player.eqEnabled ? player.eqPreset : String(localized: "off"))
                            .font(tvMono(22)).foregroundStyle(player.eqEnabled ? TE.accentText : TE.muted)
                        Text(verbatim: "›").font(tvMono(26)).foregroundStyle(TE.muted)
                    }
                    .padding(.horizontal, 24).padding(.vertical, 14)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))

                // the phone's Browse sections panel (songs syncs to the phone; the rest gate TV views)
                header("Browse sections").padding(.top, 18)
                toggleRow(String(localized: "songs"), on: prefs.secSongs) { prefs.secSongs.toggle() }
                    .focused($sectionsFocus)
                toggleRow(String(localized: "genres"), on: prefs.secGenres) { prefs.secGenres.toggle() }
                toggleRow(String(localized: "radio"), on: prefs.secRadio) { prefs.secRadio.toggle() }
                toggleRow(String(localized: "podcasts"), on: prefs.secPodcasts) { prefs.secPodcasts.toggle() }
                toggleRow(String(localized: "smart playlists"), on: prefs.secSmart) { prefs.secSmart.toggle() }

                header("Now playing").padding(.top, 18)
                toggleRow(String(localized: "favorite button"), sub: String(localized: "the star + 5-dot rating on the player"), on: prefs.showRatings) {
                    prefs.showRatings.toggle()
                }

                header("iCloud").padding(.top, 18)
                toggleRow(String(localized: "sync settings"),
                          sub: TVCloudSync.available ? String(localized: "theme · sections · playback · searches")
                                                     : String(localized: "iCloud unavailable — sign in to iCloud in Settings"),
                          on: prefs.icloudSync) {
                    if prefs.icloudSync { prefs.icloudSync = false } else { TVCloudSync.enable() }
                }
                .focused($icloudFocus)
                Text("On enable, settings already in iCloud are restored automatically; otherwise this device's settings are uploaded.")
                    .font(tvMono(22))
                    .foregroundStyle(TE.muted)
                    .padding(.horizontal, 24)

                header("Server").padding(.top, 18)
                NavigationLink { TVServerEdit() } label: {
                    HStack(spacing: 24) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: server?.name ?? "—")
                                .font(.system(size: 28))
                                .foregroundStyle(TE.ink).lineLimit(1)
                            Text(verbatim: (server?.url ?? "") + " · " + (server?.username ?? ""))
                                .font(.custom("JetBrainsMono-Regular", size: 22))
                                .foregroundStyle(TE.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text("edit")
                            .font(.custom("JetBrainsMono-Regular", size: 22))
                            .textCase(.uppercase)
                            .foregroundStyle(TE.accentText)
                        Text(verbatim: "›").font(tvMono(28)).foregroundStyle(TE.muted).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 24).padding(.vertical, 18)
                }
                .buttonStyle(TEButtonStyle(scale: 1.01))

                NavigationLink { TVServerSwitch() } label: {
                    HStack {
                        Text("switch server")
                            .font(.system(size: 28))
                            .foregroundStyle(TE.ink)
                        Spacer(minLength: 0)
                        Text("from your iPhone's server list")
                            .font(tvMono(22))
                            .foregroundStyle(TE.muted)
                        Text(verbatim: "›").font(tvMono(28)).foregroundStyle(TE.muted).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 24)
                    .frame(height: 64)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))

                NavigationLink { TVStatsView() } label: {
                    HStack {
                        Text("listening stats")
                            .font(.system(size: 28))
                            .foregroundStyle(TE.ink)
                        Spacer(minLength: 0)
                        Text(verbatim: "›").font(tvMono(28)).foregroundStyle(TE.muted).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 24)
                    .frame(height: 64)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))

                // about — flat info row, no action
                HStack {
                    Text("About")
                        .font(.custom("JetBrainsMono-Regular", size: 22))
                        .foregroundStyle(TE.ink)
                    Spacer(minLength: 0)
                    Text(verbatim: "Armpit \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"))")
                        .font(.custom("JetBrainsMono-Regular", size: 22))
                        .foregroundStyle(TE.muted)
                }
                .padding(.horizontal, 24)
                .frame(height: 64)
                .background(RoundedRectangle(cornerRadius: 4).fill(TE.panel))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(TE.hair, lineWidth: 1))

                // confirmed: a stray click while focus-scrolling would otherwise wipe the keychain
                // creds, and recovery means retyping everything on the grid keyboard
                Button { confirmSignOut = true } label: {
                    HStack {
                        Text("sign out")
                            .font(.custom("JetBrainsMono-Regular", size: 22))
                            .foregroundStyle(TE.danger)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 24)
                    .frame(height: 64)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .teScreen()
        .alert("Sign out?", isPresented: $confirmSignOut) {
            Button("Sign out", role: .destructive) {
                TVPlayer.shared.stop()
                TVCreds.wipe()
                onSignOut()
            }
            Button("Cancel", role: .cancel) {}
        }
        .navigationDestination(isPresented: $autoEdit) { TVServerEdit() }
        .fullScreenCover(isPresented: $showEq) { TVEqSheet().presentationBackground(.clear) }
        // argument-domain override ("-scrollTo icloud|sections") so tooling can screenshot a
        // section (focus move, not scrollTo — the tvOS viewport follows focus)
        .onAppear {
            let target = UserDefaults.standard.string(forKey: "scrollTo")
            guard target == "icloud" || target == "sections" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                if target == "icloud" { icloudFocus = true } else { sectionsFocus = true }
            }
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View { tvSection(title) }

    private func subLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(tvMono(22))
            .textCase(.uppercase)
            .foregroundStyle(TE.muted)
    }

    /// iPhone-style theme segment: swatch dot + mono uppercase label, accent fill when selected
    private func themeChip(_ id: String, _ label: String, _ swatch: String) -> some View {
        let on = prefs.theme == id
        return Button { prefs.theme = id } label: {
            HStack(spacing: 12) {
                Circle().fill(Color(hex: swatch)).frame(width: 18, height: 18)
                    .overlay(Circle().stroke(TE.swatchEdge, lineWidth: 1.5))
                Text(verbatim: label)
                    .font(tvMono(22))
                    .textCase(.uppercase)
                    .foregroundStyle(on ? TE.onAccent : TE.muted)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(RoundedRectangle(cornerRadius: 4).fill(on ? TE.accent : .clear))
        }
        .buttonStyle(TEButtonStyle(scale: 1.02))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// flat TE toggle row: title (+ optional sub), square marker + ON/OFF (same look as Now Playing's extras)
    private func toggleRow(_ title: String, sub: String = "", on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title)
                        .font(.system(size: 28))
                        .foregroundStyle(TE.ink)
                    if !sub.isEmpty {
                        Text(verbatim: sub)
                            .font(tvMono(22))
                            .foregroundStyle(TE.muted)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    Rectangle().fill(on ? TE.accent : TE.hair).frame(width: 10, height: 10)
                    Text(verbatim: on ? "ON" : "OFF")
                        .font(.custom("JetBrainsMono-Regular", size: 22))
                        .foregroundStyle(on ? TE.accentText : TE.muted)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .buttonStyle(TEButtonStyle(scale: 1.02))
    }
}

// Switch between the servers configured on the iPhone (CloudKit private DB carries the full
// list, E2E-encrypted). Select = ping-validate → TVCreds.store → done; playback stops first
// (queue and track ids belong to the old server).

struct TVServerSwitch: View {
    @Environment(\.dismiss) private var dismiss
    @State private var list: [Server]?
    @State private var busy: String?
    @State private var error = ""
    @State private var pending: Server? // switch that would stop playback — awaiting confirm

    // match by url+username, NOT id: the TV's stored record uses local ids ("tv" / bare url)
    // while the phone's list carries the phone's id scheme
    private var current: Server? { TVPrefs.shared.server }
    private func isCurrent(_ srv: Server) -> Bool { srv.url == current?.url && srv.username == current?.username }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TVTitle("Server", "switch").padding(.bottom, 14)
                if let list {
                    if list.isEmpty {
                        Text("No servers in iCloud — add them on your iPhone.")
                            .font(.custom("JetBrainsMono-Regular", size: 22)).foregroundStyle(TE.muted)
                    }
                    ForEach(list, id: \.id) { srv in
                        let active = isCurrent(srv)
                        Button { pick(srv) } label: {
                            HStack(spacing: 24) {
                                Rectangle().fill(active ? TE.accent : TE.hair).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(verbatim: srv.name).font(.system(size: 28)).foregroundStyle(TE.ink).lineLimit(1)
                                    Text(verbatim: srv.url + " · " + srv.username)
                                        .font(.custom("JetBrainsMono-Regular", size: 22)).foregroundStyle(TE.muted).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if busy == srv.id { ProgressView() }
                            }
                            .padding(.horizontal, 24).padding(.vertical, 18)
                        }
                        .buttonStyle(TEButtonStyle(scale: 1.01))
                        .disabled(busy != nil)
                    }
                    if !error.isEmpty {
                        Text(verbatim: error).font(.custom("JetBrainsMono-Regular", size: 22)).foregroundStyle(TE.danger)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
                }
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .teScreen()
        .task {
            list = await CloudServer.fetchAll()
        }
        // switching stops playback and drops the queue (its ids belong to the old server): confirm
        // like sign-out when something is playing
        .alert("Switch server?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Switch") { if let p = pending { pending = nil; doPick(p) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Playback stops and the queue is cleared.")
        }
    }

    private func pick(_ srv: Server) {
        guard !isCurrent(srv) else { dismiss(); return }
        let p = TVPlayer.shared
        if p.current != nil || p.radioTitle != nil { pending = srv } else { doPick(srv) }
    }

    private func doPick(_ srv: Server) {
        busy = srv.id; error = ""
        // trust candidate AND current hosts — a stream in flight must not lose its cert exception
        Net.updateTrust(servers: [srv] + (current.map { [TVCreds.migrated($0)] } ?? [])) // each by its own flag
        Net.resetPins(srv)
        Task {
            do {
                try await SubsonicClient(srv).ping()
                TVPlayer.shared.stop() // the queue's track ids belong to the old server
                TVCreds.store(srv)
                await CloudServer.push(srv, password: nil) // other devices follow
                dismiss()
            } catch {
                TVCreds.hydrate() // restore the old server's client + trust
                self.error = error.localizedDescription
            }
            busy = nil
        }
    }
}

/// accent swatch focus: ink ring + scale (an accent ring would vanish on the accent square,
/// a white ring on the light background)
private struct SwatchStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Focusable(configuration: configuration) }
    private struct Focusable: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.ink.opacity(focused ? 0.9 : 0), lineWidth: 3))
                .scaleEffect(focused ? 1.12 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.spring(duration: 0.2, bounce: 0), value: focused)
        }
    }
}

// Listening stats: top albums/artists by server play counts (getAlbumList2 "frequent"),
// TE accent bar rows — port of the iOS Stats screen look.

struct TVStatsView: View {
    private struct Row: Identifiable { let id: String; let title: String; let sub: String; let plays: Int; let coverArt: String? }
    @State private var albums: [Row]?
    @State private var artists: [Row] = []
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let albums {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        TVTitle("Listening", "stats").padding(.bottom, 10)
                        if albums.isEmpty { // fresh server: no play counts at all, not two empty sections
                            Text("no play data yet")
                                .font(.custom("JetBrainsMono-Regular", size: 22))
                                .foregroundStyle(TE.muted)
                        } else {
                            Text("\(albums.reduce(0) { $0 + $1.plays }) plays across your most-played albums")
                                .font(.custom("JetBrainsMono-Regular", size: 22))
                                .foregroundStyle(TE.muted)
                                .padding(.bottom, 12)
                            header("Top artists")
                            rows(Array(artists.prefix(10)))
                            header("Top albums").padding(.top, 24)
                            rows(Array(albums.prefix(25)), isAlbums: true)
                        }
                    }
                    .padding(.horizontal, 64).padding(.vertical, 40)
                    .frame(maxWidth: 1100, alignment: .leading)
                }
                .scrollClipDisabled()
            } else if failed {
                TVLoadFailed { failed = false; attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .teScreen()
        .task(id: attempt) {
            do {
                let dtos = try await getClient().getAlbumList2("frequent", size: 50)
                let al = dtos.compactMap { a -> Row? in
                    guard let p = a.playCount, p > 0 else { return nil }
                    return Row(id: a.id, title: a.name, sub: a.artist ?? "", plays: p, coverArt: a.coverArt)
                }
                // artist totals aggregated from their frequent albums (no artist play counts in the API)
                var byArtist: [String: (plays: Int, cover: String?)] = [:]
                for a in al where !a.sub.isEmpty {
                    byArtist[a.sub, default: (0, a.coverArt)].plays += a.plays
                }
                artists = byArtist.map { Row(id: $0.key, title: $0.key, sub: "", plays: $0.value.plays, coverArt: $0.value.cover) }
                    .sorted { $0.plays > $1.plays }
                albums = al
            } catch { failed = true }
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View { tvSection(title).padding(.bottom, 8) }

    // rank + art + title + flat accent bar scaled to the leader — reads like a chart without one
    @ViewBuilder private func rows(_ items: [Row], isAlbums: Bool = false) -> some View {
        let maxPlays = items.first?.plays ?? 1
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, r in
                Group {
                    // album rows carry a real id → open them; artist rows are keyed by name, so they
                    // stay a no-op button (focusability is what makes tvOS scroll the list)
                    if isAlbums {
                        NavigationLink { TrackList(source: .album(r.id), title: r.title) } label: { rowLabel(i, r, maxPlays) }
                    } else {
                        Button {} label: { rowLabel(i, r, maxPlays) }
                    }
                }
                .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
            }
        }
    }

    private func rowLabel(_ i: Int, _ r: Row, _ maxPlays: Int) -> some View {
        HStack(spacing: 24) {
            Text(String(format: "%02d", i + 1))
                .font(.custom("JetBrainsMono-Regular", size: 22)).foregroundStyle(TE.muted)
            TVArt(coverArt: r.coverArt, px: 200)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.hair, lineWidth: 1))
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(verbatim: r.title)
                        .font(.system(size: 28))
                        .foregroundStyle(TE.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(r.plays) plays")
                        .font(.custom("JetBrainsMono-Regular", size: 22))
                        .foregroundStyle(TE.accentText)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(TE.hair)
                        Rectangle().fill(TE.accent)
                            .frame(width: g.size.width * CGFloat(r.plays) / CGFloat(max(1, maxPlays)))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }
}

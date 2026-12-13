import SwiftUI

// Port of src/screens/Settings.tsx

private let RATES: [(String, String)] = [("nolimit", "no limit"), ("32", "32k"), ("64", "64k"), ("96", "96k"), ("128", "128k"), ("192", "192k"), ("256", "256k"), ("320", "320k")]
private let FORMATS: [(StreamFmt, String)] = [(.original, "original"), (.mp3, "mp3"), (.server, "server picks")] // the server's transcode rules decide

struct SettingsView: View {
    @State private var confirmingCloudDelete = false
    private var m: AppModel { AppModel.shared }
    @State private var shares: [DataStore.UShare] = []
    @State private var sharesUnsupported = false
    @State private var activity: [DataStore.UActivity] = []
    @State private var panelsLoaded = false      // "No shares." / "Nobody listening" must not assert facts we don't have
    @State private var panelsError = false
    @State private var confirmRemove: String? // share id armed by the first "remove" tap
    @State private var armServer: String?     // switching drops the queue: armed by the first tap while playing
    @State private var armReset = false        // "use this device's settings" overwrites iCloud for every device

    private let ctxs: [(WritableKeyPath<StreamProfiles, StreamCtx>, String)] = [(\.wifi, "wifi"), (\.cellular, "cellular"), (\.downloads, "downloads")]
    private let toggles: [(WritableKeyPath<Toggles, Bool>, String, String)] = [
        (\.scrobble, "scrobble to server", "send what you play to your server's stats"),
        (\.offline, "offline mode", "only show downloaded"),
        // persisted + iCloud-synced since forever with no way to see or change it
        (\.gapless, "gapless playback", "preload the next track · no gap"),
        (\.replaygain, "replaygain", "even out volume between songs")]
    private let sections: [(WritableKeyPath<Sections, Bool>, LibTab?, String)] = [
        (\.songs, .songs, "songs"), (\.genres, .genres, "genres"), (\.radio, .radio, "radio"), (\.podcasts, .podcasts, "podcasts"), (\.smart, nil, "smart playlists")]

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            mono("System", 10, tracking: 3).foregroundStyle(th.accentText)
            displayText("settings").foregroundStyle(th.T.ink).padding(.bottom, 18)

            label("Appearance", th)
            HStack(spacing: 6) {
                themeSeg("system", "AUTO", nil, th)
                themeSeg("light", "LIGHT", Tok.Light.screenBg, th)
                themeSeg("dark", "DARK", Tok.Dark.screenBg, th)
            }.padding(.bottom, 24)

            label("Accent", th)
            // flexible slots, fixed circles: 8 × (36 + fixed spacing) overflowed a 402pt screen,
            // and the over-wide content inflated the whole tab shell (wide tab bar/mini player)
            HStack(spacing: 0) {
                ForEach(ACCENTS) { a in
                    let on = m.accentColor == a.hex
                    Button { m.setAccent(a.hex) } label: {
                        Circle().fill(a.color).frame(width: 36, height: 36).overlay(Circle().stroke(on ? th.T.ink : .clear, lineWidth: 2)).overlay { if on { Icon(name: "check", size: 16, color: Color(hex: inkOn(a.hex))) } }
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(maxWidth: .infinity)
                    .accessibilityLabel(Text(LocalizedStringKey(a.name))).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(.bottom, 24)

            label("App icon", th)
            panel(th) {
                toggleRow(th, "sync icon with theme", "home-screen icon follows accent + light/dark", on: m.iconSync) { m.setIconSync(!m.iconSync) }
            }.padding(.bottom, 24)

            label("iCloud", th)
            panel(th) {
                toggleRow(th, "sync settings", "settings · servers · playlists", on: m.icloud.on) { ICloud.toggle() }
                if m.icloud.on {
                    Divider().overlay(th.T.hair)
                    HStack(spacing: 12) {
                        Circle().fill(m.icloud.syncing ? th.accent : th.T.muted).frame(width: 8, height: 8).accessibilityHidden(true) // the text beside it carries the state
                        VStack(alignment: .leading, spacing: 2) {
                            // .last stores English ("just now"/"never") — it rides the iCloud record, so it localizes HERE
                            Text(m.icloud.syncing ? String(localized: "Syncing…") : String(localized: "Last synced · \(NSLocalizedString(m.icloud.last, comment: ""))")).dataFont(14).foregroundStyle(th.T.ink)
                            mono(m.icloud.restored ? "restored from icloud" : String(localized: "this device → icloud"), 9.5, tracking: 0.5).foregroundStyle(th.T.muted)
                        }
                        Spacer()
                        Button { ICloud.syncNow() } label: { mono(m.icloud.syncing ? "…" : "sync now", 10, tracking: 1).foregroundStyle(th.accentText).padding(.horizontal, 14).frame(height: 32).background(RoundedRectangle(cornerRadius: 3).fill(th.T.screenBg)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.hair, lineWidth: 1)).frame(minHeight: 44).contentShape(Rectangle()).padding(.vertical, -6) }.buttonStyle(.plain)
                    }.padding(14)
                    Divider().overlay(th.T.hair)
                    row(th) {
                        if armReset { armReset = false; ICloud.resetToLocal() }
                        else { armReset = true; Task { try? await Task.sleep(for: .seconds(4)); armReset = false } }
                    } content: {
                        rowText(armReset ? String(localized: "tap again to replace") : String(localized: "use this device's settings"),
                                armReset ? String(localized: "every device gets this one's settings") : String(localized: "replace iCloud with \(deviceShort)"), th)
                        Icon(name: "cloud", size: 18, color: th.accentText)
                    }
                }
                Divider().overlay(th.T.hair)
                // irreversible for EVERY device on the account — a single stray tap used to do it
                row(th) {
                    if confirmingCloudDelete { ICloud.deleteCloud(); confirmingCloudDelete = false }
                    else {
                        confirmingCloudDelete = true
                        // disarm on a timer: otherwise a stray tap leaves the row primed and the NEXT
                        // tap, minutes later, wipes the cloud store for every device
                        Task { try? await Task.sleep(for: .seconds(4)); confirmingCloudDelete = false }
                    }
                } content: {
                    rowText(confirmingCloudDelete ? String(localized: "tap again to delete") : String(localized: "delete iCloud data"),
                            confirmingCloudDelete ? String(localized: "this can't be undone") : String(localized: "remove synced settings from iCloud"),
                            th, danger: true)
                }
            }.padding(.bottom, 8)
            mono(String(localized: "On enable, settings already in iCloud are restored automatically; otherwise this device's settings are uploaded."), 9.5, tracking: 0, upper: false).foregroundStyle(th.T.muted).lineSpacing(2).padding(.bottom, 24)

            label("Servers", th)
            panel(th) {
                ForEach(m.servers, id: \.id) { sv in
                    let active = sv.id == m.server?.id
                    let mirrors = (sv.urls?.count ?? 1)
                    HStack(spacing: 12) {
                        // tap = make it the active server; the dot marks the current one
                        // switching stops playback and drops the queue: while something plays, two taps
                        Button {
                            if active { return }
                            if !m.started || armServer == sv.id { armServer = nil; m.switchServer(sv.id) }
                            else { armServer = sv.id; Task { try? await Task.sleep(for: .seconds(4)); if armServer == sv.id { armServer = nil } } }
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(active ? th.accent : th.T.hair).frame(width: 9, height: 9) // active = selected: the accent
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(sv.name).dataFont(15).foregroundStyle(th.T.ink)
                                    if armServer == sv.id { mono("tap again to switch · stops playback", 10, tracking: 0, upper: false).foregroundStyle(th.accentText) }
                                    else { mono(sv.url + (mirrors > 1 ? " · +\(mirrors - 1)" : ""), 10, tracking: 0, upper: false, verbatim: true).foregroundStyle(th.T.muted) }
                                }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : []) // the dot alone was color-only
                        Button { m.openEditServer(sv.id) } label: { mono("edit", 9, tracking: 1).foregroundStyle(active ? th.accentText : th.T.muted).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).padding(.vertical, -8) }.buttonStyle(.plain)
                            .accessibilityLabel(Text(String(localized: "Edit \(sv.name)")))
                    }.padding(.vertical, 13).padding(.horizontal, 14)
                    Divider().overlay(th.T.hair)
                }
                Button { m.openAddServer() } label: { mono("+ Add server", 11, tracking: 1).foregroundStyle(th.accentText).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13).padding(.horizontal, 14) }.buttonStyle(.plain)
                if m.isAdmin { // startScan is adminOnly; a mid-scan server is why the library looks stale
                    Divider().overlay(th.T.hair)
                    row(th) { m.rescanLibrary() } content: {
                        rowText(String(localized: "rescan library"),
                                m.scanning ? String(localized: "scanning… \(m.scanCount) items") : String(localized: "pick up newly added music"), th)
                        Icon(name: "cloud", size: 18, color: m.scanning ? th.accentText : th.T.muted)
                    }
                }
            }.padding(.bottom, 24)

            label("Streaming quality", th)
            // a Mac has no cellular radio: that profile could never apply
            ForEach(Array((isMacIdiom ? ctxs.filter { $0.1 != "cellular" } : ctxs).enumerated()), id: \.offset) { _, c in streamCard(c.0, c.1, th) }

            panel(th) {
                ForEach(Array(toggles.enumerated()), id: \.offset) { i, t in
                    toggleRow(th, t.1, t.2, on: m.toggles[keyPath: t.0]) { m.flipToggle(t.0) }
                    if i < toggles.count - 1 { Divider().overlay(th.T.hair) }
                }
            }.padding(.top, 12).padding(.bottom, 24)

            label("Browse sections", th)
            // Navidrome answers every podcast endpoint 501 — the Library tab hides that segment, so
            // a toggle for it here would be a switch for nothing
            let secs = m.podcastsUnsupported ? sections.filter { $0.1 != .podcasts } : sections
            panel(th) {
                ForEach(Array(secs.enumerated()), id: \.offset) { i, sec in
                    toggleRow(th, sec.2, nil, on: m.sections[keyPath: sec.0]) { toggleSection(sec.0, sec.1) }
                    if i < secs.count - 1 { Divider().overlay(th.T.hair) }
                }
            }.padding(.bottom, 24)

            label("Now playing", th)
            panel(th) {
                toggleRow(th, "favorite button", "the star + 5-dot rating on the player", on: m.showRatings) { m.setShowRatings(!m.showRatings) }
            }.padding(.bottom, 24)

            label("Library", th)
            Button { m.goDownloads() } label: {
                HStack(spacing: 12) { Text("downloads").dataFont(15).foregroundStyle(th.T.ink); Spacer(); mono(dlSummary, 10, tracking: 0, upper: false).foregroundStyle(th.T.muted); Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true) }
                    .padding(.vertical, 15).padding(.horizontal, 14).background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
            }.buttonStyle(.plain).padding(.bottom, 10)
            Button { m.showEq = true } label: {
                HStack(spacing: 12) { Text("equalizer").dataFont(15).foregroundStyle(th.T.ink); Spacer(); mono(m.eqEnabled ? m.eqPreset : "off", 10, tracking: 0, upper: false).foregroundStyle(m.eqEnabled ? th.accentText : th.T.muted); Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true) }
                    .padding(.vertical, 15).padding(.horizontal, 14).background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
            }.buttonStyle(.plain).padding(.bottom, 10)
            Button { m.toggleArtWarm() } label: {
                HStack(spacing: 12) { Text("download all artwork").dataFont(15).foregroundStyle(th.T.ink); Spacer(); mono(artSummary, 10, tracking: 0, upper: false).foregroundStyle(m.artWarm != nil ? th.accentText : th.T.muted) }
                    .padding(.vertical, 15).padding(.horizontal, 14).background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
            }.buttonStyle(.plain).padding(.bottom, 10)
            Button { m.goStats() } label: {
                HStack(spacing: 12) { Text("listening stats").dataFont(15).foregroundStyle(th.T.ink); Spacer(); mono("top artists · albums", 10, tracking: 0, upper: false).foregroundStyle(th.T.muted); Text("›").foregroundStyle(th.T.muted).accessibilityHidden(true) }
                    .padding(.vertical, 15).padding(.horizontal, 14).background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
            }.buttonStyle(.plain).padding(.bottom, 24)

            if !sharesUnsupported, m.canShare { // server support AND the account's shareRole
                label("Shares", th)
                panel(th) {
                    ForEach(Array(shares.enumerated()), id: \.offset) { i, sh in
                        HStack {
                            // tap = copy the public link
                            Button {
                                if let u = sh.url { UIPasteboard.general.string = u; m.showToast("Share link copied") }
                            } label: {
                                HStack { VStack(alignment: .leading, spacing: 2) { Text(sh.what).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1); mono(sh.meta, 9, tracking: 0.5).foregroundStyle(th.T.muted) }; Spacer(); Icon(name: "linkSmall", size: 15, color: th.accentText) }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { m.openShareEdit(id: sh.id, desc: sh.desc) } label: { mono("edit", 9, tracking: 1).foregroundStyle(th.accentText).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).padding(.vertical, -8) }.buttonStyle(.plain)
                                .accessibilityLabel(Text(String(localized: "Edit \(sh.what)")))
                            // two taps: a public link can't be restored once removed
                            Button { if confirmRemove == sh.id { confirmRemove = nil; deleteShare(sh.id) } else { confirmRemove = sh.id } } label: {
                                mono(confirmRemove == sh.id ? "confirm" : "remove", 9, tracking: 1).foregroundStyle(th.danger).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).padding(.vertical, -8)
                            }.buttonStyle(.plain)
                            .accessibilityLabel(confirmRemove == sh.id ? Text("tap again to delete") : Text(String(localized: "Remove \(sh.what)")))
                        }.padding(.vertical, 13).padding(.horizontal, 14)
                        if i < shares.count - 1 { Divider().overlay(th.T.hair) }
                    }
                    if shares.isEmpty { mono(panelsLoaded ? (panelsError ? "couldn't load — check connection" : "No shares.") : "loading…", 9.5, tracking: 0.5, upper: false).foregroundStyle(th.T.muted).padding(14).retryOnTap(panelsLoaded && panelsError) }
                }.padding(.bottom, 24)
            }

            label("Listening now", th)
            panel(th) {
                ForEach(Array(activity.enumerated()), id: \.offset) { i, a in
                    HStack(spacing: 12) {
                        Art(color: a.color, coverArt: a.coverArt, size: 38, radius: 3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.track).dataFont(14).foregroundStyle(th.T.ink).lineLimit(1)
                            HStack(spacing: 0) {
                                // getAvatar: a Gravatar redirect or the server's placeholder. A 404/error
                                // draws nothing at all — no broken-image box, the line just sits flush
                                AsyncImage(url: avatarURL(a.user)) { ph in
                                    if let img = ph.image { img.resizable().scaledToFill().frame(width: 22, height: 22).clipShape(Circle()).padding(.trailing, 7) }
                                }
                                mono("\(a.user) · \(a.artist)", 9, tracking: 0.5).foregroundStyle(th.T.muted)
                            }
                        }
                        Spacer(); mono(a.whenLabel, 9, tracking: 0).foregroundStyle(th.accentText)
                    }.padding(.vertical, 11).padding(.horizontal, 14)
                    if i < activity.count - 1 { Divider().overlay(th.T.hair) }
                }
                if activity.isEmpty { mono(panelsLoaded ? (panelsError ? "couldn't load — check connection" : "Nobody listening right now.") : "loading…", 9.5, tracking: 0.5, upper: false).foregroundStyle(th.T.muted).padding(14).retryOnTap(panelsLoaded && panelsError) }
            }

            // same string as the TV About row; Bundle values are the project.yml MARKETING_VERSION / build
            mono(appVersionLabel, 9, tracking: 1, upper: false).foregroundStyle(th.T.muted)
                .frame(maxWidth: .infinity).padding(.top, 28).padding(.bottom, 8)
                .accessibilityLabel(Text(verbatim: appVersionLabel))
        }
        .padding(.horizontal, 22).padding(.top, 4)
        // keyed on dataStamp: editing a share from its sheet bumps it, and the row's meta must
        // reflect the new expiry without a tab round-trip
        .task(id: m.dataStamp) {
            panelsError = false // a later successful load must clear an old failure
            let s = await DataStore.shares(); shares = s.items; sharesUnsupported = s.unsupported
            do { activity = try await DataStore.listeningNow() } catch { panelsError = true }
            panelsLoaded = true
            if m.isAdmin { m.refreshScanStatus() } // "why is my library stale" — the server is mid-scan
        }
        .onDisappear { m.stopScanPoll() }
    }

    private func deleteShare(_ id: String) {
        Task {
            do { try await getClient().deleteShare(id); shares.removeAll { $0.id == id }; m.showToast("Share removed") }
            catch { m.showToast("Delete failed") }
        }
    }
    private var appVersionLabel: String {
        let info = Bundle.main.infoDictionary
        return "Armpit \(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }
    private var artSummary: String {
        guard let w = m.artWarm else { return String(localized: "covers · for offline") }
        return w.total == 0 ? String(localized: "scanning…") : "\(w.done)/\(w.total) · " + String(localized: "tap to cancel")
    }
    private var dlSummary: String {
        let items = Array(m.offlineForServer.values) // matches the screen's default "this server" scope
        return items.isEmpty ? "none" : "\(items.count) · \(Downloads.bytesLabel(items.reduce(0) { $0 + $1.size }))"
    }

    private func toggleSection(_ kp: WritableKeyPath<Sections, Bool>, _ lib: LibTab?) {
        if let lib { m.toggleSection(kp, lib) } else { m.sections[keyPath: kp].toggle(); m.touch() }
    }

    private func label(_ s: String, _ th: Theme) -> some View { mono(s, 9, tracking: 2).foregroundStyle(th.T.muted).padding(.bottom, 9) }
    @ViewBuilder private func panel(_ th: Theme, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) { content() }.background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1)).clipShape(RoundedRectangle(cornerRadius: 4))
    }
    @ViewBuilder private func row(_ th: Theme, action: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        Button(action: action) { HStack(spacing: 12) { content() }.padding(14).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
    /// A toggle row is ONE switch to VoiceOver: label = title, value = On/Off. It nested the row
    /// button and the switch's own button, so the switch read twice (once as unlabeled shapes).
    @ViewBuilder private func toggleRow(_ th: Theme, _ title: String, _ sub: String?, on: Bool, action: @escaping () -> Void) -> some View {
        row(th, action: action) {
            if let sub { rowText(title, sub, th) }
            else { Text(NSLocalizedString(title, comment: "")).dataFont(15).foregroundStyle(th.T.ink).frame(maxWidth: .infinity, alignment: .leading) }
            TEToggle(value: on, trackOff: th.trackOff, accent: th.accent, action: action).accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NSLocalizedString(title, comment: "")))
        .accessibilityValue(on ? Text("On") : Text("Off"))
        .accessibilityHint(sub.map { Text(NSLocalizedString($0, comment: "")) } ?? Text(""))
        .accessibilityAddTraits(.isToggle)
    }
    @ViewBuilder private func rowText(_ title: String, _ sub: String, _ th: Theme, danger: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(NSLocalizedString(title, comment: "")).dataFont(15).foregroundStyle(danger ? th.danger : th.T.ink); mono(sub, 9.5, tracking: 0.5).foregroundStyle(th.T.muted) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    /// sw nil = follows the system: a half-light / half-dark swatch
    private func themeSeg(_ id: String, _ lbl: String, _ sw: String?, _ th: Theme) -> some View {
        let on = m.theme == id
        let fill = sw.map { AnyShapeStyle(Color(hex: $0)) } ?? AnyShapeStyle(LinearGradient(
            stops: [.init(color: Color(hex: Tok.Light.screenBg), location: 0.5), .init(color: Color(hex: Tok.Dark.screenBg), location: 0.5)],
            startPoint: .leading, endPoint: .trailing))
        return Button { m.setTheme(id) } label: {
            HStack(spacing: 9) { Circle().fill(fill).frame(width: 14, height: 14).overlay(Circle().stroke(.black.opacity(0.12), lineWidth: 1.5)); mono(lbl, 11, tracking: 2).foregroundStyle(on ? th.onAccent : th.T.muted) }
                .frame(maxWidth: .infinity).frame(height: 48).background(RoundedRectangle(cornerRadius: 4).fill(on ? th.accent : th.T.panel)).overlay(on ? nil : RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func streamCard(_ kp: WritableKeyPath<StreamProfiles, StreamCtx>, _ label: String, _ th: Theme) -> some View {
        let cfg = m.stream[keyPath: kp]
        let orig = cfg.fmt == .original
        let summary = orig ? "original · no limit" : "\(cfg.fmt.rawValue) · \(cfg.rate == "nolimit" ? "no limit" : cfg.rate + "k")"
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(NSLocalizedString(label, comment: "")).dataFont(15).foregroundStyle(th.T.ink); Spacer(); mono(summary, 9, tracking: 0.5).foregroundStyle(th.accentText) }.padding(.bottom, 12)
            mono("Format", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.bottom, 6)
            HStack(spacing: 6) {
                ForEach(FORMATS, id: \.1) { f in
                    let on = cfg.fmt == f.0
                    Button { m.setStreamFmt(kp, f.0) } label: { mono(f.1, 10, tracking: 0.5).foregroundStyle(on ? th.onAccent : th.T.ink).frame(maxWidth: .infinity).frame(height: 38).background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.chipBg)) }.buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(.bottom, 13)
            mono("Bitrate limit", 9, tracking: 1.5).foregroundStyle(th.T.muted).padding(.bottom, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(RATES, id: \.0) { rt in
                    let on = cfg.rate == rt.0; let dis = orig && rt.0 != "nolimit"
                    Button { m.setStreamRate(kp, rt.0) } label: { mono(rt.1, 9, tracking: 0.5).foregroundStyle(on ? th.onAccent : th.T.ink).frame(maxWidth: .infinity).frame(height: 32).background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.chipBg)).opacity(dis ? 0.4 : 1) }.buttonStyle(.plain)
                        .disabled(dis).accessibilityAddTraits(on ? .isSelected : []) // greyed was only opacity: still tappable, still announced
                }
            }
        }.padding(14).background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1)).padding(.bottom, 10)
    }
}

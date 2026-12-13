import SwiftUI

// Port of src/screens/Lists.tsx

struct ListsView: View {
    private var m: AppModel { AppModel.shared }
    @State private var manual: [UPlaylist] = []
    @State private var loading = true
    @State private var loadError = false

    private var smart: [UPlaylist] {
        m.createdLists.compactMap { if case .smart(let s) = $0 { return UPlaylist(id: s.name, name: s.name, count: s.count, dur: "", color: Tok.Light.ink, smart: true, tag: s.tag, rule: s.rule, kind: s.kind?.rawValue, value: s.value) }; return nil }
    }

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) { mono("Playlists", 10, tracking: 3).foregroundStyle(th.accentText); displayText("lists").foregroundStyle(th.T.ink) }
                Spacer()
                Button { m.openCreateList() } label: {
                    HStack(spacing: 7) { Text("+").dataFont(18).foregroundStyle(th.onAccent); mono("New", 10, tracking: 1.5).foregroundStyle(th.onAccent) }
                        .padding(.horizontal, 16).frame(height: 38).background(RoundedRectangle(cornerRadius: 3).fill(th.accent))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(.bottom, 18)

            if m.sections.smart && !smart.isEmpty {
                sectionLabel("Smart · auto-updating", th).padding(.bottom, 10)
                VStack(spacing: 10) {
                    ForEach(smart) { pl in listRow(pl, th, smart: true) }
                }.padding(.bottom, 24)
            }

            sectionLabel("Manual", th).padding(.bottom, 10)
            VStack(spacing: 10) {
                ForEach(manual) { pl in listRow(pl, th, smart: false) }
                // a failed fetch (or offline mode) must not masquerade as an empty account
                if manual.isEmpty { mono(loading ? "loading…" : m.toggles.offline ? "offline mode — your downloads are in Library" : loadError ? "couldn't load — check connection · or turn on offline mode" : "no playlists", 10, tracking: 1).foregroundStyle(th.T.muted).padding(.vertical, 16).retryOnTap(!loading && !m.toggles.offline && loadError) }
            }
        }
        .padding(.horizontal, 22).padding(.top, 4)
        .task(id: m.dataStamp) {
            guard !m.toggles.offline else { manual = []; loading = false; return }
            loading = true; loadError = false; defer { loading = false }
            // materialized smart playlists live on the server too — hide them from Manual or
            // every smart list shows up twice
            let smartIds = Set(m.createdLists.compactMap { if case .smart(let s) = $0 { return m.smartServerId(name: s.name) }; return nil })
            do { manual = try await DataStore.playlists().filter { !smartIds.contains($0.id) } }
            catch { if !Task.isCancelled { loadError = true } }
        }
    }

    @ViewBuilder private func listRow(_ pl: UPlaylist, _ th: Theme, smart: Bool) -> some View {
        let key = smart ? pl.name : pl.id
        Button { m.openPlaylist(pl) } label: {
            HStack(spacing: 14) {
                if let custom = playlistArtUri(m.playlistArt[key]) {
                    Art(color: pl.color, coverArt: pl.coverArt, size: 42, radius: 3, uriOverride: custom)
                } else if let tint = m.playlistTint[key] {
                    GenCover(hex: tint, text: pl.name, size: 42, radius: 3)
                } else if smart {
                    mono(pl.tag ?? "✸", 9, tracking: 1, upper: false, verbatim: true).foregroundStyle(Color(hex: legible(th.accentHex, on: Tok.Light.ink))).frame(width: 42, height: 42).background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: Tok.Light.ink)))
                } else {
                    Art(color: pl.color, coverArt: pl.coverArt, size: 42, radius: 3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(pl.name).dataFont(16).foregroundStyle(th.T.ink)
                    mono(smart ? (pl.rule ?? "") : String(localized: "\(pl.count) tracks") + (pl.dur.isEmpty ? "" : " · \(pl.dur)"), 10, tracking: 0.5, verbatim: true).foregroundStyle(th.T.muted)
                }
                Spacer()
                if smart { mono(pl.count > 0 ? "\(pl.count)" : "auto", 11, tracking: 0, upper: false).foregroundStyle(th.T.muted) }
            }
            .frame(height: 64).padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

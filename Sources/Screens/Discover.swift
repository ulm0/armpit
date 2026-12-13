import SwiftUI

// Apple Music-style home: horizontal album rails per getAlbumList2 type (see DataStore.discover).

struct DiscoverView: View {
    private var m: AppModel { AppModel.shared }
    @State private var sections: [DataStore.DiscoverSection] = []
    @State private var failed = false

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            mono("Discover", 10, tracking: 3).foregroundStyle(th.accentText)
            displayText("home").foregroundStyle(th.T.ink).padding(.bottom, 18)

            if sections.isEmpty {
                // offline is a mode the user chose — pointing them at their network reads as a bug
                if m.toggles.offline {
                    Button { m.setTab(.library) } label: {
                        mono("offline mode — your downloads are in Library", 10, tracking: 1).foregroundStyle(th.T.muted)
                            .padding(.vertical, 24).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    mono(failed ? "couldn't load — check connection · or turn on offline mode" : "loading…", 10, tracking: 1)
                        .foregroundStyle(th.T.muted).padding(.vertical, 24).retryOnTap(failed)
                }
            }
            ForEach(sections) { sec in
                sectionLabel(sec.title, th).padding(.bottom, 10)
                // wide: a mouse wheel can't scroll sideways — the indicator is the way across
                ScrollView(.horizontal, showsIndicators: isWideLayout) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(sec.albums) { a in card(a, sec.id, th) }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 22).padding(.top, 4)
        .task(id: m.dataStamp) { await load() }
    }

    private func card(_ a: UAlbum, _ section: String, _ th: Theme) -> some View {
        // one album can sit in several rows (recent + frequent): an id-only source key is ambiguous
        let hero = section + "|" + a.id
        let size: CGFloat = isWideLayout ? MAC_TILE : 132 // same tile as the wide shell's grids
        return Button { m.openAlbum(a.id, hero: hero) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Art(color: a.color, coverArt: a.coverArt, size: size, radius: 4)
                Text(a.title).dataFont(13).foregroundStyle(th.T.ink).lineLimit(1)
                mono(a.artist, 9, tracking: 0.3, upper: false, verbatim: true).foregroundStyle(th.T.muted).lineLimit(1)
            }
            .frame(width: size, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .heroSource(hero)
        .contextMenu { albumActions(a) } // same long-press actions as the library tiles
    }

    private func load() async {
        guard m.server != nil, !m.toggles.offline else { sections = []; failed = false; return }
        failed = false
        do { sections = try await DataStore.discover() } catch { failed = sections.isEmpty }
    }
}

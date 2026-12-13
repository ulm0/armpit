import SwiftUI

// Listening stats: top albums/artists by server play counts (getAlbumList2 "frequent").

struct StatsView: View {
    private var m: AppModel { AppModel.shared }
    @State private var stats: DataStore.Stats?
    @State private var failed = false

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                squareKey("‹", th, label: "Back") { m.goBack() }
                Spacer()
            }.padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 14)

            mono("Listening", 10, tracking: 3).foregroundStyle(th.accentText).padding(.horizontal, 22)
            displayText("stats").foregroundStyle(th.T.ink).padding(.horizontal, 22).padding(.bottom, 6)

            if let s = stats {
                mono(String(localized: "\(s.totalPlays) plays across your most-played albums"), 9.5, tracking: 0.5, upper: false)
                    .foregroundStyle(th.T.muted).padding(.horizontal, 22).padding(.bottom, 20)

                sectionLabel("Top artists", th).padding(.horizontal, 22).padding(.bottom, 8)
                rows(Array(s.artists.prefix(10)), th, artist: true)

                sectionLabel("Top albums", th).padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 8)
                rows(Array(s.albums.prefix(25)), th, artist: false)
            } else {
                mono(failed ? "couldn't load — check connection" : "loading…", 10, tracking: 1)
                    .foregroundStyle(th.T.muted).padding(.horizontal, 22).padding(.vertical, 24).retryOnTap(failed)
            }
        }
        .task(id: m.dataStamp) {
            failed = false
            do { stats = try await DataStore.stats() } catch { failed = stats == nil }
        }
    }

    @ViewBuilder private func rows(_ items: [DataStore.Stats.Row], _ th: Theme, artist: Bool) -> some View {
        let maxPlays = items.first?.plays ?? 1
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.1.id) { i, r in
                Button {
                    if artist { searchArtist(r.title) } else { m.openAlbum(r.id) }
                } label: {
                    HStack(spacing: 12) {
                        mono(String(format: "%02d", i + 1), 11, tracking: 0, upper: false).foregroundStyle(th.T.muted).frame(width: 22)
                        Art(color: r.color, coverArt: r.coverArt, size: 38, radius: 3)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(r.title).dataFont(14).foregroundStyle(th.T.ink).lineLimit(1)
                                Spacer(minLength: 8)
                                mono(String(localized: "\(r.plays) plays"), 9, tracking: 0, upper: false).foregroundStyle(th.accentText)
                            }
                            // flat accent bar scaled to the leader — reads like a chart without one
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    th.T.hair
                                    Rectangle().fill(th.accent).frame(width: geo.size.width * CGFloat(r.plays) / CGFloat(max(1, maxPlays)))
                                }
                            }.frame(height: 3)
                        }
                    }
                    .padding(.vertical, 9).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(.horizontal, 22)
    }

    // artists here are names (no id from the aggregation) — resolve via search
    private func searchArtist(_ name: String) {
        Task {
            // a failed resolve used to be a silent no-op on a row that looks tappable
            if let a = (try? await DataStore.search(name))?.artists.first { m.openArtist(a.id) }
            else { m.showToast("Artist not found") }
        }
    }
}

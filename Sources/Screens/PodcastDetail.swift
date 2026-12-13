import SwiftUI

// Port of src/screens/PodcastDetail.tsx

struct PodcastDetailView: View {
    let id: String                // route parameter (see AlbumDetailView)
    private var m: AppModel { AppModel.shared }
    @State private var p: DataStore.PodcastView?
    @State private var loading = true
    @State private var loadError = false

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            HStack { squareKey("‹", th, label: "Back") { m.goBack() } }.padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 14)

            HStack(alignment: .bottom, spacing: 16) {
                Art(color: p?.color ?? swatch(id), coverArt: p?.coverArt, size: 104)
                VStack(alignment: .leading, spacing: 0) {
                    mono("Podcast", 9, tracking: 2).foregroundStyle(th.accentText).padding(.bottom, 4)
                    Text(p?.title ?? "").dataFont(21).foregroundStyle(th.T.ink)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 22).padding(.bottom, 18)

            if let d = p?.desc, !d.isEmpty { Text(d).dataFont(13.5).foregroundStyle(th.T.muted).lineSpacing(3).padding(.horizontal, 22).padding(.bottom, 18) }

            VStack(spacing: 0) {
                ForEach(p?.episodes ?? []) { e in
                    // no streamId = the server hasn't downloaded the episode: nothing to play
                    let playable = e.streamId != nil
                    HStack(alignment: .top, spacing: 14) {
                        Button { Playback.shared.playEpisode(title: e.title, podTitle: p?.title ?? "", art: p?.coverArt ?? "", streamId: e.streamId) } label: {
                            Icon(name: "play", size: 15, color: th.accentText).frame(width: 34, height: 34).background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1)).teHit()
                        }.buttonStyle(.plain).accessibilityLabel(iconLabel("play")).disabled(!playable).opacity(playable ? 1 : 0.4)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(e.title).dataFont(14.5).foregroundStyle(playable ? th.T.ink : th.T.muted).lineSpacing(2)
                            // always the date: Subsonic has no listened state (`completed` = the SERVER
                            // finished downloading, which is what the dl glyph shows)
                            mono("\(e.date) · \(e.dur)", 9.5, tracking: 0.5).foregroundStyle(th.T.muted)
                        }
                        Spacer(minLength: 6)
                        Icon(name: "dl", size: 16, color: e.dl ? th.accentText : th.T.muted).padding(.top, 2)
                    }.padding(.vertical, 13).overlay(alignment: .bottom) { th.T.hair.frame(height: 1) }
                }
                if (p?.episodes.isEmpty ?? true) {
                    mono(loading ? "loading…" : (loadError ? "couldn't load — check connection" : "no episodes"), 10, tracking: 1).foregroundStyle(th.T.muted).padding(.vertical, 24).retryOnTap(!loading && loadError)
                }
            }.padding(.horizontal, 22)
        }
        .task(id: id + "\(m.dataStamp)") { // dataStamp: see AlbumDetailView (bump-on-confirm makes it safe)
            loading = true; loadError = false
            do { p = try await DataStore.podcast(id) }
            catch { if !Task.isCancelled { loadError = true } } // an offline load must not read as "no episodes"
            loading = false
        }
    }
}

import SwiftUI

// Port of src/screens/GenreDetail.tsx

struct GenreDetailView: View {
    let name: String              // route parameter (see AlbumDetailView)
    private var m: AppModel { AppModel.shared }
    @State private var items: [UAlbum] = []
    @State private var loading = true
    @State private var loadError = false
    @State private var colW: CGFloat = 0
    private var tile: CGFloat { gridTile(colW) }

    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                squareKey("‹", th, label: "Back") { m.goBack() }
                mono("Genre", 10, tracking: 3).foregroundStyle(th.accentText)
            }.padding(.bottom, 4)
            displayText(name, verbatim: true).foregroundStyle(th.T.ink).padding(.bottom, 20)

            LazyVGrid(columns: albumGridCols, spacing: 16) {
                ForEach(Array(items.enumerated()), id: \.1.id) { i, a in
                    AlbumTile(a: a, index: i, tile: tile, theme: th) { m.openAlbum(a.id) }
                }
            }
            if items.isEmpty { mono(loading ? "loading…" : loadError ? "couldn't load — check connection" : "no albums", 10, tracking: 1).foregroundStyle(th.T.muted).padding(.vertical, 24).retryOnTap(!loading && loadError) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { colW = $0 }
        .padding(.horizontal, 22).padding(.top, 4)
        // dataStamp in the id: without it pull-to-refresh toasted "Refreshing…" and never refetched here
        .task(id: name + "\(m.dataStamp)") {
            loading = true; loadError = false; defer { loading = false }
            do { items = try await DataStore.genreAlbums(name) }
            catch { if !Task.isCancelled { loadError = true } }
        }
    }
}

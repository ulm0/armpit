import Foundation
import TVServices

// Top Shelf: two artwork rails (recently added / most played) when the app icon is focused.
// Creds come from the app-group defaults the TV app mirrors (TVCreds.mirrorToGroup) — the
// extension can't read the app's keychain item.
//
// Self-signed servers: Net's trust override only covers our own URLSession (the JSON fetch);
// the SYSTEM loads the top-shelf images itself and will reject a self-signed cert, so rails
// stay artwork-less there. Acceptable — nothing we can hook.
nonisolated final class ContentProvider: TVTopShelfContentProvider {
    // (title, [(album id, album title, art @1x, art @2x)]) — all Sendable, so it can cross
    // from the MainActor fetch back to the caller's isolation where the TVTopShelf objects
    // (non-Sendable) are built without ever leaving it.
    private typealias Rail = (title: String, albums: [(id: String, name: String, art1x: URL?, art2x: URL?)])

    nonisolated(nonsending) override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        let rails = await Self.fetchRails()
        guard !rails.isEmpty else { return nil }
        let sections = rails.map { rail in
            let items = rail.albums.map { album in
                let item = TVTopShelfSectionedItem(identifier: album.id)
                item.title = album.name
                // click/play → open the app on armpit://album/<id>, handled by onOpenURL
                if let url = URL(string: "armpit://album/\(album.id)") {
                    item.playAction = TVTopShelfAction(url: url)
                    item.displayAction = TVTopShelfAction(url: url)
                }
                item.imageShape = .square
                item.setImageURL(album.art1x, for: .screenScale1x)
                item.setImageURL(album.art2x, for: .screenScale2x)
                return item
            }
            let collection = TVTopShelfItemCollection(items: items)
            collection.title = rail.title
            return collection
        }
        return TVTopShelfSectionedContent(sections: sections)
    }

    @MainActor private static func fetchRails() async -> [Rail] {
        guard let g = UserDefaults(suiteName: "group.com.ulm0.armpit.tv"),
              let data = g.data(forKey: "server"),
              let stored = try? JSONDecoder().decode(Server.self, from: data) else { return [] }
        // token+salt from the shared keychain item (a record from an older app build still carries them)
        // a record from before per-server trust: the old group-wide flag applies
        let srv = Credentials.attach(stored).trusting(legacy: g.bool(forKey: "selfSigned"))
        guard !srv.token.isEmpty else { return [] }
        Net.updateTrust(server: srv)
        let client = SubsonicClient(srv)
        let newest = (try? await client.getAlbumList2("newest", size: 10)) ?? []
        let frequent = (try? await client.getAlbumList2("frequent", size: 10)) ?? []
        func rail(_ title: String, _ albums: [AlbumDTO]) -> Rail {
            (title, albums.map { a in
                (a.id, a.name,
                 a.coverArt.flatMap { client.coverArtURL($0, size: 600) },
                 a.coverArt.flatMap { client.coverArtURL($0, size: 1200) })
            })
        }
        return [
            rail(NSLocalizedString("Recently added", comment: "top shelf section"), newest),
            rail(NSLocalizedString("Most played", comment: "top shelf section"), frequent),
        ].filter { !$0.albums.isEmpty }
    }
}

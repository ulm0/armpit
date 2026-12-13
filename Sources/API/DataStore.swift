import Foundation

// Port of src/api/data.ts — DTO→view-model mappers + async fetchers screens call from .task.
// ponytail: no query lib; screens hold results in @State, `loading` = task in flight.

enum DataStore {
    // ---- mappers ----
    static func mapAlbum(_ a: AlbumDTO) -> UAlbum {
        UAlbum(id: a.id, title: a.name, artist: a.displayArtist ?? a.artist ?? "", year: a.year.map(String.init) ?? "",
               genre: a.genre, starred: a.starred != nil, songs: a.songCount ?? 0, color: swatch(a.id), coverArt: a.coverArt)
    }
    static func mapArtist(_ a: ArtistDTO) -> UArtist {
        UArtist(id: a.id, name: a.name, albums: a.albumCount ?? 0, songs: a.songCount ?? 0, color: swatch(a.id), coverArt: a.coverArt)
    }
    static func mapTrack(_ s: SongDTO, _ i: Int = 0) -> UTrack {
        // displayArtist is the server's own rendering of a multi-artist credit ("A feat. B") —
        // the legacy single `artist` field only carries the first one
        UTrack(id: s.id, n: s.track ?? i + 1, title: s.title, dur: fmt(s.duration ?? 0), sec: s.duration ?? 0,
               star: s.starred != nil, color: swatch(s.albumId ?? s.id), coverArt: s.coverArt, artist: s.displayArtist ?? s.artist ?? "",
               albumId: s.albumId, artistId: s.artistId, fmt: s.suffix, bitRate: s.bitRate, sampleRate: s.samplingRate,
               rgDb: s.replayGain?.trackGain, rating: s.userRating ?? 0, created: s.created ?? "", played: s.played ?? "",
               artists: s.artists ?? [], explicit: s.explicitStatus == "explicit")
    }
    static func toQ(_ t: UTrack) -> QTrack {
        QTrack(id: t.id, title: t.title, artist: t.artist, sec: t.sec, dur: t.dur, color: t.color, coverArt: t.coverArt,
               star: t.star, albumId: t.albumId, artistId: t.artistId, fmt: t.fmt, bitRate: t.bitRate, sampleRate: t.sampleRate,
               rgDb: t.rgDb, rating: t.rating, artists: t.artists, explicit: t.explicit)
    }
    static func mapOffline(_ off: [String: OfflineItem]) -> [UTrack] {
        // Dictionary.values order is arbitrary per launch — sort for stable listing/numbering
        off.values.sorted { ($0.title, $0.artist) < ($1.title, $1.artist) }.enumerated().map { i, o in
            UTrack(id: o.id, n: i + 1, title: o.title, dur: fmt(o.sec), sec: o.sec, star: false, color: o.color,
                   coverArt: o.coverArt, artist: o.artist, albumId: nil, artistId: nil, fmt: o.fmt, bitRate: o.bitRate, sampleRate: o.sampleRate, rgDb: o.rgDb)
        }
    }

    private static func byStr(_ a: String, _ b: String) -> Bool { a.localizedCompare(b) == .orderedAscending }
    static let albumType: [String: String] = ["name": "alphabeticalByName", "artist": "alphabeticalByArtist", "newest": "newest", "recent": "recent", "frequent": "frequent", "random": "random", "highest": "highest"]

    // ---- fetchers ----
    /// Page through getAlbumList2 so libraries beyond one page aren't silently truncated. "random"
    /// gets a single page (paging random re-rolls).
    private static func allAlbums(_ type: String, genre: String? = nil) async throws -> [AlbumDTO] {
        if type == "random" { return try await getClient().getAlbumList2(type, size: 500) }
        let c = try getClient()
        return try await pageAll { offset in try await c.getAlbumList2(type, size: 500, offset: offset, genre: genre) }
    }
    /// Offset paging: advance by what the server actually returned (some cap pages below the size
    /// asked for — "a short page = the end" truncated those libraries), stop on an empty page, or on
    /// a page with nothing new (a server ignoring `offset` would loop forever). No fixed cap: the
    /// old 10-page bound silently dropped everything past 5000 albums.
    static func pageAll(_ fetch: (Int) async throws -> [AlbumDTO]) async throws -> [AlbumDTO] {
        var out: [AlbumDTO] = [], seen = Set<String>(), offset = 0
        while true {
            let batch = try await fetch(offset)
            let fresh = batch.filter { seen.insert($0.id).inserted }
            if fresh.isEmpty { return out }
            out += fresh; offset += batch.count
        }
    }
    static func albums(sort: String) async throws -> [UAlbum] {
        try await allAlbums(albumType[sort] ?? "alphabeticalByName").map(mapAlbum)
    }
    // Library > Albums pages the WHOLE library; refetching it on every dataStamp bump (any star or
    // playlist edit anywhere) re-downloaded thousands of rows. One copy per key (server + sort +
    // pull-to-refresh count); a hit only re-reads the starred ids, the one album field those bumps change.
    private static var albumCache: (key: String, albums: [UAlbum])?
    static func libraryAlbums(sort: String, key: String) async throws -> [UAlbum] {
        if let c = albumCache, c.key == key {
            // best-effort, like librarySongs: offline keeps the cached flags rather than failing the grid
            guard let starred = (try? await getClient().getStarred2()).map({ Set($0.album.map(\.id)) }) else { return c.albums }
            let a = c.albums.map { var a = $0; a.starred = starred.contains(a.id); return a }
            albumCache = (key, a)
            return a
        }
        let a = try await albums(sort: sort)
        albumCache = (key, a)
        return a
    }

    // ---- listening stats (playCount comes on getAlbumList2 "frequent" albums) ----
    struct Stats {
        struct Row: Identifiable { let id: String; let title: String; let sub: String; let plays: Int; let coverArt: String?; let color: String }
        let albums: [Row]; let artists: [Row]; let totalPlays: Int
    }
    static func stats() async throws -> Stats {
        let dtos = try await getClient().getAlbumList2("frequent", size: 100)
        let albums = dtos.compactMap { a -> Stats.Row? in
            guard let p = a.playCount, p > 0 else { return nil }
            return Stats.Row(id: a.id, title: a.name, sub: a.artist ?? "", plays: p, coverArt: a.coverArt, color: swatch(a.id))
        }
        // artist totals aggregated from their frequent albums (the API exposes no artist play counts)
        var byArtist: [String: (plays: Int, cover: String?)] = [:]
        for a in albums where !a.sub.isEmpty {
            byArtist[a.sub, default: (0, a.coverArt)].plays += a.plays
        }
        let artists = byArtist.map { Stats.Row(id: $0.key, title: $0.key, sub: "", plays: $0.value.plays, coverArt: $0.value.cover, color: swatch($0.key)) }
            .sorted { $0.plays > $1.plays }
        return Stats(albums: albums, artists: artists, totalPlays: albums.reduce(0) { $0 + $1.plays })
    }

    // ---- discover (Apple Music-style home rails, straight off getAlbumList2 types) ----
    struct DiscoverSection: Identifiable { let id: String; let title: String; let albums: [UAlbum] }
    static let discoverDefs: [(type: String, title: String)] = [
        ("recent", String(localized: "jump back in")),
        ("frequent", String(localized: "most played")),
        ("random", String(localized: "surprise me")),
        ("newest", String(localized: "recently added")),
        ("highest", String(localized: "top rated"))]
    static func discover() async throws -> [DiscoverSection] {
        let c = try getClient()
        // first rail throws (drives the error state); the rest degrade to empty
        async let recent = c.getAlbumList2("recent", size: 20)
        async let frequent = try? c.getAlbumList2("frequent", size: 20)
        async let random = try? c.getAlbumList2("random", size: 20)
        async let newest = try? c.getAlbumList2("newest", size: 20)
        async let highest = try? c.getAlbumList2("highest", size: 20)
        let lists: [[AlbumDTO]] = [try await recent, await frequent ?? [], await random ?? [], await newest ?? [], await highest ?? []]
        return zip(discoverDefs, lists).compactMap { def, dtos in
            dtos.isEmpty ? nil : DiscoverSection(id: def.type, title: def.title, albums: dtos.map(mapAlbum))
        }
    }
    static func artists(sort: String) async throws -> [UArtist] {
        let base = try await getClient().getArtists().map(mapArtist)
        return sort == "albums" ? base.sorted { $0.albums > $1.albums } : base.sorted { byStr($0.name, $1.name) }
    }
    static func songs(sort: String) async throws -> [UTrack] {
        sortTracks(try await getClient().getRandomSongs(60).enumerated().map { mapTrack($1, $0) }, sort)
    }
    // Library > Songs is a random sample: refetching it on every appear / dataStamp bump swapped the
    // list under the user's finger. Keep one sample per key (server + pull-to-refresh count); on a
    // hit only re-read star flags, the one field a dataStamp-bumping mutation changes in a song row.
    private static var songPool: (key: String, songs: [UTrack])?
    static func librarySongs(sort: String, key: String) async throws -> [UTrack] {
        if let p = songPool, p.key == key {
            // star refresh is best-effort: offline, keep the pool's own flags rather than failing the list
            guard let starred = (try? await getClient().getStarred2()).map({ Set($0.song.map(\.id)) }) else { return sortTracks(p.songs, sort) }
            let s = p.songs.map { t in var t = t; t.star = starred.contains(t.id); return t }
            songPool = (key, s)
            return sortTracks(s, sort)
        }
        let s = try await songs(sort: "random")
        songPool = (key, s)
        return sortTracks(s, sort)
    }
    /// Rating edits (player) also bump dataStamp; mirror them so a replay from the cached list carries them.
    static func setPoolRating(_ id: String, _ v: Int) {
        guard let p = songPool else { return }
        songPool = (p.key, p.songs.map { t in var t = t; if t.id == id { t.rating = v }; return t })
    }
    static func sortTracks(_ arr: [UTrack], _ sort: String) -> [UTrack] {
        if sort == "title" { return arr.sorted { byStr($0.title, $1.title) } }
        if sort == "artist" { return arr.sorted { byStr($0.artist, $1.artist) } }
        return arr
    }
    static func starred(sort: String) async throws -> (albums: [UAlbum], songs: [UTrack]) {
        let r = try await getClient().getStarred2()
        let a = r.album.map(mapAlbum), s = r.song.enumerated().map { mapTrack($1, $0) }
        let sa = sort == "artist" ? a.sorted { byStr($0.artist, $1.artist) } : a.sorted { byStr($0.title, $1.title) }
        let ss = sort == "artist" ? s.sorted { byStr($0.artist, $1.artist) } : s.sorted { byStr($0.title, $1.title) }
        return (sa, ss)
    }
    static func genres(sort: String) async throws -> [UGenre] {
        let base = try await getClient().getGenres().map { UGenre(name: $0.value, count: $0.albumCount ?? 0) }
        return sort == "count" ? base.sorted { $0.count > $1.count } : base.sorted { byStr($0.name, $1.name) }
    }
    static func genreAlbums(_ genre: String) async throws -> [UAlbum] {
        try await allAlbums("byGenre", genre: genre).map(mapAlbum)
    }
    static func radios() async throws -> [URadio] {
        try await getClient().getInternetRadioStations().map {
            URadio(id: $0.id, name: $0.name, genre: $0.homePageUrl ?? "radio", kbps: 0, sub: $0.homePageUrl ?? String(localized: "live radio"), streamUrl: $0.streamUrl, homeUrl: $0.homePageUrl)
        }
    }
    static func podcasts() async throws -> [UPodcast] {
        do {
            return try await getClient().getPodcasts().map {
                UPodcast(id: $0.id, title: $0.title ?? "Podcast", author: "", eps: $0.episode?.count ?? 0, color: swatch($0.id), coverArt: $0.coverArt, desc: $0.description ?? "")
            }
        } catch let e as SubsonicError {
            // Navidrome registers every podcast endpoint as 501 — the tab can never load there.
            // Same shape as the shares 'unsupported' probe: a server answer, not a transport error.
            if case .api = e { AppModel.shared.podcastsUnsupported = true }
            if case .http(let code) = e, code == 501 { AppModel.shared.podcastsUnsupported = true }
            throw e
        }
    }
    struct AlbumView { var album: UAlbum; var artistId: String?; var tracks: [UTrack]; var notes: String = "" }
    static func album(_ id: String) async throws -> AlbumView {
        // notes need the server's external integrations — degrade to "" like the artist bio does
        async let infoT = try? getClient().getAlbumInfo2(id)
        let a = try await getClient().getAlbum(id)
        let alb = UAlbum(id: a.id, title: a.name, artist: a.displayArtist ?? a.artist ?? "", year: a.year.map(String.init) ?? "",
                         genre: a.genre, starred: a.starred != nil, songs: a.songCount ?? (a.song?.count ?? 0), color: swatch(a.id), coverArt: a.coverArt)
        let info = await infoT
        let notes = plainText(info?.notes ?? "")
        return AlbumView(album: alb, artistId: a.artistId, tracks: (a.song ?? []).enumerated().map { mapTrack($1, $0) }, notes: notes)
    }
    struct ArtistView { var name: String; var color: String; var coverArt: String?; var starred: Bool; var bio: String; var albums: [UAlbum]; var top: [UTrack]; var similar: [UArtist] }
    static func artist(_ id: String) async throws -> ArtistView {
        let a = try await getClient().getArtist(id)
        async let infoT = try? getClient().getArtistInfo2(id)
        async let topT = try? getClient().getTopSongs(a.name, id: id, count: 5)
        let info = await infoT, top = await topT
        let bio = plainText(info?.biography ?? "")
        let similar = (info?.similarArtist ?? []).prefix(8).map { UArtist(id: $0.id, name: $0.name, albums: 0, songs: 0, color: swatch($0.id), coverArt: $0.coverArt) }
        // top songs carry playCount → "N plays" line (RN mapped this; plain mapTrack drops it)
        let topTracks = (top ?? []).enumerated().map { i, s in
            var t = mapTrack(s, i); t.plays = s.playCount.map(String.init) ?? ""; return t
        }
        return ArtistView(name: a.name, color: swatch(id), coverArt: a.coverArt, starred: a.starred != nil, bio: bio,
                          albums: (a.album ?? []).map(mapAlbum), top: topTracks, similar: Array(similar))
    }
    struct SearchView { var artists: [UArtist]; var albums: [UAlbum]; var songs: [UTrack] }
    /// songOffset > 0 pages songs only (the artist/album blocks come with the first page).
    static func search(_ query: String, songOffset: Int = 0, songCount: Int = 20) async throws -> SearchView {
        let r = try await getClient().search3(query, songCount: songCount, songOffset: songOffset)
        return SearchView(artists: r.artist.map { UArtist(id: $0.id, name: $0.name, albums: $0.albumCount ?? 0, songs: 0, color: swatch($0.id), coverArt: $0.coverArt) },
                          albums: r.album.map(mapAlbum),
                          songs: r.song.enumerated().map { mapTrack($1, $0) })
    }
    /// Server prose (Last.fm bio/notes, podcast feeds) arrives as HTML: drop tags, decode entities,
    /// and cut Last.fm's trailing "Read more on Last.fm" link text.
    nonisolated static func plainText(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<br ?/?>|</p>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        // numeric entities (&#8217; / &#x2019;), then named ones with &amp; last so "&amp;lt;" stays literal
        let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);")
        for m in (re?.matches(in: s, range: NSRange(s.startIndex..., in: s)) ?? []).reversed() {
            guard let r = Range(m.range, in: s), let hr = Range(m.range(at: 1), in: s), let nr = Range(m.range(at: 2), in: s),
                  let v = UInt32(s[nr], radix: s[hr].isEmpty ? 10 : 16), let c = Unicode.Scalar(v) else { continue }
            s.replaceSubrange(r, with: String(Character(c)))
        }
        for (k, v) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        if let r = s.range(of: "Read more on Last.fm", options: [.caseInsensitive, .backwards]) { s = String(s[..<r.lowerBound]) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    struct PodcastView { var title: String; var desc: String; var color: String; var coverArt: String?; var episodes: [UEpisode] }
    static func podcast(_ id: String) async throws -> PodcastView {
        let p = try await getClient().getPodcasts(id: id).first { $0.id == id } // one channel, not every channel's episodes
        let eps = (p?.episode ?? []).map { UEpisode(id: $0.id, title: $0.title ?? "", date: String(($0.publishDate ?? "").prefix(10)), dur: fmt($0.duration ?? 0), played: false, dl: $0.status == "completed", streamId: $0.streamId) }
        return PodcastView(title: p?.title ?? "", desc: plainText(p?.description ?? ""), color: swatch(id), coverArt: p?.coverArt, episodes: eps)
    }
    static func playlists() async throws -> [UPlaylist] {
        try await getClient().getPlaylists().map {
            UPlaylist(id: $0.id, name: $0.name, count: $0.songCount ?? 0, dur: $0.duration.map(fmt) ?? "", color: swatch($0.id), coverArt: $0.coverArt, smart: false)
        }
    }
    static func playlistTracks(_ id: String) async throws -> [UTrack] {
        try await getClient().getPlaylist(id).entry?.enumerated().map { mapTrack($1, $0) } ?? []
    }
    /// Every album's songs, fetched in parallel, in `ids` order. One failure fails the whole list.
    static func albumSongs(_ ids: [String], _ fetch: @escaping @Sendable (String) async throws -> [SongDTO]) async throws -> [SongDTO] {
        try await withThrowingTaskGroup(of: (Int, [SongDTO]).self) { g in
            for (i, id) in ids.enumerated() { g.addTask { (i, try await fetch(id)) } }
            var byIndex: [Int: [SongDTO]] = [:]
            for try await (i, s) in g { byIndex[i] = s }
            return ids.indices.flatMap { byIndex[$0] ?? [] }
        }
    }
    static func smartTracks(kind: SmartKind, value: String?) async throws -> [UTrack] {
        let c = try getClient()
        let songs: [SongDTO]
        switch kind {
        case .starred: songs = try await c.getStarred2().song
        // errors THROW, never shrink the result: the caller mirrors it into the server playlist
        // (replacePlaylist), and a swallowed failure there deleted real tracks server-side
        case .genre: if let v = value { songs = try await c.getSongsByGenre(v, count: 100) } else { songs = [] }
        case .artist:
            if let v = value {
                let res = try await c.search3(v)
                // "Air" must not resolve to "Airbag" just because search ranked it first
                let lv = v.lowercased()
                if let artist = res.artist.first(where: { $0.name.lowercased() == lv }) ?? res.artist.first {
                    songs = try await albumSongs((try await c.getArtist(artist.id).album ?? []).map(\.id)) { try await c.getAlbum($0).song ?? [] }
                } else { songs = res.song.filter { ($0.artist ?? "").lowercased().contains(lv) } }
            } else { songs = [] }
        case .recent, .frequent:
            let albums = try await c.getAlbumList2(kind == .recent ? "newest" : "frequent", size: 15)
            songs = try await albumSongs(albums.map(\.id)) { try await c.getAlbum($0).song ?? [] }
        case .random: songs = try await c.getRandomSongs(60)
        }
        return songs.enumerated().map { mapTrack($1, $0) }
    }
    /// `cues` = songLyrics v2 word-level karaoke timings (empty on v1 / plain lyrics).
    struct LyricLine: Identifiable { let id = UUID(); let time: Int; let text: String; var cues: [LyricCue] = [] }
    static func lyrics(songId: String, artist: String, title: String) async throws -> (synced: Bool, lines: [LyricLine]) {
        let c = try getClient()
        // OpenSubsonic-only endpoint — skip it outright when the server advertised its extensions
        // and songLyrics wasn't among them (an unprobed server still tries, then falls back)
        if !songId.isEmpty, serverExtensions.isEmpty || serverExtensions.contains("songLyrics") {
            // classic servers error here; that must not kill the plain getLyrics fallback below
            if let s = try? await c.getLyricsBySongId(songId), !s.lines.isEmpty {
                return (s.synced, s.lines.map { LyricLine(time: $0.time, text: $0.text, cues: $0.cues) })
            }
        }
        let plain = try await c.getLyrics(artist, title)
        return (false, plain.filter { !$0.isEmpty }.map { LyricLine(time: -1, text: $0) })
    }
    // `desc` is the raw share description — the edit sheet seeds its field from it
    struct UShare: Identifiable { let id: String; let what: String; let meta: String; let url: String?; let desc: String }
    static func shares() async -> (items: [UShare], unsupported: Bool) {
        do {
            let r = try await getClient().getShares()
            return (r.map { sh in
                let name = sh.entry?.first?.title ?? sh.entry?.first?.name ?? sh.description ?? "Shared item"
                let meta = "\(sh.visitCount ?? 0) views" + (sh.expires.map { " · expires " + String($0.prefix(10)) } ?? " · never")
                return UShare(id: sh.id, what: name, meta: meta, url: sh.url, desc: sh.description ?? "")
            }, false)
        } catch let e as SubsonicError {
            if case .api = e { return ([], true) } // server-level error → sharing unsupported, hide section
            return ([], false)
        } catch { return ([], false) } // transport error is not "unsupported" — keep the section
    }

    struct UActivity: Identifiable { let id: String; let track: String; let user: String; let artist: String; let whenLabel: String; let color: String; let coverArt: String? }
    static func listeningNow() async throws -> [UActivity] {
        try await getClient().getNowPlaying().enumerated().map { i, a in
            UActivity(id: "\(i)", track: a.title ?? "", user: a.username ?? "", artist: a.artist ?? "",
                      whenLabel: (a.minutesAgo ?? 0) > 0 ? "\(a.minutesAgo!)M AGO" : "NOW", color: swatch(a.albumId ?? "\(i)"), coverArt: a.coverArt)
        }
    }
}

// sort options per library tab (port of SORT_OPTS / sortLabel)
let SORT_OPTS: [String: [(key: String, label: String)]] = [
    "favorites": [("name", "A–Z"), ("artist", "Artist")],
    "albums": [("name", "A–Z"), ("artist", "Artist"), ("newest", "Newest"), ("recent", "Recently played"), ("frequent", "Most played"), ("highest", "Top rated"), ("random", "Random")],
    "artists": [("name", "A–Z"), ("albums", "Most albums")],
    "songs": [("random", "Random"), ("title", "Title"), ("artist", "Artist")],
    "genres": [("name", "A–Z"), ("count", "Most albums")],
    "downloads": [("title", "Title"), ("artist", "Artist")],
    "playlist": [("order", "Playlist order"), ("title", "A–Z"), ("artist", "Artist"), ("added", "Date added"), ("played", "Last played")],
]
// localized here, the one shared lookup — every caller concatenates ("↕ …") BEFORE rendering,
// which would miss the table if the raw label leaked out
func sortLabel(_ tab: String, _ key: String) -> String {
    (SORT_OPTS[tab]?.first { $0.key == key }?.label).map { NSLocalizedString($0, comment: "") } ?? ""
}

/// In-playlist sort. "order" = as returned (manual order / smart-rule order). "added" is the
/// library add date (the API exposes no per-entry playlist date); never-played tracks sink last.
/// Returns (originalIndex, track) pairs: positional server ops (songIndexToRemove) need the
/// ORIGINAL index, and duplicate entries make value-based lookups ambiguous.
nonisolated func sortPlaylistTracks(_ arr: [UTrack], _ key: String) -> [(orig: Int, t: UTrack)] {
    let base = arr.enumerated().map { (orig: $0.offset, t: $0.element) }
    switch key {
    case "title": return base.sorted { $0.t.title.localizedCompare($1.t.title) == .orderedAscending }
    case "artist": return base.sorted { $0.t.artist.localizedCompare($1.t.artist) == .orderedAscending }
    case "added": return base.sorted { $0.t.created > $1.t.created }
    case "played": return base.sorted { $0.t.played > $1.t.played }
    default: return base
    }
}

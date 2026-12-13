import Foundation

// Port of src/api/client.ts — URLSession async Subsonic client + global active-client accessor.

enum SubsonicError: Error, LocalizedError {
    case http(Int), api(String), noServer, badURL
    var errorDescription: String? {
        switch self {
        case .http(let c): return "HTTP \(c)"
        case .api(let m): return m
        case .noServer: return "No active server configured"
        case .badURL: return "Invalid server URL"
        }
    }
}

// {"subsonic-response": { status, error, <payload> }}
private nonisolated struct Top<T: Decodable & Sendable>: Decodable, Sendable {
    let r: Inner<T>
    enum K: String, CodingKey { case r = "subsonic-response" }
    init(from d: Decoder) throws { r = try d.container(keyedBy: K.self).decode(Inner<T>.self, forKey: .r) }
}
private nonisolated struct Inner<T: Decodable & Sendable>: Decodable, Sendable {
    let status: String; let error: SubErr?; let payload: T?
    enum K: String, CodingKey { case status, error }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        status = (try? c.decode(String.self, forKey: .status)) ?? "ok"
        error = try? c.decode(SubErr.self, forKey: .error)
        // payload keys are siblings of status/error; a failed response carries none, and decoding
        // the payload type there would surface a DecodingError instead of the server's message
        if status == "failed" { payload = nil } else { payload = try T(from: d) }
    }
}

// ---- endpoint payload shapes ----
private nonisolated struct P_AlbumList2: Decodable { struct L: nonisolated Decodable { @LossyList var album: [AlbumDTO]? }; let albumList2: L? }
private nonisolated struct P_SongsByGenre: Decodable { struct L: nonisolated Decodable { @LossyList var song: [SongDTO]? }; let songsByGenre: L? }
private nonisolated struct P_RandomSongs: Decodable { struct L: nonisolated Decodable { @LossyList var song: [SongDTO]? }; let randomSongs: L? }
private nonisolated struct P_Similar: Decodable { struct L: nonisolated Decodable { @LossyList var song: [SongDTO]? }; let similarSongs2: L? }
private nonisolated struct P_TopSongs: Decodable { struct L: nonisolated Decodable { @LossyList var song: [SongDTO]? }; let topSongs: L? }
private nonisolated struct P_Album: Decodable { let album: AlbumDTO }
private nonisolated struct P_Genres: Decodable { struct L: nonisolated Decodable { @LossyList var genre: [GenreDTO]? }; let genres: L? }
private nonisolated struct P_Playlists: Decodable { struct L: nonisolated Decodable { @LossyList var playlist: [PlaylistDTO]? }; let playlists: L? }
private nonisolated struct P_Playlist: Decodable { let playlist: PlaylistDTO }
private nonisolated struct P_CreatePlaylist: Decodable { let playlist: PlaylistDTO }
private nonisolated struct P_Radio: Decodable { struct L: nonisolated Decodable { @LossyList var internetRadioStation: [RadioStationDTO]? }; let internetRadioStations: L? }
private nonisolated struct P_Podcasts: Decodable { struct L: nonisolated Decodable { @LossyList var channel: [PodcastChannelDTO]? }; let podcasts: L? }
private nonisolated struct P_ArtistInfo: Decodable { let artistInfo2: ArtistInfoDTO }
private nonisolated struct P_AlbumInfo: Decodable { let albumInfo: AlbumInfoDTO }
private nonisolated struct P_User: Decodable { let user: UserDTO }
private nonisolated struct P_OSExt: Decodable {
    // versions matter: songLyrics [1] is line-timed, [1,2] adds word-level karaoke cues
    nonisolated struct E: Decodable { let name: String; let versions: [Int]? }
    let openSubsonicExtensions: [E]?
}
private nonisolated struct P_ScanStatus: Decodable {
    nonisolated struct S: Decodable { let scanning: Bool?; let count: Int? }
    let scanStatus: S?
}
private nonisolated struct P_PlayQueue: Decodable {
    struct L: nonisolated Decodable { @LossyList var entry: [SongDTO]?; let current: String?; let position: Int? }
    let playQueue: L?
}

nonisolated struct StarredResult: Decodable {
    struct L: nonisolated Decodable { @LossyList var album: [AlbumDTO]?; @LossyList var song: [SongDTO]?; @LossyList var artist: [ArtistDTO]? }
    let starred2: L?
}
nonisolated struct ArtistsResult: Decodable {
    struct Index: nonisolated Decodable { let name: String?; @LossyList var artist: [ArtistDTO]? }
    nonisolated struct L: Decodable { let index: [Index]? }
    let artists: L?
}
nonisolated struct ArtistDetail: Decodable {
    struct L: nonisolated Decodable {
        let id: String; let name: String; let coverArt: String?; let starred: String?; @LossyList var album: [AlbumDTO]?
    }
    let artist: L
}
nonisolated struct SearchResult: Decodable {
    struct L: nonisolated Decodable { @LossyList var artist: [ArtistDTO]?; @LossyList var album: [AlbumDTO]?; @LossyList var song: [SongDTO]? }
    let searchResult3: L?
}
nonisolated struct NowPlayingEntry: Decodable {
    let username: String?; let title: String?; let artist: String?
    let albumId: String?; let coverArt: String?; let minutesAgo: Int?
}
nonisolated struct NowPlayingResult: Decodable {
    nonisolated struct L: Decodable { let entry: [NowPlayingEntry]? }
    let nowPlaying: L?
}
private nonisolated struct P_Lyrics: Decodable { nonisolated struct L: Decodable { let value: String? }; let lyrics: L? }
/// songLyrics v2 karaoke cue: byteStart/byteEnd are UTF-8 BYTE offsets into the line's own text.
nonisolated struct LyricCue: Decodable { let start: Int?; let end: Int?; let byteStart: Int?; let byteEnd: Int? }
nonisolated struct StructuredLyric: Decodable {
    nonisolated struct Line: Decodable { let start: Int?; let value: String }
    nonisolated struct CueLine: Decodable { let start: Int?; let value: String?; let agentId: String?; let cue: [LyricCue]? }
    nonisolated struct Agent: Decodable { let id: String?; let role: String? }
    let synced: Bool?; let kind: String?; let agents: [Agent]?; let line: [Line]?; let cueLine: [CueLine]?
}
private nonisolated struct P_LyricsList: Decodable { nonisolated struct L: Decodable { let structuredLyrics: [StructuredLyric]? }; let lyricsList: L? }
nonisolated struct ShareEntry: Decodable {
    nonisolated struct Item: Decodable { let title: String?; let name: String? }
    let id: String; let description: String?; let url: String?; let visitCount: Int?; let expires: String?; let entry: [Item]?
}
/// getTranscodeDecision answer — the only fields the client acts on: direct-play means "stream as
/// usual", otherwise transcodeParams is the JWT getTranscodeStream takes.
nonisolated struct TranscodeDecision: Decodable { let canDirectPlay: Bool?; let transcodeParams: String? }
private nonisolated struct P_TranscodeDecision: Decodable { let transcodeDecision: TranscodeDecision? }
private nonisolated struct P_SonicMatch: Decodable {
    nonisolated struct M: Decodable { let entry: SongDTO? }
    let sonicMatch: [M]?
}
private nonisolated struct P_Shares: Decodable { nonisolated struct L: Decodable { let share: [ShareEntry]? }; let shares: L? }
/// jukeboxControl status: index into the SERVER's playlist, position in seconds, gain 0…1.
nonisolated struct JukeboxStatus: Decodable {
    var currentIndex: Int?; var playing: Bool?; var gain: Double?; var position: Int?
}
private nonisolated struct P_Jukebox: Decodable {
    // "get" answers jukeboxPlaylist (status + entries), every other action answers jukeboxStatus
    nonisolated struct L: Decodable { let currentIndex: Int?; let playing: Bool?; let gain: Double?; let position: Int?
        var status: JukeboxStatus { .init(currentIndex: currentIndex, playing: playing, gain: gain, position: position) } }
    let jukeboxStatus: JukeboxStatus?
    let jukeboxPlaylist: L?
}
private nonisolated struct P_Bookmarks: Decodable {
    nonisolated struct Entry: Decodable { let id: String }
    nonisolated struct B: Decodable { let position: Int; let entry: Entry? }
    nonisolated struct L: Decodable { let bookmark: [B]? }
    let bookmarks: L?
}

final class SubsonicClient {
    let server: Server
    private var urlIndex = 0 // last-known-good mirror (see get's failover)
    var session: URLSession = Net.session // injectable for tests (stub URLProtocol)
    init(_ server: Server) { self.server = server }
    private var bases: [String] { server.allURLs }
    /// Mirrors in try order: last-known-good first (Navidrome's native API rides the same failover).
    var basesInOrder: [String] { bases.indices.map { bases[(urlIndex + $0) % bases.count] } }
    /// Network path changed (wifi ↔ cellular, VPN): the primary may be reachable again — go back to it.
    func resetMirror() { urlIndex = 0 }

    private func baseItems() -> [URLQueryItem] {
        let common: [URLQueryItem] = [.init(name: "v", value: "1.16.1"), .init(name: "c", value: "Armpit"), .init(name: "f", value: "json")]
        // apiKey replaces u/t/s entirely — OpenSubsonic rejects a request carrying both (error 43)
        if let k = server.apiKey, !k.isEmpty { return [.init(name: "apiKey", value: k)] + common }
        return [.init(name: "u", value: server.username), .init(name: "t", value: server.token),
                .init(name: "s", value: server.salt)] + common
    }

    func url(_ method: String, _ params: [URLQueryItem] = []) -> URL? {
        url(method, params, base: bases[urlIndex % bases.count])
    }

    private func url(_ method: String, _ params: [URLQueryItem], base: String) -> URL? {
        var comp = URLComponents(string: base + "/rest/" + method)
        comp?.percentEncodedQuery = query(params)
        return comp?.url
    }
    /// Encoded query (auth + params). URLComponents leaves '+' and ';' literal: servers form-decode
    /// '+' as a space ("C++", a genre "+44") and Go's net/url drops a whole param at a ';'.
    func query(_ params: [URLQueryItem]) -> String? {
        var comp = URLComponents()
        comp.queryItems = baseItems() + params
        return comp.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: ";", with: "%3B")
    }

    /// A proxy/captive portal/login page answered instead of the server — distinct from a real
    /// Subsonic response whose payload shape surprised us.
    static let notSubsonic = SubsonicError.api(String(localized: "That address doesn't look like a Navidrome server — check the URL"))

    /// Transport errors raised before the request left the device: the server cannot have acted.
    /// Only these may send a NON-idempotent call to the next mirror (usually the same backend —
    /// after a timeout or a 502 it may well have created the playlist / counted the play already).
    static func isPreSend(_ e: URLError) -> Bool {
        [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet].contains(e.code)
    }

    /// `post`: long parameter lists (replacePlaylist, savePlayQueue) go as a form body when the
    /// server advertises OpenSubsonic formPost — as GETs they exceed proxy URL limits (414).
    /// `idempotent: false` for calls that must not run twice (create/add/scan/scrobble/jukebox):
    /// they fail over only on pre-send errors.
    private func get<T: Decodable & Sendable>(_ method: String, _ params: [URLQueryItem] = [], post: Bool = false, idempotent: Bool = true) async throws -> T {
        // Failover: try each mirror in order starting at the last-known-good one. A mirror is
        // skipped on transport errors, 5xx (incl. Cloudflare 52x) and non-Subsonic bodies (proxy
        // error pages). 4xx or a Subsonic error means the server itself answered — a mirror would
        // just repeat it. The winning index sticks, so subsequent requests AND constructed
        // stream/cover URLs use the reachable mirror.
        let form = post && serverExtensions.contains("formPost")
        var lastErr: Error = SubsonicError.badURL
        let start = urlIndex // a concurrent request moving urlIndex must not skew this loop's order
        for attempt in 0..<bases.count {
            let idx = (start + attempt) % bases.count
            var req: URLRequest
            if form {
                guard let u = URL(string: bases[idx] + "/rest/" + method) else { continue }
                req = URLRequest(url: u); req.httpMethod = "POST"
                req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                req.httpBody = query(params).map { Data($0.utf8) }
            } else {
                guard let u = url(method, params, base: bases[idx]) else { continue }
                req = URLRequest(url: u)
            }
            do {
                let (data, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                    if http.statusCode >= 500, idempotent { lastErr = SubsonicError.http(http.statusCode); continue }
                    throw SubsonicError.http(http.statusCode)
                }
                let top: Top<T>
                // decode off the main actor: a 500-album page or a big starred list is tens of ms
                // of JSON work that used to land on the UI thread (dropped frames while scrolling)
                do { top = try await Task.detached(priority: .userInitiated) { try JSONDecoder().decode(Top<T>.self, from: data) }.value } catch {
                    guard SubsonicClient.isSubsonicEnvelope(data) else {
                        if !idempotent { throw SubsonicClient.notSubsonic } // something got the request
                        lastErr = SubsonicClient.notSubsonic; continue
                    }
                    throw error // a real response with an unexpected payload: the server answered
                }
                guard top.r.status != "failed", let payload = top.r.payload else {
                    throw apiError(top.r.error, "Subsonic error")
                }
                urlIndex = idx
                return payload
            } catch let e as URLError {
                if e.code == .cancelled { throw e } // task cancellation, not a dead mirror
                if !idempotent, !SubsonicClient.isPreSend(e) { throw e } // may have reached the server
                lastErr = e
            }
        }
        throw lastErr
    }
    /// A revoked/wrong API key must say so — 44 is "invalid API key"; 40 (wrong credentials) can
    /// only mean the key too while one is set. No silent u/t/s fallback: the user removes or
    /// replaces the key in the server sheet.
    static let keyRejected = SubsonicError.api(String(localized: "API key rejected — edit the server"))
    private func apiError(_ e: SubErr?, _ fallback: String) -> SubsonicError {
        let keyed = server.apiKey.map { !$0.isEmpty } ?? false
        if let c = e?.code, c == 44 || (c == 40 && keyed) { return SubsonicClient.keyRejected }
        if e?.code == 40 { return SubsonicError.api(String(localized: "Wrong username or password.")) }
        return SubsonicError.api(e?.message ?? fallback)
    }
    static func isSubsonicEnvelope(_ data: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["subsonic-response"] != nil
    }

    private func void(_ method: String, _ params: [URLQueryItem] = [], post: Bool = false, idempotent: Bool = true) async throws {
        let _: BareOK = try await get(method, params, post: post, idempotent: idempotent)
    }
    private nonisolated struct BareOK: Decodable {}

    func ping() async throws { let _: BareOK = try await get("ping") }

    func getAlbumList2(_ type: String = "alphabeticalByName", size: Int = 50, offset: Int = 0, genre: String? = nil) async throws -> [AlbumDTO] {
        var p: [URLQueryItem] = [.init(name: "type", value: type), .init(name: "size", value: "\(size)"), .init(name: "offset", value: "\(offset)")]
        if let genre { p.append(.init(name: "genre", value: genre)) }
        let r: P_AlbumList2 = try await get("getAlbumList2", p)
        return r.albumList2?.album ?? []
    }

    func getSongsByGenre(_ genre: String, count: Int = 50, offset: Int = 0) async throws -> [SongDTO] {
        let r: P_SongsByGenre = try await get("getSongsByGenre", [.init(name: "genre", value: genre), .init(name: "count", value: "\(count)"), .init(name: "offset", value: "\(offset)")])
        return r.songsByGenre?.song ?? []
    }

    func getRandomSongs(_ size: Int = 50) async throws -> [SongDTO] {
        let r: P_RandomSongs = try await get("getRandomSongs", [.init(name: "size", value: "\(size)")])
        return r.randomSongs?.song ?? []
    }

    func getSimilarSongs2(_ id: String, count: Int = 20) async throws -> [SongDTO] {
        let r: P_Similar = try await get("getSimilarSongs2", [.init(name: "id", value: id), .init(name: "count", value: "\(count)")])
        return r.similarSongs2?.song ?? []
    }

    /// sonicSimilarity extension: audio-fingerprint neighbours of a track. Plugin-gated on the
    /// server — with no provider both endpoints answer a bare 404 (no Subsonic envelope), which
    /// `get` surfaces as .http(404). Callers gate on the advertised extension and ignore failures.
    func getSonicSimilarTracks(_ id: String, count: Int = 30) async throws -> [SongDTO] {
        let r: P_SonicMatch = try await get("getSonicSimilarTracks", [.init(name: "id", value: id), .init(name: "count", value: "\(count)")])
        return (r.sonicMatch ?? []).compactMap(\.entry)
    }

    func getStarred2() async throws -> (album: [AlbumDTO], song: [SongDTO], artist: [ArtistDTO]) {
        let r: StarredResult = try await get("getStarred2")
        return (r.starred2?.album ?? [], r.starred2?.song ?? [], r.starred2?.artist ?? [])
    }

    func getAlbum(_ id: String) async throws -> AlbumDTO {
        let r: P_Album = try await get("getAlbum", [.init(name: "id", value: id)])
        return r.album
    }

    func getArtists() async throws -> [ArtistDTO] {
        let r: ArtistsResult = try await get("getArtists")
        return (r.artists?.index ?? []).flatMap { $0.artist ?? [] }
    }

    func getArtist(_ id: String) async throws -> ArtistDetail.L {
        let r: ArtistDetail = try await get("getArtist", [.init(name: "id", value: id)])
        return r.artist
    }

    func getArtistInfo2(_ id: String) async throws -> ArtistInfoDTO {
        let r: P_ArtistInfo = try await get("getArtistInfo2", [.init(name: "id", value: id)])
        return r.artistInfo2
    }

    func getAlbumInfo2(_ id: String) async throws -> AlbumInfoDTO {
        let r: P_AlbumInfo = try await get("getAlbumInfo2", [.init(name: "id", value: id)])
        return r.albumInfo
    }

    /// The artist NAME breaks on renames, duplicates and multi-artist tracks — send the id too when
    /// the server advertises topSongsByArtistId (it then prefers it).
    func getTopSongs(_ artist: String, id: String? = nil, count: Int = 5) async throws -> [SongDTO] {
        var p: [URLQueryItem] = [.init(name: "artist", value: artist), .init(name: "count", value: "\(count)")]
        if let id, serverExtensions.contains("topSongsByArtistId") { p.append(.init(name: "id", value: id)) }
        let r: P_TopSongs = try await get("getTopSongs", p)
        return r.topSongs?.song ?? []
    }

    func search3(_ query: String, artistCount: Int = 10, albumCount: Int = 10,
                 songCount: Int = 20, songOffset: Int = 0) async throws -> (artist: [ArtistDTO], album: [AlbumDTO], song: [SongDTO]) {
        // paging past page 1 asks for songs only — artists/albums were fetched with the first page
        let more = songOffset > 0
        let p: [URLQueryItem] = [.init(name: "query", value: query),
                                 .init(name: "artistCount", value: more ? "0" : "\(artistCount)"),
                                 .init(name: "albumCount", value: more ? "0" : "\(albumCount)"),
                                 .init(name: "songCount", value: "\(songCount)"),
                                 .init(name: "songOffset", value: "\(songOffset)")]
        let r: SearchResult = try await get("search3", p)
        return (r.searchResult3?.artist ?? [], r.searchResult3?.album ?? [], r.searchResult3?.song ?? [])
    }

    func getGenres() async throws -> [GenreDTO] {
        let r: P_Genres = try await get("getGenres"); return r.genres?.genre ?? []
    }

    func getPlaylists() async throws -> [PlaylistDTO] {
        let r: P_Playlists = try await get("getPlaylists"); return r.playlists?.playlist ?? []
    }

    func getPlaylist(_ id: String) async throws -> PlaylistDTO {
        let r: P_Playlist = try await get("getPlaylist", [.init(name: "id", value: id)]); return r.playlist
    }

    func createPlaylist(_ name: String) async throws -> PlaylistDTO {
        let r: P_CreatePlaylist = try await get("createPlaylist", [.init(name: "name", value: name)], idempotent: false); return r.playlist
    }

    /// createPlaylist with playlistId REPLACES the playlist's content wholesale — one call, no
    /// index bookkeeping. Used to keep materialized smart playlists in sync on the server.
    func replacePlaylist(playlistId: String, songIds: [String]) async throws {
        var p: [URLQueryItem] = [.init(name: "playlistId", value: playlistId)]
        for id in songIds { p.append(.init(name: "songId", value: id)) }
        let _: P_CreatePlaylist = try await get("createPlaylist", p, post: true)
    }

    func deletePlaylist(_ id: String) async throws { try await void("deletePlaylist", [.init(name: "id", value: id)]) }

    func updatePlaylist(playlistId: String, name: String? = nil, songIdToAdd: [String] = [], songIndexToRemove: [Int] = []) async throws {
        var p: [URLQueryItem] = [.init(name: "playlistId", value: playlistId)]
        if let name { p.append(.init(name: "name", value: name)) }
        for id in songIdToAdd { p.append(.init(name: "songIdToAdd", value: id)) }
        for idx in songIndexToRemove { p.append(.init(name: "songIndexToRemove", value: "\(idx)")) }
        try await void("updatePlaylist", p, idempotent: false) // add/remove-by-index twice = wrong list
    }

    func star(_ id: String, type: String) async throws {
        let key = type == "song" ? "id" : type == "album" ? "albumId" : "artistId"
        try await void("star", [.init(name: key, value: id)])
    }
    func unstar(_ id: String, type: String) async throws {
        let key = type == "song" ? "id" : type == "album" ? "albumId" : "artistId"
        try await void("unstar", [.init(name: key, value: id)])
    }
    func setRating(_ id: String, rating: Int) async throws {
        try await void("setRating", [.init(name: "id", value: id), .init(name: "rating", value: "\(rating)")])
    }

    func getInternetRadioStations() async throws -> [RadioStationDTO] {
        let r: P_Radio = try await get("getInternetRadioStations"); return r.internetRadioStations?.internetRadioStation ?? []
    }

    // station management is adminOnly on Navidrome (gate the UI on AppModel.isAdmin)
    func createInternetRadioStation(name: String, streamUrl: String, homepageUrl: String? = nil) async throws {
        var p: [URLQueryItem] = [.init(name: "name", value: name), .init(name: "streamUrl", value: streamUrl)]
        if let homepageUrl, !homepageUrl.isEmpty { p.append(.init(name: "homepageUrl", value: homepageUrl)) }
        try await void("createInternetRadioStation", p, idempotent: false)
    }
    func updateInternetRadioStation(id: String, name: String, streamUrl: String, homepageUrl: String? = nil) async throws {
        var p: [URLQueryItem] = [.init(name: "id", value: id), .init(name: "name", value: name), .init(name: "streamUrl", value: streamUrl)]
        if let homepageUrl, !homepageUrl.isEmpty { p.append(.init(name: "homepageUrl", value: homepageUrl)) }
        try await void("updateInternetRadioStation", p)
    }
    func deleteInternetRadioStation(_ id: String) async throws {
        try await void("deleteInternetRadioStation", [.init(name: "id", value: id)])
    }

    // MARK: server capabilities + admin
    func getOpenSubsonicExtensions() async throws -> [String: [Int]] {
        let r: P_OSExt = try await get("getOpenSubsonicExtensions")
        return Dictionary((r.openSubsonicExtensions ?? []).map { ($0.name, $0.versions ?? [1]) }, uniquingKeysWith: { a, _ in a })
    }
    /// This account's roles — share/download UI is a lie without them (and 501s on some servers).
    func getUser(_ username: String? = nil) async throws -> UserDTO {
        let r: P_User = try await get("getUser", [.init(name: "username", value: username ?? server.username)])
        return r.user
    }
    func getScanStatus() async throws -> (scanning: Bool, count: Int) {
        let r: P_ScanStatus = try await get("getScanStatus")
        return (r.scanStatus?.scanning ?? false, r.scanStatus?.count ?? 0)
    }
    func startScan() async throws -> (scanning: Bool, count: Int) {
        let r: P_ScanStatus = try await get("startScan", idempotent: false)
        return (r.scanStatus?.scanning ?? true, r.scanStatus?.count ?? 0)
    }

    // MARK: cross-device play queue
    func getPlayQueue() async throws -> (songs: [SongDTO], current: String?, positionMs: Int) {
        let r: P_PlayQueue = try await get("getPlayQueue")
        return (r.playQueue?.entry ?? [], r.playQueue?.current, r.playQueue?.position ?? 0)
    }
    func savePlayQueue(_ ids: [String], current: String?, positionMs: Int) async throws {
        var p = ids.map { URLQueryItem(name: "id", value: $0) }
        if let current { p.append(.init(name: "current", value: current)) }
        p.append(.init(name: "position", value: "\(positionMs)"))
        try await void("savePlayQueue", p, post: true)
    }

    // MARK: jukebox (server-side playback — the audio comes out of the SERVER's sound card)
    /// One call for every action (get/status/set/start/stop/skip/add/clear/setGain): the endpoint is
    /// a single method with one `action` param, so nine wrappers would be nine names for one URL.
    /// Servers without a jukebox answer an API error / 501 — callers ignore it.
    @discardableResult
    func jukeboxControl(_ action: String, index: Int? = nil, offset: Int? = nil,
                        ids: [String] = [], gain: Double? = nil) async throws -> JukeboxStatus {
        var p: [URLQueryItem] = [.init(name: "action", value: action)]
        if let index { p.append(.init(name: "index", value: "\(index)")) }
        if let offset { p.append(.init(name: "offset", value: "\(offset)")) }
        if let gain { p.append(.init(name: "gain", value: "\(gain)")) }
        for id in ids { p.append(.init(name: "id", value: id)) }
        let r: P_Jukebox = try await get("jukeboxControl", p, idempotent: action == "get" || action == "status")
        return r.jukeboxStatus ?? r.jukeboxPlaylist?.status ?? JukeboxStatus()
    }

    func getPodcasts(id: String? = nil) async throws -> [PodcastChannelDTO] {
        var p: [URLQueryItem] = [.init(name: "includeEpisodes", value: "true")]
        if let id { p.append(.init(name: "id", value: id)) }
        let r: P_Podcasts = try await get("getPodcasts", p); return r.podcasts?.channel ?? []
    }

    func scrobble(_ id: String, submission: Bool = true) async throws {
        try await void("scrobble", [.init(name: "id", value: id), .init(name: "submission", value: submission ? "true" : "false")],
                       idempotent: !submission) // a submission counts a play
    }

    /// playbackReport extension — the live playback TIMELINE (starting/playing/paused/stopped),
    /// a channel of its own beside /rest/scrobble. ignoreScrobble=true because this client still
    /// submits its own scrobbles: without it the server would count every play twice.
    func reportPlayback(_ id: String, positionMs: Int, state: String, rate: Double) async throws {
        try await void("reportPlayback", [
            .init(name: "mediaId", value: id), .init(name: "mediaType", value: "song"),
            .init(name: "positionMs", value: "\(max(0, positionMs))"), .init(name: "state", value: state),
            .init(name: "playbackRate", value: "\(rate)"), .init(name: "ignoreScrobble", value: "true")])
    }

    // MARK: server-managed transcoding (OpenSubsonic transcoding extension)
    /// getTranscodeDecision is POST-only (a GET answers HTTP 405): the query carries auth, the JSON
    /// body declares what this client can play. No mirror failover — a decision that doesn't come
    /// back just falls back to the plain /rest/stream path.
    func getTranscodeDecision(_ id: String, maxBps: Int) async throws -> TranscodeDecision {
        guard let u = url("getTranscodeDecision", [.init(name: "mediaId", value: id), .init(name: "mediaType", value: "song")]) else { throw SubsonicError.badURL }
        // direct-play list = what AudioStreaming decodes natively. One transcoding profile, mp3:
        // the user's "server" profile means "server decides" and Navidrome's own target is mp3
        // anyway (it deliberately strips AAC transcoding profiles from client lists).
        var body: [String: Any] = [
            "name": "Armpit", "platform": "iOS",
            "directPlayProfiles": [["containers": ["mp3", "aac", "m4a", "flac", "wav", "ogg", "opus"],
                                    "audioCodecs": ["mp3", "aac", "alac", "flac", "pcm", "vorbis", "opus"],
                                    "protocols": ["http"], "maxAudioChannels": 2]],
            "transcodingProfiles": [["container": "mp3", "audioCodec": "mp3", "protocol": "http", "maxAudioChannels": 2]]]
        if maxBps > 0 { body["maxAudioBitrate"] = maxBps; body["maxTranscodingAudioBitrate"] = maxBps }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw SubsonicError.http(h.statusCode) }
        let top = try JSONDecoder().decode(Top<P_TranscodeDecision>.self, from: data)
        guard let d = top.r.payload?.transcodeDecision else { throw apiError(top.r.error, "No transcode decision") }
        return d
    }
    /// Stream for a decision. `offset` is the extension's NATIVE seek (seconds) — no timeOffset hack.
    func transcodeStreamURL(_ id: String, params: String, offset: Int? = nil) -> URL? {
        var p: [URLQueryItem] = [.init(name: "mediaId", value: id), .init(name: "mediaType", value: "song"),
                                 .init(name: "transcodeParams", value: params)]
        if let offset, offset > 0 { p.append(.init(name: "offset", value: "\(offset)")) }
        return url("getTranscodeStream", p)
    }

    func getLyrics(_ artist: String, _ title: String) async throws -> [String] {
        let r: P_Lyrics = try await get("getLyrics", [.init(name: "artist", value: artist), .init(name: "title", value: title)])
        let v = r.lyrics?.value ?? ""
        return v.isEmpty ? [] : v.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// songLyrics v1 gives line timing; v2 adds `enhanced=true` → cueLine[]/cue[] word-level karaoke
    /// timings (and the non-main layers, which we drop).
    func getLyricsBySongId(_ id: String) async throws -> (synced: Bool, lines: [(time: Int, text: String, cues: [LyricCue])]) {
        var p: [URLQueryItem] = [.init(name: "id", value: id)]
        if serverExtVersions["songLyrics"]?.contains(2) == true { p.append(.init(name: "enhanced", value: "true")) }
        let r: P_LyricsList = try await get("getLyricsBySongId", p)
        // enhanced also returns translation / backing-vocal layers.
        // ponytail: only the main layer is rendered — no layer picker (kind is absent on v1).
        let list = (r.lyricsList?.structuredLyrics ?? []).filter { $0.kind == nil || $0.kind == "main" }
        guard let pick = list.first(where: { $0.synced == true }) ?? list.first else { return (false, []) }
        if let cued = pick.cueLine, !cued.isEmpty {
            // a duet emits ONE cueLine per agent per line, each carrying only that voice's words.
            // ponytail: render the main voice only — otherwise every line shows up twice.
            let main = pick.agents?.first { $0.role == "main" }?.id
            let mine = cued.filter { main == nil || $0.agentId == nil || $0.agentId == main }
            return (true, (mine.isEmpty ? cued : mine).map { ($0.start ?? -1, $0.value ?? "", $0.cue ?? []) })
        }
        guard let lines = pick.line, !lines.isEmpty else { return (false, []) }
        // some servers omit the `synced` flag but still provide per-line timestamps → treat as synced
        let hasTimes = lines.contains { ($0.start ?? -1) >= 0 }
        return (pick.synced ?? hasTimes, lines.map { ($0.start ?? -1, $0.value, []) })
    }

    func getNowPlaying() async throws -> [NowPlayingEntry] {
        let r: NowPlayingResult = try await get("getNowPlaying"); return r.nowPlaying?.entry ?? []
    }

    func getShares() async throws -> [ShareEntry] {
        let r: P_Shares = try await get("getShares"); return r.shares?.share ?? []
    }

    /// Create a public share for a song/album/playlist id and return its URL. `expires` is sent as
    /// the Subsonic epoch-MILLISECONDS the share dies at (nil = never).
    func createShare(_ id: String, description: String? = nil, expires: Date? = nil) async throws -> String? {
        let r: P_Shares = try await get("createShare", [.init(name: "id", value: id)] + shareOpts(description, expires), idempotent: false)
        return r.shares?.share?.first?.url
    }
    /// Edit an existing share. `description` nil leaves the text alone, "" clears it; `expires` nil
    /// leaves the expiry alone, epoch 0 removes it ("never").
    func updateShare(_ id: String, description: String? = nil, expires: Date? = nil) async throws {
        try await void("updateShare", [.init(name: "id", value: id)] + shareOpts(description, expires))
    }
    private func shareOpts(_ description: String?, _ expires: Date?) -> [URLQueryItem] {
        var p: [URLQueryItem] = []
        if let description { p.append(.init(name: "description", value: description)) }
        // "never" is expires=0 — omitting the param would keep whatever expiry the share already has
        if let expires { p.append(.init(name: "expires", value: "\(Int(expires.timeIntervalSince1970 * 1000))")) }
        return p
    }

    func deleteShare(_ id: String) async throws { try await void("deleteShare", [.init(name: "id", value: id)]) }

    // MARK: bookmarks (episode resume positions, cross-device)
    func getBookmarks() async throws -> [(id: String, positionMs: Int)] {
        let r: P_Bookmarks = try await get("getBookmarks")
        return (r.bookmarks?.bookmark ?? []).compactMap { b in b.entry.map { ($0.id, b.position) } }
    }
    func createBookmark(_ id: String, positionMs: Int) async throws {
        try await void("createBookmark", [.init(name: "id", value: id), .init(name: "position", value: "\(positionMs)")])
    }
    func deleteBookmark(_ id: String) async throws { try await void("deleteBookmark", [.init(name: "id", value: id)]) }

    /// `estimate` only for playback (player uses Content-Length for duration/seek). On cold
    /// transcodes Navidrome's estimated Content-Length overshoots the real size and the short
    /// body fails URLSession download tasks with -1005 — downloads must pass false, which makes
    /// the server use chunked encoding that completes cleanly.
    func streamURL(_ id: String, format: String? = nil, maxBitRate: Int? = nil, estimate: Bool = true) -> URL? {
        var p: [URLQueryItem] = [.init(name: "id", value: id)]
        if let format { p.append(.init(name: "format", value: format)) }
        if let maxBitRate { p.append(.init(name: "maxBitRate", value: "\(maxBitRate)")) }
        if estimate { p.append(.init(name: "estimateContentLength", value: "true")) }
        return url("stream", p)
    }

    /// The untouched original file (no transcode, no estimated Content-Length) — what an
    /// "original quality" offline copy actually means. Needs downloadRole.
    func downloadURL(_ id: String) -> URL? { url("download", [.init(name: "id", value: id)]) }

    /// A user's avatar (binary/redirect endpoint, never a Subsonic envelope). Navidrome has no
    /// per-user avatar storage: this is a Gravatar redirect or the bundled placeholder.
    func avatarURL(_ username: String) -> URL? { url("getAvatar", [.init(name: "username", value: username)]) }

    func coverArtURL(_ id: String, size: Int? = nil) -> URL? {
        var p: [URLQueryItem] = [.init(name: "id", value: id)]
        if let size { p.append(.init(name: "size", value: "\(size)")) }
        return url("getCoverArt", p)
    }
}

// ponytail: global active client (single-server app); language mode 5, no strict-concurrency guard.
var activeClient: SubsonicClient?
/// getOpenSubsonicExtensions names advertised by the active server; empty = not probed yet, or a
/// classic server that has none. A global beside activeClient, not AppModel state: this file also
/// compiles into the TV/Watch/TopShelf targets, which have no AppModel.
var serverExtensions: Set<String> = []
/// Same list with the advertised version numbers — a name alone can't tell songLyrics v1 from v2.
var serverExtVersions: [String: [Int]] = [:]
func setActiveClient(_ server: Server) { activeClient = SubsonicClient(server); serverExtensions = []; serverExtVersions = [:] }
func getClient() throws -> SubsonicClient {
    guard let c = activeClient else { throw SubsonicError.noServer }
    return c
}
/// Safe avatar URL — nil if no server / no username.
func avatarURL(_ username: String?) -> URL? {
    guard let username, !username.isEmpty, let c = activeClient else { return nil }
    return c.avatarURL(username)
}
/// Safe cover-art URL — nil if no server / no id.
func coverArtURL(_ id: String?, _ size: Int? = nil) -> URL? {
    guard let id, let c = activeClient else { return nil }
    return c.coverArtURL(id, size: size)
}

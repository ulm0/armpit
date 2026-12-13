import Foundation

// Normalized view models the UI consumes (port of src/api/data.ts U* types + store QTrack/OfflineItem
// + lib SmartList/UserList). `color` is a hex swatch fallback.

struct UTrack: Identifiable, Hashable {
    var id: String
    var n: Int
    var title: String
    var dur: String
    var sec: Int
    var star: Bool
    var color: String
    var coverArt: String?
    var artist: String
    var albumId: String?
    var artistId: String?
    var fmt: String?
    var bitRate: Int?
    var sampleRate: Int?
    var rgDb: Double?
    var plays: String = ""
    var rating: Int = 0 // server userRating (0 = unrated)
    var created: String = "" // date added (ISO) — playlist sort
    var played: String = ""  // last played (ISO, "" = never) — playlist sort
    var artists: [ArtistRefDTO] = [] // OpenSubsonic credits — every one of them is tappable
    var explicit = false
}

struct QTrack: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var artist: String
    var sec: Int
    var dur: String
    var color: String
    var coverArt: String?
    var star: Bool
    var albumId: String?
    var artistId: String?
    var fmt: String?
    var bitRate: Int?
    var sampleRate: Int?
    var rgDb: Double?
    var rating: Int = 0 // server userRating (0 = unrated)
    var artists: [ArtistRefDTO] = [] // OpenSubsonic credits — every one of them is tappable
    var explicit = false
}

struct OfflineItem: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var artist: String
    var sec: Int
    var coverArt: String?
    var color: String
    var path: String
    var size: Int
    var fmt: String?
    var bitRate: Int?
    var sampleRate: Int?
    var rgDb: Double?
    var serverId: String? = nil // which server it came from; nil = pre-multi-server download

    /// Visible/playable for this server? Legacy untagged items always are — hiding a user's
    /// existing downloads on upgrade is not acceptable.
    func belongs(to serverId: String?) -> Bool { self.serverId == nil || self.serverId == serverId }
}

// Tolerant decoding for the persisted queue/downloads: the synthesized init requires EVERY key, even
// ones with a default — a record from an older build (no rating/artists/explicit/serverId) failed
// to decode, and with it the whole restored queue or download index.
extension QTrack {
    private enum K: String, CodingKey { case id, title, artist, sec, dur, color, coverArt, star, albumId, artistId, fmt, bitRate, sampleRate, rgDb, rating, artists, explicit }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        func o<T: Decodable>(_ k: K) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        id = try c.decode(String.self, forKey: .id) // the one field nothing works without
        title = o(.title) ?? ""; artist = o(.artist) ?? ""; sec = o(.sec) ?? 0; dur = o(.dur) ?? Armpit.fmt(sec)
        color = o(.color) ?? "#161514"; coverArt = o(.coverArt); star = o(.star) ?? false
        albumId = o(.albumId); artistId = o(.artistId); self.fmt = o(.fmt); bitRate = o(.bitRate)
        sampleRate = o(.sampleRate); rgDb = o(.rgDb); rating = o(.rating) ?? 0
        artists = o(.artists) ?? []; explicit = o(.explicit) ?? false
    }
}
extension OfflineItem {
    private enum K: String, CodingKey { case id, title, artist, sec, coverArt, color, path, size, fmt, bitRate, sampleRate, rgDb, serverId }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        func o<T: Decodable>(_ k: K) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        id = try c.decode(String.self, forKey: .id); path = try c.decode(String.self, forKey: .path)
        title = o(.title) ?? ""; artist = o(.artist) ?? ""; sec = o(.sec) ?? 0; coverArt = o(.coverArt)
        color = o(.color) ?? "#161514"; size = o(.size) ?? 0; fmt = o(.fmt); bitRate = o(.bitRate)
        sampleRate = o(.sampleRate); rgDb = o(.rgDb); serverId = o(.serverId)
    }
}
/// Decodes what it can: a bad element is skipped, not fatal for its siblings.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct UAlbum: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var year: String
    var genre: String?
    var starred: Bool
    var songs: Int
    var color: String
    var coverArt: String?
}

struct UArtist: Identifiable, Hashable {
    var id: String
    var name: String
    var albums: Int
    var songs: Int
    var color: String
    var coverArt: String?
}

struct UGenre: Identifiable, Hashable { var name: String; var count: Int; var id: String { name } }

struct URadio: Identifiable, Hashable {
    var id: String; var name: String; var genre: String; var kbps: Int; var sub: String; var streamUrl: String?
    var homeUrl: String? = nil // raw homePageUrl — `sub`/`genre` carry display fallbacks, not the field value
}

struct UPodcast: Identifiable, Hashable {
    var id: String; var title: String; var author: String; var eps: Int; var color: String; var coverArt: String?; var desc: String
}

struct UEpisode: Identifiable, Hashable {
    var id: String; var title: String; var date: String; var dur: String; var played: Bool; var dl: Bool; var streamId: String?
}

struct UPlaylist: Identifiable, Hashable {
    var id: String
    var name: String
    var count: Int
    var dur: String
    var color: String
    var coverArt: String?
    var smart: Bool
    var tag: String?
    var rule: String?
    var kind: String?
    var value: String?
}

// client-side smart/manual lists stored in AppModel.createdLists
struct SmartList: Hashable, Codable {
    var tag: String
    var name: String
    var rule: String
    var count: Int
    var kind: SmartKind?
    var value: String?
    var serverId: String?   // id of the server-side playlist (materialized copy, or native)
    var native: Bool?       // true = real Navidrome smart playlist (server evaluates the rules)
}

struct UserList: Hashable, Codable {
    var name: String
    var count: Int
    var dur: String
    var art: String
}

// tagged union for createdLists (smart vs manual).
// Codable as the RN flat shape ({smart, tag, name, rule, count, kind, value} / {smart, name, art, count, dur})
// so an existing iCloud/AsyncStorage record decodes without migration (C1/FR-029).
enum CreatedList: Hashable {
    case smart(SmartList)
    case manual(UserList)
}
extension CreatedList: Codable {
    private enum K: String, CodingKey { case smart, tag, name, rule, count, kind, value, art, dur, serverId, native }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        let isSmart = (try? c.decode(Bool.self, forKey: .smart)) ?? false
        let name = (try? c.decode(String.self, forKey: .name)) ?? ""
        let count = (try? c.decode(Int.self, forKey: .count)) ?? 0
        if isSmart {
            self = .smart(SmartList(tag: (try? c.decode(String.self, forKey: .tag)) ?? "✸", name: name,
                                    rule: (try? c.decode(String.self, forKey: .rule)) ?? "", count: count,
                                    kind: try? c.decode(SmartKind.self, forKey: .kind), value: try? c.decode(String.self, forKey: .value),
                                    serverId: try? c.decode(String.self, forKey: .serverId), native: try? c.decode(Bool.self, forKey: .native)))
        } else {
            self = .manual(UserList(name: name, count: count, dur: (try? c.decode(String.self, forKey: .dur)) ?? "0m", art: (try? c.decode(String.self, forKey: .art)) ?? "al1"))
        }
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self)
        switch self {
        case .smart(let s):
            try c.encode(true, forKey: .smart); try c.encode(s.tag, forKey: .tag); try c.encode(s.name, forKey: .name)
            try c.encode(s.rule, forKey: .rule); try c.encode(s.count, forKey: .count)
            try c.encodeIfPresent(s.kind, forKey: .kind); try c.encodeIfPresent(s.value, forKey: .value)
            try c.encodeIfPresent(s.serverId, forKey: .serverId)
            try c.encodeIfPresent(s.native, forKey: .native)
        case .manual(let u):
            try c.encode(false, forKey: .smart); try c.encode(u.name, forKey: .name); try c.encode(u.count, forKey: .count)
            try c.encode(u.dur, forKey: .dur); try c.encode(u.art, forKey: .art)
        }
    }
}

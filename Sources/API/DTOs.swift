import Foundation

// Subsonic wire types (Codable). Port of src/api/types.ts. Only fields the app reads.
// `starred` is a date string when present → treated as a bool by callers.

nonisolated struct Server: Codable, Equatable {
    var id: String
    var name: String
    var url: String
    var username: String
    var token: String
    var salt: String
    /// failover mirrors, primary first — nil on old records/peers (they decode unchanged)
    var urls: [String]? = nil
    /// trust this server's self-signed cert. Per server: one global flag trusted every server's
    /// hosts or none. nil = record from before the move — resolve with `trusting(legacy:)`.
    var selfSigned: Bool? = nil
    /// OpenSubsonic apiKeyAuthentication key (user-pasted, verified at save). When present every
    /// request authenticates with it instead of u/t/s — the URL then carries no password-equivalent.
    /// A credential: Keychain + E2E channels only, stripped like token/salt (Credentials.sanitized).
    var apiKey: String? = nil

    var allURLs: [String] { (urls?.isEmpty == false) ? urls! : [url] }
    /// Migration: an old record (no per-server flag) takes the old global setting.
    func trusting(legacy: Bool) -> Server {
        guard selfSigned == nil else { return self }
        var s = self; s.selfSigned = legacy; return s
    }
}

nonisolated struct ReplayGainDTO: Codable { var trackGain: Double?; var albumGain: Double? }

/// OpenSubsonic artist credit (artists[]/albumArtists[]) — doubles as the view-model type so a
/// credited artist stays tappable all the way to the UI.
nonisolated struct ArtistRefDTO: Codable, Hashable { var id: String; var name: String }

nonisolated struct ArtistDTO: Codable {
    var id: String
    var name: String
    var albumCount: Int?
    var coverArt: String?
    var artistImageUrl: String?
    var starred: String?
    var songCount: Int?
}

struct AlbumDTO: nonisolated Codable {
    var id: String
    var name: String
    var artist: String?
    var artistId: String?
    var coverArt: String?
    var year: Int?
    var genre: String?
    var songCount: Int?
    var playCount: Int?
    var duration: Int?
    var starred: String?
    @LossyList var song: [SongDTO]?
    // OpenSubsonic (Navidrome ≥0.55): multi-artist credits + explicit flag
    @LossyList var artists: [ArtistRefDTO]?
    var displayArtist: String?
    var explicitStatus: String?   // "explicit" | "clean"
}

struct SongDTO: nonisolated Codable {
    var id: String
    var title: String
    var artist: String?
    var artistId: String?
    var album: String?
    var albumId: String?
    var coverArt: String?
    var duration: Int?
    var track: Int?
    var genre: String?
    var starred: String?
    var userRating: Int?
    var suffix: String?
    var bitRate: Int?
    var samplingRate: Int?
    var playCount: Int?
    var created: String?    // date added to the library (ISO — lexicographic order works)
    var played: String?     // last played (OpenSubsonic; absent on classic servers / never played)
    var replayGain: ReplayGainDTO?
    // OpenSubsonic (Navidrome ≥0.55): multi-artist credits + explicit flag
    @LossyList var artists: [ArtistRefDTO]?
    var displayArtist: String?
    var explicitStatus: String?   // "explicit" | "clean"
}

nonisolated struct GenreDTO: Codable { var value: String; var songCount: Int?; var albumCount: Int? }

struct PlaylistDTO: nonisolated Codable {
    var id: String
    var name: String
    var songCount: Int?
    var duration: Int?
    var coverArt: String?
    var owner: String?
    @LossyList var entry: [SongDTO]?
}

nonisolated struct RadioStationDTO: Codable { var id: String; var name: String; var streamUrl: String; var homePageUrl: String? }

nonisolated struct PodcastEpisodeDTO: Codable {
    var id: String
    var title: String? // feeds ship untitled episodes — one of them failed the whole channel
    var description: String?
    var publishDate: String?
    var duration: Int?
    var coverArt: String?
    var streamId: String?
    var status: String?
}

struct PodcastChannelDTO: nonisolated Codable {
    var id: String
    var title: String? // newly-added channels can be titleless; non-optional would fail the whole list decode
    var url: String?
    var coverArt: String?
    var description: String?
    @LossyList var episode: [PodcastEpisodeDTO]?
}

struct ArtistInfoDTO: nonisolated Codable {
    var biography: String?
    var smallImageUrl: String?
    var mediumImageUrl: String?
    var largeImageUrl: String?
    @LossyList var similarArtist: [ArtistDTO]?
}

nonisolated struct AlbumInfoDTO: Codable {
    var notes: String?
    var lastFmUrl: String?
}

/// getUser roles — share/download/admin affordances are gated on these.
nonisolated struct UserDTO: Codable {
    var username: String
    var adminRole: Bool?
    var downloadRole: Bool?
    var shareRole: Bool?
    var jukeboxRole: Bool?
}

nonisolated struct SubErr: Codable { var code: Int?; var message: String? }

/// A list from the server: one malformed element (a song without a title, an odd episode) is
/// skipped instead of failing the whole response — a page of 500 albums used to vanish over one.
/// A missing key still reads as nil. If NOTHING decodes (a schema change, numeric ids) the first
/// element's error is rethrown: "no albums" would hide it, and paging would silently stop.
@propertyWrapper nonisolated struct LossyList<E: Codable & Sendable>: Codable, Sendable {
    var wrappedValue: [E]?
    init(wrappedValue: [E]?) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws {
        if (try? decoder.singleValueContainer().decodeNil()) == true { wrappedValue = nil; return }
        var c = try decoder.unkeyedContainer(), out: [E] = [], firstError: Error?
        while !c.isAtEnd {
            let a = try c.decode(Attempt.self)
            if let e = a.value { out.append(e) } else if firstError == nil { firstError = a.error }
        }
        if out.isEmpty, let firstError { throw firstError }
        wrappedValue = out
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(wrappedValue) }
    /// always decodes (so the container advances past a bad element)
    private struct Attempt: Decodable {
        let value: E?, error: Error?
        init(from d: Decoder) throws {
            do { value = try E(from: d); error = nil } catch { value = nil; self.error = error }
        }
    }
}
nonisolated extension KeyedDecodingContainer {
    func decode<E>(_ t: LossyList<E>.Type, forKey key: Key) throws -> LossyList<E> {
        try decodeIfPresent(t, forKey: key) ?? LossyList(wrappedValue: nil)
    }
}

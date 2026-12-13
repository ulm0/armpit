import AppIntents
import Foundation

// Siri / Shortcuts support. In-app intents (no extension): they run in the app process, so
// Playback/DataStore are used directly. Everything here is MainActor by project default.

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case noServer, notFound
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noServer: "No server configured. Open Armpit and sign in first."
        case .notFound: "I couldn't find anything matching that in your library."
        }
    }
}

private func requireServer() throws {
    guard AppModel.shared.server != nil else { throw IntentError.noServer }
}

// MARK: - Play (search)

struct PlayMusicIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Music"
    static let description = IntentDescription("Search your music library and play the best match.")
    static let openAppWhenRun = false

    @Parameter(title: "Search") var search: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        AppBoot.ensure()
        try requireServer()
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { throw IntentError.notFound }
        let r = try await DataStore.search(q)
        let songs = r.songs.map(DataStore.toQ)
        let ql = q.lowercased()

        // artist → their top songs (fall back to their first album); nil when nothing playable
        func playArtist(_ artist: UArtist) async throws -> String? {
            var tracks = ((try? await getClient().getTopSongs(artist.name, id: artist.id, count: 20)) ?? [])
                .enumerated().map { DataStore.toQ(DataStore.mapTrack($1, $0)) }
            // try?: a failed artist lookup falls through to the song matches, not a failed intent
            if tracks.isEmpty, let alb = (try? await getClient().getArtist(artist.id))?.album?.first {
                tracks = try await DataStore.album(alb.id).tracks.map(DataStore.toQ)
            }
            guard !tracks.isEmpty else { return nil }
            Playback.shared.play(tracks, 0)
            return artist.name
        }
        // 1) exact artist name: "play Air" means the band, not a song that happens to be called Air
        if let a = r.artists.first(where: { $0.name.lowercased() == ql }), let name = try await playArtist(a) {
            return .result(dialog: IntentDialog("Playing \(name)."))
        }
        // 2) exact song title → that song, rest of the results as the queue
        if let i = songs.firstIndex(where: { $0.title.lowercased() == ql }) {
            Playback.shared.play(songs, i)
            return .result(dialog: IntentDialog("Playing \(songs[i].title) by \(songs[i].artist)."))
        }
        // 3) partial artist match
        if let a = r.artists.first(where: { $0.name.lowercased().contains(ql) }), let name = try await playArtist(a) {
            return .result(dialog: IntentDialog("Playing \(name)."))
        }
        // 4) first song result
        guard !songs.isEmpty else { throw IntentError.notFound }
        Playback.shared.play(songs, 0)
        return .result(dialog: IntentDialog("Playing \(songs[0].title) by \(songs[0].artist)."))
    }
}

// MARK: - Pause / Resume

struct PausePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Pause Playback"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        AppBoot.ensure()
        // Playback.pause(), not engine.pause(): it saves the episode bookmark
        if AppModel.shared.playing { Playback.shared.pause() }
        return .result()
    }
}

struct ResumePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Resume Playback"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult {
        AppBoot.ensure()
        // toggle() pauses when playing — only call it to resume (it also handles the
        // cold-restore and ended-player reload paths that a bare engine.resume() would miss)
        if !AppModel.shared.playing { Playback.shared.toggle() }
        return .result()
    }
}

// MARK: - Play a playlist / favorites

struct PlayPlaylistIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Playlist"
    static let description = IntentDescription("Play one of your playlists by name.")
    static let openAppWhenRun = false

    @Parameter(title: "Playlist") var name: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        AppBoot.ensure()
        try requireServer()
        let q = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { throw IntentError.notFound }
        let lists = try await DataStore.playlists()
        // exact name first, then a contains-match — voice rarely reproduces punctuation exactly
        guard let pl = lists.first(where: { $0.name.lowercased() == q }) ?? lists.first(where: { $0.name.lowercased().contains(q) })
        else { throw IntentError.notFound }
        let tracks = try await DataStore.playlistTracks(pl.id).map(DataStore.toQ)
        guard !tracks.isEmpty else { throw IntentError.notFound }
        Playback.shared.play(tracks, 0)
        return .result(dialog: IntentDialog("Playing \(pl.name)."))
    }
}

struct PlayFavoritesIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Favorites"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        AppBoot.ensure()
        try requireServer()
        let tracks = try await DataStore.starred(sort: "name").songs.map(DataStore.toQ)
        guard !tracks.isEmpty else { throw IntentError.notFound }
        Playback.shared.playShuffled(tracks)
        return .result(dialog: IntentDialog("Playing your favorites."))
    }
}

// MARK: - Shuffle library

struct ShuffleLibraryIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle Library"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        AppBoot.ensure()
        try requireServer()
        let tracks = try await DataStore.songs(sort: "random").map(DataStore.toQ)
        guard !tracks.isEmpty else { throw IntentError.notFound }
        Playback.shared.playShuffled(tracks)
        return .result(dialog: IntentDialog("Shuffling your library."))
    }
}

// MARK: - Discover mix

struct PlayDiscoverMixIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Discover Mix"
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        AppBoot.ensure()
        try requireServer()
        // discover() already drops empty sections, so the first one has albums
        guard let album = try await DataStore.discover().first?.albums.first else { throw IntentError.notFound }
        let tracks = try await DataStore.album(album.id).tracks.map(DataStore.toQ)
        guard !tracks.isEmpty else { throw IntentError.notFound }
        Playback.shared.playShuffled(tracks)
        return .result(dialog: IntentDialog("Playing your discover mix."))
    }
}

// MARK: - Shortcuts

struct ArmpitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        // String parameters can't be embedded in App Shortcut phrases (AppEntity/AppEnum only) —
        // Siri asks "what do you want to play?" as a follow-up instead
        AppShortcut(intent: PlayMusicIntent(),
                    phrases: ["Play music in \(.applicationName)",
                              "Play something in \(.applicationName)"],
                    shortTitle: "Play Music", systemImageName: "play.fill")
        AppShortcut(intent: PausePlaybackIntent(),
                    phrases: ["Pause \(.applicationName)"],
                    shortTitle: "Pause", systemImageName: "pause.fill")
        AppShortcut(intent: ResumePlaybackIntent(),
                    phrases: ["Resume \(.applicationName)"],
                    shortTitle: "Resume", systemImageName: "play.circle")
        AppShortcut(intent: PlayPlaylistIntent(),
                    phrases: ["Play a playlist in \(.applicationName)"],
                    shortTitle: "Play Playlist", systemImageName: "music.note.list")
        AppShortcut(intent: PlayFavoritesIntent(),
                    phrases: ["Play my favorites in \(.applicationName)"],
                    shortTitle: "Play Favorites", systemImageName: "star.fill")
        AppShortcut(intent: ShuffleLibraryIntent(),
                    phrases: ["Shuffle my library in \(.applicationName)"],
                    shortTitle: "Shuffle Library", systemImageName: "shuffle")
        AppShortcut(intent: PlayDiscoverMixIntent(),
                    phrases: ["Play my discover mix in \(.applicationName)"],
                    shortTitle: "Discover Mix", systemImageName: "sparkles")
    }
}

# Armpit

A Teenage-Engineering-styled Subsonic / OpenSubsonic / Navidrome music client for iPhone — native SwiftUI, with a single third-party dependency: the [AudioStreaming](https://github.com/dimitris-c/AudioStreaming) playback engine.

Armpit connects to your self-hosted music server, browses your library, and plays it with an in-process audio engine (gapless playback, 10-band EQ, ReplayGain), lock-screen / AirPlay controls, offline downloads, playlists and smart lists, lyrics, an Apple Watch remote, and iCloud-synced settings. It is a native rewrite of a former React Native app.

## Features

### Library & browsing
- Library tabs: **Favorites, Albums, Artists, Songs, Genres, Radio, Podcasts, Downloads** — each with its own saved sort option, and sections hideable in Settings.
- Detail screens for **Album**, **Artist** (biography, top songs, similar artists, albums), **Genre**, **Podcast** (episodes), and **Playlist**.
- **Search** across artists and songs, with recent-search history.
- Star/unstar and rate items; ratings and favorites reflect back into the Favorites tab.

### Playback
- **AudioStreaming**-backed player: progressive playback of local files and HTTP streams (no download-then-play stall), with a **10-band parametric equalizer** (`AVAudioUnitEQ`) attached to its graph.
- **Gapless** track transitions: the next track is pre-downloaded to the cache and queued in the engine.
- Live **radio and podcast streams** play through the same engine.
- Queue with **shuffle**, **repeat** (off / all / one), next / previous, jump-to, and scrub.
- **ReplayGain** (attenuate-only) applied per track when enabled.
- **Sleep timer** (N minutes or end-of-track) and **Autoplay** (extends the queue with similar songs, falling back to random, when it runs out).
- **Scrobbles** now-playing and finished-track events when enabled.

### Now-playing & remote control
- Lock screen / Control Center metadata and artwork via `MPNowPlayingInfoCenter`.
- Remote commands (play / pause / toggle / next / previous / scrub) via `MPRemoteCommandCenter`.
- Recovers cleanly from audio-session interruptions and route/configuration changes (e.g. Bluetooth/AirPods connecting mid-playback).
- Native **AirPlay / output route picker** (`AVRoutePickerView`).
- Synced **lyrics** that scroll with playback when the server provides them, with a plain-lyrics / empty fallback.
- Loudness is the system volume — hardware buttons and Control Center own it, like any other iOS audio app.

### Offline & downloads
- Download tracks (with cover art) to local storage; they play from disk when present.
- **Offline Mode** shows only downloads and suppresses live queries.
- Removing a download reclaims its file and any orphaned cover art.
- Streamed (non-downloaded) tracks are also cached to disk with a size-capped FIFO eviction policy.

### Playlists & smart lists
- Lists view shows server playlists and locally-created **smart lists**.
- Create / rename / delete playlists and add / remove tracks.
- Smart-list rules materialize from server-queryable data: **artist, genre, starred, random, recent, frequent**.

### Personalization & sync
- Light / dark theme and a curated set of **accent colors**, applied app-wide and live.
- Dynamic **home-screen app icon** that follows the accent + light/dark selection, with the system icon-change alert suppressed while enabled.
- Per-network **streaming profiles** (Wi-Fi / cellular / downloads) with format + bitrate; the cellular profile is used automatically on metered connections.
- **iCloud sync** (key-value storage) of preferences and the saved server, with "restore from iCloud", "delete iCloud data", and "use this device's settings" actions.
- **Sharing** via the server's share API (copies a link); hidden when the server reports sharing unsupported.

## Requirements

- A recent **Xcode** with the **iOS 26 SDK** (the deployment target is iOS 26.0).
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** — `brew install xcodegen`. The `.xcodeproj` is generated from `project.yml` and is **not** checked in.
- A reachable **Subsonic / OpenSubsonic / Navidrome** server.
- An Apple developer team for signing (set `DEVELOPMENT_TEAM` in `project.yml`; it currently defaults to the project owner's team).

## Build & run

The app lives at the repository root. Generate the Xcode project from `project.yml`, then build/run as usual.

```sh
# 1. Generate Armpit.xcodeproj from project.yml
xcodegen generate

# 2. Build for a simulator
xcodebuild -project Armpit.xcodeproj -scheme Armpit \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
```

Or just open the generated project and run:

```sh
xcodegen generate && open Armpit.xcodeproj
```

On first launch, enter your server URL, username, and password (and an optional display name); the connection is validated before you enter the app. Credentials are stored in the Keychain — see [Privacy & security](#privacy--security).

## Testing

Unit tests cover the pure logic (salted-token auth, icon path parsing, queue / repeat / shuffle / sleep / smart-list state, and formatting helpers):

```sh
xcodebuild test -project Armpit.xcodeproj -scheme Armpit \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

## Architecture

Native SwiftUI on Apple first-party frameworks (SwiftUI, Observation, AVFoundation, MediaPlayer, CryptoKit, Foundation, PhotosUI, Network, Security, WatchConnectivity), plus **one third-party package**: [AudioStreaming](https://github.com/dimitris-c/AudioStreaming), the streaming audio engine (progressive HTTP playback + gapless queueing that `AVAudioEngine` alone doesn't provide). The project builds in **Swift 6 language mode** with strict concurrency; the app target defaults to `@MainActor` isolation.

Layers:

- **Model** (`Sources/Model/`) — a single `@Observable` `AppModel` singleton holds all app state (queue, playback, library selections, settings), mirroring the former Zustand store. View models and small helpers live alongside it.
- **API** (`Sources/API/`) — `SubsonicClient` is a `URLSession`-based Subsonic client using CryptoKit for salted-token auth. `DataStore` maps wire DTOs to view models and exposes the `async` fetchers screens call from `.task` (a small in-memory approach instead of a query library).
- **Audio** (`Sources/Audio/`) — `AudioEngine` wraps the AudioStreaming player: EQ, ReplayGain, the lock-screen/remote integration, and route/interruption handling. `Playback` orchestrates the queue, progressive playback + gapless prefetch, scrobbling, sleep timer, and autoplay on top of it.
- **Services** (`Sources/Services/`) — `Downloads` and `AudioCache`/`ArtCache` (with shared `CacheUtil` FIFO eviction) manage offline files and caches; `Persistence` serializes settings (`Codable` → `UserDefaults`); `ICloud` syncs the preference subset via `NSUbiquitousKeyValueStore`; `Keychain` stores server credentials; `Net` provides the shared `URLSession` (self-signed-cert trust override + a network-path probe for the cellular profile); `AppIcon` / `IconAlertShim` drive the dynamic app icon; `RoutePicker` wraps AirPlay routing.
- **Theme** (`Sources/Theme/`) — light/dark palette, type ramp, and accent colors.
- **Components** (`Sources/Components/`) — reusable UI: an SVG-path `Icon` renderer (the custom glyph set), primitives, and list rows.
- **Screens** (`Sources/Screens/`) — every screen and bottom sheet.

The Xcode project is generated by XcodeGen from `project.yml` (the source of truth for targets and build settings). Bundle id `com.ulm0.armpit`, iPhone, portrait only, with the background **audio** mode and an iCloud key-value-store entitlement. The bundled **JetBrains Mono** font and a set of alternate app icons ship in `Resources/`.

## Privacy & security

- Authentication uses Subsonic **salted-token** auth (`token = md5(password + salt)`); the cleartext password is never sent to the Subsonic API. Navidrome's native API (used only for server-side smart playlists) issues its session JWT from a cleartext login, so on those servers the password is POSTed once to your own server's `/auth/login` and kept in the Keychain to renew the token — it goes nowhere else.
- Server credentials (token + salt) are stored in the **Keychain** (synchronizable, so iCloud restore yields a working connection on a new device) — not in `UserDefaults` or the iCloud key-value record, which carry the server entry with the credential stripped.
- App Transport Security allows arbitrary loads so self-hosted servers over plain HTTP or with self-signed certificates work; an opt-in **"allow self-signed cert"** toggle installs a trust override scoped to your server's host (when it's on, tracks are fetched through the trusted session and played from the local cache). Prefer HTTPS: on plain HTTP the salted auth token travels unencrypted, and the app reminds you of that when connecting.
- No analytics, telemetry, or third-party network calls. Data stays on your device and in your own iCloud.

## Project structure

```text
.
├── project.yml              # XcodeGen spec — source of truth for the Xcode project
├── Sources/
│   ├── ArmpitApp.swift      # @main App + root routing
│   ├── Model/               # AppModel (@Observable), view models, helpers
│   ├── API/                 # SubsonicClient, DataStore, DTOs, Auth
│   ├── Audio/               # AudioEngine (in-process graph) + Playback orchestration
│   ├── Services/            # Downloads, caches, Persistence, ICloud, Keychain, Net, AppIcon, RoutePicker
│   ├── Theme/               # palette, type ramp, accents
│   ├── Components/          # Icon (SVG parser), Primitives, Rows
│   └── Screens/             # Onboarding, Main shell, Library, Search, Lists, Settings,
│                            #   Album/Artist/Genre/Podcast/Playlist/Downloads, Player, Queue, Sheets
├── Resources/
│   ├── Info.plist           # background audio, JetBrains Mono, ATS, local-network usage
│   ├── Armpit.entitlements  # iCloud key-value store
│   ├── Assets.xcassets      # primary + alternate app icons
│   └── JetBrainsMono-Regular.ttf
└── Tests/
    └── ArmpitTests/         # auth, icon paths, queue state, formatting
```

The `Armpit.xcodeproj` is generated and git-ignored — run `xcodegen generate` after cloning.

## License

Armpit is licensed under the [GNU General Public License v3.0](LICENSE), with an [additional permission](APP-STORE-EXCEPTION.md) that allows distribution through Apple's App Store and TestFlight. If you distribute a modified version, its source must be published under the same terms.

Third-party code and fonts (AudioStreaming, MIT; JetBrains Mono, SIL OFL 1.1) are listed with their full license texts in [Resources/Acknowledgements.txt](Resources/Acknowledgements.txt), which ships inside every app target.

## Contributing

Pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, checks and conventions. Before the first one is merged, a bot asks you to sign the [Contributor License Agreement](CLA.md) with a single comment. You keep your copyright; the agreement lets the project keep shipping on the App Store while every version stays open source under the GPL v3.

# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

Primary: the self-hoster who runs their own Navidrome server and wants a polished native client for their own collection on every Apple device they own.

Secondary: the household around that server, family and friends the self-hoster gave accounts to. They did not set up the server, are less technical, and meet the app at onboarding with a URL, username and password someone handed them. Flows that touch the server (connect, failover URLs, self-signed certs, offline mode) must stay understandable to them, not only to the person who configured it.

## Product Purpose

Armpit plays a personal music library hosted on the user's own Navidrome server: browse, stream, download for offline, build playlists and smart lists, read synced lyrics, and scrobble. Success means a self-hosted library feels as complete and dependable as a commercial streaming app, on every device, without giving up ownership or privacy.

## Positioning

- **Native everywhere.** One app across iPhone, iPad, Mac (Catalyst desktop shell), Apple Watch (standalone: streams and plays downloads without the phone), Apple TV (with Top Shelf) and CarPlay, sharing one design language.
- **A real audio engine.** A parametric EQ in the signal path, gapless playback and ReplayGain: fidelity is part of the product, not a thin streamer.
- **Zero tracking.** No accounts, no analytics, no third-party services. Devices talk only to the user's server and the user's private iCloud.
- **A Teenage Engineering-style identity** that no generic client shares.

## Operating Context

- Distributed on the App Store (iPhone, iPad, Watch, CarPlay live; Mac and Apple TV on the same universal purchase, bundle id `com.ulm0.armpit`).
- Marketing site at armpit.ulm0.com (`site/`: landing, privacy, support, release notes), a separate web surface with the same identity.
- Used in the car (CarPlay), on the wrist during workouts or without the phone, on a couch with a remote (TV), at a desk (Mac), and offline in planes and tunnels.
- Settings, servers and EQ presets sync through the user's iCloud (key-value store, Keychain, CloudKit for TV).

## Capabilities and Constraints

- Library: favorites, albums, artists, songs, genres, radio, podcasts, downloads; search; star and rate.
- Playback: gapless, 10-band EQ, ReplayGain, shuffle/repeat, sleep timer, autoplay, scrobbling, lock screen/AirPlay controls, synced lyrics.
- Multi-server with failover URLs; per-server downloads; offline mode.
- Playlists, plus smart playlists materialized back to the server (native Navidrome smart playlists where available).
- **Marketed as a Navidrome client only.** Subsonic/OpenSubsonic compatibility stays in code but never appears in user-facing copy.
- **One-dependency rule.** Apple first-party frameworks plus AudioStreaming only; any new third-party package needs a strong, stated reason.
- **EN/ES/DE/FR parity.** Every user-facing string ships in all four languages.
- Platform minimums: iOS/iPadOS/macOS/tvOS 26. CarPlay is template-only (no custom fonts or colors).
- Undecided / not recorded: pricing and business model.

## Brand Commitments

- Name: Armpit.
- Teenage Engineering-inspired identity is binding across every platform: one shared design language, not per-OS variants. (Visual specifics belong in DESIGN.md.)
- App icon artwork in `Resources/Assets.xcassets/AppIcon.appiconset` is the source of the brand mark; derived marks sample it rather than reinvent it.
- Voice: dry, deadpan, playful, short, often lowercase. Reference lines: "your music, your rules." and "A regular music player, i'm telling-you."

## Evidence on Hand

- App Store listing: https://apps.apple.com/app/armpit/id6783437224
- Screenshots: `site/assets/shots/` (Mac home; TV album, library, now playing; Watch library, now playing, downloads). Stale as of 2026-12: they predate the two-font rule and the accessible accent/parity pass; recapture before reuse.
- Social image `site/assets/og.png`; icons in `Resources/Assets.xcassets`.
- Release notes: `site/releases/`.
- No testimonials, reviews, user counts, press or benchmarks exist. Future work must not invent them.

## Product Principles

1. **The user owns everything.** Their server, their files, their iCloud. Nothing leaves that triangle, and no feature may require it to.
2. **Parity across devices.** A capability on one platform should reach the others or have a stated reason it can't; the identity never forks.
3. **Sound is the product.** Playback quality and continuity (gapless, gain, EQ, recovery from interruptions) outrank surface features.
4. **Works for the household, not just the admin.** Server plumbing stays out of the way of someone who only wants to press play.
5. **Restraint.** Fewer dependencies, fewer words, fewer controls; every addition earns its place.

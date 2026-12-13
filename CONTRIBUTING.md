# Contributing to Armpit

Thanks for helping. Armpit is a native Navidrome client for iPhone, iPad, Mac (Catalyst), Apple TV, Apple Watch and CarPlay, written in SwiftUI.

## Before you start

- **CLA.** Before your first pull request is merged, a bot asks you to sign the [Contributor License Agreement](CLA.md) with one comment. You keep your copyright; the CLA lets the project ship on the App Store while staying GPLv3 ([LICENSE](LICENSE), [APP-STORE-EXCEPTION.md](APP-STORE-EXCEPTION.md)).
- **Security issues** go through private reporting, not public issues. See [SECURITY.md](SECURITY.md).
- For anything larger than a bug fix, open an issue first so we can agree on the approach.

## Setup

1. Install Xcode with the iOS 26 SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. Run `xcodegen generate`. `Armpit.xcodeproj` is generated from `project.yml` and is not checked in: change targets, files and build settings in `project.yml`.
3. Set your own `DEVELOPMENT_TEAM` locally to sign. Do not commit it.

## Layout

| Path | What |
|---|---|
| `Sources/` | iOS, iPadOS, Mac Catalyst and CarPlay app (`API`, `Audio`, `Model`, `Screens`, `Services`, `Theme`) |
| `TV/`, `TopShelf/` | tvOS app and its Top Shelf extension |
| `Watch/`, `WatchWidget/` | watchOS app and its widget |
| `Shared/` | code shared across targets |
| `Resources/` | assets, fonts, `*.lproj` strings |
| `Tests/` | unit tests (`ArmpitTests`) |
| `site/` | the website (armpit.ulm0.com) |

## Checks

Run everything before opening a pull request:

```sh
scripts/test-all.sh
```

It regenerates the project, checks the string tables for duplicate keys, runs SwiftLint, runs the iOS, tvOS and watchOS tests against local stubs, and builds Mac Catalyst. CI runs SwiftLint (error-severity rules fail) and CodeQL on every pull request.

New logic needs a test in `Tests/ArmpitTests`. Bug fixes should include a test that fails without the fix when that is practical.

## Code conventions

- **Swift 6, MainActor by default.** A closure that the system calls on another thread (audio callbacks, `MPRemoteCommand` handlers, dynamic `UIColor` providers, notification observers) must be `@Sendable` or `nonisolated` and hop to the main actor itself; otherwise it traps at runtime with `_dispatch_assert_queue_fail`.
- Keep changes small and in the style of the surrounding code. Reuse existing helpers before adding new ones; no new dependency for a few lines.
- Comments explain *why*, not *what*.
- **Design:** follow [DESIGN.md](DESIGN.md) (one design on every platform, JetBrains Mono, tokens in `Sources/Theme`). Product intent is in [PRODUCT.md](PRODUCT.md).
- **Accessibility** is a requirement: Dynamic Type, Increase Contrast, VoiceOver labels, Reduce Motion.

## Localization

Every user-facing string ships in English, Spanish, German and French.

- App strings: `Resources/{en,es,de,fr}.lproj/Localizable.strings`; tvOS has its own tables in `TV/*.lproj`.
- Add the key to all four languages in the same pull request.
- French uses *vous*; Spanish uses *tú*.

## Commits and pull requests

- Branch from `main`; pull requests are squash-merged.
- Commit subjects follow `type(scope): summary`, for example `fix(audio): …`, `CI(lint): …`. The body says why.
- Describe what changed and how you verified it. Include screenshots for UI changes, on each platform you touched.

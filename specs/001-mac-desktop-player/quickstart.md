# Quickstart: validate the desktop player

## Prerequisites

- Xcode 27, `xcodegen` installed; project generated with `xcodegen generate`.
- A Navidrome/Subsonic server with at least one album with artwork and one track with lyrics.

## Mac (signed Catalyst debug build)

1. Build and run: `xcodebuild -project Armpit.xcodeproj -scheme Armpit -destination 'platform=macOS,variant=Mac Catalyst' CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=Q7ZH5Y8M73 build`, then open the built app.
2. Play a track and open the player (click the player bar).
3. Expected: the cover sits left, controls in a column right; together they span most of the window width.
4. Resize the window to its minimum (900×600). Expected: the cover shrinks; every control stays visible, nothing overlaps.
5. Go full screen. Expected: the cover is about 45% of the height (~600 pt on a 1440 pt display) and sharp; the composition stays centred.
6. Close the player at 900×600. Expected: library grid, sidebar and player bar all fit the window.
7. Toggle lyrics. Expected: lyrics replace the cover at the same size; the column does not move.
8. Open the queue. Expected: the existing full-window queue overlay.

## iPad (simulator, landscape)

1. Run on an iPad simulator in landscape (desktop sidebar visible) and open the player.
2. Expected: the same two-column layout as the Mac.
3. Rotate to portrait (phone shell). Expected: the single-column player.

## iPhone (simulator)

1. Screenshot the player on `main` and on this branch with the same track.
2. Expected: identical layout.

## Regression gate

- iOS build with the embedded watch app, tvOS build, Mac Catalyst build: all succeed.
- `xcodebuild test` on the iOS simulator: all unit tests pass.

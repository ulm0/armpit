# Research: Desktop Player Layout

## Where the layout decision lives

- **Decision**: a `wide: Bool` property on `PlayerView`, set only by `MacShellView`.
- **Rationale**: `MacShellView` is already the desktop surface (Mac Catalyst, and iPad windows at least 900 pt wide, per `wideLayout(width:)`), and `RootView` swaps to the phone `MainView` below that width. So the shell mounting the player already knows it has a desktop-sized window; no extra measurement is needed to choose the layout.
- **Alternatives considered**: reading `isWideLayout` inside `PlayerView` (rejected: it measures the screen, not the window, so an iPad split-view window under 900 pt would get the desktop layout inside the phone shell); measuring the player's own width with a `GeometryReader` threshold (rejected: duplicates the shell's decision with a second threshold that can drift from it).

## Cover size

- **Decision**: `side = min(height, width − column − gap, max(360, 0.45 × height))`.
- **Rationale**: the first build filled the whole height (~1320 pt full screen on the listener's 2560×1440 display); the listener found that too big and approved ~600 pt, expecting the size to be relative to the screen. 45% of the height gives ~600 pt there, 360 pt (about the column's height) is the floor so a small window still balances, and the height/width terms keep it inside a minimum window.
- **Alternatives considered**: full height (rejected by the listener); a fixed 600 pt cap (rejected: not relative to the window).

## Artwork resolution

- **Decision**: a second `ArtCache` tier at 1200 px, keyed `<hash>@1200` in the same directory, fetched only by the desktop cover (`Art(hiRes: true)`) after the 512 px cover shows.
- **Rationale**: 600 pt is 1200 px on retina; the 512 px cache upscales visibly soft. Same directory keeps the server-switch wipe (INV-14) and eviction covering it; `@` never appears in a Subsonic id and `artCacheKey` leaves the name as is on hydrate.
- **Alternatives considered**: raising `ArtCache.size` for everything (rejected: every cached cover re-downloads, 4–5× the disk); loading the large image uncached per open (rejected: re-downloads each time, the bug fixed in !11).

## Desktop shell resize

- **Decision**: `MacContentPane` sizes its column from its own `GeometryReader` proxy (`geo.size.width − 80`); `uiWidth` is phone-only; the SwiftUI `.frame(minWidth: 900, minHeight: 600)` goes (the scene's `sizeRestrictions` already clamps the window); the player bar's side clusters are `maxWidth: 250`.
- **Rationale**: the reader never read its proxy, so SwiftUI never re-ran it on resize: the column kept the width from launch (full screen) and pushed the shell past a smaller window. The SwiftUI min frame made the shell taller than a minimum window's content area and cut the player bar off.
- **Alternatives considered**: keep `uiWidth` and force a refresh on resize notifications (rejected: more code for a value the layout already provides).

## Lyrics and queue

- **Decision**: lyrics replace the cover in the left area at the cover's size; the queue keeps its full-window overlay.
- **Rationale**: same behaviour as the phone (lyrics replace the art), and the controls stay in place. A queue side tab is extra UI not needed to fix the reported problem.
- **Alternatives considered**: lyrics above the controls in the right column (rejected: at 900×600 only about 70 pt of height remains there).

## Sharing view code between the two layouts

- **Decision**: extract the title-to-transport block and the action-row-to-signal-card block into two `@ViewBuilder` helpers used by both bodies.
- **Rationale**: one copy of every control keeps the desktop and phone players in parity (Principle I); the phone body keeps the same views in the same stack order.
- **Alternatives considered**: `AnyLayout` switching between `VStackLayout` and `HStackLayout` (rejected: the phone stack interleaves spacers between the art and the controls, so the two layouts do not share one child list).

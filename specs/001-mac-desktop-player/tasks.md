# Tasks: Desktop Player Layout

**Input**: Design documents from `/specs/001-mac-desktop-player/`

**Prerequisites**: plan.md, spec.md, research.md, quickstart.md

**Tests**: no new automated tests requested; verification is the quickstart (screenshots on each surface) plus the existing unit suite and the multi-platform builds (Principle III).

## Format: `[ID] [P?] [Story] Description`

## Phase 1: Setup

- [X] T001 Regenerate the Xcode project from project.yml with `xcodegen generate` and confirm a clean Mac Catalyst build on the branch base

## Phase 2: Foundational (blocks all stories)

- [X] T002 Extract the title-to-transport block of `PlayerView.body` into a `@ViewBuilder` helper `controls(_:_:)` in Sources/Screens/Player.swift
- [X] T003 Extract the action-row-to-signal-card block of `PlayerView.body` into a `@ViewBuilder` helper `footer(_:_:)` in Sources/Screens/Player.swift
- [X] T004 Move the `.padding(.bottom, 22)` out of `lyricsView` and give it a `height` parameter in Sources/Screens/Player.swift

**Checkpoint**: the phone body renders the same views in the same order through the helpers.

## Phase 3: User Story 1 - Full-window player on the desktop (P1) 🎯 MVP

**Goal**: cover left filling the height (capped), control column right.

**Independent Test**: quickstart "Mac" steps 1–5 and "iPad" steps 1–2.

- [X] T005 [US1] Add `var wide = false` to `PlayerView` and a wide body branch: `GeometryReader` sizing the cover to `min(640, height, width − column − gap)`, `HStack` of cover and a fixed-width column of `controls` + `footer`, in Sources/Screens/Player.swift
- [X] T006 [US1] Lift the `UI_MAX_WIDTH` cap on the outer frame when `wide` in Sources/Screens/Player.swift
- [X] T007 [US1] Mount `PlayerView(wide: true)` without the 760 pt cap and its backdrop `ZStack`, and update the overlay comment, in Sources/Screens/MacShell.swift

**Checkpoint**: desktop player spans the window at 900×600 and maximized.

## Phase 4: User Story 2 - Lyrics in the desktop player (P2)

**Goal**: lyrics replace the cover at the cover's size.

**Independent Test**: quickstart "Mac" step 6.

- [X] T008 [US2] In the wide branch, show `lyricsView(th, height: side)` at `side` width in place of the cover when `m.showLyrics` in Sources/Screens/Player.swift

## Phase 5: User Story 3 - Phone and narrow layouts unchanged (P1)

**Goal**: iPhone and narrow windows keep the single-column player.

**Independent Test**: quickstart "iPhone" and "iPad" step 3.

- [X] T009 [US3] Compare iPhone simulator player screenshots from `main` and from the branch (same track) and confirm an identical layout

## Phase 5b: Found during verification

- [X] T012 [US1] Size the desktop cover relative to the window (45% of height, 360 pt floor) in Sources/Screens/Player.swift
- [X] T013 [US1] Add a 1200 px hi-res tier to ArtCache and `Art(hiRes:)`, with a hydrate check in Tests/ArmpitTests/CacheSafetyTests.swift, in Sources/Services/ArtCache.swift and Sources/Components/Primitives.swift
- [X] T014 [US1] Size the content pane from its own geometry, make `uiWidth` phone-only, drop the SwiftUI min frame and flex the player bar clusters, in Sources/Screens/MacShell.swift and Sources/Theme/Theme.swift

## Phase 6: Polish & Cross-Cutting

- [X] T010 Build iOS with the embedded watch app, tvOS, and Mac Catalyst; run the unit suite on the iOS simulator
- [X] T011 Run `graphify update .` after the code edits

## Dependencies & Execution Order

- T001 before everything. T002–T004 (same file, sequential) before T005.
- US1 (T005–T007) before US2 (T008), which reuses the wide branch.
- US3 (T009) and T010 after all code tasks.
- No parallel tasks: every code task edits Sources/Screens/Player.swift, except T007.

## Implementation Strategy

MVP is US1 plus US3 (desktop layout with no phone regression). US2 is a one-line
addition on top of the wide branch and ships in the same change.

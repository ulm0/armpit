# Feature Specification: Desktop Player Layout

**Feature Branch**: `mac-desktop-player`

**Created**: 2026-09-21

**Status**: Draft

**Input**: User description: "The player screen on macOS doesn't use the full display width; it looks very narrow. Approved direction: big cover on the left filling the height; on the right, title, controls and progress; lyrics/queue below or in a side tab."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Full-window player on the desktop (Priority: P1)

A listener on the Mac (or on an iPad wide enough to show the desktop sidebar) opens the
full player. The cover art sits large on the left, sized relative to the window; the
track title, artist, rating, position bar, transport keys, action row, volume and signal
card sit in a column on the right. The composition uses the window instead of a phone-sized
strip in the middle of it.

**Why this priority**: this is the reported problem. On a desktop window the player reads
as a narrow phone column with wide empty margins.

**Independent Test**: open the player in a maximized Mac window and in a 900×600 window;
the cover and the control column sit side by side and together span most of the width.

**Acceptance Scenarios**:

1. **Given** a track is playing on the Mac, **When** the listener opens the player, **Then** the cover shows on the left at a size relative to the window height, and all player controls show in one column on the right.
2. **Given** the player is open, **When** the listener resizes the window between its minimum size (900×600) and full screen, **Then** the cover grows and shrinks with the window and no control is clipped or overlaps another.
3. **Given** a landscape iPad wide enough for the desktop sidebar, **When** the listener opens the player, **Then** the same two-column layout shows.
4. **Given** any desktop screen (library, detail, player bar), **When** the listener resizes the window, **Then** the content re-lays out to the new width; nothing keeps the width it had before the resize.

Clarification (2026-09-21, from the listener): a cover filling the full window height on a 1440 pt display is too big; about 600 pt reads right. The size is relative to the window, not fixed. At the minimum window size, the app previously resized nothing — every desktop screen kept its launch width and was cut off.

---

### User Story 2 - Lyrics in the desktop player (Priority: P2)

The listener turns on lyrics in the desktop player. The lyrics take the cover's place on
the left at the cover's size, so the controls stay where they were.

**Why this priority**: lyrics are the main alternate content of the player; on the desktop
they need a large reading area.

**Independent Test**: toggle lyrics in the desktop player; the lyrics replace the cover in
the left area and the right column does not move.

**Acceptance Scenarios**:

1. **Given** the desktop player shows the cover, **When** the listener toggles lyrics on, **Then** the lyrics show in the left area and the control column keeps its position.
2. **Given** synced lyrics, **When** playback advances, **Then** the active line scrolls into view in the left area.

---

### User Story 3 - Phone and narrow layouts unchanged (Priority: P1)

A listener on iPhone, portrait iPad, or a narrow iPad split-view window opens the player and
sees the same single-column player as before.

**Why this priority**: the player screen is shared across platforms; the desktop layout
must not regress the phone.

**Independent Test**: compare the iPhone player before and after the change; it is
pixel-identical in layout.

**Acceptance Scenarios**:

1. **Given** an iPhone, **When** the listener opens the player, **Then** the layout is the single column it was before this change.

---

### Edge Cases

- Minimum desktop window (900×600): the cover shrinks so the cover and the column still fit side by side; the column fits in the height.
- Very large window (full screen on a 2560×1440 display): the cover is about 600 pt and shows sharp (high-resolution artwork), and the composition stays centred.
- No artwork: the colour swatch fills the cover area at the same size.
- Podcast episode or radio override: the column shows the same episode controls (skip ±15/30, speed, LIVE label) as the phone player.
- Queue: opening the queue keeps its existing full-window overlay.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: On the desktop shell (Mac, and iPad windows wide enough for the sidebar), the full player MUST show the cover on the left and the player controls in a column on the right.
- **FR-002**: The cover MUST size relative to the window: 45% of the available height, not smaller than the control column's height, and never larger than the height or the width left beside the column.
- **FR-007**: The desktop cover MUST show artwork at a resolution that stays sharp at its displayed size on a retina display, falling back to the regular artwork when the larger one is unavailable.
- **FR-008**: Every desktop screen (content pane, player bar, player) MUST re-lay out when the window is resized, down to the minimum window size.
- **FR-003**: The control column MUST contain every control the phone player has: title, artist or buffering state, rating, position bar with elapsed and total time, shuffle, previous, play/pause, next, repeat, favourite or speed, lyrics, sleep timer, queue, volume (Mac), and signal card.
- **FR-004**: When lyrics are on, the desktop player MUST show them in the cover's area at the cover's size.
- **FR-005**: The phone and narrow-window player MUST keep its current single-column layout.
- **FR-006**: The desktop player MUST fill the whole window; the previous 760-point width cap on the desktop player MUST go.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: At every window size from 900×600 to full screen on a 2560×1440 display, the cover and the complete control column show side by side with nothing clipped.
- **SC-002**: At the minimum window size (900×600), every player control, the library grid and the player bar are visible and usable without horizontal clipping.
- **SC-003**: The iPhone player layout is unchanged (screenshot comparison before and after).
- **SC-004**: iOS (with the embedded watch app), tvOS and Mac builds succeed and all unit tests pass.

## Assumptions

- The desktop layout applies wherever the desktop shell is used (Mac and wide iPad); both share the shell today.
- The queue keeps its existing overlay; a side tab for the queue is out of scope for this change.
- The large cover uses a separately cached high-resolution artwork (1200 px); every other artwork keeps the regular 512 px size.
- No new user-facing strings; localization is unaffected.

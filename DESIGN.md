---
name: Armpit
description: A regular music player, i'm telling-you. One flat, hairline, mono-labelled design language across every Apple device.
colors:
  signal-orange: "#ff5500"
  accent-text-light: "#993300"
  accent-blue: "#2f6df0"
  accent-green: "#1f8a4c"
  accent-red: "#e23b1e"
  accent-amber: "#f2b200"
  accent-purple: "#6a3fb0"
  accent-magenta: "#d6336c"
  accent-cyan: "#13b5b1"
  putty: "#e2e0da"
  paper: "#f2f0ec"
  putty-deep: "#d6d4cf"
  ink: "#1a1a1a"
  muted: "#5e5b55"
  hair-light: "rgba(0, 0, 0, 0.09)"
  key-border-light: "rgba(0, 0, 0, 0.07)"
  warm-ash: "#161512"
  ash-panel: "#26241f"
  soot: "#0f0e0c"
  muted-dark: "#9d9a93"
  hair-dark: "rgba(255, 255, 255, 0.08)"
  key-border-dark: "rgba(255, 255, 255, 0.06)"
  player-bg-light: "#e6e4de"
  player-key-light: "#f4f2ed"
  player-icon-light: "#4a4843"
  player-bg-dark: "#100f0c"
  player-key-dark: "#1f1d18"
  player-icon-dark: "#cfcdc7"
  track-off-light: "#cfcdc7"
  track-off-dark: "#3a3730"
  chip-bg-light: "#e8e6e1"
  chip-bg-dark: "#1a1814"
  danger-light: "#a3241a"
  danger-dark: "#ff7a66"
  on-accent-ink: "#161514"
  tv-focus-dark: "#35322b"
  icon-cream: "#e9e5dc"
typography:
  hero:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "40px"
    fontWeight: 300
    letterSpacing: "-1.5px"
  display:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "34px"
    fontWeight: 300
    letterSpacing: "-1px"
  title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 400
  body:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 400
  tile-title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "13.5px"
    fontWeight: 400
  label-button:
    fontFamily: "JetBrains Mono, ui-monospace, monospace"
    fontSize: "12px"
    fontWeight: 400
    letterSpacing: "2px"
  label:
    fontFamily: "JetBrains Mono, ui-monospace, monospace"
    fontSize: "10px"
    fontWeight: 400
    letterSpacing: "1.5px"
  label-section:
    fontFamily: "JetBrains Mono, ui-monospace, monospace"
    fontSize: "9px"
    fontWeight: 400
    letterSpacing: "2px"
  meta:
    fontFamily: "JetBrains Mono, ui-monospace, monospace"
    fontSize: "10px"
    fontWeight: 400
    letterSpacing: "0.3px"
rounded:
  hairline: "2px"
  key: "3px"
  art: "4px"
  sheet: "5px"
  round: "9999px"
spacing:
  xs: "6px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  screen: "22px"
  onboarding: "30px"
components:
  button-primary:
    backgroundColor: "{colors.signal-orange}"
    textColor: "{colors.on-accent-ink}"
    typography: "{typography.label-button}"
    rounded: "{rounded.key}"
    height: "54px"
  button-secondary:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    typography: "{typography.label-button}"
    rounded: "{rounded.key}"
    height: "54px"
  chip:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.muted}"
    rounded: "{rounded.key}"
    padding: "0 12px"
    height: "30px"
  chip-selected:
    backgroundColor: "{colors.signal-orange}"
    textColor: "{colors.on-accent-ink}"
    rounded: "{rounded.key}"
    padding: "0 12px"
    height: "30px"
  button-danger:
    backgroundColor: "{colors.danger-light}"
    textColor: "#ffffff"
    typography: "{typography.label-button}"
    rounded: "{rounded.key}"
    height: "50px"
  input-field:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.key}"
    padding: "0 14px"
    height: "50px"
  transport-play:
    backgroundColor: "{colors.signal-orange}"
    textColor: "{colors.on-accent-ink}"
    rounded: "{rounded.sheet}"
    size: "80px"
  transport-key:
    backgroundColor: "{colors.player-key-light}"
    textColor: "{colors.ink}"
    rounded: "{rounded.art}"
    size: "62px"
  transport-side-key:
    backgroundColor: "{colors.player-key-light}"
    textColor: "{colors.muted}"
    rounded: "{rounded.art}"
    size: "50px"
  toggle:
    backgroundColor: "{colors.track-off-light}"
    rounded: "{rounded.key}"
    width: "50px"
    height: "26px"
  toggle-on:
    backgroundColor: "{colors.signal-orange}"
    rounded: "{rounded.key}"
    width: "50px"
    height: "26px"
  toast:
    backgroundColor: "{colors.player-bg-dark}"
    textColor: "{colors.paper}"
    rounded: "{rounded.art}"
    padding: "11px 18px"
  tab-bar:
    backgroundColor: "{colors.putty-deep}"
    textColor: "{colors.muted}"
    typography: "{typography.label}"
  mini-player:
    backgroundColor: "{colors.player-bg-dark}"
    textColor: "{colors.paper}"
    height: "60px"
---

# Design System: Armpit

## Overview

**Creative North Star: "The Regular Music Player"**

Armpit is a music player and looks like one, with no concept on top. The identity is Teenage Engineering-inspired: warm putty and paper surfaces, one loud accent, 1pt hairlines, small square-ish corners, and lowercase light display type set against tracked uppercase JetBrains Mono labels. It reads like a well-made device: everything flat, everything labelled, nothing pretending to be glass or paper or metal.

Density is moderate and list-driven: 38–44pt art next to a system-font title and a mono meta line, separated by a hairline. Screens open with a big lowercase light title, the accent carries state (playing, selected, progress, on), and everything else stays in the warm neutrals. The same language ships on iPhone, iPad, Mac, Watch and Apple TV, scaled to each, never redrawn per OS. CarPlay, which cannot take custom fonts or colors, carries the identity through swatch-colored placeholder art.

Light and dark are full peers, not an inversion filter: each has its own tuned neutrals, and the mini player and toasts deliberately use the *opposite* theme's player palette so they pop off the screen.

**Key Characteristics:**
- Flat fills, 1pt hairlines and key borders; depth from tone, not shadow.
- Two fonts with strict jobs: SF for data, JetBrains Mono for labels.
- Lowercase light display titles with negative tracking.
- One user-chosen accent (default Signal Orange) for state and primary action.
- 3–4pt corners on almost everything; circles only for artist art.
- Custom SVG glyph set rendered identically everywhere, except navigation and the ±15/30 podcast skips (SF Symbols).

## Colors

Warm, slightly yellowed greys with a single saturated accent the user can swap live.

### Primary
- **Signal Orange** (`signal-orange`): the default accent. Primary buttons, selected chips, the active tab, toggle-on, the progress line on the mini player, the now-playing artist line, eyebrows above display titles, favorite dots on album tiles. It marks *state and the one primary action*, not decoration.
- **Accent roles** (computed in `Theme` from `Sources/Theme/Tokens.swift`, never hand-picked):
  - `accent`: the raw hex, for **fills only** (buttons, chips, play keys, progress, toggle-on, dots).
  - `onAccent`: label and glyph ink on an accent fill. White or `on-accent-ink`, whichever contrasts more: Orange, Amber and Cyan take ink; Blue, Green, Red, Purple and Magenta take white.
  - `accentText`: the accent as text or glyph, shaded until it reaches 4.5:1 on the theme's least favorable surface (Putty Deep in light, Ash Panel in dark).  For Signal Orange in light that is `accent-text-light` #993300 (the website uses the same value); in dark the raw orange already passes. `accentTextPM` does the same on the inverted mini player and desktop player bar.
- **Alternate accents** (`accent-blue`, `accent-green`, `accent-red`, `accent-amber`, `accent-purple`, `accent-magenta`, `accent-cyan`): the user picks one in Settings; it replaces Signal Orange everywhere at once, including the dynamic app icon. Design for "the accent", never for orange specifically.

### Neutral (light)
- **Putty** (`putty`): screen background.
- **Paper** (`paper`): panels, fields, secondary buttons, unselected chips; also the ink color in dark mode.
- **Putty Deep** (`putty-deep`): tab bar background.
- **Ink** (`ink`): primary text and icons.
- **Muted** (`muted`): meta lines, labels, inactive tabs. Tuned to clear WCAG AA for 9–10pt mono text on *every* surface it lands on (Putty, Paper, Putty Deep, chips, player); do not lighten it. Under Increase Contrast it steps to `#413f3b` (dark: `#c2c1bc`). `TokensTests` asserts every pairing.
- **Hairline / Key Border** (`hair-light`, `key-border-light`): row separators and the 1pt outline on panels and keys.

### Neutral (dark)
- **Warm Ash** (`warm-ash`): screen background.
- **Ash Panel** (`ash-panel`): panels and fields.
- **Soot** (`soot`): tab bar background.
- **Muted Dark** (`muted-dark`, AA on panel, player and the TV focus fill), **Hairline / Key Border Dark** (`hair-dark`, `key-border-dark`): same roles as their light twins.
- **TV Focus** (`tv-focus-dark`): the lifted panel fill of the focused row or key on Apple TV in dark (light reuses Putty Deep). Accent text on TV is made legible against it.

### Player surfaces
- **Player** (`player-bg-light` / `player-bg-dark`), **Player Key** (`player-key-light` / `player-key-dark`), **Player Icon** (`player-icon-light` / `player-icon-dark`): the full player and queue follow the theme with their own slightly deeper surface and raised-key fills. The mini player and toasts use the opposite theme's set.
- **Track Off** (`track-off-light` / `track-off-dark`), **Chip Bg** (`chip-bg-light` / `chip-bg-dark`): toggle track when off; recessed chip fill.

### Danger
- **Danger** (`danger-light` / `danger-dark`): errors and destructive actions (delete, remove, clear). A deep brick in light, a salmon in dark: never one of the accents, at least 4.5:1 on every surface of its theme. Labels on a danger fill use the same ink-by-contrast rule as `onAccent`. Danger always comes with words ("REMOVE", the error sentence), never as color alone.

### Placeholder art
Album, playlist and radio art without a cover renders on every platform as a flat swatch (`Tok.swatch(id)`) from the palette `#ff5500 #161514 #d6d3cb #2f6df0 #1f8a4c #e23b1e #f2b200 #6a3fb0`. Generated playlist covers are a swatch + two mono initials (ink by contrast, like `onAccent`) + a 1pt hairline. **Icon Cream** (`icon-cream`) is sampled from the app icon for the brand mark's registration crosses; it is not a UI surface.

### One source
All palette hex values live in `Sources/Theme/Tokens.swift`, compiled into the iPhone/iPad/Mac, Apple TV and Watch targets. `Theme.swift`, the TV `TE` enum and the Watch `TE` enum read from it; none of them carries its own copy.

### Named Rules
**The One Accent Rule.** Exactly one accent is live at a time, and it means *on, selected, playing, or the primary action*. A second hue appears only as cover art or a placeholder swatch.

**The Legible Accent Rule.** Accent fills use the raw accent; anything *drawn in* the accent uses `accentText`; anything drawn *on* an accent fill uses `onAccent`. No accent-colored text or white-on-accent literal in screen code.

**The Peer Themes Rule.** Light and dark each have hand-tuned values; never derive one from the other by inversion or opacity.

## Typography

**Display / Body Font:** SF Pro (system)
**Label/Mono Font:** JetBrains Mono Regular, bundled (`JetBrainsMono-Regular.ttf`)

**Character:** A soft, light system grotesk for everything the user's library says, against a tracked uppercase mono for everything the app says. The contrast *is* the identity.

### Hierarchy
- **Hero** (300, 40pt, tracking −1.5): onboarding headline only ("your music, / your rules.").
- **Display** (300, 34pt, tracking −1, always lowercase): screen titles. Smaller steps (27, 22, 18, 16) for nested headers and sheets.
- **Title** (400, 16pt): artist rows, sheet rows.
- **Body** (400, 15pt): track titles, form input, descriptive copy.
- **Tile title** (400, 13.5pt): album tile and mini-player titles.
- **Button label** (mono, 12pt, tracking 2, uppercase): primary and secondary buttons.
- **Label** (mono, 10pt, tracking 1.5, uppercase): the default `mono()` style: eyebrows, settings labels, counts.
- **Section label** (mono, 9pt, tracking 2, uppercase, muted): section headers.
- **Meta** (mono, 10pt, tracking 0.3, as-is case): artist sub-lines, years, durations (11pt, tracking 0), track numbers.
- Mono steps are 9, 9.5, 10, 11, 12 and 13pt. Nothing is set below 9pt (field labels, tab labels, spec tiles and badges included).

### Named Rules
**The Two-Font Rule.** Data (track, album, artist and playlist names, lyrics, form input) is SF. Mono is *only* for eyebrows, section headers, buttons, meta, durations, track numbers, artist sub-lines and URLs. A screen set entirely in mono is wrong.

**The Real Mono Rule.** Always the bundled JetBrains Mono, on every platform (Watch and TV bundle it too). Never `design: .monospaced`.

**The Capped Scale Rule.** All type scales with Dynamic Type: mono through `mono()` (`relativeTo: .caption`), SF data text through `.dataFont(size, weight:)` (`@ScaledMetric`, `.body` below 22pt, `.largeTitle` above), including `displayText`. The root caps the scale at `accessibility1` so dense rows survive. Never a raw `.font(.system(size:))` on text.

## Layout

A single phone-designed column. Screen content sits 22pt in from the edges (30pt on onboarding); lists run full-width with hairline separators and 10–11pt vertical row padding. Album grids are a fixed 2-up on phone with 16pt gutters.

On iPad, narrow windows keep the phone shell with content capped at 700pt; windows at least 900pt wide (and always on Mac) switch to the desktop shell: a sidebar, a wide content pane with adaptive 180pt album tiles, and a bottom player bar. The desktop player sets the cover beside the controls, sized relative to the window. Every layout must hold at 900×600 and at full screen.

Gaps come from a short set: 2, 6, 8, 10, 12, 14, 16pt. The tab bar and mini player are fixed chrome at the bottom; a solid-to-transparent fade sits under the status bar so content scrolls cleanly beneath it.

## Elevation & Depth

Flat. Surfaces separate by tone (Putty → Paper → Putty Deep, or the player's own surfaces) and by 1pt hairlines and key borders, not by shadow. Under Increase Contrast the hairlines and key borders strengthen to 30% opacity (UIKit resolves them per trait). The only shadow in the system is a small soft one under the scrubber thumb, so it reads as grabbable over the track. Bottom sheets sit over a warm near-black scrim at 50%.

### Named Rules
**The Tone-Not-Shadow Rule.** To lift something, change its fill or give it a 1pt key border. The scrubber thumb is the sole exception.

## Shapes

Small, nearly square corners: 3pt for keys, buttons, fields, chips, toggles and list art; 4pt for album tiles, transport keys and toasts; 5pt for the onboarding mark, the main play key and the top edge of bottom sheets; 2pt for tiny badges and the toggle thumb. Artist art is the only circle. Borders are always 1pt. The explicit mark is a 13pt outlined square with a mono "E", not a rounded badge.

**The Small Corner Rule.** Nothing exceeds 5pt except circular artist art.

## Components

### Buttons
Flat, tactile, exact: physical keys without skeuomorphism.
- **Shape:** 3pt corners, 54pt tall, full width in forms.
- **Primary:** accent fill, `onAccent` uppercase mono label (12pt, tracking 2). Disabled state uses 50% opacity *and* real `.disabled`.
- **Destructive:** danger fill with an ink-by-contrast label; same shape as primary.
- **Secondary:** Paper fill with a 1pt key border, ink label, optional accent glyph on the left (e.g. "Restore from iCloud").
- **Hit floor:** `teHit()` (44pt min frame + content shape) is the one way to enlarge a small key.
- **Icon keys:** square 38pt Paper key with key border (back button); 40×34 player header buttons on the player's button fill. Every key, chip and text button keeps a 44pt hit area (`.contentShape`) even when it draws smaller; the Watch floor is 38–40pt.
- **Destructive and state-wiping actions** (remove, delete, switch server while playing, overwrite iCloud) arm on the first tap ("tap again to …", disarms after 4s) or ask in a confirmation dialog. Never a single unguarded tap.

### Chips
- **Style:** 30pt tall, 12pt horizontal padding, 3pt corners, 9pt mono label.
- **State:** unselected = Paper fill, muted label, 1pt key border; selected = accent fill, `onAccent` label, no border, and `.isSelected` for VoiceOver. One chip style everywhere (filters, sorts, sleep, EQ presets, theme, format), on every platform; no tinted-accent variant.

### Toggle
A squared switch: 50×26 track, 3pt corners, accent when on, Track Off when off, 1pt dark outline; a 20pt Paper thumb with two small grip ridges slides with a 0.15s ease-out. 44pt hit area regardless of visual size.

### Inputs / Fields
- **Style:** an uppercase mono label (9pt, tracking 1.5, muted) above a 50pt Paper field, 3pt corners, no border, SF 15pt input, 14pt inner padding.
- **Focus:** the accent shows as the caret/tint only; the field does not change shape.
- **Error:** a mono line below in Danger, worded as the problem and the fix.

### Lists
- **Track row:** 38pt art (3pt), SF title + mono artist line, mono duration right, optional 44pt-wide menu dots, hairline below. Rows are custom stacks, so they carry no swipe actions by design: a right-click / long-press menu and VoiceOver actions (Play next, More…) cover it. The queue is the exception: a system `List` with swipe Remove / Play next.
- **Artist row:** 44pt circular art, SF 16pt name, mono counts, a mono "›".
- **Album tile:** square art (4pt) with a two-digit mono index top-left and an accent dot top-right when favorited; SF title and mono "artist · year" beneath.

### Navigation
- **Appearance:** AUTO (follow the system, the default), LIGHT or DARK, on iPhone, iPad, Mac and TV; the Watch is dark-only.
- **Phone tab bar:** Putty Deep (Soot in dark) with a hairline top edge; an SF Symbol over a 9pt mono label (the deliberate exception to the custom glyph set: hand-drawn tab glyphs read off next to the system ones); the active tab turns `accentText` and carries `.isSelected`. Re-tapping the active tab scrolls to top.
- **Desktop (Mac, iPad ≥900pt):** a sidebar shell with the same labels, accent state and `.isSelected`, plus a bottom player bar that is the now-playing surface: playing a track does not open the full player there. Sidebar rows and bar keys show a 10% accent hover fill (3pt). Lists and forms cap at 1100pt; grids use the full pane. Every row has a right-click menu (Play next, More…). Refresh is ⇧⌘R in the View menu.
- **Apple TV:** a top tab bar; every tab keeps its navigation state while another is shown. 10-foot type: mono never below 22pt, row titles 28pt. Long lists get an A–Z jump row. Track menus (hold select) are also exposed as VoiceOver actions.
- **Watch:** a paged root (Library · Player · Queue). The player says which device it drives with a mono "Watch" / "iPhone" tag; tapping it switches when both have a track. Always-On dims the accent, outlines the play key and slows timers.
- **Offline:** when the network drops and offline mode is off, a slim panel bar ("no connection · play downloads", danger dot) sits above the mini player / player bar and turns offline mode on. Failed loads say so and offer Retry plus a path to Downloads.

### Mini Player (signature)
A 60pt bar in the *opposite* theme's player palette, with a 2pt accent progress line on its top edge. 40pt art, title, `accentTextPM` artist line (shows "Buffering…" while refilling), 44pt prev/next targets, and a 40pt accent play key with an `onAccent` glyph.

### Player Transport (signature)
A row of keys on the player surface, read as a hardware transport. Center: an 80pt accent play/pause key (5pt corners) with a 4pt bottom edge in the accent shaded to 55%. Either side: 62pt prev/next keys on Player Key fill (4pt corners) with a 2pt darker bottom edge (black at 16% light / 50% dark). Outermost: 50pt shuffle/repeat keys that turn accent-tinted (accent at 18%) with accent glyphs when active; repeat-one adds a tiny mono "1". The bottom edge is the only "raised" cue: no shadow, no gradient.

### Bottom Sheet
Slides up over the scrim with a gentle spring (fades in place under Reduce Motion), 5pt top corners, Paper/Ash Panel fill, 22pt padding, capped at 90% height and the 700pt column; swipe down or tap the scrim to close; modal to VoiceOver with an escape action.

### Motion
Player and queue rise from the bottom with a critically damped spring (0.38s, no bounce). Under Reduce Motion the player, the queue and bottom sheets crossfade in place (0.2s) instead of sliding, EQ bars hold still, and lyric / scroll-to-top jumps are not animated. The same applies on TV.

### Toast
A mono pill (10pt, tracking 1) with 4pt corners on the opposite theme's player background.

## Do's and Don'ts

### Do:
- **Do** set screen titles in lowercase light SF with negative tracking (34pt, −1).
- **Do** keep labels, buttons, meta and durations in the bundled JetBrains Mono, uppercase and tracked for labels, never below 9pt.
- **Do** use the live accent only for state and the primary action; read it from the theme so accent changes apply everywhere at once. Fill with `accent`, draw text and glyphs in `accentText`, put `onAccent` on accent fills.
- **Do** separate with 1pt hairlines and key borders, and lift with tone.
- **Do** keep corners at 3–4pt (5pt max), circles only for artist art.
- **Do** give every tappable target a 44pt hit area even when the visual stays smaller.
- **Do** carry the same compositions to Watch, TV and Mac, scaled to the platform, using the same glyph set and fonts.
- **Do** derive brand marks from the real AppIcon artwork (orange rounded square, cream corner registration crosses).

### Don't:
- **Don't** use `design: .monospaced` or any substitute for JetBrains Mono.
- **Don't** set track, album, artist or playlist names, lyrics or form input in mono.
- **Don't** add drop shadows to surfaces; the scrubber thumb is the only one.
- **Don't** introduce a second accent hue in UI chrome.
- **Don't** use the Red accent's hex, or any accent, for errors and destructive actions; that is `danger`.
- **Don't** hard-code a palette hex in a screen or in the TV/Watch targets; add it to `Tokens.swift`.
- **Don't** convey state by color alone: pair the accent with `.isSelected`, a value, or a label.
- **Don't** fork the look per platform or invent a new icon for a new target.

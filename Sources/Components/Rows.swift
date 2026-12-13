import SwiftUI

// Reusable list rows/tiles shared across screens.

struct TrackRow: View {
    let t: UTrack
    let theme: Theme
    var onTap: () -> Void
    var onMenu: (() -> Void)? = nil
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Art(color: t.color, coverArt: t.coverArt, size: 38, radius: 3)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(t.title).dataFont(15).foregroundStyle(theme.T.ink).lineLimit(1)
                        if t.explicit { explicitBadge(theme) }
                    }
                    mono(t.artist, 10, tracking: 0.3, upper: false, verbatim: true).foregroundStyle(theme.T.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                mono(t.dur, 11, tracking: 0, upper: false).foregroundStyle(theme.T.muted)
                if let onMenu {
                    // 44pt wide: a near-miss lands on the row button and replaces the queue. Height stays
                    // at the row's 38pt art so rows don't grow.
                    Button(action: onMenu) { Icon(name: "menuDots", size: 18, color: theme.T.muted).frame(width: 44, height: 38).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(iconLabel("menuDots"))
                }
            }
            .padding(.vertical, 11).padding(.horizontal, 4)
            .overlay(alignment: .bottom) { theme.T.hair.frame(height: 1) }
            .contentShape(Rectangle())
            .macHover(theme.accent)
        }
        .buttonStyle(.plain)
        // the menu button is nested in the row button, which VoiceOver reads as one element: expose it as an action.
        // Play next too: rows are custom stacks (no List swipe actions), so this is the no-menu path
        .accessibilityActions {
            Button("Play next") { Playback.shared.playNext(DataStore.toQ(t)); AppModel.shared.showToast("Playing next") }
            if let onMenu { Button("More", action: onMenu) }
        }
        .contextMenu { trackActions(DataStore.toQ(t), more: onMenu) }
    }
}

/// Track long-press / right-click actions (same as the queue's): the ⋯ key was the only way in,
/// and on the Mac a secondary click is the expected path.
@ViewBuilder func trackActions(_ t: QTrack, more: (() -> Void)?) -> some View {
    Button("Play next") { Playback.shared.playNext(t); AppModel.shared.showToast("Playing next") }
    if let more { Button("More…", action: more) }
}

/// OpenSubsonic explicitStatus mark — the TE square, not Apple's rounded badge.
func explicitBadge(_ theme: Theme) -> some View {
    mono("E", 9, tracking: 0).foregroundStyle(theme.T.muted)
        .frame(width: 13, height: 13)
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(theme.T.muted, lineWidth: 1))
        .accessibilityLabel(Text("Explicit"))
}

/// Album long-press actions — starring or queueing an album otherwise meant opening it first.
/// Native contextMenu: no sheet, same paths AlbumDetail uses.
@ViewBuilder func albumActions(_ a: UAlbum) -> some View {
    Button("Play") { playAlbum(a.id, shuffled: false) }
    Button("Shuffle") { playAlbum(a.id, shuffled: true) }
    // explicit LocalizedStringKey: a String-typed ternary would pick Button's non-localizing init
    let fav: LocalizedStringKey = a.starred ? "Unfavorite" : "Favorite"
    Button(fav) {
        Task {
            let m = AppModel.shared
            do { try await (a.starred ? getClient().unstar(a.id, type: "album") : getClient().star(a.id, type: "album")); m.bumpData() }
            catch { m.showToast("Couldn't update favorite") }
        }
    }
}
private func playAlbum(_ id: String, shuffled: Bool) {
    Task {
        guard let v = try? await DataStore.album(id), !v.tracks.isEmpty else { AppModel.shared.showToast("Couldn't load album"); return }
        let q = v.tracks.map(DataStore.toQ)
        Playback.shared.play(shuffled ? q.shuffled() : q, 0)
    }
}

struct AlbumTile: View {
    let a: UAlbum
    let index: Int
    let tile: CGFloat
    let theme: Theme
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                Art(color: a.color, coverArt: a.coverArt, width: tile, height: tile, radius: 4)
                    .overlay(alignment: .topLeading) {
                        mono(String(format: "%02d", index + 1), 9, tracking: 1, upper: false)
                            .foregroundStyle(.white.opacity(0.85)).padding(8)
                            .accessibilityHidden(true) // read as stray digits before the title
                    }
                    .overlay(alignment: .topTrailing) {
                        if a.starred { Circle().fill(theme.accent).frame(width: 8, height: 8).overlay(Circle().stroke(.black.opacity(0.18), lineWidth: 1.5)).padding(7) }
                    }
                Text(a.title).dataFont(13.5).foregroundStyle(theme.T.ink).lineLimit(1).padding(.top, 8)
                mono(a.artist + (a.year.isEmpty ? "" : " · \(a.year)"), 10, tracking: 0.3, upper: false, verbatim: true)
                    .foregroundStyle(theme.T.muted).lineLimit(1).padding(.top, 1)
            }
            .frame(width: tile, alignment: .leading) // adaptive cells run wider than the art: text must not overhang it
            .macHover(theme.accent)
        }
        .buttonStyle(.plain)
        .heroSource(a.id)
        .accessibilityValue(a.starred ? Text("Favorite") : Text("")) // the 8pt accent dot is color-only
        .contextMenu { albumActions(a) }
    }
}

struct ArtistRow: View {
    let a: UArtist
    let theme: Theme
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                Art(color: a.color, coverArt: a.coverArt, size: 44, radius: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.name).dataFont(16).foregroundStyle(theme.T.ink)
                    mono(String(localized: "\(a.albums) albums") + (a.songs > 0 ? String(localized: " · \(a.songs) songs") : ""), 10, tracking: 0.5).foregroundStyle(theme.T.muted)
                }
                Spacer(minLength: 6)
                mono("›", 11, tracking: 0, upper: false).foregroundStyle(theme.T.muted).accessibilityHidden(true) // announced as punctuation
            }
            .padding(.vertical, 10).padding(.horizontal, 4)
            .overlay(alignment: .bottom) { theme.T.hair.frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// section header mono label
func sectionLabel(_ s: String, _ theme: Theme) -> some View {
    mono(s, 9, tracking: 2).foregroundStyle(theme.T.muted)
}

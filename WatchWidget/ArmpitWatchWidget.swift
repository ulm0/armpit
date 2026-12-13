import SwiftUI
import WidgetKit

// Smart Stack / complication launcher. A tap opens the watch app — WidgetKit's default action for a
// widget with no widgetURL, so there is no deep-link plumbing here.
// ponytail: launcher only, no now-playing. The app and this extension share no app group, so the
//           entry is static and the timeline never reloads. To show the current track: add a
//           group.com.ulm0.armpit.watch container, have WatchPlayer write title/artist/playing into
//           it, read it in getTimeline() and call WidgetCenter.reloadAllTimelines() on every change.

private let WMONO = "JetBrainsMono-Regular" // registered by this bundle's own UIAppFonts

struct LauncherEntry: TimelineEntry { let date = Date() }

struct LauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry { LauncherEntry() }
    func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) {
        completion(LauncherEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
        completion(Timeline(entries: [LauncherEntry()], policy: .never))
    }
}

/// TE mono, uppercased + tracked — the watch app's mono() minus the localization table: only the
/// brand goes through it. Words go through Text/description keys (WatchWidget/*.lproj).
private func wmono(_ s: String, _ size: CGFloat, tracking: CGFloat = 1.2) -> Text {
    Text(s.uppercased()).font(.custom(WMONO, size: size)).tracking(tracking)
}

struct LauncherView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCorner:
            // corner art is the glyph; the curved label is system-rendered (custom fonts are ignored there)
            glyph(18).widgetLabel { Text("armpit") }
        case .accessoryRectangular:
            HStack(spacing: 7) {
                glyph(20)
                VStack(alignment: .leading, spacing: 0) {
                    wmono("armpit", 11, tracking: 2)
                    Text("music").font(.system(size: 14, weight: .light)).opacity(0.7)
                }
                Spacer(minLength: 0)
            }
        default: // .accessoryCircular
            ZStack { AccessoryWidgetBackground(); glyph(20) }.accessibilityLabel(Text(verbatim: "Armpit")) // a bare play glyph read as nothing
        }
    }

    // widgetRenderingMode flattens color on the watch face — draw in .primary and let the system tint
    private func glyph(_ size: CGFloat) -> some View { Icon(name: "play", size: size, color: .primary) }
}

@main
struct ArmpitLauncherWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ArmpitLauncher", provider: LauncherProvider()) { _ in
            LauncherView().containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Armpit")
        .description("Open Armpit.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular])
    }
}

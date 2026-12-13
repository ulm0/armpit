import SwiftUI
import UIKit

@main
struct ArmpitApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene {
        WindowGroup { RootView().environment(AppModel.shared) }
            // real menu bar on Catalyst (hardware-keyboard shortcuts on iPad for free);
            // every action no-ops safely when nothing is playing
            .commands {
                // ⌘, — Catalyst adds a stock "Settings…" item that does nothing in SwiftUI;
                // point it at the in-app settings tab
                // one window: every window would mirror the same AppModel (tab, path, overlays,
                // sheets), so File > New Window only cloned the first one
                CommandGroup(replacing: .newItem) {}
                // the stock File > Print… (⌘P) and Save (⌘S) would shadow Player / Shuffle below;
                // nothing here prints or saves documents, so drop them
                CommandGroup(replacing: .printItem) {}
                CommandGroup(replacing: .saveItem) {}
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { AppModel.shared.setTab(.settings) }
                        .keyboardShortcut(",", modifiers: .command)
                }
                CommandMenu(Text("Playback")) {
                    // every key equivalent here collides with text editing (Space types a space,
                    // ⌘←/→ are line start/end) and menu commands can beat the first responder
                    Button("Play/Pause") { if AppModel.shared.started, !FirstResponder.isTextInput { Playback.shared.toggle() } }
                        .keyboardShortcut(.space, modifiers: [])
                    Button("Next") { if AppModel.shared.started, !FirstResponder.isTextInput { Playback.shared.next() } }
                        .keyboardShortcut(.rightArrow, modifiers: .command)
                    Button("Previous") { if AppModel.shared.started, !FirstResponder.isTextInput { Playback.shared.prev() } }
                        .keyboardShortcut(.leftArrow, modifiers: .command)
                    Divider()
                    Button("Shuffle") { if AppModel.shared.started { Playback.shared.toggleShuffle() } }
                        .keyboardShortcut("s", modifiers: .command)
                    Button("Repeat") { if AppModel.shared.started { Playback.shared.cycleRepeat() } }
                        .keyboardShortcut("r", modifiers: .command)
                    Divider()
                    Button("Search") { AppModel.shared.setTab(.search); AppModel.shared.searchFocus += 1 }
                        .keyboardShortcut("f", modifiers: .command)
                }
                // the standard music-app View menu: section switching, the queue, volume — merged into
                // Catalyst's own View menu (a CommandMenu("View") added a second one beside it)
                CommandGroup(before: .toolbar) {
                    Button("Home") { AppModel.shared.setTab(.discover) }.keyboardShortcut("1", modifiers: .command)
                    Button("Library") { AppModel.shared.setTab(.library) }.keyboardShortcut("2", modifiers: .command)
                    Button("Search") { AppModel.shared.setTab(.search) }.keyboardShortcut("3", modifiers: .command)
                    Button("Lists") { AppModel.shared.setTab(.playlists) }.keyboardShortcut("4", modifiers: .command)
                    Button("Settings") { AppModel.shared.setTab(.settings) }.keyboardShortcut("5", modifiers: .command)
                    Divider()
                    Button("Queue") { if AppModel.shared.started { AppModel.shared.openQueue() } }.keyboardShortcut("u", modifiers: .command)
                    Button("Player") { if AppModel.shared.started { AppModel.shared.openPlayer() } }.keyboardShortcut("p", modifiers: .command)
                    Button("Lyrics") { if AppModel.shared.started { AppModel.shared.openPlayer(); AppModel.shared.showLyrics = true } }
                        .keyboardShortcut("l", modifiers: .command)
                    Button("Back") { AppModel.shared.goBack() }.keyboardShortcut("[", modifiers: .command)
                    // the over-pull refresh had no pointer/keyboard equivalent (trackpad-only gesture)
                    Button("Refresh") { AppModel.shared.showToast("Refreshing…"); Task { await AppModel.shared.refreshRemote() } }
                        .keyboardShortcut("r", modifiers: [.command, .shift])
                    // Mac only: on iPad the hardware buttons own volume and iOS never restores this gain
                    // (same rule as the bar's VolumeSlider)
                    if isMacIdiom {
                        Divider()
                        // ⌘↑/↓ are document start/end while editing — same guard as the transport keys
                        Button("Volume up") { if !FirstResponder.isTextInput { Playback.shared.setVolume(AppModel.shared.vol + 0.05) } }
                            .keyboardShortcut(.upArrow, modifiers: .command)
                        Button("Volume down") { if !FirstResponder.isTextInput { Playback.shared.setVolume(AppModel.shared.vol - 0.05) } }
                            .keyboardShortcut(.downArrow, modifiers: .command)
                    }
                    Divider()
                }
            }
    }
}

/// Is the user typing? UIKit exposes no firstResponder getter — sendAction(to: nil) walks the chain
/// and the one responder that answers IS the first responder.
enum FirstResponder {
    static weak var current: UIResponder?
    static var isTextInput: Bool {
        current = nil
        UIApplication.shared.sendAction(#selector(UIResponder.armpitCaptureFirstResponder), to: nil, from: nil, for: nil)
        return current is UITextInput
    }
}
extension UIResponder {
    @objc func armpitCaptureFirstResponder() { FirstResponder.current = self }
}

// One-shot service boot shared by the phone UI and the CarPlay scene — a CarPlay-only launch
// (locked phone, app not running) never renders RootView, so its .task can't be the sole caller.
enum AppBoot {
    private static var done = false
    static func ensure() {
        guard !done else { return }
        done = true
        NetPath.start() // wifi-vs-cellular probe for the streaming quality profiles
        Downloads.hydrate(); ArtCache.hydrate(); AudioCache.hydrate()
        Playback.shared.setup()
        // a pinned self-signed cert changed: requests fail as "cancelled" — say why, and how to accept it
        NetDelegate.onPinMismatch = { _ in Task { @MainActor in AppModel.shared.showToast("Server certificate changed — edit the server to trust it") } }
        ICloud.initObserver()
        WatchBridge.shared.start() // Apple Watch companion remote
    }
}

struct RootView: View {
    private var m: AppModel { AppModel.shared }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        // reads geo.size (not the window snapshot) so rotation / Stage Manager resize re-picks the shell —
        // an unused proxy never re-evaluated, leaving a rotated 11" iPad on the phone column
        GeometryReader { geo in
            Group {
                // onboarding keeps the column: a login form stretched across a 1400pt window reads broken
                if !m.onboarded { OnboardingView().frame(maxWidth: UI_MAX_WIDTH) }
                // Mac + wide iPad windows: sidebar desktop shell, full window, no phone column
                else if wideLayout(width: geo.size.width) { MacShellView() }
                // phone + narrow iPad: content pins itself to the column inside MainView — the shell
                // (tab bar, mini player, edge blur) spans the full window; capping the whole view
                // here left the bottom bars floating in a 700pt island
                else { MainView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(m.theme0.T.screenBg.ignoresSafeArea())
        // toast also visible during onboarding (e.g. iCloud restore feedback)
        .overlay(alignment: .bottom) { if !m.onboarded && !m.toast.isEmpty { ToastView(message: m.toast).padding(.bottom, 60) } }
        // nil under "system": the OS appearance flows through and colorScheme mirrors it into the model
        .preferredColorScheme(m.theme == "system" ? nil : (m.isDark ? .dark : .light))
        .onChange(of: colorScheme, initial: true) { m.systemDark = colorScheme == .dark }
        .task {
            // run heavy init AFTER the first frame (not in App.init) so launch can't black-screen on it
            AppBoot.ensure()
            applyIcon()
            #if DEBUG
            // headless screenshots (sims take no taps): "-uiTestConnect 'url|user|pass'" signs in like onboarding,
            // "-uiTestTab library|discover|search|playlists|settings" opens a tab, "-uiTestTheme light|dark" pins the appearance. Debug builds only.
            let d = UserDefaults.standard
            if let t = d.string(forKey: "uiTestTheme") { m.theme = t }
            if !m.onboarded, let c = d.string(forKey: "uiTestConnect")?.split(separator: "|").map(String.init), c.count == 3 {
                await m.connect(url: c[0], username: c[1], password: c[2], name: nil)
            }
            if let t = d.string(forKey: "uiTestTab").flatMap(Tab.init(rawValue:)) { m.tab = t }
            // "-uiTestAlbum <id>" pushes an album, "-uiTestPlayer 1" / "-uiTestQueue 1" open the player / queue
            if let id = d.string(forKey: "uiTestAlbum") { m.path.append(.album(id)) }
            if d.bool(forKey: "uiTestPlayer") || d.bool(forKey: "uiTestQueue") { m.openPlayer() }
            if d.bool(forKey: "uiTestQueue") { m.showQueue = true }
            #endif
        }
        .onChange(of: m.accentColor) { applyIcon() }
        .onChange(of: m.isDark) { applyIcon() }
        .onChange(of: m.iconSync) { applyIcon() }
        // flush the 0.3s save debounce: a change made right before backgrounding (or a finished
        // download) would be lost if iOS suspends the process before the debounce fires. On
        // .inactive too: the app switcher only makes the app inactive, and a swipe-away there kills
        // it without ever reaching .background
        .onChange(of: scenePhase) { if scenePhase != .active { Persistence.save(m) } }
    }
    private func applyIcon() {
        if m.iconSync { AppIcon.apply(accentHex: m.accentColor, theme: m.isDark ? "dark" : "light") }
        else { AppIcon.apply(accentHex: "#ff5500", theme: "light") }
    }
}

/// Only for background downloads: the system relaunches the app to deliver finished transfers and
/// hands over a completion handler that must run once every event has been processed.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BGDownloads.identifier else { completionHandler(); return }
        BGDownloads.shared.eventsDone = completionHandler
        // a background relaunch: load the model first — it restores the server and the self-signed
        // trust the session's challenge handler checks, and the queued results are filed into it
        _ = AppModel.shared
        _ = BGDownloads.shared.session // reattach: the pending events are delivered to it
    }
}

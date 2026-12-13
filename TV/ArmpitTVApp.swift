import SwiftUI

@main
struct ArmpitTVApp: App {
    @State private var player = TVPlayer.shared
    @State private var prefs = TVPrefs.shared
    @State private var connected: Bool
    @State private var signedOut = false // explicit sign-out → suppress the iCloud auto-connect

    init() {
        TVCreds.hydrate() // keychain + defaults → active client + trust, so browsing works at launch
        NetPath.start() // feeds the offline banner (TVRoot)
        #if DEBUG
        // "-uiTestServer '<base64 server json>'" seeds creds (tooling: sims take no remote input;
        // base64 because NSArgumentDomain plist-parses values that start with "{")
        if let arg = UserDefaults.standard.string(forKey: "uiTestServer"),
           let data = Data(base64Encoded: arg) ?? Optional(Data(arg.utf8)),
           let srv = try? JSONDecoder().decode(Server.self, from: data) {
            TVCreds.store(srv.trusting(legacy: UserDefaults.standard.bool(forKey: "uiTestSelfSigned")))
        }
        #endif
        TVCloudSync.start() // apply the iCloud settings record + observe external changes
        _connected = State(initialValue: activeClient != nil)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if connected {
                    TVRoot { signedOut = true; connected = false }
                } else {
                    TVConnect(onConnected: { connected = true }, autoCloud: !signedOut)
                }
            }
            .environment(player)
            .tint(TE.accent)
            // Top Shelf tap → armpit://album/<id> → play the album. Cold launch works too:
            // TVCreds.hydrate() in init runs before the URL is delivered.
            .onOpenURL { url in
                guard url.scheme == "armpit", url.host == "album", connected, activeClient != nil else { return }
                let id = url.lastPathComponent
                guard !id.isEmpty, id != "/" else { return }
                Task {
                    if let songs = try? await getClient().getAlbum(id).song, !songs.isEmpty {
                        TVPlayer.shared.play(songs, at: 0)
                    } else {
                        // clicking a big artwork tile into silence needs a sign — Now Playing shows it
                        TVPlayer.shared.loadFailed = true
                    }
                }
            }
            .preferredColorScheme(prefs.theme == "system" ? nil : prefs.theme == "dark" ? .dark : .light)
            .background(SystemSchemeReader())
            // headless smoke test: `simctl launch ... -uiTestPlay 1` starts a random song —
            // the simulator accepts no remote key events, so playback can't be driven by script.
            // "-uiTestSong <id>" plays one specific track (lyrics shots need a lyric-bearing song).
            .task {
                guard connected else { return }
                if let sid = uiTestString("uiTestSong"), !sid.isEmpty {
                    var t = SongDTO(id: sid, title: uiTestString("uiTestSongTitle") ?? sid)
                    t.artist = uiTestString("uiTestSongArtist")
                    TVPlayer.shared.play([t], at: 0)
                    return
                }
                // "-uiTestNearEnd 1": keep seeking near each track's end — compresses a
                // track-boundary repro (gapless advance / autoplay) from minutes to seconds
                if uiTestFlag("uiTestNearEnd") {
                    Task {
                        while true {
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            let p = TVPlayer.shared
                            if p.playing, let d = p.current?.duration, d > 20, p.elapsed < Double(d) - 15 { p.seek(Double(d) - 8) }
                        }
                    }
                }
                guard uiTestFlag("uiTestPlay") else { return }
                if let songs = try? await getClient().getRandomSongs(5), !songs.isEmpty {
                    TVPlayer.shared.play(songs, at: 0)
                }
            }
        }
    }
}

/// Feeds the TV's interface style into TVPrefs.systemDark: TE is static and reads prefs, not the
/// environment. With theme "system" the preference is nil, so this sees the TV's own setting.
private struct SystemSchemeReader: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Color.clear.onChange(of: scheme, initial: true) { _, s in TVPrefs.shared.systemDark = s == .dark }
    }
}

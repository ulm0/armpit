import SwiftUI
import WatchKit

// -uiTest* launch hooks (headless screenshots): Debug builds only, a shipped app ignores them
private let uiTestRoute: String? = {
    #if DEBUG
    UserDefaults.standard.string(forKey: "uiTestRoute")
    #else
    nil
    #endif
}()
func uiTestFlag(_ key: String) -> Bool {
    #if DEBUG
    UserDefaults.standard.bool(forKey: key)
    #else
    false
    #endif
}

@main
struct ArmpitWatchApp: App {
    @State private var link = WatchConnector()
    @State private var player = WatchPlayer.shared
    // argument-domain override ("-initialTab 2") so tooling can open a page directly; 0 otherwise
    @State private var tab = UserDefaults.standard.integer(forKey: "initialTab")
    // "-uiTestRoute downloads" deep-links the library for headless screenshots
    @State private var libPath: [LibRoute] = uiTestRoute == "downloads" ? [.downloads] : []
    // which session the Player page follows; shared with Queue so both pages show the same one
    @State private var source: PlayerSource?

    init() {
        WatchCreds.hydrate() // keychain → active client, so the app works with the phone absent
        #if DEBUG
        // "-uiTestServer '<base64 server json>'" seeds creds like a phone push (tooling: sims take
        // no taps; base64 because NSArgumentDomain plist-parses values that start with "{")
        if let arg = UserDefaults.standard.string(forKey: "uiTestServer") {
            let data = Data(base64Encoded: arg) ?? Data(arg.utf8)
            WatchCreds.ingest(data, UserDefaults.standard.bool(forKey: "selfSigned"), hasState: false)
            print("uiTestServer: seeded, client=\((try? getClient()) != nil)")
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                LibraryView(path: $libPath).tag(0)
                PlayerPage(source: $source).tag(1) // on-watch player, or the iPhone's session when that is what plays
                QueueView(source: source).tag(2)
            }
            // horizontal pages: .verticalPage pages with the Digital Crown, which left the player no crown for volume
            .tabViewStyle(.page)
            // the fixed player screens can't scroll (crown = volume): past AX1 the transport falls off
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .environment(link)
            .environment(player)
            // explicit play from a list → show the on-watch player and clear the drill-down
            // (unless tooling pinned a page with -initialTab — screenshots need to stay put)
            .onChange(of: player.playedToken) {
                libPath = []
                if UserDefaults.standard.integer(forKey: "initialTab") == 0 { tab = 1 }
            }
            // the drill-down holds the previous server's ids
            .onChange(of: link.serverGen) { libPath = [] }
            .task {
                #if DEBUG
                // headless screenshot hook (TV's -uiTest pattern): synthetic queue, no server needed.
                // brief delay = play after the first commit, like a real tap (onChange sees the token)
                if UserDefaults.standard.bool(forKey: "uiTestNP") {
                    try? await Task.sleep(for: .seconds(1))
                    player.play([WatchTrack(id: "t1", title: "Fake Empire", artist: "The National", sec: 232, star: true),
                                 WatchTrack(id: "t2", title: "Bloodbuzz Ohio", artist: "The National", sec: 274),
                                 WatchTrack(id: "t3", title: "I Need My Girl", artist: "The National", sec: 245),
                                 WatchTrack(id: "t4", title: "Graceless", artist: "The National", sec: 276)], at: 0)
                }
                // "-uiTestDownload 1": fetch newest album and download it, like the Download button
                if UserDefaults.standard.bool(forKey: "uiTestDownload") {
                    do {
                        guard let album = try await getClient().getAlbumList2("newest", size: 1).first else {
                            print("uiTestDownload: no albums"); return
                        }
                        let songs = try await getClient().getAlbum(album.id).song ?? []
                        print("uiTestDownload: album \(album.id) songs=\(songs.count)")
                        WatchDownloads.shared.download(songs.map(WatchTrack.init))
                    } catch { print("uiTestDownload: fetch failed \(error)") }
                }
                // "-uiTestDownloadSong <id>": download one specific song through WatchDownloads
                if let sid = UserDefaults.standard.string(forKey: "uiTestDownloadSong") {
                    WatchDownloads.shared.download([WatchTrack(id: sid, title: sid)])
                }
                // "-uiTestProbe 1": isolate the transport — dataTask same URL, downloadTask retry,
                // downloadTask against a public https host
                if UserDefaults.standard.bool(forKey: "uiTestProbe") {
                    do {
                        guard let album = try await getClient().getAlbumList2("newest", size: 1).first,
                              let song = try await getClient().getAlbum(album.id).song?.first,
                              let u = try getClient().streamURL(song.id, format: "mp3", maxBitRate: 128)
                        else { print("probe: no track"); return }
                        do {
                            let (d, r) = try await Net.session.data(from: u)
                            print("probe dataTask: \(d.count) bytes status=\((r as? HTTPURLResponse)?.statusCode ?? -1)")
                        } catch { print("probe dataTask FAILED: \(error)") }
                        for i in 1...2 {
                            do {
                                let (tmp, r) = try await Net.session.download(from: u)
                                let sz = (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int) ?? -1
                                print("probe downloadTask #\(i): \(String(describing: sz)) bytes status=\((r as? HTTPURLResponse)?.statusCode ?? -1)")
                            } catch { print("probe downloadTask #\(i) FAILED: \(error)") }
                        }
                        do {
                            let (tmp, r) = try await Net.session.download(from: URL(string: "https://www.apple.com/library/test/success.html")!)
                            let sz = (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int) ?? -1
                            print("probe https downloadTask: \(String(describing: sz)) bytes status=\((r as? HTTPURLResponse)?.statusCode ?? -1)")
                        } catch { print("probe https downloadTask FAILED: \(error)") }
                    } catch { print("probe: fetch failed \(error)") }
                }
                #endif
            }
        }
        // background download finished while the app was dead: recreating the shared session
        // (same identifier) reattaches it so the pending delegate events deliver
        .backgroundTask(.urlSession(WatchDownloads.sessionId)) {
            await MainActor.run { _ = WatchDownloads.shared }
        }
    }
}

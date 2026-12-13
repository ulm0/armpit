import XCTest
@testable import Armpit

// An automatic iCloud merge (a peer device's prefs) must not switch this device's server, and
// re-applying the same server must not throw away the probed client state.
@MainActor final class ServerSwitchSafetyTests: XCTestCase {
    private var savedDefaults: UserDefaults!
    override func tearDown() { Persistence.defaults = savedDefaults; super.tearDown() }
    override func setUp() {
        super.setUp()
        savedDefaults = Persistence.defaults
        let name = "armpit-tests"
        UserDefaults(suiteName: name)!.removePersistentDomain(forName: name)
        Persistence.defaults = UserDefaults(suiteName: name)!
    }
    private let a = Server(id: "a", name: "A", url: "https://a", username: "u", token: "", salt: "")
    private let b = Server(id: "b", name: "B", url: "https://b", username: "u", token: "", salt: "")

    func testAutoMergeKeepsThisDevicesServerButSyncsTheList() {
        var peer = PersistedState(); peer.server = b; peer.servers = [a, b]; peer.theme = "dark"
        let c = ICloud.forAutoMerge(peer, activeServer: a)
        XCTAssertNil(c.server)
        XCTAssertEqual(c.servers?.map(\.id), ["a", "b"])
        XCTAssertEqual(c.theme, "dark")
    }

    func testActiveServerEditedOrRemovedElsewhereFollows() {
        var edited = a; edited.urls = ["https://a", "https://a2"]
        var peer = PersistedState(); peer.servers = [edited, b]
        XCTAssertEqual(ICloud.forAutoMerge(peer, activeServer: a).server?.urls, ["https://a", "https://a2"])
        peer.servers = [a, b] // unchanged copy: no switch, no new client
        XCTAssertNil(ICloud.forAutoMerge(peer, activeServer: a).server)
        peer.servers = [b] // removed elsewhere
        XCTAssertEqual(ICloud.forAutoMerge(peer, activeServer: a).server?.id, "b")
    }

    func testFreshDeviceAdoptsTheCloudServer() {
        var peer = PersistedState(); peer.server = b
        XCTAssertEqual(ICloud.forAutoMerge(peer, activeServer: nil).server?.id, "b")
    }

    func testReapplyingTheSameServerKeepsTheClient() {
        let m = AppModel()
        m.server = Credentials.attach(a)
        serverExtensions = ["transcoding"]
        var p = PersistedState(); p.server = a
        Persistence.apply(p, to: m)
        XCTAssertEqual(serverExtensions, ["transcoding"], "same server: no new client, probe results kept")
    }
}

/// Adding a second server makes it active: the old server's queue must go with the switch (its
/// song ids name unrelated songs on the new server). Needs the :4562 stub (scripts/test-stubs.py).
@MainActor final class AddServerQueueTests: XCTestCase {
    func testAddingAServerWhilePlayingDropsTheOldQueue() async throws {
        guard (try? await URLSession(configuration: .ephemeral).data(from: URL(string: "http://127.0.0.1:4562/rest/ping")!)) != nil
        else { throw XCTSkip("no stub on :4562") }
        let m = AppModel.shared
        let saved = (m.server, m.servers, m.queue, m.started, activeClient)
        let old = Server(id: "old-\(UUID().uuidString)", name: "old", url: "https://old.invalid", username: "u", token: "t", salt: "s")
        m.server = old; m.servers = [old]
        m.queue = [QTrack(id: "s1", title: "Luz", artist: "", sec: 1, dur: "0:01", color: "#000000", coverArt: nil, star: false,
                          albumId: nil, artistId: nil, fmt: nil, bitRate: nil, sampleRate: nil, rgDb: nil)]
        m.started = true
        defer {
            for s in m.servers where s.id != old.id { Credentials.delete(s) }
            m.server = saved.0; m.servers = saved.1; m.queue = saved.2; m.started = saved.3; activeClient = saved.4
        }
        await m.saveServer(editingId: nil, name: "new", urls: ["http://127.0.0.1:4562"], username: "u", password: "pw")
        XCTAssertEqual(m.connectError, "")
        XCTAssertNotEqual(m.server?.id, old.id, "the new server is active")
        XCTAssertTrue(m.queue.isEmpty, "the old server's queue is gone")
        XCTAssertFalse(m.started)
    }
}

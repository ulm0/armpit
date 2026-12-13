#if canImport(CarPlay)
import CarPlay
import UIKit

// CarPlay audio scene: tab bar (Discover / Albums / Playlists / Artists) of browse lists, tap a
// track → play + Now Playing. The phone stays the audio source; this is just another remote UI.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPInterfaceControllerDelegate, CPNowPlayingTemplateObserver {
    private var interfaceController: CPInterfaceController?
    // browse-tab loaders keyed by template: tabs (re)populate when they appear, so a fetch that
    // failed at connect (locked phone, server briefly down, signed in later) heals itself
    private var loaders: [CPListTemplate: () async throws -> [CPListItem]] = [:]
    private var loaded = Set<CPListTemplate>()
    private var loading = Set<CPListTemplate>()
    private var loadedServer: String?   // switching servers on the phone must invalidate every tab

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        interfaceController.delegate = self
        // root template FIRST — CarPlay renders only a bare title bar until it exists, so nothing
        // (service boot, Now Playing config) may run before it
        let tabs = CPTabBarTemplate(templates: [ // NOTE: audio apps hard-cap at 4 tabs
            browseTab(String(localized: "Discover"), "sparkles") { [weak self] in
                guard let self else { return [] }
                // downloads / radio / podcasts lead: the tab cap is 4, and none of them had a surface here
                return self.extraRows() + (try await DataStore.discover().map { sec in self.discoverRow(sec) })
            },
            browseTab(String(localized: "Albums"), "square.stack") { [weak self] in
                guard let self else { return [] }
                return try await DataStore.albums(sort: "name").map { a in self.albumRow(a) }
            },
            browseTab(String(localized: "Playlists"), "music.note.list") { [weak self] in
                guard let self else { return [] }
                return try await DataStore.playlists().map { p in self.playlistRow(p) }
            },
            browseTab(String(localized: "Artists"), "music.mic") { [weak self] in
                guard let self else { return [] }
                return try await DataStore.artists(sort: "name").map { a in self.artistRow(a) }
            },
        ])
        interfaceController.setRootTemplate(tabs, animated: false) { [weak self] _, _ in
            // populate only after the root is attached — updateSections on a template the system
            // hasn't laid out yet can render nothing (templateDidAppear retries cover the rest)
            guard let self else { return }
            for t in tabs.templates.compactMap({ $0 as? CPListTemplate }) { self.populateTab(t) }
        }
        // CarPlay can launch the process with the phone UI never appearing — boot services here too
        AppBoot.ensure()
        // configure Now Playing before it can show: the system may jump straight onto it
        let np = CPNowPlayingTemplate.shared
        np.isUpNextButtonEnabled = true      // the app has a first-class queue on every other surface
        np.isAlbumArtistButtonEnabled = true // tap the title to browse the album (Siri/shuffle starts)
        np.add(self)
        updateNPButtons()
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        self.interfaceController = nil
        CPNowPlayingTemplate.shared.remove(self)
        loaders = [:]; loaded = []; loading = []; loadedServer = nil
    }

    // MARK: CPInterfaceControllerDelegate — lazy/retrying tab population
    func templateDidAppear(_ aTemplate: CPTemplate, animated: Bool) {
        guard let t = aTemplate as? CPListTemplate, loaders[t] != nil else { return }
        // a mid-drive server switch on the phone otherwise leaves every tab on the old library
        if AppModel.shared.server?.id != loadedServer { loaded = []; loadedServer = AppModel.shared.server?.id }
        guard !loaded.contains(t) else { return }
        populateTab(t)
    }

    // MARK: CPNowPlayingTemplateObserver
    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        let m = AppModel.shared
        let rows = m.queue.enumerated().filter { $0.offset > m.queueIndex }.prefix(CPListTemplate.maximumItemCount).map { i, t -> CPListItem in
            let item = CPListItem(text: t.title, detailText: t.artist)
            setArt(item, t.coverArt, swatchHex: t.color)
            item.handler = { _, done in Playback.shared.jumpTo(i, id: t.id); done() }
            return item
        }
        let t = CPListTemplate(title: String(localized: "Up Next"), sections: [CPListSection(items: Array(rows))])
        t.emptyViewTitleVariants = [String(localized: "Nothing here yet")]
        interfaceController?.pushTemplate(t, animated: true, completion: nil)
    }
    private var albumLoading = false // a double tap during the fetch must not push two lists
    func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        let m = AppModel.shared
        guard !albumLoading, let id = m.npTrack?.albumId else { return }
        albumLoading = true
        // the list is titled by the album, which the queue track doesn't carry, and a template's
        // title is fixed at init: fetch first, then push
        Task {
            defer { albumLoading = false }
            let view = try? await DataStore.album(id)
            let t = CPListTemplate(title: view?.album.title ?? "", sections: [])
            if let view {
                t.updateSections([CPListSection(items: Array(trackRows(view.tracks).prefix(CPListTemplate.maximumItemCount)))])
            } else {
                t.emptyViewTitleVariants = [String(localized: "Couldn't load")]
            }
            interfaceController?.pushTemplate(t, animated: true, completion: nil)
        }
    }

    /// Now Playing may already be in the stack (album button → track row): pushing it a second
    /// time is rejected by CarPlay, so pop back to it instead.
    private func showNowPlaying() {
        guard let ic = interfaceController else { return }
        let np = CPNowPlayingTemplate.shared
        if ic.templates.contains(where: { $0 === np }) { ic.pop(to: np, animated: true, completion: nil) }
        else { ic.pushTemplate(np, animated: true, completion: nil) }
    }

    /// shuffle + repeat + favorite (the button set caps at 5).
    /// ponytail: refreshed on connect and on tap only — the star can lag a track change in the car.
    private func updateNPButtons() {
        let m = AppModel.shared
        let starred = m.npTrack?.star ?? false
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([
            CPNowPlayingShuffleButton { _ in Playback.shared.toggleShuffle() },
            CPNowPlayingRepeatButton { _ in Playback.shared.cycleRepeat() },
            CPNowPlayingImageButton(image: UIImage(systemName: starred ? "star.fill" : "star") ?? UIImage()) { [weak self] _ in self?.toggleStar() },
        ])
    }
    /// Same optimistic flip + rollback as PlayerView.toggleStar.
    private func toggleStar() {
        let m = AppModel.shared
        guard let cur = m.npTrack else { return }
        let v = !cur.star
        m.setQueueStar(cur.id, v); updateNPButtons()
        Task {
            do { try await (v ? getClient().star(cur.id, type: "song") : getClient().unstar(cur.id, type: "song")); m.bumpData() } // bump-on-confirm (see PlayerView.toggleStar)
            catch { m.setQueueStar(cur.id, !v); self.updateNPButtons() }
        }
    }

    // MARK: templates
    /// Browse tab shown empty immediately (CarPlay launch must not block on the network);
    /// rows land via populateTab when the root attaches / the tab appears.
    private func browseTab(_ title: String, _ symbol: String, _ rows: @escaping () async throws -> [CPListItem]) -> CPListTemplate {
        let t = CPListTemplate(title: title, sections: [])
        t.tabImage = UIImage(systemName: symbol)
        t.emptyViewTitleVariants = [String(localized: "Loading…")]
        loaders[t] = rows
        return t
    }
    private func populateTab(_ t: CPListTemplate) {
        guard let rows = loaders[t], !loading.contains(t) else { return }
        loading.insert(t)
        Task {
            defer { loading.remove(t) }
            do {
                let items = Array(try await rows().prefix(CPListTemplate.maximumItemCount))
                t.updateSections(items.isEmpty ? [] : [CPListSection(items: items)])
                t.emptyViewTitleVariants = [String(localized: "Nothing here yet")]
                loaded.insert(t)
            } catch {
                // no connectivity in the car is the common case — downloads still play
                let offline = self.offlineRow().map { [CPListSection(items: [$0])] } ?? []
                t.updateSections(offline)
                t.emptyViewTitleVariants = [AppModel.shared.server == nil
                    ? String(localized: "Open Armpit on iPhone to sign in")
                    : String(localized: "Couldn't load")]
            }
        }
    }
    /// Pushed lists (album/playlist/artist contents): one-shot fetch, fresh on every push.
    private func populate(_ t: CPListTemplate, _ rows: @escaping () async throws -> [CPListItem]) {
        t.emptyViewTitleVariants = [String(localized: "Loading…")]
        Task {
            do {
                let items = Array(try await rows().prefix(CPListTemplate.maximumItemCount))
                t.updateSections(items.isEmpty ? [] : [CPListSection(items: items)])
                t.emptyViewTitleVariants = [String(localized: "Nothing here yet")]
            } catch {
                t.updateSections([])
                t.emptyViewTitleVariants = [String(localized: "Couldn't load")]
            }
        }
    }

    // MARK: rows
    /// Downloads + radio + podcasts — none of them had any CarPlay surface, and the tab bar is full.
    private func extraRows() -> [CPListItem] {
        var rows = offlineRow().map { [$0] } ?? []
        rows.append(pushListRow(String(localized: "Radio"), detail: nil) { [weak self] in
            guard let self else { return [] }
            return try await DataStore.radios().map { r in
                let item = CPListItem(text: r.name, detailText: r.sub)
                self.setArt(item, nil, swatchHex: swatch(r.id))
                item.handler = { [weak self] _, done in
                    Playback.shared.playRadio(r)
                    self?.showNowPlaying()
                    done()
                }
                return item
            }
        })
        if !AppModel.shared.podcastsUnsupported { // Navidrome answers every podcast endpoint 501
            rows.append(pushListRow(String(localized: "Podcasts"), detail: nil) { [weak self] in
                guard let self else { return [] }
                return try await DataStore.podcasts().map { p in self.podcastRow(p) }
            })
        }
        return rows
    }
    /// Non-nil only when this server actually has downloads.
    private func offlineRow() -> CPListItem? {
        let off = AppModel.shared.offlineForServer
        guard !off.isEmpty else { return nil }
        let tracks = DataStore.mapOffline(off)
        return pushListRow(String(localized: "Downloads"), detail: String(localized: "\(tracks.count) tracks")) { [weak self] in
            self?.trackRows(tracks) ?? []
        }
    }
    private func podcastRow(_ p: UPodcast) -> CPListItem {
        let item = pushListRow(p.title, detail: String(localized: "\(p.eps) episodes")) { [weak self] in
            guard let self else { return [] }
            let view = try await DataStore.podcast(p.id)
            return view.episodes.map { e in
                let row = CPListItem(text: e.title, detailText: "\(e.date) · \(e.dur)")
                self.setArt(row, view.coverArt, swatchHex: view.color)
                row.handler = { [weak self] _, done in
                    Playback.shared.playEpisode(title: e.title, podTitle: view.title, art: view.coverArt ?? "", streamId: e.streamId)
                    self?.showNowPlaying()
                    done()
                }
                return row
            }
        }
        setArt(item, p.coverArt, swatchHex: p.color)
        return item
    }
    /// Disclosure row that pushes a list built on tap (fresh every push, like `populate`).
    private func pushListRow(_ text: String, detail: String?, _ rows: @escaping () async throws -> [CPListItem]) -> CPListItem {
        let item = CPListItem(text: text, detailText: detail)
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, done in
            guard let self else { done(); return }
            let t = CPListTemplate(title: text, sections: [])
            self.populate(t, rows)
            self.interfaceController?.pushTemplate(t, animated: true, completion: nil)
            done()
        }
        return item
    }

    private func albumRow(_ a: UAlbum) -> CPListItem {
        pushRow(text: a.title, detail: a.artist, coverArt: a.coverArt, swatchHex: a.color, childTitle: a.title) {
            try await DataStore.album(a.id).tracks
        }
    }
    private func playlistRow(_ p: UPlaylist) -> CPListItem {
        pushRow(text: p.name, detail: String(localized: "\(p.count) tracks"), coverArt: p.coverArt, swatchHex: p.color, childTitle: p.name) {
            try await DataStore.playlistTracks(p.id)
        }
    }
    private func artistRow(_ a: UArtist) -> CPListItem {
        let item = CPListItem(text: a.name, detailText: String(localized: "\(a.albums) albums"))
        item.accessoryType = .disclosureIndicator
        setArt(item, a.coverArt, swatchHex: a.color, circular: true) // phone parity: artists are circles
        item.handler = { [weak self] _, done in
            guard let self else { done(); return }
            let t = CPListTemplate(title: a.name, sections: [])
            self.populate(t) { [weak self] in
                guard let self else { return [] }
                return try await DataStore.artist(a.id).albums.map { alb in self.albumRow(alb) }
            }
            self.interfaceController?.pushTemplate(t, animated: true, completion: nil)
            done()
        }
        return item
    }
    /// Discover rail → list of its albums (already fetched — no second network trip).
    private func discoverRow(_ sec: DataStore.DiscoverSection) -> CPListItem {
        let item = CPListItem(text: sec.title, detailText: String(localized: "\(sec.albums.count) albums"))
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, done in
            guard let self else { done(); return }
            let rows = sec.albums.prefix(CPListTemplate.maximumItemCount).map { self.albumRow($0) }
            let t = CPListTemplate(title: sec.title, sections: [CPListSection(items: Array(rows))])
            self.interfaceController?.pushTemplate(t, animated: true, completion: nil)
            done()
        }
        return item
    }

    /// Row that pushes a track list; tapping a track plays it and shows Now Playing.
    private func pushRow(text: String, detail: String, coverArt: String?, swatchHex: String, childTitle: String,
                         _ tracks: @escaping () async throws -> [UTrack]) -> CPListItem {
        let item = CPListItem(text: text, detailText: detail)
        item.accessoryType = .disclosureIndicator
        setArt(item, coverArt, swatchHex: swatchHex)
        item.handler = { [weak self] _, done in
            guard let self else { done(); return }
            let t = CPListTemplate(title: childTitle, sections: [])
            self.populate(t) { [weak self] in
                guard let self else { return [] }
                return self.trackRows(try await tracks())
            }
            self.interfaceController?.pushTemplate(t, animated: true, completion: nil)
            done()
        }
        return item
    }
    /// The QUEUE is the whole list — only the visible ROWS are capped (a playlist past the cap used
    /// to stop dead mid-drive); "More…" pages the rest. Page one leads with Play all / Shuffle.
    private func trackRows(_ tracks: [UTrack], from: Int = 0, queue: [QTrack]? = nil) -> [CPListItem] {
        let q = queue ?? tracks.map(DataStore.toQ)
        var items: [CPListItem] = []
        if from == 0, !q.isEmpty {
            items.append(actionRow(String(localized: "Play all"), "play.fill") { Playback.shared.play(q, 0) })
            items.append(actionRow(String(localized: "Shuffle"), "shuffle") { Playback.shared.playShuffled(q) })
        }
        let end = min(from + CPListTemplate.maximumItemCount - items.count - 1, tracks.count) // -1: room for "More…"
        for i in from..<max(from, end) {
            let t = tracks[i]
            let item = CPListItem(text: t.title, detailText: t.artist)
            setArt(item, t.coverArt, swatchHex: t.color)
            // ponytail: indicator set at build time only, no observation — good enough in the car
            if t.id == AppModel.shared.queue[safe: AppModel.shared.queueIndex]?.id, AppModel.shared.started {
                item.isPlaying = true
                item.playingIndicatorLocation = .trailing
            }
            item.handler = { [weak self] _, done in
                Playback.shared.play(q, i)
                self?.showNowPlaying()
                done()
            }
            items.append(item)
        }
        if end < tracks.count {
            // next page replaces this list in place: pushing stacked a template per page
            let more = CPListItem(text: String(localized: "More…"), detailText: nil)
            more.handler = { [weak self] _, done in
                if let self, let t = self.interfaceController?.topTemplate as? CPListTemplate {
                    t.updateSections([CPListSection(items: self.trackRows(tracks, from: end, queue: q))])
                }
                done()
            }
            items.append(more)
        }
        return items
    }
    /// Play all / Shuffle: every mainstream CarPlay app leads a track list with these.
    private func actionRow(_ text: String, _ symbol: String, _ run: @escaping () -> Void) -> CPListItem {
        let item = CPListItem(text: text, detailText: nil, image: UIImage(systemName: symbol))
        item.handler = { [weak self] _, done in
            run()
            self?.showNowPlaying()
            done()
        }
        return item
    }

    // MARK: artwork (via ArtCache/Net.session — plain URLSession would reject self-signed certs)
    /// Immediate flat swatch placeholder (the phone's Art component look), replaced by the cover
    /// when it lands — rows are never bare text while art loads or is missing.
    private func setArt(_ item: CPListItem, _ coverArt: String?, swatchHex: String, circular: Bool = false) {
        let pt = CPListItem.maximumImageSize
        let scale = interfaceController?.carTraitCollection.displayScale ?? 2
        let f = UIGraphicsImageRendererFormat(); f.scale = scale
        func draw(_ body: (CGRect) -> Void) -> UIImage {
            UIGraphicsImageRenderer(size: pt, format: f).image { _ in
                let r = CGRect(origin: .zero, size: pt)
                if circular { UIBezierPath(ovalIn: r).addClip() }
                body(r)
            }
        }
        item.setImage(draw { r in UIColor(hex: swatchHex).setFill(); UIRectFill(r) })
        guard let coverArt else { return }
        Task {
            await ArtCache.ensure(coverArt) // no-op if already on disk / in flight
            guard let url = Downloads.localCoverURL(coverArt) ?? ArtCache.localArt(coverArt),
                  let img = await ArtMem.decode(url) else { return } // keep the swatch
            item.setImage(draw { r in img.draw(in: r) }) // covers are square — plain fill is fine
        }
    }
}

private extension UIColor {
    convenience init(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var v: UInt64 = 0
        Scanner(string: h).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                  blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}
#endif

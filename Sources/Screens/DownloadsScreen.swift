import SwiftUI

// Port of src/screens/Downloads.tsx

struct DownloadsView: View {
    private var m: AppModel { AppModel.shared }
    @State private var free = ""
    @State private var allServers = false
    @State private var confirmingId: String?   // deleting a big offline file on one tap is destructive
    // memoized: sorting the whole offline library on every redraw (each confirm tap, progress tick) was body-time work
    @State private var items: [OfflineItem] = []
    @State private var hasForeign = false

    var body: some View {
        let th = m.theme0
        let used = items.reduce(0) { $0 + $1.size }
        let total = String(localized: "\(Downloads.bytesLabel(used)) used") + (free.isEmpty ? "" : " · \(free)")
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                squareKey("‹", th, label: "Back") { m.goBack() }
                mono("Offline", 10, tracking: 3).foregroundStyle(th.accentText)
            }.padding(.bottom, 4)
            displayText("downloads").foregroundStyle(th.T.ink).padding(.bottom, 6)
            mono(total, 10, tracking: 0.5).foregroundStyle(th.T.muted).padding(.bottom, hasForeign ? 12 : 20)

            // a running batch was visible only as a toast every 10 tracks — and couldn't be stopped
            let prog = Downloads.progress
            if prog.total > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        mono(String(localized: "downloading \(prog.done)/\(prog.total)"), 10, tracking: 1).foregroundStyle(th.T.ink)
                        Spacer()
                        Button { Downloads.cancelAll() } label: {
                            mono("CANCEL", 10, tracking: 1.5).foregroundStyle(th.danger).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(Text("Cancel downloads"))
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2).fill(th.trackOff)
                            RoundedRectangle(cornerRadius: 2).fill(th.accent).frame(width: g.size.width * CGFloat(prog.done) / CGFloat(max(1, prog.total)))
                        }
                    }.frame(height: 3).accessibilityHidden(true) // the count above says it
                }
                .padding(.horizontal, 14).padding(.bottom, 12).padding(.top, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(th.T.keyBorder, lineWidth: 1))
                .padding(.bottom, 16)
            }

            if hasForeign { // only when another server actually left files here
                HStack(spacing: 6) {
                    scopeChip("this server", on: !allServers, th) { allServers = false }
                    scopeChip("all servers", on: allServers, th) { allServers = true }
                }.padding(.bottom, 16)
            }

            LazyVStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, o in
                    let foreign = allServers && !o.belongs(to: m.server?.id)
                    let arm = confirmingId == o.id
                    HStack(spacing: 14) {
                        // the screen that holds your offline music was a dead end for playback —
                        // mapOffline sorts exactly like `items`, so the tapped row is index i
                        Button { Playback.shared.play(DataStore.mapOffline(scoped()).map(DataStore.toQ), i) } label: {
                            HStack(spacing: 14) {
                                Art(color: o.color, coverArt: o.coverArt, size: 46, radius: 3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.title).dataFont(15).foregroundStyle(th.T.ink).lineLimit(1)
                                    mono(o.artist + (foreign ? " · \(serverName(o.serverId))" : ""), 9.5, tracking: 0.3, upper: false, verbatim: true).foregroundStyle(foreign ? th.accentText : th.T.muted)
                                }
                                Spacer(minLength: 6)
                                mono(Downloads.bytesLabel(o.size), 10, tracking: 0, upper: false).foregroundStyle(th.T.muted)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        // two-tap: the file is only re-downloadable over the network
                        Button {
                            if arm { Downloads.removeOffline(o.id); confirmingId = nil }
                            else { confirmingId = o.id; Task { try? await Task.sleep(for: .seconds(4)); if confirmingId == o.id { confirmingId = nil } } }
                        } label: {
                            Icon(name: "trash", size: 17, color: arm ? th.danger : th.T.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(arm ? Text("tap again to delete") : Text(iconLabel("trash")))
                    }
                    .padding(.vertical, 12).padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 4).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 4).stroke(arm ? th.danger : th.T.keyBorder, lineWidth: 1))
                }
                if items.isEmpty {
                    mono("No downloads yet. Tap ⤓ on an album, or Download in a track's ⋯ menu, to save for offline.", 9.5, tracking: 0.5, upper: false)
                        .foregroundStyle(th.T.muted).lineSpacing(4).padding(.vertical, 8)
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, 4)
        .onChange(of: m.offline.count, initial: true) { refresh() }
        .onChange(of: allServers) { refresh() }
        .onChange(of: m.server?.id) { refresh() }
        .task {
            if let cap = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, cap > 0 {
                free = Downloads.bytesLabel(Int(cap)) + NSLocalizedString(" free", comment: "")
            }
        }
    }

    private func scoped() -> [String: OfflineItem] {
        allServers && m.offline.count != m.offlineForServer.count ? m.offline : m.offlineForServer
    }
    // shortcut: keyed on the offline COUNT, so an in-place item edit (same count) shows on next change/visit
    private func refresh() {
        let all = m.offline, mine = m.offlineForServer
        hasForeign = all.count != mine.count
        // Dictionary.values order is arbitrary and reshuffles on every mutation/launch — sort for stable rows
        items = (allServers && hasForeign ? all : mine).values.sorted { ($0.title, $0.artist) < ($1.title, $1.artist) }
    }

    private func serverName(_ id: String?) -> String {
        id.flatMap { sid in m.servers.first { $0.id == sid }?.name } ?? String(localized: "removed server")
    }

    private func scopeChip(_ label: String, on: Bool, _ th: Theme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            mono(label, 9, tracking: 1).foregroundStyle(on ? th.onAccent : th.T.muted)
                .padding(.horizontal, 12).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 3).fill(on ? th.accent : th.T.panel))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? .clear : th.T.keyBorder, lineWidth: 1))
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

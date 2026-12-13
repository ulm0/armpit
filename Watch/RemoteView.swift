import SwiftUI
import UIKit

// Phone remote (renamed from NowPlayingView — WatchKit's system NowPlayingView collides).
// TE composition like the local player; the accent mirrors the phone's live accent.
// Only shown while the phone has a track (PlayerPage falls back to the local player otherwise).
struct RemoteView: View {
    @Environment(WatchConnector.self) private var link
    @Environment(\.isLuminanceReduced) private var dim
    var flip: (() -> Void)? = nil // non-nil when the watch also has a session to switch to
    // Digital Crown = the iPhone's volume (0...1); mirrors the level the phone reports
    @State private var crown = 0.5

    var body: some View {
        let np = link.np
        // fixed screen like the local player (and Apple Music's)
        VStack(spacing: 3) {
            artwork
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topLeading) { SourceTag(active: .phone, flip: flip) }
                .overlay(alignment: .trailing) {
                    // older phone builds don't send the modes: no tiles rather than dead ones
                    if let sh = link.phoneShuffle, let rp = link.phoneRepeat, link.reachable {
                        ModeTiles(shuffle: sh, repeatMode: rp, compact: true,
                                  toggleShuffle: { link.sendMode("shuffle") }, cycleRepeat: { link.sendMode("repeat") })
                    }
                }
            Text(np.title).dataFont(13).foregroundStyle(TE.ink)
                .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
            if link.reachable {
                HStack(spacing: 4) {
                    Text(np.artist).font(wmono(10)).foregroundStyle(TE.accentText).lineLimit(1).minimumScaleFactor(0.85)
                    StarKey(on: np.star) { link.send(.star) }
                }
            } else {
                // dimmed alone reads as "the app is broken"; name the actual reason
                mono("iPhone unreachable", 9, upper: false).foregroundStyle(TE.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            controls
        }
        .padding(.horizontal, 6).padding(.bottom, 2)
        // the crown is free (horizontal pages): it sets the iPhone's output volume
        // always focusable: a view that starts unfocusable (launch, phone out of range) may
        // never get focus back, leaving the crown dead
        .focusable()
        .digitalCrownRotation($crown, from: 0, through: 1, by: 0.0625, sensitivity: .medium,
                              isContinuous: false, isHapticFeedbackEnabled: true)
        .onAppear { crown = np.volume ?? crown }
        .onChange(of: np.volume) { _, v in if let v { crown = v } }
        .onChange(of: crown) { _, v in
            // out of range, or no volume in the snapshot (a phone build that ignores "vol"):
            // the level can't be sent — hold the crown on the known level instead of
            // moving a bar that changes nothing
            guard volumeLive, let known = link.np.volume else {
                if let known = link.np.volume, crown != known { crown = known }
                return
            }
            // echo guard: a phone-pushed level also lands in `crown` — don't send it back
            if abs(v - known) > 0.001 { link.sendVolume(v) }
        }
        .teScreen()
        // same native-style bar as the on-watch player, showing the iPhone's level
        .overlay(alignment: .topTrailing) {
            if volumeLive { VolumeHUD(level: crown).ignoresSafeArea() }
        }
    }

    private var volumeLive: Bool { link.reachable && link.np.volume != nil }

    private var artwork: some View {
        ZStack {
            // no cover = flat palette swatch, like the phone's Art (DESIGN "Placeholder art")
            RoundedRectangle(cornerRadius: 3).fill(Color(hexW: artSwatch(link.np.trackKey)))
            if let d = link.artData, link.artKey == link.np.trackKey, let ui = UIImage(data: d) {
                Image(uiImage: ui).resizable().scaledToFill()
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(TE.hair, lineWidth: 1))
    }

    private var controls: some View {
        // only this row ticks (interpolated progress between phone pushes) — a whole-view clock
        // re-decoded the artwork jpeg every half second. Always-On: once a minute is plenty.
        TimelineView(.periodic(from: .now, by: dim ? 60 : 0.5)) { _ in
            let d = link.np.duration
            // taps out of range are queued briefly (see WatchConnector.send), so the row stays tappable
            TransportRow(playing: link.np.playing && !link.stale, frac: d > 0 ? link.elapsed / d : 0, duration: d,
                         prev: { link.send(.prev) }, toggle: { link.send(.toggle) }, next: { link.send(.next) },
                         seek: { link.sendSeek($0) })
        }
        .opacity(link.reachable ? 1 : 0.4)
    }
}

extension Color {
    // hex → Color for the watch (mirrors the phone's accent; no shared Theme code on watchOS)
    init(hexW: String) {
        var h = hexW.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6 else { self.init(hexW: Tok.accents[0]); return } // malformed → default accent
        var v: UInt64 = 0; Scanner(string: h).scanHexInt64(&v)
        self = Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

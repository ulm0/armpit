import SwiftUI

// Up Next rebuilt to mirror the phone's queue sheet (Sources/Screens/Player.swift QueueView):
// TVTitle header with CLEAR, "Now" card (accent tint + live EQ bars), numbered upcoming rows
// with hairlines, AutoPlay row at the end. Select an upcoming row to jump within the queue.

struct QueueView: View {
    @Environment(TVPlayer.self) private var player
    @State private var confirmClear = false

    var body: some View {
        let upNext = Array(player.queue.enumerated()).filter { $0.offset > player.index }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 24) {
                TVTitle("Queue", "Up next") // the lowercase literal missed the key that ships in all four tables
                Spacer(minLength: 0)
                if !upNext.isEmpty {
                    // destructive + one stray click away while focus-scrolling: confirm, danger-styled
                    Button { confirmClear = true } label: {
                        Text("clear").font(tvMono(22)).textCase(.uppercase).tracking(2)
                            .foregroundStyle(TE.danger)
                            .padding(.horizontal, 28).frame(height: 56)
                    }
                    .buttonStyle(TEButtonStyle())
                }
            }
            .padding(.horizontal, 64).padding(.top, 30)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let t = player.current {
                        sectionLabel("Now")
                        nowCard(t)
                    }
                    sectionLabel("Queue · \(upNext.count) tracks").padding(.top, 36)
                    ForEach(upNext, id: \.offset) { i, t in row(i, t, last: i == player.queue.count - 1) }
                    if !upNext.isEmpty { TVHoldHint() }
                    autoPlayRow.padding(.top, 24)
                }
                .padding(.horizontal, 64).padding(.vertical, 40)
            }
            .scrollClipDisabled()
        }
        .teScreen()
        .alert("Clear up next?", isPresented: $confirmClear) {
            Button("clear", role: .destructive) { player.clearUpNext() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func sectionLabel(_ key: LocalizedStringKey) -> some View {
        Text(key).font(tvMono(22)).textCase(.uppercase).tracking(3).foregroundStyle(TE.muted)
            .padding(.bottom, 12)
    }

    /// current track: accent-tinted card with the phone's animated EQ bars
    private func nowCard(_ t: SongDTO) -> some View {
        Button { player.toggle() } label: {
            HStack(spacing: 28) {
                TVArt(coverArt: t.coverArt, px: 200)
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                VStack(alignment: .leading, spacing: 6) {
                    Text(t.title).font(.system(size: 28)).foregroundStyle(TE.ink).lineLimit(1)
                    Text(t.artist ?? "").font(tvMono(22)).foregroundStyle(TE.accentText).lineLimit(1)
                }
                Spacer(minLength: 0)
                if player.playing { TVEqBars() }
                Text(mmss(Double(t.duration ?? 0))).font(tvMono(22)).foregroundStyle(TE.muted)
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 4).fill(TE.accent.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(TE.accent.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
    }

    private func row(_ i: Int, _ t: SongDTO, last: Bool) -> some View {
        // jump(to:), not play(): play() would reshuffle the whole queue when shuffle is on
        Button { player.jump(to: i) } label: {
            HStack(spacing: 28) {
                Text(String(format: "%02d", i + 1)).font(tvMono(22)).foregroundStyle(TE.muted)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(.system(size: 28)).foregroundStyle(TE.ink).lineLimit(1)
                    Text(t.artist ?? "").font(tvMono(22)).foregroundStyle(TE.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(mmss(Double(t.duration ?? 0))).font(tvMono(22)).foregroundStyle(TE.muted)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .overlay(alignment: .bottom) { Rectangle().fill(TE.hair).frame(height: 1) }
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
        .trackMenu(t, player: player, onRemove: { player.remove(at: i) },
                   onMoveUp: i > player.index + 1 ? { player.move(from: i, to: i - 1) } : nil,
                   onMoveDown: last ? nil : { player.move(from: i, to: i + 1) }) { player.setStarred(t.id, $0) }
    }

    // AutoPlay lives with the queue, like the phone (row at the end of Up Next)
    private var autoPlayRow: some View {
        Button { player.autoplay.toggle() } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "AutoPlay").font(.system(size: 28)).foregroundStyle(TE.ink)
                    Text("keep playing similar").font(tvMono(22)).foregroundStyle(TE.muted)
                }
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    Rectangle().fill(player.autoplay ? TE.accent : TE.hair).frame(width: 10, height: 10)
                    Text(verbatim: player.autoplay ? "ON" : "OFF").font(tvMono(22))
                        .foregroundStyle(player.autoplay ? TE.accentText : TE.muted)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .buttonStyle(TEButtonStyle(filled: false, scale: 1.01))
    }
}

/// the phone's EqBars (Sources/Screens/Player.swift — iOS-only file), scaled for the room
struct TVEqBars: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(TE.accent).frame(width: 6, height: 30)
                    // Reduce Motion: static staggered bars instead of the endless loop
                    .scaleEffect(y: reduceMotion ? [0.6, 1, 0.45][i] : (on ? 1 : 0.3), anchor: .bottom)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3 + Double(i) * 0.09).repeatForever(autoreverses: true), value: on)
            }
        }.frame(height: 30).onAppear { on = true }
        .accessibilityHidden(true)
    }
}

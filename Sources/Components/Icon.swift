import SwiftUI

// Port of src/components/Icon.tsx — exact glyph `d` strings rendered via a small SVG-path parser.
// ponytail: handles the SVG path subset these glyphs use (M L H V C S Q T A Z, abs+rel). No SF Symbols
//           substitution — parity demands identical glyphs.
// Deliberate exception: tab bar / Mac sidebar nav and the podcast ±15/30 skips are SF Symbols
// (hand-drawn tab glyphs read off next to the system ones; see Main.swift `tabs`).

enum SVGPath {
    // parse() runs in Shape.path(in:) (nonisolated) on every layout pass — cache by d-string so each
    // glyph parses once. SwiftUI may evaluate paths off-main, and concurrent Dictionary mutation is
    // memory-unsafe (not just a benign re-parse), so the cache is guarded by a lock.
    nonisolated(unsafe) private static var cache: [String: Path] = [:]
    nonisolated private static let lock = NSLock()
    nonisolated static func parse(_ d: String) -> Path {
        lock.lock()
        if let hit = cache[d] { lock.unlock(); return hit }
        lock.unlock()
        let result = parseUncached(d)
        lock.lock(); cache[d] = result; lock.unlock()
        return result
    }
    nonisolated private static func parseUncached(_ d: String) -> Path {
        var p = Path()
        let ch = Array(d)
        var i = 0
        var cx = 0.0, cy = 0.0, sx = 0.0, sy = 0.0
        var prevCtrl: (Double, Double)?   // last control point (for S/T smoothing)
        var prevCmd: Character = " "

        func skip() { while i < ch.count, ch[i] == " " || ch[i] == "," || ch[i] == "\n" || ch[i] == "\t" || ch[i] == "\r" { i += 1 } }
        func isCmd(_ c: Character) -> Bool { "MmLlHhVvCcSsQqTtAaZz".contains(c) }
        func num() -> Double {
            skip(); var s = ""
            if i < ch.count, ch[i] == "-" || ch[i] == "+" { s.append(ch[i]); i += 1 }
            while i < ch.count, ch[i].isNumber { s.append(ch[i]); i += 1 }
            if i < ch.count, ch[i] == "." { s.append("."); i += 1; while i < ch.count, ch[i].isNumber { s.append(ch[i]); i += 1 } }
            if i < ch.count, ch[i] == "e" || ch[i] == "E" { s.append("e"); i += 1; if i < ch.count, ch[i] == "-" || ch[i] == "+" { s.append(ch[i]); i += 1 }; while i < ch.count, ch[i].isNumber { s.append(ch[i]); i += 1 } }
            return Double(s) ?? 0
        }
        func flag() -> Double { skip(); if i < ch.count { let c = ch[i]; i += 1; return c == "1" ? 1 : 0 }; return 0 }
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }

        while true {
            skip(); if i >= ch.count { break }
            var cmd = ch[i]
            if isCmd(cmd) { i += 1 } else { cmd = (prevCmd == "M" ? "L" : prevCmd == "m" ? "l" : prevCmd) }
            let rel = cmd.isLowercase
            switch Character(cmd.uppercased()) {
            case "M":
                var x = num(), y = num(); if rel { x += cx; y += cy }
                cx = x; cy = y; sx = x; sy = y; p.move(to: pt(x, y))
            case "L":
                var x = num(), y = num(); if rel { x += cx; y += cy }
                cx = x; cy = y; p.addLine(to: pt(x, y))
            case "H":
                var x = num(); if rel { x += cx }; cx = x; p.addLine(to: pt(x, cy))
            case "V":
                var y = num(); if rel { y += cy }; cy = y; p.addLine(to: pt(cx, y))
            case "C":
                let ox = rel ? cx : 0.0, oy = rel ? cy : 0.0
                let x1 = num() + ox; let y1 = num() + oy
                let x2 = num() + ox; let y2 = num() + oy
                let x = num() + ox; let y = num() + oy
                p.addCurve(to: pt(x, y), control1: pt(x1, y1), control2: pt(x2, y2))
                prevCtrl = (x2, y2); cx = x; cy = y
            case "S":
                let ox = rel ? cx : 0.0, oy = rel ? cy : 0.0
                let x2 = num() + ox; let y2 = num() + oy
                let x = num() + ox; let y = num() + oy
                let smooth = "CcSs".contains(prevCmd)
                let rcx: Double = smooth ? 2 * cx - (prevCtrl?.0 ?? cx) : cx
                let rcy: Double = smooth ? 2 * cy - (prevCtrl?.1 ?? cy) : cy
                p.addCurve(to: pt(x, y), control1: pt(rcx, rcy), control2: pt(x2, y2))
                prevCtrl = (x2, y2); cx = x; cy = y
            case "Q":
                let ox = rel ? cx : 0.0, oy = rel ? cy : 0.0
                let x1 = num() + ox; let y1 = num() + oy
                let x = num() + ox; let y = num() + oy
                p.addQuadCurve(to: pt(x, y), control: pt(x1, y1))
                prevCtrl = (x1, y1); cx = x; cy = y
            case "T":
                let ox = rel ? cx : 0.0, oy = rel ? cy : 0.0
                let x = num() + ox; let y = num() + oy
                let smooth = "QqTt".contains(prevCmd)
                let rcx: Double = smooth ? 2 * cx - (prevCtrl?.0 ?? cx) : cx
                let rcy: Double = smooth ? 2 * cy - (prevCtrl?.1 ?? cy) : cy
                p.addQuadCurve(to: pt(x, y), control: pt(rcx, rcy)); prevCtrl = (rcx, rcy); cx = x; cy = y
            case "A":
                let rx = num(); let ry = num(); let rot = num(); let large = flag(); let sweep = flag()
                let x = num() + (rel ? cx : 0.0); let y = num() + (rel ? cy : 0.0)
                arc(&p, cx, cy, rx, ry, rot, large, sweep, x, y); cx = x; cy = y
            case "Z":
                p.closeSubpath(); cx = sx; cy = sy
            default: break
            }
            prevCmd = cmd
        }
        return p
    }

    // SVG elliptical arc → cubic bézier segments (endpoint → center parameterization).
    nonisolated private static func arc(_ p: inout Path, _ x1: Double, _ y1: Double, _ rx0: Double, _ ry0: Double,
                            _ phiDeg: Double, _ large: Double, _ sweep: Double, _ x2: Double, _ y2: Double) {
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 { p.addLine(to: CGPoint(x: x2, y: y2)); return }
        let phi = phiDeg * .pi / 180
        let dx = (x1 - x2) / 2, dy = (y1 - y2) / 2
        let x1p = cos(phi) * dx + sin(phi) * dy
        let y1p = -sin(phi) * dx + cos(phi) * dy
        var rxs = rx * rx, rys = ry * ry
        let lam = x1p * x1p / rxs + y1p * y1p / rys
        if lam > 1 { let s = sqrt(lam); rx *= s; ry *= s; rxs = rx * rx; rys = ry * ry }
        let num = max(0, rxs * rys - rxs * y1p * y1p - rys * x1p * x1p)
        let den = rxs * y1p * y1p + rys * x1p * x1p
        var co = den == 0 ? 0 : sqrt(num / den)
        if large == sweep { co = -co }
        let cxp = co * rx * y1p / ry
        let cyp = co * (-ry) * x1p / rx
        let cx = cos(phi) * cxp - sin(phi) * cyp + (x1 + x2) / 2
        let cy = sin(phi) * cxp + cos(phi) * cyp + (y1 + y2) / 2
        func ang(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy, len = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            var a = acos(max(-1, min(1, len == 0 ? 1 : dot / len)))
            if ux * vy - uy * vx < 0 { a = -a }; return a
        }
        let ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry
        let theta1 = ang(1, 0, ux, uy)
        var dtheta = ang(ux, uy, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if sweep == 0 && dtheta > 0 { dtheta -= 2 * .pi }
        if sweep == 1 && dtheta < 0 { dtheta += 2 * .pi }
        let segs = max(1, Int(ceil(abs(dtheta) / (.pi / 2))))
        let delta = dtheta / Double(segs)
        let t = 4.0 / 3.0 * tan(delta / 4)
        var theta = theta1
        var start = CGPoint(x: x1, y: y1)
        func onArc(_ th: Double) -> CGPoint {
            let xr = rx * cos(th), yr = ry * sin(th)
            return CGPoint(x: cos(phi) * xr - sin(phi) * yr + cx, y: sin(phi) * xr + cos(phi) * yr + cy)
        }
        func deriv(_ th: Double) -> CGPoint {
            let xr = -rx * sin(th), yr = ry * cos(th)
            return CGPoint(x: cos(phi) * xr - sin(phi) * yr, y: sin(phi) * xr + cos(phi) * yr)
        }
        for _ in 0..<segs {
            let thB = theta + delta
            let d1 = deriv(theta), d2 = deriv(thB)
            let end = onArc(thB)
            let c1 = CGPoint(x: start.x + t * d1.x, y: start.y + t * d1.y)
            let c2 = CGPoint(x: end.x - t * d2.x, y: end.y - t * d2.y)
            p.addCurve(to: end, control1: c1, control2: c2)
            theta = thB; start = end
        }
    }
}

struct Seg { let d: String; var stroke = false; var sw: CGFloat = 2 }

let ICONS: [String: [Seg]] = [
    "lib": [Seg(d: "M4 4h6v6H4V4zm0 10h6v6H4v-6zm10-10h6v6h-6V4zm0 10h6v6h-6v-6z")],
    "search": [Seg(d: "M10 4a6 6 0 014.8 9.6l4.3 4.3-1.4 1.4-4.3-4.3A6 6 0 1110 4zm0 2a4 4 0 100 8 4 4 0 000-8z")],
    "play": [Seg(d: "M8 5v14l11-7z")],
    "pause": [Seg(d: "M6 5h4v14H6zM14 5h4v14h-4z")],
    "prev": [Seg(d: "M6 6h2v12H6zm3 6l9 6V6z")],
    "next": [Seg(d: "M16 6h2v12h-2zM6 6l9 6-9 6z")],
    "listFill": [Seg(d: "M3 5h18v2H3zm0 6h18v2H3zm0 6h12v2H3z")],
    "gear": [Seg(d: "M19.14 12.94c.04-.3.06-.61.06-.94 0-.32-.02-.64-.07-.94l2.03-1.58a.49.49 0 00.12-.61l-1.92-3.32a.488.488 0 00-.59-.22l-2.39.96c-.5-.38-1.03-.7-1.62-.94l-.36-2.54A.484.484 0 0013.8 2h-3.84c-.24 0-.43.17-.47.41l-.36 2.54c-.59.24-1.13.57-1.62.94l-2.39-.96c-.22-.08-.47 0-.59.22L2.22 8.47c-.12.21-.08.47.12.61l2.03 1.58c-.05.3-.09.63-.09.94s.02.64.07.94l-2.03 1.58a.49.49 0 00-.12.61l1.92 3.32c.12.22.37.29.59.22l2.39-.96c.5.38 1.03.7 1.62.94l.36 2.54c.05.24.24.41.48.41h3.84c.24 0 .44-.17.47-.41l.36-2.54c.59-.24 1.13-.56 1.62-.94l2.39.96c.22.08.47 0 .59-.22l1.92-3.32c.12-.22.07-.47-.12-.61l-2.01-1.58zM12 15.6c-1.98 0-3.6-1.62-3.6-3.6s1.62-3.6 3.6-3.6 3.6 1.62 3.6 3.6-1.62 3.6-3.6 3.6z")],
    "radioBig": [Seg(d: "M12 8a2 2 0 100 4 2 2 0 000-4zM6.3 6.3l-1.4-1.4a10 10 0 000 14.2l1.4-1.4a8 8 0 010-11.4zm12.8-1.4l-1.4 1.4a8 8 0 010 11.4l1.4 1.4a10 10 0 000-14.2z")],
    "dl": [Seg(d: "M11 3h2v8h3l-4 4-4-4h3zM5 19h14v2H5z")],
    "trash": [Seg(d: "M9 3h6l1 2h4v2H4V5h4l1-2zm-1 6h12l-1 11a2 2 0 01-2 2H9a2 2 0 01-2-2L6 9z")],
    "menuDots": [Seg(d: "M5 10a2 2 0 100 4 2 2 0 000-4zm7 0a2 2 0 100 4 2 2 0 000-4zm7 0a2 2 0 100 4 2 2 0 000-4z")],
    "linkSmall": [Seg(d: "M3.9 12a3 3 0 013-3h3v1.9H6.9a1.1 1.1 0 100 2.2h3V15h-3a3 3 0 01-3-3zm5.1-1.1h6v2.2H9zM14.1 9h3a3 3 0 010 6h-3v-1.9h3a1.1 1.1 0 100-2.2h-3z")],
    "cloud": [Seg(d: "M19 18H6a4 4 0 01-.7-7.9 5.5 5.5 0 0110.9-1.2A4.5 4.5 0 0119 18z")],
    "lyrics": [Seg(d: "M4 4h16a1 1 0 011 1v11a1 1 0 01-1 1H9l-5 4V5a1 1 0 011-1zm3 5h10V7H7zm0 4h7v-2H7z")],
    "sleep": [Seg(d: "M12 3a9 9 0 109 9c0-.34-.02-.67-.06-1A6 6 0 0113 3.06 9.2 9.2 0 0012 3z")],
    "playNext": [Seg(d: "M4 6h10v2H4zm0 4h10v2H4zm0 4h7v2H4zm12-7l5 4-5 4z")],
    "addQueue": [Seg(d: "M4 6h10v2H4zm0 4h10v2H4zm0 4h16v2H4zm6-9V3h2v2h2v2h-2v2h-2V7H8V5z")],
    "addPlaylist": [Seg(d: "M3 5h12v2H3zm0 4h12v2H3zm0 4h8v2H3zm13-3h2v3h3v2h-3v3h-2v-3h-3v-2h3z")],
    "goAlbum": [Seg(d: "M12 3a9 9 0 109 9 9 9 0 00-9-9zm0 5a4 4 0 110 8 4 4 0 010-8zm0 2.5a1.5 1.5 0 100 3 1.5 1.5 0 000-3z")],
    "goArtist": [Seg(d: "M12 12a4 4 0 100-8 4 4 0 000 8zm0 2c-4 0-7 2-7 5v1h14v-1c0-3-3-5-7-5z")],
    "share": [Seg(d: "M18 8a3 3 0 10-2.9-3.8L8.8 7.8a3 3 0 100 4.4l6.3 3.6A3 3 0 1016 14a3 3 0 00-.2.1L9.5 10.5a3 3 0 000-1L15.8 6A3 3 0 0018 8z")],
    "info": [Seg(d: "M12 2a10 10 0 100 20 10 10 0 000-20zm1 15h-2v-6h2zm0-8h-2V7h2z")],
    "phone": [Seg(d: "M7 2h10a2 2 0 012 2v16a2 2 0 01-2 2H7a2 2 0 01-2-2V4a2 2 0 012-2zm5 17a1.2 1.2 0 100 2.4 1.2 1.2 0 000-2.4z")],
    "airpods": [Seg(d: "M7 2h10a1 1 0 011 1v18a1 1 0 01-1 1H7a1 1 0 01-1-1V3a1 1 0 011-1zm5 9a3 3 0 100 6 3 3 0 000-6zm0-5a1.5 1.5 0 100 3 1.5 1.5 0 000-3z")],
    "living": [Seg(d: "M6 17h12l-6 5zM4 4h16a1 1 0 011 1v9a1 1 0 01-1 1h-3v-2h3V6H4v8h3v2H4a1 1 0 01-1-1V5a1 1 0 011-1z")],
    "kitchen": [Seg(d: "M1 18v3h3a3 3 0 00-3-3zm0-4v2a5 5 0 015 5h2a7 7 0 00-7-7zm0-4v2a9 9 0 019 9h2A11 11 0 001 10zM21 3H3a1 1 0 00-1 1v3h2V5h16v14h-7v2h7a1 1 0 001-1V4a1 1 0 00-1-1z")],
    "list": [Seg(d: "M4 6h16M4 12h16M4 18h10", stroke: true, sw: 2)],
    "check": [Seg(d: "M5 13l4 4L19 7", stroke: true, sw: 2.4)],
    "chevDown": [Seg(d: "M5 9l7 7 7-7", stroke: true, sw: 2.2)],
    "shuffle": [Seg(d: "M16 3h5v5M4 20L21 3M21 16v5h-5M15 15l6 6M4 4l5 5", stroke: true, sw: 2)],
    "repeat": [Seg(d: "M17 2l4 4-4 4M3 11v-1a4 4 0 014-4h14M7 22l-4-4 4-4M21 13v1a4 4 0 01-4 4H3", stroke: true, sw: 2)],
    "airplay": [Seg(d: "M6 18H4a1 1 0 01-1-1V5a1 1 0 011-1h16a1 1 0 011 1v12a1 1 0 01-1 1h-2", stroke: true, sw: 2), Seg(d: "M12 14l4.5 7h-9z")],
    "star": [Seg(d: "M12 2l2.9 6.3 6.9.7-5.2 4.6 1.5 6.7L12 17.3 5.9 20.3l1.5-6.7L2.2 9l6.9-.7L12 2z")],
    // menu-driven playlist reorder (no drag UI — see TrackMenuSheet)
    "moveUp": [Seg(d: "M12 4l6 6h-4v10h-4V10H6z")],
    "moveDown": [Seg(d: "M12 20l-6-6h4V4h4v10h4z")],
    // Mac player bar volume (the desktop has no per-app hardware volume)
    "volume": [Seg(d: "M4 9.5h3.4L11.5 5.6v12.8L7.4 14.5H4z"),
               Seg(d: "M15 9.6a3.6 3.6 0 010 4.8M17.6 7a7.2 7.2 0 010 10", stroke: true, sw: 1.8)],
    "volumeOff": [Seg(d: "M4 9.5h3.4L11.5 5.6v12.8L7.4 14.5H4z"),
                  Seg(d: "M15.5 9.5l5 5M20.5 9.5l-5 5", stroke: true, sw: 1.8)],
    // equalizer sliders (tvOS player action row; unused on iOS where EQ lives in the sheet dispatcher)
    "eq": [Seg(d: "M6 4v16M12 4v16M18 4v16", stroke: true, sw: 2),
           Seg(d: "M4.4 8.4h3.2v3.2H4.4zM10.4 13h3.2v3.2h-3.2zM16.4 6h3.2v3.2h-3.2z")],
]

// nonisolated: Shape's requirements are nonisolated, and this file defaults to MainActor under
// SWIFT_DEFAULT_ACTOR_ISOLATION — Xcode 27's Swift rejects a conformance that crosses into it.
nonisolated struct IconShape: Shape {
    let d: String
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        return SVGPath.parse(d).applying(CGAffineTransform(scaleX: s, y: s))
    }
}

/// VoiceOver names for icon-only buttons. Icon draws parsed SVG paths — there is no Text for SwiftUI
/// to derive a label from, so every glyph-only button announces as a bare "button" without this.
/// Applied at the call site, never inside Icon: ~20 sites pair an Icon with a Text and a label there
/// would append noise to the button's announcement.
// ponytail: a dictionary, not an enum. Only the glyphs whose name isn't already a usable label.
private let ICON_LABELS = [
    "menuDots": "More", "chevDown": "Minimize", "list": "Queue", "listFill": "Queue",
    "addPlaylist": "Add to playlist", "addQueue": "Add to queue", "playNext": "Play next",
    "eq": "Equalizer", "airplay": "Output", "dl": "Download", "star": "Favorite",
    "goAlbum": "Go to album", "goArtist": "Go to artist", "linkSmall": "Copy link",
    "chevRight": "Open", "gear": "Settings", "trash": "Delete", "volume": "Volume",
    // the transport glyphs too: unmapped they would announce as "prev" / "repeat"
    "prev": "Previous", "next": "Next", "play": "Play", "pause": "Pause",
    "shuffle": "Shuffle", "repeat": "Repeat", "lyrics": "Lyrics", "sleep": "Sleep",
    "search": "Search",
]
func iconLabel(_ name: String) -> LocalizedStringKey { LocalizedStringKey(ICON_LABELS[name] ?? name) }

struct Icon: View {
    let name: String
    var size: CGFloat = 22
    let color: Color
    var filled = false

    var body: some View {
        let segs = ICONS[name] ?? []
        ZStack {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
                if name == "star" {
                    IconShape(d: seg.d).fill(filled ? color : .clear)
                    IconShape(d: seg.d).stroke(color, lineWidth: 1.8 * size / 24)
                } else if seg.stroke {
                    IconShape(d: seg.d).stroke(color, style: StrokeStyle(lineWidth: seg.sw * size / 24, lineCap: .round, lineJoin: .round))
                } else {
                    IconShape(d: seg.d).fill(color)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

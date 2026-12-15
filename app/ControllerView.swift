// ControllerView.swift: the DJControl Mix Ultra, drawn from the manual's own top view (user manual p. 7, 12, 18), as ONE
// module for the main window (small, live) and the settings (large, with every function written on it). A press lights the
// control at once, faders, knobs and jogs follow the hand; a control whose place is not known yet is drawn faint.
// A click on the picture does what the control does, so everything also works without the controller.
import AppKit

final class ControllerView: NSView {
    weak var session: Session?
    var labels = true                 // the function under every control (settings); off in the small live picture
    var onSelect: ((Ctl?, Int) -> Void)?
    var selectedCtl: Ctl? = nil
    var selectedPad = -1
    override var isFlipped: Bool { true }

    static let size = NSSize(width: 1218, height: 660)
    private var k: CGFloat = 1
    private var origin = NSPoint.zero

    struct Hit { var rect: NSRect; var ctl: Ctl?; var pad: Int }
    /// drawn fingers, for a performance played by the computer: where each hand comes from, where it goes, how far it is
    struct Finger { var hand: Int; var fromPad = -1; var fromCtl: Ctl? = nil; var toPad = -1; var toCtl: Ctl? = nil; var k: CGFloat = 1; var down = false }
    var fingers: (() -> [Finger])?
    private var hits: [Hit] = []

    /// what every control is for, in plain words (the settings page shows these; "coming" = it reacts, its job arrives in a later version)
    static func job(_ c: Ctl, _ s: Session?) -> String {
        switch c {
        case .shiftL, .shiftR: return "SHIFT"
        case .syncL: return (s?.overdub ?? true) ? "OVERDUB" : "FRESH"
        case .syncR: return "TAKE"
        case .cueL: return "hold: NEXT"
        case .cueR: return "to the start"
        case .playL, .playR: return "play / stop"
        case .mode1L: return "CUT"; case .mode2L: return "FADE"; case .mode3L: return "FLASH"; case .mode4L: return "SECTIONS"
        case .mode1R: return "ONCE"; case .mode2R: return "LOOP"; case .mode3R: return "SONG"; case .mode4R: return "REHEARSE"
        case .load1: return "take –"; case .load2: return "take +"
        case .browserPress, .browser: return "section"
        case .neural: return "snap"
        case .pflL: return "undo"; case .pflR: return "redo"
        case .crossfader: return "dissolve to NEXT"
        case .volumeL: return "dissolve"; case .volumeR: return "to black · coming"
        case .tempoL: return "tempo 25 – 150 %"; case .tempoR: return "zoom · coming"
        case .master: return "volume"
        case .filterL: return "flash length"; case .filterR: return "fade length"
        case .highL: return "brightness · coming"; case .midL: return "contrast · coming"; case .lowL: return "colour · coming"
        case .highR: return "zoom in · coming"; case .midR: return "left / right · coming"; case .lowR: return "up / down · coming"
        case .jogTopL: return "scrub"; case .jogRingL: return "frame by frame"
        case .jogTopR: return "previous / next cut"; case .jogRingR: return "move the cut by frames"
        case .jogTouchL, .jogTouchR: return "touch"
        }
    }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let S = ControllerView.size
        let caption: CGFloat = labels ? 0 : 26
        k = min(bounds.width / S.width, (bounds.height - caption) / S.height)
        origin = NSPoint(x: (bounds.width - S.width * k) / 2, y: (bounds.height - caption - S.height * k) / 2)
        hits = []
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y); ctx.scaleBy(x: k, y: k)
        drawBody()
        drawFingers(ctx)
        ctx.restoreGState()
        if !labels, let s = session {
            // one calm line: what the hand just did
            let t = s.lastTouch
            let line = t.name.isEmpty ? (s.midi.connected ? "DJControl Mix Ultra" : "No controller: the keys 1 – 8, space and the mouse do the same") : (t.value.isEmpty ? t.name : "\(t.name)  ·  \(t.value)")
            line.draw(x: bounds.midX, baseline: bounds.height - 8, Theme.font(12, .medium), t.name.isEmpty ? Theme.muted : Theme.accent2, align: .center, maxWidth: bounds.width - 16)
        }
    }

    private func P(_ c: Ctl) -> String { labels ? ControllerView.job(c, session) : "" }

    private func drawBody() {
        let s = session
        let body = NSRect(x: 0, y: 0, width: 1218, height: 660)
        fill(body, Theme.rgb(0x19191b), radius: 18); stroke(body, Theme.rgb(0x3a3a3e), width: 1.5, radius: 18)
        let seam = Theme.rgb(0x2c2c30)
        for x in [437.0, 781.0] { fill(NSRect(x: x, y: 6, width: 1.5, height: 648), seam) }
        fill(NSRect(x: 6, y: 412, width: 431, height: 1.5), seam); fill(NSRect(x: 781, y: 412, width: 431, height: 1.5), seam)
        fill(NSRect(x: 437, y: 306, width: 344, height: 1.5), seam); fill(NSRect(x: 437, y: 404, width: 344, height: 1.5), seam)

        for side in 0..<2 {
            let L = side == 0, dx: CGFloat = L ? 0 : 775
            // tempo fader
            fader(vertical: true, x: L ? 60 : 1158, y: 92, len: 230, ctl: L ? .tempoL : .tempoR, printed: "TEMPO", labelBelow: true)
            // jog
            let jx: CGFloat = L ? 260 : 957
            let top: Ctl = L ? .jogTopL : .jogTopR, ring: Ctl = L ? .jogRingL : .jogRingR, touchC: Ctl = L ? .jogTouchL : .jogTouchR
            let touched = s?.down.contains(touchC) ?? false
            let recent = (s?.lastTouch.ctl == top || s?.lastTouch.ctl == ring) && CACurrentMediaTime() - (s?.lastTouch.at ?? 0) < 0.4
            circle(jx, 207, 160, fillC: Theme.rgb(0x1f1f22), strokeC: recent ? Theme.led : Theme.rgb(0x45454a), w: recent ? 2.5 : 1.5)
            circle(jx, 207, 133, fillC: touched ? Theme.rgb(0x17304f) : Theme.rgb(0x232326), strokeC: touched ? Theme.led : Theme.rgb(0x3a3a3e), w: 1)
            circle(jx, 207, 26, fillC: Theme.rgb(0x0c0c0d), strokeC: nil, w: 0)
            // a mark that turns with the wheel
            let ang = (s?.jogAngle[side] ?? 0) * .pi / 180
            let mx = jx + CGFloat(sin(ang)) * 118, my = 207 - CGFloat(cos(ang)) * 118
            circle(mx, my, 5, fillC: Theme.accent, strokeC: nil, w: 0)
            hits.append(Hit(rect: NSRect(x: jx - 133, y: 74, width: 266, height: 266), ctl: top, pad: -1))
            if labels {
                "JOG · top".draw(x: jx, baseline: 153, Theme.font(8.5, .semibold), Theme.rgb(0x77787d), align: .center)
                P(top).draw(x: jx, baseline: 168, Theme.font(10.5, .semibold), Theme.accent, align: .center)
                "ring".draw(x: jx, baseline: 271, Theme.font(8.5, .semibold), Theme.rgb(0x77787d), align: .center)
                P(ring).draw(x: jx, baseline: 286, Theme.font(10.5, .semibold), Theme.accent, align: .center)
            }
            circle(L ? 369 : 848, 42, 5, fillC: (s?.midi.connected ?? false) ? Theme.led : Theme.rgb(0x333338), strokeC: nil, w: 0)
            // the column SHIFT, SYNC, CUE, PLAY
            let x0 = 28 + dx
            button(NSRect(x: x0, y: 457, width: 66, height: 22), L ? .shiftL : .shiftR, printed: "", lit: false)
            button(NSRect(x: x0, y: 498, width: 66, height: 22), L ? .syncL : .syncR, printed: "", lit: L ? (s?.overdub ?? false) : false)
            button(NSRect(x: x0, y: 532, width: 66, height: 48), L ? .cueL : .cueR, printed: "CUE", lit: false)
            button(NSRect(x: x0, y: 594, width: 66, height: 48), L ? .playL : .playR, printed: "PLAY", lit: s?.playing ?? false)
            // the four mode buttons: the controller lights the chosen one itself
            let modes: [Ctl] = L ? [.mode1L, .mode2L, .mode3L, .mode4L] : [.mode1R, .mode2R, .mode3R, .mode4R]
            let printed = ["HOT CUE", "LOOP", "FX", "NEURAL"]
            let chosen = L ? (PadMode.allCases.firstIndex(of: s?.padMode ?? .cut) ?? 0) : (PlayMode.allCases.firstIndex(of: s?.playMode ?? .once) ?? 0)
            let xs: [CGFloat] = [113, 192, 270, 348]
            for i in 0..<4 {
                button(NSRect(x: xs[i] + dx, y: 457, width: 67, height: 22), modes[i], printed: "", lit: i == chosen)
                if labels { printed[i].draw(x: xs[i] + dx + 33.5, baseline: 449, Theme.font(8.5, .semibold), Theme.rgb(0x77787d), align: .center) }
            }
            // the eight pads
            for r in 0..<2 { for c in 0..<4 {
                let i = side * 8 + r * 4 + c
                pad(NSRect(x: xs[c] + dx, y: r == 0 ? 498 : 576, width: 67, height: 66), i)
            } }
        }
        // the mixer
        knob(492, 44, 20, .highL, "HIGH"); knob(725, 44, 20, .highR, "HIGH")
        round(566, 36, 13, .load1, "1"); round(650, 36, 13, .load2, "2")
        knob(608, 100, 26, .browser, "BROWSER", press: .browserPress)
        knob(492, 140, 20, .midL, "MID"); knob(725, 140, 20, .midR, "MID")
        round(608, 186, 12, .neural, "NEURAL MIX", lit: (session?.snap ?? .off) != .off)
        knob(492, 236, 20, .lowL, "LOW"); knob(725, 236, 20, .lowR, "LOW")
        knob(608, 256, 15, .master, "MASTER")
        knob(492, 340, 24, .filterL, "FILTER"); knob(725, 340, 24, .filterR, "FILTER")
        round(566, 340, 13, .pflL, "PFL"); round(650, 340, 13, .pflR, "PFL")
        fader(vertical: true, x: 492, y: 426, len: 146, ctl: .volumeL, printed: "VOLUME", labelBelow: false, labelDX: 58)
        fader(vertical: true, x: 725, y: 426, len: 146, ctl: .volumeR, printed: "VOLUME", labelBelow: false, labelDX: -58)
        fader(vertical: false, x: 540, y: 612, len: 136, ctl: .crossfader, printed: "CROSSFADER", labelBelow: true)
    }

    private func place(_ pad: Int, _ ctl: Ctl?, hand: Int) -> NSPoint {
        if pad >= 0, let h = hits.first(where: { $0.pad == pad }) { return NSPoint(x: h.rect.midX, y: h.rect.midY) }
        if let c = ctl, let h = hits.first(where: { $0.ctl == c && $0.pad < 0 }) {
            // on the crossfader the finger rides on the cap
            if c == .crossfader { return NSPoint(x: h.rect.minX + 19 + (h.rect.width - 38) * CGFloat(session?.values[.crossfader] ?? 0), y: h.rect.midY) }
            return NSPoint(x: h.rect.midX, y: h.rect.midY)
        }
        return NSPoint(x: hand == 1 ? 1037 : (hand == 2 ? 60 : 262), y: 700)          // resting below the pads
    }
    private func drawFingers(_ ctx: CGContext) {
        guard let list = fingers?(), !list.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: 1218, height: 660))
        for f in list {
            let a = place(f.fromPad, f.fromCtl, hand: f.hand), b = place(f.toPad, f.toCtl, hand: f.hand)
            let e = f.k * f.k * (3 - 2 * f.k)
            let p = NSPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e + (f.down ? 0 : -6))
            // a finger from below: the tip on the control, the rest towards the player
            let lean: CGFloat = f.hand == 0 ? -10 : 10
            let body = NSBezierPath()
            let w: CGFloat = 38
            body.move(to: NSPoint(x: p.x - w / 2, y: p.y))
            body.appendArc(withCenter: p, radius: w / 2, startAngle: 180, endAngle: 360)
            body.line(to: NSPoint(x: p.x + w / 2 + lean, y: p.y + 300)); body.line(to: NSPoint(x: p.x - w / 2 + lean, y: p.y + 300)); body.close()
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(f.down ? 0.35 : 0.6); sh.shadowBlurRadius = (f.down ? 5 : 14) * k; sh.shadowOffset = NSSize(width: 0, height: f.down ? -2 : -8); sh.set()
            Theme.rgb(0xe3c2a6, 0.94).setFill(); body.fill()
            NSGraphicsContext.restoreGraphicsState()
            Theme.rgb(0xf3ddca, 0.9).setFill()
            NSBezierPath(roundedRect: NSRect(x: p.x - 10, y: p.y - 12, width: 20, height: 22), xRadius: 9, yRadius: 9).fill()
            if f.down { Theme.accent.setStroke(); let r = NSBezierPath(ovalIn: NSRect(x: p.x - 27, y: p.y - 27, width: 54, height: 54)); r.lineWidth = 3; r.stroke() }
        }
        ctx.restoreGState()
    }

    // MARK: parts

    private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, fillC: NSColor?, strokeC: NSColor?, w: CGFloat) {
        let p = NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        if let f = fillC { f.setFill(); p.fill() }
        if let c = strokeC { c.setStroke(); p.lineWidth = w; p.stroke() }
    }
    private func isDown(_ c: Ctl) -> Bool { session?.down.contains(c) ?? false }
    private func isRecent(_ c: Ctl) -> Bool { session?.lastTouch.ctl == c && CACurrentMediaTime() - (session?.lastTouch.at ?? 0) < 0.6 }
    private func selStroke(_ c: Ctl) -> NSColor? { selectedCtl == c ? Theme.accent : nil }

    private func button(_ r: NSRect, _ c: Ctl, printed: String, lit: Bool) {
        let dn = isDown(c)
        fill(r, dn ? Theme.rgb(0x2a5fa0) : (lit ? Theme.rgb(0x17304f) : Theme.rgb(0x222226)), radius: 5)
        stroke(r, selStroke(c) ?? (dn || lit ? Theme.led : Theme.rgb(0x4a4a50)), width: selectedCtl == c ? 2.4 : 1.2, radius: 5)
        hits.append(Hit(rect: r, ctl: c, pad: -1))
        guard labels else { return }
        let col = lit || dn ? Theme.rgb(0xd6ebff) : Theme.accent
        if r.height > 30 {
            printed.draw(x: r.midX, baseline: r.midY - 3, Theme.font(8.5, .semibold), Theme.rgb(0x77787d), align: .center)
            P(c).draw(x: r.midX, baseline: r.midY + 12, Theme.font(10.5, .semibold), col, align: .center, maxWidth: r.width - 4)
        } else { P(c).draw(x: r.midX, baseline: r.midY + 3.5, Theme.font(9.5, .semibold), col, align: .center, maxWidth: r.width - 4) }
    }
    private func round(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: Ctl, _ printed: String, lit: Bool = false) {
        let dn = isDown(c)
        circle(x, y, r, fillC: dn ? Theme.rgb(0x2a5fa0) : (lit ? Theme.rgb(0x17304f) : Theme.rgb(0x222226)), strokeC: selStroke(c) ?? (dn || lit ? Theme.led : Theme.rgb(0x4a4a50)), w: selectedCtl == c ? 2.4 : 1.2)
        hits.append(Hit(rect: NSRect(x: x - r - 3, y: y - r - 3, width: 2 * r + 6, height: 2 * r + 6), ctl: c, pad: -1))
        guard labels else { return }
        printed.draw(x: x, baseline: y + r + 12, Theme.font(8.5, .semibold), Theme.rgb(0x77787d), align: .center)
        P(c).draw(x: x, baseline: y + r + 25, Theme.font(10.5, .semibold), Theme.accent, align: .center)
    }
    private func knob(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: Ctl, _ printed: String, press: Ctl? = nil) {
        let v = session?.values[c]
        let hot = isRecent(c) || (press.map { isDown($0) } ?? false)
        circle(x, y, r, fillC: Theme.rgb(0x141416), strokeC: selStroke(c) ?? (hot ? Theme.led : Theme.rgb(0x4a4a50)), w: hot || selectedCtl == c ? 2.4 : 1.5)
        circle(x, y, r - 6, fillC: (press.map { isDown($0) } ?? false) ? Theme.rgb(0x2a5fa0) : Theme.rgb(0x26262a), strokeC: nil, w: 0)
        // the white dot of the cap: where the knob stands (faint at the middle while unknown)
        let turn = c == .browser ? 0 : ((v ?? 0.5) - 0.5) * 270 * .pi / 180
        let tx = x + CGFloat(sin(turn)) * (r - 9), ty = y - CGFloat(cos(turn)) * (r - 9)
        if c != .browser {
            NSColor.white.withAlphaComponent(v == nil ? 0.25 : 1).setStroke()
            let p = NSBezierPath(); p.move(to: NSPoint(x: x + CGFloat(sin(turn)) * 4, y: y - CGFloat(cos(turn)) * 4)); p.line(to: NSPoint(x: tx, y: ty))
            p.lineWidth = 2.2; p.lineCapStyle = .round; p.stroke()
            if let val = v {      // the copper arc on a dim track
                let a0: CGFloat = 225, a1 = 225 - CGFloat(val) * 270
                let arc = NSBezierPath(); arc.appendArc(withCenter: NSPoint(x: x, y: y), radius: r + 3.5, startAngle: -a0, endAngle: -a1, clockwise: false)
                Theme.accent.setStroke(); arc.lineWidth = 2; arc.stroke()
            }
        }
        hits.append(Hit(rect: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), ctl: press ?? c, pad: -1))
        guard labels else { return }
        printed.draw(x: x, baseline: y + r + 13, Theme.font(8.5, .semibold), Theme.rgb(0x77787d), align: .center)
        let j = P(c)
        j.draw(x: x, baseline: y + r + 26, Theme.font(10.5, .semibold), j.contains("coming") ? Theme.rgb(0x77787d) : Theme.accent, align: .center)
    }
    private func fader(vertical: Bool, x: CGFloat, y: CGFloat, len: CGFloat, ctl c: Ctl, printed: String, labelBelow: Bool, labelDX: CGFloat = 0) {
        let v = session?.values[c]
        let hot = isRecent(c)
        let capC = Theme.rgb(0x34343a).withAlphaComponent(v == nil ? 0.45 : 1)
        if vertical {
            fill(NSRect(x: x - 5, y: y, width: 10, height: len), Theme.rgb(0x0c0c0d), radius: 3)
            let cy = y + 17 + (len - 34) * CGFloat(v ?? 0.5)          // the device sends 0 at the top
            let cap = NSRect(x: x - 30, y: cy - 17, width: 60, height: 34)
            fill(cap, capC, radius: 5); stroke(cap, selStroke(c) ?? (hot ? Theme.led : Theme.rgb(0x55555c)), width: hot || selectedCtl == c ? 2.2 : 1, radius: 5)
            fill(NSRect(x: x - 30, y: cy - 1, width: 60, height: 2), Theme.accent.withAlphaComponent(v == nil ? 0.3 : 1))
            hits.append(Hit(rect: NSRect(x: x - 32, y: y - 4, width: 64, height: len + 8), ctl: c, pad: -1))
            if labels {
                let lx = labelBelow ? x : x + labelDX, ly = labelBelow ? y + len + 24 : y + len / 2
                printed.draw(x: lx, baseline: ly, Theme.font(8.5, .semibold), Theme.rgb(0x77787d), align: .center)
                let j = P(c)
                j.draw(x: lx, baseline: ly + 13, Theme.font(10.5, .semibold), j.contains("coming") ? Theme.rgb(0x77787d) : Theme.accent, align: .center)
            }
        } else {
            fill(NSRect(x: x, y: y - 5, width: len, height: 10), Theme.rgb(0x0c0c0d), radius: 3)
            let cx = x + 15 + (len - 30) * CGFloat(v ?? 0.5)
            let cap = NSRect(x: cx - 15, y: y - 19, width: 30, height: 38)
            fill(cap, capC, radius: 5); stroke(cap, selStroke(c) ?? (hot ? Theme.led : Theme.rgb(0x55555c)), width: hot || selectedCtl == c ? 2.2 : 1, radius: 5)
            fill(NSRect(x: cx - 1, y: y - 19, width: 2, height: 38), Theme.accent.withAlphaComponent(v == nil ? 0.3 : 1))
            hits.append(Hit(rect: NSRect(x: x - 4, y: y - 21, width: len + 8, height: 42), ctl: c, pad: -1))
            if labels { "\(printed) · \(P(c))".draw(x: x + len / 2, baseline: y + 36, Theme.font(10.5, .semibold), Theme.accent, align: .center) }
        }
    }
    private func pad(_ r: NSRect, _ i: Int) {
        guard let s = session else { return }
        let job = s.job(pad: i, shift: false)
        let pic = s.currentPicture()
        var live = false, next = false, has = true
        var number = i + 1, word = "", colour: NSColor? = nil
        switch job {
        case .angle(let a):
            live = a == pic.a || (a == pic.b && pic.mix > 0.5); next = a == s.next
            word = live ? "LIVE" : (next ? "NEXT" : (s.padMode == .fade ? "fade" : "cut")); colour = Theme.angle(s.doc.pad(ofAngle: a)); number = s.doc.pad(ofAngle: a) + 1
        case .flash(let a):
            live = a == pic.flash; word = "flash"; colour = Theme.angle(s.doc.pad(ofAngle: a)); number = s.doc.pad(ofAngle: a) + 1
        case .section(let n):
            live = n == s.selected; word = "section \(n + 1)"; has = true
        case .none: has = false; word = i < 8 ? "no angle" : ""
        }
        let dn = s.padsDown.contains(i) || s.syncFlash
        let sel = selectedPad == i
        fill(r, dn ? Theme.rgb(0x2a6fc0) : (live ? Theme.rgb(0x1c4a80) : (next ? Theme.rgb(0x182c44) : Theme.rgb(0x222226))), radius: 7)
        if live || dn {
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowColor = Theme.led.withAlphaComponent(0.75); sh.shadowBlurRadius = 7 * k; sh.set()
            stroke(r, Theme.rgb(0x6db6ff), width: 2, radius: 7)
            NSGraphicsContext.restoreGraphicsState()
        } else { stroke(r, sel ? Theme.accent : (next ? Theme.led : Theme.rgb(0x4a4a50)), width: sel ? 2.4 : (next ? 1.6 : 1.2), radius: 7, dash: next ? [5, 4] : nil) }
        hits.append(Hit(rect: r, ctl: nil, pad: i))
        if let c = colour {
            fill(NSRect(x: r.minX + 6, y: r.minY + 6, width: 18, height: 18), c, radius: 4)
            "\(number)".draw(x: r.minX + 15, baseline: r.minY + 19, Theme.font(11, .bold), Theme.rgb(0x111111), align: .center)
        } else if labels || has { "\(i + 1)".draw(x: r.minX + 15, baseline: r.minY + 19, Theme.font(11, .bold), Theme.rgb(0x66676c), align: .center) }
        if labels { word.draw(x: r.midX, baseline: r.minY + 49, Theme.font(10.5, .semibold), live ? Theme.rgb(0xd6ebff) : (has && colour != nil ? Theme.accent : Theme.rgb(0x66676c)), align: .center, maxWidth: r.width - 4) }
    }

    // MARK: the mouse is a hand too

    private func hit(_ e: NSEvent) -> Hit? {
        let p = convert(e.locationInWindow, from: nil)
        let q = NSPoint(x: (p.x - origin.x) / k, y: (p.y - origin.y) / k)
        return hits.last { $0.rect.contains(q) }
    }
    private var pressed: Hit? = nil
    override func mouseDown(with e: NSEvent) {
        guard let h = hit(e), let s = session else { onSelect?(nil, -1); return }
        pressed = h
        selectedCtl = h.ctl; selectedPad = h.pad
        onSelect?(h.ctl, h.pad)
        if h.pad >= 0 { s.handle(.pad(index: h.pad, down: true, shift: e.modifierFlags.contains(.shift), host: e.timestamp)) }
        else if let c = h.ctl { dragOrPress(c, e, down: true) }
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) { if let h = pressed, let c = h.ctl { dragOrPress(c, e, down: true, dragging: true) } }
    override func mouseUp(with e: NSEvent) {
        guard let h = pressed, let s = session else { return }
        if h.pad >= 0 { s.handle(.pad(index: h.pad, down: false, shift: false, host: e.timestamp)) }
        else if let c = h.ctl, ControllerView.isButton(c) { s.handle(.button(c, down: false, shift: false, host: e.timestamp)) }
        pressed = nil; needsDisplay = true
    }
    static func isButton(_ c: Ctl) -> Bool {
        switch c {
        case .crossfader, .volumeL, .volumeR, .tempoL, .tempoR, .master, .filterL, .filterR, .highL, .midL, .lowL, .highR, .midR, .lowR, .browser, .jogTopL, .jogRingL, .jogTopR, .jogRingR: return false
        default: return true
        }
    }
    private func dragOrPress(_ c: Ctl, _ e: NSEvent, down: Bool, dragging: Bool = false) {
        guard let s = session, let h = pressed else { return }
        if ControllerView.isButton(c) { if !dragging { s.handle(.button(c, down: true, shift: e.modifierFlags.contains(.shift), host: e.timestamp)) }; return }
        let p = convert(e.locationInWindow, from: nil)
        let q = NSPoint(x: (p.x - origin.x) / k, y: (p.y - origin.y) / k)
        switch c {
        case .crossfader: s.handle(.value(c, Double(min(1, max(0, (q.x - h.rect.minX - 19) / (h.rect.width - 38)))), shift: false))
        case .volumeL, .volumeR, .tempoL, .tempoR: s.handle(.value(c, Double(min(1, max(0, (q.y - h.rect.minY - 21) / (h.rect.height - 42)))), shift: false))
        case .jogTopL, .jogTopR, .jogRingL, .jogRingR, .browser:
            if dragging { let d = Int(e.deltaX.rounded()); if d != 0 { s.handle(.turn(c, d, shift: e.modifierFlags.contains(.shift))) } }
        default:      // a knob: drag up and down
            if dragging { let v = (s.values[c] ?? 0.5) - Double(e.deltaY) / 150; s.handle(.value(c, min(1, max(0, v)), shift: false)) }
        }
    }
}

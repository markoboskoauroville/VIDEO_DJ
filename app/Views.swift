// Views.swift: the main window. Picture first: the programme, the angles beside it (each tile is its pad), under them the
// controller or the takes, the song with its sections and the edit along the bottom, one row of transport.
import AppKit
import QuartzCore
import CoreVideo

/// origin of a tile inside the big picture for CALayer.contentsRect
func layerRect(_ m: Mosaic, _ i: Int) -> CGRect {
    let r = m.rect(i)
    if UserDefaults.standard.bool(forKey: "mosaicNoFlip") { return r }
    return CGRect(x: r.minX, y: 1 - r.minY - r.height, width: r.width, height: r.height)
}
func videoLayer() -> CALayer {
    let l = CALayer()
    l.contentsGravity = .resize; l.masksToBounds = true; l.backgroundColor = NSColor.black.cgColor
    l.actions = ["contents": NSNull(), "contentsRect": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
    l.minificationFilter = .trilinear; l.magnificationFilter = .linear
    return l
}

// MARK: programme

final class ProgrammeView: NSView {
    weak var session: Session?
    let base = videoLayer(), mix = videoLayer(), flash = videoLayer()
    let over = ProgrammeOverlay()
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor; layer?.cornerRadius = 6; layer?.masksToBounds = true
        for l in [base, mix, flash] { layer?.addSublayer(l) }
        mix.opacity = 0; flash.opacity = 0
        addSubview(over)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in [base, mix, flash] { l.frame = bounds }
        CATransaction.commit()
        over.frame = bounds
    }
    func show(_ surface: Any?, _ m: Mosaic, _ p: Picture) {
        base.contents = surface; base.contentsRect = layerRect(m, max(0, p.a))
        if p.b >= 0, p.mix > 0 { mix.contents = surface; mix.contentsRect = layerRect(m, p.b); mix.opacity = Float(p.mix) } else { mix.opacity = 0 }
        if p.flash >= 0, p.flashOpacity > 0 { flash.contents = surface; flash.contentsRect = layerRect(m, p.flash); flash.opacity = Float(p.flashOpacity) } else { flash.opacity = 0 }
    }
}

final class ProgrammeOverlay: NSView {
    weak var session: Session?
    var count: Int? = nil { didSet { if count != oldValue { needsDisplay = true } } }
    var status = "" { didSet { if status != oldValue { needsDisplay = true } } }
    var empty = "" { didSet { if empty != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        guard let s = session else { return }
        if !empty.isEmpty {
            empty.draw(x: bounds.midX, baseline: bounds.midY, Theme.font(15, .medium), Theme.muted, align: .center, maxWidth: bounds.width - 48)
            return
        }
        if let n = count {
            fill(bounds, NSColor.black.withAlphaComponent(0.72))
            let r: CGFloat = min(110, bounds.height * 0.22)
            let c = NSPoint(x: bounds.midX, y: bounds.midY - 14)
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            Theme.text.withAlphaComponent(0.16).setStroke(); ring.lineWidth = 6; ring.stroke()
            let f = Theme.font(r * 1.16, .semibold)
            "\(n)".draw(x: c.x, baseline: c.y + f.capHeight / 2, f, Theme.text, align: .center)
            status.draw(x: bounds.midX, baseline: c.y + r + 34, Theme.font(16, .medium), Theme.accent2, align: .center)
        }
        let p = s.currentPicture()
        if p.a >= 0, p.a < s.doc.project.angles.count {
            let pad = s.doc.pad(ofAngle: p.a)
            let label = s.doc.project.angles[p.a].label
            let w = label.width(Theme.font(12, .medium)) + 44
            let chip = NSRect(x: 12, y: 12, width: w, height: 26)
            fill(chip, Theme.bg.withAlphaComponent(0.72), radius: 13)
            fill(NSRect(x: 16, y: 16, width: 18, height: 18), Theme.angle(pad), radius: 9)
            "\(pad + 1)".draw(x: 25, baseline: 29, Theme.font(11, .bold), Theme.rgb(0x111111), align: .center)
            label.draw(x: 42, baseline: 29.5, Theme.font(12, .medium), Theme.text)
        }
        if count == nil, !status.isEmpty {
            let w = status.width(Theme.font(12, .medium)) + 36
            let chip = NSRect(x: bounds.width - 12 - w, y: 12, width: w, height: 26)
            fill(chip, Theme.bg.withAlphaComponent(0.72), radius: 13)
            fill(NSRect(x: chip.minX + 10, y: 21, width: 8, height: 8), Theme.accent, radius: 4)
            status.draw(x: chip.minX + 26, baseline: 29.5, Theme.font(12, .medium), Theme.accent2)
        }
        if !s.message.isEmpty, CACurrentMediaTime() - s.messageAt < 4 {
            let w = min(bounds.width - 24, s.message.width(Theme.font(12, .medium)) + 24)
            let chip = NSRect(x: 12, y: bounds.height - 38, width: w, height: 26)
            fill(chip, Theme.bg.withAlphaComponent(0.78), radius: 13)
            s.message.draw(x: 24, baseline: chip.minY + 17.5, Theme.font(12, .medium), Theme.text, maxWidth: w - 24)
        }
    }
}

// MARK: the angles (each tile is its pad)

final class MultiviewView: NSView {
    weak var session: Session?
    var tiles: [CALayer] = []
    let over = MultiviewOverlay()
    var cols = 2
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; addSubview(over); over.owner = self }
    required init?(coder: NSCoder) { fatalError() }
    func rebuild(count: Int) {
        for t in tiles { t.removeFromSuperlayer() }
        tiles = (0..<count).map { _ in let l = videoLayer(); l.cornerRadius = 5; layer?.addSublayer(l); return l }
        needsLayout = true
    }
    static func columns(_ n: Int) -> Int { n <= 6 ? 2 : (n <= 9 ? 3 : 4) }
    var forceCols = 0
    func cols(_ n: Int) -> Int { forceCols > 0 ? forceCols : MultiviewView.columns(n) }
    func height(forWidth w: CGFloat, count n: Int) -> CGFloat {
        let c = cols(n), rows = Int(ceil(Double(max(1, n)) / Double(c)))
        let tw = (w - CGFloat(c - 1) * 8) / CGFloat(c)
        return CGFloat(rows) * (tw * 9 / 16) + CGFloat(rows - 1) * 8
    }
    func tileRect(_ i: Int) -> NSRect {
        let n = tiles.count
        let c = cols(n)
        let tw = ((bounds.width - CGFloat(c - 1) * 8) / CGFloat(c)).rounded(.down), th = (tw * 9 / 16).rounded(.down)
        return NSRect(x: CGFloat(i % c) * (tw + 8), y: CGFloat(i / c) * (th + 8), width: tw, height: th)
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, t) in tiles.enumerated() { t.frame = tileRect(i) }
        CATransaction.commit()
        over.frame = bounds; over.needsDisplay = true
    }
    func show(_ surface: Any?, _ m: Mosaic, pads: [Int]) {
        for (i, t) in tiles.enumerated() where i < pads.count { t.contents = surface; t.contentsRect = layerRect(m, pads[i]) }
    }
}

final class MultiviewOverlay: NSView {
    weak var owner: MultiviewView?
    var key = ""        // what is drawn now; redrawn only when it changes
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        guard let o = owner, let s = o.session else { return }
        let pads = s.doc.padAngles
        let p = s.currentPicture()
        let f = s.frame
        for i in 0..<o.tiles.count where i < pads.count {
            let a = pads[i], r = o.tileRect(i), g = s.doc.project.angles[a]
            let live = a == p.a || (a == p.b && p.mix > 0.5), next = a == s.next, flashing = a == p.flash
            if !s.doc.covers(angle: a, frame: f) { fill(r, NSColor.black.withAlphaComponent(0.55), radius: 5) }
            let grad = NSGradient(colors: [NSColor.black.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.7)])
            grad?.draw(in: NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.maxY - 34, width: r.width, height: 34), xRadius: 0, yRadius: 0), angle: 90)
            fill(NSRect(x: r.minX + 6, y: r.minY + 6, width: 22, height: 22), Theme.angle(i), radius: 5)
            "\(i + 1)".draw(x: r.minX + 17, baseline: r.minY + 21.5, Theme.font(12, .bold), Theme.rgb(0x111111), align: .center)
            g.label.draw(x: r.minX + 8, baseline: r.maxY - 8, Theme.font(11), Theme.rgb(0xe6e2de), maxWidth: r.width - (g.verdict == "ok" ? 16 : 40))
            if g.verdict != "ok" {      // the sync of this angle is not proved: a mark, never hidden
                let m = NSRect(x: r.maxX - 24, y: r.maxY - 24, width: 18, height: 18)
                fill(m, Theme.warn, radius: 9)
                "?".draw(x: m.midX, baseline: m.minY + 13.5, Theme.font(11, .bold), Theme.rgb(0x111111), align: .center)
            }
            if live || next || flashing {
                let word = live ? "LIVE" : (flashing ? "FLASH" : "NEXT")
                let w = word.width(Theme.font(10, .bold)) + 14
                let tag = NSRect(x: r.maxX - 6 - w, y: r.minY + 6, width: w, height: 18)
                if live || flashing { fill(tag, Theme.accent, radius: 9) } else { fill(tag, Theme.bg.withAlphaComponent(0.75), radius: 9); stroke(tag, Theme.text, width: 1, radius: 9) }
                word.draw(x: tag.midX, baseline: tag.minY + 13, Theme.font(10, .bold), live || flashing ? Theme.ink : Theme.text, align: .center)
            }
            if live { stroke(r.insetBy(dx: -3, dy: -3), Theme.accent, width: 3, radius: 7) }
            else if next { stroke(r.insetBy(dx: -2, dy: -2), Theme.text.withAlphaComponent(0.85), width: 2, radius: 6) }
        }
    }
    private func tile(at e: NSEvent) -> Int? {
        guard let o = owner else { return nil }
        let p = convert(e.locationInWindow, from: nil)
        return (0..<o.tiles.count).first { o.tileRect($0).contains(p) }
    }
    override func mouseDown(with e: NSEvent) {
        guard let i = tile(at: e), let s = owner?.session else { return }
        let pads = s.doc.padAngles
        guard i < pads.count else { return }
        if e.modifierFlags.contains(.shift) { s.next = s.next == pads[i] ? -1 : pads[i]; s.notify() }
        else if e.modifierFlags.contains(.option) { s.layFlash(angle: pads[i], host: e.timestamp) }
        else { s.cut(to: pads[i], host: e.timestamp, fade: s.padMode == .fade ? s.fadeFrames : 0) }
    }
    override func rightMouseDown(with e: NSEvent) {
        guard let i = tile(at: e), let s = owner?.session, i < s.doc.padAngles.count else { return }
        let g = s.doc.project.angles[s.doc.padAngles[i]]
        let m = NSMenu()
        let info = NSMenuItem(title: g.verdict == "ok" ? "Sync: sure" : "Sync \(g.verdict): \(g.note.isEmpty ? "not proved by the picture" : g.note)", action: nil, keyEquivalent: "")
        info.isEnabled = false; m.addItem(info)
        let off = NSMenuItem(title: String(format: "Song second 0 is at %.3f s of the clip", g.offset), action: nil, keyEquivalent: ""); off.isEnabled = false; m.addItem(off)
        NSMenu.popUpContextMenu(m, with: e, for: self)
    }
}

// MARK: the takes of the selected section

final class TakesView: NSView {
    weak var session: Session?
    override var isFlipped: Bool { true }
    private var rows: [(NSRect, Int)] = []
    private var loopRect = NSRect.zero, modeRect = NSRect.zero
    override func draw(_ dirty: NSRect) {
        guard let s = session else { return }
        rows = []
        let x: CGFloat = 14, w = bounds.width - 28
        if s.selected < 0 || s.selected >= s.doc.sections.count {
            "Whole song".draw(x: x, baseline: 30, Theme.font(14, .semibold), Theme.text)
            "Click a number above the song to work on one section.".draw(x: x, baseline: 54, Theme.font(12), Theme.muted, maxWidth: w)
            return
        }
        let sec = s.doc.sections[s.selected]
        let title = s.sectionTitle(s.selected)
        title.draw(x: x, baseline: 30, Theme.font(14, .semibold), Theme.text, maxWidth: w - 160)
        let tw = title.width(Theme.font(14, .semibold))
        "\(timeText(s.doc.fps.time(sec.start))) – \(timeText(s.doc.fps.time(sec.end)))".draw(x: x + tw + 10, baseline: 30, Theme.font(12), Theme.muted)
        let lw = s.playMode.rawValue.width(Theme.font(10, .bold)) + 16
        loopRect = NSRect(x: bounds.width - 14 - lw, y: 16, width: lw, height: 18)
        let on = s.playMode == .loop || s.playMode == .rehearse
        if on { fill(loopRect, Theme.accent, radius: 9) } else { stroke(loopRect, Theme.dim, width: 1, radius: 9) }
        s.playMode.rawValue.draw(x: loopRect.midX, baseline: loopRect.minY + 13, Theme.font(10, .bold), on ? Theme.ink : Theme.muted, align: .center)
        let mw = (s.overdub ? "OVERDUB" : "FRESH").width(Theme.font(10, .bold)) + 16
        modeRect = NSRect(x: loopRect.minX - 8 - mw, y: 16, width: mw, height: 18)
        stroke(modeRect, Theme.dim, width: 1, radius: 9)
        (s.overdub ? "OVERDUB" : "FRESH").draw(x: modeRect.midX, baseline: modeRect.minY + 13, Theme.font(10, .bold), Theme.muted, align: .center)
        var y: CGFloat = 46
        if sec.takes.isEmpty && s.doc.candidate == nil {
            "No take yet. Press play: after the count-down, what you play is Take 1.".draw(x: x, baseline: y + 18, Theme.font(12), Theme.muted, maxWidth: w)
        }
        for (i, t) in sec.takes.enumerated() where y + 28 <= bounds.height - 4 {
            let r = NSRect(x: 6, y: y, width: bounds.width - 12, height: 28)
            let chosen = i == sec.chosen && !(s.doc.candidateSection == s.selected && s.doc.candidate != nil)
            let dot = NSRect(x: x, y: y + 8, width: 12, height: 12)
            stroke(dot, chosen ? Theme.text : Theme.dim, width: 1.5, radius: 6)
            if chosen { fill(dot.insetBy(dx: 3, dy: 3), Theme.text, radius: 3) }
            t.name.draw(x: x + 22, baseline: y + 18.5, Theme.font(13), Theme.text, maxWidth: w * 0.4)
            s.doc.summary(t).draw(x: bounds.width - 14, baseline: y + 18.5, Theme.font(12), Theme.muted, align: .right)
            rows.append((r, i)); y += 30
        }
        if s.doc.candidateSection == s.selected, let c = s.doc.candidate, y + 28 <= bounds.height - 4 {
            fill(NSRect(x: 6, y: y, width: bounds.width - 12, height: 28), Theme.panel2, radius: 5)
            fill(NSRect(x: x, y: y + 8, width: 12, height: 12), Theme.accent, radius: 6)
            c.name.draw(x: x + 22, baseline: y + 18.5, Theme.font(13), Theme.text)
            ("recording" + (c.over.isEmpty ? "" : " · over \(c.over)")).draw(x: bounds.width - 14, baseline: y + 18.5, Theme.font(12), Theme.muted, align: .right)
        }
    }
    override func mouseDown(with e: NSEvent) {
        guard let s = session else { return }
        let p = convert(e.locationInWindow, from: nil)
        if loopRect.contains(p) { let all = PlayMode.allCases; s.playMode = all[((all.firstIndex(of: s.playMode) ?? 0) + 1) % all.count]; s.notify(); return }
        if modeRect.contains(p) { s.overdub.toggle(); s.notify(); return }
        if let r = rows.first(where: { $0.0.contains(p) }) {
            if e.clickCount == 2 { rename(r.1) } else { s.doc.chooseTake(section: s.selected, take: r.1) }
        }
    }
    private var menuTake = -1
    override func rightMouseDown(with e: NSEvent) {
        guard let s = session else { return }
        let p = convert(e.locationInWindow, from: nil)
        guard let r = rows.first(where: { $0.0.contains(p) }) else { return }
        menuTake = r.1
        let m = NSMenu()
        for (title, sel) in [("Use this take", #selector(mUse)), ("Rename…", #selector(mRename)), ("Duplicate", #selector(mDup)), ("Delete", #selector(mDel))] {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: ""); it.target = self; m.addItem(it)
        }
        _ = s
        NSMenu.popUpContextMenu(m, with: e, for: self)
    }
    @objc func mUse() { session?.doc.chooseTake(section: session?.selected ?? -1, take: menuTake) }
    @objc func mRename() { rename(menuTake) }
    @objc func mDup() { session?.doc.duplicateTake(section: session?.selected ?? -1, take: menuTake) }
    @objc func mDel() { session?.doc.deleteTake(section: session?.selected ?? -1, take: menuTake); session?.say("Take deleted. Undo brings it back (⌘Z).") }
    private func rename(_ i: Int) {
        guard let s = session, s.selected >= 0, s.selected < s.doc.sections.count, i >= 0, i < s.doc.sections[s.selected].takes.count else { return }
        if let n = askText("Name of the take", s.doc.sections[s.selected].takes[i].name) { s.doc.renameTake(section: s.selected, take: i, n) }
    }
}

func askText(_ title: String, _ value: String) -> String? {
    let a = NSAlert(); a.messageText = title
    let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f.stringValue = value
    a.accessoryView = f; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = f
    guard a.runModal() == .alertFirstButtonReturn else { return nil }
    let s = f.stringValue.trimmingCharacters(in: .whitespaces)
    return s.isEmpty ? nil : s
}

// MARK: transport

final class TransportView: NSView {
    weak var session: Session?
    override var isFlipped: Bool { true }
    private var optRects: [(NSRect, Int)] = []
    private var playRect = NSRect.zero
    var timeKey = ""
    override func draw(_ dirty: NSRect) {
        guard let s = session else { return }
        fill(bounds, Theme.bg2)
        let fpsv = s.doc.fps
        let midY = bounds.midY
        tc(s.frame, fpsv).draw(x: 16, baseline: midY + 8, Theme.mono(22), Theme.text)
        let w0 = tc(s.frame, fpsv).width(Theme.mono(22))
        var second = "of " + tc(max(0, s.doc.frames - 1), fpsv)
        if let bb = s.doc.barBeat(at: fpsv.time(s.frame)) { second = "bar \(bb.0) · beat \(bb.1)   " + second }
        second.draw(x: 16 + w0 + 12, baseline: midY + 8, Theme.mono(12, .regular), Theme.dim)
        // play: the triangle sits on its area centroid (w/6 right of the box centre), never by eye
        playRect = NSRect(x: bounds.midX - 22, y: midY - 22, width: 44, height: 44)
        fill(playRect, Theme.accent, radius: 22)
        Theme.ink.setFill()
        if s.playing {
            NSBezierPath(roundedRect: NSRect(x: playRect.midX - 7.5, y: midY - 8.5, width: 5, height: 17), xRadius: 1, yRadius: 1).fill()
            NSBezierPath(roundedRect: NSRect(x: playRect.midX + 2.5, y: midY - 8.5, width: 5, height: 17), xRadius: 1, yRadius: 1).fill()
        } else {
            let c = NSPoint(x: playRect.midX, y: midY), r: CGFloat = 9.5
            let p = NSBezierPath()
            p.move(to: NSPoint(x: c.x + r, y: c.y)); p.line(to: NSPoint(x: c.x - r / 2, y: c.y + r * 0.866)); p.line(to: NSPoint(x: c.x - r / 2, y: c.y - r * 0.866)); p.close(); p.fill()
        }
        // the few choices, right aligned on one baseline
        optRects = []
        var x = bounds.width - 16
        let opts: [(String, String)] = [("Version", s.doc.edit.current), ("Angles", s.lanesOpen ? "Open" : "Closed"), ("Snap", s.snap.rawValue), ("Tempo", "\(Int((s.rate * 100).rounded())) %")]
        for (i, o) in opts.enumerated() {
            let vw = o.1.width(Theme.font(13, .semibold)), lw = o.0.width(Theme.font(12))
            o.1.draw(x: x - vw, baseline: midY + 4.5, Theme.font(13, .semibold), Theme.accent)
            o.0.draw(x: x - vw - 8 - lw, baseline: midY + 4.5, Theme.font(12), Theme.muted)
            optRects.append((NSRect(x: x - vw - 8 - lw - 6, y: midY - 16, width: vw + lw + 20, height: 32), i))
            x -= vw + lw + 8 + 28
        }
    }
    func tc(_ f: Int, _ fps: Fps) -> String {
        let n = max(1, Int(fps.value.rounded()))
        let s = f / n
        return String(format: "%02d:%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60, f % n)
    }
    override func mouseDown(with e: NSEvent) {
        guard let s = session else { return }
        let p = convert(e.locationInWindow, from: nil)
        if playRect.insetBy(dx: -6, dy: -6).contains(p) { s.togglePlay(); return }
        guard let o = optRects.first(where: { $0.0.contains(p) }) else { return }
        let m = NSMenu()
        func add(_ t: String, _ tag: Int, _ sel: Selector, on: Bool = false) { let it = NSMenuItem(title: t, action: sel, keyEquivalent: ""); it.target = self; it.tag = tag; it.state = on ? .on : .off; m.addItem(it) }
        switch o.1 {
        case 0:
            for (i, v) in s.doc.versionNames.enumerated() { add(v + ((s.doc.edit.locked ?? []).contains(v) ? "  (original, kept)" : ""), i, #selector(mVersion(_:)), on: v == s.doc.edit.current) }
            m.addItem(.separator()); add("New copy of \(s.doc.edit.current)", 0, #selector(mCopy(_:)))
            if s.doc.edit.versions.count > 1, !s.doc.isLocked { add("Delete \(s.doc.edit.current)", 0, #selector(mDeleteVersion(_:))) }
        case 1: s.lanesOpen.toggle(); s.notify(); return
        case 2: for (i, v) in Snap.allCases.enumerated() { add(v.rawValue, i, #selector(mSnap(_:)), on: v == s.snap) }
        default: for v in [25, 50, 75, 100, 125, 150] { add("\(v) %", v, #selector(mTempo(_:)), on: Int((s.rate * 100).rounded()) == v) }
        }
        NSMenu.popUpContextMenu(m, with: e, for: self)
    }
    @objc func mVersion(_ i: NSMenuItem) { if let s = session, i.tag < s.doc.versionNames.count { s.doc.switchVersion(s.doc.versionNames[i.tag]) } }
    @objc func mCopy(_ i: NSMenuItem) { if let s = session { let n = s.doc.newVersionCopy(); s.say("You are on \(n), a copy.") } }
    @objc func mDeleteVersion(_ i: NSMenuItem) { if let s = session { s.doc.deleteVersion(s.doc.edit.current); s.say("Version deleted. Undo brings it back (⌘Z).") } }
    @objc func mSnap(_ i: NSMenuItem) { session?.snap = Snap.allCases[i.tag]; session?.notify() }
    @objc func mTempo(_ i: NSMenuItem) { session?.setTempo(Double(i.tag) / 100) }
}

// MARK: the window's content

final class RootView: NSView {
    let session: Session
    let programme = ProgrammeView(frame: .zero)
    let multiview = MultiviewView(frame: .zero)
    let controller = ControllerView(frame: .zero)
    let takes = TakesView(frame: .zero)
    let timeline = TimelineView(frame: .zero)
    let transport = TransportView(frame: .zero)
    let panel = NSView(frame: .zero)
    var onSettings: (() -> Void)?
    private var link: CADisplayLink?
    private var tabRects: [NSRect] = []
    private var gearRect = NSRect.zero
    private var lastKey = ""
    private var lastCount: Int? = nil
    var passive = false        // a second copy for the film: it only draws, the first one drives the engine
    var wide = false           // the layout of the film
    static let filmColumn: CGFloat = 640
    private var showCtl: Bool { wide ? false : session.showController }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(session s: Session) {
        session = s
        super.init(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        wantsLayer = true; layer?.backgroundColor = Theme.bg.cgColor
        programme.session = s; programme.over.session = s; multiview.session = s; controller.session = s; controller.labels = false
        takes.session = s; timeline.session = s; transport.session = s
        panel.wantsLayer = true; panel.layer?.backgroundColor = Theme.panel.cgColor; panel.layer?.cornerRadius = 6
        for v in [programme, multiview, panel, timeline, transport] as [NSView] { addSubview(v) }
        panel.addSubview(controller); panel.addSubview(takes)
        s.onState.append { [weak self] in self?.stateChanged() }
        projectChanged()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    func projectChanged() {
        multiview.rebuild(count: min(16, session.doc.padAngles.count))
        timeline.reload()
        needsLayout = true; stateChanged()
    }

    override func layout() {
        super.layout()
        let W = bounds.width, H = bounds.height, m: CGFloat = 16
        let head: CGFloat = 44, nav: CGFloat = 64
        let tlH = timeline.wantedHeight()
        if wide {
            // the film: the programme large on the left with the song under it; on the right the angles, and under them
            // the room for the filmed console and the drawn one, one above the other so a pad is found in both at a glance
            let col = RootView.filmColumn, leftW = W - col - m
            transport.frame = NSRect(x: 0, y: H - nav, width: leftW, height: nav)
            timeline.frame = NSRect(x: 0, y: H - nav - tlH, width: leftW, height: tlH)
            let pw = leftW - 2 * m, ph = (pw * 9 / 16).rounded(.down)
            programme.frame = NSRect(x: m, y: head, width: pw, height: ph)
            multiview.forceCols = 3
            multiview.frame = NSRect(x: leftW, y: head, width: col, height: multiview.height(forWidth: col, count: multiview.tiles.count))
            panel.isHidden = true
            needsDisplay = true
            return
        }
        transport.frame = NSRect(x: 0, y: H - nav, width: W, height: nav)
        timeline.frame = NSRect(x: 0, y: H - nav - tlH, width: W, height: tlH)
        let stage = NSRect(x: m, y: head, width: W - 2 * m, height: H - head - nav - tlH - m)
        let minCol: CGFloat = max(420, (W * 0.3).rounded())
        var pw = (stage.height * 16 / 9).rounded(.down), ph = stage.height
        if pw > stage.width - m - minCol { pw = stage.width - m - minCol; ph = (pw * 9 / 16).rounded(.down) }
        programme.frame = NSRect(x: stage.minX, y: stage.minY, width: pw, height: ph)
        let cx = stage.minX + pw + m, cw = stage.maxX - cx
        let n = multiview.tiles.count
        // the angles get what they need; with many angles and little room the tiles shrink so the panel below keeps its place
        var mvW = cw
        let panelMin: CGFloat = session.showController ? min(stage.height * 0.42, cw * 660 / 1218 + 64) : 150
        while multiview.height(forWidth: mvW, count: n) > stage.height - m - panelMin, mvW > 200 { mvW -= 8 }
        let mvH = multiview.height(forWidth: mvW, count: n)
        multiview.frame = NSRect(x: cx + (cw - mvW) / 2, y: stage.minY, width: mvW, height: mvH)
        panel.frame = NSRect(x: cx, y: stage.minY + mvH + m, width: cw, height: max(0, stage.maxY - (stage.minY + mvH + m)))
        let inner = NSRect(x: 0, y: 36, width: panel.bounds.width, height: max(0, panel.bounds.height - 36))
        controller.frame = inner.insetBy(dx: 10, dy: 4); takes.frame = inner
        controller.isHidden = !showCtl; takes.isHidden = showCtl
        needsDisplay = true
    }

    /// header and the two words above the panel are drawn here
    override func draw(_ dirty: NSRect) {
        let s = session
        let name = s.engine.loaded || !s.doc.project.angles.isEmpty ? s.doc.project.name : APP_NAME
        name.draw(x: 84, baseline: 27, Theme.font(14, .semibold), Theme.text, maxWidth: bounds.width * 0.4)
        if !s.doc.project.angles.isEmpty {
            let nw = min(bounds.width * 0.4, name.width(Theme.font(14, .semibold)))
            var info = "\(s.doc.padAngles.count) angles · \(s.doc.fps.label) fps"
            if s.doc.project.grid != "free" || !s.doc.bars.isEmpty { info += " · in \(s.doc.project.beatsPerBar)" }
            info += " · \(timeText(s.doc.project.duration))"
            info.draw(x: 84 + nw + 12, baseline: 27, Theme.font(12), Theme.muted)
        }
        gearRect = NSRect(x: bounds.width - 16 - 28, y: 8, width: 28, height: 28)
        stroke(gearRect, Theme.line, width: 1, radius: 14)
        if let img = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)) {
            let t = NSImage(size: img.size, flipped: false) { r in img.draw(in: r); Theme.muted.set(); r.fill(using: .sourceAtop); return true }
            t.draw(in: NSRect(x: gearRect.midX - img.size.width / 2, y: gearRect.midY - img.size.height / 2, width: img.size.width, height: img.size.height))
        }
        if wide { return }
        // the two tabs of the panel
        tabRects = []
        var x = panel.frame.minX + 14
        for (i, t) in ["Controller", "Takes"].enumerated() {
            if wide && i == 0 { continue }
            let on = (i == 0) == showCtl
            let w = t.width(Theme.font(13, .semibold))
            t.draw(x: x, baseline: panel.frame.minY + 23, Theme.font(13, .semibold), on ? Theme.text : Theme.dim)
            if on { fill(NSRect(x: x, y: panel.frame.minY + 30, width: w, height: 2), Theme.accent, radius: 1) }
            tabRects.append(NSRect(x: x - 6, y: panel.frame.minY, width: w + 12, height: 36))
            x += w + 20
        }
    }
    // the tabs are drawn over the panel: the panel is a sibling below this view's own drawing, so draw them in a thin view on top
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        if gearRect.insetBy(dx: -4, dy: -4).contains(p) { onSettings?(); return }
        for (i, r) in tabRects.enumerated() where r.contains(p) { session.showController = i == 0; needsLayout = true; session.notify() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // clicks on the tab words go to this view, not to the panel under them
        let p = convert(point, from: superview)
        if tabRects.contains(where: { $0.contains(p) }) { return self }
        return super.hitTest(point)
    }

    func stateChanged() {
        let s = session
        programme.over.needsDisplay = true; multiview.over.needsDisplay = true
        controller.needsDisplay = true; takes.needsDisplay = true; transport.needsDisplay = true
        timeline.needsDisplay = true
        if timeline.wantedHeight() != timeline.frame.height || controller.isHidden == showCtl { needsLayout = true }
        needsDisplay = true
    }

    @objc func step(_ link: CADisplayLink) { advance() }
    @objc func testStep() { advance() }
    func advance() {
        let s = session
        let host = CACurrentMediaTime()
        let fresh = passive ? false : s.engine.tick(host: host)
        if !passive { s.tick(host: host) }
        let p = s.currentPicture()
        if let pb = s.engine.buffer {
            let surface: Any? = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            programme.show(surface, s.engine.mosaic, p)
            if fresh { multiview.show(surface, s.engine.mosaic, pads: s.doc.padAngles) }
            CATransaction.commit()
        }
        // the count-down, in beats when the song has a grid, else in seconds
        var count: Int? = nil
        if let c = s.countdown(host: host) { count = max(1, Int(ceil(c))) }
        var status = ""
        if s.phase == .rec, s.selected >= 0 {
            status = s.playMode == .rehearse ? "\(s.sectionTitle(s.selected)) · rehearsal" : "\(s.sectionTitle(s.selected)) · \(s.doc.candidate?.name ?? "")"
        } else if (s.phase == .pre || s.phase == .countIn), s.selected >= 0, s.selected < s.doc.sections.count {
            status = "\(s.sectionTitle(s.selected)) starts · " + (s.playMode == .rehearse ? "rehearsal" : "Take \(s.doc.sections[s.selected].takeCount + 1)")
        } else if s.phase == .free, s.doc.candidate != nil { status = "recording" }
        programme.over.count = count; programme.over.status = status
        programme.over.empty = s.engine.loaded ? "" : !s.busyText.isEmpty ? s.busyText : (s.doc.project.angles.isEmpty ? "Open a project: File, Open (⌘O)" : "The proxies of this project are not made yet: File, Make proxies")
        timeline.setPlayhead(frame: s.frame)
        let key = "\(s.frame)|\(p.a)|\(p.b)|\(p.flash)|\(s.next)|\(s.phase)|\(s.playing)"
        if key != lastKey {
            let old = lastKey.split(separator: "|").dropFirst().joined(separator: "|"), new = key.split(separator: "|").dropFirst().joined(separator: "|")
            lastKey = key
            transport.needsDisplay = true
            if old != new { multiview.over.needsDisplay = true; programme.over.needsDisplay = true; controller.needsDisplay = true }
        }
        if host - s.lastTouch.at < 0.8 || !s.message.isEmpty && host - s.messageAt < 4.2 { controller.needsDisplay = true; programme.over.needsDisplay = true }
    }

    // MARK: keys: 1-8 cut, shift = NEXT, option = flash, space, arrows

    override func keyDown(with e: NSEvent) {
        let s = session
        let f = e.modifierFlags
        if f.contains(.command) { super.keyDown(with: e); return }
        let digits: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7]
        if let i = digits[e.keyCode] {
            if e.isARepeat { return }
            let pads = s.doc.padAngles
            if f.contains(.control) { s.select(section: i); return }
            guard i < pads.count else { s.say("Pad \(i + 1) has no angle"); return }
            if f.contains(.shift) { s.next = s.next == pads[i] ? -1 : pads[i]; s.notify() }
            else if f.contains(.option) { s.layFlash(angle: pads[i], host: e.timestamp) }
            else { s.cut(to: pads[i], host: e.timestamp, fade: s.padMode == .fade ? s.fadeFrames : 0) }
            return
        }
        switch e.keyCode {
        case 49: s.togglePlay()                                             // space
        case 123: s.step(f.contains(.shift) ? -Int(s.doc.fps.value) : -1)   // left
        case 124: s.step(f.contains(.shift) ? Int(s.doc.fps.value) : 1)     // right
        case 126: s.select(section: max(0, (s.selected < 0 ? 1 : s.selected) - 1))   // up
        case 125: s.select(section: s.selected + 1)                         // down
        case 36: s.take()                                                   // return
        case 53: s.select(section: -1)                                      // esc: the whole song
        case 115: s.toStart()                                               // home
        case 48: s.lanesOpen.toggle(); s.notify()                           // tab
        case 37: s.playMode = s.playMode == .loop ? .once : .loop; s.notify()   // L
        case 31: s.overdub.toggle(); s.notify()                             // O
        case 8: s.showController.toggle(); needsLayout = true; s.notify()   // C
        default: super.keyDown(with: e)
        }
    }
}

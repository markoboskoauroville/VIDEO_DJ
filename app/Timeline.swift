// Timeline.swift: the song (fixed, the clock of everything) with its sections above, the flashes, and the edit: one track
// (closed) or a lane for every angle (open). Everything he made can be changed here: a cut moved, its angle replaced,
// a fade set or removed, a flash moved or deleted, a section renamed, split, merged, its edge moved.
import AppKit
import AVFoundation

final class TimelineView: NSView {
    weak var session: Session?
    private var peaks: [Float] = []
    private let head = CALayer()
    private let mx: CGFloat = 16
    private var drag: Drag? = nil
    private var menuFrame = 0, menuSeg: Seg? = nil, menuFlash: FlashSeg? = nil, menuSection = -1
    override var isFlipped: Bool { true }

    enum Drag { case scrub, cut(sec: Int, cut: Int, f: Int), edge(after: Int, f: Int), flash(sec: Int, idx: Int, f: Int, grab: Int) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        head.backgroundColor = Theme.text.cgColor; head.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull()]
        head.zPosition = 10
        layer?.addSublayer(head)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var W: CGFloat { max(1, bounds.width - 2 * mx) }
    private var frames: Int { max(1, session?.doc.frames ?? 1) }
    private func x(_ f: Int) -> CGFloat { mx + CGFloat(f) / CGFloat(frames) * W }
    private func frame(atX px: CGFloat) -> Int { min(frames - 1, max(0, Int(((px - mx) / W * CGFloat(frames)).rounded()))) }
    private let ySec: CGFloat = 10, yWave: CGFloat = 38, yFlash: CGFloat = 108, yTrack: CGFloat = 124
    private var lanes: Int { session?.doc.padAngles.count ?? 0 }
    private var trackH: CGFloat { (session?.lanesOpen ?? false) ? CGFloat(max(1, lanes)) * 23 - 3 : 40 }
    func wantedHeight() -> CGFloat { yTrack + trackH + 10 }

    func reload() {
        peaks = []
        guard let s = session, !s.doc.project.songPath.isEmpty else { needsDisplay = true; return }
        let url = URL(fileURLWithPath: s.doc.project.songPath)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = TimelineView.readPeaks(url, bins: 3000)
            DispatchQueue.main.async { self?.peaks = p; self?.needsDisplay = true }
        }
    }
    /// The real waveform of the song: the loudest sample of each slice, so silence, entries and the fade are what he sees.
    static func readPeaks(_ url: URL, bins: Int) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let total = Int(file.length)
        guard total > 0, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16) else { return [] }
        var out = [Float](repeating: 0, count: bins)
        var pos = 0
        while pos < total {
            do { try file.read(into: buf) } catch { break }
            let n = Int(buf.frameLength); if n == 0 { break }
            guard let ch = buf.floatChannelData else { break }
            let chans = Int(buf.format.channelCount)
            for c in 0..<chans {
                let p = ch[c]
                var i = 0
                while i < n {
                    let b = min(bins - 1, (pos + i) * bins / total)
                    let v = abs(p[i]); if v > out[b] { out[b] = v }
                    i += 2
                }
            }
            pos += n
        }
        let top = max(0.05, out.max() ?? 1)
        return out.map { min(1, $0 / top) }
    }

    var headRect: CGRect { head.frame }
    /// a film draws the head itself, on top of a kept picture of the rest
    var headHidden: Bool { get { head.isHidden } set { head.isHidden = newValue } }
    func setPlayhead(frame f: Int) {
        let px = x(f)
        let r = CGRect(x: (px - 1).rounded(), y: 4, width: 2, height: bounds.height - 8)
        if head.frame != r { head.frame = r }
    }

    override func draw(_ dirty: NSRect) {
        guard let s = session else { return }
        let doc = s.doc
        fill(bounds, Theme.bg2)
        fill(NSRect(x: 0, y: 0, width: bounds.width, height: 1), NSColor.black)
        guard !doc.project.angles.isEmpty else { return }
        let secs = doc.sections
        // sections
        for (i, c) in secs.enumerated() {
            let r = NSRect(x: x(c.start), y: ySec, width: max(2, x(c.end) - x(c.start) - 1), height: 22)
            let sel = i == s.selected
            fill(r, sel ? Theme.accent : Theme.panel2, radius: 4)
            let label = c.name.isEmpty ? "\(i + 1)" : "\(i + 1) · \(c.name)"
            if r.width > 16 { label.draw(x: r.minX + 7, baseline: r.minY + 15.5, Theme.font(11, .semibold), sel ? Theme.ink : Theme.muted, maxWidth: r.width - 10) }
            if !c.takes.isEmpty, r.width > 34 {      // how many takes this section has
                let t = "\(c.takes.count)"
                t.draw(x: r.maxX - 6, baseline: r.minY + 15.5, Theme.font(10, .medium), sel ? Theme.ink.withAlphaComponent(0.7) : Theme.dim, align: .right)
            }
        }
        // the song
        if !peaks.isEmpty {
            let selR: ClosedRange<Int>? = (s.selected >= 0 && s.selected < secs.count) ? secs[s.selected].start...secs[s.selected].end : nil
            let step: CGFloat = 3
            var px = mx
            let grey = Theme.rgb(0x5a5b60)
            while px < mx + W {
                // the song begins after the lead-in, if the film has one
                let dur = CGFloat(doc.project.duration), lead = CGFloat(doc.project.leadIn), sd = max(0.001, dur - lead)
                let t0 = (px - mx) / W * dur - lead, t1 = (px + step - mx) / W * dur - lead
                let b0 = Int(floor(t0 / sd * CGFloat(peaks.count))), b1 = max(b0 + 1, Int(t1 / sd * CGFloat(peaks.count)))
                var v: Float = 0
                if b1 > 0 { for b in max(0, b0)..<min(peaks.count, b1) { v = max(v, peaks[b]) } }
                let h = max(1, CGFloat(v) * 31)
                let f = frame(atX: px)
                ((selR?.contains(f) ?? false) ? Theme.accent : grey).setFill()
                NSRect(x: px, y: yWave + 32 - h, width: 2, height: 2 * h).fill()
                px += step
            }
        } else { "reading the song…".draw(x: mx, baseline: yWave + 36, Theme.font(11), Theme.dim) }
        // bar lines and strokes when there is room for them
        let perBar = doc.bars.count > 1 ? W / CGFloat(doc.bars.count) : 0
        if perBar >= 5 { for b in doc.bars { if let t = b.first { fill(NSRect(x: x(doc.fps.frame(t)), y: yWave + 60, width: 1, height: 5), Theme.dim) } } }
        // flashes: above the base, the base runs on
        for fl in doc.flashes {
            let r = NSRect(x: x(fl.f), y: yFlash, width: max(3, x(fl.end) - x(fl.f)), height: 10)
            fill(r, Theme.angle(doc.pad(ofAngle: fl.a)).withAlphaComponent(fl.opacity < 1 ? 0.6 : 1), radius: 2)
        }
        // the base
        let open = s.lanesOpen
        let pads = doc.padAngles
        if open {
            for (li, a) in pads.enumerated() {
                let y = yTrack + CGFloat(li) * 23
                let cov = doc.project.angles[a].covers
                if cov.count == 2 { fill(NSRect(x: x(doc.fps.frame(cov[0])), y: y + 9, width: x(doc.fps.frame(cov[1])) - x(doc.fps.frame(cov[0])), height: 2), Theme.angle(li).withAlphaComponent(0.28), radius: 1) }
                fill(NSRect(x: 1, y: y + 3, width: 13, height: 14), Theme.angle(li), radius: 3)
                "\(li + 1)".draw(x: 7.5, baseline: y + 13.5, Theme.font(9, .bold), Theme.rgb(0x111111), align: .center)
            }
        }
        for (i, g) in doc.segs.enumerated() {
            let pad = doc.pad(ofAngle: g.a)
            let y = open ? yTrack + CGFloat(max(0, pad)) * 23 : yTrack, h: CGFloat = open ? 20 : 40
            let x0 = x(g.f), x1 = x(g.end)
            let r = NSRect(x: x0, y: y, width: max(1, x1 - x0 - 1), height: h)
            fill(r, Theme.block(pad), radius: 3)
            if g.fade > 0, i > 0 {
                let fw = max(2, x(g.f + g.fade) - x0)
                let prev = doc.pad(ofAngle: doc.segs[i - 1].a)
                let fr = NSRect(x: x0, y: y, width: min(fw, r.width), height: h)
                if open { fill(fr, Theme.bg2) }
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: fr, xRadius: 3, yRadius: 3).addClip()
                if !open { NSGradient(starting: Theme.block(prev), ending: Theme.block(pad))?.draw(in: fr, angle: 0) }
                // the fade as it was played: the curve of his fader, or a straight line
                let p = NSBezierPath()
                p.move(to: NSPoint(x: fr.minX, y: fr.maxY))
                let n = max(1, g.fade)
                for kk in 0...n {
                    var m = Double(kk) / Double(n)
                    if let c = g.curve, kk < c.count { m = c[kk] }
                    p.line(to: NSPoint(x: fr.minX + fr.width * CGFloat(kk) / CGFloat(n), y: fr.maxY - fr.height * CGFloat(m)))
                }
                if open { p.line(to: NSPoint(x: fr.maxX, y: fr.maxY)); p.close(); Theme.block(pad).setFill(); p.fill() }
                else { Theme.rgb(0x111111).withAlphaComponent(0.8).setStroke(); p.lineWidth = 1.2; p.stroke() }
                NSGraphicsContext.restoreGraphicsState()
            }
            if !open, r.width > 16 { "\(pad + 1)".draw(x: r.minX + 5 + (g.fade > 0 ? min(r.width - 14, x(g.f + g.fade) - x0) : 0), baseline: r.midY + 4, Theme.font(11, .bold), Theme.rgb(0x111111)) }
        }
        // the selected section: where it is recorded, and the roll before and after it
        if s.selected >= 0, s.selected < secs.count {
            let c = secs[s.selected]
            let fpsv = doc.fps.value
            let pre = Int((s.preRoll * s.rate * fpsv).rounded()), post = Int((s.postRoll * s.rate * fpsv).rounded())
            let top = ySec, bottom = bounds.height - 8
            hatch(NSRect(x: x(max(0, c.start - pre)), y: top, width: x(c.start) - x(max(0, c.start - pre)), height: bottom - top))
            hatch(NSRect(x: x(c.end), y: top, width: x(min(frames, c.end + post)) - x(c.end), height: bottom - top))
            fill(NSRect(x: x(c.start), y: top, width: x(c.end) - x(c.start), height: bottom - top), Theme.accent.withAlphaComponent(0.05))
            fill(NSRect(x: x(c.start) - 1, y: top, width: 2, height: bottom - top), Theme.accent)
            fill(NSRect(x: x(c.end) - 1, y: top, width: 2, height: bottom - top), Theme.accent)
        }
        // what is being dragged
        switch drag {
        case .cut(_, _, let f), .edge(_, let f): fill(NSRect(x: x(f) - 0.5, y: ySec, width: 1, height: bounds.height - ySec - 8), Theme.text)
        case .flash(_, _, let f, _): fill(NSRect(x: x(f), y: yFlash - 2, width: 3, height: 14), Theme.text)
        default: break
        }
    }
    private func hatch(_ r: NSRect) {
        guard r.width > 0.5 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).addClip()
        Theme.text.withAlphaComponent(0.09).setStroke()
        var px = r.minX - r.height
        while px < r.maxX { let p = NSBezierPath(); p.move(to: NSPoint(x: px, y: r.maxY)); p.line(to: NSPoint(x: px + r.height, y: r.minY)); p.lineWidth = 2; p.stroke(); px += 7 }
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: the mouse

    private func segHit(_ p: NSPoint) -> Seg? {
        guard let s = session, p.y >= yTrack, p.y <= yTrack + trackH else { return nil }
        let f = frame(atX: p.x)
        let g = s.doc.segs[s.doc.segIndex(at: f)]
        if s.lanesOpen { let lane = Int((p.y - yTrack) / 23); if s.doc.pad(ofAngle: g.a) != lane { return nil } }
        return g
    }
    private func flashHit(_ p: NSPoint) -> FlashSeg? {
        guard let s = session, p.y >= yFlash - 3, p.y <= yFlash + 13 else { return nil }
        return s.doc.flashes.first { p.x >= x($0.f) - 2 && p.x <= max(x($0.end), x($0.f) + 3) + 2 }
    }
    override func mouseDown(with e: NSEvent) {
        guard let s = session, !s.doc.project.angles.isEmpty else { return }
        window?.makeFirstResponder(superview)
        let p = convert(e.locationInWindow, from: nil)
        let secs = s.doc.sections
        if p.y >= ySec, p.y <= ySec + 22 {
            if let i = secs.indices.dropLast().first(where: { abs(x(secs[$0].end) - p.x) <= 3 }) { drag = .edge(after: i, f: secs[i].end); return }
            let f = frame(atX: p.x)
            if let i = secs.firstIndex(where: { f >= $0.start && f < $0.end }) {
                if e.clickCount == 2 { if let n = askText("Name of the section", secs[i].name) { s.doc.renameSection(i, n) }; return }
                s.select(section: i == s.selected ? -1 : i)
            }
            return
        }
        if let fl = flashHit(p) { drag = .flash(sec: fl.sec, idx: fl.idx, f: fl.f, grab: frame(atX: p.x) - fl.f); return }
        if p.y >= yTrack, p.y <= yTrack + trackH, let g = s.doc.segs.first(where: { $0.cut >= 0 && abs(x($0.f) - p.x) <= 4 }) {
            drag = .cut(sec: g.sec, cut: g.cut, f: g.f); needsDisplay = true; return
        }
        drag = .scrub
        s.seek(frame: frame(atX: p.x))
    }
    override func mouseDragged(with e: NSEvent) {
        guard let s = session else { return }
        let f = frame(atX: convert(e.locationInWindow, from: nil).x)
        switch drag {
        case .scrub: s.engine.seek(frame: f)
        case .cut(let a, let b, _): drag = .cut(sec: a, cut: b, f: f); s.engine.seek(frame: f); needsDisplay = true
        case .edge(let a, _): drag = .edge(after: a, f: f); needsDisplay = true
        case .flash(let a, let b, _, let g): drag = .flash(sec: a, idx: b, f: max(0, f - g), grab: g); needsDisplay = true
        case nil: break
        }
    }
    override func mouseUp(with e: NSEvent) {
        guard let s = session else { return }
        switch drag {
        case .cut(let a, let b, let f): s.doc.changeCut(sec: a, cut: b) { $0.f = f; $0.raw = f }
        case .edge(let a, let f): s.doc.moveSectionEdge(after: a, to: f)
        case .flash(let a, let b, let f, _): s.doc.changeFlash(sec: a, idx: b) { let d = f - $0.f; $0.f = f; $0.contact += d }
        default: break
        }
        drag = nil; needsDisplay = true
    }

    override func rightMouseDown(with e: NSEvent) {
        guard let s = session, !s.doc.project.angles.isEmpty else { return }
        let p = convert(e.locationInWindow, from: nil)
        let m = NSMenu()
        menuFrame = frame(atX: p.x); menuSeg = nil; menuFlash = nil
        func add(_ t: String, _ tag: Int, _ sel: Selector, to menu: NSMenu, on: Bool = false) { let it = NSMenuItem(title: t, action: sel, keyEquivalent: ""); it.target = self; it.tag = tag; it.state = on ? .on : .off; menu.addItem(it) }
        func angles(_ title: String, _ sel: Selector, current: Int) -> NSMenuItem {
            let sub = NSMenu()
            for (i, a) in s.doc.padAngles.enumerated() { add("\(i + 1) · \(s.doc.project.angles[a].label)", a, sel, to: sub, on: a == current) }
            let it = NSMenuItem(title: title, action: nil, keyEquivalent: ""); it.submenu = sub; return it
        }
        if p.y >= ySec, p.y <= ySec + 22 {
            menuSection = s.doc.sectionIndex(at: menuFrame)
            add("Rename…", 0, #selector(mRenameSection), to: m)
            add("Split at the playhead", 0, #selector(mSplit), to: m)
            if menuSection + 1 < s.doc.sections.count { add("Merge with the next", 0, #selector(mMerge), to: m) }
        } else if let fl = flashHit(p) {
            menuFlash = fl
            m.addItem(angles("Flash of", #selector(mFlashAngle(_:)), current: fl.a))
            let sub = NSMenu()
            for n in [2, 4, 6, 8, 12, 25] { add("\(n) frames", n, #selector(mFlashLen(_:)), to: sub, on: fl.end - fl.f == n) }
            let it = NSMenuItem(title: "Length", action: nil, keyEquivalent: ""); it.submenu = sub; m.addItem(it)
            add("Delete the flash", 0, #selector(mFlashDelete), to: m)
        } else if let g = segHit(p) {
            menuSeg = g
            if g.cut >= 0 {
                m.addItem(angles("This shot is", #selector(mSegAngle(_:)), current: g.a))
                let sub = NSMenu()
                add("Cut", 0, #selector(mFade(_:)), to: sub, on: g.fade == 0)
                for n in [6, 12, 25, 50, 100] { add("Fade, \(n) frames", n, #selector(mFade(_:)), to: sub, on: g.fade == n) }
                let it = NSMenuItem(title: "It begins with a", action: nil, keyEquivalent: ""); it.submenu = sub; m.addItem(it)
                add("Remove this cut", 0, #selector(mDeleteCut), to: m)
                m.addItem(.separator())
            }
            m.addItem(angles("Cut here to", #selector(mCutHere(_:)), current: -1))
            m.addItem(angles("Flash here of", #selector(mFlashHere(_:)), current: -1))
        } else { return }
        NSMenu.popUpContextMenu(m, with: e, for: self)
    }
    @objc func mRenameSection() { if let s = session, menuSection >= 0, menuSection < s.doc.sections.count, let n = askText("Name of the section", s.doc.sections[menuSection].name) { s.doc.renameSection(menuSection, n) } }
    @objc func mSplit() { if let s = session { s.doc.splitSection(at: s.frame) } }
    @objc func mMerge() { session?.doc.mergeSection(withNext: menuSection) }
    @objc func mSegAngle(_ i: NSMenuItem) { if let s = session, let g = menuSeg { let id = s.doc.project.angles[i.tag].id; s.doc.changeCut(sec: g.sec, cut: g.cut) { $0.angle = id } } }
    @objc func mFade(_ i: NSMenuItem) { if let g = menuSeg { session?.doc.changeCut(sec: g.sec, cut: g.cut) { $0.fade = i.tag; $0.curve = nil } } }
    @objc func mDeleteCut() { if let g = menuSeg { session?.doc.deleteCut(sec: g.sec, cut: g.cut) } }
    @objc func mCutHere(_ i: NSMenuItem) { session?.doc.addCut(frame: menuFrame, angle: i.tag) }
    @objc func mFlashHere(_ i: NSMenuItem) {
        guard let s = session else { return }
        let f = menuFrame, a = i.tag, before = s.flashBefore, after = s.flashAfter
        let si = s.doc.sectionIndex(at: f)
        s.doc.mutate { secs in
            let ti = s.doc.editableTake(&secs, si)
            secs[si].takes[ti].flashes.append(s.doc.makeFlash(angle: a, contact: f, before: before, after: after, opacity: 1))
            secs[si].takes[ti].flashes.sort { $0.f < $1.f }
        }
    }
    @objc func mFlashAngle(_ i: NSMenuItem) { if let s = session, let fl = menuFlash { let id = s.doc.project.angles[i.tag].id; s.doc.changeFlash(sec: fl.sec, idx: fl.idx) { $0.angle = id } } }
    @objc func mFlashLen(_ i: NSMenuItem) { if let fl = menuFlash { session?.doc.changeFlash(sec: fl.sec, idx: fl.idx) { let c = $0.contact; $0.len = i.tag; $0.f = max(0, c - i.tag / 2) } } }
    @objc func mFlashDelete() { if let fl = menuFlash { session?.doc.deleteFlash(sec: fl.sec, idx: fl.idx) } }
}

// Extra.swift: the settings page (the controller large, every function written on it) and the test runner.
import AppKit
import QuartzCore

final class SettingsView: NSView {
    let session: Session
    let controller = ControllerView(frame: .zero)
    private var selCtl: Ctl? = nil, selPad = -1
    private var steppers: [(NSRect, String, Double)] = []
    private var versionRect = NSRect.zero
    private var timer: Timer?
    override var isFlipped: Bool { true }
    init(session s: Session) {
        session = s
        super.init(frame: NSRect(x: 0, y: 0, width: 1500, height: 800))
        wantsLayer = true; layer?.backgroundColor = Theme.bg.cgColor
        controller.session = s; controller.labels = true
        controller.wantsLayer = true; controller.layer?.backgroundColor = Theme.panel.cgColor; controller.layer?.cornerRadius = 8
        controller.onSelect = { [weak self] c, p in self?.selCtl = c; self?.selPad = p; self?.needsDisplay = true }
        addSubview(controller)
        s.onState.append { [weak self] in self?.controller.needsDisplay = true; self?.needsDisplay = true }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in if self?.window?.isVisible ?? false { self?.controller.needsDisplay = true } }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let side: CGFloat = 340
        controller.frame = NSRect(x: 16, y: 44, width: bounds.width - side - 48, height: bounds.height - 60)
    }
    override func draw(_ dirty: NSRect) {
        let s = session
        "Controller".draw(x: 84, baseline: 27, Theme.font(14, .semibold), Theme.text)
        let dev = s.midi.connected ? s.midi.devices.joined(separator: ", ") : "DJControl Mix Ultra"
        dev.draw(x: 84 + "Controller".width(Theme.font(14, .semibold)) + 12, baseline: 27, Theme.font(12), Theme.muted)
        let dw = dev.width(Theme.font(12))
        (s.midi.connected ? "connected" : "not connected: keys and mouse do the same").draw(x: 84 + "Controller".width(Theme.font(14, .semibold)) + 24 + dw, baseline: 27, Theme.font(12, .medium), s.midi.connected ? Theme.rgb(0x8fcf8a) : Theme.warn)
        let x = bounds.width - 340 - 16, w: CGFloat = 340
        var y: CGFloat = 44
        func card(_ h: CGFloat, _ title: String) -> NSRect {
            let r = NSRect(x: x, y: y, width: w, height: h); fill(r, Theme.panel, radius: 8)
            title.draw(x: x + 16, baseline: y + 30, Theme.font(14, .semibold), Theme.text, maxWidth: w - 32)
            y += h + 16; return r
        }
        // the control he touched or clicked
        var title = "Touch or click a control", does = "", sends = ""
        if selPad >= 0 {
            title = "Pad \(selPad + 1)"
            switch s.job(pad: selPad, shift: false) {
            case .angle(let a): does = "Cuts to \(s.angleName(a)). With SHIFT or CUE: it waits as NEXT."
            case .flash(let a): does = "Lays a flash of \(s.angleName(a)) on the nearest stroke; the base runs on. With SHIFT: section \(selPad - 7)."
            case .section(let n): does = "Selects section \(n + 1)."
            case .none: does = "No angle on this pad yet."
            }
            sends = "\(selPad < 8 ? "96" : "97") · note = pad mode + \(selPad % 8)"
        } else if let c = selCtl {
            title = c.rawValue; does = ControllerView.job(c, s)
            if does.contains("coming") { does += ". It already reacts; its work arrives in a later version." }
        }
        let c1 = card(132, title)
        if !does.isEmpty { drawWrapped(does, NSRect(x: c1.minX + 16, y: c1.minY + 44, width: w - 32, height: 60), Theme.font(12.5), Theme.text) }
        if !sends.isEmpty { sends.draw(x: c1.minX + 16, baseline: c1.maxY - 14, Theme.mono(11, .regular), Theme.muted) }
        let c2 = card(150, "Lights")
        let rows: [(NSColor, NSColor, Bool, String)] = [(Theme.rgb(0x1c4a80), Theme.rgb(0x6db6ff), false, "lit: the angle that is live"), (Theme.rgb(0x182c44), Theme.led, true, "blinking: NEXT, waiting"), (Theme.rgb(0x222226), Theme.rgb(0x4a4a50), false, "dark: an angle, or no picture here")]
        for (i, r) in rows.enumerated() {
            let b = NSRect(x: c2.minX + 16, y: c2.minY + 46 + CGFloat(i) * 22, width: 18, height: 14)
            fill(b, r.0, radius: 3); stroke(b, r.1, width: 1.3, radius: 3, dash: r.2 ? [3, 2] : nil)
            r.3.draw(x: b.maxX + 10, baseline: b.minY + 11, Theme.font(12), Theme.text)
        }
        drawWrapped("The pads of the Mix Ultra are one colour. Colours are on the screen.", NSRect(x: c2.minX + 16, y: c2.minY + 114, width: w - 32, height: 32), Theme.font(11.5), Theme.muted)
        let c3 = card(170, "Timing")
        steppers = []
        let items: [(String, String, Double, Double, String)] = [("Pre-roll", "preRoll", s.preRoll, 1, "s"), ("Post-roll", "postRoll", s.postRoll, 1, "s"), ("Your hand", "latencyMs", s.latencyMs, 10, "ms earlier")]
        for (i, it) in items.enumerated() {
            let ry = c3.minY + 44 + CGFloat(i) * 34
            it.0.draw(x: c3.minX + 104, baseline: ry + 18, Theme.font(12), Theme.muted, align: .right)
            let box = NSRect(x: c3.minX + 116, y: ry, width: w - 132, height: 28)
            fill(box, Theme.panel2, radius: 6)
            "\(Int(it.2)) \(it.4)".draw(x: box.minX + 10, baseline: ry + 18.5, Theme.font(13, .medium), Theme.text)
            let minus = NSRect(x: box.maxX - 60, y: ry, width: 30, height: 28), plus = NSRect(x: box.maxX - 30, y: ry, width: 30, height: 28)
            "–".draw(x: minus.midX, baseline: ry + 19, Theme.font(15, .medium), Theme.accent, align: .center)
            "+".draw(x: plus.midX, baseline: ry + 19, Theme.font(15, .medium), Theme.accent, align: .center)
            steppers.append((minus, it.1, -it.3)); steppers.append((plus, it.1, it.3))
        }
        "0 until it is measured.".draw(x: c3.minX + 116, baseline: c3.maxY - 12, Theme.font(11), Theme.dim)
        // the version: small, plain; a click opens the newest build
        let v = "v\(VERSION)"
        versionRect = NSRect(x: bounds.width - 16 - 60, y: bounds.height - 30, width: 60, height: 20)
        v.draw(x: bounds.width - 16, baseline: bounds.height - 14, Theme.font(11), Theme.dim, align: .right)
    }
    private func drawWrapped(_ t: String, _ r: NSRect, _ f: NSFont, _ c: NSColor) {
        let ps = NSMutableParagraphStyle(); ps.lineBreakMode = .byWordWrapping; ps.lineSpacing = 2
        (t as NSString).draw(with: r, options: [.usesLineFragmentOrigin], attributes: [.font: f, .foregroundColor: c, .paragraphStyle: ps])
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if versionRect.contains(p), let u = URL(string: "https://github.com/\(Updater.Config.repo)/releases/latest") { NSWorkspace.shared.open(u); return }
        for st in steppers where st.0.contains(p) {
            let d = UserDefaults.standard
            switch st.1 {
            case "preRoll": session.preRoll = max(0, session.preRoll + st.2)
            case "postRoll": session.postRoll = max(0, session.postRoll + st.2)
            default: d.set(max(0, session.latencyMs + st.2), forKey: "latencyMs")
            }
            needsDisplay = true; session.notify()
        }
    }
}

/// A test drives the real app through the same input path as a hand: MIDI bytes go into Midi.handle, keys into the pads.
/// Script: a JSON list of steps; the answers are written as JSON beside it (<script>.result.json). The window stays behind, silent.
final class TestRun {
    let app: AppDelegate
    let url: URL
    var steps: [[String: Any]] = []
    var out: [[String: Any]] = []
    var i = 0
    var sampling: (until: Double, rows: [[Any]])? = nil
    var timer: Timer?
    init(app a: AppDelegate, script: URL) { app = a; url = script }

    func start() {
        steps = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [[String: Any]]) ?? []
        // without a visible window the screen's own link may not run: the same step, 60 times a second
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.frame() }
        if let t = timer { RunLoop.main.add(t, forMode: .common) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.next() }
    }
    private func frame() {
        guard let l = Optional(app.root) else { return }
        _ = l
        app.root.perform(#selector(RootView.testStep))
        if var s = sampling {
            let e = app.session.engine
            let p = app.session.currentPicture()
            var row: [Any] = [CACurrentMediaTime(), e.shownFrame, p.a, p.b, p.mix, p.flash]
            if let c = e.testCode(angle: max(0, p.a)) { row.append(c.frame); row.append(c.angle) }
            s.rows.append(row); sampling = s
            if CACurrentMediaTime() >= s.until { out.append(["step": i - 1, "samples": s.rows]); sampling = nil; next() }
        }
    }
    private func finish() {
        let r = url.deletingPathExtension().appendingPathExtension("result.json")
        if let d = try? JSONSerialization.data(withJSONObject: out, options: []) { try? d.write(to: r) }
        app.session.midi.allOff()
        NSApp.terminate(nil)
    }
    private func state() -> [String: Any] {
        let s = app.session, d = s.doc
        return ["frame": s.frame, "playing": s.playing, "phase": "\(s.phase)", "selected": s.selected, "next": s.next, "live": s.liveAngle,
                "loaded": s.engine.loaded, "tempo": s.rate, "ticks": s.engine.ticks, "newFrames": s.engine.newFrames, "saveErrors": d.saveErrors,
                "version": d.edit.current, "message": s.message, "midi": s.midi.devices, "frames": d.frames,
                "segs": d.segs.map { [$0.f, $0.end, $0.a, $0.fade] }, "flashes": d.flashes.map { [$0.f, $0.end, $0.a] },
                "sections": d.sections.map { ["start": $0.start, "end": $0.end, "takes": $0.takes.map { ["name": $0.name, "cuts": $0.cuts.map { [$0.f, $0.raw, d.angleIndex($0.angle), $0.fade] }, "flashes": $0.flashes.count] }, "chosen": $0.chosen] as [String: Any] },
                "log": Array(s.eventLog.suffix(60)), "touch": "\(s.lastTouch.name)|\(s.lastTouch.value)"]
    }
    func next() {
        guard i < steps.count else { finish(); return }
        let st = steps[i]; i += 1
        let s = app.session
        let what = (st["do"] as? String) ?? ""
        var wait = 0.0
        switch what {
        case "open": out.append(["step": i - 1, "open": app.open(URL(fileURLWithPath: (st["path"] as? String) ?? ""))]); wait = 0.5
        case "wait": wait = (st["s"] as? Double) ?? 0.5
        case "play": s.play()
        case "stop": s.stop()
        case "seek": s.seek(frame: (st["frame"] as? Int) ?? 0); wait = 0.25
        case "select": s.select(section: (st["section"] as? Int) ?? -1); wait = 0.25
        case "set":
            if let v = st["playMode"] as? String, let m = PlayMode(rawValue: v) { s.playMode = m }
            if let v = st["padMode"] as? String, let m = PadMode(rawValue: v) { s.padMode = m }
            if let v = st["overdub"] as? Bool { s.overdub = v }
            if let v = st["tempo"] as? Double { s.setTempo(v) }
            if let v = st["preRoll"] as? Double { s.preRoll = v }
            if let v = st["postRoll"] as? Double { s.postRoll = v }
            if let v = st["latencyMs"] as? Double { s.latencyMs = v }
            if let v = st["snap"] as? String, let m = Snap(rawValue: v) { s.snap = m }
            if let v = st["controller"] as? Bool { s.showController = v; app.root.needsLayout = true }
            if let v = st["lanes"] as? Bool { s.lanesOpen = v }
            s.notify()
        case "midi":      // the bytes of the controller, into the same handler as the real port
            if let b = st["bytes"] as? [Int], b.count == 3 { s.midi.handle(b[0], b[1], b[2], host: CACurrentMediaTime()) }
        case "undo": s.undo()
        case "redo": s.redo()
        case "version": if (st["copy"] as? Bool) ?? false { s.doc.newVersionCopy() } else if let n = st["name"] as? String { s.doc.switchVersion(n) }
        case "import": do { out.append(["step": i - 1, "import": try s.doc.importEdit(URL(fileURLWithPath: (st["path"] as? String) ?? ""))]) } catch { out.append(["step": i - 1, "import": "error: \(error.localizedDescription)"]) }
        case "settings": app.openSettings(); app.settings?.orderBack(nil); wait = 0.3
        case "state": out.append(["step": i - 1, "state": state()])
        case "sample": sampling = (CACurrentMediaTime() + ((st["s"] as? Double) ?? 1), []); return
        case "untilFrame":   // waits until the picture reaches a frame (or a time-out)
            let target = (st["frame"] as? Int) ?? 0, limit = CACurrentMediaTime() + ((st["timeout"] as? Double) ?? 30)
            poll(target, limit); return
        default: out.append(["step": i - 1, "unknown": what])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.next() }
    }
    private func poll(_ target: Int, _ limit: Double) {
        if app.session.frame >= target || CACurrentMediaTime() > limit { next(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { self.poll(target, limit) }
    }
}

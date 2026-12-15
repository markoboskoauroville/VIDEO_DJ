// Session.swift: what a press means. Every input (controller, keyboard, mouse, a test's MIDI port) arrives here as the same
// events and goes the same way into the edit. The state of the round (count-in, pre-roll, recording, post-roll) lives here.
import AppKit
import QuartzCore

enum Phase: Equatable { case idle, countIn, pre, rec, post, free }

/// What a control does now, in plain words, for the controller picture: ("Tempo", "62 %").
struct Touch { var ctl: Ctl?; var pad: Int; var name: String; var value: String; var at: Double }

final class Session {
    let doc = Doc()
    let engine = Engine()
    let midi = Midi()
    // modes
    var padMode: PadMode = .cut
    var playMode: PlayMode = .once
    var overdub = true
    var snap: Snap = .off
    var snapStrength = 1.0
    var selected = -1                 // the selected section, -1 = none (the whole song)
    var next = -1                     // the cued angle (NEXT), -1 = none
    var phase: Phase = .idle
    var lanesOpen = false
    var showController = true
    // settings
    var preRoll: Double { get { UserDefaults.standard.object(forKey: "preRoll") as? Double ?? 10 } set { UserDefaults.standard.set(newValue, forKey: "preRoll") } }
    var postRoll: Double { get { UserDefaults.standard.object(forKey: "postRoll") as? Double ?? 3 } set { UserDefaults.standard.set(newValue, forKey: "postRoll") } }
    /// the measured delay of hand, controller and screen in REAL milliseconds (0 until measured): constant in real time, so at half tempo it is half as many song frames
    var latencyMs: Double { get { UserDefaults.standard.double(forKey: "latencyMs") } set { UserDefaults.standard.set(newValue, forKey: "latencyMs") } }
    var fadeFrames: Int { get { UserDefaults.standard.object(forKey: "fadeFrames") as? Int ?? 25 } set { UserDefaults.standard.set(newValue, forKey: "fadeFrames") } }
    var flashBefore: Int { get { UserDefaults.standard.object(forKey: "flashBefore") as? Int ?? 3 } set { UserDefaults.standard.set(newValue, forKey: "flashBefore") } }
    var flashAfter: Int { get { UserDefaults.standard.object(forKey: "flashAfter") as? Int ?? 3 } set { UserDefaults.standard.set(newValue, forKey: "flashAfter") } }
    // live state
    private var countInEnd = 0.0
    private var pendingFirst: (angle: Int, host: Double)? = nil
    private var override: (angle: Int, until: Int)? = nil
    private var shiftHeld = false, cueHeld = false
    var busyText = ""                  // long work that is running (making proxies)
    var message = ""                   // one calm line for the person
    var messageAt = 0.0
    var onState: [() -> Void] = []
    // the controller picture
    var values: [Ctl: Double] = [:]    // where each fader and knob is (unknown until it was touched or the device told us)
    var down: Set<Ctl> = []
    var padsDown: Set<Int> = []
    var lastTouch = Touch(ctl: nil, pad: -1, name: "", value: "", at: 0)
    var jogAngle: [Double] = [0, 0]
    var eventLog: [String] = []        // for the tests: what arrived and what it did
    private var blinkOn = false
    private var lastBlink = 0.0
    // fader fades
    private var xfStart: (value: Double, frame: Int, host: Double)? = nil
    private var xfCurve: [(Int, Double)] = []
    private var xfHome = 0.0
    var liveMix: (to: Int, mix: Double)? = nil
    var syncFlash = false               // every pad lit: the mark that lines a camera up with the screen

    var playing: Bool { engine.playing || phase == .countIn }
    var frame: Int { engine.shownFrame }
    var liveAngle: Int { currentPicture().a }
    var rate: Double { engine.tempo }

    func start() {
        midi.onEvent = { [weak self] e in self?.handle(e) }
        midi.onDevices = { [weak self] in self?.notify() }
        midi.start()
        doc.onChange.append { [weak self] in self?.notify() }
        doc.onRefused = { [weak self] s in self?.say(s) }
    }
    func notify() { for f in onState { f() } }
    func say(_ s: String) { message = s; messageAt = CACurrentMediaTime(); notify() }
    private func log(_ s: String) { eventLog.append(s); if eventLog.count > 4000 { eventLog.removeFirst(1000) } }

    // MARK: the picture now

    /// What is on the programme now: the edit, with what his hand just did laid over it until the edit catches up.
    func currentPicture() -> Picture {
        let f = engine.shownFrame
        var p = doc.picture(at: f)
        if let o = override {
            if f < o.until { p.a = o.angle; p.b = -1; p.mix = 0 } else { override = nil }
        }
        if let m = liveMix, m.to >= 0, m.mix > 0 { p = Picture(a: p.a, b: m.to, mix: m.mix, flash: p.flash, flashOpacity: p.flashOpacity) }
        return p
    }

    // MARK: transport

    func togglePlay() { if playing { stop() } else { play() } }

    func play() {
        guard engine.loaded else { return }
        pendingFirst = nil; override = nil
        if playMode == .song || selected < 0 || selected >= doc.sections.count {
            if engine.shownFrame >= doc.frames - 2 { engine.seek(frame: 0) }
            phase = .free; engine.play(); notify(); return
        }
        let s = doc.sections[selected]
        let fpsv = doc.fps.value
        let preFrames = Int((preRoll * engine.tempo * fpsv).rounded())      // pre-roll in REAL seconds: 10 s stay 10 s at 50 %
        let from = s.start - preFrames
        if from < 0 {
            // the section begins the song: a count-in on the first frame for the time that is missing
            engine.pause(); engine.seek(frame: 0)
            countInEnd = CACurrentMediaTime() + Double(-from) / fpsv / max(0.01, engine.tempo)
            phase = .countIn
        } else {
            engine.seek(frame: from); engine.play(); phase = .pre
        }
        notify()
    }

    func stop() {
        engine.pause()
        if doc.candidate != nil { let kept = doc.endTake(); if kept { say("Kept as \(lastTakeName())") } }
        phase = .idle; pendingFirst = nil; override = nil; liveMix = nil; xfStart = nil
        notify()
    }
    func lastTakeName() -> String {
        for s in doc.sections.reversed() { if let t = s.takes.last, s.chosen == s.takes.count - 1 { _ = t } }
        if selected >= 0, selected < doc.sections.count, let t = doc.sections[selected].takes.last { return t.name }
        return "a take"
    }

    func seek(frame f: Int) {
        if playing { stop() }
        engine.seek(frame: f); notify()
    }
    func step(_ d: Int) { seek(frame: engine.shownFrame + d) }
    func toStart() {
        let f = (selected >= 0 && selected < doc.sections.count) ? doc.sections[selected].start : 0
        seek(frame: f)
    }
    func select(section i: Int) {
        let n = doc.sections.count
        guard n > 0 else { return }
        let was = playing
        if was { stop() }
        selected = i < 0 ? -1 : min(i, n - 1)
        if selected >= 0 { engine.seek(frame: doc.sections[selected].start); say(sectionTitle(selected)) }
        notify()
    }
    func sectionTitle(_ i: Int) -> String {
        guard i >= 0, i < doc.sections.count else { return "Whole song" }
        let s = doc.sections[i]
        return s.name.isEmpty ? "Section \(i + 1)" : "\(i + 1) · \(s.name)"
    }
    func setTempo(_ v: Double) { engine.tempo = min(1.5, max(0.25, v)); notify() }

    /// Called on every screen refresh, after the engine.
    func tick(host: Double) {
        let f = engine.shownFrame
        switch phase {
        case .countIn:
            if host >= countInEnd { engine.play(); phase = .pre }
        case .pre:
            if selected >= 0, selected < doc.sections.count, f >= doc.sections[selected].start { beginRound(host: host) }
        case .rec:
            if selected >= 0, selected < doc.sections.count, f >= doc.sections[selected].end - 1 || !engine.playing && f >= doc.frames - 2 { endRound() }
        case .post:
            guard selected >= 0, selected < doc.sections.count else { phase = .free; break }
            let s = doc.sections[selected]
            let postFrames = Int((postRoll * engine.tempo * doc.fps.value).rounded())
            if f >= min(doc.frames - 2, s.end + postFrames) {
                if playMode == .loop || playMode == .rehearse { play() }
                else { engine.pause(); engine.seek(frame: s.start); phase = .idle; notify() }
            }
        case .free:
            if doc.candidate != nil, doc.candidateSection >= 0, doc.candidateSection < doc.sections.count {
                let s = doc.sections[doc.candidateSection]
                if f < s.start || f >= s.end - 1 { if doc.endTake() { say("Kept as a take of \(sectionTitle(doc.sectionIndex(at: s.start)))") } }
            }
            if f >= doc.frames - 2 { stop() }
        case .idle: break
        }
        if host - lastBlink > 0.22 { lastBlink = host; blinkOn.toggle() }
        lights()
    }

    private func beginRound(host: Double) {
        let s = doc.sections[selected]
        if playMode == .rehearse { phase = .rec; notify(); return }
        var first = doc.picture(at: s.start).a
        var pressed = false
        if let p = pendingFirst, host - p.host <= 0.6 { first = p.angle; pressed = true }     // a pad just before the start is the section's first angle
        pendingFirst = nil; next = -1
        doc.beginTake(section: selected, overdub: overdub, firstAngle: first)
        if pressed { doc.press(angle: first, frame: s.start, raw: s.start, overdub: overdub) }
        phase = .rec
        notify()
    }
    private func endRound() {
        if doc.candidate != nil { if doc.endTake() { say("Kept as \(lastTakeName())") } }
        override = nil; liveMix = nil
        phase = .post
        notify()
    }

    /// seconds until the section starts, in real time (for the count-down); nil outside the pre-roll
    func countdown(host: Double) -> Double? {
        if phase == .countIn, selected >= 0, selected < doc.sections.count {
            return (countInEnd - host) + Double(doc.sections[selected].start) / doc.fps.value / max(0.01, engine.tempo)
        }
        if phase == .pre, selected >= 0, selected < doc.sections.count {
            return max(0, (doc.fps.time(doc.sections[selected].start) - engine.songTime(atHost: host)) / max(0.01, engine.tempo))
        }
        return nil
    }

    // MARK: pads

    /// the song frame a press at this host time belongs to: what was on the screen then, minus the measured delay of the hand
    func frame(forHost host: Double) -> Int {
        if !engine.playing { return engine.shownFrame }
        let t = engine.songTime(atHost: host) - latencyMs / 1000 * engine.tempo
        return min(doc.frames - 1, max(0, doc.fps.frame(t)))
    }

    /// what pad i (0-15) is: an angle to cut to, an angle to flash, or a section
    enum PadJob: Equatable { case angle(Int), flash(Int), section(Int), none }
    func job(pad i: Int, shift: Bool) -> PadJob {
        let pads = doc.padAngles
        let many = pads.count > 8
        if i >= 8, !many {
            // eight angles or fewer: the right pads lay FLASHES of angles 1-8, so slow base and flashes are played by two hands in one pass;
            // with SHIFT they are the sections
            let k = i - 8
            if shift { return k < doc.sections.count ? .section(sectionPage * 8 + k) : .none }
            return k < pads.count ? .flash(pads[k]) : .none
        }
        if padMode == .sections, !shift { return i < doc.sections.count ? .section(i) : .none }
        guard i < pads.count else { return .none }
        if padMode == .flash, !shift { return .flash(pads[i]) }
        return .angle(pads[i])
    }
    var sectionPage: Int { selected >= 8 ? selected / 8 : 0 }

    func padPressed(_ i: Int, shift: Bool, host: Double) {
        padsDown.insert(i)
        let j = job(pad: i, shift: shift)
        switch j {
        case .none:
            touch(pad: i, "Pad \(i + 1)", "no angle here")
        case .section(let s):
            guard s < doc.sections.count else { touch(pad: i, "Pad \(i + 1)", "no section"); return }
            select(section: s); touch(pad: i, "Section", sectionTitle(s))
        case .flash(let a):
            layFlash(angle: a, host: host); touch(pad: i, "Flash", angleName(a))
        case .angle(let a):
            if (shift && i < 8) || cueHeld {
                next = next == a ? -1 : a
                touch(pad: i, "Next", angleName(a)); notify(); return
            }
            cut(to: a, host: host, fade: padMode == .fade ? fadeFrames : 0)
            touch(pad: i, padMode == .fade ? "Fade to" : "Cut to", angleName(a))
        }
        log("pad \(i + 1) shift=\(shift) -> \(j) frame=\(engine.shownFrame)")
    }
    func padReleased(_ i: Int) { padsDown.remove(i); notify() }
    func angleName(_ a: Int) -> String {
        guard a >= 0, a < doc.project.angles.count else { return "" }
        let p = doc.pad(ofAngle: a)
        return (p >= 0 ? "\(p + 1) · " : "") + doc.project.angles[a].label
    }

    /// The one way an angle gets into the edit by playing.
    func cut(to a: Int, host: Double, fade: Int = 0, curve: [Double]? = nil, at fixed: Int? = nil) {
        guard engine.loaded, a >= 0, a < doc.project.angles.count else { return }
        let raw = fixed ?? frame(forHost: host)
        guard doc.covers(angle: a, frame: raw) else { say("\(angleName(a)) has no picture here"); return }
        if doc.isLocked { say("\(doc.edit.current) is kept as the original. Work on a copy: Version, New copy."); return }
        switch phase {
        case .countIn, .pre, .post:
            // outside the section nothing is recorded: the pad is shown as NEXT, and just before the start it becomes the first angle
            pendingFirst = (a, host); next = a
            say(phase == .post ? "After the section: not recorded" : "Before the section: \(angleName(a)) waits as the first angle")
        case .rec:
            if playMode == .rehearse { override = (a, doc.frames); say("Rehearsal: nothing is recorded"); notify(); return }
            let f = fixed ?? doc.snapped(raw, snap, strength: snapStrength)
            if doc.press(angle: a, frame: f, raw: raw, overdub: overdub, fade: fade, curve: curve) { override = fade == 0 ? (a, f) : nil; hint(angle: a, frame: f) }
        case .free:
            if doc.candidate == nil {
                let si = doc.sectionIndex(at: raw)
                doc.beginTake(section: si, overdub: true, firstAngle: doc.picture(at: doc.sections[si].start).a)
            }
            let f = fixed ?? doc.snapped(raw, snap, strength: snapStrength)
            if doc.press(angle: a, frame: f, raw: raw, overdub: overdub, fade: fade, curve: curve) { override = fade == 0 ? (a, f) : nil; hint(angle: a, frame: f) }
        case .idle:
            doc.addCut(frame: raw, angle: a, fade: fade); hint(angle: a, frame: raw)
        }
        if next == a { next = -1 }
        notify()
    }
    /// A hint, never a block: the camera is moving here, or this stretch was marked to avoid.
    private func hint(angle a: Int, frame f: Int) {
        let t = doc.fps.time(f), g = doc.project.angles[a]
        if let m = g.moving.first(where: { t >= $0.a && t < $0.b }) { say("The camera is moving here (\(m.why))") }
        else if let m = g.avoid.first(where: { t >= $0.a && t < $0.b }) { say("Marked to avoid: \(m.why)") }
    }

    func layFlash(angle a: Int, host: Double) {
        guard engine.loaded, a >= 0 else { return }
        if doc.isLocked { say("\(doc.edit.current) is kept as the original. Work on a copy: Version, New copy."); return }
        let raw = frame(forHost: host)
        guard doc.covers(angle: a, frame: raw) else { say("\(angleName(a)) has no picture here"); return }
        switch phase {
        case .countIn, .pre, .post: say("Outside the section: not recorded")
        case .rec, .free:
            if playMode == .rehearse && phase == .rec { say("Rehearsal: nothing is recorded"); return }
            if doc.candidate == nil {
                let si = doc.sectionIndex(at: raw)
                doc.beginTake(section: si, overdub: true, firstAngle: doc.picture(at: doc.sections[si].start).a)
            }
            doc.flashPress(angle: a, frame: raw, before: flashBefore, after: flashAfter)
        case .idle:
            let si = doc.sectionIndex(at: raw)
            let before = flashBefore, after = flashAfter
            doc.mutate { secs in
                let ti = self.doc.editableTake(&secs, si)
                let fl = self.doc.makeFlash(angle: a, contact: raw, before: before, after: after, opacity: 1)
                secs[si].takes[ti].flashes.removeAll { $0.f < fl.f + fl.len && fl.f < $0.f + $0.len }
                secs[si].takes[ti].flashes.append(fl); secs[si].takes[ti].flashes.sort { $0.f < $1.f }
            }
        }
        if doc.flashesPerSecondMax() > 3 { say("More than three flashes in a second: this can strobe") }
        notify()
    }

    func take() {      // TAKE: cut to the angle that waits as NEXT
        guard next >= 0 else { say("Nothing waits as NEXT: hold CUE and press a pad"); return }
        cut(to: next, host: CACurrentMediaTime())
    }
    func undo() { doc.undo(); say(doc.canUndo ? "Undone" : "Undone, nothing more to undo"); override = nil }
    func redo() { doc.redo(); override = nil }

    // MARK: the crossfader: what the hand does becomes the fade

    func crossfader(_ v: Double, host: Double) {
        // each end of the fader is "the picture that is live": no jump back after a fade
        guard next >= 0, engine.loaded else { xfHome = v > 0.5 ? 1 : 0; xfStart = nil; liveMix = nil; return }
        let m = abs(v - xfHome)
        if xfStart == nil, m > 0.02 { xfStart = (v, frame(forHost: host), host); xfCurve = [] }
        guard let st = xfStart else { return }
        liveMix = (next, min(1, m))
        xfCurve.append((frame(forHost: host), min(1, m)))
        if m >= 0.985 {
            let f1 = frame(forHost: host)
            let len = max(1, f1 - st.frame)
            var curve = [Double](repeating: 1, count: len)
            for k in 0..<len {
                let f = st.frame + k
                curve[k] = xfCurve.last(where: { $0.0 <= f })?.1 ?? 0
            }
            let to = next
            liveMix = nil; xfStart = nil; xfHome = v > 0.5 ? 1 : 0
            cut(to: to, host: host, fade: len, curve: curve, at: st.frame)
            say("Fade to \(angleName(to)), \(len) frames")
        } else if m < 0.015 { liveMix = nil; xfStart = nil }
        notify()
    }

    // MARK: every control of the controller

    func touch(_ c: Ctl? = nil, pad: Int = -1, _ name: String, _ value: String) {
        lastTouch = Touch(ctl: c, pad: pad, name: name, value: value, at: CACurrentMediaTime()); notify()
    }
    private func pct(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

    func handle(_ e: MidiEvent) {
        switch e {
        case .pad(let i, let dn, let sh, let host):
            if dn { padPressed(i, shift: sh || shiftHeld, host: host) } else { padReleased(i) }
        case .button(let c, let dn, let sh, let host):
            if dn { down.insert(c) } else { down.remove(c) }
            button(c, down: dn, shift: sh, host: host)
        case .value(let c, let v, _):
            values[c] = v
            switch c {
            case .tempoL:
                // centre = 100 %; up to 150 %, down to 25 % (the top of the fader is slower, as on a deck)
                let t = v < 0.5 ? 1.5 - v : 1.0 - (v - 0.5) * 1.5
                let snapT = abs(t - 1) < 0.02 ? 1.0 : t
                setTempo(snapT); touch(c, "Tempo", pct(engine.tempo))
            case .crossfader:
                crossfader(v, host: midi.eventHost ?? CACurrentMediaTime())
                touch(c, next >= 0 ? "Fade to \(angleName(next))" : "Fader", next >= 0 ? pct(liveMix?.mix ?? 0) : "hold CUE and press a pad first")
            case .volumeL:
                crossfader(v, host: midi.eventHost ?? CACurrentMediaTime()); touch(c, "Dissolve", pct(v))
            case .master: engine.volume = Float(v); touch(c, "Volume", pct(v))
            case .filterL: flashAfter = max(1, Int((v * 6).rounded())); touch(c, "Flash length", "\(flashBefore) + \(flashAfter) frames")
            case .filterR: fadeFrames = max(1, Int((v * 50).rounded())); touch(c, "Fade length", "\(fadeFrames) frames")
            case .volumeR: touch(c, "To black", "coming")
            case .tempoR: touch(c, "Zoom of the timeline", "coming")
            case .highR: touch(c, "Framing: zoom", "coming")
            case .midR: touch(c, "Framing: left and right", "coming")
            case .lowR: touch(c, "Framing: up and down", "coming")
            case .highL: touch(c, "Picture: brightness", "coming")
            case .midL: touch(c, "Picture: contrast", "coming")
            case .lowL: touch(c, "Picture: colour", "coming")
            default: touch(c, c.rawValue, pct(v))
            }
        case .turn(let c, let n, let sh):
            switch c {
            case .browser:
                select(section: max(0, (selected < 0 ? 0 : selected) + (n > 0 ? 1 : -1))); touch(c, "Section", sectionTitle(selected))
            case .jogTopL, .jogRingL:
                jogAngle[0] += Double(n) * 1.5
                let stepN = c == .jogTopL ? n * (sh ? 25 : 5) : n
                if !engine.playing { engine.seek(frame: engine.shownFrame + stepN) }
                touch(c, c == .jogTopL ? "Scrub" : "Frame by frame", timeText(doc.fps.time(engine.shownFrame)))
            case .jogTopR, .jogRingR:
                jogAngle[1] += Double(n) * 1.5
                if c == .jogRingR { nudgeNearestCut(n) } else { jumpCut(n > 0 ? 1 : -1) }
                touch(c, c == .jogRingR ? "Move the cut" : "Cut to cut", timeText(doc.fps.time(engine.shownFrame)))
            default: break
            }
        }
    }

    private func button(_ c: Ctl, down dn: Bool, shift sh: Bool, host: Double) {
        switch c {
        case .shiftL, .shiftR: shiftHeld = dn; touch(c, "Shift", dn ? "held" : "")
        case .cueL: cueHeld = dn; touch(c, "Next", dn ? "press a pad" : "")
        case .playL, .playR: if dn { togglePlay(); touch(c, playing ? "Play" : "Stop", "") }
        case .cueR: if dn { toStart(); touch(c, "To the start", sectionTitle(selected)) }
        case .syncL: if dn { if sh { undo() } else { overdub.toggle(); touch(c, "Record", overdub ? "over the chosen take" : "fresh") } }
        case .syncR: if dn { take(); touch(c, "Take", "") }
        case .pflL: if dn { undo(); touch(c, "Undo", "") }
        case .pflR: if dn { redo(); touch(c, "Redo", "") }
        case .load1: if dn { stepTake(-1); touch(c, "Take", chosenTakeName()) }
        case .load2: if dn { stepTake(1); touch(c, "Take", chosenTakeName()) }
        case .browserPress: if dn { touch(c, "Take kept", chosenTakeName()) }
        case .neural: if dn { let all = Snap.allCases; snap = all[((all.firstIndex(of: snap) ?? 0) + 1) % all.count]; touch(c, "Snap", snap.rawValue) }
        case .mode1L: if dn { padMode = .cut; touch(c, "Pads", "cut") }
        case .mode2L: if dn { padMode = .fade; touch(c, "Pads", "fade, \(fadeFrames) frames") }
        case .mode3L: if dn { padMode = .flash; touch(c, "Pads", "flash") }
        case .mode4L: if dn { padMode = .sections; touch(c, "Pads", "sections") }
        case .mode1R: if dn { playMode = .once; touch(c, "Play", "the section once") }
        case .mode2R: if dn { playMode = .loop; touch(c, "Play", "the section again and again") }
        case .mode3R: if dn { playMode = .song; touch(c, "Play", "the whole song") }
        case .mode4R: if dn { playMode = .rehearse; touch(c, "Play", "rehearsal: nothing is recorded") }
        case .jogTouchL, .jogTouchR: touch(c, "Jog", dn ? "touched" : "")
        default: break
        }
        if dn { log("button \(c.rawValue) shift=\(sh)") }
        notify()
    }

    func chosenTakeName() -> String {
        guard selected >= 0, selected < doc.sections.count else { return "select a section" }
        let s = doc.sections[selected]
        return s.chosen >= 0 && s.chosen < s.takes.count ? s.takes[s.chosen].name : "no take yet"
    }
    func stepTake(_ d: Int) {
        guard selected >= 0, selected < doc.sections.count else { return }
        let s = doc.sections[selected]
        guard !s.takes.isEmpty else { return }
        doc.chooseTake(section: selected, take: min(s.takes.count - 1, max(0, s.chosen + d)))
    }
    func jumpCut(_ d: Int) {
        let f = engine.shownFrame
        let fs = doc.segs.map { $0.f }
        if d > 0, let g = fs.first(where: { $0 > f }) { seek(frame: g) }
        if d < 0, let g = fs.last(where: { $0 < f }) { seek(frame: g) }
    }
    /// moves the cut nearest to the playhead by n frames, and the playhead with it
    func nudgeNearestCut(_ n: Int) {
        let f = engine.shownFrame
        guard let s = doc.segs.filter({ $0.cut >= 0 }).min(by: { abs($0.f - f) < abs($1.f - f) }), abs(s.f - f) <= Int(doc.fps.value) else { say("No cut within a second of the playhead"); return }
        doc.changeCut(sec: s.sec, cut: s.cut) { $0.f += n }
        engine.seek(frame: s.f + n)
    }

    // MARK: lights: the pads are one colour. Lit = live, blinking = NEXT, a short light = a flash laid.

    private func lights() {
        guard midi.connected else { return }
        let pads = doc.padAngles
        let p = currentPicture()
        let f = engine.shownFrame
        let many = pads.count > 8
        for i in 0..<16 {
            var on = false
            if i < 8 || many {
                if padMode == .sections, i < 8 || many { on = i == selected }
                else if i < pads.count {
                    let a = pads[i]
                    on = a == p.a || (a == p.b && p.mix > 0.5) || (a == next && blinkOn)
                    if padMode == .flash { on = a == p.flash }
                }
            } else {
                let k = i - 8
                if k < pads.count { on = pads[k] == p.flash }
            }
            if padsDown.contains(i) || syncFlash { on = true }
            midi.setPad(i, on)
        }
        _ = f
        midi.setLight(.playL, playing); midi.setLight(.playR, playing)
        midi.setLight(.syncL, overdub)
        midi.setLight(.syncR, next >= 0 && blinkOn)
        midi.setLight(.cueL, cueHeld); midi.setLight(.cueR, phase == .pre || phase == .countIn)
        midi.setLight(.neural, snap != .off)
    }
}

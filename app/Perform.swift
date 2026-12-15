// Perform.swift: an edit played as a performance by the computer, and the film of it.
// The Performer turns a finished edit into presses and sends them through a MIDI port (never named like the controller)
// into exactly the door the real controller uses: nothing writes the edit directly. What comes out is compared with the plan.
// The FilmRecorder draws the app's own views, the angles and the controller with its fingers into 1920x1080 frames while it happens.
import AppKit
import AVFoundation
import CoreMIDI
import VideoToolbox
import QuartzCore
import CoreImage

final class Performer {
    unowned let app: AppDelegate
    var session: Session { app.session }
    struct Ev { var t: Double; var bytes: [UInt8]; var pad: Int; var ctl: Ctl?; var hand: Int; var down: Bool }
    private var events: [Ev] = []                  // by film second
    private var sent = 0
    private var client = MIDIClientRef(), src = MIDIEndpointRef()
    private var timer: DispatchSourceTimer?
    private let q = DispatchQueue(label: "videodj.performer", qos: .userInteractive)
    private var stopAt: Double? = nil
    private var stopSent = false
    private var started = false, finished = false
    private var manual: [Int: ControllerView.Finger] = [:]
    private var marks: [[String: Any]] = []
    private var source = "", made = ""
    private var late: [Double] = []
    private var poll: Timer?
    private var lastFaderNote = -100.0
    var recorder: FilmRecorder?
    var reportURL: URL?
    var onDone: (([String: Any]) -> Void)?
    static let hold = 0.16                         // how long a finger stays down, seconds

    init(app a: AppDelegate) { app = a }

    private func makePort() {
        if src != 0 { return }
        MIDIClientCreateWithBlock("Video DJ performer" as CFString, &client) { _ in }
        MIDISourceCreate(client, Midi.testPortName as CFString, &src)
    }
    private func send(_ b: [UInt8]) {
        var pl = MIDIPacketList()
        let p = MIDIPacketListInit(&pl)
        _ = MIDIPacketListAdd(&pl, 1024, p, mach_absolute_time(), b.count, b)
        MIDIReceived(src, &pl)
    }
    private var planBase: [Int] = [], planFlash: [Int] = [], planFades: [Int: Int] = [:]
    private var startF = 0, endF = 0
    private var fades: [(Double, Double)] = []          // when the left hand is on the crossfader, film seconds
    private var firstAngle = 0

    private static func perFrame(_ doc: Doc) -> (base: [Int], flash: [Int], fades: [Int: Int]) {
        var base = [Int](repeating: -1, count: doc.frames), flash = [Int](repeating: -1, count: doc.frames), fd: [Int: Int] = [:]
        for g in doc.segs { for f in max(0, g.f)..<min(doc.frames, g.end) { base[f] = g.a }; if g.fade > 0 { fd[g.f] = g.fade } }
        for x in doc.flashes { for f in max(0, x.f)..<min(doc.frames, x.end) { flash[f] = x.a } }
        return (base, flash, fd)
    }

    /// Reads the plan from a version of the edit and makes a new, empty version to play into.
    /// from / seconds: only a stretch of the film (a test); nil = the whole film.
    func prepare(from version: String, start: Double?, seconds: Double?) -> String? {
        let doc = session.doc
        guard session.engine.loaded else { return "the project is not loaded" }
        guard doc.edit.versions[version] != nil else { return "there is no version named \(version)" }
        doc.switchVersion(version)
        let fps = doc.fps.value
        startF = min(doc.frames - 1, max(0, Int((start ?? 0) * fps)))
        endF = seconds.map { min(doc.frames, startF + Int($0 * fps)) } ?? doc.frames
        let plan = Performer.perFrame(doc)
        planBase = plan.base; planFlash = plan.flash; planFades = plan.fades
        firstAngle = planBase[startF]
        events = []; fades = []
        var faderAt = 0.0
        var last = firstAngle
        for g in doc.segs where g.f > startF && g.f < endF - 2 && g.a != last {
            last = g.a
            let p = doc.pad(ofAngle: g.a); if p < 0 || p > 7 { return "angle \(g.a) has no left pad" }
            let t = (Double(g.f) + 0.5) / fps
            if g.fade > 0, g.f + g.fade < endF - 2 {
                // a dissolve: the angle is made NEXT (CUE held, pad), then the crossfader is drawn across for as long as the dissolve lasts
                events.append(Ev(t: t - 1.0, bytes: [0x91, 0x06, 0x7F], pad: -1, ctl: .cueL, hand: 2, down: true))
                events.append(Ev(t: t - 0.75, bytes: [0x96, UInt8(p), 0x7F], pad: p, ctl: nil, hand: 0, down: true))
                events.append(Ev(t: t - 0.75 + Performer.hold, bytes: [0x96, UInt8(p), 0x00], pad: p, ctl: nil, hand: 0, down: false))
                events.append(Ev(t: t - 0.45, bytes: [0x91, 0x06, 0x00], pad: -1, ctl: .cueL, hand: 2, down: false))
                let t1 = (Double(g.f + g.fade) + 0.5) / fps
                let n = max(2, Int((t1 - t) / 0.02))
                for k in 0...n {
                    let m = k == n ? 1.0 : 0.03 + (0.97 - 0.03) * Double(k) / Double(n)
                    let v = faderAt < 0.5 ? m : 1 - m
                    let x = Int((v * 16383).rounded())
                    let tt = k == n ? t1 : t + (t1 - t) * Double(k) / Double(n)
                    events.append(Ev(t: tt, bytes: [0xB0, 0x00, UInt8(x >> 7)], pad: -1, ctl: .crossfader, hand: 3, down: false))
                    events.append(Ev(t: tt, bytes: [0xB0, 0x20, UInt8(x & 0x7F)], pad: -1, ctl: .crossfader, hand: 3, down: false))
                }
                faderAt = faderAt < 0.5 ? 1 : 0
                fades.append((t, t1))
            } else {
                events.append(Ev(t: t, bytes: [0x96, UInt8(p), 0x7F], pad: p, ctl: nil, hand: 0, down: true))
                events.append(Ev(t: t + Performer.hold, bytes: [0x96, UInt8(p), 0x00], pad: p, ctl: nil, hand: 0, down: false))
            }
        }
        for s in doc.sections where s.chosen >= 0 && s.chosen < s.takes.count {
            for x in s.takes[s.chosen].flashes where x.f > startF + 2 && x.f + x.len < endF - 2 {
                let p = doc.pad(ofAngle: doc.angleIndex(x.angle)); if p < 0 || p > 7 { return "the flash angle has no pad" }
                let t = (Double(x.contact) + 0.5) / fps
                events.append(Ev(t: t, bytes: [0x97, UInt8(p), 0x7F], pad: 8 + p, ctl: nil, hand: 1, down: true))
                events.append(Ev(t: t + Performer.hold, bytes: [0x97, UInt8(p), 0x00], pad: 8 + p, ctl: nil, hand: 1, down: false))
            }
        }
        // in the order of time; at the same moment the high part of a fader value goes before its low part
        events = events.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map { $0.element }
        stopAt = seconds == nil ? nil : Double(endF) / fps
        source = version
        made = doc.newEmptyVersion("Performance")
        return nil
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    private func mark(_ what: String) {
        marks.append(["what": what, "host": CACurrentMediaTime(), "film_frame": recorder?.lastK ?? -1])
    }
    /// every pad lit three times: the mark that lines the camera up with the screen
    private func pattern(_ name: String, _ n: Int = 3, then: @escaping () -> Void) {
        if n == 0 { then(); return }
        session.syncFlash = true; session.notify(); mark("\(name) light \(4 - n) on")
        after(0.24) { self.session.syncFlash = false; self.session.notify(); self.after(0.24) { self.pattern(name, n - 1, then: then) } }
    }
    private func tap(_ b: [UInt8], pad: Int = -1, ctl: Ctl? = nil, hand: Int, then: @escaping () -> Void) {
        manual[hand] = ControllerView.Finger(hand: hand, toPad: pad, toCtl: ctl, k: 1, down: false)
        after(0.35) {
            self.manual[hand]?.down = true
            self.send([b[0], b[1], 0x7F])
            self.after(Performer.hold) { self.send([b[0], b[1], 0x00]); self.manual[hand]?.down = false; self.after(0.3) { then() } }
        }
    }

    func run() {
        let s = session
        makePort()
        s.midi.ignoreDevice = true; s.midi.echo = true; s.midi.allPadModes = true
        s.stop(); s.selected = -1; s.next = -1
        s.setTempo(1); s.flashBefore = 3; s.flashAfter = 3; s.snap = .off; s.latencyMs = 0; s.padMode = .cut; s.overdub = true
        s.engine.seek(frame: startF)
        // the crossfader of the performance starts at the left end, wherever the real one stands (it is not read meanwhile)
        app.root.controller.fingers = { [weak self] in self?.fingers() ?? [] }
        recorder?.ctl.fingers = app.root.controller.fingers
        after(1.2) {
            self.pattern("start") {
                self.after(0.8) {
                    // the crossfader of the performance starts at the left end, wherever the real one stands (it is not read meanwhile)
                    s.next = -1; self.send([0xB0, 0x00, 0x00]); self.send([0xB0, 0x20, 0x00])
                    // the whole song in one go: SONG, the first angle, PLAY
                    self.tap([0x92, 0x11], ctl: .mode3R, hand: 1) {
                        let p = max(0, s.doc.pad(ofAngle: self.firstAngle))
                        self.tap([0x96, UInt8(p)], pad: p, hand: 0) {
                            self.tap([0x92, 0x07], ctl: .playR, hand: 1) {
                                self.manual = [:]
                                self.mark("play")
                                self.started = true
                                self.startPump()
                            }
                        }
                    }
                }
            }
        }
        poll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.watch() }
    }

    private func startPump() {
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: .milliseconds(1), leeway: .microseconds(200))
        t.setEventHandler { [weak self] in self?.pump() }
        timer = t; t.resume()
    }
    /// On its own thread, every millisecond: what is due by the clock of the picture goes out.
    private func pump() {
        let e = session.engine
        guard e.playing else { return }
        let st = e.songTime(atHost: CACurrentMediaTime())
        while sent < events.count, events[sent].t <= st {
            send(events[sent].bytes)
            if events[sent].down { late.append(st - events[sent].t) }
            if events[sent].ctl == .crossfader, let r = recorder, st - lastFaderNote > 6 { lastFaderNote = st; DispatchQueue.main.async { r.note("A dissolve: the left hand draws the crossfader. A fader has no light: see the drawing.", 5) } }
            sent += 1
        }
        if let end = stopAt, st >= end, !stopSent { stopSent = true; send([0x92, 0x07, 0x7F]); send([0x92, 0x07, 0x00]) }
    }
    private func watch() {
        guard started, !finished, !session.playing, session.phase == .idle else { return }
        finished = true
        timer?.cancel(); timer = nil; poll?.invalidate()
        mark("stop")
        after(1.0) { self.pattern("end") { self.after(1.0) { self.finish() } } }
    }

    /// where the two drawn hands are now
    func fingers() -> [ControllerView.Finger] {
        if !started || finished { return [0, 1].map { manual[$0] ?? ControllerView.Finger(hand: $0) } }
        let st = session.engine.songTime(atHost: CACurrentMediaTime())
        var out: [ControllerView.Finger] = []
        for hand in 0..<3 {
            var prev: Ev? = nil, nxt: Ev? = nil
            // the events are in order of time: the last press before now and the first after it
            var lo = 0, hi = events.count
            while lo < hi { let m = (lo + hi) / 2; if events[m].t <= st { lo = m + 1 } else { hi = m } }
            var i = lo - 1
            while i >= 0 { if events[i].hand == hand, events[i].down { prev = events[i]; break }; i -= 1 }
            i = lo
            while i < events.count { if events[i].hand == hand, events[i].down { nxt = events[i]; break }; i += 1 }
            var f = ControllerView.Finger(hand: hand)
            if let p = prev { f.fromPad = p.pad; f.fromCtl = p.ctl; f.toPad = p.pad; f.toCtl = p.ctl; f.down = st - p.t < Performer.hold }
            if let n = nxt, n.t - st < 0.32 { f.toPad = n.pad; f.toCtl = n.ctl; f.k = CGFloat(1 - (n.t - st) / 0.32) }
            else if prev == nil { f.k = 0 }
            if hand == 2 { if f.down || (nxt != nil && f.k < 1) { out.append(f) }; continue }       // the thumb shows only for CUE
            if hand == 0, let fd = fades.first(where: { st >= $0.0 - 0.3 && st <= $0.1 + 0.25 }) { f = ControllerView.Finger(hand: 0, toCtl: .crossfader, k: 1, down: st >= fd.0) }
            out.append(f)
        }
        return out
    }

    private func finish() {
        let doc = session.doc
        let got = Performer.perFrame(doc)
        var diffs: [String] = []
        var baseWrong = 0, flashWrong = 0
        for f in startF..<min(endF, doc.frames, planBase.count) {
            if got.base[f] != planBase[f] { baseWrong += 1; if diffs.count < 40, f == startF || got.base[f - 1] == planBase[f - 1] { diffs.append("from frame \(f): the plan shows angle \(planBase[f]), the performance angle \(got.base[f])") } }
            if got.flash[f] != planFlash[f] { flashWrong += 1; if diffs.count < 40, f == startF || got.flash[f - 1] == planFlash[f - 1] { diffs.append("from frame \(f): the plan flashes \(planFlash[f]), the performance \(got.flash[f])") } }
        }
        var fadeWrong = 0
        for (f, n) in planFades where f > startF && f + n < endF - 2 { if got.fades[f] != n { fadeWrong += 1; diffs.append("dissolve at frame \(f): planned \(n) frames, played \(got.fades[f].map { "\($0)" } ?? "a cut")") } }
        let total = baseWrong + flashWrong + fadeWrong
        let worst = late.max() ?? 0
        var rep: [String: Any] = ["source": source, "played_into": made, "from_frame": startF, "to_frame": endF, "frames_compared": max(0, endF - startF),
                                  "frames_with_another_angle": baseWrong, "frames_with_another_flash": flashWrong, "dissolves_of_another_length": fadeWrong,
                                  "dissolves": fades.count, "differences": total,
                                  "first_differences": diffs, "clean": total == 0, "presses": late.count,
                                  "latest_press_ms": (worst * 1000).rounded(), "marks": marks, "fps": doc.fps.value,
                                  "lead_frames": Int((doc.project.leadIn * doc.fps.value).rounded()), "song": doc.project.songPath]
        let done: () -> Void = {
            if let u = self.reportURL, let d = try? JSONSerialization.data(withJSONObject: rep, options: [.prettyPrinted]) { try? d.write(to: u) }
            self.session.midi.echo = false; self.session.midi.ignoreDevice = false
            self.app.root.controller.fingers = nil
            self.session.say(total == 0 ? "The performance is the planned edit, frame for frame" : "The performance differs from the plan in \(total) frames")
            self.onDone?(rep)
        }
        if let r = recorder {
            r.stop { info in for (k, v) in info { rep[k] = v }; done() }
        } else { done() }
    }
}

final class FilmRecorder {
    let session: Session
    let window: NSWindow
    let ctlWindow: NSWindow
    let root: RootView
    let ctl = ControllerView(frame: NSRect(x: 0, y: 0, width: 640, height: 373))
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var timer: Timer?
    private var t0 = 0.0
    private(set) var lastK = -1
    private var written = 0, slow = 0
    private var frameLog: [[Int]] = []
    private var worstMs = 0.0
    private let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])     // the bytes pass as they are
    private var chrome: CIImage?, chromeKey = ""
    private var tlImage: CIImage?, tlGen = -1, docGen = 0
    private var overlay: CGContext?
    var captions: [(from: Double, to: Double, text: String)] = []      // seconds of the film
    static let W: CGFloat = 1920, H: CGFloat = 1080, appH: CGFloat = 1080
    static let cam = CGRect(x: 1264, y: 312, width: 640, height: 360)        // top-left coordinates, the room for the filmed console
    static let ctlRect = CGRect(x: 1264, y: 692, width: 640, height: 373)

    init(session s: Session) {
        session = s
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: FilmRecorder.W, height: FilmRecorder.appH), styleMask: [.borderless], backing: .buffered, defer: true)
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .darkAqua)
        root = RootView(session: s)
        root.passive = true; root.wide = true
        root.frame = NSRect(x: 0, y: 0, width: FilmRecorder.W, height: FilmRecorder.appH)
        window.contentView = root
        ctlWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 373), styleMask: [.borderless], backing: .buffered, defer: true)
        ctlWindow.titleVisibility = .hidden
        ctlWindow.appearance = NSAppearance(named: .darkAqua)
        ctl.session = s; ctl.labels = false
        ctlWindow.contentView = ctl
        root.projectChanged()
        root.layoutSubtreeIfNeeded()
        s.doc.onChange.append { [weak self] in self?.docGen += 1 }
    }

    /// a caption from now, for some seconds
    func note(_ text: String, _ seconds: Double) { let t = CACurrentMediaTime() - t0; captions.insert((t, t + seconds, text), at: 0) }

    func start(to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let w = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(FilmRecorder.W), AVVideoHeightKey: Int(FilmRecorder.H),
                                       AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 18_000_000, AVVideoExpectedSourceFrameRateKey: 25, AVVideoMaxKeyFrameIntervalKey: 25],
                                       AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        i.expectsMediaDataInRealTime = true
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(FilmRecorder.W), kCVPixelBufferHeightKey as String: Int(FilmRecorder.H),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](), kCVPixelBufferMetalCompatibilityKey as String: true])
        w.add(i)
        guard w.startWriting() else { throw Err("the film cannot be written: \(w.error?.localizedDescription ?? "")") }
        w.startSession(atSourceTime: .zero)
        writer = w; input = i; adaptor = a
        // the first drawing is the slow one (everything is made for the first time): it happens before the clock starts
        if let pool = a.pixelBufferPool { var w0: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &w0); if let b = w0 { t0 = CACurrentMediaTime(); render(into: b, now: t0); render(into: b, now: t0) } }
        t0 = CACurrentMediaTime(); lastK = -1; written = 0
        let t = Timer(timeInterval: 0.005, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop(_ done: @escaping ([String: Any]) -> Void) {
        timer?.invalidate(); timer = nil
        guard let w = writer, let i = input, let ad = adaptor else { done([:]); return }
        let until = CACurrentMediaTime() + 5
        while !waiting.isEmpty, CACurrentMediaTime() < until {
            if i.isReadyForMoreMediaData { let x = waiting.removeFirst(); ad.append(x.0, withPresentationTime: CMTime(value: CMTimeValue(x.1), timescale: 25)) } else { usleep(2000) }
        }
        i.markAsFinished()
        let info: [String: Any] = ["film_frames": written, "film_span_frames": lastK + 1, "frames_missed": max(0, lastK + 1 - written), "slowest_frame_ms": worstMs.rounded(), "mean_frame_ms": (sumMs / Double(max(1, written)) * 10).rounded() / 10, "held_for_the_encoder": notReady, "missed_at": missedAt,
                                   "film_t0_host": t0, "frame_log": frameLog, "film": w.outputURL.path,
                                   "camera_hole": [FilmRecorder.cam.minX, FilmRecorder.cam.minY, FilmRecorder.cam.width, FilmRecorder.cam.height]]
        w.finishWriting { DispatchQueue.main.async { done(info) } }
        writer = nil; input = nil; adaptor = nil
    }

    private var waiting: [(CVPixelBuffer, Int)] = []      // drawn in time, not yet taken by the encoder
    private var notReady = 0, late = 0, sumMs = 0.0, missedAt: [Int] = []
    private func step() {
        guard let i = input, let a = adaptor, let pool = a.pixelBufferPool else { return }
        while let w = waiting.first, i.isReadyForMoreMediaData {
            a.append(w.0, withPresentationTime: CMTime(value: CMTimeValue(w.1), timescale: 25)); waiting.removeFirst()
        }
        let now = CACurrentMediaTime()
        let k = Int((now - t0) * 25)
        guard k > lastK else { return }
        if k > lastK + 1, lastK >= 0 { late += k - lastK - 1; if missedAt.count < 80 { missedAt.append(k) } }
        var pbo: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbo)
        guard let pb = pbo else { return }
        render(into: pb, now: now)
        if waiting.isEmpty, i.isReadyForMoreMediaData { a.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 25)) }
        else { notReady += 1; waiting.append((pb, k)) }
        lastK = k; written += 1
        // every half second: which film frame of the song was on at this frame of the recording
        if k % 12 == 0 || session.engine.shownFrame < 3 { frameLog.append([k, session.engine.shownFrame, session.engine.playing ? 1 : 0]) }
        let ms = (CACurrentMediaTime() - now) * 1000
        sumMs += ms
        if ms > worstMs { worstMs = ms }
    }

    /// a rectangle given from the top left, as the views count, in the film's own bottom-left count
    private func cg(_ r: CGRect, top: CGFloat = 0) -> CGRect { CGRect(x: r.minX, y: FilmRecorder.H - top - r.maxY, width: r.width, height: r.height) }

    private func drawView(_ v: NSView, in r: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.minY)
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        v.displayIgnoringOpacity(v.bounds, in: g)
        ctx.restoreGState()
    }

    private func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// One frame of the film. What stands still is drawn once per change (the app's frame, the song with the edit); what moves
    /// every frame is small (time, marks on the pictures, the drawn console); the pictures themselves are placed by the
    /// graphics processor from the same decoded frame the window shows.
    private func render(into pb: CVPixelBuffer, now: Double) {
        let s = session
        let W = FilmRecorder.W, H = FilmRecorder.H
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        root.advance()
        if root.needsLayout {
            // only a layout that really moved something asks for the still parts again
            let before = "\(root.timeline.frame)\(root.programme.frame)\(root.transport.frame)\(root.multiview.frame)"
            root.layoutSubtreeIfNeeded()
            if before != "\(root.timeline.frame)\(root.programme.frame)\(root.transport.frame)\(root.multiview.frame)" { chromeKey = "" }
        }
        let key = "\(s.doc.edit.current)|\(s.selected)|\(s.lanesOpen)|\(s.playMode)|\(s.padMode)|\(s.overdub)|\(s.snap)|\(s.rate)|\(s.doc.project.name)|\(s.doc.padAngles.count)|\(s.engine.loaded)"
        if key != chromeKey || chrome == nil, let c = bitmap(Int(W), Int(H)) {
            chromeKey = key; tlGen = -1
            c.setFillColor(Theme.bg.cgColor); c.fill(full)
            root.timeline.headHidden = true
            drawView(root, in: cg(root.bounds), c)
            if let i = c.makeImage() { chrome = CIImage(cgImage: i) }
        }
        let tf = root.timeline.frame
        if tlGen != docGen || tlImage == nil, tf.width >= 1, tf.height >= 1, let c = bitmap(Int(tf.width), Int(tf.height)) {
            tlGen = docGen
            root.timeline.headHidden = true
            drawView(root.timeline, in: CGRect(origin: .zero, size: tf.size), c)
            if let i = c.makeImage() { tlImage = CIImage(cgImage: i).transformed(by: CGAffineTransform(translationX: cg(tf).minX, y: cg(tf).minY)) }
        }
        var img = chrome ?? CIImage(color: .black).cropped(to: full)
        if let t = tlImage { img = t.composited(over: img) }
        if let vb = s.engine.buffer {
            let v = CIImage(cvPixelBuffer: vb)
            let m = s.engine.mosaic
            let vw = v.extent.width, vh = v.extent.height
            func put(_ i: Int, _ r: CGRect, alpha: CGFloat = 1) {
                guard i >= 0, r.width >= 1, r.height >= 1 else { return }
                let u = m.rect(i)
                let crop = CGRect(x: u.minX * vw, y: (1 - u.minY - u.height) * vh, width: u.width * vw, height: u.height * vh)
                var t = v.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                t = t.transformed(by: CGAffineTransform(scaleX: r.width / crop.width, y: r.height / crop.height)).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
                if alpha < 1 { t = t.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)]) }
                img = t.cropped(to: r).composited(over: img)
            }
            let p = s.currentPicture()
            let pr = cg(root.programme.frame)
            put(p.a, pr)
            if p.b >= 0, p.mix > 0 { put(p.b, pr, alpha: CGFloat(p.mix)) }
            if p.flash >= 0, p.flashOpacity > 0 { put(p.flash, pr, alpha: CGFloat(p.flashOpacity)) }
            let pads = s.doc.padAngles
            let mo = root.multiview.frame.origin
            for i in 0..<min(pads.count, root.multiview.tiles.count) { put(pads[i], cg(root.multiview.tileRect(i).offsetBy(dx: mo.x, dy: mo.y))) }
        }
        if overlay == nil { overlay = bitmap(Int(W), Int(H)) }
        if let o = overlay {
            o.clear(full)
            drawView(root.transport, in: cg(root.transport.frame), o)
            drawView(root.programme.over, in: cg(root.programme.frame), o)
            drawView(root.multiview.over, in: cg(root.multiview.frame), o)
            let hr = root.timeline.headRect.offsetBy(dx: tf.minX, dy: tf.minY)
            o.setFillColor(Theme.text.cgColor); o.fill(cg(hr))
            // the filmed console's room, and under it the drawn console with what the hands do
            let camR = cg(FilmRecorder.cam), ctlR = cg(FilmRecorder.ctlRect)
            o.setFillColor(Theme.panel.cgColor)
            o.addPath(CGPath(roundedRect: camR, cornerWidth: 8, cornerHeight: 8, transform: nil)); o.fillPath()
            o.addPath(CGPath(roundedRect: ctlR, cornerWidth: 8, cornerHeight: 8, transform: nil)); o.fillPath()
            drawView(ctl, in: ctlR, o)
            let g = NSGraphicsContext(cgContext: o, flipped: false)
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
            func text(_ t: String, _ x: CGFloat, top: CGFloat, _ font: NSFont, _ c: NSColor, centre: Bool) {
                let a = NSAttributedString(string: t, attributes: [.font: font, .foregroundColor: c])
                a.draw(at: NSPoint(x: centre ? x - a.size().width / 2 : x, y: H - top - a.size().height))
            }
            text("The console, filmed", FilmRecorder.cam.minX, top: FilmRecorder.cam.minY - 21, Theme.font(12, .medium), Theme.muted, centre: false)
            text("The same console, drawn: what the hands do", FilmRecorder.ctlRect.minX, top: FilmRecorder.ctlRect.minY - 19, Theme.font(12, .medium), Theme.muted, centre: false)
            // captions live in the quiet band between the picture and the song
            let ft = now - t0
            if let caption = captions.first(where: { ft >= $0.from && ft < $0.to })?.text {
                let band = (root.programme.frame.maxY + tf.minY) / 2
                text(caption, root.programme.frame.midX, top: band - 12, Theme.font(19, .medium), Theme.accent2, centre: true)
            }
            NSGraphicsContext.restoreGraphicsState()
            if let i = o.makeImage() { img = CIImage(cgImage: i).composited(over: img) }
        }
        ci.render(img, to: pb, bounds: full, colorSpace: nil)
    }
}

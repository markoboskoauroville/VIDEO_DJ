// Video DJ (Mantra): a music video is cut by playing it. The song runs, every angle runs under it, the pads of the
// Hercules DJControl Mix Ultra (or the keys 1-8) cut between them, section by section, take by take.
// The name of the app lives in this one line and in build.sh / Info.plist (APP).
import AppKit
import AVFoundation
import UniformTypeIdentifiers

let VERSION = 14
let APP_NAME = "Video DJ (Mantra)"

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var settings: NSWindow?
    let session = Session()
    var root: RootView!
    var builder: Process?
    var testTimer: Timer?
    var test: TestRun?

    static func main() { let app = NSApplication.shared; let d = AppDelegate(); app.delegate = d; app.setActivationPolicy(.regular); app.run() }

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        let testing = args.contains("--test")
        session.start()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 980),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = APP_NAME
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 1180, height: 760)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.bg
        root = RootView(session: session)
        root.onSettings = { [weak self] in self?.openSettings() }
        window.contentView = root
        window.delegate = self
        if testing { window.setFrame(NSRect(x: 40, y: 40, width: 1720, height: 1040), display: false) } else { window.setFrameAutosaveName("VideoDJMain"); if window.frame.width < 1180 { window.center() } }
        buildMenu()
        enforceOneTitle()
        if testing {
            // a test never takes the front, never makes a sound, and drives the same step as the screen does
            session.engine.volume = 0
            window.orderBack(nil)
            if let i = args.firstIndex(of: "--test"), i + 1 < args.count { test = TestRun(app: self, script: URL(fileURLWithPath: args[i + 1])) }
            test?.start()
        } else {
            func arg(_ k: String) -> String? { if let i = args.firstIndex(of: k), i + 1 < args.count { return args[i + 1] }; return nil }
            let performing = arg("--perform")
            if performing != nil { window.orderBack(nil) } else { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
            window.makeFirstResponder(root)
            if let f = arg("--open") { open(URL(fileURLWithPath: f)) }
            else if let last = UserDefaults.standard.string(forKey: "lastProject"), FileManager.default.fileExists(atPath: last) { open(URL(fileURLWithPath: last)) }
            if let v = performing {
                if args.contains("--silent") { session.engine.volume = 0 }
                startPerformance(version: v, record: arg("--record"), start: arg("--from").flatMap { Double($0) }, seconds: arg("--seconds").flatMap { Double($0) }, quit: args.contains("--quit"))
            } else { Updater.checkAtStart() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { performer == nil }      // its window is put away while a film is made
    func applicationWillTerminate(_ n: Notification) {
        if session.doc.candidate != nil { session.doc.endTake() }
        session.midi.allOff()
        builder?.terminate()
    }
    func application(_ sender: NSApplication, openFile filename: String) -> Bool { open(URL(fileURLWithPath: filename)); return true }
    /// One title only (MANTRA_MANIFEST one-title-only.md)
    func enforceOneTitle() { window?.titleVisibility = .hidden; settings?.titleVisibility = .hidden }
    func windowDidBecomeKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResize(_ n: Notification) { enforceOneTitle() }
    func windowDidEnterFullScreen(_ n: Notification) { enforceOneTitle() }
    func windowDidExitFullScreen(_ n: Notification) { enforceOneTitle() }

    func buildMenu() {
        let menu = NSMenu()
        func top(_ title: String) -> NSMenu { let it = NSMenuItem(); menu.addItem(it); let m = NSMenu(title: title); it.submenu = m; return m }
        func add(_ m: NSMenu, _ t: String, _ sel: Selector, _ key: String = "", shift: Bool = false) {
            let it = m.addItem(withTitle: t, action: sel, keyEquivalent: key); it.target = self
            if shift { it.keyEquivalentModifierMask = [.command, .shift] }
        }
        let a = top(APP_NAME)
        add(a, "Settings…", #selector(openSettings), ",")
        add(a, "Check for Updates…", #selector(checkUpdates))
        a.addItem(.separator())
        a.addItem(withTitle: "Quit \(APP_NAME)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let f = top("File")
        add(f, "Open…", #selector(openPanel), "o")
        add(f, "New from a Song and Video Files…", #selector(newByHand), "n")
        f.addItem(.separator())
        add(f, "Bring in an Edit…", #selector(importEdit))
        add(f, "Make Proxies", #selector(makeProxies))
        let e = top("Edit")
        add(e, "Undo", #selector(undo), "z")
        add(e, "Redo", #selector(redo), "z", shift: true)
        let v = top("View")
        add(v, "Controller or Takes", #selector(toggleController), "k")
        add(v, "Open or Close the Angles", #selector(toggleLanes), "l")
        NSApp.mainMenu = menu
    }
    @objc func undo() { session.undo() }
    @objc func redo() { session.redo() }
    @objc func toggleController() { session.showController.toggle(); root.needsLayout = true; session.notify() }
    @objc func toggleLanes() { session.lanesOpen.toggle(); session.notify() }
    @objc func checkUpdates() { Updater.checkAtStart(delay: 0, manual: true) }

    // MARK: an edit played as a performance (and filmed)

    var performer: Performer?
    var driveTimer: Timer?
    var activity: NSObjectProtocol?
    func startPerformance(version: String, record: String?, start: Double?, seconds: Double?, quit: Bool) {
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled], reason: "a performance is played")
        // a window behind others gets no screen refresh calls: the same step from a clock
        let t = Timer(timeInterval: 1.0 / 100, repeats: true) { [weak self] _ in self?.root.advance() }
        RunLoop.main.add(t, forMode: .common); driveTimer = t
        let p = Performer(app: self); performer = p
        if let e = p.prepare(from: version, start: start, seconds: seconds) {
            NSLog("[VideoDJ] performance: %@", e); session.say("The performance cannot start: \(e)")
            if quit { NSApp.terminate(nil) }
            return
        }
        if let r = record {
            window.orderOut(nil)        // while the film is made nothing else is drawn
            let fr = FilmRecorder(session: session)
            do {
                try fr.start(to: URL(fileURLWithPath: r))
                fr.captions = [(0.5, 7.5, "Played by the computer: the lights on the console are real, the fingers are drawn."),
                               (8, 15, "Dim lights on HOT CUE, LOOP and pads 1 and 2 are the console at rest. A press is bright blue."),
                               (15.5, 22, "Left hand: the angle that is on. Right hand: a flash of the drum on the stroke.")]
                p.recorder = fr
            } catch { NSLog("[VideoDJ] film: %@", "\(error)") }
            p.reportURL = URL(fileURLWithPath: r + ".json")
        } else { p.reportURL = session.doc.folder.appendingPathComponent("performance.json") }
        p.onDone = { [weak self] _ in
            self?.driveTimer?.invalidate(); self?.driveTimer = nil
            if let a = self?.activity { ProcessInfo.processInfo.endActivity(a); self?.activity = nil }
            if quit { NSApp.terminate(nil) } else { self?.performer = nil; self?.window.orderBack(nil) }
        }
        p.run()
    }

    // MARK: projects

    @objc func openPanel() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false; p.canChooseDirectories = false
        p.message = "Choose the angles file of the project (….angles.json)"
        p.directoryURL = Doc.projectsRoot()
        guard p.runModal() == .OK, let u = p.url else { return }
        open(u)
    }

    @discardableResult
    func open(_ url: URL) -> String {
        do {
            let p = try Project.read(anglesFile: url)
            session.stop()
            try session.doc.open(project: p)
            session.selected = -1; session.next = -1
            UserDefaults.standard.set(url.path, forKey: "lastProject")
            root.projectChanged()
            return loadProxies(buildIfMissing: test == nil)
        } catch {
            let msg = "This project cannot be opened: \(error.localizedDescription)"
            if test == nil { let a = NSAlert(); a.messageText = msg; a.runModal() }
            return msg
        }
    }

    /// Loads the one picture of all angles. When it is missing or made for other angles, it is made now.
    @discardableResult
    func loadProxies(buildIfMissing: Bool) -> String {
        let doc = session.doc
        let dir = doc.folder.appendingPathComponent("proxy")
        let mos = dir.appendingPathComponent("mosaic.mp4"), lay = dir.appendingPathComponent("mosaic.json")
        var ok = FileManager.default.fileExists(atPath: mos.path) && FileManager.default.fileExists(atPath: lay.path)
        if ok, let j = try? JSONSerialization.jsonObject(with: Data(contentsOf: lay)) as? [String: Any] {
            ok = (j["angles"] as? [String]) == doc.project.angles.map { $0.id }
            if ok, let p = j["picture"] as? [String: [[Int]]] { doc.laid = p }
            // laid from another state of the angles file (a corrected sync): the builder looks again; it is quick when nothing in the picture changed
            if ok, buildIfMissing, builder == nil, !CommandLine.arguments.contains("--keep-picture"), !doc.project.anglesFile.isEmpty, (j["stamp"] as? String) != Project.stamp(doc.project.anglesFile) { relayQuietly() }
        }
        guard ok else {
            if buildIfMissing { makeProxies() }
            return "no proxies"
        }
        do {
            try session.engine.load(mosaicFile: mos, layout: lay, song: URL(fileURLWithPath: doc.project.songPath), fps: doc.fps, frames: doc.frames, lead: doc.project.leadIn)
            root.projectChanged()
            return "ok"
        } catch {
            session.say("The proxies cannot be played: \(error.localizedDescription)")
            return "error: \(error.localizedDescription)"
        }
    }

    /// The picture that exists is played meanwhile; when the builder made a new one, it is loaded.
    func relayQuietly() {
        guard builder == nil, let script = Bundle.main.path(forResource: "build_proxies", ofType: "py"),
              let py = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: py)
        p.arguments = [script, session.doc.project.anglesFile, session.doc.folder.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        let mos = session.doc.folder.appendingPathComponent("proxy/mosaic.mp4")
        let before = (try? FileManager.default.attributesOfItem(atPath: mos.path))?[.modificationDate] as? Date
        p.terminationHandler = { [weak self] pr in
            DispatchQueue.main.async {
                self?.builder = nil
                let after = (try? FileManager.default.attributesOfItem(atPath: mos.path))?[.modificationDate] as? Date
                if pr.terminationStatus == 0, after != before, !(self?.session.playing ?? true) { self?.loadProxies(buildIfMissing: false); self?.session.say("The angles were laid again from the changed sync") }
            }
        }
        do { try p.run(); builder = p } catch {}
    }

    @objc func makeProxies() {
        guard builder == nil, !session.doc.project.anglesFile.isEmpty else { return }
        guard let script = Bundle.main.path(forResource: "build_proxies", ofType: "py"),
              let py = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            session.say("Python 3 is needed to make the proxies"); return
        }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: py)
        p.arguments = [script, session.doc.project.anglesFile, session.doc.folder.path]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        var failed = ""
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            for line in text.split(separator: "\n") {
                if line.hasPrefix("PROGRESS ") {
                    let parts = line.split(separator: " ", maxSplits: 2)
                    let pct = Int(((Double(parts.count > 1 ? parts[1] : "0") ?? 0) * 100).rounded())
                    let what = parts.count > 2 ? String(parts[2]) : ""
                    DispatchQueue.main.async { self?.session.busyText = "Making the proxies: \(pct) %  ·  \(what)" }
                } else if line.hasPrefix("ERROR ") { failed = String(line.dropFirst(6)) }
            }
        }
        p.terminationHandler = { [weak self] pr in
            DispatchQueue.main.async {
                out.fileHandleForReading.readabilityHandler = nil
                self?.builder = nil; self?.session.busyText = ""
                if pr.terminationStatus == 0 { self?.loadProxies(buildIfMissing: false) } else { self?.session.say("The proxies could not be made. \(failed.suffix(200))") }
            }
        }
        do { try p.run(); builder = p; session.busyText = "Making the proxies…" } catch { session.say("The proxies could not be started: \(error.localizedDescription)") }
    }

    @objc func importEdit() {
        let p = NSOpenPanel(); p.message = "Choose the edit (a mantra-edit JSON file)"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { session.say(try session.doc.importEdit(u)) } catch { let a = NSAlert(); a.messageText = "This edit cannot be brought in: \(error.localizedDescription)"; a.runModal() }
    }

    /// A project by hand: a song and video files. They are laid at the song's start and marked "unsure": the sync is not this app's work.
    @objc func newByHand() {
        let sp = NSOpenPanel(); sp.message = "1 of 2: choose the song (the master, it will never move)"; sp.allowedContentTypes = [.audio]
        guard sp.runModal() == .OK, let song = sp.url else { return }
        let vp = NSOpenPanel(); vp.message = "2 of 2: choose the video files, one for each angle"; vp.allowsMultipleSelection = true; vp.allowedContentTypes = [.movie]
        guard vp.runModal() == .OK, !vp.urls.isEmpty else { return }
        let sa = AVURLAsset(url: song)
        let dur = sa.duration.seconds
        var angles: [[String: Any]] = []
        var fps: [Int] = [25, 1]
        for (i, u) in vp.urls.prefix(16).enumerated() {
            let a = AVURLAsset(url: u)
            guard let t = a.tracks(withMediaType: .video).first else { continue }
            let r = Double(t.nominalFrameRate)
            let fr: [Int] = abs(r - r.rounded()) < 0.01 ? [Int(r.rounded()), 1] : [Int((r * 1001).rounded()), 1001]
            if i == 0 { fps = fr }
            let d = a.duration.seconds
            angles.append(["id": u.deletingPathExtension().lastPathComponent, "path": u.path, "label": u.deletingPathExtension().lastPathComponent,
                           "clip_range": [0, d], "video": ["w": Int(t.naturalSize.width), "h": Int(t.naturalSize.height), "fps": fr, "transfer": NSNull()],
                           "sync": ["offset": 0, "drift_ppm": 0, "verdict": "unsure", "note": "laid at the start of the song by hand, not synced"],
                           "covers": [0, min(dur, d)]])
        }
        let name = song.deletingPathExtension().lastPathComponent
        let j: [String: Any] = ["format": "mantra-angles", "version": 1, "name": name, "fps": fps, "written_by": "\(APP_NAME) v\(VERSION), by hand",
                                "song": ["path": song.path, "duration": dur], "music": ["grid": "free", "sections": [["id": "s1", "name": "", "start": 0, "end": dur]]], "angles": angles]
        let root = Doc.projectsRoot()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("\(Doc.safe(name)).angles.json")
        guard let data = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted]), (try? data.write(to: url)) != nil else { session.say("The project could not be written to \(root.path)"); return }
        open(url)
    }

    // MARK: settings: the controller, large, with what every control does

    @objc func openSettings() {
        if let w = settings { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1500, height: 800), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Settings"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua); w.backgroundColor = Theme.bg
        w.isReleasedWhenClosed = false
        w.contentView = SettingsView(session: session)
        w.minSize = NSSize(width: 1100, height: 640)
        w.center(); w.delegate = self
        settings = w
        w.makeKeyAndOrderFront(nil)
    }
}

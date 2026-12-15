// Model.swift: the project (song, angles, music: read from the sync's `.angles.json`, never computed here) and the edit
// (sections, takes, cuts, fades, flashes). Everything is counted in frames of the project's frame rate on the song's clock:
// frame 0 is the first sample of the song, and nothing can move the song.
import Foundation

struct Fps: Codable, Equatable {
    var num: Int, den: Int
    var value: Double { Double(num) / Double(den) }
    func frame(_ t: Double) -> Int { Int((t * Double(num) / Double(den) + 1e-6).rounded(.down)) }
    func time(_ f: Int) -> Double { Double(f) * Double(den) / Double(num) }
    var label: String { den == 1 ? "\(num)" : String(format: "%.2f", value) }
}

struct Span: Codable, Equatable { var a: Double, b: Double, why: String }
struct Contact: Codable, Equatable { var songT: Double, clipT: Double }

struct Angle: Codable, Equatable {
    var id: String, path: String, label: String
    var offset: Double = 0, driftPpm: Double = 0          // clip_time = offset + (1 + drift) * song_time
    var verdict: String = "unsure", note: String = ""
    var covers: [Double] = [0, 0]                           // song seconds with picture
    var transfer: String = "", timecode: String = "", reel: String = ""
    var w: Int = 0, h: Int = 0, fpsNum: Int = 25, fpsDen: Int = 1, clipDuration: Double = 0
    var avoid: [Span] = [], moving: [Span] = [], contacts: [Contact] = []
    var free: Bool = false
    var pad: Int? = nil                                     // the pad the sync's file wishes for this angle (1-based)
}

struct Stroke: Codable, Equatable { var t: Double, bar: Int, beat: Int, db: Double }
struct SectionDef: Codable, Equatable { var id: String, name: String, start: Double, end: Double }

struct Project: Codable {
    var name: String = "Untitled"
    var fps = Fps(num: 25, den: 1)
    var songPath: String = ""
    var duration: Double = 0
    var angles: [Angle] = []
    var beats: [Double] = []
    var beatsPerBar: Int = 4
    var grid: String = "free"
    var strokes: [Stroke] = []
    var sections: [SectionDef] = []
    var sectionsFrom: String = ""
    var anglesFile: String = ""
    /// which state of the angles file this is: its time and size (the proxy builder writes the same words)
    static func stamp(_ path: String) -> String {
        let a = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
        let t = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, n = (a[.size] as? NSNumber)?.intValue ?? 0
        return "\(Int(t.rounded(.down)))-\(n)"
    }
    var lead: Double? = nil                 // seconds of film before song second 0 (a lead-in); every time in this project is FILM time
    var songDuration: Double? = nil
    var leadIn: Double { lead ?? 0 }
    var frames: Int { max(1, fps.frame(duration - 1e-4) + 1) }

    /// Reads the sync's file (MUSIC_EDITING_SKILL docs/ANGLES_FORMAT.md, "mantra-angles" v1). Tolerant: a missing wished key is empty.
    static func read(anglesFile url: URL) throws -> Project {
        let data = try Data(contentsOf: url)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Err("not a JSON object") }
        guard (j["format"] as? String) == "mantra-angles" else { throw Err("this is not an angles file (format is not mantra-angles)") }
        var p = Project()
        p.anglesFile = url.path
        p.name = (j["name"] as? String) ?? url.deletingPathExtension().lastPathComponent
        if let f = j["fps"] as? [Any], f.count == 2, let n = num(f[0]), let d = num(f[1]), n > 0, d > 0 { p.fps = Fps(num: Int(n), den: Int(d)) }
        let song = (j["song"] as? [String: Any]) ?? [:]
        p.songPath = (song["path"] as? String) ?? ""
        p.duration = num(song["duration"]) ?? 0
        guard !p.songPath.isEmpty, p.duration > 0 else { throw Err("the file names no song or no duration") }
        let m = (j["music"] as? [String: Any]) ?? [:]
        p.grid = (m["grid"] as? String) ?? "free"
        p.sectionsFrom = (m["source"] as? String) ?? ""
        p.beats = ((m["beats"] as? [Any]) ?? []).compactMap { num($0) }
        if let meter = m["meter"] as? [String: Any], let b = num(meter["beats_per_bar"]) { p.beatsPerBar = max(1, Int(b)) }
        else if let b = num(m["beats_per_bar"]) { p.beatsPerBar = max(1, Int(b)) }
        for s in (m["strokes"] as? [[String: Any]]) ?? [] {
            guard let t = num(s["t"]) else { continue }
            p.strokes.append(Stroke(t: t, bar: Int(num(s["bar"]) ?? 0), beat: Int(num(s["beat"]) ?? 0), db: num(s["db"]) ?? 0))
        }
        p.strokes.sort { $0.t < $1.t }
        for (i, s) in ((m["sections"] as? [[String: Any]]) ?? []).enumerated() {
            guard let a = num(s["start"]), let b = num(s["end"]), b > a else { continue }
            p.sections.append(SectionDef(id: (s["id"] as? String) ?? "s\(i + 1)", name: (s["name"] as? String) ?? "", start: a, end: b))
        }
        for a in (j["angles"] as? [[String: Any]]) ?? [] {
            guard let id = a["id"] as? String, let path = a["path"] as? String else { continue }
            var g = Angle(id: id, path: path, label: (a["label"] as? String) ?? id)
            let sy = (a["sync"] as? [String: Any]) ?? [:]
            g.offset = num(sy["offset"]) ?? 0
            g.driftPpm = num(sy["drift_ppm"]) ?? 0
            g.verdict = (sy["verdict"] as? String) ?? "unsure"
            g.note = (sy["note"] as? String) ?? ""
            let v = (a["video"] as? [String: Any]) ?? [:]
            g.w = Int(num(v["w"]) ?? 0); g.h = Int(num(v["h"]) ?? 0)
            if let f = v["fps"] as? [Any], f.count == 2, let n = num(f[0]), let d = num(f[1]) { g.fpsNum = Int(n); g.fpsDen = max(1, Int(d)) }
            g.transfer = (v["transfer"] as? String) ?? ""
            g.timecode = (v["start_timecode"] as? String) ?? ""
            g.reel = (v["reel"] as? String) ?? ""
            if let r = a["clip_range"] as? [Any], r.count == 2, let e = num(r[1]) { g.clipDuration = e }
            if let c = a["covers"] as? [Any], c.count == 2, let x = num(c[0]), let y = num(c[1]) { g.covers = [x, y] }
            else { g.covers = [max(0, -g.offset), min(p.duration, g.clipDuration > 0 ? g.clipDuration - g.offset : p.duration)] }
            g.free = (a["free"] as? Bool) ?? false
            if let n = num(a["pad"]) { g.pad = Int(n) }
            for s in (a["avoid"] as? [[String: Any]]) ?? [] {
                if let r = s["song"] as? [Any], r.count == 2, let x = num(r[0]), let y = num(r[1]) { g.avoid.append(Span(a: x, b: y, why: (s["why"] as? String) ?? "")) }
            }
            for s in (a["moving"] as? [[String: Any]]) ?? [] {
                if let r = s["song"] as? [Any], r.count == 2, let x = num(r[0]), let y = num(r[1]) { g.moving.append(Span(a: x, b: y, why: (s["kind"] as? String) ?? "moving")) }
            }
            for s in (a["contacts"] as? [[String: Any]]) ?? [] {
                if let x = num(s["song_t"]), let y = num(s["clip_t"]) { g.contacts.append(Contact(songT: x, clipT: y)) }
            }
            p.angles.append(g)
        }
        guard !p.angles.isEmpty else { throw Err("the file has no angles") }
        // a lead-in: the film begins before the song. From here on every time is film time (song time + lead).
        let ed = (j["edit"] as? [String: Any]) ?? [:]
        let lead = max(0, num(j["lead_in"]) ?? num(ed["lead_in"]) ?? 0)
        p.songDuration = p.duration
        if lead > 0 {
            p.lead = lead; p.duration += lead
            p.beats = p.beats.map { $0 + lead }
            for i in p.strokes.indices { p.strokes[i].t += lead }
            for i in p.sections.indices { p.sections[i].start += lead; p.sections[i].end += lead }
            for i in p.angles.indices {
                p.angles[i].covers = p.angles[i].covers.map { $0 + lead }
                for k in p.angles[i].avoid.indices { p.angles[i].avoid[k].a += lead; p.angles[i].avoid[k].b += lead }
                for k in p.angles[i].moving.indices { p.angles[i].moving[k].a += lead; p.angles[i].moving[k].b += lead }
                for k in p.angles[i].contacts.indices { p.angles[i].contacts[k].songT += lead }
            }
        }
        return p
    }

    static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
}

struct Err: Error, LocalizedError { var text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }

// MARK: the edit

struct Cut: Codable, Equatable {
    var f: Int                 // the frame the new angle starts on (after snap)
    var angle: String          // angle id
    var raw: Int               // the frame his hand pressed on, kept
    var fade: Int = 0          // 0 = cut; else a dissolve of this many frames that starts on f
    var curve: [Double]? = nil // what his fader did: one value 0...1 per frame of the fade; nil = straight line
    var shift: Int? = nil      // frames by which this piece's source differs from the angle's own place under the song
}
struct Flash: Codable, Equatable {
    var f: Int                 // first frame
    var len: Int
    var angle: String
    var opacity: Double = 1
    var contact: Int           // the frame of the stroke it sits on
    var measured: Bool = false // true when the angles file gave the contact frame of this angle
    var shift: Int? = nil      // its own source in-point: frames against the angle's place under the song (each flash sits on its own contact)
}
struct Take: Codable, Equatable {
    var id: String
    var name: String
    var cuts: [Cut] = []
    var flashes: [Flash] = []
    var made: String = ""
    var over: String = ""      // the take it was recorded over, or ""
}
struct Section: Codable, Equatable {
    var id: String
    var name: String
    var start: Int             // frames, end exclusive
    var end: Int
    var takes: [Take] = []
    var chosen: Int = -1
    var takeCount: Int = 0     // names never repeat: Take 1, 2, 3 ... also after a delete
}
struct EditFile: Codable, Equatable {
    var format = "mantra-videodj"
    var version = 1
    var versions: [String: [Section]] = ["Edit 1": []]
    var current = "Edit 1"
    var locked: [String]? = nil   // versions kept as they came (the original edit); he works on a copy
    var pads: [String] = []    // angle id on pad 1, 2, 3 ...
    var oneShift = 0           // beats by which the "one" of the bar is moved
    var sectionsSource = ""
    var sourceStamp: String? = nil   // the state of the angles file the kept original was read from
}

/// One piece of the flattened base layer, for drawing, playing and export.
struct Seg { var f: Int; var end: Int; var a: Int; var fade: Int; var curve: [Double]?; var sec: Int; var cut: Int }
struct FlashSeg { var f: Int; var end: Int; var a: Int; var opacity: Double; var sec: Int; var idx: Int; var measured: Bool }
struct Picture: Equatable { var a: Int; var b: Int; var mix: Double; var flash: Int; var flashOpacity: Double }

enum Snap: String, CaseIterable { case off = "Off", stroke = "Stroke", beat = "Beat", bar = "Bar" }
enum PadMode: String, CaseIterable { case cut = "CUT", fade = "FADE", flash = "FLASH", sections = "SECTIONS" }
enum PlayMode: String, CaseIterable { case once = "ONCE", loop = "LOOP", song = "SONG", rehearse = "REHEARSE" }

final class Doc {
    var project = Project()
    var edit = EditFile()
    var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    var segs: [Seg] = []
    var flashes: [FlashSeg] = []
    var bars: [[Double]] = []                 // the beats of each bar, in song seconds
    var candidate: Take? = nil                // the take being recorded now
    var candidateSection = -1
    var candidateTouched = false
    var onChange: [() -> Void] = []
    private var undoStack: [(EditFile, Take?, Int, Bool)] = []
    private var redoStack: [(EditFile, Take?, Int, Bool)] = []
    private var index: [String: Int] = [:]
    var saveErrors = 0

    var sections: [Section] {
        get { edit.versions[edit.current] ?? [] }
        set { edit.versions[edit.current] = newValue }
    }
    var fps: Fps { project.fps }
    var frames: Int { project.frames }
    var padAngles: [Int] { edit.pads.compactMap { index[$0] } }   // angle index per pad
    func angleIndex(_ id: String) -> Int { index[id] ?? -1 }
    func pad(ofAngle a: Int) -> Int { guard a >= 0, a < project.angles.count else { return -1 }; return edit.pads.firstIndex(of: project.angles[a].id) ?? -1 }

    // MARK: open, save

    static func projectsRoot() -> URL {
        if let s = UserDefaults.standard.string(forKey: "projectsFolder"), !s.isEmpty { return URL(fileURLWithPath: s) }
        let ext = URL(fileURLWithPath: "/Volumes/EXT_1TB")
        if FileManager.default.fileExists(atPath: ext.path) { return ext.appendingPathComponent("VIDEO_DJ") }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Video DJ")
    }
    static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let t = s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Untitled" : t
    }

    func open(project p: Project, folder f: URL? = nil) throws {
        project = p
        folder = f ?? Doc.projectsRoot().appendingPathComponent(Doc.safe(p.name))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("proxy"), withIntermediateDirectories: true)
        index = [:]
        for (i, a) in p.angles.enumerated() { index[a.id] = i }
        let ef = folder.appendingPathComponent("edit.json")
        var fresh = false
        if let d = try? Data(contentsOf: ef), let e = try? JSONDecoder().decode(EditFile.self, from: d) { edit = e } else { edit = EditFile(); fresh = true }
        // pads: keep what he arranged, drop angles that are gone, deal new ones in the order of the file ("refused" stay off)
        edit.pads = edit.pads.filter { index[$0] != nil }
        let wished = p.angles.enumerated().sorted { ($0.element.pad ?? 99, $0.offset) < ($1.element.pad ?? 99, $1.offset) }.map { $0.element }
        for a in wished where !edit.pads.contains(a.id) && a.verdict != "refused" && edit.pads.count < 16 { edit.pads.append(a.id) }
        if sections.isEmpty { sections = Doc.sections(from: p) ; edit.sectionsSource = p.sectionsFrom }
        candidate = nil; candidateSection = -1; undoStack = []; redoStack = []
        rebuildBars(); flatten()
        let pj = folder.appendingPathComponent("project.json")
        if let d = try? JSONEncoder.pretty.encode(p) { try? d.write(to: pj, options: .atomic) }
        save()
        // the sync's file may carry a finished edit: on the first opening it becomes "Edit 1", kept as the original, and he works on a copy
        // When the file's edit changes later (a corrected sync), the kept original is read again; his own versions are never touched.
        let stamp = p.anglesFile.isEmpty ? "" : Project.stamp(p.anglesFile)
        let again = !fresh && edit.sourceStamp != nil && edit.sourceStamp != stamp && (edit.locked ?? []).contains("Edit 1")
        if fresh || again, !p.anglesFile.isEmpty, let d = try? Data(contentsOf: URL(fileURLWithPath: p.anglesFile)),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let e = j["edit"] as? [String: Any], e["base"] != nil {
            _ = try? importEdit(dict: e, name: "Edit 1", replace: again)
            edit.sourceStamp = stamp
            undoStack = []; redoStack = []
            flatten(); save()
        }
    }

    static func sections(from p: Project) -> [Section] {
        var out: [Section] = []
        let n = p.frames
        var defs = p.sections.sorted { $0.start < $1.start }
        if defs.isEmpty { defs = [SectionDef(id: "s1", name: "", start: 0, end: p.duration)] }
        var at = 0
        for (i, d) in defs.enumerated() {
            let e = i == defs.count - 1 ? n : min(n, max(at + 1, p.fps.frame(d.end)))
            if e <= at { continue }
            out.append(Section(id: d.id, name: d.name, start: at, end: e))
            at = e
        }
        if out.isEmpty { out = [Section(id: "s1", name: "", start: 0, end: n)] }
        return out
    }

    func save() {
        let url = folder.appendingPathComponent("edit.json")
        do { try JSONEncoder.pretty.encode(edit).write(to: url, options: .atomic) } catch { saveErrors += 1; NSLog("[VideoDJ] SAVE FAILED %@", "\(error)") }
    }

    // MARK: undo

    func checkpoint() {
        undoStack.append((edit, candidate, candidateSection, candidateTouched))
        if undoStack.count > 400 { undoStack.removeFirst() }
        redoStack = []
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append((edit, candidate, candidateSection, candidateTouched))
        (edit, candidate, candidateSection, candidateTouched) = s
        changed()
    }
    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append((edit, candidate, candidateSection, candidateTouched))
        (edit, candidate, candidateSection, candidateTouched) = s
        changed()
    }
    /// after every change: flatten again, save at once (a take survives a crash), tell the views
    func changed() { rebuildBars(); flatten(); save(); for f in onChange { f() } }

    // MARK: flatten

    func flatten() {
        var out: [Seg] = []
        var fl: [FlashSeg] = []
        let pads = padAngles
        let first = pads.first ?? 0
        let secs = sections
        for (si, s) in secs.enumerated() {
            let take: Take? = (si == candidateSection && candidate != nil) ? candidate : (s.chosen >= 0 && s.chosen < s.takes.count ? s.takes[s.chosen] : nil)
            guard let t = take else { continue }
            for (ci, c) in t.cuts.enumerated() where c.f >= s.start && c.f < s.end {
                let a = angleIndex(c.angle); if a < 0 { continue }
                out.append(Seg(f: c.f, end: 0, a: a, fade: c.fade, curve: c.curve, sec: si, cut: ci))
            }
            for (fi, x) in t.flashes.enumerated() where x.f < s.end && x.f + x.len > s.start {
                let a = angleIndex(x.angle); if a < 0 { continue }
                fl.append(FlashSeg(f: x.f, end: x.f + x.len, a: a, opacity: x.opacity, sec: si, idx: fi, measured: x.measured))
            }
        }
        out.sort { $0.f < $1.f }
        if out.first?.f != 0 { out.insert(Seg(f: 0, end: 0, a: first, fade: 0, curve: nil, sec: -1, cut: -1), at: 0) }
        for i in out.indices { out[i].end = i + 1 < out.count ? out[i + 1].f : frames }
        segs = out
        flashes = fl.sorted { $0.f < $1.f }
    }

    func segIndex(at f: Int) -> Int {
        var lo = 0, hi = segs.count - 1
        while lo < hi { let m = (lo + hi + 1) / 2; if segs[m].f <= f { lo = m } else { hi = m - 1 } }
        return lo
    }

    /// The picture of frame f: base angle a, during a fade also b with its share, and a flash above when there is one.
    func picture(at f: Int) -> Picture {
        guard !segs.isEmpty else { return Picture(a: 0, b: -1, mix: 0, flash: -1, flashOpacity: 0) }
        let i = segIndex(at: f)
        let s = segs[i]
        var p = Picture(a: s.a, b: -1, mix: 0, flash: -1, flashOpacity: 0)
        if s.fade > 0, i > 0, f < s.f + s.fade, segs[i - 1].a != s.a {
            let k = f - s.f
            var m = Double(k + 1) / Double(s.fade + 1)
            if let c = s.curve, k < c.count { m = min(1, max(0, c[k])) }
            p = Picture(a: segs[i - 1].a, b: s.a, mix: m, flash: -1, flashOpacity: 0)
        }
        for x in flashes where x.f <= f && f < x.end { p.flash = x.a; p.flashOpacity = x.opacity }
        return p
    }

    /// film frames in which each angle's tile holds a picture, as the playing file was laid (an edit piece may lie outside the angle's own stretch)
    var laid: [String: [[Int]]] = [:]
    func covers(angle a: Int, frame f: Int) -> Bool {
        guard a >= 0, a < project.angles.count else { return false }
        if let runs = laid[project.angles[a].id] { return runs.contains { $0.count == 2 && f >= $0[0] && f < $0[1] } }
        let c = project.angles[a].covers, t = fps.time(f)
        return c.count == 2 && t >= c[0] - 1e-6 && t < c[1]
    }
    func sectionIndex(at f: Int) -> Int { sections.firstIndex { f >= $0.start && f < $0.end } ?? max(0, sections.count - 1) }

    // MARK: music

    func rebuildBars() {
        bars = []
        let b = project.beats
        guard project.grid != "free" || !b.isEmpty, !b.isEmpty else { return }
        let n = max(1, project.beatsPerBar)
        var i = ((edit.oneShift % n) + n) % n
        if i > 0 { bars.append(Array(b[0..<min(i, b.count)])) }
        while i < b.count { bars.append(Array(b[i..<min(i + n, b.count)])); i += n }
    }
    /// bar and beat (1-based) at a song second; nil without a grid
    func barBeat(at t: Double) -> (Int, Int)? {
        guard !bars.isEmpty else { return nil }
        var bi = 0
        for (i, b) in bars.enumerated() { if let f = b.first, f <= t + 1e-6 { bi = i } else { break } }
        var k = 0
        for (i, x) in bars[bi].enumerated() where x <= t + 1e-6 { k = i }
        return (bi + 1, k + 1)
    }
    func nearest(_ list: [Double], _ t: Double) -> Double? {
        guard !list.isEmpty else { return nil }
        var lo = 0, hi = list.count - 1
        while lo < hi { let m = (lo + hi) / 2; if list[m] < t { lo = m + 1 } else { hi = m } }
        if lo > 0, abs(list[lo - 1] - t) <= abs(list[lo] - t) { return list[lo - 1] }
        return list[lo]
    }
    /// Snap: the pressed frame stays in `raw`; the cut goes `strength` of the way to the nearest stroke, beat or bar line.
    func snapped(_ raw: Int, _ snap: Snap, strength: Double, limit: Double = 0.35) -> Int {
        let t = fps.time(raw)
        var target: Double? = nil
        switch snap {
        case .off: return raw
        case .stroke: target = nearest(project.strokes.map { $0.t }, t)
        case .beat: target = nearest(project.beats, t)
        case .bar: target = nearest(bars.compactMap { $0.first }, t)
        }
        guard let g = target, abs(g - t) <= limit else { return raw }
        return fps.frame(t + (g - t) * min(1, max(0, strength)) + 0.5 / fps.value)
    }

    // MARK: recording a take

    /// Starts the round's take of section si. Overdub: a copy of the chosen take, only what he touches changes.
    /// Fresh: one angle from the first frame on, everything he plays replaces what follows.
    func beginTake(section si: Int, overdub: Bool, firstAngle: Int) {
        guard si >= 0, si < sections.count else { return }
        let s = sections[si]
        var t = Take(id: UUID().uuidString, name: "Take \(s.takeCount + 1)", made: ISO8601DateFormatter().string(from: Date()))
        if overdub, s.chosen >= 0, s.chosen < s.takes.count {
            t.cuts = s.takes[s.chosen].cuts; t.flashes = s.takes[s.chosen].flashes; t.over = s.takes[s.chosen].name
        } else if firstAngle >= 0, firstAngle < project.angles.count {
            t.cuts = [Cut(f: s.start, angle: project.angles[firstAngle].id, raw: s.start)]
        }
        candidate = t; candidateSection = si; candidateTouched = false
        flatten()
    }

    /// A pad press while a take records. Returns false when nothing changed (the same angle, no picture, outside).
    @discardableResult
    func press(angle a: Int, frame f: Int, raw: Int, overdub: Bool, fade: Int = 0, curve: [Double]? = nil) -> Bool {
        guard var t = candidate, candidateSection >= 0, candidateSection < sections.count, a >= 0, a < project.angles.count else { return false }
        let s = sections[candidateSection]
        let ff = min(max(f, s.start), s.end - 1)
        checkpoint()
        let id = project.angles[a].id
        if !overdub { t.cuts.removeAll { $0.f > ff } }
        t.cuts.removeAll { $0.f == ff }
        t.cuts.append(Cut(f: ff, angle: id, raw: raw, fade: fade, curve: curve))
        t.cuts.sort { $0.f < $1.f }
        candidate = t; candidateTouched = true
        flatten()
        for g in onChange { g() }
        return true
    }

    @discardableResult
    func flashPress(angle a: Int, frame f: Int, before: Int, after: Int, opacity: Double = 1, hold: Int = 0) -> Bool {
        guard var t = candidate, candidateSection >= 0, a >= 0, a < project.angles.count else { return false }
        checkpoint()
        var contact = f
        // the contact frame is the frame the stroke falls into (the same count as the sync's contact_song_frame)
        if let g = nearest(project.strokes.map { $0.t }, fps.time(f) + 0.5 / fps.value), abs(g - fps.time(f)) <= 0.35 { contact = fps.frame(g) }
        let fl = makeFlash(angle: a, contact: contact, before: before, after: max(after, hold), opacity: opacity)
        t.flashes.removeAll { $0.f < fl.f + fl.len && fl.f < $0.f + $0.len }
        t.flashes.append(fl); t.flashes.sort { $0.f < $1.f }
        candidate = t; candidateTouched = true
        flatten()
        for g in onChange { g() }
        return true
    }

    func makeFlash(angle a: Int, contact: Int, before: Int, after: Int, opacity: Double) -> Flash {
        let ang = project.angles[a]
        // when the sync measured where this angle SHOWS the stroke, the flash is laid so that frame sits on the stroke
        var shift = 0, measured = false
        let ct = fps.time(contact)
        if let c = ang.contacts.min(by: { abs($0.songT - ct) < abs($1.songT - ct) }), abs(c.songT - ct) < 0.06 {
            let shown = (c.clipT - ang.offset) / (1 + ang.driftPpm / 1e6)
            shift = fps.frame(shown + 0.5 / fps.value) - contact; measured = true
        }
        _ = shift   // the proxy is laid under the song by the sync's line already; the difference is shown, not applied twice
        return Flash(f: max(0, contact - before), len: before + after, angle: ang.id, opacity: opacity, contact: contact, measured: measured)
    }

    /// The round is over: a touched take is kept as the section's newest and chosen take. Nothing is ever overwritten.
    @discardableResult
    func endTake() -> Bool {
        defer { candidate = nil; candidateSection = -1; candidateTouched = false }
        guard let t = candidate, candidateTouched, candidateSection >= 0, candidateSection < sections.count else { flatten(); return false }
        var secs = sections
        secs[candidateSection].takes.append(t)
        secs[candidateSection].takeCount += 1
        secs[candidateSection].chosen = secs[candidateSection].takes.count - 1
        sections = secs
        candidate = nil; candidateSection = -1
        changed()
        return true
    }

    // MARK: editing by hand (everything he creates can be changed)

    var isLocked: Bool { (edit.locked ?? []).contains(edit.current) }
    var onRefused: ((String) -> Void)?
    func mutate(_ body: (inout [Section]) -> Void) {
        if isLocked { onRefused?("\(edit.current) is kept as the original. Work on a copy: Version, New copy."); return }
        checkpoint()
        var s = sections; body(&s); sections = s
        changed()
    }
    /// A take to edit in section si: the chosen one, or a first take made now.
    func editableTake(_ secs: inout [Section], _ si: Int) -> Int {
        if secs[si].chosen >= 0, secs[si].chosen < secs[si].takes.count { return secs[si].chosen }
        secs[si].takeCount += 1
        secs[si].takes.append(Take(id: UUID().uuidString, name: "Take \(secs[si].takeCount)", made: ISO8601DateFormatter().string(from: Date())))
        secs[si].chosen = secs[si].takes.count - 1
        return secs[si].chosen
    }
    func addCut(frame f: Int, angle a: Int, fade: Int = 0) {
        guard a >= 0, a < project.angles.count, f >= 0, f < frames else { return }
        let id = project.angles[a].id
        mutate { secs in
            guard let si = secs.firstIndex(where: { f >= $0.start && f < $0.end }) else { return }
            let ti = self.editableTake(&secs, si)
            secs[si].takes[ti].cuts.removeAll { $0.f == f }
            secs[si].takes[ti].cuts.append(Cut(f: f, angle: id, raw: f, fade: fade))
            secs[si].takes[ti].cuts.sort { $0.f < $1.f }
        }
    }
    func changeCut(sec si: Int, cut ci: Int, _ body: (inout Cut) -> Void) {
        mutate { secs in
            guard si >= 0, si < secs.count else { return }
            let ti = secs[si].chosen
            guard ti >= 0, ti < secs[si].takes.count, ci >= 0, ci < secs[si].takes[ti].cuts.count else { return }
            var c = secs[si].takes[ti].cuts[ci]
            body(&c)
            c.f = min(max(c.f, secs[si].start), secs[si].end - 1)
            secs[si].takes[ti].cuts[ci] = c
            secs[si].takes[ti].cuts.sort { $0.f < $1.f }
        }
    }
    func deleteCut(sec si: Int, cut ci: Int) {
        mutate { secs in
            guard si >= 0, si < secs.count else { return }
            let ti = secs[si].chosen
            guard ti >= 0, ti < secs[si].takes.count, ci >= 0, ci < secs[si].takes[ti].cuts.count else { return }
            secs[si].takes[ti].cuts.remove(at: ci)
        }
    }
    func changeFlash(sec si: Int, idx fi: Int, _ body: (inout Flash) -> Void) {
        mutate { secs in
            guard si >= 0, si < secs.count else { return }
            let ti = secs[si].chosen
            guard ti >= 0, ti < secs[si].takes.count, fi >= 0, fi < secs[si].takes[ti].flashes.count else { return }
            body(&secs[si].takes[ti].flashes[fi])
        }
    }
    func deleteFlash(sec si: Int, idx fi: Int) {
        mutate { secs in
            guard si >= 0, si < secs.count else { return }
            let ti = secs[si].chosen
            guard ti >= 0, ti < secs[si].takes.count, fi >= 0, fi < secs[si].takes[ti].flashes.count else { return }
            secs[si].takes[ti].flashes.remove(at: fi)
        }
    }

    /// FLASH PATTERN: angle + beat of the bar + every n bars fills the section; each flash can then be changed by hand.
    func fillFlashes(section si: Int, angle a: Int, beat: Int, everyBars: Int, before: Int, after: Int, opacity: Double = 1) -> Int {
        guard si >= 0, si < sections.count, a >= 0, a < project.angles.count, !bars.isEmpty else { return 0 }
        var made = 0
        let strokeTimes = project.strokes.map { $0.t }
        mutate { secs in
            let s = secs[si]
            let ti = self.editableTake(&secs, si)
            var list = secs[si].takes[ti].flashes.filter { $0.angle != self.project.angles[a].id }
            var count = 0
            for b in self.bars where b.count >= beat {
                let t = b[beat - 1]
                let f = self.fps.frame(t + 0.5 / self.fps.value)
                guard f >= s.start, f < s.end else { continue }
                defer { count += 1 }
                guard count % max(1, everyBars) == 0 else { continue }
                var contact = f
                if let g = self.nearest(strokeTimes, t), abs(g - t) <= 0.12 { contact = self.fps.frame(g + 0.5 / self.fps.value) }
                list.append(self.makeFlash(angle: a, contact: contact, before: before, after: after, opacity: opacity)); made += 1
            }
            secs[si].takes[ti].flashes = list.sorted { $0.f < $1.f }
        }
        return made
    }
    /// Guard against strobing: the most flashes that begin inside any one second.
    func flashesPerSecondMax() -> Int {
        let n = Int(fps.value.rounded())
        var best = 0, j = 0
        let fs = flashes.map { $0.f }
        for (i, f) in fs.enumerated() { while fs[j] <= f - n { j += 1 }; best = max(best, i - j + 1) }
        return best
    }

    // takes
    func chooseTake(section si: Int, take ti: Int) { mutate { s in if si >= 0, si < s.count, ti >= -1, ti < s[si].takes.count { s[si].chosen = ti } } }
    func renameTake(section si: Int, take ti: Int, _ name: String) { mutate { s in if si >= 0, si < s.count, ti >= 0, ti < s[si].takes.count, !name.isEmpty { s[si].takes[ti].name = name } } }
    func duplicateTake(section si: Int, take ti: Int) {
        mutate { s in
            guard si >= 0, si < s.count, ti >= 0, ti < s[si].takes.count else { return }
            var t = s[si].takes[ti]; t.id = UUID().uuidString; s[si].takeCount += 1; t.name = "Take \(s[si].takeCount)"; t.over = s[si].takes[ti].name
            s[si].takes.append(t); s[si].chosen = s[si].takes.count - 1
        }
    }
    func deleteTake(section si: Int, take ti: Int) {
        mutate { s in
            guard si >= 0, si < s.count, ti >= 0, ti < s[si].takes.count else { return }
            s[si].takes.remove(at: ti)
            if s[si].chosen == ti { s[si].chosen = s[si].takes.count - 1 } else if s[si].chosen > ti { s[si].chosen -= 1 }
        }
    }

    // sections: rename, split, merge, move an edge (the takes keep their frames; a cut never moves by itself)
    func renameSection(_ si: Int, _ name: String) { mutate { s in if si >= 0, si < s.count { s[si].name = name } } }
    func splitSection(at f: Int) {
        mutate { s in
            guard let si = s.firstIndex(where: { f > $0.start && f < $0.end }) else { return }
            var a = s[si], b = s[si]
            a.end = f; b.start = f; b.id = UUID().uuidString; b.name = ""
            for i in a.takes.indices { a.takes[i].cuts.removeAll { $0.f >= f }; a.takes[i].flashes.removeAll { $0.f >= f } }
            for i in b.takes.indices {
                // the half after the split begins with the angle that was running there
                let before = b.takes[i].cuts.last { $0.f < f }
                b.takes[i].cuts.removeAll { $0.f < f }; b.takes[i].flashes.removeAll { $0.f < f }
                if let c = before, b.takes[i].cuts.first?.f != f { b.takes[i].cuts.insert(Cut(f: f, angle: c.angle, raw: f), at: 0) }
                b.takes[i].id = UUID().uuidString
            }
            s[si] = a; s.insert(b, at: si + 1)
        }
    }
    func mergeSection(withNext si: Int) {
        mutate { s in
            guard si >= 0, si + 1 < s.count else { return }
            var a = s[si]; let b = s[si + 1]
            let ta = a.chosen >= 0 && a.chosen < a.takes.count ? a.takes[a.chosen] : nil
            let tb = b.chosen >= 0 && b.chosen < b.takes.count ? b.takes[b.chosen] : nil
            a.end = b.end
            if ta != nil || tb != nil {
                a.takeCount = max(a.takeCount, b.takeCount) + 1
                var t = Take(id: UUID().uuidString, name: "Take \(a.takeCount)", made: ISO8601DateFormatter().string(from: Date()))
                t.cuts = (ta?.cuts ?? []) + (tb?.cuts ?? []); t.flashes = (ta?.flashes ?? []) + (tb?.flashes ?? [])
                a.takes = [t]; a.chosen = 0
            } else { a.takes = []; a.chosen = -1 }
            s[si] = a; s.remove(at: si + 1)
        }
    }
    func moveSectionEdge(after si: Int, to f: Int) {
        mutate { s in
            guard si >= 0, si + 1 < s.count else { return }
            let g = min(max(f, s[si].start + 1), s[si + 1].end - 1)
            s[si].end = g; s[si + 1].start = g
        }
    }

    // versions: Edit 1, Edit 2 ... ; a new one starts as a copy of the one he is on
    var versionNames: [String] { edit.versions.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    func switchVersion(_ v: String) {
        guard edit.versions[v] != nil, v != edit.current else { return }
        checkpoint(); edit.current = v; changed()
    }
    @discardableResult
    func newVersionCopy() -> String {
        checkpoint()
        var n = edit.versions.count + 1
        while edit.versions["Edit \(n)"] != nil { n += 1 }
        edit.versions["Edit \(n)"] = sections
        edit.current = "Edit \(n)"
        changed()
        return edit.current
    }
    func newEmptyVersion(_ base: String) -> String {
        checkpoint()
        var name = base, k = 2
        while edit.versions[name] != nil { name = "\(base) \(k)"; k += 1 }
        edit.versions[name] = Doc.sections(from: project)
        edit.current = name
        changed()
        return name
    }
    func deleteVersion(_ v: String) {
        guard edit.versions.count > 1, edit.versions[v] != nil, !(edit.locked ?? []).contains(v) else { return }
        checkpoint()
        edit.versions[v] = nil
        if edit.current == v { edit.current = versionNames.first ?? "Edit 1" }
        changed()
    }

    /// An edit that arrives as data ("mantra-edit", MUSIC_EDITING_SKILL docs/ANGLES_FORMAT.md): it becomes a version of its own,
    /// kept as the original; the copy made beside it is the one he refines.
    func importEdit(_ url: URL) throws -> String {
        guard let j = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], (j["format"] as? String) == "mantra-edit" else { throw Err("not an edit file (format is not mantra-edit)") }
        return try importEdit(dict: j, name: (j["name"] as? String) ?? "Edit 1")
    }
    /// Pieces: base [{t | song:[a,b], angle, fade}], overlay [{t | song:[a,b], len, angle, opacity, contact | contact_song_frame}]; times are SONG seconds.
    /// The own source in-point of a piece is not kept here: the proxy builder lays it into the angle's picture.
    func importEdit(dict j: [String: Any], name: String, replace: Bool = false) throws -> String {
        let lead = project.leadIn, leadF = Int((lead * fps.value).rounded())
        func span(_ o: [String: Any]) -> (Double, Double?)? {
            if let r = o["song"] as? [Any], r.count == 2, let a = Project.num(r[0]), let b = Project.num(r[1]) { return (a + lead, b - a) }
            if let t = Project.num(o["t"]) { return (t + lead, Project.num(o["len"])) }
            return nil
        }
        var secs = Doc.sections(from: project)
        let stamp = ISO8601DateFormatter().string(from: Date())
        for i in secs.indices { secs[i].takes = [Take(id: UUID().uuidString, name: "Original", made: stamp)]; secs[i].chosen = 0; secs[i].takeCount = 0 }
        func si(_ f: Int) -> Int { secs.firstIndex { f >= $0.start && f < $0.end } ?? (secs.count - 1) }
        var n = 0
        for o in (j["base"] as? [[String: Any]]) ?? [] {
            guard let (t, _) = span(o), let id = o["angle"] as? String, angleIndex(id) >= 0 else { continue }
            let f = min(frames - 1, max(0, fps.frame(t + 0.5 / fps.value)))
            // a dissolve starts at the piece's own start; its length in seconds (fade, dissolve, ...) or in frames (..._frames)
            var fade = 0
            for k in ["fade", "dissolve", "join_seconds", "dissolve_seconds"] { if fade == 0, let v = Project.num(o[k]), v > 0 { fade = Int((v * fps.value).rounded()) } }
            for k in ["fade_frames", "join_frames", "dissolve_frames"] { if fade == 0, let v = Project.num(o[k]), v > 0 { fade = Int(v.rounded()) } }
            secs[si(f)].takes[0].cuts.append(Cut(f: f, angle: id, raw: f, fade: max(0, fade))); n += 1
        }
        for o in (j["overlay"] as? [[String: Any]]) ?? [] {
            guard let (t, l) = span(o), let id = o["angle"] as? String, angleIndex(id) >= 0 else { continue }
            let f = min(frames - 1, max(0, fps.frame(t + 0.5 / fps.value)))
            let len = max(1, Int(((l ?? 0.24) * fps.value).rounded()))
            var contact = f + len / 2
            if let c = Project.num(o["contact_song_frame"]) { contact = Int(c) + leadF } else if let c = Project.num(o["contact"]) { contact = fps.frame(c + lead + 0.5 / fps.value) }
            secs[si(f)].takes[0].flashes.append(Flash(f: f, len: len, angle: id, opacity: Project.num(o["opacity"]) ?? 1, contact: contact, measured: true)); n += 1
        }
        guard n > 0 else { throw Err("the edit file has no pieces for the angles of this project") }
        for i in secs.indices { secs[i].takes[0].cuts.sort { $0.f < $1.f }; secs[i].takes[0].flashes.sort { $0.f < $1.f } }
        if replace { edit.versions[name] = secs; return "\(name) was read again from the file." }
        checkpoint()
        var orig = name
        var k = 2
        while edit.versions[orig] != nil, !(edit.versions[orig] ?? []).allSatisfy({ $0.takes.isEmpty }) { orig = "\(name) (\(k))"; k += 1 }
        edit.versions[orig] = secs
        edit.locked = (edit.locked ?? []) + [orig]
        edit.current = orig
        let copy = newVersionCopy()
        return "\(orig) is kept as the original; you are on \(copy)."
    }
    func setPads(_ ids: [String]) { checkpoint(); edit.pads = ids; changed() }

    /// counts for the take list
    func summary(_ t: Take) -> String {
        let cuts = t.cuts.filter { $0.fade == 0 }.count, fades = t.cuts.count - cuts
        var p: [String] = []
        p.append(cuts == 1 ? "1 cut" : "\(cuts) cuts")
        if fades > 0 { p.append(fades == 1 ? "1 fade" : "\(fades) fades") }
        if !t.flashes.isEmpty { p.append(t.flashes.count == 1 ? "1 flash" : "\(t.flashes.count) flashes") }
        return p.joined(separator: " · ")
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }
}

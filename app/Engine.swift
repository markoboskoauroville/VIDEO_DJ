// Engine.swift: plays the song and every angle from ONE file. The proxies are tiled into one all-intra picture laid exactly
// under the song (resources/build_proxies.py), so one decoder shows all angles, they cannot drift against each other, and a
// cut is only another part of the same frame. The song is the audio track; the tempo changes its speed, not its pitch.
import AVFoundation
import AppKit
import CoreVideo

struct Mosaic {
    var cols = 1, rows = 1, tileW = 1280, tileH = 720, frames = 0
    var ids: [String] = []
    /// the part of the big picture that holds angle i, in unit coordinates with the origin at the TOP left
    func rect(_ i: Int) -> CGRect {
        let c = i % cols, r = i / cols
        return CGRect(x: CGFloat(c) / CGFloat(cols), y: CGFloat(r) / CGFloat(rows), width: 1 / CGFloat(cols), height: 1 / CGFloat(rows))
    }
}

final class Engine {
    let player = AVPlayer()
    private(set) var item: AVPlayerItem?
    private(set) var output: AVPlayerItemVideoOutput?
    var mosaic = Mosaic()
    var fps = Fps(num: 25, den: 1)
    var frames = 1
    private(set) var buffer: CVPixelBuffer?
    private(set) var shownFrame = 0            // the frame of the picture that is on the screen now
    private(set) var playing = false
    var tempo: Double = 1 { didSet { if playing { player.rate = Float(tempo) } } }
    var volume: Float = 1 { didSet { player.volume = volume } }
    var loaded: Bool { item != nil }
    var newFrames = 0, ticks = 0               // counted for the tests

    func load(mosaicFile: URL, layout: URL, song: URL, fps f: Fps, frames n: Int, lead: Double = 0) throws {
        guard let j = try JSONSerialization.jsonObject(with: Data(contentsOf: layout)) as? [String: Any] else { throw Err("mosaic.json cannot be read") }
        var m = Mosaic()
        m.cols = (j["cols"] as? Int) ?? 1; m.rows = (j["rows"] as? Int) ?? 1
        m.tileW = (j["tile_w"] as? Int) ?? 1280; m.tileH = (j["tile_h"] as? Int) ?? 720
        m.frames = (j["frames"] as? Int) ?? n; m.ids = (j["angles"] as? [String]) ?? []
        mosaic = m; fps = f; frames = n
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: mosaicFile, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let vt = va.tracks(withMediaType: .video).first else { throw Err("the proxy has no picture: \(mosaicFile.lastPathComponent)") }
        let dur = CMTime(value: CMTimeValue(n * f.den), timescale: CMTimeScale(f.num))
        let vr = CMTimeRange(start: .zero, duration: CMTimeMinimum(dur, va.duration))
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Err("no video track") }
        try cv.insertTimeRange(vr, of: vt, at: .zero)
        let aa = AVURLAsset(url: song, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        if let at = aa.tracks(withMediaType: .audio).first, let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let at0 = CMTime(seconds: lead, preferredTimescale: 48000)      // the song begins after the lead-in
            try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(dur - at0, aa.duration)), of: at, at: at0)
        }
        let it = AVPlayerItem(asset: comp)
        it.audioTimePitchAlgorithm = .spectral          // the pitch of the song stays where it is from 25 to 150 %
        let nv12 = UserDefaults.standard.string(forKey: "pixelFormat") == "nv12"
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: nv12 ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
        it.add(out)
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        player.replaceCurrentItem(with: it)
        item = it; output = out; playing = false; buffer = nil; shownFrame = 0
        seek(frame: 0)
    }

    func cm(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame * fps.den), timescale: CMTimeScale(fps.num)) }

    func play() { guard loaded else { return }; playing = true; player.rate = Float(tempo) }
    func pause() { playing = false; player.rate = 0 }
    func seek(frame f: Int) {
        let g = min(max(0, f), frames - 1)
        shownFrame = g
        player.seek(to: cm(g), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    /// the song second that is being shown at a host time (the clock of key and MIDI events)
    func songTime(atHost host: Double) -> Double {
        guard let o = output else { return 0 }
        let t = o.itemTime(forHostTime: host).seconds
        return t.isFinite ? max(0, t) : 0
    }
    var songTime: Double { let t = player.currentTime().seconds; return t.isFinite ? max(0, t) : 0 }

    /// Called on every screen refresh. Returns true when a new picture arrived.
    @discardableResult
    func tick(host: Double) -> Bool {
        ticks += 1
        guard let o = output else { return false }
        let t = o.itemTime(forHostTime: host)
        guard o.hasNewPixelBuffer(forItemTime: t) else { return false }
        var shown = CMTime.zero
        guard let pb = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &shown) else { return false }
        buffer = pb
        let s = shown.seconds
        if s.isFinite { shownFrame = min(frames - 1, max(0, fps.frame(s + 0.2 / fps.value))) }
        newFrames += 1
        return true
    }

    /// Reads the test code of a synthetic clip out of the tile of angle i: 16 squares along the bottom, the frame number in bits.
    /// Only for the tests (clips made by tests/make_synthetic.py); nil when the picture carries no code or is not BGRA.
    func testCode(angle i: Int) -> (frame: Int, angle: Int)? {
        guard let pb = buffer, CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        let tw = W / mosaic.cols, th = H / mosaic.rows
        let x0 = (i % mosaic.cols) * tw, y0 = (i / mosaic.cols) * th
        let p = base.assumingMemoryBound(to: UInt8.self)
        func bit(_ k: Int, _ line: Double) -> Int {
            let x = x0 + Int((Double(k) + 0.5) * Double(tw) / 16), y = y0 + Int(line * Double(th))
            let o = y * row + x * 4
            return (Int(p[o]) + Int(p[o + 1]) + Int(p[o + 2])) / 3 > 127 ? 1 : 0
        }
        var f = 0, a = 0
        for k in 0..<16 { f |= bit(k, 0.94) << k }
        for k in 0..<4 { a |= bit(k, 0.82) << k }
        return (f, a)
    }
}

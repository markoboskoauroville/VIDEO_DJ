// Midi.swift: the controller module. The Hercules DJControl Mix Ultra (USB 06f8:b131 or Bluetooth MIDI) through CoreMIDI.
// The numbers are Marko's own captured map (DJ_MANTRA_SWIFT_PRIVATE app/Midi.swift, djmantra_app's Mix Ultra script):
//   deck 1 notes 0x91 / knobs 0xB1, deck 2 0x92 / 0xB2, with SHIFT +3 (0x94, 0x95, 0xB4, 0xB5), global 0x90 / 0xB0 (SHIFT 0x93);
//   pads 0x96 (left) / 0x97 (right): note = mode base (00 10 20 30 40 50 60 70) + pad 0-7, + 8 with SHIFT; the controller
//   switches the pad mode and the light of the mode buttons itself;
//   faders 14 bit (MSB on CC n, LSB on CC n + 0x20); wheels and BROWSER send +1 = 0x01, -1 = 0x7F.
// This module knows nothing about video: it turns bytes into named events and names into lights.
// A test port never carries the device's name (a port named like it was once taken by the running djay).
import CoreMIDI
import Foundation
import QuartzCore

enum Ctl: String, CaseIterable {
    case shiftL, syncL, cueL, playL, shiftR, syncR, cueR, playR
    case mode1L, mode2L, mode3L, mode4L, mode1R, mode2R, mode3R, mode4R
    case load1, load2, browserPress, neural, pflL, pflR, jogTouchL, jogTouchR
    case crossfader, volumeL, volumeR, tempoL, tempoR, master
    case filterL, filterR, highL, midL, lowL, highR, midR, lowR
    case browser, jogTopL, jogRingL, jogTopR, jogRingR
}

enum MidiEvent {
    case pad(index: Int, down: Bool, shift: Bool, host: Double)        // 0-7 left, 8-15 right
    case button(Ctl, down: Bool, shift: Bool, host: Double)
    case value(Ctl, Double, shift: Bool)                               // 0...1
    case turn(Ctl, Int, shift: Bool)                                   // ticks, + = clockwise
}

final class Midi {
    static let testPortName = "VDJ Check Port"
    var onEvent: ((MidiEvent) -> Void)?
    var onDevices: (() -> Void)?
    private(set) var devices: [String] = []
    private var client = MIDIClientRef(), inPort = MIDIPortRef(), outPort = MIDIPortRef()
    private var msb: [Int: Int] = [:]
    private var padBase: [UInt8] = [0, 0]          // the pad mode of each deck, learnt from what the pads send
    private var padLit = [Bool](repeating: false, count: 16)
    private var lit: [Ctl: Bool] = [:]
    private static var tb: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()

    var connected: Bool { !devices.isEmpty }
    /// a performance played by the computer: the real controller's own faders are not read, and every press that comes
    /// through the test port lights the same button on the real controller while it is held
    var ignoreDevice = false, echo = false
    private static let testTag = UnsafeMutableRawPointer(bitPattern: 1)

    static func wanted(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("DJControl") || name.localizedCaseInsensitiveContains("Hercules") || name == testPortName
    }

    func start() {
        MIDIClientCreateWithBlock("Video DJ" as CFString, &client) { [weak self] _ in DispatchQueue.main.async { self?.connectAll() } }
        MIDIInputPortCreateWithBlock(client, "in" as CFString, &inPort) { [weak self] list, ref in self?.read(list, fromTest: ref != nil) }
        MIDIOutputPortCreate(client, "out" as CFString, &outPort)
        connectAll()
    }

    func connectAll() {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let s = MIDIGetSource(i), n = Midi.name(s)
            if Midi.wanted(n) { MIDIPortConnectSource(inPort, s, n == Midi.testPortName ? Midi.testTag : nil); names.append(n) }
        }
        let was = devices
        devices = names
        if names != was {
            if !names.isEmpty { send([0xB0, 0x7F, 0x7F]); refreshLights() }      // "a DJ app is here": it sends every fader's place
            onDevices?()
        }
    }

    static func name(_ o: MIDIObjectRef) -> String {
        var cf: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(o, kMIDIPropertyDisplayName, &cf)
        return (cf?.takeRetainedValue() as String?) ?? "MIDI"
    }

    private func read(_ list: UnsafePointer<MIDIPacketList>, fromTest: Bool) {
        if ignoreDevice && !fromTest { return }
        var p = list.pointee.packet
        for _ in 0..<list.pointee.numPackets {
            let n = Int(p.length)
            let bytes = withUnsafeBytes(of: p.data) { Array($0.prefix(n)) }
            let ts = p.timeStamp
            let host = ts == 0 ? CACurrentMediaTime() : Double(ts) * Double(Midi.tb.numer) / Double(Midi.tb.denom) / 1e9
            var i = 0
            while i + 3 <= bytes.count {
                if bytes[i] & 0x80 == 0 { i += 1; continue }
                let st = Int(bytes[i]), d1 = Int(bytes[i + 1]), d2 = Int(bytes[i + 2])
                DispatchQueue.main.async { self.handle(st, d1, d2, host: host); if fromTest && self.echo { self.echoPress(st, d1, d2) } }
                i += 3
            }
            p = MIDIPacketNext(&p).pointee
        }
    }

    private static func ticks(_ v: Int) -> Int { v < 0x40 ? v : v - 0x80 }
    private func value14(_ key: Int, _ cc: Int, _ v: Int) -> Double? {
        if cc < 0x20 { msb[key] = v; return Double(v) / 127 }
        guard let m = msb[key - 0x20] else { return nil }
        return Double(m * 128 + v) / 16383
    }

    /// The bytes of the controller, turned into events. Also called by the tests with the same bytes.
    /// the moment of the message that is being handled now (a fader has no time of its own in its event)
    var eventHost: Double?
    func handle(_ st: Int, _ d1: Int, _ d2: Int, host: Double) {
        eventHost = host; defer { eventHost = nil }
        let type = st & 0xF0, ch = st & 0x0F
        let emit: (MidiEvent) -> Void = { [weak self] e in self?.onEvent?(e) }
        if type == 0x90 || type == 0x80 {
            let down = type == 0x90 && d2 > 0
            if ch == 6 || ch == 7 {
                let deck = ch - 6
                padBase[deck] = UInt8(d1 & 0x70)
                emit(.pad(index: deck * 8 + (d1 & 0x07), down: down, shift: d1 & 0x08 != 0, host: host))
                return
            }
            if ch == 0 || ch == 3 {
                let sh = ch == 3
                switch d1 {
                case 0x00: emit(.button(.browserPress, down: down, shift: sh, host: host))
                case 0x01: emit(.button(.neural, down: down, shift: sh, host: host))
                default: break
                }
                return
            }
            guard let deck = [1: 0, 2: 1, 4: 0, 5: 1][ch] else { return }
            let sh = ch >= 4, L = deck == 0
            var c: Ctl? = nil
            switch d1 {
            case 0x04: c = L ? .shiftL : .shiftR
            case 0x05: c = L ? .syncL : .syncR
            case 0x06: c = L ? .cueL : .cueR
            case 0x07: c = L ? .playL : .playR
            case 0x08: c = L ? .jogTouchL : .jogTouchR
            case 0x0C: c = L ? .pflL : .pflR
            case 0x0D: c = L ? .load1 : .load2
            case 0x0F, 0x13: c = L ? .mode1L : .mode1R
            case 0x10, 0x14: c = L ? .mode2L : .mode2R
            case 0x11, 0x15: c = L ? .mode3L : .mode3R
            case 0x12, 0x16: c = L ? .mode4L : .mode4R
            default: break
            }
            if d1 >= 0x0F, d1 <= 0x16, down { padBase[deck] = UInt8((d1 - 0x0F) << 4); refreshPads() }
            if let c = c { emit(.button(c, down: down, shift: sh || d1 >= 0x13, host: host)) }
            return
        }
        guard type == 0xB0 else { return }
        if ch == 0 || ch == 3 {
            let sh = ch == 3
            switch d1 {
            case 0x00, 0x20: if let v = value14(0x1000 + d1, d1, d2) { emit(.value(.crossfader, v, shift: sh)) }
            case 0x03, 0x23: if let v = value14(0x1100 + d1, d1, d2) { emit(.value(.master, v, shift: sh)) }
            case 0x01: emit(.turn(.browser, Midi.ticks(d2), shift: sh))
            default: break
            }
            return
        }
        guard let deck = [1: 0, 2: 1, 4: 0, 5: 1][ch] else { return }
        let sh = ch >= 4, L = deck == 0
        let key = (deck + 1) << 8 | d1
        switch d1 {
        case 0x00, 0x20: if let v = value14(key, d1, d2) { emit(.value(L ? .volumeL : .volumeR, v, shift: sh)) }
        case 0x01, 0x21: if let v = value14(key, d1, d2) { emit(.value(L ? .filterL : .filterR, v, shift: sh)) }
        case 0x02, 0x22: if let v = value14(key, d1, d2) { emit(.value(L ? .lowL : .lowR, v, shift: sh)) }
        case 0x03, 0x23: if let v = value14(key, d1, d2) { emit(.value(L ? .midL : .midR, v, shift: sh)) }
        case 0x04, 0x24: if let v = value14(key, d1, d2) { emit(.value(L ? .highL : .highR, v, shift: sh)) }
        case 0x08, 0x28: if let v = value14(key, d1, d2) { emit(.value(L ? .tempoL : .tempoR, v, shift: sh)) }
        case 0x09: emit(.turn(L ? .jogRingL : .jogRingR, Midi.ticks(d2), shift: sh))
        case 0x0A: emit(.turn(L ? .jogTopL : .jogTopR, Midi.ticks(d2), shift: sh))
        default: break
        }
    }

    // MARK: lights (the pads are one colour: lit or dark; blinking is done by the caller's clock)

    private func send(_ b: [UInt8]) {
        var pl = MIDIPacketList()
        let p = MIDIPacketListInit(&pl)
        _ = MIDIPacketListAdd(&pl, 1024, p, 0, b.count, b)
        for i in 0..<MIDIGetNumberOfDestinations() {
            let d = MIDIGetDestination(i)
            if Midi.wanted(Midi.name(d)) { MIDISend(outPort, d, &pl) }
        }
    }
    /// A button pressed by the performance lights on the real controller while it is held; afterwards its state light is sent again.
    private func echoPress(_ st: Int, _ d1: Int, _ d2: Int) {
        let type = st & 0xF0, ch = st & 0x0F
        guard type == 0x90 || type == 0x80, ch != 6, ch != 7 else { return }
        let down = type == 0x90 && d2 > 0
        send([UInt8(0x90 | ch), UInt8(d1), down ? 0x7F : 0x00])
        if !down { let keep = lit; lit = [:]; for (c, on) in keep where on { setLight(c, true) } }
    }
    /// every mode of the pads gets the light, so it shows whatever mode the controller itself is in
    var allPadModes = false
    func setPad(_ index: Int, _ on: Bool) {
        guard index >= 0, index < 16, padLit[index] != on else { return }
        padLit[index] = on
        let deck = index / 8
        if allPadModes { for b in stride(from: 0, to: 0x80, by: 0x10) { send([UInt8(0x96 + deck), UInt8(b) + UInt8(index % 8), on ? 0x7F : 0x00]) }; return }
        send([UInt8(0x96 + deck), padBase[deck] + UInt8(index % 8), on ? 0x7F : 0x00])
    }
    func setLight(_ c: Ctl, _ on: Bool) {
        guard lit[c] != on else { return }
        lit[c] = on
        sendLight(c, on)
    }
    private func sendLight(_ c: Ctl, _ on: Bool) {
        let v: UInt8 = on ? 0x7F : 0x00
        switch c {
        case .playL: send([0x91, 0x07, v]); case .playR: send([0x92, 0x07, v])
        case .cueL: send([0x91, 0x06, v]); case .cueR: send([0x92, 0x06, v])
        case .syncL: send([0x91, 0x05, v]); case .syncR: send([0x92, 0x05, v])
        case .pflL: send([0x91, 0x0C, v]); case .pflR: send([0x92, 0x0C, v])
        case .neural: send([0x90, 0x01, v])
        default: break
        }
    }
    private func refreshPads() {
        for i in 0..<16 { let deck = i / 8; send([UInt8(0x96 + deck), padBase[deck] + UInt8(i % 8), padLit[i] ? 0x7F : 0x00]) }
    }
    func refreshLights() { refreshPads(); for (c, on) in lit { sendLight(c, on) } }
    func allOff() {
        for i in 0..<16 { padLit[i] = true; setPad(i, false) }
        for c in lit.keys { lit[c] = true; setLight(c, false) }
    }
}

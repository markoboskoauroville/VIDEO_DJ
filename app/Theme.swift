// Theme.swift: COPPER, the house look (MANTRA_MANIFEST modules/copper-design-language.md), and the small drawing helpers.
import AppKit

enum Theme {
    static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }
    static let bg = rgb(0x111113), bg2 = rgb(0x1d1d1f), panel = rgb(0x202022), panel2 = rgb(0x2b2b2e), line = rgb(0x333336)
    static let accent = rgb(0xe8a07a), accent2 = rgb(0xf2c0a2), text = rgb(0xece8e4), muted = rgb(0x9a9ca0), dim = rgb(0x6b6c70)
    static let ink = rgb(0x1a1210), warn = rgb(0xe6c35c), danger = rgb(0xff4a3a), led = rgb(0x58a6ff)
    /// the colours of the pads: 1 to 8, and again for 9 to 16
    static let angleHex: [UInt32] = [0x6fb3d9, 0x8fcf8a, 0xe6c35c, 0xc58be0, 0x5fd0c0, 0xf07ab8, 0x9aa7f0, 0xd9a66f]
    static func angle(_ i: Int) -> NSColor { rgb(angleHex[((i % 8) + 8) % 8]) }
    /// the colour of a block on the timeline: the pad's colour, a little into the dark
    static func block(_ i: Int) -> NSColor { angle(i).blended(withFraction: 0.22, of: rgb(0x111111)) ?? angle(i) }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { NSFont.systemFont(ofSize: size, weight: weight) }
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont { NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) }
}

extension String {
    func attr(_ font: NSFont, _ color: NSColor) -> NSAttributedString { NSAttributedString(string: self, attributes: [.font: font, .foregroundColor: color]) }
    /// draws with the BASELINE at y (flipped views), left edge at x
    func draw(x: CGFloat, baseline y: CGFloat, _ font: NSFont, _ color: NSColor, align: NSTextAlignment = .left, maxWidth: CGFloat = 0) {
        var s: NSString = self as NSString
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        var w = s.size(withAttributes: a).width
        if maxWidth > 0, w > maxWidth {
            var t = self
            while t.count > 1, ((t + "…") as NSString).size(withAttributes: a).width > maxWidth { t.removeLast() }
            s = (t + "…") as NSString; w = s.size(withAttributes: a).width
        }
        let px = align == .center ? x - w / 2 : (align == .right ? x - w : x)
        s.draw(at: NSPoint(x: px, y: y - font.ascender), withAttributes: a)
    }
    func width(_ font: NSFont) -> CGFloat { (self as NSString).size(withAttributes: [.font: font]).width }
}

func fill(_ r: NSRect, _ c: NSColor, radius: CGFloat = 0) {
    c.setFill()
    if radius > 0 { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill() } else { r.fill() }
}
func stroke(_ r: NSRect, _ c: NSColor, width: CGFloat = 1, radius: CGFloat = 0, dash: [CGFloat]? = nil) {
    c.setStroke()
    let p = NSBezierPath(roundedRect: r.insetBy(dx: width / 2, dy: width / 2), xRadius: radius, yRadius: radius)
    p.lineWidth = width
    if let d = dash { p.setLineDash(d, count: d.count, phase: 0) }
    p.stroke()
}
func timeText(_ t: Double) -> String { let s = Int(max(0, t)); return "\(s / 60):" + String(format: "%02d", s % 60) }

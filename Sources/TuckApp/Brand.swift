import AppKit
import SwiftUI
import TuckCore

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { a in
            a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
    }
}

/// The Tuck palette: plum and persimmon, from the design canvas.
enum Brand {
    static let persimmon = Color(nsColor: NSColor(hex: 0xC93C1A))
    static let persimmonBright = Color(nsColor: NSColor(hex: 0xF2542D))
    static let plum = Color(nsColor: NSColor(hex: 0x2B1840))
    static let window = Color(nsColor: .dynamic(light: 0xFFFFFF, dark: 0x1C1A21))
    static let surface = Color(nsColor: .dynamic(light: 0xF6F5F8, dark: 0x26232C))
    static let sidebar = Color(nsColor: .dynamic(light: 0xF3F1F6, dark: 0x232029))
    static let ink = Color(nsColor: .dynamic(light: 0x17141C, dark: 0xF2F0F5))
    static let muted = Color(nsColor: .dynamic(light: 0x5E5869, dark: 0xA8A1B4))
    static let line = Color(nsColor: .dynamic(light: 0xE6E2EC, dark: 0x33303A))
    static let badge = Color(nsColor: .dynamic(light: 0xE9E3F5, dark: 0x352C45))
    static let badgeInk = Color(nsColor: .dynamic(light: 0x4B3A6E, dark: 0xD8CCF0))
    static let highlight = Color(nsColor: .dynamic(light: 0xFFD9CC, dark: 0x6B2E20))
    static let secretBadge = Color(nsColor: .dynamic(light: 0xFFE3DA, dark: 0x4A2219))
    static let secretInk = Color(nsColor: .dynamic(light: 0x8F2A11, dark: 0xFFB39C))
    static let onAccentMuted = Color(nsColor: NSColor(hex: 0xFFE3DA))
    static let navSelected = Color(nsColor: .dynamic(light: 0xE4DEED, dark: 0x3A3346))

    static func color(for category: StorageCategory) -> Color {
        switch category {
        case .text: return Color(nsColor: NSColor(hex: 0x6E58A0))
        case .links: return Color(nsColor: NSColor(hex: 0x2F6FDB))
        case .images: return persimmon
        case .files: return Color(nsColor: NSColor(hex: 0x3E8A5C))
        case .secure: return Color(nsColor: NSColor(hex: 0xD99A1E))
        }
    }

    static func symbol(for kind: ClipKind) -> String {
        switch kind {
        case .text: return "text.alignleft"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .url: return "link"
        case .color: return "paintpalette"
        case .image: return "photo"
        case .file: return "doc"
        case .secret: return "lock.fill"
        }
    }

    /// The menu bar glyph: a card dropping into a pocket. A template image,
    /// so macOS tints it for light, dark and highlighted menu bars.
    static func menuBarGlyph(paused: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let card = NSBezierPath(roundedRect: NSRect(x: 5.2, y: 1.8, width: 8.6, height: 9), xRadius: 1.6, yRadius: 1.6)
            var t = AffineTransform(translationByX: 9.5, byY: 6)
            t.rotate(byDegrees: 6)
            t.translate(x: -9.5, y: -6)
            card.transform(using: t)
            card.lineWidth = 1.5
            NSColor.black.setStroke()
            card.stroke()
            let pocket = NSBezierPath()
            pocket.move(to: NSPoint(x: 2.2, y: 8.6))
            pocket.curve(to: NSPoint(x: 15.8, y: 8.6), controlPoint1: NSPoint(x: 6.7, y: 9.95), controlPoint2: NSPoint(x: 11.3, y: 9.95))
            pocket.line(to: NSPoint(x: 15.2, y: 14.4))
            pocket.curve(to: NSPoint(x: 13.4, y: 16), controlPoint1: NSPoint(x: 15.07, y: 15.47), controlPoint2: NSPoint(x: 14.47, y: 16))
            pocket.line(to: NSPoint(x: 4.6, y: 16))
            pocket.curve(to: NSPoint(x: 2.8, y: 14.4), controlPoint1: NSPoint(x: 3.53, y: 16), controlPoint2: NSPoint(x: 2.93, y: 15.47))
            pocket.close()
            NSColor.black.withAlphaComponent(paused ? 0.35 : 1).setFill()
            pocket.fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// A clip title with the search match highlighted.
func highlighted(_ text: String, terms: [String], selected: Bool) -> AttributedString {
    var s = AttributedString(text)
    guard let r = Highlight.range(of: terms, in: text),
          let lo = AttributedString.Index(r.lowerBound, within: s),
          let hi = AttributedString.Index(r.upperBound, within: s) else { return s }
    s[lo..<hi].backgroundColor = selected ? Color.white.opacity(0.28) : Brand.highlight
    return s
}

extension Color {
    /// Parses #RGB, #RRGGBB and #RRGGBBAA.
    init?(cssHex: String) {
        var h = cssHex.trimmingCharacters(in: .whitespaces)
        guard h.hasPrefix("#") else { return nil }
        h.removeFirst()
        if h.count == 3 || h.count == 4 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        let hasAlpha = h.count == 8
        let r = Double((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = Double((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = Double((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? Double(v & 0xFF) / 255 : 1
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

func relativeTime(_ date: Date) -> String {
    let s = -date.timeIntervalSinceNow
    if s < 60 { return "now" }
    if s < 3600 { return "\(Int(s / 60))m" }
    if s < 86400 { return "\(Int(s / 3600))h" }
    return "\(Int(s / 86400))d"
}

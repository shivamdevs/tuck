// Draws the Tuck app icon (plum squircle, two cards, persimmon pocket) and
// writes an .icns. Usage: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func draw(size: Int) -> Data {
    let s = CGFloat(size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Work in the 1024-unit design space, y down like the SVG.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: s / 1024, y: -s / 1024)
    // macOS icon grid: 824 body inset in a 1024 canvas.
    ctx.translateBy(x: 100, y: 100)
    ctx.scaleBy(x: 824 / 1024, y: 824 / 1024)

    let body = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024), cornerWidth: 228, cornerHeight: 228, transform: nil)
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    let grad = CGGradient(colorsSpace: nil, colors: [color(0x34204D), color(0x170D24)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 1024), options: [])

    func card(_ r: CGRect, deg: CGFloat, fill: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: 512, y: 520)
        ctx.rotate(by: deg * .pi / 180)
        ctx.translateBy(x: -512, y: -520)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 44, cornerHeight: 44, transform: nil))
        ctx.setFillColor(fill)
        ctx.fillPath()
        ctx.restoreGState()
    }
    func bar(_ r: CGRect, deg: CGFloat, fill: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: 512, y: 520)
        ctx.rotate(by: deg * .pi / 180)
        ctx.translateBy(x: -512, y: -520)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil))
        ctx.setFillColor(fill)
        ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 40, color: color(0x000000, 0.35))
    card(CGRect(x: 262, y: 214, width: 420, height: 470), deg: -9, fill: color(0xBFB2DA))
    card(CGRect(x: 318, y: 182, width: 420, height: 500), deg: 6, fill: color(0xF7F4FB))
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    bar(CGRect(x: 372, y: 250, width: 230, height: 30), deg: 6, fill: color(0xF2542D))
    bar(CGRect(x: 372, y: 312, width: 300, height: 22), deg: 6, fill: color(0xCFC6E2))
    bar(CGRect(x: 372, y: 360, width: 250, height: 22), deg: 6, fill: color(0xCFC6E2))

    let pocket = CGMutablePath()
    pocket.move(to: CGPoint(x: 196, y: 470))
    pocket.addQuadCurve(to: CGPoint(x: 828, y: 470), control: CGPoint(x: 512, y: 560))
    pocket.addLine(to: CGPoint(x: 800, y: 760))
    pocket.addQuadCurve(to: CGPoint(x: 726, y: 836), control: CGPoint(x: 796, y: 830))
    pocket.addLine(to: CGPoint(x: 298, y: 836))
    pocket.addQuadCurve(to: CGPoint(x: 224, y: 760), control: CGPoint(x: 228, y: 830))
    pocket.closeSubpath()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0x000000, 0.3))
    ctx.addPath(pocket)
    ctx.setFillColor(color(0xF2542D))
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    let lip = CGMutablePath()
    lip.move(to: CGPoint(x: 196, y: 470))
    lip.addQuadCurve(to: CGPoint(x: 828, y: 470), control: CGPoint(x: 512, y: 560))
    ctx.addPath(lip)
    ctx.setStrokeColor(color(0xFFB39C))
    ctx.setLineWidth(14)
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources/AppIcon.icns")
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Tuck-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try draw(size: base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try draw(size: base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try p.run()
p.waitUntilExit()
try? FileManager.default.removeItem(at: set)
if p.terminationStatus != 0 { exit(1) }
try draw(size: 1024).write(to: out.deletingPathExtension().appendingPathExtension("png"))
print("wrote \(out.path)")

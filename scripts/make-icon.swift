// Renders the DroidMirror app icon to a 1024px PNG: swift scripts/make-icon.swift out.png
// Light grey tile, a tall phone with a flowing green wallpaper and an Android robot head on the screen.
// The Android robot is reproduced from work created and shared by Google (CC BY 3.0).
import AppKit

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func grad(_ colors: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
}
func rr(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// --- Tile: soft light grey, like aluminium
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = rr(tile, 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 26, color: rgb(0x000000, 0.35))
ctx.addPath(tilePath); ctx.setFillColor(rgb(0xD9DCE0)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
ctx.drawLinearGradient(grad([rgb(0xEEF0F2), rgb(0xC9CDD2)]),
                       start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
ctx.restoreGState()

// --- Phone: tall, thin bezel
let phone = CGRect(x: 512 - 158, y: 512 - 330, width: 316, height: 660)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: rgb(0x000000, 0.38))
ctx.addPath(rr(phone, 70)); ctx.setFillColor(rgb(0x0B0D10)); ctx.fillPath()
ctx.restoreGState()
// frame highlight
ctx.addPath(rr(phone.insetBy(dx: 2.5, dy: 2.5), 67))
ctx.setStrokeColor(rgb(0x6B7280, 0.9)); ctx.setLineWidth(5); ctx.strokePath()

let screen = phone.insetBy(dx: 16, dy: 16)
ctx.saveGState()
ctx.addPath(rr(screen, 54)); ctx.clip()

// wallpaper base
ctx.drawLinearGradient(grad([rgb(0xE9FBEF), rgb(0x9BE7C0), rgb(0x2BB59A)], [0, 0.45, 1]),
                       start: CGPoint(x: screen.minX, y: screen.maxY), end: CGPoint(x: screen.maxX, y: screen.minY),
                       options: [])
// flowing ribbons
func ribbon(_ y0: CGFloat, _ amp: CGFloat, _ thick: CGFloat, _ c1: CGColor, _ c2: CGColor) {
    let p = CGMutablePath()
    let x0 = screen.minX - 40, x1 = screen.maxX + 40
    p.move(to: CGPoint(x: x0, y: y0))
    p.addCurve(to: CGPoint(x: x1, y: y0 + amp * 0.6),
               control1: CGPoint(x: x0 + 140, y: y0 + amp), control2: CGPoint(x: x1 - 120, y: y0 - amp))
    p.addLine(to: CGPoint(x: x1, y: y0 + amp * 0.6 - thick))
    p.addCurve(to: CGPoint(x: x0, y: y0 - thick),
               control1: CGPoint(x: x1 - 120, y: y0 - amp - thick), control2: CGPoint(x: x0 + 140, y: y0 + amp - thick))
    p.closeSubpath()
    ctx.saveGState()
    ctx.addPath(p); ctx.clip()
    ctx.drawLinearGradient(grad([c1, c2]), start: CGPoint(x: x0, y: y0), end: CGPoint(x: x1, y: y0), options: [])
    ctx.restoreGState()
}
ribbon(screen.maxY - 40, 120, 170, rgb(0xC6F7D8, 0.9), rgb(0x5FD69B, 0.7))
ribbon(screen.midY + 30, -140, 210, rgb(0x34C77F, 0.85), rgb(0x0F9F8A, 0.8))
ribbon(screen.minY + 150, 110, 220, rgb(0x0E8C7A, 0.9), rgb(0x1D5FAE, 0.75))

// soft white disc behind the robot so it pops
let c = CGPoint(x: screen.midX, y: screen.midY + 10)
ctx.drawRadialGradient(grad([rgb(0xFFFFFF, 0.8), rgb(0xFFFFFF, 0.45), rgb(0xFFFFFF, 0)], [0, 0.5, 1]),
                       startCenter: c, startRadius: 0, endCenter: c, endRadius: 135, options: [])

// --- Android robot head (CC BY 3.0, Google)
let green = rgb(0x3DDC84)
let r: CGFloat = 92                               // head radius
let headBase = CGPoint(x: c.x, y: c.y - 38)       // flat edge of the dome
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: rgb(0x0B5D3B, 0.35))
let head = CGMutablePath()
head.move(to: CGPoint(x: headBase.x - r, y: headBase.y))
head.addArc(center: headBase, radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
head.closeSubpath()
ctx.addPath(head); ctx.setFillColor(green); ctx.fillPath()
// antennae
ctx.setStrokeColor(green); ctx.setLineWidth(12); ctx.setLineCap(.round)
for side: CGFloat in [-1, 1] {
    let a = CGFloat.pi / 2 - side * 0.52
    let start = CGPoint(x: headBase.x + cos(a) * (r - 14), y: headBase.y + sin(a) * (r - 14))
    let end = CGPoint(x: headBase.x + cos(a) * (r + 30), y: headBase.y + sin(a) * (r + 30))
    ctx.move(to: start); ctx.addLine(to: end); ctx.strokePath()
}
ctx.restoreGState()
// eyes
ctx.setFillColor(rgb(0xFFFFFF))
for side: CGFloat in [-1, 1] {
    ctx.fillEllipse(in: CGRect(x: headBase.x + side * 38 - 10, y: headBase.y + 36, width: 20, height: 20))
}

// glass sheen
ctx.drawLinearGradient(grad([rgb(0xFFFFFF, 0.22), rgb(0xFFFFFF, 0)]),
                       start: CGPoint(x: screen.minX, y: screen.maxY), end: CGPoint(x: screen.midX, y: screen.midY),
                       options: [])
ctx.restoreGState()

// camera punch-hole
ctx.setFillColor(rgb(0x0B0D10))
ctx.fillEllipse(in: CGRect(x: phone.midX - 12, y: phone.maxY - 58, width: 24, height: 24))

// tile edge
ctx.addPath(rr(tile.insetBy(dx: 1.5, dy: 1.5), 185))
ctx.setStrokeColor(rgb(0xFFFFFF, 0.5)); ctx.setLineWidth(3); ctx.strokePath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

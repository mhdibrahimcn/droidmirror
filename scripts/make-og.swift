// Renders the 1200x630 social preview: swift scripts/make-og.swift icon-1024.png out.png
import AppKit
let W = 1200, H = 630
let img = NSImage(size: NSSize(width: W, height: H))
img.lockFocus()
NSColor(srgbRed: 0.957, green: 0.961, blue: 0.969, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: W, height: H).fill()
let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
icon.draw(in: NSRect(x: 70, y: 135, width: 360, height: 360))
let ink = NSColor(srgbRed: 0.055, green: 0.067, blue: 0.086, alpha: 1)
let muted = NSColor(srgbRed: 0.357, green: 0.392, blue: 0.439, alpha: 1)
func draw(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ y: CGFloat) {
    let p = NSMutableParagraphStyle(); p.lineSpacing = 2
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                               .foregroundColor: color, .paragraphStyle: p])
        .draw(in: NSRect(x: 480, y: y, width: 680, height: 260))
}
draw("Your Android phone,\non your Mac.", 64, .bold, ink, 250)
draw("DroidMirror: free, open-source Android screen\nmirroring and control for macOS. Wi-Fi or USB.", 26, .regular, muted, 80)
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
let out = NSBitmapImageRep(cgImage: rep.cgImage!)
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))

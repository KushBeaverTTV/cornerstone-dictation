// Draws the app icon: swift icon.swift out.png
import AppKit

let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
ctx.addPath(shape); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.saveGState(); ctx.addPath(shape); ctx.clip()
let space = CGColorSpaceCreateDeviceRGB()
let back = CGGradient(colorsSpace: space, colors: [NSColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 1).cgColor, NSColor(red: 0.04, green: 0.04, blue: 0.06, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(back, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()
let heights: [Double] = [150, 290, 440, 250, 380, 200, 110]
let width = 58.0, gap = 34.0
var x = 512 - (Double(heights.count) * width + Double(heights.count - 1) * gap) / 2
let bar = CGGradient(colorsSpace: space, colors: [NSColor(red: 1.0, green: 0.86, blue: 0.35, alpha: 1).cgColor, NSColor(red: 0.98, green: 0.62, blue: 0.10, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
for h in heights {
    let r = CGRect(x: x, y: 512 - h / 2, width: width, height: h)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil)); ctx.clip()
    ctx.drawLinearGradient(bar, start: CGPoint(x: x, y: r.maxY), end: CGPoint(x: x, y: r.minY), options: [])
    ctx.restoreGState()
    x += width + gap
}
image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

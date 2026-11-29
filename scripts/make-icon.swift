// Renders the Hub app icon: a window with a sidebar of app tiles, one of them selected.
// Usage: swift scripts/make-icon.swift <output.png>  (1024×1024)
import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
) else { fatalError("bitmap") }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

// Apple's macOS icon grid: 824pt body centred on a 1024pt canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = rounded(body, 185)

ctx.saveGState()
let shadow = NSShadow()
shadow.shadowColor = .black.withAlphaComponent(0.35)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
shadow.set()
rgb(0x3B2A9E).setFill()
bodyPath.fill()
ctx.restoreGState()

ctx.saveGState()
bodyPath.addClip()
NSGradient(colors: [rgb(0x6D5BFF), rgb(0x4A2FC9), rgb(0x2A1A7A)])!.draw(in: body, angle: -70)
NSGradient(colors: [.white.withAlphaComponent(0.18), .white.withAlphaComponent(0)])!
    .draw(in: CGRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
ctx.restoreGState()

let window = CGRect(x: 220, y: 270, width: 584, height: 484)
ctx.saveGState()
let windowShadow = NSShadow()
windowShadow.shadowColor = .black.withAlphaComponent(0.3)
windowShadow.shadowOffset = NSSize(width: 0, height: -10)
windowShadow.shadowBlurRadius = 30
windowShadow.set()
rgb(0xFFFFFF, 0.96).setFill()
rounded(window, 56).fill()
ctx.restoreGState()

let sidebar = CGRect(x: window.minX, y: window.minY, width: 150, height: window.height)
ctx.saveGState()
rounded(window, 56).addClip()
rgb(0xE6E2FF).setFill()
sidebar.fill()
ctx.restoreGState()

let tile: CGFloat = 78
let tileX = sidebar.midX - tile / 2
let tileTops: [CGFloat] = [window.maxY - 70, window.maxY - 70 - 112, window.maxY - 70 - 224]
for (index, top) in tileTops.enumerated() {
    let rect = CGRect(x: tileX, y: top - tile, width: tile, height: tile)
    if index == 1 {
        rgb(0xFF8A3D).setFill()
    } else {
        rgb(0x7A6BE0, 0.55).setFill()
    }
    rounded(rect, 22).fill()
}
// Selection marker beside the active tile, like the sidebar highlight in the app.
rgb(0xFF8A3D).setFill()
rounded(CGRect(x: window.minX + 10, y: tileTops[1] - tile + 14, width: 12, height: tile - 28), 6).fill()

let contentX = sidebar.maxX + 48
let contentWidth = window.maxX - contentX - 48
rgb(0x4A2FC9, 0.85).setFill()
rounded(CGRect(x: contentX, y: window.maxY - 118, width: contentWidth * 0.62, height: 40), 20).fill()
for (row, fraction) in [1.0, 0.85, 0.92, 0.7].enumerated() {
    rgb(0x4A2FC9, 0.22).setFill()
    rounded(CGRect(x: contentX, y: window.maxY - 190 - CGFloat(row) * 64, width: contentWidth * fraction, height: 28), 14).fill()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))

// Draws the app icon. Usage: swift scripts/icon.swift <output.iconset or file.png> [bubble|pill]
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }

// Everything is drawn on a 1024-point canvas with y going down. The tile follows Apple's icon grid.
func tile(_ top: Int, _ bottom: Int) {
    let shape = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    shape.addClip()
    NSGradient(starting: color(top), ending: color(bottom))!.draw(in: shape, angle: 90)
}

func bubble() {
    tile(0x8FA6FF, 0x6A7FF0)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 222, y: 270, width: 580, height: 430), xRadius: 200, yRadius: 200).fill()
    let tail = NSBezierPath()
    tail.move(to: point(318, 600))
    tail.curve(to: point(270, 806), controlPoint1: point(326, 700), controlPoint2: point(312, 766))
    tail.curve(to: point(500, 680), controlPoint1: point(370, 800), controlPoint2: point(460, 756))
    tail.close()
    tail.fill()
    color(0x2B3470).set()
    for x in [402, 622] as [CGFloat] {
        let eye = NSBezierPath()
        eye.move(to: point(x - 52, 462))
        eye.curve(to: point(x + 52, 462), controlPoint1: point(x - 34, 512), controlPoint2: point(x + 34, 512))
        eye.lineWidth = 30
        eye.lineCapStyle = .round
        eye.stroke()
    }
    NSBezierPath(ovalIn: NSRect(x: 490, y: 552, width: 44, height: 52)).fill()
}

func pill() {
    tile(0xFFC48A, 0xF0764F)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x7A2410, 0.45)
    shadow.shadowBlurRadius = 50
    shadow.shadowOffset = NSSize(width: 0, height: -24)
    shadow.set()
    color(0x17130F).setFill()
    NSBezierPath(roundedRect: NSRect(x: 190, y: 374, width: 644, height: 276), xRadius: 138, yRadius: 138).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.setFill()
    for (i, height) in ([56, 104, 150, 176, 122, 84, 56] as [CGFloat]).enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 495 + CGFloat(i - 3) * 68, y: 512 - height / 2, width: 34, height: height), xRadius: 17, yRadius: 17).fill()
    }
}

let out = CommandLine.arguments[1]
let draw = CommandLine.arguments.dropFirst(2).first == "pill" ? pill : bubble

func write(_ pixels: Int, to path: String) throws {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)
    draw()
    try image.representation(using: .png, properties: [:])!.write(to: URL(filePath: path))
}

if out.hasSuffix(".png") { try write(512, to: out) } else {
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        try write(points, to: "\(out)/icon_\(points)x\(points).png")
        try write(points * 2, to: "\(out)/icon_\(points)x\(points)@2x.png")
    }
}

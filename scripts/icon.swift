// Draws the app icon. Usage: swift scripts/icon.swift <output.iconset>
import AppKit
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let s = CGFloat(points * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let tile = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1).setFill()
    NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18).fill()
    NSColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1).setFill()
    for (i, h) in [0.12, 0.26, 0.42, 0.26, 0.12].enumerated() {
        let w = s * 0.06, x = s * 0.5 + CGFloat(i - 2) * s * 0.115 - w / 2
        NSBezierPath(roundedRect: NSRect(x: x, y: s * (0.5 - h / 2), width: w, height: s * h), xRadius: w / 2, yRadius: w / 2).fill()
    }
    try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(out)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}

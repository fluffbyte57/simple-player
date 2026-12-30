// Draws the app icon: a play triangle on a dark tile. Usage: swift icon.swift <folder.iconset>
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for (size, names) in [(16, ["16x16"]), (32, ["16x16@2x", "32x32"]), (64, ["32x32@2x"]), (128, ["128x128"]), (256, ["128x128@2x", "256x256"]), (512, ["256x256@2x", "512x512"]), (1024, ["512x512@2x"])] {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let s = CGFloat(size)
    NSColor(srgbRed: 0.137, green: 0.153, blue: 0.18, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18).fill()
    NSColor(srgbRed: 0.93, green: 0.7, blue: 0.3, alpha: 1).setFill()
    let play = NSBezierPath()
    play.move(to: NSPoint(x: s * 0.4, y: s * 0.3)); play.line(to: NSPoint(x: s * 0.4, y: s * 0.7)); play.line(to: NSPoint(x: s * 0.72, y: s * 0.5)); play.close(); play.fill()
    NSGraphicsContext.current?.flushGraphics()
    for n in names { try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(n).png")) }
}

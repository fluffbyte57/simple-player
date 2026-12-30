// Draws the iPhone icons: a play triangle on a dark tile. Usage: swift icon.swift <App.app>
import AppKit

for (name, size) in [("AppIcon60x60@2x.png", 120), ("AppIcon60x60@3x.png", 180), ("AppIcon76x76@2x~ipad.png", 152)] {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let s = CGFloat(size)
    c.setFillColor(CGColor(srgbRed: 0.137, green: 0.153, blue: 0.18, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
    c.setFillColor(CGColor(srgbRed: 0.93, green: 0.7, blue: 0.3, alpha: 1))
    c.move(to: CGPoint(x: s * 0.36, y: s * 0.26)); c.addLine(to: CGPoint(x: s * 0.36, y: s * 0.74)); c.addLine(to: CGPoint(x: s * 0.77, y: s * 0.5)); c.closePath(); c.fillPath()
    try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
}

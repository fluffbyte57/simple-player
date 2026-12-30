// Draws the iPhone icon: a play triangle on a dark tile. Usage: swift icon.swift <icon.png>
import AppKit

let s: CGFloat = 1024, space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let tile = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.22, green: 0.245, blue: 0.29, alpha: 1), CGColor(srgbRed: 0.09, green: 0.1, blue: 0.12, alpha: 1)] as CFArray, locations: [0, 1])!
c.drawLinearGradient(tile, start: CGPoint(x: 0, y: s), end: .zero, options: [])
let play = CGMutablePath()
play.move(to: CGPoint(x: s * 0.36, y: s * 0.26)); play.addLine(to: CGPoint(x: s * 0.36, y: s * 0.74)); play.addLine(to: CGPoint(x: s * 0.77, y: s * 0.5)); play.closeSubpath()
c.setLineJoin(.round); c.setLineWidth(s * 0.05)
c.setFillColor(CGColor(srgbRed: 0.95, green: 0.71, blue: 0.3, alpha: 1)); c.setStrokeColor(CGColor(srgbRed: 0.95, green: 0.71, blue: 0.3, alpha: 1))
c.addPath(play); c.drawPath(using: .fillStroke)
try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
typealias PlatformColor = NSColor
extension Image { init(picture: PlatformImage) { self.init(nsImage: picture) } }
extension Color { init(platform: PlatformColor) { self.init(nsColor: platform) } }
extension NSImage { var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) } }
extension Color { init(_ c: Int) { self.init(nsColor: HeadModel.color(c)) } }
#else
import UIKit
typealias PlatformImage = UIImage
typealias PlatformColor = UIColor
extension Image { init(picture: PlatformImage) { self.init(uiImage: picture) } }
extension Color { init(platform: PlatformColor) { self.init(uiColor: platform) } }
extension Color { init(_ c: Int) { self.init(uiColor: HeadModel.color(c)) } }
#endif

extension Color { static let accent = Color(red: 0.93, green: 0.7, blue: 0.3) }

extension URL {
    // The same file can be reached through /var and /private/var on an iPhone; always use one of them
    var plain: URL { path.hasPrefix("/private/var/") ? URL(fileURLWithPath: String(path.dropFirst(8))) : standardizedFileURL }
}

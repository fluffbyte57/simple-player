import SwiftUI

// Liquid Glass on iOS 26 and macOS 26, and a plain frosted look on older versions.
extension View {
    @ViewBuilder func glass(_ shape: some Shape = Capsule(), tint: Color? = nil) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) { glassEffect(.regular.tint(tint).interactive(), in: shape) } else { background(.ultraThinMaterial, in: shape) }
    }
    // Neighbouring glass is drawn together, which is quicker and lets it flow into each other
    @ViewBuilder func glassGroup(_ spacing: CGFloat = 12) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) { GlassEffectContainer(spacing: spacing) { self } } else { self }
    }
}

struct GlassButton: View {
    let icon: String
    let name: String
    var size: CGFloat = 20
    var room: CGFloat = 50
    var color: Color = .primary
    var tint: Color?
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundColor(color).frame(width: room, height: room).contentShape(Circle()) }
            .buttonStyle(.plain).glass(Circle(), tint: tint).help(name).accessibilityLabel(name)
    }
}

// The cover's own colours behind the player. Glass needs something to shine through.
struct CoverGlow: View {
    @EnvironmentObject var player: Player
    var body: some View {
        let p = Palette.of(player.current?.id ?? "", player.cover), known = player.cover != nil
        ZStack {
            Color(0x17191D)
            if known {
                LinearGradient(colors: [Color(platform: p.main).opacity(0.75), Color(platform: p.deep), Color(0x17191D)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color(platform: p.light).opacity(0.35), .clear], center: UnitPoint(x: 0.85, y: 0.72), startRadius: 0, endRadius: 330)
            }
        }.ignoresSafeArea().animation(.easeInOut(duration: 0.6), value: player.cover)
    }
}

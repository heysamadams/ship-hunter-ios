import SwiftUI

enum SH {
    static let blue = Color(red: 0.039, green: 0.424, blue: 1.0)
    static let blueNight = Color(red: 0.302, green: 0.659, blue: 1.0)
    static let magenta = Color(red: 1, green: 0, blue: 1)
    static let orange = Color(red: 0.91, green: 0.45, blue: 0.13)
    static let green = Color(red: 0.204, green: 0.78, blue: 0.349)
    static let tileDay = Color(red: 0.965, green: 0.961, blue: 0.949)      // #F6F5F2
    static let trueBadge = Color(red: 0.043, green: 0.145, blue: 0.271)  // #0B2545
    static let magBadge = Color(red: 0.761, green: 0.255, blue: 0.047)   // #C2410C
    static let magTextNight = Color(red: 1, green: 0.604, blue: 0.361)  // #FF9A5C, magnetic values at night
    static let magTileDay = Color(red: 0.984, green: 0.937, blue: 0.902)   // #FBEFE6
    static let ais = Color(hex: Source.ais.hex)      // blue = our receiver
    static let cell = Color(hex: Source.cell.hex)    // green = internet
    /// Buttons that erase something, and their lettering, which is lighter at night.
    static let red = Color(hex: "#E5484D")
    static func redText(_ dark: Bool) -> Color { dark ? Color(hex: "#FF6B6E") : red }
}

/// Round/rounded glass-like map button with an enlarged touch area.
struct MapButton<Label: View>: View {
    var active = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            label()
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(active ? (scheme == .dark ? SH.blueNight : SH.blue) : .primary)
                .frame(width: 52, height: 52)
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
    }
}

/// The look of the buttons along gPad's top: one height, glass, coloured while they're on or ask for a second tap.
struct PadButtonFace: ViewModifier {
    let color: Color
    var width: CGFloat?
    var tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content.font(.system(size: 18, weight: .bold)).foregroundStyle(color)
            .frame(width: width, height: 54)
            .modifier(PillBody(shape: shape, tint: tint, isButton: true))
            .contentShape(shape)
    }
}

/// Two or more choices side by side, as tall as the buttons along gPad's top. Apple's own is too low to read from an arm's length away.
struct PadSwitch: View {
    let choices: [(name: String, width: CGFloat)]
    let picked: Int
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices.indices, id: \.self) { i in
                Button { pick(i) } label: { PadSwitchLabel(name: choices[i].name, width: choices[i].width, raised: i == picked) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(i == picked ? .isSelected : [])
            }
        }
        .modifier(PadSwitchBack())
    }
}

/// One choice of a switch in gPad. The picked one is raised.
struct PadSwitchLabel: View {
    let name: String
    let width: CGFloat
    let raised: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let label = Text(name).font(.system(size: 18, weight: .bold))
            .foregroundStyle(scheme == .dark ? .white : Color(hex: "#0B2545"))
            .frame(width: width, height: 46)
        ZStack {
            if raised { label.modifier(PillBody(shape: shape, isButton: true)) } else { label }
        }
        .contentShape(shape)
    }
}

struct PadSwitchBack: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(4)
            .background(Color.gray.opacity(0.24), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension View {
    func liquidGlass(_ r: CGFloat) -> some View { modifier(LiquidGlass(radius: r)) }
}

extension Color {
    init(hex: String) { self.init(uiColor: UIColor(hex: hex)) }
}

/// The prototype's "Liquid Glass" map controls: light blur, a clear 160° white gradient,
/// bright top rim, darker hairline edge, soft inner glow and a wide soft shadow. Night has its own values.
struct LiquidGlass: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            // Apple's own Liquid Glass: real refraction, specular edge, and a shimmer when touched.
            return AnyView(content
                .glassEffect(.regular.interactive(), in: shape)
                .contentShape(shape))
        }
        return AnyView(content
            .background { LiquidGlassFill(shape: shape) }
            .contentShape(shape))
    }
}

struct SourceChip: View {
    let source: Source
    var body: some View {
        Text(source == .ais ? "AIS" : "CELL")
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(source == .ais ? SH.ais : SH.cell, in: Capsule())
    }
}

/// Round type-colour badge with a white course arrow (or an anchor when stopped), like the prototype.
struct ShipBadge: View {
    let ship: Ship
    var size: CGFloat = 34
    @Environment(AppStore.self) private var store

    var body: some View {
        let r = ship.report
        let moving = (r?.sog ?? 0) >= 0.5 && r?.cog != nil
        ZStack {
            Circle().fill(Color(uiColor: UIColor(hex: ship.type.hex)))
            Image(uiImage: glyph(moving: moving))
                .resizable()
                .frame(width: size, height: size)
                .rotationEffect(.degrees(moving ? (r?.cog ?? 0) - store.mapBearing : 0))
        }
        .frame(width: size, height: size)
        .opacity(ship.isOld ? 0.45 : 1)
    }

    private func glyph(moving: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { _ in
            MapImages.drawGlyph(in: CGRect(x: 0, y: 0, width: 40, height: 40), moving: moving, color: .white)
        }
    }
}

/// The Liquid Glass layers (shared by map controls and the ship panel), for any insettable shape.
struct LiquidGlassFill<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let d = scheme == .dark
        let stops: [Gradient.Stop] = d
            ? [.init(color: .white.opacity(0.16), location: 0), .init(color: Color(red: 40/255, green: 40/255, blue: 46/255).opacity(0.30), location: 0.42), .init(color: .white.opacity(0.08), location: 1)]
            : [.init(color: .white.opacity(0.62), location: 0), .init(color: .white.opacity(0.22), location: 0.42), .init(color: .white.opacity(0.34), location: 1)]
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(LinearGradient(stops: stops, startPoint: UnitPoint(x: 0.32, y: 0), endPoint: UnitPoint(x: 0.68, y: 1)))
            // inner glow
            shape.strokeBorder(Color.white.opacity(d ? 0.06 : 0.35), lineWidth: 10).blur(radius: 7).clipShape(shape)
            // specular rim: bright at the top, fainter at the bottom
            shape.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(d ? 0.38 : 0.95), location: 0),
                .init(color: .white.opacity(0), location: 0.3),
                .init(color: .white.opacity(0), location: 0.75),
                .init(color: .white.opacity(d ? 0.12 : 0.5), location: 1)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            // darkened edge
            shape.strokeBorder(Color.black.opacity(d ? 0.55 : 0.2), lineWidth: 0.75)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(d ? 0.4 : 0.14), radius: 12, y: 8)
        .shadow(color: .black.opacity(d ? 0 : 0.08), radius: 1.5, y: 1)
    }
}

import SwiftUI

/// Sizes shared by the top menu and the ship panel, so the two always match.
/// Designed for the iPad mini in portrait (744 pt wide); narrower windows shrink everything together.
struct ReadingSize {
    let k: CGFloat
    /// Extra room between the columns of the top bars: 0, except on an iPad on its side.
    private let extraGap: CGFloat
    let sideways: Bool
    init(width: CGFloat, sideways: Bool = false) {
        k = max(0.45, min(1, width / 744))
        self.sideways = sideways
        // The names' column, three readings and the locate button take 880; the four gaps between them share the rest.
        extraGap = sideways ? max(0, (width - 880) / 4 - 6.5) : 0
    }

    /// An iPad on its side with the app over the whole screen, or nearly (iPad mini: 1133 x 744). A smaller window keeps the upright layout.
    /// Measured over the whole window: the keyboard makes the open part low, and that is not the iPad on its side.
    static func sideways(_ geo: GeometryProxy) -> Bool {
        geo.size.width >= 1000 && geo.size.width > geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
    }

    var pillWidth: CGFloat { 134 * k }
    /// GS and ETE: never more than "180" or "60+" (Sam, 2026-12-25).
    var shortPillWidth: CGFloat { 116 * k }
    var pillHeight: CGFloat { 50 * k }
    var cap: CGFloat { 34 * k }
    var radius: CGFloat { 13 * k }
    /// The biggest at which every reading fits, so all numbers are the same size (Sam). The fullest are "138" in the short pill (81 of 82 pt)
    /// and "213°" in the long one (93 of 94). Apple's heavy digits are 0.68 of their size wide, a decimal point 0.27.
    var digits: CGFloat { 40 * k }
    /// Under the pills of the helicopter's row, and above and below those of the ship's: always the same, 8 (Sam).
    let barSpace: CGFloat = 8
    var shipIcon: CGFloat { 42 * k }    // the ship panel's first line
    var label: CGFloat { 18 * k }
    var margin: CGFloat { 12 * k }
    var gap: CGFloat { 6 * k }

    // The columns shared by both rows of the top menu, so their pills line up (Sam, 2026-12-25):
    // COG over DCT, true COG over DST, GS over ETE. The ship panel has its own even spacing.
    // On the iPad mini in portrait they fill the top bar exactly, with the locate button at the right edge.
    // On its side the names' column is wide enough for a ship's name on one line, and the columns spread over the whole bar (Sam, 2026-12-28).
    var name: CGFloat { sideways ? 290 : 122 * k }       // upright just the tail number, so the columns start close to it
    var columnGap: CGFloat { 6.5 * k + extraGap }  // from one pill to the next label
    var labelGap: CGFloat { 4 * k }     // from a label to its own pill
    var label1: CGFloat { 42 * k }
    var label2: CGFloat { 42 * k }
    var label3: CGFloat { 36 * k }
}

/// Text colours for the top menu and the ship panel. Numbers are always plain: only the M, T, AIS and CELL caps have a colour.
struct ReadingInk {
    let dark: Bool
    var value: Color { dark ? .white : Color(hex: "#0B2545") }
    var label: Color { dark ? Color(hex: "#C9D1DB") : Color(hex: "#4A5462") }
    var muted: Color { dark ? Color(hex: "#A9AFB7") : Color(hex: "#5E6875") }
    var grab: Color {
        dark ? Color(red: 235/255, green: 235/255, blue: 245/255).opacity(0.3)
             : Color(red: 60/255, green: 60/255, blue: 67/255).opacity(0.3)
    }
}

/// One reading: a Liquid Glass pill with a big number and a square-cut end cap (M, T, the unit, or AIS/CELL).
struct ReadingPill: View {
    enum Cap { case mag, tru, unit(String), source(Source) }

    let value: String
    let cap: Cap
    let size: ReadingSize
    var suffix = ""          // a small unit beside the number, for the age: "3 m" (small letter, so it isn't read as M for magnetic)
    var short = false        // GS and ETE; the lettering stays the same size
    var tint: Color? = nil   // only for an old ship's age; every other number is plain
    var outline: Color? = nil   // only for Matt's Magenta: a thin line with a soft glow around the box, the number stays plain (Sam)
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        HStack(spacing: 0) {
            number
                .foregroundStyle(tint ?? ReadingInk(dark: dark).value)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, (short ? 0 : 3) * size.k)
                // Exact, so a long number can't push the columns of the two top rows apart.
                .frame(width: (short ? size.shortPillWidth : size.pillWidth) - (capText.isEmpty ? 0 : capWidth))
            if !capText.isEmpty {
                Text(capText)
                    .font(.system(size: capSize, weight: .heavy))
                    .foregroundStyle(.white)   // the units too, like the other caps (Sam)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 2 * size.k)
                    .frame(width: capWidth, height: size.pillHeight)
                    .background(LinearGradient(stops: capStops(dark), startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(height: size.pillHeight)
        .clipShape(shape)
        .modifier(PillBody(shape: shape))
        .overlay {
            if let outline {
                ZStack {
                    shape.strokeBorder(outline.opacity(0.7), lineWidth: 3).blur(radius: 3)     // the glow, on both sides of the line
                    shape.strokeBorder(outline, lineWidth: 1.5)
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "1 h 45" is drawn with a small H, and "213°" with a small degree sign, level with the top of the digits (Sam). Everything else is one plain number.
    private var number: Text {
        let big = Font.system(size: size.digits, weight: .heavy).monospacedDigit()
        if !suffix.isEmpty {
            return Text(value).font(big) + Text(" ").font(.system(size: 12 * size.k)) + Text(suffix).font(.system(size: 23 * size.k, weight: .bold))
        }
        if value.hasSuffix("°") {
            let small = size.digits * 0.62
            return Text(value.dropLast()).font(big)
                + Text("°").font(.system(size: small, weight: .heavy)).baselineOffset((size.digits - small) * 0.705)   // 0.705: how high a capital stands in Apple's font
        }
        let parts = value.components(separatedBy: " h ")
        guard parts.count == 2 else { return Text(value).font(big) }
        return Text(parts[0]).font(big)
            + Text(" H ").font(.system(size: 15 * size.k, weight: .bold))
            + Text(parts[1]).font(big)
    }

    private var isUnit: Bool { if case .unit = cap { return true } else { return false } }
    private var capText: String {
        switch cap {
        case .mag: "M"
        case .tru: "T"
        case .unit(let u): u.uppercased()
        case .source(let s): s == .ais ? "AIS" : "CELL"
        }
    }
    private var isSource: Bool { if case .source = cap { return true } else { return false } }
    private var capSize: CGFloat { (isUnit || isSource ? 15 : 19.5) * size.k }
    private var capWidth: CGFloat { isSource ? 48 * size.k : size.cap }   // room for "CELL"

    private func capStops(_ dark: Bool) -> [Gradient.Stop] {
        switch cap {
        case .mag:
            [.init(color: Color(hex: "#DD5A22"), location: 0), .init(color: SH.magBadge, location: 0.55), .init(color: Color(hex: "#B83C0A"), location: 1)]
        case .tru:
            [.init(color: Color(hex: "#2A5F9C"), location: 0), .init(color: Color(hex: "#14427F"), location: 0.55), .init(color: Color(hex: "#113A71"), location: 1)]
        case .source(.ais):
            [.init(color: Color(hex: "#3D98FF"), location: 0), .init(color: SH.ais, location: 0.55), .init(color: Color(hex: "#0867D6"), location: 1)]
        case .source(.cell):
            [.init(color: Color(hex: "#49BC68"), location: 0), .init(color: SH.cell, location: 0.55), .init(color: Color(hex: "#268B41"), location: 1)]
        case .unit:
            dark ? [.init(color: .white.opacity(0.24), location: 0), .init(color: .white.opacity(0.13), location: 1)]
                 : [.init(color: Color(hex: "#728094"), location: 0), .init(color: Color(hex: "#5E6B7E"), location: 0.55), .init(color: Color(hex: "#556174"), location: 1)]   // dark enough for white letters
        }
    }
}

/// A label beside its pill, or beside the M pill with the T pill under that.
struct LabeledReading<Pills: View>: View {
    let label: String
    let size: ReadingSize
    var labelWidth: CGFloat? = nil
    var directTo = false        // the Direct-To symbol instead of the word, which VoiceOver still reads
    var opensList = false       // the Station button's arrows after the word, both as bright as on that button: a tap changes it (Sam)
    @ViewBuilder let pills: () -> Pills
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .top, spacing: size.labelGap) {
            Group {
                if directTo {
                    DirectToIcon(label: size.label).accessibilityLabel(label)
                } else if opensList {
                    HStack(spacing: 3 * size.k) {
                        Text(label)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 12 * size.k, weight: .bold)).accessibilityHidden(true)
                    }
                    .padding(.leading, -16 * size.k)   // hangs out into the free space on the left, so the other pills stay where they are
                } else {
                    Text(label)
                }
            }
                .font(.system(size: size.label, weight: .bold))
                .foregroundStyle(opensList ? ReadingInk(dark: scheme == .dark).value : ReadingInk(dark: scheme == .dark).label)
                .fixedSize()
                .frame(width: labelWidth, height: size.pillHeight, alignment: .trailing)
            VStack(spacing: size.gap, content: pills)
        }
        .layoutPriority(1)
        .accessibilityElement(children: .combine)
    }
}

/// Aviation's Direct-To symbol, a D with an arrow through it (Sam picked this drawing, 2026-12-25).
/// The D is the labels' own bold letter, so it is as tall as "DST" beside it and stands on the same line.
/// Measured on an 18 pt label: 34 wide, the letter 8.6 from the left, the arrow 2 thick.
struct DirectToIcon: View {
    let label: CGFloat      // the labels' font size

    var body: some View {
        let k = label / 18, high = 12 * k
        let middle = UIFont.systemFont(ofSize: label, weight: .bold).capHeight / 2
        Text("D")
            .padding(.leading, 8.6 * k)
            .frame(width: 34 * k, alignment: .leading)
            .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                Canvas { ctx, size in
                    let y = size.height / 2
                    var shaft = Path()
                    shaft.move(to: CGPoint(x: k, y: y)); shaft.addLine(to: CGPoint(x: 28 * k, y: y))
                    ctx.stroke(shaft, with: .foreground, style: StrokeStyle(lineWidth: 2 * k, lineCap: .round))
                    var head = Path()
                    head.move(to: CGPoint(x: 26.2 * k, y: y - 4.35 * k)); head.addLine(to: CGPoint(x: 33.3 * k, y: y))
                    head.addLine(to: CGPoint(x: 26.2 * k, y: y + 4.35 * k)); head.closeSubpath()
                    ctx.fill(head, with: .foreground)
                    ctx.stroke(head, with: .foreground, style: StrokeStyle(lineWidth: 1.2 * k, lineJoin: .round))
                }
                .frame(width: 34 * k, height: high)
                .alignmentGuide(.firstTextBaseline) { _ in high / 2 + middle }   // through the middle of the letter
            }
    }
}

/// Apple's Liquid Glass for a pill or a button (Sam, 2026-12-25: everything in the app is real glass).
/// Before iPadOS 26, which doesn't have it, the drawn look stands in.
struct PillBody<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil    // a button that is switched on
    var isButton = false      // only buttons react to a touch

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint).interactive(isButton), in: shape)
        } else {
            content
                .background(tint ?? .clear, in: shape)
                .background { PillGlass(shape: shape) }
                .overlay { PillRim(shape: shape) }
        }
    }
}

/// A glass button with one icon: the locate button (as tall as the pills) and the ship panel's X (round, like Apple's own).
/// The icon is part of what the glass is applied to, like on the map buttons: live glass moves and stretches under a finger,
/// and an icon laid over it would stay behind and look off centre.
struct GlassIconButton<Icon: View>: View {
    let name: LocalizedStringKey
    let size: ReadingSize
    var round = false        // Apple's standard close button: a 44 pt circle
    var extraWidth: CGFloat = 0
    var tint: Color? = nil   // a see-through colour over the glass while the button is on
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        let side = round ? 44 * size.k : size.pillHeight
        let shape = RoundedRectangle(cornerRadius: round ? side / 2 : size.radius, style: round ? .circular : .continuous)
        Button(action: action) {
            icon()
                .frame(width: side + extraWidth * size.k, height: side)
                .background(tint ?? .clear, in: shape)
                .modifier(PillBody(shape: shape, isButton: true))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .modifier(LargerTouch(by: 8, action: action))
    }
}

/// Lets a touch just outside a glass button count too. Not a larger contentShape on the button itself:
/// live glass takes its touch shape from that, so the button would no longer keep its own outline.
struct LargerTouch: ViewModifier {
    let by: CGFloat
    let action: () -> Void
    func body(content: Content) -> some View {
        content.background {
            Color.clear.contentShape(Rectangle().inset(by: -by)).onTapGesture(perform: action)
        }
    }
}

/// The drawn glass body of a pill, for iPadOS before 26.
struct PillGlass<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let d = scheme == .dark
        ZStack {
            // Shadow outside the pill only; the glass is see-through, so a normal shadow would darken it.
            shape.fill(.black)
                .shadow(color: d ? .black.opacity(0.38) : Color(hex: "#0B2545").opacity(0.16), radius: 4.5, y: 3)
                .overlay(shape.fill(.black).blendMode(.destinationOut))
                .compositingGroup()
            shape.fill(LinearGradient(stops: d
                ? [.init(color: .white.opacity(0.24), location: 0), .init(color: .white.opacity(0.06), location: 0.48), .init(color: .white.opacity(0.12), location: 1)]
                : [.init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.30), location: 0.48), .init(color: .white.opacity(0.55), location: 1)],
                startPoint: .top, endPoint: .bottom))
        }
    }
}

/// The bright rim and thin dark edge, drawn over the pill and its end cap.
struct PillRim<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let d = scheme == .dark
        ZStack {
            shape.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(d ? 0.50 : 0.95), location: 0),
                .init(color: .white.opacity(d ? 0.22 : 0.45), location: 0.25),
                .init(color: .white.opacity(d ? 0.20 : 0.55), location: 1)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            shape.stroke(d ? Color.black.opacity(0.5) : Color(hex: "#0B2545").opacity(0.20), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

/// The glass behind the top bar, the pull-down row and the ship panel.
struct PanelGlass<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if #available(iOS 26.0, *) {
            // Apple's Liquid Glass, tinted toward the prototype's card (white by day, dark slate at night)
            Color.clear
                .glassEffect(.regular.tint(scheme == .dark ? Color(red: 30/255, green: 33/255, blue: 38/255).opacity(0.55) : Color.white.opacity(0.35)), in: shape)
        } else if scheme == .dark {
            // prototype night card: rgba(30,33,38,.74) over an 18 px blur, 1 px white .08 edge
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(Color(red: 30/255, green: 33/255, blue: 38/255).opacity(0.74)))
                .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 15, y: 10)
        } else {
            LiquidGlassFill(shape: shape)
        }
    }
}

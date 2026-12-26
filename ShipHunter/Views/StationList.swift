import SwiftUI

/// The pilot stations in a ship's area, to pick the one it's going to. Opens above the Station button in the ship panel.
struct StationList: View {
    let ahead: [StationAhead]
    let picked: String?
    let pick: (String?) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let ink = ReadingInk(dark: dark)
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Text(ahead.isEmpty ? "No Pilot Stations Nearby" : "Pilot Station, Nearest First")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(ink.muted)
                .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 6)
            ForEach(ahead, id: \.station.code) { a in
                row(a.station.code, ink) {
                    Text(a.station.place).font(.system(size: 18))
                    Spacer(minLength: 12)
                    if let note = a.station.note { Text(note).font(.system(size: 14, weight: .medium)).foregroundStyle(ink.muted) }
                    Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)).opacity(a.station.code == picked ? 1 : 0)
                }
                .accessibilityAddTraits(a.station.code == picked ? .isSelected : [])
            }
            if picked != nil { row(nil, ink) { Spacer(minLength: 0) } }
        }
        .padding(.vertical, 10)
        .frame(width: 350)
        // The pills lie right under it, so there is more behind the glass here than on the map.
        .background {
            shape.fill(dark ? Color(hex: "#3A3E46").opacity(0.85) : Color.white.opacity(0.85))
            PanelGlass(shape: shape)
        }
        .contentShape(shape)
        .onTapGesture {}   // a tap beside a row doesn't reach what is under the list
    }

    /// One line of the list. No code is the line that lets go of the picked station.
    private func row<Rest: View>(_ code: String?, _ ink: ReadingInk, @ViewBuilder rest: () -> Rest) -> some View {
        Button { pick(code) } label: {
            HStack(spacing: 8) {
                Text(code ?? "None").font(.system(size: 18, weight: .heavy)).frame(width: 50, alignment: .leading)
                rest()
            }
            .foregroundStyle(ink.value)
            .lineLimit(1)
            .padding(.horizontal, 22)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

import SwiftUI

/// The logo on the app icon's blue while the map gets ready (Sam). It looks exactly like the launch screen in ShipHunter-Info.plist,
/// which iOS shows from the tap until the app draws its first picture, so the two read as one.
/// Only the gluten-free symbol (Settings › Helicopter, off by default) isn't in that picture: it can't follow a setting.
struct LoadingScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings

    /// A second in all, so the logo doesn't just flash by (Sam). Longer only while the map isn't drawn yet, and never more than 3.
    static let shortest = 1.0, longest = 3.0

    var body: some View {
        ZStack {
            Color("LaunchBlue")
            Image("LaunchLogo")
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottomTrailing) {
            if settings.glutenFree { GlutenFreeSymbol().padding(24) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ship Hunter is loading")
        .task {
            while true {
                let shown = Date().timeIntervalSince(store.opened)
                if shown >= Self.longest || (shown >= Self.shortest && store.mapDrawn) { break }
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            withAnimation(.easeOut(duration: 0.25)) { store.loading = false }
        }
    }
}

/// Crossed-out wheat, as on food packaging. Our own drawing: the well-known Crossed Grain logo is a registered trademark.
private struct GlutenFreeSymbol: View {
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Capsule().fill(.white).frame(width: 3.5, height: 46).offset(y: 10)                   // stalk
                Ellipse().fill(.white).frame(width: 10, height: 18).offset(y: -27)                  // top grain
                ForEach([-14.0, 1, 16], id: \.self) { y in
                    Ellipse().fill(.white).frame(width: 9, height: 17).rotationEffect(.degrees(-40)).offset(x: -11, y: y)
                    Ellipse().fill(.white).frame(width: 9, height: 17).rotationEffect(.degrees(40)).offset(x: 11, y: y)
                }
                Rectangle().fill(Color("LaunchBlue")).frame(width: 10, height: 78).rotationEffect(.degrees(-45))   // room around the slash
                Rectangle().fill(.white).frame(width: 5, height: 83).rotationEffect(.degrees(-45))
                Circle().stroke(.white, lineWidth: 5).frame(width: 83, height: 83)
            }
            .frame(width: 88, height: 88)
            Text("GLUTEN-FREE").font(.system(size: 12, weight: .bold)).tracking(1).foregroundStyle(.white)
            Text("MAY CONTAIN SHIPS").font(.system(size: 12, weight: .bold)).tracking(1).foregroundStyle(.white)     // Sam's pick
        }
    }
}

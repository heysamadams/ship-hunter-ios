import SwiftUI

/// The logo on the app icon's blue while the map gets ready (Sam). It looks exactly like the launch screen in ShipHunter-Info.plist,
/// which iOS shows from the tap until the app draws its first picture, so the two read as one.
struct LoadingScreen: View {
    @Environment(AppStore.self) private var store

    /// A second in all, so the logo doesn't just flash by (Sam). Longer only while the map isn't drawn yet, and never more than 3.
    static let shortest = 1.0, longest = 3.0

    var body: some View {
        ZStack {
            Color("LaunchBlue")
            Image("LaunchLogo")
        }
        .ignoresSafeArea()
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

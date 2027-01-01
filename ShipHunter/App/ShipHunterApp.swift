import SwiftUI

@main
struct ShipHunterApp: App {
    @State private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Device.phone = UIDevice.current.userInterfaceIdiom == .phone     // before the store: its settings start differently on the iPhone
        _store = State(wrappedValue: AppStore())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(store.settings)
                .onAppear { store.start() }
                .onOpenURL { if $0 == FollowLink.url { store.openFollowed() } }
                .onChange(of: scenePhase) { _, phase in
                    store.scenePhaseChanged(phase)
                }
        }
    }
}

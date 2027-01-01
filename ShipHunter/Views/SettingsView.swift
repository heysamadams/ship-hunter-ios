import SwiftUI
import Combine
import UniformTypeIdentifiers

private struct PageMarginKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    /// Free space left and right of a Settings page with the iPad on its side; nil when it's upright.
    var pageMargin: CGFloat? {
        get { self[PageMarginKey.self] }
        set { self[PageMarginKey.self] = newValue }
    }
}

/// Keeps a Settings page as wide as with the iPad upright, in the middle, so a switch stays close to its name.
private struct PageWidth: ViewModifier {
    @Environment(\.pageMargin) private var margin
    func body(content: Content) -> some View {
        content.contentMargins(margin == nil ? [] : .horizontal, margin ?? 0, for: .scrollContent)
    }
}

/// Settings, with the labels and defaults of the prototype and the groups in the order Sam picked (Ship Types first, Receiver second),
/// in the style of the iOS Settings app (grey values with a chevron, right-aligned).
struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var showAllTimes = false
    @State private var confirmClear = false
    @State private var exportURL: URL?
    @State private var importing = false
    @State private var importResult: String?

    var body: some View {
        GeometryReader { geo in
            page.environment(\.pageMargin, ReadingSize.sideways(geo) ? (geo.size.width - 744) / 2 + 20 : nil)
        }
    }

    private var page: some View {
        @Bindable var s = settings
        let f = Fmt(s: settings)
        return NavigationStack {
            Form {
                Section {
                    ForEach(ShipType.allCases) { t in
                        Toggle(isOn: Binding(get: { !s.hiddenTypes.contains(t) },
                                             set: { on in if on { s.hiddenTypes.remove(t) } else { s.hiddenTypes.insert(t) } })) {
                            HStack(spacing: 12) {
                                Circle().fill(Color(uiColor: UIColor(hex: t.hex))).frame(width: 22, height: 22)
                                Text(t.title)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Ship Types on the Map")
                        Spacer()
                        Button(s.hiddenTypes.isEmpty ? "Deselect All" : "Select All") {
                            s.hiddenTypes = s.hiddenTypes.isEmpty ? Set(ShipType.allCases) : []
                        }
                        .textCase(nil)
                    }
                }

                Section {
                    Toggle(isOn: $s.aisOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ship Hunter Live AIS")
                            Text(s.aisOn ? statusText : "Off · Using CELL Only").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.cellOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cellular AIS")
                            Text("Over the Internet · \(store.cellStatus)").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink("AIS Connections") { ConnectionsView() }
                    // One count for each source, each in its own bubble on one row (Sam); the same ones as Targets in their Diagnostics
                    LabeledContent("AIS Targets") {
                        HStack(spacing: 8) {
                            CountBubble(name: "Live", count: store.count(.ais))
                            CountBubble(name: "Cellular", count: store.count(.cell))
                        }
                    }
                    NavigationLink { DiagnosticsView() } label: {
                        LabeledContent("Incoming AIS Messages", value: (store.logCounts.values.reduce(0, +)).formatted())
                    }
                    Toggle(isOn: $s.backgroundOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Run in Background")
                            Text(backgroundText).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Receiver") } footer: {
                    Text("Join the Ship Hunter Wi‑Fi in the \(Device.name)'s Settings first. The app connects to the Ship Hunter by itself.")
                }

                // In Selected Ship, Ships and Helicopter a track vector is a switch, then its length (Sam).
                Section("Selected Ship") {
                    Toggle(isOn: $s.showShipStatus) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ship Status")
                            Text("At Anchor, Underway or Moored, Next to the Name").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showShipRoute) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("From → To").accessibilityLabel("From and To")
                            Text("As Entered by the Ship’s Crew · At Anchor, Shows the Anchorage").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showTrueHeadings) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Always Show True Headings")
                            Text("Disables Swipe to Hide True Headings · Extended Ship Details Always Shown").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Track Vector", isOn: $s.selectedVectorOn)
                    Picker("Track Vector Length", selection: $s.selectedVectorMin) {
                        ForEach([AppSettings.sameAsAllShips] + AppSettings.shipVectorChoices, id: \.self) { Text(AppSettings.vectorTitle($0)).tag($0) }
                    }
                }

                // Every ship on the map. Apart from Map, which got crowded (Sam)
                Section("Ships") {
                    Toggle("Ship Names on the Map", isOn: $s.showShipNames)
                    Toggle("Bigger Ship Names", isOn: $s.bigShipNames).disabled(!s.showShipNames)
                    Toggle("Track Vector", isOn: $s.shipVectorOn)
                    Picker("Track Vector Length", selection: $s.shipVectorMin) {
                        ForEach(AppSettings.shipVectorChoices, id: \.self) { Text(AppSettings.vectorTitle($0)).tag($0) }
                    }
                    Picker("Mark Ships as Old After", selection: $s.oldAfterMin) {
                        ForEach([3, 5, 10], id: \.self) { Text("\($0) min").tag($0) }
                    }
                }

                Section("Helicopter") {
                    if let t = store.hunterTail {     // the hunter decides, so there's nothing to pick
                        LabeledContent {
                            Text(t.rawValue)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tail Number")
                                Text("Set Automatically by the Ship Hunter").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        LabeledContent {
                            Picker("Tail Number", selection: Binding(get: { store.tailChoice },
                                                                     set: { if let t = $0 { store.pick(tail: t) } else { store.pickTailAutomatically() } })) {
                                Text("Automatic").tag(TailNumber?.none)
                                ForEach(TailNumber.allCases) { Text($0.rawValue).tag(TailNumber?.some($0)) }
                            }
                            .modifier(WideChoice(width: 330))
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tail Number")
                                Text(store.tailChoice == nil ? "Now \(s.tailNumber.rawValue) · Set by the Ship Hunter"
                                     : store.spareHunter ? "For the Spare Ship Hunter" : "Until the App Is Opened Again")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Picker("Locate", selection: $s.locateMode) { ForEach(LocateMode.allCases) { Text($0.title).tag($0) } }
                    Picker("Pan Mode", selection: $s.panMode) { ForEach(PanMode.allCases) { Text($0.title).tag($0) } }
                    Toggle("Track Vector", isOn: $s.trackVectorOn)
                    Picker("Track Vector Length", selection: $s.trackVectorNM) {
                        ForEach([1.0, 2, 5, 10, 25, 50], id: \.self) { Text("\(Int($0)) nm").tag($0) }
                    }
                    Toggle("Distance Rings", isOn: $s.ringsOn)
                    Picker("Distance Ring Sizes", selection: $s.ringSet) { ForEach(RingSet.allCases) { Text($0.title).tag($0) } }
                    // Last, so Breadcrumbs right below is seen changing its name (Sam)
                    Toggle(isOn: $s.glutenFree) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gluten-Free")
                            Text("Gluten-Free Breadcrumbs").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .onChange(of: s.trackVectorOn) { _, _ in store.map.refreshOverlays() }
                .onChange(of: s.trackVectorNM) { _, _ in store.map.refreshOverlays() }
                .onChange(of: s.ringsOn) { _, _ in store.map.refreshOverlays() }
                .onChange(of: s.ringSet) { _, _ in store.map.refreshOverlays() }

                Section(s.glutenFree ? "Gluten-Free Breadcrumbs" : "Breadcrumbs") {     // the title too (Sam)
                    Toggle(isOn: $s.heliTrailOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(settings.heliCrumbsName)
                            Text("Start Above 5 kn, Pause Below 5 kn").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Clear Helicopter Breadcrumbs After", selection: $s.heliTrailHours) {
                        ForEach([1, 2, 4, 6], id: \.self) { Text($0 == 1 ? "1 Hour" : "\($0) Hours").tag($0) }
                    }
                    Toggle(isOn: $s.shipTrailOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ship Breadcrumbs")
                            Text("For the Selected Ship").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Ship Breadcrumbs Length", selection: $s.trailHours) {
                        ForEach(AppSettings.shipTrailChoices, id: \.self) { Text("\($0) Hours").tag($0) }
                    }
                }

                // Not built yet, hidden until it is (Sam): Usual Ship Routes.
                // Offline Map and Save Area on Screen for Offline Use aren't needed: the whole map is in the app.
                Section {
                    Toggle(isOn: $s.showAirspace) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Airspace")
                            Text("Control Zones, Restricted and Advisory Areas").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent {
                        Picker("Aviation Waypoints", selection: $s.waypoints) {
                            ForEach(WaypointChoice.allCases) { Text($0.title).tag($0) }
                        }
                        .modifier(WideChoice(width: 360))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Aviation Waypoints")
                            Text(s.waypoints == .lanes ? "Within 1.5 nm of a Shipping Lane" : "Over Water, Islands and Shoreline")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showLanes) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Shipping Lanes")
                            Text("South Coast Shipping Lanes").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showCorridor) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mid-Channel Corridor")
                            Text("Recommended Gas Carrier Route, NTS to Kitimat · One Ship at a Time in Shaded Areas").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showRupertRoutes) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Prince Rupert Common Ship Routes")
                            Text("From Real Ship Tracks").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showPilotStations) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pilot Stations")
                            Text("Boat and Helicopter Boarding · Tap for Direct-To · NTS Always Shows").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showSeamarks) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Buoys and Lights")
                            Text("Also Marinas, Anchorages, Rocks and Wrecks").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.showDepth) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Depth Lines")
                            Text("Light Shading < 50 m · Dark Shading < 20 m").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.bigMapText) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bigger Map Text")
                            Text("Distance Rings and Measuring Tool").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Map") }

                Section {
                    Toggle(isOn: $s.showWeather) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show Weather")
                            Text("Wind on the Map, Tap an Arrow for More").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if s.showWeather {
                        Toggle("Lighthouses", isOn: $s.weatherLighthouses)
                        Toggle("Buoys", isOn: $s.weatherBuoys)
                        Toggle(isOn: $s.weatherAirports) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Airports")
                                Text("METARs").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Toggle("Land Stations", isOn: $s.weatherLand)
                        Toggle(isOn: $s.weatherColours) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Coloured Wind Speed")
                                Text("Blue, Green from 10 kn, Amber from 20, Red from 28, Purple from 34").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Weather") } footer: { Text("From Environment Canada, airports from the U.S. Aviation Weather Center, over the internet.") }

                Section("Display") {
                    LabeledContent("Appearance") {
                        Picker("Appearance", selection: $s.appearance) {
                            ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                        }
                        .modifier(WideChoice(width: 300))
                    }
                    Toggle(isOn: $s.keepScreenOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Keep Screen On")
                            Text(s.keepScreenOn ? "On · Screen Will Not Go to Sleep" : "Off · Screen May Sleep")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.mattsMagenta) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Matt’s Magenta")
                            Text("Magenta Outline Around the Direct-To Box").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.scratchpadOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("gPad")
                            Text("Scratchpad for Gus · Adds a Pencil to the Map").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $s.flightTimerOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Flight Timer and Log")
                            Text(s.scratchpadOn ? "Ups, Downs, Air Time and Hoists in gPad" : "Requires gPad").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!s.scratchpadOn)
                    Toggle(isOn: $s.logCloudOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share Flight Log With iCloud")
                            Text(!s.logCloudOn ? "Only on This \(Device.name)" : store.logCloud.state == .unavailable ? "Requires iCloud Drive" : "The Same Log on iPad and iPhone")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!s.scratchpadOn || !s.flightTimerOn)
                    // The iPhone has its own clock at the top, and its flight screen no tail number to replace (Sam).
                    if !Device.phone { Toggle(isOn: $s.clockOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show Clock")
                            Text("In the Top Bar, Replaces the Tail Number").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Clock Time") {
                        Picker("Clock Time", selection: $s.clockZulu) {
                            Text("Local").tag(false)
                            Text("UTC").tag(true)
                        }
                        .modifier(WideChoice(width: 200))
                    } }
                }

                Section("Units") {
                    Picker("Distance", selection: $s.distanceUnit) { ForEach(DistanceUnit.allCases) { Text($0.title).tag($0) } }
                    Picker("Speed", selection: $s.speedUnit) { ForEach(SpeedUnit.allCases) { Text($0.title).tag($0) } }
                    Picker(selection: $s.measureSpeed) {
                        ForEach(AppSettings.measureSpeeds, id: \.self) { Text(s.measureSpeedTitle($0)).tag($0) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Default Measuring Tool Speed")
                            Text("Used When No Moving Ship Is Selected").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Time to Target", selection: $s.timeFormat) { ForEach(TimeFormat.allCases) { Text($0.title).tag($0) } }
                    Picker("Clock Format", selection: $s.clock12h) {
                        Text("24-Hour (14:30)").tag(false)
                        Text("12-Hour (2:30 PM)").tag(true)
                    }
                    Picker("Coordinates", selection: $s.coordFormat) { ForEach(CoordFormat.allCases) { Text($0.title).tag($0) } }
                }

                if !Device.phone || !store.savedTimes.isEmpty { Section(store.savedTimes.isEmpty ? "Saved Times" : "Saved Times · \(store.savedTimes.count) of 50") {
                    // Prototype rows: time left | coordinates + round grey X right; tap a row to show it on the map.
                    if store.savedTimes.isEmpty {
                        LabeledContent("None Yet", value: "Tap the \(settings.clockOn ? "Clock" : "Tail Number") to Save a Time")
                    }
                    ForEach(showAllTimes ? store.savedTimes : Array(store.savedTimes.prefix(5))) { t in
                        HStack(spacing: 10) {
                            Text(f.clock(t.time, seconds: true)).font(.system(size: 17, weight: .semibold).monospacedDigit())
                            Spacer()
                            Text(f.coord(t.coord)).font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                            Button { store.deleteSavedTime(t) } label: {
                                Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(scheme == .dark ? Color(hex: "#C9CED6") : Color(hex: "#5B6472"))
                                    .frame(width: 32, height: 32)
                                    .modifier(PillBody(shape: Circle(), isButton: true))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete This Time")
                            .modifier(LargerTouch(by: 8) { store.deleteSavedTime(t) })
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.followMe = false
                            store.map.markToShow = t
                            store.screen = .map
                            store.map.show(t.coord)
                            store.map.refreshOverlays()
                        }
                    }
                    if store.savedTimes.count > 5 {
                        Button { showAllTimes.toggle() } label: {
                            Text(showAllTimes ? "Show Fewer" : "Show All \(store.savedTimes.count) ›")
                                .font(.system(size: 17, weight: .bold)).foregroundStyle(Color(hex: "#0A7CFF"))
                                .frame(maxWidth: .infinity)
                        }
                        // Centred text would start the row's line half way across; keep it at the normal inset.
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    }
                    if !store.savedTimes.isEmpty {
                        // Prototype: tap once to arm (turns red, "Tap Again to Clear All"), tap again within 3 s to clear.
                        Button {
                            if confirmClear { store.clearSavedTimes(); confirmClear = false }
                            else {
                                confirmClear = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { confirmClear = false }
                            }
                        } label: {
                            Text(confirmClear ? "Tap Again to Clear All" : "Clear Saved Times")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(confirmClear ? .white : SH.redText(scheme == .dark))
                                .frame(maxWidth: .infinity)
                        }
                        .listRowBackground(confirmClear ? SH.red : nil)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    }
                } }

                Section {
                    if let url = exportURL {
                        ShareLink(item: url) { LabeledContent("Export Settings", value: "Share as a File ›") }
                    }
                    Button { importing = true } label: { LabeledContent("Import Settings", value: "Open a File ›") }
                } header: { Text("Share Settings") } footer: {
                    Text("Export makes a small file you can AirDrop, text or email. Opening it with Import gives that \(Device.phone ? "device" : "iPad") the same settings. Saved times, recent ships and API keys are not included.")
                }

                Section {
                    RestoreDefaultsButton {
                        settings.restoreDefaults()
                        settingsReplaced()
                    }
                } footer: {
                    Text("This resets all settings to their defaults. Your tail number, API token, saved times and flight log are kept.")
                }

                Section {
                    LabeledContent("Ship Hunter 10,000") {
                        HStack(spacing: 12) {
                            Text("Version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") +
                                 " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")")
                            // The credits, on the same page as from the map's info button (Sam)
                            Button { store.showDataSources = true } label: {
                                Image(systemName: "info.circle").font(.system(size: 22)).foregroundStyle(Color(hex: "#0A7CFF"))
                                    .contentShape(Rectangle().inset(by: -11))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Data Sources")
                        }
                    }
                } header: { Text("About") }
            }
            .navigationTitle("Settings")
            .modifier(PageWidth())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.screen = .map } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)) }
                        .accessibilityLabel("Map")
                }
            }
            .onAppear { writeExport() }
            // The file to share always holds the settings as they are now, also after a change on this page.
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in writeExport() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), settings.importData(data) {
                    settingsReplaced()
                    tell("Settings Imported")
                } else {
                    tell("Not a Ship Hunter Settings File")
                }
            }
            .alert(importResult ?? "", isPresented: Binding(get: { importResult != nil }, set: { if !$0 { importResult = nil } })) {
                Button("OK") {}
            }
        }
    }

    /// Many settings changed at once (an import, or the defaults): reconnect and redraw with them.
    private func settingsReplaced() {
        store.restartReceiver(); store.restartCell(); store.map.applyLayerToggles(); store.map.refreshOverlays()
        writeExport()
    }

    /// On this page itself: the app's toasts are on the map, behind it. Waits for the file picker to be gone, or iOS drops the alert.
    private func tell(_ result: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { importResult = result }
    }

    private func writeExport() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ship-hunter-settings.json")
        try? settings.exportData().write(to: url)
        exportURL = url
    }

    /// One short line in everyday iOS wording (Sam): the switch shows on or off, so this only says what it costs or needs.
    private var backgroundText: String {
        if settings.backgroundOn {
            if !settings.aisOn && !settings.heliTrailOn { return "Requires Ship Hunter Live AIS or \(settings.heliCrumbsName)" }
            if !store.locationAllowed { return "Requires Location Access in \(Device.name) Settings" }
        }
        return "May Reduce Battery Life"
    }

    private var statusText: String {
        switch store.receiverState {
        case .off: return "Off"
        case .connecting: return "Connecting…"
        case .connected:     // with its ships, like Cellular AIS (Sam): the same count as the Live button and Diagnostics
            let n = store.count(.ais)
            return "Connected · \(n) \(n == 1 ? "Ship" : "Ships")"
        case .failed(let why): return "Not Connected · \(why)"
        }
    }
}

/// Choices side by side, or on the iPhone, where there is no room for them, iOS's menu.
private struct WideChoice: ViewModifier {
    let width: CGFloat
    func body(content: Content) -> some View {
        if Device.phone { content.pickerStyle(.menu).labelsHidden() } else { content.pickerStyle(.segmented).frame(width: width) }
    }
}

/// A name and its number in a small grey capsule.
private struct CountBubble: View {
    let name: String
    let count: Int

    var body: some View {
        Text("\(name) \(count.formatted())")
            .font(.system(size: 15, weight: .medium).monospacedDigit())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.12), in: Capsule())
    }
}

/// Two taps, like Clear Saved Times: the first turns it red for 3 seconds. The result shows on the button itself,
/// because the app's toasts are on the map, behind Settings.
private struct RestoreDefaultsButton: View {
    let restore: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var step = Step.idle

    private enum Step { case idle, confirm, done }

    var body: some View {
        Button(action: tap) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
        }
        .listRowBackground(step == .confirm ? SH.red : nil)
    }

    private var title: String {
        switch step {
        case .idle: "Restore Default Settings"
        case .confirm: "Tap Again to Restore Defaults"
        case .done: "Default Settings Restored"
        }
    }

    private var color: Color {
        switch step {
        case .idle: SH.redText(scheme == .dark)
        case .confirm: .white
        case .done: .secondary
        }
    }

    private func tap() {
        switch step {
        case .idle: show(.confirm)
        case .confirm: restore(); show(.done)
        case .done: break
        }
    }

    /// Shows a step for 3 seconds, then goes back to the start.
    private func show(_ next: Step) {
        step = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if step == next { step = .idle } }
    }
}

/// Settings › Receiver › AIS Connections: how the app reaches the Ship Hunter and the internet's ships, on a page of their own (Sam).
struct ConnectionsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Form {
            NavigationLink { ConnectionView() } label: {
                LabeledContent("Ship Hunter Connection",
                               value: settings.rxProtocol.title + " · " + (settings.rxProtocol == .tcp ? "\(settings.rxHost) : \(settings.rxPort)" : "Port \(settings.rxPort)"))
            }
            NavigationLink { CellSourceView() } label: {
                LabeledContent("Cellular AIS Connection", value: "Open Waters · Live")
            }
        }
        .navigationTitle("AIS Connections")
        .modifier(PageWidth())
    }
}

struct ConnectionView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var host = ""
    @State private var port = ""

    var body: some View {
        @Bindable var s = settings
        Form {
            Section {
                Picker("Protocol", selection: $s.rxProtocol) { ForEach(RxProtocol.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                if s.rxProtocol == .tcp {
                    LabeledContent("IP Address") {
                        TextField("192.168.4.1", text: $host).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 200)
                    }
                }
                LabeledContent("Port") {
                    TextField("10110", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 200)
                }
            } footer: {
                Text(s.rxProtocol == .tcp
                     ? "Join the receiver's Wi‑Fi (Ship Hunter). The receiver accepts up to 4 \(Device.phone ? "devices" : "iPads") at once."
                     : "UDP broadcast needs Apple's multicast permission for this app. Use TCP until it's granted.")
            }
            Section {
                NavigationLink("Diagnostics") { ReceiverDiagnosticsView() }
            }
        }
        .navigationTitle("Ship Hunter Connection")
        .modifier(PageWidth())
        .onAppear { host = s.rxHost; port = String(s.rxPort) }
        .onDisappear {
            // Opening Diagnostics ends up here too: only a new address or port is a reason to hang up on the hunter.
            let before = (s.rxHost, s.rxPort)
            if isIPv4(host) { s.rxHost = host }
            if let p = Int(port), (1...65535).contains(p) { s.rxPort = p }
            if (s.rxHost, s.rxPort) != before { store.restartReceiver() }
        }
        .onChange(of: s.rxProtocol) { _, _ in store.restartReceiver() }
    }

    private func isIPv4(_ t: String) -> Bool {
        let p = t.split(separator: ".")
        return p.count == 4 && p.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
    }
}

struct CellSourceView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppStore.self) private var store
    @State private var tokenAtOpen = ""

    var body: some View {
        @Bindable var s = settings
        Form {
            LabeledContent("Data Provider", value: "Open Waters")
            Section {
                LabeledContent("API Token") {
                    SecureField(AppSettings.builtInToken.isEmpty ? "Optional" : "Built In", text: $s.cellAPIKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .multilineTextAlignment(.trailing).frame(width: 240)
                }
            } footer: {
                Text(!s.cellAPIKey.isEmpty
                         ? "Using the token typed here. It's kept in this \(Device.name)'s Keychain and isn't included in Export Settings."
                         : AppSettings.builtInToken.isEmpty
                           ? "No token: Open Waters is free for personal use only. Add your commercial token here, or build it into the app."
                           : "Using the commercial token built into the app. Leave this empty unless you want to use a different one.")
            }
            LabeledContent("Updates", value: store.cellFeedName)
            Picker("Hide Ships Not Heard For", selection: $s.cellMaxAgeMin) {
                ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
            }
            Picker("Most Ships Shown", selection: $s.cellMaxShips) {
                ForEach([200, 400, 800, 2000], id: \.self) { Text($0.formatted()).tag($0) }
            }
            LabeledContent("Area", value: "\(Int(CellArea.radiusNM)) nm Around the Map Centre")
            LabeledContent("Big Ships at Anchor", value: "Shown for at Least 30 Minutes")
            Section {
                LabeledContent("Plan", value: "Open Waters Region")
                LabeledContent("This \(Device.name) Uses", value: "1 Stream of \(store.cellStreamLimit > 0 ? "\(store.cellStreamLimit)" : "10")")
                LabeledContent("Area Used", value: "About \(Int(CellArea.sqDeg.rounded())) of \(store.cellAreaLimit > 0 ? store.cellAreaLimit.formatted(.number.precision(.fractionLength(0))) : "2,500") sq deg")
            } footer: {
                Text("Each \(Device.name) or device running Ship Hunter uses 1 stream. Open Waters doesn't report how many are open elsewhere; if all are in use, Cellular AIS says so and this \(Device.name) reconnects when one frees up. The selected ship keeps updating wherever it goes. Ships from aisstream.io aren't shown (no published licence).")
            }
            Section {
                NavigationLink("Diagnostics") { CellDiagnosticsView() }
            }
        }
        .navigationTitle("Cellular AIS Connection")
        .modifier(PageWidth())
        .onAppear { tokenAtOpen = settings.cellToken }
        .onDisappear { if settings.cellToken != tokenAtOpen { store.restartCell() } }   // reconnect with the new token
    }
}

struct DiagnosticsView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var filter = "all"
    @State private var raw = false

    var body: some View {
        let f = Fmt(s: settings)
        List {
            Section {
                Picker("Show", selection: $filter) {
                    Text("All").tag("all"); Text("AIS \(store.logCounts[.ais] ?? 0)").tag("ais"); Text("CELL \(store.logCounts[.cell] ?? 0)").tag("cell")
                }
                .pickerStyle(.segmented)
                Picker("Format", selection: $raw) { Text("Decoded").tag(false); Text("Raw").tag(true) }
                    .pickerStyle(.segmented)
            }
            ForEach(store.log.reversed().filter { filter == "all" || $0.source.rawValue == filter }) { e in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(f.clock(e.time, seconds: true)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        SourceChip(source: e.source)
                        Text("\(e.mmsi)").font(.caption.monospacedDigit())
                        Text(e.name).font(.caption.weight(.semibold))
                    }
                    if raw {
                        Text(e.raw).font(.caption2.monospaced()).textSelection(.enabled)
                    } else if let c = e.coord {
                        Text(String(format: "%.5f, %.5f · %.1f kn · %@", c.latitude, c.longitude, e.sog ?? 0, f.deg(e.cog)))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Text("Static data (name, type, destination)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Messages Received")
        .modifier(PageWidth())
    }
}

/// Cellular AIS diagnostics, laid out like SEAiq's AIS Sharing Diagnostics (Sam, 2026-12-20).
struct CellDiagnosticsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let d = store.cellDiag, now = store.tick
        Form {
            Section("AIS") {
                row("Targets", store.count(.cell).formatted())
                row("Idle Time", idle(d.lastReport, now), sub: "Time since last AIS message")
                row("Packets Total", d.packets.formatted())
                row("AIS Reports Received", d.reports.formatted())
                row("Errors", d.errors.formatted())
                row("Last Error", d.lastError ?? "None")
                if let l = d.lastErrorLine { row("Last Error Sentence", l) }
            }
            Section("Network") {
                row("Connected", d.connected ? "Yes" : "No")
                row("Status", d.status)
                row("Feed", d.feed)
                row("Server", d.host)
                row("Received Packets", d.packets.formatted(), sub: "Number of messages received so far")
                row("Compression", d.compressed ? String(format: "On · %.1fx smaller", d.streamBytes > 0 ? Double(d.decodedBytes) / Double(d.streamBytes) : 1) : "Off")
                row("Data Received", d.totalBytes.formatted(), sub: "Bytes over the network so far (stream + snapshots)")
                row("Data Use", rate(d, now), sub: "Average since the app opened (stream + snapshots)")
                row("Connection Time", d.connectedAt.map { dur(now.timeIntervalSince($0)) } ?? "NA", sub: "Time connected to server")
                row("Idle Time", idle(d.lastData, now), sub: "Time since last data received")
            }
            Section {
                if d.rawLines.isEmpty {
                    Text("Nothing received yet").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(d.rawLines.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            } header: {
                Text("Received Raw Data")
            } footer: {
                Text("Byte counts are what came over the network, compressed. Newest line first.")
            }
        }
        .navigationTitle("Diagnostics")
        .modifier(PageWidth())
    }

    private func row(_ title: String, _ value: String, sub: String? = nil) -> some View {
        LabeledContent {
            Text(value).monospacedDigit()
        } label: {
            Text(title)
            if let sub { Text(sub) }
        }
    }

    private func idle(_ t: Date?, _ now: Date) -> String { t.map { dur(max(0, now.timeIntervalSince($0))) } ?? "NA" }

    private func dur(_ s: TimeInterval) -> String {
        let n = Int(s)
        if n < 60 { return "\(n)s" }
        if n < 3600 { return "\(n / 60)m\(n % 60)s" }
        return "\(n / 3600)h\((n % 3600) / 60)m"
    }

    private func rate(_ d: CellDiag, _ now: Date) -> String {
        guard let start = d.firstConnect else { return "NA" }
        let hours = now.timeIntervalSince(start) / 3600
        guard hours > 0.005 else { return "Measuring…" }
        let mb = Double(d.totalBytes) / 1_000_000
        return String(format: "%.1f MB/h", mb / hours)
    }
}

/// Receiver diagnostics, laid out like SEAiq's NMEA/AIS Diagnostics (Sam, 2026-12-20).
struct ReceiverDiagnosticsView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var wifi = HunterWiFi.Answer.checking

    var body: some View {
        let d = store.rxDiag, now = store.tick
        let connected = store.receiverState == .connected
        Form {
            Section("Network") {
                row("Connected", connected ? "Yes" : "No")
                row("Status", status)
                row("Receiver", settings.rxProtocol == .tcp ? "TCP · \(settings.rxHost) : \(settings.rxPort)" : "UDP · Port \(settings.rxPort)")
                row("Wi‑Fi Name", wifiName)
                row("Wi‑Fi Code", wifiCode, sub: "Hardware address of the Wi‑Fi this \(Device.name) is on")
                row("Received Packets", d.packets.formatted(), sub: "Number of messages received so far")
                row("Data Received", d.bytes.formatted(), sub: "Number of bytes transferred so far")
                row("Connection Time", d.connectedAt.map { diagDuration(now.timeIntervalSince($0)) } ?? "NA", sub: "Time connected to receiver")
                row("Idle Time", d.lastData.map { diagDuration(max(0, now.timeIntervalSince($0))) } ?? "NA", sub: "Time since last data received")
            }
            Section("NMEA") {
                row("Total Sentences", d.sentences.formatted(), sub: "Number of NMEA sentences processed")
                row("Valid Sentences", d.valid.formatted(), sub: "Number of NMEA sentences processed without errors")
                row("Sentences with Errors", d.errors.formatted(), sub: "Number of NMEA sentences with errors")
                row("Checksum Errors", d.checksumErrors.formatted(), sub: "Number of sentences with checksum error")
                row("Last Error Sentence", d.lastErrorSentence ?? "NA", sub: "NMEA sentence that generated last error")
                row("Last Error Description", d.lastErrorDescription ?? "NA", sub: "Last NMEA error")
                row("Recognized Prefixes", d.recognized.isEmpty ? "NA" : d.recognized.sorted().joined(separator: ", "))
                row("Unrecognized Prefixes", d.unrecognized.isEmpty ? "NA" : d.unrecognized.sorted().joined(separator: ", "),
                    sub: "List of NMEA prefixes that weren't recognized")
            }
            Section("AIS") {
                row("Targets", store.count(.ais).formatted(), sub: "Ships heard in the last 10 minutes")
                row("Idle Time", d.lastReport.map { diagDuration(max(0, now.timeIntervalSince($0))) } ?? "NA", sub: "Time since last AIS message")
                row("AIS Reports Received", d.reports.formatted())
                row("Texts", d.texts.formatted(), sub: "Number of AIS texts")
                row("Age of Last Text", d.lastText.map { diagDuration(max(0, now.timeIntervalSince($0))) } ?? "NA", sub: "Time since last AIS text")
            }
            Section {
                if d.rawLines.isEmpty {
                    Text("No Data").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(d.rawLines.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            } header: {
                Text("Received Raw Data")
            } footer: {
                Text("Newest line first. Counts start when the app opens.")
            }
        }
        .navigationTitle("Diagnostics")
        .modifier(PageWidth())
        .task {     // asks again every 3 seconds while the page is open, so it follows a change of Wi-Fi
            while !Task.isCancelled {
                HunterWiFi.ask { wifi = $0 }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var wifiName: String { if case let .on(name, _) = wifi { name } else { "NA" } }

    private var wifiCode: String {
        switch wifi {
        case .checking: "Waiting for \(Device.system)…"
        case .on(_, let code): code
        case .nothing: "Not Given by \(Device.system)"
        case .needsLocation: "Requires Precise Location in \(Device.name) Settings"
        }
    }

    private var status: String {
        switch store.receiverState {
        case .off: "Off"
        case .connecting: "Connecting"
        case .connected: "OK"
        case .failed(let why): why
        }
    }

    private func row(_ title: String, _ value: String, sub: String? = nil) -> some View {
        LabeledContent {
            Text(value).monospacedDigit()
        } label: {
            Text(title)
            if let sub { Text(sub) }
        }
    }
}

func diagDuration(_ s: TimeInterval) -> String {
    let n = Int(s)
    if n < 60 { return "\(n)s" }
    if n < 3600 { return "\(n / 60)m\(n % 60)s" }
    return "\(n / 3600)h\((n % 3600) / 60)m"
}

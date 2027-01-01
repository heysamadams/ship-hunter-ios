import SwiftUI

/// The card at the bottom of the iPhone's map without the flight view: the search, or the picked ship. Both have three heights, as in Apple Maps (Sam).
@MainActor @Observable
final class PhoneCard {
    var searchLevel = 0         // of the search; a ship swiped away leaves it at the lowest
    var shipLevel = 0
    var search = ""
    var searching = false       // the keyboard is up
    /// What moves the map's buttons: the search's height or the ship's.
    var level: [Int] { [searchLevel, shipLevel] }

    static let searchLow: CGFloat = 76, searchHalf: CGFloat = 400
    /// From iOS 26 on the system draws a card this low smaller than asked and lets it float, which leaves it about this high above the safe area.
    private static var searchLowTop: CGFloat { if #available(iOS 26.0, *) { 59 } else { searchLow } }

    /// From the safe area up. Full is as high as half for the map, which is behind the card then.
    func cover(ship: Ship?, settings: AppSettings) -> CGFloat {
        guard let ship else { return searchLevel == 0 ? Self.searchLowTop : Self.searchHalf }
        let h = PhoneShipCard.heights(ship, settings)
        return shipLevel == 0 ? h.low : h.half
    }
}

/// iOS's own sheet: on iOS 26 it floats and is Liquid Glass at the two lower heights and solid at the full one, just as Sam asked.
struct PhoneCardView: View {
    @Bindable var card: PhoneCard
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let ship = store.selected
        let heights = ship.map { PhoneShipCard.heights($0, settings) } ?? (PhoneCard.searchLow, PhoneCard.searchHalf)
        let steps: [PresentationDetent] = [.height(heights.0), .height(heights.1), .large]
        // The ship's card has no X (Sam): swiped down to the height of the search, it goes and the search is back.
        let away = PresentationDetent.height(PhoneCard.searchLow)
        let level = Binding(get: { steps[ship == nil ? card.searchLevel : card.shipLevel] },
                            set: { new in
                                if store.selected != nil && new == away { close(); return }
                                guard let i = steps.firstIndex(of: new) else { return }
                                if store.selected == nil { card.searchLevel = i; if i < 2 { card.searching = false } } else { card.shipLevel = i }
                            })
        Group {
            if let ship {
                PhoneShipCard(ship: ship, level: card.shipLevel)
                    .accessibilityAction(.escape) { close() }
            } else {
                PhoneShipList(card: card, short: card.searchLevel == 0) { s in
                    if card.searchLevel == 2 { card.searchLevel = 1 }
                    open(s)
                } station: { s in
                    card.searchLevel = min(1, card.searchLevel)
                    card.searching = false
                    store.followMe = false
                    store.map.show(s.coord, minZoom: 11)
                }
                .padding(.top, 16)
            }
        }
        .presentationDetents(Set(ship == nil ? steps : steps + [away]), selection: level)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: steps[1]))
        .presentationContentInteraction(.resizes)
        .interactiveDismissDisabled()
        .modifier(OldCardBackground(solid: (ship == nil ? card.searchLevel : card.shipLevel) == 2))
        .onChange(of: card.searching) { _, on in if on { card.searchLevel = 2 } }
        // From here while the card is up: the page under it can't show a second sheet.
        .sheet(isPresented: Binding(get: { store.showDataSources && store.phoneCardShows }, set: { store.showDataSources = $0 })) { DataSourcesView() }
        .preferredColorScheme(settings.colorScheme)
    }

    private func close() {
        card.searchLevel = 0
        store.select(nil)
    }

    private func open(_ s: Ship) {
        store.shipList.pick(s)
        if let c = s.report?.coord { store.followMe = false; store.map.show(c) }
    }
}

/// Before iOS 26 there is no Liquid Glass: a frosted card, and solid at the full height.
private struct OldCardBackground: ViewModifier {
    let solid: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content }
        else { content.presentationBackground(solid ? AnyShapeStyle(Color(uiColor: .systemBackground)) : AnyShapeStyle(.regularMaterial)) }
    }
}

/// The search with its own choice of ship types, then the ships tapped last and the ones nearby. Also the ship list of the flight screen.
struct PhoneShipList: View {
    @Bindable var card: PhoneCard
    var short = false        // only the search shows: no need to draw hundreds of ships under the edge
    let pick: (Ship) -> Void
    let station: (PilotStation) -> Void
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool
    @State private var showTypes = false
    @State private var showHidden = false     // the matches of this search whose type is switched off

    private var ink: ReadingInk { ReadingInk(dark: scheme == .dark) }
    private var blue: Color { scheme == .dark ? SH.blueNight : Color(hex: "#007AFF") }
    private var query: String { ShipList.query(card.search) }

    var body: some View {
        let _ = store.tick
        VStack(spacing: 0) {
            // Apple Maps' measures (Sam's screenshot): 44 high, 16 all around at the lowest height, 8 between, each with a glass edge of its own.
            HStack(spacing: 8) { field; typesButton }
                .padding(.horizontal, 16)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if query.isEmpty { lists } else { matches }
                    if settings.cellOn && !store.cellCredits.isEmpty {
                        // Open Waters' terms: credit each source wherever its data appears.
                        Button { store.showDataSources = true } label: {
                            Text("CELL ships: " + store.cellCredits.map(DataSourcesView.name).joined(separator: " · ") + " ⓘ")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(ink.label)
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .onChange(of: card.search) { _, _ in showHidden = false }
        // Downloads only while the list shows, not with just the search at the bottom of the map.
        .task(id: short) { if !short { await store.shipList.keepFresh() } }
        .task(id: short ? "" : card.search) { await store.shipList.findOnline(short ? "" : card.search) }
        .onChange(of: focused) { _, on in card.searching = on }
        .onChange(of: card.searching) { _, on in if !on { focused = false } }
    }

    // MARK: Search and types

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(ink.value)
            TextField("Search Ships", text: $card.search, prompt: Text("Search Ships").foregroundStyle(ink.label))
                .font(.system(size: 17, weight: .medium)).foregroundStyle(ink.value)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !card.search.isEmpty {
                Button { card.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(ink.label).frame(width: 30, height: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .liquidGlass(22)
        .onTapGesture { focused = true }
    }

    /// Only for this list and the search; the ships on the map have their own choice in Settings, as on the iPad (Sam).
    private var typesButton: some View {
        Button { showTypes = true } label: {
            // Blue while some types are off, so nobody wonders where a ship is.
            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(settings.hiddenInList.isEmpty ? ink.value : blue)
                .frame(width: 44, height: 44)
                .liquidGlass(22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ship Types")
        .accessibilityValue(settings.hiddenInList.isEmpty ? "All" : "\(ShipType.allCases.count - settings.hiddenInList.count) of \(ShipType.allCases.count)")
        .popover(isPresented: $showTypes) {
            types.presentationCompactAdaptation(.popover).preferredColorScheme(settings.colorScheme)
        }
    }

    private var types: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    Text("Ship Types").font(.system(size: 15, weight: .bold)).foregroundStyle(ink.label)
                    Spacer()
                    Button(settings.hiddenInList.isEmpty ? "Deselect All" : "Select All") {
                        settings.hiddenInList = settings.hiddenInList.isEmpty ? Set(ShipType.allCases) : []
                    }
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(blue)
                }
                .frame(height: 44)
                ForEach(ShipType.allCases) { t in
                    let on = !settings.hiddenInList.contains(t)
                    Button {
                        if on { settings.hiddenInList.insert(t) } else { settings.hiddenInList.remove(t) }
                    } label: {
                        HStack(spacing: 12) {
                            Circle().fill(Color(hex: t.hex)).frame(width: 14, height: 14)
                            Text(t.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(ink.value)
                            Spacer()
                            Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundStyle(blue).opacity(on ? 1 : 0)
                        }
                        .frame(height: 44)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) { rule }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 288, height: CGFloat(ShipType.allCases.count + 1) * 44 + 12)
    }

    // MARK: Ships

    /// A ship can stand in two parts of the list, and a tap on its star moves it from one to another. A lazy stack needs its own id for
    /// each place: with the ship's number alone it kept drawing the old row, with the old star.
    private struct Row: Identifiable { let id: String; let ship: Ship }
    private func part(_ name: String, _ ships: [Ship]) -> [Row] { ships.map { Row(id: "\(name)\($0.id)", ship: $0) } }

    /// The starred ones and the ones you've tapped last (Sam), then everything around.
    @ViewBuilder private var lists: some View {
        let all = store.shipList.listing(sort: .distance).rows
        let starred = all.filter { store.shipList.isStarred($0.id) }
        let near = all.filter { !store.shipList.isStarred($0.id) }
        let recent = store.shipList.listing(sort: .recent).rows.filter { !store.shipList.isStarred($0.id) }.prefix(3)
        if !starred.isEmpty {
            title("Starred Ships")
            ForEach(part("starred", starred)) { r in row(r.ship) }
        }
        if !recent.isEmpty {
            HStack {
                title("Recent Ships")
                Spacer()
                Button("Clear") { store.clearRecent() }.font(.system(size: 15, weight: .bold)).foregroundStyle(blue).padding(.top, 8)
            }
            ForEach(part("recent", Array(recent))) { r in row(r.ship) }
        }
        title(store.liveMe == nil ? "Ships" : "Ships Nearby")
        if near.isEmpty { note("No Ships Yet") }
        ForEach(part("near", short ? Array(near.prefix(8)) : near)) { r in row(r.ship) }
    }

    @ViewBuilder private var matches: some View {
        let q = query
        let shown = store.shipList.listing(search: card.search, sort: .distance, showHidden: showHidden)
        let stations = PilotStation.all.filter { $0.code.lowercased().hasPrefix(q) || $0.place.lowercased().contains(q) }.sorted { $0.code < $1.code }
        Color.clear.frame(height: 8)
        ForEach(stations, id: \.code) { s in stationRow(s) }
        ForEach(part("found", shown.rows)) { r in row(r.ship) }
        if !shown.online.isEmpty {
            title("Found Online")
            ForEach(part("online", shown.online.map(\.ship))) { r in row(r.ship, near: shown.online.first { $0.id == r.ship.id }?.near) }
        }
        if shown.hidden > 0 {
            // A ship picked from here stays on the map while it's selected, whatever its type.
            Button { showHidden = true } label: {
                Text("\(shown.hidden) \(shown.hidden == 1 ? "Match" : "Matches") Hidden by Vessel Type · Show")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(blue)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if shown.rows.isEmpty && shown.online.isEmpty && stations.isEmpty {
            note(nothing)
        }
    }

    private var nothing: String {
        switch store.shipList.online {
        case .running: return "Searching Online…"
        case .failed: return "No Ships Found · Can't Search Online Now"
        case .none, .done: return "No Ships Found"
        }
    }

    private var rule: some View { Rectangle().fill(Color.primary.opacity(0.13)).frame(height: 1) }
    private func title(_ t: String) -> some View {
        Text(t).font(.system(size: 20, weight: .heavy)).foregroundStyle(ink.value).padding(.top, 14).padding(.bottom, 8)
    }
    private func note(_ t: String) -> some View {
        Text(t).font(.system(size: 16, weight: .semibold)).foregroundStyle(ink.label).frame(maxWidth: .infinity).padding(24)
    }

    /// `near` is for a ship found online by its name: where it is, instead of what it's doing.
    private func row(_ s: Ship, near: String? = nil) -> some View {
        let f = Fmt(s: settings), moving = (s.report?.sog ?? 0) >= 0.5, sp = f.speed(s.report?.sog ?? 0)
        return Button { card.searching = false; pick(s) } label: {
            line(s.displayName, s.type.title + " · " + (near ?? (moving ? "\(sp.0) \(sp.1)" : s.stoppedText)) + " · ", old: s.isOld, age: f.ago(s.age), to: store.gpsLost ? nil : store.distanceNM(to: s), f) {
                PhoneShipBadge(ship: s, size: 36)
            }
            .padding(.trailing, PhoneStar.width - 10)
            .overlay(alignment: .top) { rule }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { PhoneStar(ship: s).offset(x: 10) }      // on top of the row, which is a button itself
    }

    private func stationRow(_ s: PilotStation) -> some View {
        Button { card.searching = false; station(s) } label: {
            line(s.code, "Pilot Station · " + s.place, old: false, age: "", to: store.liveMe.map { Nav.distanceNM($0.coord, s.coord) }, Fmt(s: settings)) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 20, weight: .semibold)).foregroundStyle(ink.value).frame(width: 36, height: 36)
            }
            .overlay(alignment: .top) { rule }
        }
        .buttonStyle(.plain)
    }

    private func line<Badge: View>(_ name: String, _ about: String, old: Bool, age: String, to nm: Double?, _ f: Fmt, @ViewBuilder badge: () -> Badge) -> some View {
        HStack(spacing: 11) {
            badge()
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 17, weight: .heavy)).foregroundStyle(ink.value).minimumScaleFactor(0.7)
                (Text(about).foregroundStyle(ink.label) + Text(age).foregroundStyle(old ? Color(hex: "#D9480F") : ink.label))
                    .font(.system(size: 13, weight: .medium)).minimumScaleFactor(0.8)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let nm {
                let d = f.dist(nm)
                Text("\(d.0) \(d.1)").font(.system(size: 18, weight: .heavy).monospacedDigit()).foregroundStyle(ink.value).fixedSize()
            }
        }
        .frame(height: 59)
        .contentShape(Rectangle())
    }
}

/// As in the iPad's ship list: starred ships stay at the top (Sam). A view of its own, so it fills in the moment it's tapped.
private struct PhoneStar: View {
    static let width: CGFloat = 46
    let ship: Ship
    var width = PhoneStar.width
    var height: CGFloat = 59
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let on = store.shipList.isStarred(ship.id)
        Button { withAnimation(.snappy(duration: 0.3)) { store.shipList.toggleStar(ship) } } label: {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(on ? Color(hex: "#FFB300") : ReadingInk(dark: scheme == .dark).label.opacity(0.7))
                .frame(width: width, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Remove Star from \(ship.displayName)" : "Star \(ship.displayName)")
    }
}

/// The picked ship without the flight view: no bearing, distance or time to it, "because none of that's relevant if you're not flying" (Sam).
/// Low: who it is, HDG, COG, SOG, and when it's at a pilot station. Swiped up once, true headings and the voyage; twice, everything it sends about itself.
struct PhoneShipCard: View {
    let ship: Ship
    let level: Int
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    private var ink: ReadingInk { ReadingInk(dark: scheme == .dark) }

    private static let rowHeight: CGFloat = 38, titleHeight: CGFloat = 40, lineHeight: CGFloat = 22

    /// The two lower heights, from the safe area up.
    static func heights(_ ship: Ship, _ settings: AppSettings) -> (low: CGFloat, half: CGFloat) {
        let line: CGFloat = ship.phoneLine(settings) == nil ? 0 : lineHeight
        let top: CGFloat = 20 + 44 + line + 10 + 56, station: CGFloat = ship.report == nil ? 0 : 10 + 56, tru: CGFloat = 45, end: CGFloat = 10
        let low = top + (settings.showTrueHeadings ? tru : 0) + station + end
        let voyage = CGFloat(voyage(ship).count)
        // A ship that says nothing about its voyage shows the first lines about itself there.
        return (low, top + tru + station + titleHeight + (voyage == 0 ? 3 : voyage) * rowHeight + end)
    }

    /// Only where there is a pilot station to count down to.
    private static func canFollow(_ s: Ship) -> Bool { !StationAhead.around(s).isEmpty }

    static func voyage(_ s: Ship) -> [(String, String)] {
        var rows: [(String, String)] = []
        if let r = s.route {
            if r.bothWays { rows.append(("Route", (r.from + [r.to]).filter { !$0.isEmpty }.joined(separator: " ↔ "))) }
            else {
                if !r.from.isEmpty { rows.append(("From", r.from.joined(separator: " → "))) }
                if !r.to.isEmpty { rows.append(("To", r.to)) }
            }
        }
        if let a = Anchorage.of(s)?.name { rows.append(("Anchorage", a)) }
        if let d = s.more.draught { rows.append(("Draught", String(format: "%.1f m", d))) }
        return rows
    }

    private var about: [(String, String)] {
        var rows = [("Type", ship.type.title)]
        switch (ship.length, ship.more.beam) {
        case let (l?, b?): rows.append(("Size", String(format: "%.0f × %.0f m", l, b)))
        case let (l?, nil): rows.append(("Length", String(format: "%.0f m", l)))
        default: break
        }
        if let f = Flag.name(mmsi: ship.id) { rows.append(("Flag", f)) }
        if let c = ship.more.callSign { rows.append(("Call Sign", c)) }
        rows.append(("MMSI", String(ship.id)))
        if let i = ship.more.imo { rows.append(("IMO", String(i))) }
        if let c = ship.report?.coord { rows.append(("Position", Fmt(s: settings).coord(c))) }
        return rows
    }

    var body: some View {
        let _ = store.tick      // every second, for the age
        let showTrue = level > 0 || settings.showTrueHeadings
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                header
                // Its own line, so the star and Follow leave the ship's name enough room.
                if let line = ship.phoneLine(settings) {
                    Text(line).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink.label).lineLimit(1).minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.lineHeight, alignment: .bottom)
                }
            }
            ScrollView {
                VStack(spacing: 10) {
                    GeometryReader { g in PhoneShipReadings(ship: ship, showTrue: showTrue, size: .phone(width: g.size.width + 32)) }
                        .frame(height: showTrue ? 101 : 56)
                    if ship.report != nil { stationRow.frame(height: 56) }
                    VStack(spacing: 0) {
                        let v = Self.voyage(ship)
                        if !v.isEmpty { section("Voyage", v) }
                        section("Ship", about)
                    }
                    .padding(.top, -4)
                }
                .padding(.bottom, 24)
            }
            .scrollDisabled(level < 2)      // lower down a swipe changes the card's height
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 16).padding(.top, 20)
        .animation(.snappy(duration: 0.25), value: showTrue)
    }

    private var header: some View {
        let f = Fmt(s: settings), age = f.age(ship.age)
        return HStack(spacing: 10) {
            PhoneShipBadge(ship: ship, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(ship.displayName).font(.system(size: 20, weight: .heavy)).foregroundStyle(ink.value).minimumScaleFactor(0.6)
                // Small: out of the aircraft it isn't critical (Sam).
                HStack(spacing: 5) {
                    Text(ship.source == .ais ? "AIS" : "CELL").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                        .padding(.horizontal, 4).frame(height: 15)
                        .background(ship.source == .ais ? SH.ais : SH.cell, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text("\(age.0) \(age.1 == "m" ? "min" : age.1)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(ship.isOld ? Color(hex: "#D9480F") : ink.label)
                }
                .fixedSize()
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                PhoneStar(ship: ship, width: 34, height: 44).padding(.trailing, -4)      // can be starred from here too (Sam)
                if Self.canFollow(ship) { followButton }
            }
        }
        .frame(height: 44)
    }

    /// The pilot station, the minutes until the ship is there, and the local time it will be then (Sam).
    private var stationRow: some View {
        GeometryReader { g in
            let size = ReadingSize.phone(width: g.size.width + 32), f = Fmt(s: settings)
            let hours = PhoneStationMenu.hours(ship, store.pickedStation(for: ship.id)), time = f.toStation(hours: hours)
            let eta = hours.flatMap { $0 < 24 ? f.local(Date.now.addingTimeInterval($0 * 3600)) : nil }
            if PhoneStationMenu.shows(ship, store) {
                HStack(alignment: .top, spacing: 0) {
                    PhoneReading("Station", size: size) { PhoneStationMenu(ship: ship, size: size) }
                    Spacer(minLength: 4)
                    PhoneReading("Time", size: size) { ReadingPill(value: time.0, cap: .unit(time.1), size: size) }
                    Spacer(minLength: 4)
                    PhoneReading("ETA", size: size) { ReadingPill(value: eta?.time ?? "–", cap: .unit((eta?.half ?? "").trimmingCharacters(in: .whitespaces)), size: size) }
                }
            } else {
                Text("No Pilot Stations Nearby").font(.system(size: 15, weight: .semibold)).foregroundStyle(ink.label)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Follow mode (Sam): the map stays on the ship, and its time shows on the Lock Screen and at the top of the iPhone until it's tapped again.
    private var followButton: some View {
        let on = store.follow.follows(ship.id)
        return Button { store.follow.toggle(ship) } label: {
            Image(systemName: on ? "location.fill.viewfinder" : "location.viewfinder").font(.system(size: 20, weight: .semibold))
                .foregroundStyle(on ? .white : ink.value)
                .frame(width: 44, height: 44)
                .background(on ? AnyShapeStyle(SH.ais) : AnyShapeStyle(Color.primary.opacity(0.12)), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Stop Following \(ship.displayName)" : "Follow \(ship.displayName)")
    }

    private func section(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 19, weight: .heavy)).foregroundStyle(ink.value)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.titleHeight, alignment: .bottom)
            ForEach(Array(rows.enumerated()), id: \.element.0) { i, r in
                HStack(spacing: 12) {
                    Text(r.0).fontWeight(.semibold).foregroundStyle(ink.label)
                    Spacer(minLength: 0)
                    Text(r.1).fontWeight(.bold).foregroundStyle(ink.value).minimumScaleFactor(0.6).textSelection(.enabled)
                }
                .font(.system(size: 16.5)).lineLimit(1)
                .frame(height: Self.rowHeight)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.primary.opacity(0.11)).frame(height: 1) } }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The flight screen's ship list: the same search as a whole page, opened from the Live button. A pilot station picked here gets Direct-To.
struct PhoneShipPage: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var card = PhoneCard()

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                GlassIconButton(name: "Back to Map", size: ReadingSize(width: 744), round: true, action: { store.screen = .map }) {
                    Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold)).foregroundStyle(ReadingInk(dark: scheme == .dark).value)
                }
                Text("Ships").font(.system(size: 26, weight: .heavy)).foregroundStyle(ReadingInk(dark: scheme == .dark).value)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            PhoneShipList(card: card) { s in
                store.shipList.pick(s)
                if let c = s.report?.coord { store.followMe = false; store.map.show(c) }
                store.screen = .map
            } station: { s in
                store.map.opensHere = false
                store.goDirect(to: s)
                store.screen = .map
            }
        }
        .padding(.top, 8)
        .background { Color(uiColor: .systemBackground).ignoresSafeArea() }
    }
}

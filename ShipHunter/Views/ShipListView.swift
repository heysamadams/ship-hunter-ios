import SwiftUI

enum ShipSort: String, CaseIterable, Identifiable {
    case distance = "Distance", alphabetical = "A–Z", recent = "Recent"
    var id: String { rawValue }
}

/// The prototype's Ships screen (data-v="ships"):
/// header = round glass back button | "Ships" + "n of N Ships, by distance" | AIS n / CELL n count pills
/// bar    = search field | Distance · A–Z · Recent segmented | vessel type dropdown
/// list   = one column of glass cards: badge (old = faded, dashed ring, "x min" tag) | name, status line | distance
struct ShipListView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var search = ""
    @State private var sort: ShipSort = .distance
    @State private var showTypes = false
    @State private var showHidden = false     // the matches of this search whose type is switched off

    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? Color(hex: "#F2F3F5") : Color(hex: "#0B2545") }
    private var muted: Color { dark ? Color(hex: "#A9AFB7") : Color(hex: "#5E6875") }
    private var field: Color { dark ? Color(hex: "#1C232C") : .white }
    private var fieldEdge: Color { dark ? Color.white.opacity(0.1) : Color(red: 18/255, green: 28/255, blue: 40/255).opacity(0.12) }

    var body: some View {
        GeometryReader { geo in page(sideways: ReadingSize.sideways(geo)) }
    }

    /// With the iPad on its side the list stays as wide as upright, in the middle.
    private func page(sideways: Bool) -> some View {
        let f = Fmt(s: settings)
        let _ = store.tick
        let list = rows, left = hiddenMatches
        let total = store.ships.values.filter { $0.report != nil }.count
        return ZStack(alignment: .top) {
            // The map stays behind the page, frosted, so the glass has something to bend.
            Rectangle().fill(.ultraThinMaterial)
                .overlay((dark ? Color.black.opacity(0.45) : Color(hex: "#F2F2F7").opacity(0.55)))
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    header(count: list.count, total: total)
                    bar
                        .zIndex(2)
                    LazyVStack(spacing: 10) {
                        ForEach(foundStations, id: \.code) { s in stationCard(s, f) }
                        ForEach(list) { s in card(s, f) }
                        if left > 0 {
                            // A ship picked from here stays on the map while it's selected, whatever its type.
                            Button { showHidden = true } label: {
                                Text("\(left) \(left == 1 ? "Match" : "Matches") Hidden by Vessel Type · Show")
                                    .font(.system(size: 17, weight: .bold)).foregroundStyle(ink)
                                    .frame(maxWidth: .infinity).padding(16)
                                    .liquidGlass(24)
                            }
                            .buttonStyle(.plain)
                        } else if list.isEmpty && !query.isEmpty && foundStations.isEmpty {
                            Text("No Ships Found")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(muted)
                                .frame(maxWidth: .infinity).padding(24)
                        }
                        if settings.cellOn && !store.cellCredits.isEmpty {
                            // Open Waters' terms: credit each source wherever its data appears.
                            Button { store.showDataSources = true } label: {
                                Text("CELL ships: " + store.cellCredits.map(DataSourcesView.name).joined(separator: " · ") + " ⓘ")
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
                                    .frame(maxWidth: .infinity).padding(.top, 6)
                            }
                            .buttonStyle(.plain)
                        }
                        if sort == .recent && query.isEmpty {
                            if list.isEmpty {
                                Text("None Yet · Ships You Open Show Here")
                                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(muted)
                                    .frame(maxWidth: .infinity).padding(24)
                            } else {
                                Button { store.clearRecent() } label: {
                                    Text("Clear Recent").font(.system(size: 17, weight: .bold)).foregroundStyle(SH.redText(dark))
                                        .frame(maxWidth: .infinity).padding(16)
                                        .liquidGlass(24)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 120)
                }
                .frame(maxWidth: sideways ? 744 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .onChange(of: search) { _, _ in showHidden = false }
    }

    // MARK: Header

    private func header(count: Int, total: Int) -> some View {
        HStack(spacing: 14) {
            Button { store.screen = .map } label: {
                Canvas { ctx, size in
                    let k = size.width / 24
                    var p = Path()
                    p.move(to: CGPoint(x: 14.5 * k, y: 5 * k)); p.addLine(to: CGPoint(x: 7.5 * k, y: 12 * k)); p.addLine(to: CGPoint(x: 14.5 * k, y: 19 * k))
                    ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.4 * k, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 24, height: 24).offset(x: -2)
                .foregroundStyle(dark ? Color.white : Color.black)
                .frame(width: 52, height: 52)
                .liquidGlass(26)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Map")

            VStack(alignment: .leading, spacing: 2) {
                Text("Ships").font(.system(size: 30, weight: .heavy)).tracking(-0.6).foregroundStyle(ink)
                Text("\(count) of \(total) Ships" + (sort == .alphabetical ? ", A to Z" : sort == .recent ? ", recently viewed" : ", by distance"))
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                countPill(.ais)
                countPill(.cell)
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
    }

    private func countPill(_ src: Source) -> some View {
        let n = store.ships.values.filter { $0.source == src && $0.report != nil }.count
        return HStack(spacing: 7) {
            chip(src, size: 11, padH: 7, padV: 3)
            Text("\(n)").font(.system(size: 22, weight: .heavy).monospacedDigit()).foregroundStyle(ink)
        }
        .padding(.horizontal, 14).frame(height: 48)
        .liquidGlass(24)
    }

    // MARK: Search, sort, vessel types

    private var bar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold)).foregroundStyle(muted)
                TextField("Search Ships", text: $search)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(ink)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(muted) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).frame(height: barH)
            .liquidGlass(barH / 2)

            sortControl

            Button { showTypes.toggle() } label: {
                HStack(spacing: 8) {
                    Text(settings.hiddenInList.isEmpty ? "All Vessel Types" : "\(ShipType.allCases.count - settings.hiddenInList.count) Vessel Types")
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(ink).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundStyle(Color(hex: "#6E737A"))
                }
                .padding(.leading, 18).padding(.trailing, 16).frame(height: barH)
                .liquidGlass(barH / 2)
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                if showTypes { typePopup.fixedSize().offset(y: barH + 8) }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 14)
    }

    private let barH: CGFloat = 48

    /// Distance · A–Z · Recent as a glass capsule the same height as the search field,
    /// with the chosen option on a sliding glass pill.
    @Namespace private var segNS
    private var sortControl: some View {
        HStack(spacing: 0) {
            ForEach(ShipSort.allCases) { o in
                let on = sort == o
                Button { withAnimation(.snappy(duration: 0.25)) { sort = o } } label: {
                    Text(o.rawValue)
                        .font(.system(size: 16, weight: on ? .bold : .semibold))
                        .foregroundStyle(on ? ink : muted)
                        .padding(.horizontal, 18).frame(height: barH - 8)
                        .background {
                            if on {
                                Color.clear.modifier(PillBody(shape: Capsule()))
                                    .matchedGeometryEffect(id: "seg", in: segNS)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .frame(height: barH)
        .liquidGlass(barH / 2)
        .fixedSize()
    }

    private var typePopup: some View {
        VStack(spacing: 0) {
            HStack {
                Text("VESSEL TYPES").font(.system(size: 13, weight: .bold)).tracking(0.8).foregroundStyle(muted)
                Spacer()
                Button(settings.hiddenInList.isEmpty ? "Deselect All" : "Select All") {
                    settings.hiddenInList = settings.hiddenInList.isEmpty ? Set(ShipType.allCases) : []
                }
                .font(.system(size: 15, weight: .bold)).foregroundStyle(Color(hex: "#0A84FF"))
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            ForEach(ShipType.allCases) { t in
                let on = !settings.hiddenInList.contains(t)
                Button {
                    if on { settings.hiddenInList.insert(t) } else { settings.hiddenInList.remove(t) }
                } label: {
                    HStack(spacing: 12) {
                        Circle().fill(Color(hex: t.hex)).frame(width: 14, height: 14)
                        Text(t.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(ink)
                        Spacer()
                        Toggle("", isOn: .constant(on)).labelsHidden().allowsHitTesting(false).tint(Color(hex: "#34C759"))
                    }
                    .padding(.horizontal, 20).frame(minHeight: 56)
                    .contentShape(Rectangle())
                    .overlay(alignment: .top) { (dark ? Color.white.opacity(0.07) : Color(red: 18/255, green: 24/255, blue: 32/255).opacity(0.07)).frame(height: 1) }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .frame(width: 320)
        .background(dark ? Color.black.opacity(0.35) : Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .liquidGlass(22)
    }

    // MARK: Rows

    private var query: String { search.trimmingCharacters(in: .whitespaces).lowercased() }
    private var found: [Ship] {
        let q = query
        return store.ships.values.filter {
            $0.report != nil && (q.isEmpty || $0.displayName.lowercased().contains(q) || String($0.id).contains(q))
        }
    }
    /// A search finds pilot stations too, by code or place, to go Direct-To one that is off the screen.
    private var foundStations: [PilotStation] {
        let q = query
        return q.isEmpty ? [] : PilotStation.all.filter { $0.code.lowercased().hasPrefix(q) || $0.place.lowercased().contains(q) }.sorted { $0.code < $1.code }
    }
    /// Its type is switched off, in Settings or in this page's own list of types.
    private func typeIsOff(_ s: Ship) -> Bool { settings.hiddenTypes.contains(s.type) || settings.hiddenInList.contains(s.type) }
    private var hiddenMatches: Int { query.isEmpty || showHidden || sort == .recent ? 0 : found.filter(typeIsOff).count }

    private var rows: [Ship] {
        var list = found
        if query.isEmpty || !showHidden { list = list.filter { !typeIsOff($0) } }
        switch sort {
        case .distance: list.sort { (store.distanceNM(to: $0) ?? .infinity) < (store.distanceNM(to: $1) ?? .infinity) }
        case .alphabetical: list.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case .recent:
            var idx: [Int: Int] = [:]
            for (i, id) in store.recent.enumerated() where idx[id] == nil { idx[id] = i }
            list = list.filter { idx[$0.id] != nil }.sorted { (idx[$0.id] ?? 0) < (idx[$1.id] ?? 0) }
        }
        return list
    }

    private func stationCard(_ s: PilotStation, _ f: Fmt) -> some View {
        Button {
            showTypes = false
            store.map.opensHere = false
            store.goDirect(to: s)
            store.screen = .map
        } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.code).font(.system(size: 22, weight: .heavy)).foregroundStyle(ink)
                    Text("Pilot Station · " + s.place + (s.note.map { " · " + $0 } ?? ""))
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let me = store.liveMe {
                    let x = f.dist(Nav.distanceNM(me.coord, s.coord))
                    Text("\(x.0) \(x.1)").font(.system(size: 24, weight: .heavy).monospacedDigit()).foregroundStyle(ink)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(minHeight: 92)
            .liquidGlass(26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func card(_ s: Ship, _ f: Fmt) -> some View {
        let moving = (s.report?.sog ?? 0) >= 0.5
        let sp = f.speed(s.report?.sog ?? 0)
        return Button {
            showTypes = false
            store.select(s.id)
            if let c = s.report?.coord { store.followMe = false; store.map.show(c) }
            store.screen = .map
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    ShipBadge(ship: s, size: 52)
                        .grayscale(s.isOld ? 0.7 : 0)
                    if s.isOld {
                        Circle().strokeBorder(Color(hex: "#D9480F"), style: StrokeStyle(lineWidth: 2.5, dash: [5, 4]))
                            .frame(width: 58, height: 58)
                        Text("\(Int(s.age / 60)) min")
                            .font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                            .frame(width: 44).padding(.vertical, 1)
                            .background(Color(hex: "#D9480F"), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .offset(y: 28)
                    }
                }
                .frame(width: 56, height: 56)

                VStack(alignment: .leading, spacing: 3) {
                    Text(s.displayName).font(.system(size: 22, weight: .heavy)).tracking(-0.2).foregroundStyle(ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 7) {
                        Circle().fill(moving ? SH.green : (dark ? Color(hex: "#6B7178") : Color(hex: "#98A0A9"))).frame(width: 9, height: 9)
                        Text(s.type.title + " · " + (moving ? "\(sp.0) \(sp.1)" : s.stoppedText))
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(muted).lineLimit(1)
                        chip(s.source, size: 10, padH: 6, padV: 2).padding(.leading, 4)
                        Text(f.ago(s.age)).font(.system(size: 14, weight: s.isOld ? .bold : .regular))
                            .foregroundStyle(s.isOld ? Color(hex: "#D9480F") : muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !store.gpsLost, let d = store.distanceNM(to: s) {
                    let x = f.dist(d)
                    Text("\(x.0) \(x.1)").font(.system(size: 24, weight: .heavy).monospacedDigit()).foregroundStyle(ink)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(minHeight: 92)
            .liquidGlass(26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chip(_ src: Source, size: CGFloat, padH: CGFloat, padV: CGFloat) -> some View {
        Text(src == .ais ? "AIS" : "CELL")
            .font(.system(size: size, weight: .heavy)).tracking(size * 0.06)
            .foregroundStyle(.white)
            .padding(.horizontal, padH).padding(.vertical, padV)
            .background(src == .ais ? SH.ais : SH.cell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

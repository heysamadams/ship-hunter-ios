import SwiftUI

/// gPad's other side: the flight log, with the columns in Sam's order (2026-12-26): up, down, flt, air, landings, hoists, starts, location.
/// One line for each landing. A thick line begins a new start; its up shows only there, as staying running has none, and its flight time on its last landing.
/// The + adds a hoist to its line, a tap anywhere else on the line opens the page to correct it, and the day's totals are under their columns.
struct FlightLogView: View {
    let log: FlightLog
    @Binding var day: Date?        // nil = today
    @Binding var fixing: UUID?
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    private var ink: ReadingInk { ReadingInk(dark: scheme == .dark) }
    private var blue: Color { scheme == .dark ? SH.blueNight : Color(hex: "#007AFF") }
    private static var margin: CGFloat { Device.phone ? 12 : 16 }

    /// Location gets the width that's left.
    private enum Column: String, CaseIterable {
        case up, down, flt, air, landings, hoists, starts
        @MainActor var width: CGFloat {
            guard !Device.phone else { return phoneWidth * Self.phoneScale }
            return switch self {
            case .up: 80
            case .down: 82
            case .flt: 66
            case .air: 68
            case .landings: 74
            case .hoists: 86
            case .starts: 58
            }
        }
        /// On the iPhone they fill the width, and the location goes on a line of its own under them.
        private var phoneWidth: CGFloat {
            switch self {
            case .up, .down: 59
            case .flt: 46
            case .air: 52
            case .landings: 48
            case .hoists: 64
            case .starts: 50
            }
        }
        @MainActor private static let phoneScale = (UIScreen.main.bounds.width - 24) / 378      // always upright
        var title: String { Device.phone && self == .landings ? "ldgs" : rawValue }
    }

    var body: some View {
        GeometryReader { g in
            let low = g.size.height < 260 && g.size.width >= 800     // low and wide: the totals go beside the list
            // Every second while something counts, so the minutes turn over together with the timer row.
            TimelineView(.periodic(from: log.timing(at: .now)?.airStart ?? .now, by: log.open(at: .now) == nil && log.timing(at: .now) == nil ? 60 : 1)) { t in
                if let leg = log.leg(fixing) {
                    LandingPage(log: log, leg: leg, low: low, width: g.size.width, now: t.date)
                } else if low {
                    HStack(spacing: 0) {
                        list(t.date)
                        line.frame(width: 1)
                        sideTotals(t.date).frame(width: 260)
                    }
                } else {
                    VStack(spacing: 0) {
                        list(t.date)
                        line.frame(height: 1)
                        totalLine(t.date)
                    }
                }
            }
        }
    }

    private var line: some View { Rectangle().fill(Color.primary.opacity(0.12)) }

    // MARK: - The lines

    private func list(_ now: Date) -> some View {
        let starts = log.starts(on: day ?? log.today(at: now))
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Column.allCases, id: \.self) { c in head(c.title).frame(width: c.width) }
                if !Device.phone { head("location").padding(.leading, 10).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(.horizontal, Self.margin).frame(height: 30)
            if starts.isEmpty {
                Text("No Flights Today").font(.system(size: 18, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(starts) { s in
                                ForEach(s.legs) { l in
                                    row(l, s, now)
                                        .overlay(alignment: .top) { divider(first: l.id == s.id, top: s.id == starts.first?.id) }
                                }
                                if s.legs.count > 1 { flightTotal(s, now) }
                            }
                            Color.clear.frame(height: 0).id("end")
                        }
                    }
                    .onAppear { scroll.scrollTo("end", anchor: .bottom) }
                    .onChange(of: starts.last?.legs.last?.id) { scroll.scrollTo("end", anchor: .bottom) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func head(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: Device.phone ? 11 : 13, weight: .bold)).foregroundStyle(ink.label).lineLimit(1).minimumScaleFactor(0.8)
    }

    /// Thick where a new start begins; thin, and clear of the empty Up, between its landings.
    @ViewBuilder private func divider(first: Bool, top: Bool) -> some View {
        if first && !top { Rectangle().fill(ink.label.opacity(0.55)).frame(height: 3) }
        else { line.frame(height: 1).padding(.leading, first ? 0 : Self.margin + Column.up.width) }
    }

    private func row(_ l: Leg, _ s: FlightLog.Start, _ now: Date) -> some View {
        let open = log.open(at: now)?.id == l.id, first = l.id == s.id, last = l.id == s.legs.last?.id
        return columns {
            time(l.up, blank: !first).frame(width: Column.up.width)
            time(l.down).frame(width: Column.down.width)
            number(s.legs.count == 1 ? tenths(log.flightMinutes(s, at: now)) : "").frame(width: Column.flt.width)
            number(log.airMinutes(l, at: now).map(FlightLog.hm) ?? "–").frame(width: Column.air.width)
            number(l.down == nil ? "" : "\(l.landings)").frame(width: Column.landings.width)
            hoists(l).frame(width: Column.hoists.width)
            number(l.up == nil ? "" : "1").frame(width: Column.starts.width)
        } place: {
            location(l, open: open)
        }
        .foregroundStyle(ink.value)
        .padding(.horizontal, Self.margin)
        .frame(minHeight: 50)
        .overlay(alignment: .leading) {
            if s.legs.count > 1 {
                FlightLine(first: first, last: last, middle: Device.phone ? Self.phoneRow / 2 : nil)
                    .stroke(ink.label, lineWidth: 2.5)
                    .frame(width: Column.flt.width)
                    .padding(.leading, Self.margin + Column.up.width + Column.down.width)
                    .allowsHitTesting(false)
            }
        }
        .background(open ? SH.ais.opacity(0.22) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { fixing = l.id }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the page to correct it")
    }

    /// Under a start with more than one landing: a rule, and what it adds up to (Sam's sketch, 2026-12-27).
    /// Flt is in tenths, Air in minutes: only the day's is in tenths (Sam).
    private func flightTotal(_ s: FlightLog.Start, _ now: Date) -> some View {
        columns {
            Color.clear.frame(width: Column.up.width + Column.down.width, height: 1)
            number(tenths(log.flightMinutes(s, at: now))).frame(width: Column.flt.width)
            number(log.airMinutes(s, at: now).map(FlightLog.hm) ?? "–").frame(width: Column.air.width)
            number("\(s.legs.reduce(0) { $0 + $1.landings })").frame(width: Column.landings.width)
            number("\(s.legs.reduce(0) { $0 + $1.hoists })").frame(width: Column.hoists.width)
            number(s.up == nil ? "" : "1").frame(width: Column.starts.width)
        } place: {
            route(s)
        }
        .foregroundStyle(ink.value)
        .padding(.horizontal, Self.margin)
        .frame(minHeight: 46)
        .overlay(alignment: .top) { Rectangle().fill(ink.label).frame(height: 2).padding(.leading, Self.margin + Column.up.width) }
    }

    private static let phoneRow: CGFloat = 36

    /// One line with the location at its end, or under it on the iPhone.
    @ViewBuilder private func columns<C: View, P: View>(@ViewBuilder _ cells: () -> C, @ViewBuilder place: () -> P) -> some View {
        if Device.phone {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0, content: cells).frame(height: Self.phoneRow)
                place().padding(.leading, 8).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(spacing: 0) {
                cells()
                place().padding(.leading, 10).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func tenths(_ minutes: Int?) -> String { minutes.map(FlightLog.tenths).map(FlightLog.hours) ?? "–" }

    private func number(_ s: String, _ small: String = "") -> some View {
        (Text(s).font(.system(size: Device.phone ? 18 : 23, weight: .heavy).monospacedDigit()) + Text(small).font(.system(size: Device.phone ? 10 : 13, weight: .bold)))
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 2)
    }

    private func time(_ t: Date?, blank: Bool = false) -> some View {
        let clock = t.map { Fmt(s: settings).local($0) }
        return number(clock?.time ?? (blank ? "" : "–"), clock?.half ?? "")
    }

    /// An arrow and where it landed (Sam). On the first line of a start, where it lifted off goes before the arrow.
    @ViewBuilder private func location(_ l: Leg, open: Bool) -> some View {
        let landed = l.down == nil ? nil : l[.down], other = open ? "In the Air" : "–"
        if l.up != nil, let lift = l.upSpot {
            route(lift, landed, other)
        } else if landed != nil {
            HStack(spacing: 6) { arrow; place(landed, other, lines: 2) }
        } else {
            place(nil, other, lines: 2)
        }
    }

    /// The whole flight: where it lifted off first, and its last landing (Sam).
    @ViewBuilder private func route(_ s: FlightLog.Start) -> some View {
        if s.up != nil, let lift = s.legs[0].upSpot, let end = s.legs.last(where: { $0.down != nil }) { route(lift, end[.down], "") }
    }

    /// Side by side (Sam), or one above the other when a long name or coordinates don't fit.
    private func route(_ from: Leg.Spot, _ to: Leg.Spot?, _ other: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { place(from, "", lines: 1); arrow; place(to, other, lines: 1) }
            VStack(alignment: .leading, spacing: 1) {
                place(from, "", lines: 1)
                HStack(spacing: 6) { arrow; place(to, other, lines: 1) }
            }
        }
        .padding(.vertical, 3)
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 12, weight: .heavy)).foregroundStyle(ink.label).frame(width: 14)
            .accessibilityLabel("To")
    }

    /// Smaller than the numbers (Sam).
    private func place(_ spot: Leg.Spot?, _ other: String, lines: Int) -> some View {
        var text = spot.map { $0.place ?? "No GPS" } ?? other, small = false
        if let spot, spot.place == nil, let c = spot.coordinates(settings) {
            // North over west: side by side they'd be too small to read.
            text = c.lastIndex(of: " ").map { c[..<$0] + "\n" + c[c.index(after: $0)...] } ?? c
            small = true
        }
        return Text(text).font(.system(size: small || Device.phone ? 14 : 16, weight: .semibold)).lineLimit(small ? 2 : lines).minimumScaleFactor(0.7)
    }

    /// The number and the + are one button.
    private func hoists(_ l: Leg) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { log.setHoists(l.id, l.hoists + 1) } label: {
            HStack(spacing: Device.phone ? 5 : 7) {
                Text("\(l.hoists)").font(.system(size: Device.phone ? 18 : 23, weight: .heavy).monospacedDigit()).opacity(l.hoists == 0 ? 0.4 : 1)
                Image(systemName: "plus").font(.system(size: Device.phone ? 14 : 17, weight: .heavy)).foregroundStyle(blue)
            }
            .frame(width: Device.phone ? 54 : 70, height: Device.phone ? 30 : 36)
            .modifier(PillBody(shape: shape, isButton: true))
            .contentShape(Rectangle().inset(by: Device.phone ? -7 : -4))   // still 44 points high to tap
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(l.hoists) Hoists")
        .accessibilityHint("Adds one")
    }

    // MARK: - The day's totals

    private func totals(_ now: Date) -> [(column: Column, value: String)] {
        let t = log.totals(on: day ?? log.today(at: now), at: now)
        return [(.flt, FlightLog.hours(t.flight)), (.air, tenths(t.air)), (.landings, "\(t.landings)"), (.hoists, "\(t.hoists)"), (.starts, "\(t.starts)")]
    }

    private func totalLine(_ now: Date) -> some View {
        HStack(spacing: 0) {
            Text(day == nil ? "TODAY" : "TOTAL").font(.system(size: 15, weight: .bold)).foregroundStyle(ink.label)
                .frame(width: Column.up.width + Column.down.width)
            ForEach(totals(now), id: \.column) { t in number(t.value).frame(width: t.column.width) }
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink.value)
        .padding(.horizontal, Self.margin)
        .frame(height: Device.phone ? 42 : 57)
    }

    private func sideTotals(_ now: Date) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 2), spacing: 4) {
            ForEach(totals(now), id: \.column) { t in
                VStack(spacing: 0) {
                    head(t.column.rawValue)
                    number(t.value).foregroundStyle(ink.value)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
    }
}

/// In the Flt column of a start with more than one landing: a line from its first Down to its last, with a small circle at each end (Sam's sketch).
struct FlightLine: Shape {
    let first: Bool, last: Bool
    var middle: CGFloat? = nil     // where the numbers stand, when not in the middle

    func path(in r: CGRect) -> Path {
        let c: CGFloat = 5.5, y = middle ?? r.midY
        return Path { p in
            if first || last { p.addEllipse(in: CGRect(x: r.midX - c, y: y - c, width: 2 * c, height: 2 * c)) }
            p.move(to: CGPoint(x: r.midX, y: first ? y + c : r.minY))
            p.addLine(to: CGPoint(x: r.midX, y: last ? y - c : r.maxY))
        }
    }
}

extension Leg.Spot {
    /// The coordinates, in the format picked in Settings.
    func coordinates(_ settings: AppSettings) -> String? {
        guard let lat, let lon else { return nil }
        return Fmt(s: settings).coord(.init(latitude: lat, longitude: lon))
    }
}

/// The top of the log: ‹ Today › and Share.
struct FlightLogHeader: View {
    let log: FlightLog
    @Binding var day: Date?
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var file: URL?

    private var blue: Color { scheme == .dark ? SH.blueNight : Color(hex: "#007AFF") }

    var body: some View {
        TimelineView(.everyMinute) { t in
            let now = t.date, today = log.today(at: now), shown = day ?? today
            let before = log.dayBefore(shown), after = log.dayAfter(shown, now: now), empty = log.starts(on: shown).isEmpty
            HStack(spacing: Device.phone ? 4 : 10) {
                Spacer(minLength: 0)
                arrow("chevron.left", "Day Before", before) { day = before }
                Text(Self.name(shown, today: today))
                    .font(.system(size: Device.phone ? 18 : 22, weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: Device.phone ? 94 : 134)
                arrow("chevron.right", "Day After", after) { day = after == today ? nil : after }
                Spacer(minLength: 0)
                share(empty ? nil : file)
            }
            .task(id: log.csv(for: shown, at: now)) { write(log.csv(for: shown, at: now), shown) }
        }
    }

    /// "Today", "Yesterday" or "Thu, Dec 24".
    static func name(_ day: Date, today: Date) -> String {
        if day == today { return "Today" }
        if Calendar.current.date(byAdding: .day, value: 1, to: day) == today { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f.string(from: day)
    }

    private func arrow(_ symbol: String, _ name: String, _ to: Date?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).modifier(PadButtonFace(color: blue, width: Device.phone ? 40 : 54)) }
            .buttonStyle(.plain)
            .disabled(to == nil)
            .opacity(to == nil ? 0.35 : 1)
            .accessibilityLabel(name)
    }

    @ViewBuilder private func share(_ file: URL?) -> some View {
        let label = HStack(spacing: 7) { Image(systemName: "square.and.arrow.up"); if !Device.phone { Text("Share") } }.modifier(PadButtonFace(color: blue, width: Device.phone ? 46 : 116))
            .accessibilityLabel("Share")
        if let file {
            ShareLink(item: file) { label }.buttonStyle(.plain)
        } else {
            label.opacity(0.35)
        }
    }

    private func write(_ csv: String, _ day: Date) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(FlightLog.fileName(day))
        // The first bytes tell Excel it's UTF-8.
        do { try Data([0xEF, 0xBB, 0xBF] + Array(csv.utf8)).write(to: url); file = url } catch { file = nil }
    }
}

/// The top of the page that corrects a line: ‹ Log, which landing it is, and Delete, which takes two taps.
struct LandingHeader: View {
    let log: FlightLog
    let day: Date?
    @Binding var fixing: UUID?
    @Environment(\.colorScheme) private var scheme
    @State private var armed = false

    var body: some View {
        HStack(spacing: 10) {
            Button { fixing = nil } label: {
                HStack(spacing: 6) { Image(systemName: "chevron.left"); Text("Log") }
                    .modifier(PadButtonFace(color: scheme == .dark ? SH.blueNight : Color(hex: "#007AFF"), width: Device.phone ? 80 : 116))
            }
            .buttonStyle(.plain)
            Text(title)
                .font(.system(size: Device.phone ? 17 : 22, weight: .heavy))
                .lineLimit(Device.phone ? 2 : 1).minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Button {
                if armed, let id = fixing { fixing = nil; log.delete(id) } else { armed = true }
            } label: {
                Text(armed ? "Tap Again" : "Delete")
                    .modifier(PadButtonFace(color: armed ? .white : SH.redText(scheme == .dark), width: Device.phone ? 96 : 116, tint: armed ? SH.red : nil))
            }
            .buttonStyle(.plain)
            .task(id: armed) {
                guard armed else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { armed = false }
            }
        }
    }

    /// "Fourth Landing Today", "Landings 4 to 6 Today" for a line with more than one, or "In the Air".
    private var title: String {
        let today = log.today(at: .now), shown = day ?? today
        let landings = log.starts(on: shown).flatMap(\.legs).filter { $0.down != nil }
        guard let i = landings.firstIndex(where: { $0.id == fixing }) else { return fixing == log.open(at: .now)?.id ? "In the Air" : "No Landing Time" }
        let words = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth", "Tenth"]
        let n = landings[..<i].reduce(0) { $0 + $1.landings }, own = landings[i].landings
        let which = own == 0 ? "No Landing" : own > 1 ? "Landings \(n + 1) to \(n + own)" : n < words.count ? "\(words[n]) Landing" : "Landing \(n + 1)"
        let name = FlightLogHeader.name(shown, today: today)
        return shown == today ? "\(which) Today" : "\(which) · \(name)"
    }
}

/// Corrects one line of the log: the times by the minute, the place, the landings, the hoists, and whether the engine was started for it.
struct LandingPage: View {
    let log: FlightLog
    let leg: Leg
    let low: Bool            // low and wide: two rows instead of three
    let width: CGFloat
    let now: Date
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var typing = false
    @State private var typed = ""
    @State private var picked: FlightLog.Mark?

    /// Whose location shows: the Up's or the Down's. Only an Up that is in the log has one.
    private var mark: FlightLog.Mark { leg.up == nil ? .down : picked ?? (leg.down == nil ? .up : .down) }
    private var spot: Leg.Spot { leg[mark] }

    private var ink: ReadingInk { ReadingInk(dark: scheme == .dark) }
    private var blue: Color { scheme == .dark ? SH.blueNight : Color(hex: "#007AFF") }

    var body: some View {
        ScrollView {
            if Device.phone {
                VStack(spacing: 10) {
                    HStack(spacing: 0) { up; Spacer(minLength: 2); down }
                    line
                    places(width - 24)
                    line
                    HStack(spacing: 0) { air; Spacer(minLength: 2); landings; Spacer(minLength: 2); hoists }
                    HStack(spacing: 0) { Spacer(minLength: 0); flt; Spacer(minLength: 0); newStart; Spacer(minLength: 0) }
                }
                .padding(.horizontal, 12).padding(.top, 8)
            } else if low {
                VStack(spacing: 2) {
                    HStack(spacing: 24) { up; flt; down; places(width - 32 - 2 * (266 + 24) - (90 + 24)) }
                    HStack(spacing: 24) { air; landings; hoists; newStart; Spacer(minLength: 0) }
                }
                .padding(.horizontal, 16).padding(.top, 4)
            } else {
                VStack(spacing: 12) {
                    HStack(spacing: 0) { up; Spacer(minLength: 4); flt; Spacer(minLength: 4); down }
                    line
                    places(width - 32)
                    line
                    HStack(spacing: 0) { air; Spacer(minLength: 4); landings; Spacer(minLength: 4); hoists; Spacer(minLength: 4); newStart }
                }
                .padding(.horizontal, 16).padding(.top, 14)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(ink.value)
        .alert("Location", isPresented: $typing) {
            TextField("Name", text: $typed)
            Button("Save") { log.setPlace(leg.id, typed, at: mark, typed: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            if spot.lat != nil && !spot.onShip { Text("The next Up or Down at this spot gets the same name.") }
        }
    }

    private var line: some View { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1) }

    // MARK: - The times

    private var up: some View {
        // Staying running, there is no up to correct.
        mark("UP", .up, log.isFirst(leg.id) ? leg.up : nil)
    }
    private var down: some View { mark("DOWN", .down, leg.down) }

    /// The whole start's flight time, as in the log. Only Up and Down change it (Sam), so it has no buttons.
    private var flt: some View {
        let start = log.starts.first { s in s.legs.contains { $0.id == leg.id } }
        return VStack(spacing: 0) {
            label("FLT")
            Text(start.flatMap { log.flightMinutes($0, at: now) }.map(FlightLog.tenths).map(FlightLog.hours) ?? "–")
                .font(.system(size: Device.phone ? 28 : 38, weight: .heavy).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 90, height: 54)
        }
        .accessibilityElement(children: .combine)
    }

    private func mark(_ name: String, _ mark: FlightLog.Mark, _ t: Date?) -> some View {
        let clock = t.map { Fmt(s: settings).local($0) }
        func by(_ minutes: Int) -> (() -> Void)? {
            log.moved(leg.id, mark, by: minutes, now: .now) == nil ? nil : { log.move(leg.id, mark, by: minutes) }
        }
        return stepper(name, clock?.time ?? "–", clock?.half ?? "", width: Device.phone ? 106 : 150, less: by(-1), more: by(1))
    }

    private var air: some View {
        let running = log.timing(at: now)?.id == leg.id, minutes = log.airMinutes(leg, at: now)
        return stepper("AIR TIME", minutes.map(FlightLog.hm) ?? "–", width: Device.phone ? 68 : 100,
                       less: running || (minutes ?? 0) == 0 ? nil : { log.setAir(leg.id, (minutes ?? 0) - 1) },
                       more: running ? nil : { log.setAir(leg.id, (minutes ?? 0) + 1) })
    }

    private var landings: some View {
        let n = leg.landings, landed = leg.down != nil
        return stepper("LANDINGS", landed ? "\(n)" : "–", width: Device.phone ? 32 : 48,
                       less: n == 0 ? nil : { log.setLandings(leg.id, n - 1) }, more: landed ? { log.setLandings(leg.id, n + 1) } : nil)
    }

    private var hoists: some View {
        stepper("HOISTS", "\(leg.hoists)", width: Device.phone ? 32 : 48,
                less: leg.hoists == 0 ? nil : { log.setHoists(leg.id, leg.hoists - 1) }, more: { log.setHoists(leg.id, leg.hoists + 1) })
    }

    /// No: the engine was still running from the landing before.
    private var newStart: some View {
        let first = log.isFirst(leg.id), fixed = first && !log.canJoin(leg.id)
        return VStack(spacing: 0) {
            label("NEW START")
            PadSwitch(choices: [("Yes", 58), ("No", 58)], picked: first ? 0 : 1) { log.setNewStart(leg.id, $0 == 0) }
                .disabled(fixed)
                .opacity(fixed ? 0.4 : 1)
        }
    }

    // MARK: - The place

    private func places(_ width: CGFloat) -> some View {
        let off = mark == .down && leg.down == nil
        return VStack(spacing: 6) {
            label("LOCATION")
            HStack(spacing: 8) {
                if leg.up != nil {
                    PadSwitch(choices: [("Up", 46), ("Down", 62)], picked: mark == .up ? 0 : 1) { picked = $0 == 0 ? .up : .down }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { choices; typeButton }
                    HStack(spacing: 8) { ScrollView(.horizontal) { choices }.scrollIndicators(.hidden); typeButton }
                }
                .disabled(off)
                .opacity(off ? 0.4 : 1)
            }
        }
        .frame(width: width)
    }

    /// The name it has, what else is close by, and the coordinates.
    private var choices: some View {
        HStack(spacing: 8) {
            ForEach([spot.place].compactMap { $0 } + spot.nearby.filter { $0 != spot.place }, id: \.self) { n in
                choice(n, picked: n == spot.place) { log.setPlace(leg.id, n, at: mark) }
            }
            if let c = spot.coordinates(settings) { choice(c, picked: spot.place == nil) { log.setPlace(leg.id, nil, at: mark) } }
        }
    }

    private var typeButton: some View {
        Button { typed = spot.place ?? ""; typing = true } label: { Text("Type…").modifier(PadButtonFace(color: blue, width: 90)) }
            .buttonStyle(.plain)
    }

    private func choice(_ name: String, picked: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).lineLimit(1).fixedSize().padding(.horizontal, 14)
                .modifier(PadButtonFace(color: picked ? .white : ink.value, tint: picked ? SH.ais : nil))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    // MARK: - Drawing

    private func label(_ name: String) -> some View {
        Text(name).font(.system(size: 14, weight: .bold)).foregroundStyle(ink.label).frame(height: 22)
    }

    /// − and + beside a value; held down they keep going. nil: it can't go further that way.
    private func stepper(_ name: String, _ value: String, _ small: String = "", width: CGFloat, less: (() -> Void)?, more: (() -> Void)?) -> some View {
        VStack(spacing: 0) {
            label(name)
            HStack(spacing: 0) {
                step("minus", "Less", less)
                (Text(value).font(.system(size: Device.phone ? 28 : 38, weight: .heavy).monospacedDigit()) + Text(small).font(.system(size: Device.phone ? 14 : 18, weight: .bold)))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, Device.phone ? 2 : 4)
                    .frame(width: width)
                step("plus", "More", more)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name.capitalized)
    }

    /// Narrower in gPad beside the map, with the iPad on its side.
    private func step(_ symbol: String, _ name: String, _ action: (() -> Void)?) -> some View {
        Button { action?() } label: { Image(systemName: symbol).font(.system(size: Device.phone ? 18 : 23, weight: .heavy)).modifier(PadButtonFace(color: blue, width: Device.phone ? 38 : width < 740 ? 46 : 58)) }
            .buttonStyle(.plain)
            .buttonRepeatBehavior(.enabled)
            .disabled(action == nil)
            .opacity(action == nil ? 0.35 : 1)
            .accessibilityLabel(name)
    }
}

import SwiftUI
import PencilKit
import UIKit.UIGestureRecognizerSubclass

/// The scratchpad's writing: general pages, not tied to a ship (Sam, 2026-12-22).
/// Kept on the iPad until cleared, also when the button is switched off in Settings.
@MainActor @Observable
final class Scratchpad {
    struct Page: Codable, Identifiable {
        var id = UUID()
        var ink = PKDrawing()
        /// The writing before the last Clear, so Undo can bring it back even after the app was closed.
        var cleared: PKDrawing?
    }

    static let maxPages = 10
    private(set) var pages = [Page()]
    private(set) var index = 0
    /// Each page's earlier drawings since the app opened, for Undo. Not saved.
    private var history: [UUID: [PKDrawing]] = [:]

    /// The flight log instead of the writing. The pencil button opens gPad on the one that comes first in its switch.
    var showsLog = false

    private struct Saved: Codable { var pages: [Page]; var index: Int }
    /// Before pages (December 2026): one drawing.
    private struct SavedOnePage: Codable { var ink: PKDrawing; var cleared: PKDrawing? }
    private static let file = URL.applicationSupportDirectory.appending(path: "scratchpad.json")

    var page: Page { pages[index] }
    var isEmpty: Bool { page.ink.strokes.isEmpty }
    var canUndo: Bool { !isEmpty || page.cleared != nil || !(history[page.id] ?? []).isEmpty }
    /// A blank page is already there to write on, so no second one.
    var canAddPage: Bool { !isEmpty && pages.count < Self.maxPages }

    init() {
        guard let data = try? Data(contentsOf: Self.file) else { return }
        if let s = try? JSONDecoder().decode(Saved.self, from: data), !s.pages.isEmpty {
            pages = s.pages
            index = min(max(0, s.index), s.pages.count - 1)
        } else if let s = try? JSONDecoder().decode(SavedOnePage.self, from: data) {
            pages = [Page(ink: s.ink, cleared: s.cleared)]
        }
    }

    /// The canvas has a new stroke, or strokes were erased.
    func wrote(_ d: PKDrawing) {
        guard d != page.ink else { return }
        remember()
        pages[index].ink = d
        save()
    }

    /// Takes back the last thing done on this page: a stroke, an erase or a Clear.
    func undo() {
        if let before = history[page.id]?.popLast() { pages[index].ink = before }
        else if !isEmpty { pages[index].ink = PKDrawing(strokes: page.ink.strokes.dropLast()) }
        else if let c = page.cleared { pages[index].ink = c }
        if !isEmpty { pages[index].cleared = nil }
        save()
    }

    /// Clears this page only.
    func clear() {
        guard !isEmpty else { return }
        remember()
        pages[index].cleared = page.ink
        pages[index].ink = PKDrawing()
        save()
    }

    private func remember() {
        history[page.id, default: []].append(page.ink)
        if history[page.id]!.count > 100 { history[page.id]!.removeFirst() }
    }

    func addPage() {
        guard canAddPage else { return }
        pages.append(Page())
        index = pages.count - 1
        save()
    }

    /// Goes one page back (-1) or on (+1). A page left blank is dropped.
    func turn(_ step: Int) {
        let to = index + step
        guard pages.indices.contains(to) else { return }
        if isEmpty {
            history[page.id] = nil
            pages.remove(at: index)
            index = step > 0 ? index : to
        } else {
            index = to
        }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Saved(pages: pages, index: index)) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}

/// Blank pad over the bottom half of the map. Swipe down on its top bar to close it;
/// the writing area only ever writes. With the flight timer on, a switch at the top left goes between the writing and the flight log.
struct ScratchpadPanel: View {
    let pad: Scratchpad
    var timer: FlightTimer?      // nil while it is switched off in Settings
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var drag: CGFloat = 0
    @State private var clearArmed = false
    @State private var erasing = false
    @State private var lifting = false     // Write or Log is being dragged to the other's place
    @State private var day: Date?          // the day the log shows; nil = today
    @State private var fixing: UUID?       // the line of the log being corrected

    private var dark: Bool { scheme == .dark }
    private var showsLog: Bool { timer != nil && pad.showsLog }

    var body: some View {
        VStack(spacing: 0) {
            header
            line
            if let timer, showsLog {
                FlightLogView(log: timer.log, day: $day, fixing: $fixing)
                line
                FlightTimerRow(timer: timer)   // at the bottom, and only under the log (Sam)
            } else {
                ZStack {
                    PadCanvas(page: pad.page, erasing: erasing) { pad.wrote($0) }
                    if pad.isEmpty {
                        Text("Write With a Finger or Apple Pencil")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .background {
            sheet.ignoresSafeArea(edges: .bottom)
        }
        .offset(y: drag)
        // A new line in the log: back to today, where it is.
        .onChange(of: timer?.log.legs.last?.made) { old, new in if (new ?? .distantPast) > (old ?? .distantPast) { day = nil } }
    }

    private var line: some View {
        Rectangle().fill(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12)).frame(height: 1)
    }

    /// Glass like the ship panel, but tinted much more, so the map doesn't get in the way of the writing.
    @ViewBuilder private var sheet: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
        let paper = dark ? Color(hex: "#1C232C") : .white
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(paper.opacity(0.8)), in: shape)
        } else {
            shape.fill(paper).shadow(color: .black.opacity(dark ? 0.5 : 0.18), radius: 14, y: -4)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let timer, showsLog, timer.log.leg(fixing) != nil {
                LandingHeader(log: timer.log, day: day, fixing: $fixing)
            } else {
                if timer != nil {
                    SideSwitch(showsLog: showsLog, lifting: $lifting) { pad.showsLog = $0; erasing = false; clearArmed = false }
                }
                if let timer, showsLog {
                    FlightLogHeader(log: timer.log, day: $day)
                } else {
                    pageControls
                    Spacer(minLength: 0)
                    eraseButton
                    iconButton("arrow.uturn.backward", "Undo", enabled: pad.canUndo) { pad.undo() }
                    clearButton
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 20)
        .frame(height: 84)
        .overlay(alignment: .top) {
            Capsule().fill(Color.primary.opacity(0.3)).frame(width: 40, height: 5).padding(.top, 9)
        }
        .contentShape(Rectangle())
        // Measured on the screen: the pad moves with the finger, so its own coordinates would jitter.
        .gesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { v in if !lifting { drag = max(0, v.translation.height) } }
                .onEnded { v in
                    if !lifting, v.translation.height > 90 || v.predictedEndTranslation.height > 220 { close() }
                    else { withAnimation(.snappy(duration: 0.28)) { drag = 0 } }
                }
        )
        .accessibilityAction(.escape) { close() }
        // Back to the pen on another page, and when there is nothing left to erase.
        .onChange(of: pad.page.id) { _, _ in erasing = false }
        .onChange(of: pad.isEmpty) { _, empty in if empty { erasing = false } }
    }

    /// Top left: + adds a page; with more than one page, arrows turn them.
    private var pageControls: some View {
        HStack(spacing: 10) {
            if pad.pages.count > 1 {
                iconButton("chevron.left", "Previous Page", enabled: pad.index > 0) { pad.turn(-1) }
                Text("\(pad.index + 1) of \(pad.pages.count)")
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .fixedSize()
                iconButton("chevron.right", "Next Page", enabled: pad.index < pad.pages.count - 1) { pad.turn(1) }
            }
            iconButton("plus", "Add Page", enabled: pad.canAddPage) { pad.addPage() }
        }
    }

    /// Lit while on: a circle follows the finger or Pencil and erases what is inside it. Tap again to write.
    private var eraseButton: some View {
        let blue = dark ? SH.blueNight : Color(hex: "#007AFF")
        return Button { erasing.toggle() } label: {
            label(Text("Erase"), erasing ? (dark ? Color(hex: "#1C232C") : .white) : blue, width: 96, tint: erasing ? blue : nil)
        }
        .buttonStyle(.plain)
        .disabled(pad.isEmpty)
        .opacity(pad.isEmpty ? 0.35 : 1)
        .accessibilityAddTraits(erasing ? .isSelected : [])
    }

    /// Two taps: the first turns it red ("Tap Again"), the second within 3 s clears the page.
    private var clearButton: some View {
        let red = SH.redText(dark)
        return Button {
            if clearArmed { pad.clear() }
            clearArmed.toggle()
        } label: {
            label(Text(clearArmed ? "Tap Again" : "Clear"), clearArmed ? .white : red, width: 116,
                  tint: clearArmed ? SH.red : nil)
        }
        .buttonStyle(.plain)
        .disabled(pad.isEmpty)
        .opacity(pad.isEmpty ? 0.35 : 1)
        .task(id: clearArmed) {
            guard clearArmed else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { clearArmed = false }
        }
        // Writing, Undo or another page in between: start over.
        .onChange(of: pad.page.ink) { _, _ in clearArmed = false }
        .onChange(of: pad.page.id) { _, _ in clearArmed = false }
    }

    private func label<L: View>(_ content: L, _ color: Color, width: CGFloat, tint: Color? = nil) -> some View {
        content.modifier(PadButtonFace(color: color, width: width, tint: tint))
    }

    private func iconButton(_ symbol: String, _ name: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label(Image(systemName: symbol), dark ? SH.blueNight : Color(hex: "#007AFF"), width: 54)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(name)
    }
}

/// Write and Log at gPad's top left. Hold one and drag it onto the other, and they change places (Sam): gPad opens on the first.
private struct SideSwitch: View {
    let showsLog: Bool
    @Binding var lifting: Bool      // true while one is held
    let show: (_ log: Bool) -> Void
    @Environment(AppSettings.self) private var settings
    /// The one being held, and how far the finger has moved. It clears itself, also when iPadOS takes the touch away.
    @GestureState(resetTransaction: Transaction(animation: Self.move)) private var held: Held? = nil

    private enum Side: String {
        case write = "Write", log = "Log"
        var width: CGFloat { self == .write ? 62 : 52 }
        var other: Side { self == .write ? .log : .write }
    }
    private struct Held { var side: Side; var x: CGFloat }
    private static let move = Animation.snappy(duration: 0.25)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(settings.padLogFirst ? [Side.log, .write] : [.write, .log], id: \.self) { side in
                let lifted = held?.side == side, picked = (side == .log) == showsLog
                // A real button, with the hold beside it: as one gesture with the hold going first, a tap didn't get through (build 39).
                Button { show(side == .log) } label: { PadSwitchLabel(name: side.rawValue, width: side.width, raised: picked || lifted) }
                    .buttonStyle(.plain)
                    .simultaneousGesture(hold(side))
                    .scaleEffect(lifted ? 1.12 : 1)
                    .animation(Self.move, value: lifted)
                    .offset(x: shift(side))
                    .animation(lifted ? nil : Self.move, value: shift(side))     // the held one stays under the finger
                    .zIndex(lifted ? 1 : 0)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                    .accessibilityAction(named: "Move First") { if !isFirst(side) { settings.padLogFirst.toggle() } }
            }
        }
        .modifier(PadSwitchBack())
        .onChange(of: held != nil) { _, on in lifting = on }
    }

    private func isFirst(_ side: Side) -> Bool { (side == .log) == settings.padLogFirst }

    /// The held one goes no further than the other's place, and changes places with it from halfway.
    private func travel(_ h: Held) -> CGFloat { isFirst(h.side) ? min(max(0, h.x), h.side.other.width) : max(min(0, h.x), -h.side.other.width) }
    private func swaps(_ h: Held) -> Bool { abs(travel(h)) > h.side.other.width / 2 }

    private func shift(_ side: Side) -> CGFloat {
        guard let h = held else { return 0 }
        if h.side == side { return travel(h) }
        return swaps(h) ? (isFirst(side) ? h.side.width : -h.side.width) : 0
    }

    /// Moving before it's lifted is still a swipe on the pad's top bar, which closes it. The one that changes places is also shown,
    /// because letting go of it can count as a tap on its button.
    private func hold(_ side: Side) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($held) { value, held, _ in
                if case .second(true, let drag) = value { held = Held(side: side, x: drag?.translation.width ?? 0) }
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value, swaps(Held(side: side, x: drag.translation.width)) else { return }
                withAnimation(Self.move) { settings.padLogFirst.toggle() }
                show(side == .log)
            }
    }
}

/// PencilKit canvas: finger or Apple Pencil. Black ink turns white by itself in night colours.
private struct PadCanvas: UIViewRepresentable {
    /// Passed as a value, so SwiftUI updates the canvas after Undo, Clear and a page turn.
    let page: Scratchpad.Page
    let erasing: Bool
    let wrote: (PKDrawing) -> Void
    /// Across, in points: about 23 mm on an iPad mini, a bit bigger than a thumb (Sam, 2026-12-25).
    static let circle: CGFloat = 150

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FittingCanvas {
        let v = FittingCanvas()
        v.backgroundColor = .clear
        v.isOpaque = false
        v.tool = PKInkingTool(.pen, color: .black, width: 5)
        v.drawingPolicy = .anyInput
        v.isScrollEnabled = false
        v.pinchGestureRecognizer?.isEnabled = false
        v.contentInsetAdjustmentBehavior = .never
        v.drawing = page.ink
        v.delegate = context.coordinator
        v.addGestureRecognizer(PencilTouch { [weak c = context.coordinator] in c?.pencilUsed = true })
        context.coordinator.addEraser(to: v)
        return v
    }

    func updateUIView(_ v: FittingCanvas, context: Context) {
        let turned = context.coordinator.parent.page.id != page.id
        if context.coordinator.parent.erasing != erasing {
            context.coordinator.setErasing(erasing, v)
        }
        context.coordinator.parent = self
        // Undo, Clear and page turns change the drawing from outside the canvas.
        // Not during an erase, which is saved when the finger lifts.
        if context.coordinator.eraser == nil, v.drawing != page.ink { v.drawing = page.ink }
        if turned { v.fitWriting() }
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PadCanvas
        var pencilUsed = false
        private var fingersBack: Task<Void, Never>?

        /// Set from finger down to finger up while erasing.
        private(set) var eraser: InkEraser?
        private var last = CGPoint.zero
        private let circle = UIView()
        private var eraseTouch: EraseTouch?

        init(_ parent: PadCanvas) { self.parent = parent }

        func addEraser(to v: FittingCanvas) {
            circle.bounds.size = CGSize(width: PadCanvas.circle, height: PadCanvas.circle)
            circle.layer.cornerRadius = PadCanvas.circle / 2
            circle.layer.borderWidth = 3
            circle.isUserInteractionEnabled = false
            circle.isHidden = true
            v.addSubview(circle)
            let g = EraseTouch { [weak self, weak v] phase, at in
                if let self, let v { self.erase(phase, at, v) }
            }
            g.isEnabled = false
            v.addGestureRecognizer(g)
            eraseTouch = g
        }

        func setErasing(_ on: Bool, _ v: FittingCanvas) {
            v.drawingGestureRecognizer.isEnabled = !on
            eraseTouch?.isEnabled = on
            eraseTouch?.pencilAt = nil
            pencilUsed = false
        }

        private func erase(_ phase: EraseTouch.Phase, _ at: CGPoint, _ v: FittingCanvas) {
            // The pad's own coordinates: the writing can be zoomed out to fit.
            let k = v.zoomScale
            let p = CGPoint(x: at.x / k, y: at.y / k)
            switch phase {
            case .down:
                // Also when the Pencil takes over from a palm: what the palm erased comes back.
                if eraser != nil { v.drawing = parent.page.ink }
                eraser = InkEraser(parent.page.ink)
                last = p
                circle.layer.borderColor = UIColor.label.resolvedColor(with: v.traitCollection).cgColor
                circle.backgroundColor = .label.withAlphaComponent(0.1)
                v.bringSubviewToFront(circle)
                circle.isHidden = false
            case .move: break
            case .up:
                circle.isHidden = true
                guard eraser != nil else { return }
                eraser = nil
                // One erase is one step for Undo.
                if v.drawing != parent.page.ink { parent.wrote(v.drawing) }
                return
            }
            circle.center = at
            // Half the pen's width more, so no ink is left inside the circle.
            let radius = PadCanvas.circle / 2 / k + 2.5
            if eraser?.erase(from: last, to: p, radius: radius) == true, let d = eraser?.drawing { v.drawing = d }
            last = p
        }

        func canvasViewDrawingDidChange(_ v: PKCanvasView) {
            if eraser == nil, v.drawing != parent.page.ink { parent.wrote(v.drawing) }
        }

        /// After a Pencil stroke, a resting palm is ignored until the Pencil has been idle for 30 s.
        func canvasViewDidEndUsingTool(_ v: PKCanvasView) {
            guard pencilUsed else { return }
            pencilUsed = false
            v.drawingPolicy = .pencilOnly
            fingersBack?.cancel()
            fingersBack = Task { [weak v] in
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { v?.drawingPolicy = .anyInput }
            }
        }
    }
}

/// Shrinks the writing to fit when the iPad is turned, so nothing written is cut off.
private final class FittingCanvas: PKCanvasView {
    private var fitted = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, bounds.size != fitted else { return }
        fitted = bounds.size
        fitWriting()
    }

    func fitWriting() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let ink: CGRect = drawing.strokes.isEmpty ? .zero : drawing.bounds
        let k = min(1, bounds.width / (ink.maxX + 8), bounds.height / (ink.maxY + 8))
        minimumZoomScale = k
        maximumZoomScale = k
        zoomScale = k
        contentSize = bounds.size
        contentOffset = .zero
    }
}

/// Notices an Apple Pencil touching the pad. Never recognizes, so it doesn't get in the way of writing.
private final class PencilTouch: UIGestureRecognizer {
    private let touched: () -> Void

    init(touched: @escaping () -> Void) {
        self.touched = touched
        super.init(target: nil, action: nil)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        touched()
        state = .failed
    }
}

/// Follows one finger or the Apple Pencil while erasing. The Pencil goes before a resting palm:
/// it takes over from it, and fingers are ignored until the Pencil has been idle for 30 s.
private final class EraseTouch: UIGestureRecognizer {
    enum Phase { case down, move, up }

    /// When the Pencil last touched the pad.
    var pencilAt: Date?
    private let moved: (Phase, CGPoint) -> Void
    private var touch: UITouch?

    init(moved: @escaping (Phase, CGPoint) -> Void) {
        self.moved = moved
        super.init(target: nil, action: nil)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let pencil = touches.first { $0.type == .pencil }
        guard let t = pencil ?? touches.first else { return }
        if pencil != nil {
            if touch?.type == .pencil { return }
            pencilAt = .now
        } else if touch != nil || pencilAt.map({ Date.now.timeIntervalSince($0) < 30 }) == true {
            return
        }
        touch = t
        state = state == .possible ? .began : .changed
        moved(.down, t.location(in: view))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touch, touches.contains(t) else { return }
        state = .changed
        moved(.move, t.location(in: view))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches, .ended) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches, .cancelled) }

    private func finish(_ touches: Set<UITouch>, _ end: UIGestureRecognizer.State) {
        guard let t = touch, touches.contains(t) else { return }
        if t.type == .pencil { pencilAt = .now }
        touch = nil
        moved(.up, t.location(in: view))
        state = end
    }

    /// Also called when the recognizer is switched off in the middle of an erase.
    override func reset() {
        super.reset()
        if touch != nil { touch = nil; moved(.up, .zero) }
    }
}

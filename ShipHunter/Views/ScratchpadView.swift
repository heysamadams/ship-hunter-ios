import SwiftUI
import PencilKit
import UIKit.UIGestureRecognizerSubclass

/// The scratchpad's writing: one general pad, not tied to a ship (Sam, 2026-12-22).
/// Kept on the iPad until it is cleared, also when the button is switched off in Settings.
@MainActor @Observable
final class Scratchpad {
    private(set) var drawing = PKDrawing()
    /// The writing before the last Clear, so Undo can bring it back.
    private var cleared: PKDrawing?

    private struct Saved: Codable { var ink: PKDrawing; var cleared: PKDrawing? }
    private static let file = URL.applicationSupportDirectory.appending(path: "scratchpad.json")

    var isEmpty: Bool { drawing.strokes.isEmpty }
    var canUndo: Bool { !isEmpty || cleared != nil }

    init() {
        guard let data = try? Data(contentsOf: Self.file),
              let s = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        drawing = s.ink
        cleared = s.cleared
    }

    /// The canvas has a new stroke.
    func wrote(_ d: PKDrawing) {
        drawing = d
        save()
    }

    /// Removes the last stroke. On a cleared pad, brings the writing back.
    func undo() {
        if !isEmpty { drawing = PKDrawing(strokes: drawing.strokes.dropLast()) }
        else if let c = cleared { drawing = c; cleared = nil }
        save()
    }

    func clear() {
        guard !isEmpty else { return }
        cleared = drawing
        drawing = PKDrawing()
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Saved(ink: drawing, cleared: cleared)) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}

/// Blank pad over the bottom half of the map. Swipe down on its top bar to close it;
/// the writing area only ever writes.
struct ScratchpadPanel: View {
    let pad: Scratchpad
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var drag: CGFloat = 0

    private var dark: Bool { scheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12)).frame(height: 1)
            ZStack {
                PadCanvas(pad: pad)
                if pad.isEmpty {
                    Text("Write With a Finger or Apple Pencil")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .fill(dark ? Color(hex: "#1C232C") : .white)
                .shadow(color: .black.opacity(dark ? 0.5 : 0.18), radius: 14, y: -4)
                .ignoresSafeArea(edges: .bottom)
        }
        .offset(y: drag)
    }

    private var header: some View {
        HStack(spacing: 10) {
            PadTitle()
            Spacer(minLength: 0)
            button("Undo", dark ? SH.blueNight : Color(hex: "#007AFF"), enabled: pad.canUndo) { pad.undo() }
            button("Clear", Color(hex: dark ? "#FF6B6F" : "#E5484D"), enabled: !pad.isEmpty) { pad.clear() }
        }
        .padding(.leading, 22).padding(.trailing, 16).padding(.top, 20)
        .frame(height: 84)
        .overlay(alignment: .top) {
            Capsule().fill(Color.primary.opacity(0.3)).frame(width: 40, height: 5).padding(.top, 9)
        }
        .contentShape(Rectangle())
        // Measured on the screen: the pad moves with the finger, so its own coordinates would jitter.
        .gesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { v in drag = max(0, v.translation.height) }
                .onEnded { v in
                    if v.translation.height > 90 || v.predictedEndTranslation.height > 220 { close() }
                    else { withAnimation(.snappy(duration: 0.28)) { drag = 0 } }
                }
        )
        .accessibilityAction(.escape) { close() }
    }

    private func button(_ title: String, _ color: Color, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(color)
                .frame(width: 96, height: 54)
                .background(dark ? Color.white.opacity(0.09) : Color(hex: "#F2F2F7"),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }
}

/// "gPad" (the scratchpad's name in the app, Sam), or the selected ship's time to target and distance, because the pad covers the ship panel.
private struct PadTitle: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let _ = store.tick  // redraw every second
        if let ship = store.selected {
            let f = Fmt(s: settings)
            let me = store.me
            let r = ship.report
            let dist = me.flatMap { m in r.map { Nav.distanceNM(m.coord, $0.coord) } }
            let ic = me.flatMap { m in m.groundSpeed.flatMap { gs in r.flatMap { Nav.intercept(me: m.coord, gs: gs, ship: $0) } } }
            let t = f.time(hours: ic?.hours)
            let d = f.dist(dist ?? 0)
            VStack(alignment: .leading, spacing: 0) {
                Text(ship.displayName).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 20) {
                    value(t.0, t.1)
                    value(dist == nil ? "–" : d.0, dist == nil ? "" : d.1)
                }
            }
        } else {
            Text("gPad").font(.system(size: 24, weight: .heavy))
        }
    }

    private func value(_ v: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(v).font(.system(size: 38, weight: .heavy).monospacedDigit())
            if !unit.isEmpty { Text(unit).font(.system(size: 16, weight: .bold)).foregroundStyle(.secondary) }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }
}

/// PencilKit canvas: finger or Apple Pencil. Black ink turns white by itself in night colours.
private struct PadCanvas: UIViewRepresentable {
    let pad: Scratchpad

    func makeCoordinator() -> Coordinator { Coordinator(pad) }

    func makeUIView(context: Context) -> FittingCanvas {
        let v = FittingCanvas()
        v.backgroundColor = .clear
        v.isOpaque = false
        v.tool = PKInkingTool(.pen, color: .black, width: 5)
        v.drawingPolicy = .anyInput
        v.isScrollEnabled = false
        v.pinchGestureRecognizer?.isEnabled = false
        v.contentInsetAdjustmentBehavior = .never
        v.drawing = pad.drawing
        v.delegate = context.coordinator
        v.addGestureRecognizer(PencilTouch { [weak c = context.coordinator] in c?.pencilUsed = true })
        return v
    }

    func updateUIView(_ v: FittingCanvas, context: Context) {
        // Only Undo and Clear change the drawing from outside the canvas.
        if v.drawing != pad.drawing { v.drawing = pad.drawing }
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let pad: Scratchpad
        var pencilUsed = false
        private var fingersBack: Task<Void, Never>?

        init(_ pad: Scratchpad) { self.pad = pad }

        func canvasViewDrawingDidChange(_ v: PKCanvasView) {
            if v.drawing != pad.drawing { pad.wrote(v.drawing) }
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

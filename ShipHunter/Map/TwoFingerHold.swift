import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Opens the measure tool: two fingers held still on the map.
/// A plain long press can fire in the middle of a slow pinch, when the fingers move apart but the point between
/// them stays put. This one watches each finger, and once either has moved it gives up until both are lifted,
/// so a pinch or a drag never turns into a measure, even if it pauses.
final class TwoFingerHold: UILongPressGestureRecognizer {
    /// How far a finger may drift before it counts as a pinch or a drag. Leaves room for vibration in flight.
    static let drift: CGFloat = 10
    private var starts: [UITouch: CGPoint] = [:]

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        numberOfTouchesRequired = 2
        minimumPressDuration = 0.5
        allowableMovement = Self.drift
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches { starts[t] = t.location(in: nil) }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible {
            for t in touches {
                guard let s = starts[t] else { continue }
                let p = t.location(in: nil)
                if hypot(p.x - s.x, p.y - s.y) > Self.drift { state = .failed; return }
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        starts.removeAll()
    }
}

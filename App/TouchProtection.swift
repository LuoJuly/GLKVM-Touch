import UIKit
import UIKit.UIGestureRecognizerSubclass

enum TouchProtection {
    static func looksLikePalm(radius: CGFloat, point: CGPoint, bounds: CGRect) -> Bool {
        guard radius.isFinite, radius > 0, !bounds.isEmpty else { return false }
        let edge = min(point.x - bounds.minX, bounds.maxX - point.x,
                       point.y - bounds.minY, bounds.maxY - point.y)
        return radius >= 44 || (edge <= 10 && radius >= 30)
    }

    static func reject(_ touch: UITouch, in view: UIView) -> Bool {
        guard touch.type == .direct, !UIAccessibility.isVoiceOverRunning else { return false }
        return looksLikePalm(radius: touch.majorRadius, point: touch.location(in: view), bounds: view.bounds)
    }

    static func cancelsTap(contacts: Int, required: Int, drift: CGFloat) -> Bool {
        contacts > required || drift > (required == 1 ? 9 : 7)
    }
}

// Suppression belongs to this gesture only. A subsequent tap (including the
// second click in a double-click) has no time-based or screen-edge dead zone.
final class DesktopTapRecognizer: UITapGestureRecognizer {
    var protection = true
    private var origins: [ObjectIdentifier: CGPoint] = [:]
    override func reset() { origins.removeAll(); super.reset() }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if protection, let view {
            for touch in touches where touch.type == .direct {
                origins[ObjectIdentifier(touch)] = touch.location(in: view)
            }
            if invalid(touches, in: view) { state = .failed; return }
        }
        super.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if protection, let view, invalid(touches, in: view) { state = .failed; return }
        super.touchesMoved(touches, with: event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if protection, let view, invalid(touches, in: view) { state = .failed; return }
        for touch in touches { origins.removeValue(forKey: ObjectIdentifier(touch)) }
        super.touchesEnded(touches, with: event)
    }
    private func invalid(_ touches: Set<UITouch>, in surface: UIView) -> Bool {
        for touch in touches {
            guard let origin = origins[ObjectIdentifier(touch)] else { continue }
            let p = touch.location(in: surface)
            if TouchProtection.reject(touch, in: surface) ||
                TouchProtection.cancelsTap(contacts: origins.count, required: numberOfTouchesRequired,
                                           drift: hypot(p.x - origin.x, p.y - origin.y)) { return true }
        }
        return false
    }
}

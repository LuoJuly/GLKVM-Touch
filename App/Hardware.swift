import UIKit
import UIKit.UIGestureRecognizerSubclass

final class IndirectPointerGestureRecognizer: UIGestureRecognizer {
    private(set) var button = 0

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.first != nil else { return }
        let mask = event.buttonMask.rawValue
        button = mask & 2 != 0 ? 2 : (mask & 4 != 0 ? 1 : 0)
        state = .began
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .began || state == .changed else { return }
        state = .changed
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .began || state == .changed else { return }
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .began || state == .changed else { return }
        state = .cancelled
    }
    override func reset() {
        super.reset()
        button = 0
    }
}

// Opt-in first responder over the stream only. WebKit handles ordinary login input.
final class Hardware: UIView, UIGestureRecognizerDelegate {
    var send: (Command) -> Void = { _ in }
    var scrollFactor: CGFloat = 1
    var allowsTouch: ((UIView?) -> Bool)?
    var passesTouchesThrough = false
    private var button: Int?
    private var keys = Set<Int>()
    private var carry: CGFloat = 0
    private let hoverRecognizer = UIHoverGestureRecognizer()
    private let scrollRecognizer = UIPanGestureRecognizer()
    private let pointerRecognizer = IndirectPointerGestureRecognizer(target: nil, action: nil)
    override var canBecomeFirstResponder: Bool { !isHidden }
    override init(frame:CGRect) {
        super.init(frame:frame)
        isHidden = true
        isMultipleTouchEnabled = false
        accessibilityIdentifier = "hardwareCapture"
        hoverRecognizer.addTarget(self,action:#selector(hover(_:)))
        scrollRecognizer.addTarget(self,action:#selector(scroll(_:)))
        scrollRecognizer.allowedTouchTypes = []
        scrollRecognizer.allowedScrollTypesMask = .all
        scrollRecognizer.cancelsTouchesInView = false
        pointerRecognizer.addTarget(self,action:#selector(pointer(_:)))
        pointerRecognizer.delegate = self
        routeRecognizers(to: nil)
    }
    required init?(coder:NSCoder) { fatalError() }

    func routeRecognizers(to surface: UIView?) {
        let target = surface ?? self
        let recognizers: [UIGestureRecognizer] = [hoverRecognizer, scrollRecognizer, pointerRecognizer]
        guard !recognizers.allSatisfy({ $0.view === target }) else { return }
        for recognizer in recognizers {
            recognizer.view?.removeGestureRecognizer(recognizer)
            target.addGestureRecognizer(recognizer)
        }
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.type == .indirectPointer else { return false }
        return allowsTouch?(touch.view) ?? true
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !passesTouchesThrough && super.point(inside: point, with: event)
    }

    private func locate(_ p:CGPoint) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        send(Command(op:"point",x:p.x/bounds.width,y:p.y/bounds.height))
    }
    @objc private func hover(_ g:UIHoverGestureRecognizer) {
        if g.state == .began || g.state == .changed { locate(g.location(in:self)) }
    }
    @objc private func scroll(_ g:UIPanGestureRecognizer) {
        let dy = g.translation(in:self).y
        g.setTranslation(.zero,in:self)
        if g.state == .began { locate(g.location(in:self)); carry = 0 }
        carry -= dy * scrollFactor
        var steps = Int(carry / 13)
        if steps == 0 && (g.state == .ended) && abs(carry) > 2 { steps = carry < 0 ? -1 : 1 }
        if steps != 0 {
            send(Command(op:"wheel",y:CGFloat(steps * 120)))
            carry -= CGFloat(steps) * 13
        }
    }
    @objc private func pointer(_ g: IndirectPointerGestureRecognizer) {
        switch g.state {
        case .began:
            button = g.button
            locate(g.location(in: self))
            send(Command(op:"down",button:g.button))
        case .changed:
            locate(g.location(in: self))
        case .ended:
            locate(g.location(in: self))
            releaseButton()
        case .cancelled, .failed:
            releaseButton()
        default:
            break
        }
    }
    private func releaseButton() {
        if let button { send(Command(op:"up",button:button)) }
        button = nil
    }
    func releaseAll() {
        releaseButton()
        for key in keys.sorted() { send(Command(op:"keyUp",button:key)) }
        keys.removeAll(); carry = 0
    }
    override func pressesBegan(_ presses:Set<UIPress>,with event:UIPressesEvent?) {
        let values = presses.compactMap { $0.key }.map { Int($0.keyCode.rawValue) }.sorted(by:>)
        if values.isEmpty { super.pressesBegan(presses,with:event); return }
        for value in values where keys.insert(value).inserted {
            send(Command(op:"keyDown",button:value))
        }
    }
    override func pressesEnded(_ presses:Set<UIPress>,with event:UIPressesEvent?) {
        let values = presses.compactMap { $0.key }.map { Int($0.keyCode.rawValue) }.sorted()
        if values.isEmpty { super.pressesEnded(presses,with:event); return }
        for value in values where keys.remove(value) != nil { send(Command(op:"keyUp",button:value)) }
    }
    override func pressesCancelled(_ presses:Set<UIPress>,with event:UIPressesEvent?) { releaseAll() }
}

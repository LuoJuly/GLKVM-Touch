import UIKit

// Opt-in first responder over the stream only. WebKit handles ordinary login input.
final class Hardware: UIView {
    var send: (Command) -> Void = { _ in }
    var scrollFactor: CGFloat = 1
    private var button: Int?
    private var keys = Set<Int>()
    private var carry: CGFloat = 0
    override var canBecomeFirstResponder: Bool { !isHidden }
    override init(frame:CGRect) {
        super.init(frame:frame)
        isHidden = true
        isMultipleTouchEnabled = false
        accessibilityIdentifier = "hardwareCapture"
        addGestureRecognizer(UIHoverGestureRecognizer(target:self,action:#selector(hover(_:))))
        let pan = UIPanGestureRecognizer(target:self,action:#selector(scroll(_:)))
        pan.allowedTouchTypes = []
        pan.allowedScrollTypesMask = .all
        pan.cancelsTouchesInView = false
        addGestureRecognizer(pan)
    }
    required init?(coder:NSCoder) { fatalError() }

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
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
        guard let t = touches.first else { return }
        becomeFirstResponder()
        locate(t.location(in:self))
        let mask = event?.buttonMask.rawValue ?? 0
        let b = mask & 2 != 0 ? 2 : (mask & 4 != 0 ? 1 : 0)
        button = b
        send(Command(op:"down",button:b))
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {
        if let t = touches.first { locate(t.location(in:self)) }
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
        if let t = touches.first { locate(t.location(in:self)) }
        releaseButton()
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) { releaseButton() }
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

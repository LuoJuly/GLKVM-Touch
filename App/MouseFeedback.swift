import UIKit

enum MouseAction: String {
    case drag = "拖动"
    case rightClick = "鼠标右键"
}

/// Local, noninteractive acknowledgement. Does not send any input to the session.
final class MouseFeedback: UILabel {
    private var dismissal: DispatchWorkItem?
    private var displayed: MouseAction?

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "mouseActionFeedback"
        isHidden = true
        isUserInteractionEnabled = false
        backgroundColor = UIColor(white: 0.08, alpha: 0.76)
        textColor = .white
        font = .systemFont(ofSize: 12, weight: .medium)
        textAlignment = .center
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func place(in safeArea: CGRect) {
        let width = ceil(intrinsicContentSize.width) + 20
        frame = CGRect(x: safeArea.minX + 4, y: safeArea.minY + 5, width: width, height: 24)
    }

    func show(_ action: MouseAction, in safeArea: CGRect) {
        dismissal?.cancel()
        layer.removeAllAnimations()
        displayed = action
        text = action.rawValue
        place(in: safeArea)
        isHidden = false
        alpha = 1
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.displayed == action else { return }
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.14,
                           animations: { self.alpha = 0 }) { finished in
                if finished && self.alpha == 0 { self.clear() }
            }
        }
        dismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)
    }

    func clear() {
        dismissal?.cancel()
        dismissal = nil
        displayed = nil
        layer.removeAllAnimations()
        isHidden = true
    }
}

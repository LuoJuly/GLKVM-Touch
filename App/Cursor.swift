import UIKit

final class NativeCursorView: UIView {
    static let arrowSize = CGSize(width: 9, height: 15)
    private static let geometryScale: CGFloat = 0.75

    private(set) var tipPosition = CGPoint.zero
    private(set) var inkSize = CGSize.zero
    private(set) var pixelScale: CGFloat = 0
    private(set) var flippedX = false
    private(set) var flippedY = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = true
        isHidden = true
        accessibilityIdentifier = "nativeCursor"
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(clip: CGRect, tip: CGPoint, pixelScale: CGFloat) {
        frame = clip
        tipPosition = tip
        self.pixelScale = pixelScale
        guard pixelScale > 0, clip.width > 0, clip.height > 0 else {
            inkSize = .zero
            isHidden = true
            return
        }
        inkSize = CGSize(width: Self.arrowSize.width * pixelScale,
                         height: Self.arrowSize.height * pixelScale)
        let local = CGPoint(x: tip.x - clip.minX, y: tip.y - clip.minY)
        let reach = inkSize.width
        let vertical = inkSize.height
        flippedX = local.x + reach > bounds.width && local.x - reach >= 0
        flippedY = local.y + vertical > bounds.height && local.y - vertical >= 0
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard pixelScale > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let local = CGPoint(x: tipPosition.x - frame.minX, y: tipPosition.y - frame.minY)
        let unit = pixelScale * Self.geometryScale
        let sx = flippedX ? -unit : unit
        let sy = flippedY ? -unit : unit
        context.saveGState()
        context.translateBy(x: local.x, y: local.y)
        context.scaleBy(x: sx, y: sy)
        let shape = UIBezierPath()
        shape.move(to: CGPoint(x: 0, y: 0))
        shape.addLine(to: CGPoint(x: 12, y: 11.6))
        shape.addLine(to: CGPoint(x: 6.6, y: 12.6))
        shape.addLine(to: CGPoint(x: 10, y: 19))
        shape.addLine(to: CGPoint(x: 7.8, y: 20))
        shape.addLine(to: CGPoint(x: 4.4, y: 13.9))
        shape.addLine(to: CGPoint(x: 0, y: 17.4))
        shape.close()
        shape.lineJoinStyle = .round
        shape.lineCapStyle = .round
        UIColor.white.withAlphaComponent(0.92).setStroke()
        shape.lineWidth = 1.1
        shape.stroke()
        UIColor.black.setFill()
        shape.fill()
        context.restoreGState()
    }
}

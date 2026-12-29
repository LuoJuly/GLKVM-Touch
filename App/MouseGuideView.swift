import UIKit

/// The labels point at actual control frames, including the mirrored layout.
final class MouseGuideView: UIView {
    private let preview = Trackpad()
    private let cursor = UIImageView(image: UIImage(systemName: "cursorarrow"))
    private let leaders = CAShapeLayer()
    private let dots = CAShapeLayer()
    private let mirrored: Bool
    private let labels = ["九点移动区", "展开 / 收起", "左键", "右键", "变速滚轮"].map { title in
        let label = UILabel()
        label.text = title
        label.textAlignment = .center
        label.textColor = ThemePalette.text
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.adjustsFontSizeToFitWidth = true
        return label
    }
    private let instructions = UIStackView()

    init(leftHanded: Bool) {
        mirrored = leftHanded
        super.init(frame: .zero)
        accessibilityIdentifier = "mouseGuide"
        backgroundColor = ThemePalette.card
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        preview.configureGuide(leftHanded: leftHanded)
        preview.pointerLocation = { [weak self] in self?.tip ?? .zero }
        addSubview(preview)
        cursor.tintColor = ThemePalette.text
        cursor.contentMode = .scaleAspectFit
        addSubview(cursor)
        leaders.fillColor = nil
        leaders.lineWidth = 1.5
        leaders.lineJoin = .round
        layer.addSublayer(leaders)
        layer.addSublayer(dots)
        labels.forEach { addSubview($0) }

        instructions.axis = .vertical
        instructions.spacing = 14
        instructions.translatesAutoresizingMaskIntoConstraints = false
        addSubview(instructions)
        NSLayoutConstraint.activate([
            instructions.topAnchor.constraint(equalTo: topAnchor, constant: 322),
            instructions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            instructions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            instructions.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20)
        ])
        let hints: [(UIImage?, String, String)] = [
            (UIImage(systemName: "hand.tap"), "单指轻点 · 左击", "点侧边鼠标图标打开紧凑控制器，点箭头展开 L/R 和滚轮，点 × 收回。拖动九点区移动指针，轻点左击，连点两次双击。"),
            (UIImage(systemName: "rectangle.dashed"), "短按后移动 · 拖拽", "在九点区稍停再拖，可框选或移动窗口。中途停住仍保持左键，松手释放。"),
            (UIImage(systemName: "hand.point.up.left"), "长按停留 · 右击", "在触摸区域或九点区原地长按后松开。展开的 L 键始终是左键，按住可持续操作。"),
            (ThumbScrollPad.wheelImage.withRenderingMode(.alwaysTemplate), "连续滚动", "按住滚轮上下拖，保持位置即可连续滚动。拉远加速，回拉减速，松手停止。支持触觉反馈的设备会在滚动时分段轻震。")
        ]
        for (image, title, body) in hints {
            let icon = UIImageView(image: image)
            icon.tintColor = image?.isSymbolImage == true ? ThemePalette.accent : ThemePalette.text
            icon.contentMode = .scaleAspectFit
            icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 20).isActive = true
            let heading = UILabel()
            heading.font = .preferredFont(forTextStyle: .headline)
            heading.textColor = ThemePalette.text
            heading.text = title
            heading.numberOfLines = 0
            let caption = UILabel()
            caption.font = .preferredFont(forTextStyle: .subheadline)
            caption.textColor = ThemePalette.secondaryText
            caption.numberOfLines = 0
            caption.text = body
            let text = UIStackView(arrangedSubviews: [heading, caption])
            text.axis = .vertical
            text.spacing = 4
            let row = UIStackView(arrangedSubviews: [icon, text])
            row.alignment = .top
            row.spacing = 12
            instructions.addArrangedSubview(row)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var tip: CGPoint {
        CGPoint(x: bounds.midX + (mirrored ? 60 : -60), y: 77)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 320)
        preview.layoutController()
        cursor.frame = CGRect(origin: tip, size: CGSize(width: 15, height: 21))
        let controls = [preview.movementPadFrame, preview.expandButtonFrame,
                        preview.leftControlFrame, preview.rightControlFrame, preview.scrollControlFrame]
        let gap = min(94, bounds.width * 0.31) * (mirrored ? -1 : 1)
        let offsets: [CGFloat] = [-0.8, 0.8, -1, 0, 1]
        let lines = UIBezierPath()
        let marks = UIBezierPath()
        for (index, target) in controls.enumerated() {
            let top = index < 2
            let width = min(98, bounds.width * (top ? 0.45 : 0.30))
            let x = bounds.midX + offsets[index] * gap
            labels[index].frame = CGRect(x: x - width / 2, y: top ? 22 : 277, width: width, height: 22)
            let point = CGPoint(x: target.midX, y: top ? target.minY + 4 : target.maxY - 4)
            lines.move(to: CGPoint(x: x, y: top ? 50 : 271))
            lines.addLine(to: CGPoint(x: x, y: top ? 58 : 265))
            lines.addLine(to: CGPoint(x: point.x, y: top ? 72 : 248))
            lines.addLine(to: point)
            marks.append(UIBezierPath(ovalIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)))
        }
        let ink = ThemePalette.accent.resolvedColor(with: traitCollection).cgColor
        leaders.strokeColor = ink
        dots.fillColor = ink
        leaders.path = lines.cgPath
        dots.path = marks.cgPath
    }
}

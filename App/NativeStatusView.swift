import UIKit

final class NativeStatusView: UIView {
    enum Mode: Equatable {
        case waitingLogin
        case connecting(String)
        case failed(String, transport: String)
    }
    var onRetry: (() -> Void)?
    var onWebKit: (() -> Void)?
    var onExit: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let webKitButton = UIButton(type: .system)
    private let exitButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = ink
        accessibilityIdentifier = "nativeStatus"
        spinner.color = mint
        spinner.hidesWhenStopped = false
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityIdentifier = "nativeStatusTitle"
        detailLabel.font = .systemFont(ofSize: 13, weight: .regular)
        detailLabel.textColor = UIColor.white.withAlphaComponent(0.68)
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        detailLabel.accessibilityIdentifier = "nativeStatusDetail"
        configure(retryButton, title: "重试", id: "nativeRetry", filled: true) { [weak self] in self?.onRetry?() }
        configure(webKitButton, title: "切换网页版（WebKit）", id: "nativeWebKit", filled: false) { [weak self] in
            self?.onWebKit?()
        }
        configure(exitButton, title: "退出", id: "nativeExit", filled: false) { [weak self] in self?.onExit?() }
        exitButton.configuration?.baseForegroundColor = .systemPink
        let stack = UIStackView(arrangedSubviews: [spinner, titleLabel, detailLabel, retryButton, webKitButton, exitButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.setCustomSpacing(18, after: detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let retryHeight = retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
        retryHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            retryHeight,
            webKitButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
            exitButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private func configure(_ button: UIButton, title: String, id: String, filled: Bool, action: @escaping () -> Void) {
        var config = filled ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.title = title
        config.cornerStyle = .large
        config.baseBackgroundColor = filled ? mint : UIColor(white: 0.17, alpha: 1)
        config.baseForegroundColor = filled ? ink : .white
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var copy = incoming
            copy.font = .systemFont(ofSize: 15, weight: .semibold)
            return copy
        }
        button.configuration = config
        button.accessibilityIdentifier = id
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
    }

    func apply(_ mode: Mode) {
        switch mode {
        case .waitingLogin:
            titleLabel.text = "等待设备管理员登录"
            detailLabel.text = "登录仅用于向当前受信任设备建立原生视频与输入会话。"
            retryButton.isHidden = true
            spinner.startAnimating()
        case .connecting(let transport):
            titleLabel.text = "正在连接 \(transport)…"
            detailLabel.text = "正在协商加密视频与输入通道，请稍候。"
            retryButton.isHidden = true
            spinner.startAnimating()
        case .failed(let message, let transport):
            titleLabel.text = "\(transport) 连接失败"
            detailLabel.text = message + "\n可重试，或切换到网页版（WebKit）。"
            retryButton.isHidden = false
            spinner.stopAnimating()
        }
    }
}

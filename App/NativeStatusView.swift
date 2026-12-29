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
    private let paper = UIColor(white: 0.977, alpha: 1)
    private let blue = UIColor(red: 0.31, green: 0.41, blue: 0.94, alpha: 1)
    private let dark = UIColor(red: 0.12, green: 0.13, blue: 0.2, alpha: 1)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let webKitButton = UIButton(type: .system)
    private let exitButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .light
        backgroundColor = paper
        accessibilityIdentifier = "nativeStatus"
        spinner.color = blue
        spinner.hidesWhenStopped = false
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = dark
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityIdentifier = "nativeStatusTitle"
        detailLabel.font = .systemFont(ofSize: 13, weight: .regular)
        detailLabel.textColor = UIColor(white: 0.38, alpha: 1)
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        detailLabel.accessibilityIdentifier = "nativeStatusDetail"
        configure(retryButton, title: "重试", id: "nativeRetry", style: .primary) { [weak self] in self?.onRetry?() }
        configure(webKitButton, title: "切换网页版（WebKit）", id: "nativeWebKit", style: .secondary) { [weak self] in
            self?.onWebKit?()
        }
        configure(exitButton, title: "退出", id: "nativeExit", style: .exit) { [weak self] in self?.onExit?() }
        let stack = UIStackView(arrangedSubviews: [spinner, titleLabel, detailLabel, retryButton, webKitButton, exitButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.setCustomSpacing(18, after: detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let card = UIView()
        card.backgroundColor = .white
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.10
        card.layer.shadowRadius = 12
        card.layer.shadowOffset = CGSize(width: 0, height: 3)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(card)
        addSubview(scroll)
        let retryHeight = retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50)
        retryHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
            card.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            card.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            card.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.leadingAnchor, constant: 18),
            card.trailingAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.trailingAnchor, constant: -18),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
            retryHeight,
            webKitButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
            exitButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        // Give the card a width when the viewport is wide enough without preventing scrolling in landscape.
        let preferredWidth = card.widthAnchor.constraint(equalToConstant: 360)
        preferredWidth.priority = UILayoutPriority(750)
        preferredWidth.isActive = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private enum ButtonStyle { case primary, secondary, exit }

    private func configure(_ button: UIButton, title: String, id: String, style: ButtonStyle,
                           action: @escaping () -> Void) {
        var config: UIButton.Configuration
        switch style {
        case .primary:
            config = .filled()
            config.baseBackgroundColor = blue
            config.baseForegroundColor = .white
        case .secondary:
            config = .filled()
            config.baseBackgroundColor = UIColor(white: 0.93, alpha: 1)
            config.baseForegroundColor = dark
        case .exit:
            config = .plain()
            config.baseForegroundColor = .systemPink
        }
        config.title = title
        config.cornerStyle = .large
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var copy = incoming
            copy.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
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
            backgroundColor = paper
            titleLabel.text = "等待设备管理员登录"
            detailLabel.text = "登录仅用于向当前受信任设备（用户 admin）建立原生视频与输入会话，密码不会保存在云端或写入网页。"
            retryButton.isHidden = true
            spinner.startAnimating()
        case .connecting(let transport):
            backgroundColor = .black
            titleLabel.text = "正在连接 \(transport)"
            detailLabel.text = "正在验证设备并协商加密视频与输入通道，请稍候。连接期间画面保持黑色，首帧就绪后自动显示。"
            retryButton.isHidden = true
            spinner.startAnimating()
        case .failed(let message, let transport):
            backgroundColor = paper
            titleLabel.text = "\(transport) 连接失败"
            detailLabel.text = message + "\n可重试并重新获取设备访问，或切换到网页版（WebKit）。"
            retryButton.isHidden = false
            spinner.stopAnimating()
        }
    }
}

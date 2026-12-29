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
    var hasAvailableActions: Bool { onExit != nil || onWebKit != nil || onRetry != nil }
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let webKitButton = UIButton(type: .system)
    private let exitButton = UIButton(type: .system)
    private let card = UIView()
    private let scroll = UIScrollView()
    private let contentView = UIView()
    private let stack = UIStackView()
    private let accent = ThemePalette.accent
    private var currentMode: Mode = .waitingLogin

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = ThemePalette.background
        accessibilityIdentifier = "nativeStatus"
        spinner.color = accent
        spinner.hidesWhenStopped = false
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = ThemePalette.text
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityIdentifier = "nativeStatusTitle"
        detailLabel.font = .systemFont(ofSize: 13, weight: .regular)
        detailLabel.textColor = ThemePalette.secondaryText
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        detailLabel.accessibilityIdentifier = "nativeStatusDetail"
        configure(retryButton, title: "重试", id: "nativeRetry", style: .primary) { [weak self] in self?.onRetry?() }
        configure(webKitButton, title: "切换网页版（WebKit）", id: "nativeWebKit", style: .secondary) { [weak self] in
            self?.onWebKit?()
        }
        configure(exitButton, title: "退出", id: "nativeExit", style: .exit) { [weak self] in self?.onExit?() }

        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        [spinner, titleLabel, detailLabel, retryButton, webKitButton, exitButton].forEach {
            stack.addArrangedSubview($0)
        }
        stack.setCustomSpacing(18, after: detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false

        card.backgroundColor = ThemePalette.card
        card.accessibilityIdentifier = "nativeStatusCard"
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = ThemePalette.scrim.cgColor
        card.layer.shadowOpacity = 0.12
        card.layer.shadowRadius = 14
        card.layer.shadowOffset = CGSize(width: 0, height: 4)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        scroll.alwaysBounceVertical = false
        scroll.isScrollEnabled = false
        scroll.showsVerticalScrollIndicator = true
        scroll.accessibilityIdentifier = "nativeStatusScroll"
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(contentView)
        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        addSubview(scroll)

        let fillHeight = contentView.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        fillHeight.priority = UILayoutPriority(250)
        let preferredWidth = card.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -36)
        preferredWidth.priority = UILayoutPriority(750)
        let retryHeight = retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50)
        retryHeight.priority = UILayoutPriority(999)
        for button in [retryButton, webKitButton, exitButton] {
            button.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
            let preferred = button.widthAnchor.constraint(greaterThanOrEqualToConstant: 220)
            preferred.priority = UILayoutPriority(750)
            preferred.isActive = true
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
            contentView.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            contentView.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
            fillHeight,
            card.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            card.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 16),
            card.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -16),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 18),
            card.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -18),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            preferredWidth,
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
            retryHeight,
            webKitButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
            exitButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.layoutIfNeeded()
        let overflows = scroll.contentSize.height > scroll.bounds.height + 0.5
        if scroll.isScrollEnabled != overflows {
            scroll.isScrollEnabled = overflows
        }
    }

    private enum ButtonStyle { case primary, secondary, exit }

    private func configure(_ button: UIButton, title: String, id: String, style: ButtonStyle,
                           action: @escaping () -> Void) {
        var config: UIButton.Configuration
        switch style {
        case .primary:
            config = .filled()
            config.baseBackgroundColor = accent
            config.baseForegroundColor = .white
        case .secondary:
            config = .filled()
            config.baseBackgroundColor = ThemePalette.field
            config.baseForegroundColor = ThemePalette.text
        case .exit:
            config = .plain()
            config.baseForegroundColor = ThemePalette.danger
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
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        card.layer.shadowColor = ThemePalette.scrim.resolvedColor(with: traitCollection).cgColor
        apply(currentMode)
    }

    func apply(_ mode: Mode) {
        currentMode = mode
        switch mode {
        case .waitingLogin:
            backgroundColor = ThemePalette.background
            titleLabel.text = "等待设备管理员登录"
            detailLabel.text = "登录仅用于向当前受信任设备（用户 admin）建立原生视频与输入会话，密码不会保存在云端或写入网页。"
            retryButton.isHidden = true
            spinner.isHidden = false
            spinner.startAnimating()
        case .connecting(let transport):
            backgroundColor = .black
            titleLabel.text = "正在连接 \(transport)"
            detailLabel.text = "正在等待远端画面"
            retryButton.isHidden = true
            spinner.isHidden = false
            spinner.startAnimating()
        case .failed(let message, let transport):
            backgroundColor = ThemePalette.background
            titleLabel.text = "\(transport) 连接失败"
            detailLabel.text = message + "\n可重试并重新获取设备访问，或切换到网页版（WebKit）。"
            retryButton.isHidden = false
            spinner.isHidden = true
            spinner.stopAnimating()
        }
        setNeedsLayout()
    }
}

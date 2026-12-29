import UIKit

final class CoffeeController: UIViewController {
    private let method = UISegmentedControl(items: ["微信", "支付宝"])
    private let recipient = textLabel("", 16, .semibold)
    private let code = UIImageView()
    private let alipay = UIButton(type: .system)
    private let share = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "请我喝杯咖啡"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        view.backgroundColor = ThemePalette.background
        let scroll = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        view.addSubview(scroll)
        scroll.addSubview(stack)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false

        let intro = textLabel("感谢你支持 LuoJuly 维护 GLKVM Touch。\n赞赏完全自愿，不影响功能使用。", 15)
        let hint = textLabel("付款前请核对收款方。也可以保存收款码，再用相应应用从相册识别。", 14, .regular, ThemePalette.secondaryText)
        for label in [intro, recipient, hint] { label.textAlignment = .center }
        method.selectedSegmentIndex = 0
        method.addTarget(self, action: #selector(updateCode), for: .valueChanged)
        code.contentMode = .scaleAspectFit
        code.layer.magnificationFilter = .nearest
        code.isAccessibilityElement = true
        var action = UIButton.Configuration.tinted()
        action.title = "打开支付宝"
        action.image = UIImage(systemName: "arrow.up.right")
        action.imagePadding = 6
        action.baseForegroundColor = ThemePalette.text
        action.cornerStyle = .capsule
        alipay.configuration = action
        alipay.addTarget(self, action: #selector(openAlipay), for: .touchUpInside)
        share.setTitle("保存或分享收款码", for: .normal)
        share.addTarget(self, action: #selector(shareCode), for: .touchUpInside)
        for item in [intro, method, code, recipient, alipay, share, hint] as [UIView] {
            stack.addArrangedSubview(item)
        }
        stack.setCustomSpacing(4, after: alipay)
        let frame = scroll.frameLayoutGuide
        let content = scroll.contentLayoutGuide
        let width = code.widthAnchor.constraint(equalToConstant: 256)
        width.priority = .defaultHigh
        let actionHeight = alipay.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        actionHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -40),
            width, code.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            code.heightAnchor.constraint(equalTo: code.widthAnchor),
            method.widthAnchor.constraint(equalTo: code.widthAnchor),
            actionHeight, alipay.widthAnchor.constraint(equalTo: code.widthAnchor),
            share.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            hint.widthAnchor.constraint(equalTo: code.widthAnchor)
        ])
        updateCode()
    }

    @objc private func updateCode() {
        let wechat = method.selectedSegmentIndex == 0
        recipient.text = wechat ? "微信 · 七月(**奇)" : "支付宝 · 3D打印小世界"
        code.image = UIImage(named: wechat ? "coffee_wechat" : "coffee_alipay")
        code.accessibilityLabel = wechat ? "微信收款码" : "支付宝收款码"
        alipay.isHidden = wechat
        share.isEnabled = code.image != nil
    }

    @objc private func openAlipay() {
        guard method.selectedSegmentIndex == 1,
              let url = URL(string: "https://qr.alipay.com/2m610324rhm8pk2xfrsbmee") else { return }
        UIApplication.shared.open(url) { [weak self] opened in
            guard !opened, let self, self.viewIfLoaded?.window != nil,
                  self.method.selectedSegmentIndex == 1, self.presentedViewController == nil else { return }
            let alert = UIAlertController(title: "未能打开支付宝",
                message: "请保存收款码，再用支付宝「扫一扫」从相册选择。", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            self.present(alert, animated: true)
        }
    }

    @objc private func shareCode() {
        guard let image = code.image else { return }
        let sheet = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = share
        sheet.popoverPresentationController?.sourceRect = share.bounds
        present(sheet, animated: true)
    }
}

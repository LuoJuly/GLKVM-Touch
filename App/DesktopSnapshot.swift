import UIKit
import VisionKit

/// A still frame, separate from the live view and its remote input recognizers.
final class DesktopSnapshotController: UIViewController, UIScrollViewDelegate {
    private static let analyzer = ImageAnalyzer()
    private let imageView = UIImageView()
    private let scroll = UIScrollView()
    private let hint = textLabel("", 13, .regular, ThemePalette.secondaryText)
    private let copyButton = UIButton(type: .system)
    private let copyImageButton = UIButton(type: .system)
    private let retryButton = UIButton(type: .system)
    private let interaction = ImageAnalysisInteraction()
    private var analysisTask: Task<Void, Never>?
    private var imageCopyTask: Task<Void, Never>?
    private var captureRevision = 0
    private var didShowCopyResult = false
    private var closing = false
    private var lastViewport = CGSize.zero
    private weak var session: NativeWebRTCSession?
    private let rotation: DesktopViewOptions.Rotation
    var onClose: (() -> Void)?

    init(session: NativeWebRTCSession, rotation: DesktopViewOptions.Rotation) {
        self.session = session
        self.rotation = rotation
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        analysisTask?.cancel()
        imageCopyTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemePalette.background
        title = "完整桌面截图"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(share))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "分享截图"
        NotificationCenter.default.addObserver(self, selector: #selector(sceneWillDeactivate(_:)),
                                               name: UIScene.willDeactivateNotification, object: nil)

        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = self
        scroll.maximumZoomScale = 8
        scroll.backgroundColor = .black
        scroll.clipsToBounds = true
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scroll.addSubview(imageView)
        if ImageAnalyzer.isSupported {
            imageView.addInteraction(interaction)
            interaction.preferredInteractionTypes = .textSelection
        }

        configure(retryButton, "重新截图", "arrow.clockwise", #selector(capture))
        configure(copyImageButton, "复制图片", "photo.on.rectangle", #selector(copyImage))
        copyImageButton.accessibilityIdentifier = "snapshotCopyImage"
        copyImageButton.accessibilityHint = "将完整截图复制到本机剪贴板"
        configure(copyButton, "复制全文", "doc.on.doc", #selector(copyText))
        copyButton.isHidden = !ImageAnalyzer.isSupported
        let buttons = UIStackView(arrangedSubviews: [retryButton, copyImageButton, copyButton])
        buttons.distribution = .fillEqually
        buttons.spacing = 8
        hint.textAlignment = .center
        hint.numberOfLines = 2
        let footer = UIStackView(arrangedSubviews: [hint, buttons])
        footer.axis = .vertical
        footer.spacing = 8
        let safe = view.safeAreaLayoutGuide
        for child in [scroll, footer] as [UIView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        let desiredWidth = footer.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -32)
        desiredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),
            footer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            footer.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),
            footer.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            desiredWidth,
            footer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -10),
            buttons.heightAnchor.constraint(equalToConstant: 52)
        ])
        capture()
    }

    private func configure(_ button: UIButton, _ title: String, _ icon: String, _ action: Selector) {
        var config = UIButton.Configuration.tinted()
        config.title = title
        config.image = UIImage(systemName: icon)
        config.imagePlacement = .top
        config.imagePadding = 3
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 16)
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 3, bottom: 4, trailing: 3)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = .systemFont(ofSize: 14, weight: .medium)
            return result
        }
        config.baseForegroundColor = ThemePalette.accentStrong
        button.configuration = config
        button.titleLabel?.numberOfLines = 1
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard lastViewport != scroll.bounds.size else { return }
        fitImage()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelImageCopy()
    }

    private func fitImage() {
        let viewport = scroll.bounds.size
        guard let image = imageView.image, viewport.width > 0, viewport.height > 0 else { return }
        lastViewport = viewport
        scroll.setZoomScale(1, animated: false)
        let scale = min(viewport.width / image.size.width, viewport.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        imageView.frame = CGRect(origin: .zero, size: size)
        scroll.contentSize = size
        scroll.contentOffset = .zero
        scrollViewDidZoom(scroll)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        imageView.center = CGPoint(x: max(scrollView.bounds.width, imageView.frame.width) / 2,
                                   y: max(scrollView.bounds.height, imageView.frame.height) / 2)
    }

    @objc private func capture() {
        captureRevision += 1
        let revision = captureRevision
        analysisTask?.cancel()
        cancelImageCopy()
        didShowCopyResult = false
        interaction.analysis = nil
        imageView.image = nil
        copyImageButton.isEnabled = false
        copyButton.isEnabled = false
        navigationItem.rightBarButtonItem?.isEnabled = false
        guard let session else {
            hint.text = "会话已结束"
            retryButton.isEnabled = false
            return
        }
        retryButton.isEnabled = false
        hint.text = "正在截取远程画面…"
        session.snapshot(.desktop(rotation)) { [weak self] image in
            guard let self, revision == self.captureRevision, !self.closing, !self.isBeingDismissed else { return }
            self.retryButton.isEnabled = true
            guard let image else {
                self.hint.text = "画面暂不可用，请在连接恢复后重试"
                return
            }
            self.imageView.image = image
            self.fitImage()
            self.copyImageButton.isEnabled = true
            self.navigationItem.rightBarButtonItem?.isEnabled = true
            self.analyze(image)
        }
    }

    private func analyze(_ image: UIImage) {
        guard ImageAnalyzer.isSupported else {
            hint.text = "双指缩放查看截图，此设备不支持实况文本"
            return
        }
        hint.text = "正在本机识别文字…"
        analysisTask = Task { [weak self] in
            let result = try? await Self.analyzer.analyze(image, configuration: .init([.text]))
            guard !Task.isCancelled, let self, self.imageView.image === image else { return }
            guard let result, !result.transcript.isEmpty else {
                if !self.didShowCopyResult {
                    self.hint.text = result == nil ? "文字识别失败，仍可复制或分享截图" : "未识别到文字，可双指缩放查看截图"
                }
                return
            }
            self.interaction.analysis = result
            if !self.didShowCopyResult { self.hint.text = "双指放大，长按选取文字" }
            self.copyButton.isEnabled = true
        }
    }

    private var canCopy: Bool {
        !closing && !isBeingDismissed && navigationController?.isBeingDismissed != true &&
            presentedViewController == nil && viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
    }

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene, scene === viewIfLoaded?.window?.windowScene else { return }
        cancelImageCopy()
    }

    private func cancelImageCopy() {
        imageCopyTask?.cancel()
        imageCopyTask = nil
        copyImageButton.isEnabled = imageView.image != nil
    }

    @objc private func copyImage() {
        guard canCopy, imageCopyTask == nil, let image = imageView.image else { return }
        copyImageButton.isEnabled = false
        // Encode the original frame, independent of the scroll view's zoom and the OCR result.
        imageCopyTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }
            let data = image.pngData()
            await self?.finishImageCopy(data, image: image)
        }
    }

    private func finishImageCopy(_ data: Data?, image: UIImage) {
        guard !Task.isCancelled, imageView.image === image else { return }
        imageCopyTask = nil
        copyImageButton.isEnabled = true
        guard canCopy else { return }
        guard let data else {
            showCopyResult("图片复制失败，请重试")
            return
        }
        UIPasteboard.general.setItems([["public.png": data]], options: [.localOnly: true])
        showCopyResult("已将完整截图复制到本机剪贴板")
    }

    @objc private func copyText() {
        guard canCopy, let text = interaction.analysis?.transcript, !text.isEmpty else { return }
        cancelImageCopy()
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        showCopyResult("已将全文复制到本机剪贴板")
    }

    private func showCopyResult(_ message: String) {
        didShowCopyResult = true
        hint.text = message
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    @objc private func share() {
        guard let image = imageView.image, presentedViewController == nil else { return }
        cancelImageCopy()
        let sheet = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }

    @objc private func close() {
        guard !closing else { return }
        closing = true
        analysisTask?.cancel()
        cancelImageCopy()
        dismiss(animated: true, completion: onClose)
    }
    override func accessibilityPerformEscape() -> Bool { close(); return true }
}

import UIKit
import VisionKit

/// The native snapshot already includes desktop rotation. Convert from the zoomed
/// image rectangle, not the viewport, and round outwards only after mapping to pixels.
enum SnapshotSelection {
    static func pixels(for rect: CGRect, in frame: CGRect, imageSize: CGSize) -> CGRect? {
        guard !frame.isEmpty, frame.isFiniteRect, rect.isFiniteRect,
              imageSize.width.isFinite, imageSize.height.isFinite,
              imageSize.width > 0, imageSize.height > 0 else { return nil }
        let clipped = rect.standardized.intersection(frame)
        guard !clipped.isNull, !clipped.isEmpty else { return nil }
        let x = imageSize.width / frame.width, y = imageSize.height / frame.height
        let result = CGRect(x: (clipped.minX - frame.minX) * x, y: (clipped.minY - frame.minY) * y,
                            width: clipped.width * x, height: clipped.height * y)
            .integral.intersection(CGRect(origin: .zero, size: imageSize))
        return result.isEmpty ? nil : result
    }
}

private extension CGRect {
    var isFiniteRect: Bool {
        !isInfinite && !isNull && origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite
    }
}

private final class SelectionOverlay: UIView {
    var selection: CGRect? { didSet { setNeedsDisplay() } }

    override func draw(_ rect: CGRect) {
        guard let selection, !selection.isEmpty else { return }
        let shade = UIBezierPath(rect: bounds)
        shade.append(UIBezierPath(rect: selection))
        shade.usesEvenOddFillRule = true
        UIColor.black.withAlphaComponent(0.54).setFill()
        shade.fill()
        let border = UIBezierPath(rect: selection)
        border.lineWidth = 3
        UIColor.black.withAlphaComponent(0.5).setStroke()
        border.stroke()
        border.lineWidth = 1.5
        UIColor.white.setStroke()
        border.stroke()
    }
}

/// A still frame, separate from the live view and its remote input recognizers.
final class DesktopSnapshotController: UIViewController, UIScrollViewDelegate {
    private static let analyzer = ImageAnalyzer()
    private let imageView = UIImageView()
    private let scroll = UIScrollView()
    private let overlay = SelectionOverlay()
    private var anchor: CGPoint?
    private var original: UIImage?
    private var isCropped: Bool { original != nil && imageView.image !== original }
    private var selecting: Bool { !overlay.isHidden }
    private lazy var shareItem = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(share))
    private lazy var selectItem = UIBarButtonItem(image: UIImage(systemName: "crop"), style: .plain,
                                                  target: self, action: #selector(selectArea))
    private lazy var applyItem = UIBarButtonItem(title: "裁切", style: .done, target: self, action: #selector(applySelection))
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
        overlay.isHidden = true
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.accessibilityIdentifier = "snapshotSelection"
        let pan = UIPanGestureRecognizer(target: self, action: #selector(selectRectangle(_:)))
        pan.maximumNumberOfTouches = 1
        overlay.addGestureRecognizer(pan)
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
        for child in [scroll, footer, overlay] as [UIView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        let desiredWidth = footer.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -32)
        desiredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: scroll.frameLayoutGuide.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: scroll.frameLayoutGuide.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),
            footer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            footer.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),
            footer.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            desiredWidth,
            footer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -10),
            // Updating the pixel count while dragging must not resize the viewport.
            hint.heightAnchor.constraint(equalToConstant: ceil(hint.font.lineHeight) * 2),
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
        config.baseForegroundColor = ThemePalette.text
        config.baseBackgroundColor = ThemePalette.secondaryText
        button.configuration = config
        button.titleLabel?.numberOfLines = 1
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard lastViewport != scroll.bounds.size else { return }
        fitImage()
        if selecting { resetSelection() }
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

    private func resetSelection() {
        anchor = nil
        overlay.selection = nil
        applyItem.isEnabled = false
        hint.text = "在画面上拖出选区，可重新拖动。裁切后仅复制、分享或识别选区。"
    }

    @objc private func selectArea() {
        guard let image = imageView.image, !selecting else { return }
        if isCropped, let original {
            display(original)
            return
        }
        guard image.cgImage != nil else { return }
        analysisTask?.cancel()
        cancelImageCopy()
        interaction.analysis = nil
        scroll.isScrollEnabled = false
        overlay.isHidden = false
        resetSelection()
        retryButton.isEnabled = false
        copyButton.isEnabled = false
        copyImageButton.isEnabled = false
        title = "框选区域"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self,
                                                           action: #selector(cancelSelection))
        navigationItem.rightBarButtonItems = [applyItem]
    }

    private var imageFrame: CGRect { imageView.convert(imageView.bounds, to: overlay) }
    private var selectedPixels: CGRect? {
        guard let rect = overlay.selection, let image = imageView.image?.cgImage else { return nil }
        return SnapshotSelection.pixels(for: rect, in: imageFrame,
                                        imageSize: CGSize(width: image.width, height: image.height))
    }

    @objc private func selectRectangle(_ gesture: UIPanGestureRecognizer) {
        guard selecting else { return }
        let point = gesture.location(in: overlay)
        if gesture.state == .began {
            let delta = gesture.translation(in: overlay)
            anchor = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
        } else if gesture.state == .cancelled || gesture.state == .failed {
            resetSelection()
            return
        }
        guard let anchor else { return }
        let rect = CGRect(x: anchor.x, y: anchor.y, width: point.x - anchor.x, height: point.y - anchor.y)
            .standardized.intersection(imageFrame).intersection(overlay.bounds)
        overlay.selection = rect.isEmpty ? nil : rect
        if let pixels = selectedPixels, rect.width >= 6, rect.height >= 6 {
            hint.text = "已选 \(Int(pixels.width)) × \(Int(pixels.height)) 像素，可重新拖动"
            applyItem.isEnabled = gesture.state == .ended
        } else {
            hint.text = "请在画面上拖出较大的选区"
            applyItem.isEnabled = false
        }
    }

    @objc private func applySelection() {
        guard selecting, applyItem.isEnabled, let pixels = selectedPixels,
              let image = original?.cgImage?.cropping(to: pixels) else { return }
        display(UIImage(cgImage: image))
    }

    @objc private func cancelSelection() {
        guard selecting, let original else { return }
        display(original, fit: false)
    }

    private func display(_ image: UIImage?, fit: Bool = true) {
        captureRevision += 1
        analysisTask?.cancel()
        cancelImageCopy()
        didShowCopyResult = false
        interaction.analysis = nil
        overlay.isHidden = true
        overlay.selection = nil
        anchor = nil
        scroll.isScrollEnabled = true
        imageView.image = image
        title = isCropped ? "选区截图" : "完整桌面截图"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        navigationItem.rightBarButtonItems = [shareItem, selectItem]
        shareItem.isEnabled = image != nil
        shareItem.accessibilityLabel = isCropped ? "分享选区" : "分享截图"
        selectItem.isEnabled = image != nil
        selectItem.accessibilityIdentifier = "snapshotCrop"
        selectItem.image = UIImage(systemName: isCropped ? "arrow.uturn.backward" : "crop")
        selectItem.accessibilityLabel = isCropped ? "恢复完整截图" : "框选截图"
        copyImageButton.accessibilityHint = isCropped ? "将选区复制到本机剪贴板" : "将完整截图复制到本机剪贴板"
        copyImageButton.configuration?.title = isCropped ? "复制选区" : "复制图片"
        copyButton.configuration?.title = isCropped ? "复制文字" : "复制全文"
        copyImageButton.isEnabled = image != nil
        copyButton.isEnabled = false
        retryButton.isEnabled = image != nil
        guard let image else { return }
        if fit { fitImage() }
        analyze(image)
    }

    @objc private func capture() {
        guard !selecting else { return }
        original = nil
        display(nil)
        let revision = captureRevision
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
            self.original = image
            self.display(image)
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
        !selecting && !closing && !isBeingDismissed && navigationController?.isBeingDismissed != true &&
            presentedViewController == nil && viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
    }

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene, scene === viewIfLoaded?.window?.windowScene else { return }
        cancelImageCopy()
    }

    private func cancelImageCopy() {
        imageCopyTask?.cancel()
        imageCopyTask = nil
        copyImageButton.isEnabled = !selecting && imageView.image != nil
    }

    @objc private func copyImage() {
        guard canCopy, imageCopyTask == nil, let image = imageView.image else { return }
        copyImageButton.isEnabled = false
        // Encode the selected pixels or original frame independently of zoom and OCR.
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
        showCopyResult(isCropped ? "已将选区图片复制到本机剪贴板" : "已将完整截图复制到本机剪贴板")
    }

    @objc private func copyText() {
        guard canCopy, let text = interaction.analysis?.transcript, !text.isEmpty else { return }
        cancelImageCopy()
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        showCopyResult(isCropped ? "已将选区文字复制到本机剪贴板" : "已将全文复制到本机剪贴板")
    }

    private func showCopyResult(_ message: String) {
        didShowCopyResult = true
        hint.text = message
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    @objc private func share() {
        guard canCopy, let image = imageView.image else { return }
        cancelImageCopy()
        let sheet = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        sheet.popoverPresentationController?.barButtonItem = shareItem
        present(sheet, animated: true)
    }

    @objc private func close() {
        guard !closing else { return }
        closing = true
        analysisTask?.cancel()
        cancelImageCopy()
        dismiss(animated: true, completion: onClose)
    }
    override func accessibilityPerformEscape() -> Bool {
        if selecting { cancelSelection() } else { close() }
        return true
    }
}

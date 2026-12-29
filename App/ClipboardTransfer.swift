import UIKit
import UniformTypeIdentifiers

enum ClipboardTransfer {
    case type(String)
    case file(String, Data)

    // HID print is a sequence of US keyboard events. Never type control characters
    // (especially Return), truncate a line or silently drop unsupported characters.
    static func text(_ value: String) -> ClipboardTransfer? {
        guard !value.isEmpty, value.utf8.count <= ClipboardDisc.maximumDataLength else { return nil }
        if value.utf8.count <= 1024 && value.utf8.allSatisfy({ (32...126).contains($0) }) {
            return .type(value)
        }
        return .file("TEXT.TXT", Data(value.utf8))
    }
}

/// A preview for a single, user-initiated paste. Never poll or synchronize the pasteboard.
final class ClipboardComposer: UIViewController, UITextViewDelegate {
    var send: ((ClipboardTransfer) -> Void)?
    private let text = UITextView()
    private let image = UIImageView()
    private let hint = UILabel()
    private let submit = UIButton(type: .system)
    private var imageData: Data?
    private var generation = 0
    private var loading = false

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "粘贴到电脑"
        view.backgroundColor = ThemePalette.background
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [
            UTType.plainText.identifier, UTType.image.identifier
        ])
        let pasteButton = UIPasteControl(configuration: UIPasteControl.Configuration())
        pasteButton.target = self
        let clear = UIButton(type: .system)
        clear.setTitle("清空", for: .normal)
        clear.addAction(UIAction { [weak self] _ in self?.reset() }, for: .touchUpInside)
        let actions = UIStackView(arrangedSubviews: [pasteButton, UIView(), clear])
        actions.alignment = .center
        let preview = UIView()
        preview.backgroundColor = ThemePalette.field
        preview.layer.cornerRadius = 12
        preview.clipsToBounds = true
        text.delegate = self
        text.autocorrectionType = .no
        text.autocapitalizationType = .none
        text.smartQuotesType = .no
        text.smartDashesType = .no
        text.font = .preferredFont(forTextStyle: .body)
        text.textColor = ThemePalette.text
        text.accessibilityLabel = "待发送文本"
        text.backgroundColor = .clear
        text.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        image.contentMode = .scaleAspectFit
        for child in [text, image] as [UIView] {
            preview.addSubview(child)
            child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            child.frame = preview.bounds
        }
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textColor = ThemePalette.secondaryText
        hint.numberOfLines = 0
        hint.setContentCompressionResistancePriority(.required, for: .vertical)
        submit.configuration = .filled()
        submit.addAction(UIAction { [weak self] _ in self?.submitPreview() }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [actions, preview, hint, submit])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)
        scroll.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        let content = scroll.contentLayoutGuide
        let fill = content.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            actions.heightAnchor.constraint(equalToConstant: 40),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 96),
            submit.heightAnchor.constraint(equalToConstant: 44), fill
        ])
        let bar = UIToolbar()
        bar.items = [UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
                     UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(finishEditing))]
        bar.sizeToFit()
        text.inputAccessoryView = bar
        refresh()
    }

    @objc private func finishEditing() { text.resignFirstResponder() }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        generation += 1
    }

    private func reset() {
        generation += 1
        loading = false
        image.image = nil
        imageData = nil
        text.text = ""
        refresh()
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard let provider = itemProviders.first, !loading else { return }
        finishEditing()
        reset()
        loading = true
        refresh()
        let request = generation
        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                let picture = object as? UIImage
                let data = picture.flatMap { source -> Data? in
                    let pixels = source.size.width * source.size.height * source.scale * source.scale
                    guard pixels > 0, pixels <= 32_000_000 else { return nil }
                    return source.pngData()
                }
                DispatchQueue.main.async {
                    guard let self, self.generation == request else { return }
                    self.loading = false
                    guard let data, !data.isEmpty, data.count <= ClipboardDisc.maximumDataLength else {
                        self.refresh()
                        self.hint.text = "图片不可用、超过 3200 万像素或 PNG 超过 16 MiB，可改用文件传输。"
                        return
                    }
                    self.image.image = picture
                    self.imageData = data
                    self.refresh()
                }
            }
        } else {
            provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
                let value = (object as? NSString).map { $0 as String }
                DispatchQueue.main.async {
                    guard let self, self.generation == request else { return }
                    self.loading = false
                    self.text.text = value ?? ""
                    self.refresh()
                    if value == nil { self.hint.text = "未获取到文字，请在输入框内长按粘贴。" }
                }
            }
        }
    }

    func textViewDidChange(_ textView: UITextView) { refresh() }

    private var transfer: ClipboardTransfer? {
        if let imageData { return .file("IMAGE.PNG", imageData) }
        return ClipboardTransfer.text(text.text ?? "")
    }

    private func refresh() {
        image.isHidden = imageData == nil
        text.isHidden = !image.isHidden
        text.isEditable = !loading
        let item = transfer
        submit.isEnabled = !loading && item != nil
        switch item {
        case .type:
            submit.configuration?.title = "键入到电脑"
            hint.text = "请先将电脑光标放在目标输入框，并切换到英文键盘。发送后不会自动按回车。"
        case .file(let name, _):
            submit.configuration?.title = "传为文件"
            hint.text = "\(name) 将通过只读光驱传输。中文、多行文字和图片可在电脑上打开后复制。"
        case nil:
            submit.configuration?.title = "发送"
            hint.text = loading ? "正在读取…" : (text.hasText ? "内容超过 16 MiB，请改用文件传输。" :
                "点「粘贴」预览一段文字或一张图片，也可以直接输入文字。")
        }
    }

    private func submitPreview() {
        guard !loading, let item = transfer else { return }
        finishEditing()
        switch item {
        case .type:
            deliver(item)
        case .file:
            let alert = UIAlertController(title: "上传并挂载只读光驱？",
                message: "内容会保存为 KVM 存储上的 ISO 文件。弹出光驱不会删除文件，请在使用后从设备端清理。",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "上传并挂载", style: .default) { [weak self] _ in
                self?.deliver(item)
            })
            present(alert, animated: true)
        }
    }

    private func deliver(_ item: ClipboardTransfer) {
        guard viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive else { return }
        let callback = send
        navigationController?.popViewController(animated: false)
        callback?(item)
    }
}

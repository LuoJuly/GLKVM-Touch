import UIKit

final class DiagnosticsController: UIViewController {
    private let diagnostics: Diagnostics
    private let textView = UITextView()
    private let enabledSwitch = UISwitch()
    private let refreshButton = UIButton(type: .system)
    private let exportButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private var activeExports = Set<URL>()

    init(diagnostics: Diagnostics = .shared) {
        self.diagnostics = diagnostics
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        for url in activeExports { diagnostics.discardExport(url) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemePalette.background
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16)
        ])

        let close = action("xmark.circle.fill", "关闭") { [weak self] in self?.dismiss(animated: true) }
        close.configuration?.baseForegroundColor = ThemePalette.secondaryText
        close.widthAnchor.constraint(equalToConstant: 44).isActive = true
        close.heightAnchor.constraint(equalToConstant: 44).isActive = true
        close.accessibilityIdentifier = "diagnosticsClose"
        let header = UIStackView(arrangedSubviews: [textLabel("运行日志", 24, .bold), close])
        header.axis = .horizontal
        header.alignment = .center
        stack.addArrangedSubview(header)
        stack.addArrangedSubview(textLabel("本机脱敏诊断日志，不记录账号、密码、URL、IP、MAC、键值或网页内容，不上传，不参与备份。", 13, .regular, ThemePalette.secondaryText))

        enabledSwitch.onTintColor = mint
        enabledSwitch.isOn = diagnostics.isEnabled
        enabledSwitch.accessibilityIdentifier = "diagnosticsEnabled"
        enabledSwitch.accessibilityLabel = "记录运行日志"
        enabledSwitch.addAction(UIAction { [weak self] _ in self?.enabledChanged() }, for: .valueChanged)
        let toggleRow = UIStackView(arrangedSubviews: [textLabel("记录运行日志", 15, .medium), UIView(), enabledSwitch])
        toggleRow.axis = .horizontal
        toggleRow.alignment = .center
        stack.addArrangedSubview(toggleRow)

        refreshButton.setTitle("刷新", for: .normal)
        refreshButton.setTitleColor(mint, for: .normal)
        refreshButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        refreshButton.accessibilityIdentifier = "diagnosticsRefresh"
        refreshButton.addAction(UIAction { [weak self] _ in self?.refreshTapped() }, for: .touchUpInside)
        exportButton.setTitle("导出日志", for: .normal)
        exportButton.setTitleColor(mint, for: .normal)
        exportButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        exportButton.accessibilityIdentifier = "diagnosticsExport"
        exportButton.addAction(UIAction { [weak self] _ in self?.exportTapped() }, for: .touchUpInside)
        clearButton.setTitle("清空日志", for: .normal)
        clearButton.setTitleColor(ThemePalette.danger, for: .normal)
        clearButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        clearButton.accessibilityIdentifier = "diagnosticsClear"
        clearButton.addAction(UIAction { [weak self] _ in self?.clearTapped() }, for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [refreshButton, exportButton, clearButton, UIView()])
        buttons.axis = .horizontal
        buttons.spacing = 18
        buttons.alignment = .center
        stack.addArrangedSubview(buttons)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = ThemePalette.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.accessibilityIdentifier = "diagnosticsStatus"
        stack.addArrangedSubview(statusLabel)

        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = ThemePalette.card
        textView.textColor = ThemePalette.text
        textView.layer.cornerRadius = 12
        textView.layer.borderWidth = 0.7
        textView.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        textView.accessibilityIdentifier = "diagnosticsText"
        textView.accessibilityLabel = "运行日志内容"
        textView.setContentHuggingPriority(.defaultLow, for: .vertical)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        stack.addArrangedSubview(textView)

        diagnostics.record(.logsOpened)
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        textView.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
    }

    private func reload() {
        diagnostics.loadText { [weak self] text in
            guard let self else { return }
            self.textView.text = text.isEmpty ? "暂无日志" : text
            self.statusLabel.text = self.diagnostics.isEnabled ? "日志记录已开启" : "日志记录已关闭，已有日志仍可导出或清空"
            if !text.isEmpty {
                self.textView.scrollRangeToVisible(NSRange(location: (self.textView.text as NSString).length, length: 0))
            }
        }
    }

    private func enabledChanged() {
        diagnostics.setEnabled(enabledSwitch.isOn)
        diagnostics.flush { [weak self] in self?.reload() }
    }

    private func refreshTapped() {
        diagnostics.flush { [weak self] in self?.reload() }
    }

    private func clearTapped() {
        let alert = UIAlertController(title: "清空运行日志？",
                                      message: "此操作只删除本机诊断日志，不影响登录、密码或设置。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.diagnostics.record(.logsCleared)
            self.diagnostics.clear { [weak self] in self?.reload() }
        })
        present(alert, animated: true)
    }

    private func exportTapped() {
        exportButton.isEnabled = false
        let activeDiagnostics = diagnostics
        diagnostics.exportFile { [weak self] url in
            guard let self else {
                if let url { activeDiagnostics.discardExport(url) }
                return
            }
            self.exportButton.isEnabled = true
            guard let url else {
                activeDiagnostics.record(.logsExported(false))
                self.statusLabel.text = "导出失败，请稍后重试"
                return
            }
            self.activeExports.insert(url)
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            activity.completionWithItemsHandler = { [weak self] _, _, _, _ in
                self?.activeExports.remove(url)
                activeDiagnostics.discardExport(url)
                activeDiagnostics.record(.logsExported(true))
            }
            activity.popoverPresentationController?.sourceView = self.exportButton
            activity.popoverPresentationController?.sourceRect = self.exportButton.bounds
            self.present(activity, animated: true)
        }
    }
}

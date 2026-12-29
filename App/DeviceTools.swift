import UIKit
import AVFoundation
import UniformTypeIdentifiers

@MainActor
final class DeviceTools: UITableViewController, UIDocumentPickerDelegate {
    var openWeb: (() -> Void)?
    private weak var session: NativeWebRTCSession?
    private var job: Task<Void, Never>?
    private var hid: DeviceHID?
    private var disk: DeviceInfo?
    private var hosts: [DeviceInfo] = []
    private var atx: DeviceInfo?
    private var hasFinger = false
    private var exportDirectory: URL?
    private var pickingExchange = false
    private var transferID: UUID?
    private weak var initialClient: NativeKVMDClient?
    // Keep receipts only for the lifetime of this authenticated client, including
    // while the user closes the sheet to copy files on the remote computer.
    private final class Receipts { var sizes: [String: Int] = [:] }
    private static let byClient = NSMapTable<NativeKVMDClient, Receipts>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    private let receipts: Receipts
    private var status = "正在读取设备能力…"
    private var draft: SessionMedia
    private var observer: NSObjectProtocol?
    private let transfersOnly: Bool
    private let categories = UISegmentedControl(items: ["音视频", "键鼠", "文件", "电源"])

    init(session: NativeWebRTCSession, transfersOnly: Bool = false) {
        self.transfersOnly = transfersOnly
        self.session = session
        let client = session.settingsClient()
        initialClient = client
        if let client, let existing = Self.byClient.object(forKey: client) {
            receipts = existing
        } else {
            let created = Receipts()
            receipts = created
            if let client { Self.byClient.setObject(created, forKey: client) }
        }
        draft = session.media
        super.init(style: .insetGrouped)
        title = transfersOnly ? "粘贴与文件传输" : "设备与媒体"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(done))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .refresh, target: self, action: #selector(reload))
        tableView.backgroundColor = ThemePalette.background
        tableView.tintColor = ThemePalette.accent
        tableView.sectionHeaderTopPadding = 4
        if !transfersOnly {
            let header = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 48))
            categories.frame = header.bounds.insetBy(dx: 16, dy: 7)
            categories.autoresizingMask = [.flexibleWidth]
            categories.selectedSegmentIndex = 0
            categories.addTarget(self, action: #selector(changeCategory), for: .valueChanged)
            header.addSubview(categories)
            tableView.tableHeaderView = header
        }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in
                self?.job?.cancel()
                self?.draft.stopCapture()
                self?.navigationController?.dismiss(animated: false)
            }
        reload()
    }

    @objc private func changeCategory() {
        tableView.reloadData()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.isBeingDismissed == true || isBeingDismissed { job?.cancel() }
    }

    deinit {
        job?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
    }

    @objc private func done() {
        job?.cancel()
        dismiss(animated: true)
    }

    private struct Row {
        let icon: String
        let label: String
        let detail: String
        let tap: (() -> Void)?
        init(_ icon: String, _ label: String, _ detail: String = "", tap: (() -> Void)? = nil) {
            self.icon = icon
            self.label = label
            self.detail = detail
            self.tap = tap
        }
    }
    private typealias Section = (title: String, rows: [Row], note: String)

    private func sections() -> [Section] {
        let pasteRow = Row("doc.on.clipboard", "粘贴到电脑", "预览文字或图片") { self.paste() }
        if transfersOnly || categories.selectedSegmentIndex == 2 {
            let share = Row("globe", "网页版文件共享", "大文件或文件夹") {
                self.confirm("转到设备网页版？",
                    "原生连接将停止，可能需要重新登录。进入「虚拟介质 → 挂载到远端 → 文件共享」。电脑可在 GLKVM 盘内取放文件，停止共享后再下载。") {
                    self.dismiss(animated: true, completion: self.openWeb)
                }
            }
            return [("剪贴板", [pasteRow], "")] + diskSections(share: share)
        }
        let media = [
            Row("speaker.wave.2", "远程声音", draft.sound ? "开启" : "关闭") {
                self.draft.sound.toggle()
                if !self.draft.sound { self.draft.microphone = false; self.draft.backgroundAudio = false }
            },
            Row("mic", "麦克风", draft.microphone ? "发送到电脑" : "关闭") {
                self.draft.microphone.toggle()
                if self.draft.microphone { self.draft.sound = true; self.draft.backgroundAudio = false }
            },
            Row("video", "前置摄像头（实验）", draft.camera ? "发送到电脑" : "关闭") {
                self.draft.camera.toggle()
                if self.draft.camera { self.draft.backgroundAudio = false }
            },
            Row("headphones", "后台继续播放", draft.backgroundAudio ? "开启" : "关闭") {
                self.draft.backgroundAudio.toggle()
                if self.draft.backgroundAudio { self.draft.sound = true; self.draft.stopCapture() }
            },
            Row("shield.lefthalf.filled", "视频纠错", session?.fecStatus ?? "")
        ]
        let webMedia = Row("globe", "FEC 与摄像头", "设备网页版") {
            self.confirm("切换到设备网页？", "原生传输将停止。摄像头转发需要支持 WebRTC (FEC) 的固件，可能需要重新登录。") {
                let action = self.openWeb
                self.dismiss(animated: true, completion: action)
            }
        }
        var mediaSections: [Section] = [("会话音视频", media, "后台仅收听，离开前台即停止采集。")]
        if draft != session?.media {
            let apply = Row("checkmark.circle.fill", "应用音视频设置", draft.needsRTC ? "切换到 WebRTC" : "恢复原传输方式") { self.applyMedia() }
            mediaSections.append(("待应用", [apply], ""))
        }
        if categories.selectedSegmentIndex == 0 {
            return mediaSections + [("更多设置", [webMedia], "")]
        }
        var input: [Row] = []
        if let hid {
            let currentMode: String?
            if hid.relative {
                currentMode = "相对鼠标"
            } else if ["usb", "absolute"].contains(hid.active ?? "") {
                currentMode = "绝对鼠标"
            } else {
                currentMode = nil
            }
            if let output = hid.target(!hid.relative) {
                input.append(Row("computermouse", "鼠标模式", currentMode ?? "模式未识别") {
                    self.confirm("切换为\(hid.relative ? "绝对鼠标" : "相对鼠标")？", "设备可能重新连接 USB。绝对鼠标发送坐标，相对鼠标发送移动增量。") {
                        self.updateHID("mouse_output", output)
                    }
                })
            } else {
                input.append(Row("computermouse", "鼠标模式", hid.relative ? "相对鼠标 · 固件未提供切换" : "固件未提供切换"))
            }
            if let active = hid.jiggler {
                input.append(Row("timer", "鼠标抖动防休眠", active ? "已开启" : "已关闭") {
                    self.confirm(active ? "关闭防休眠？" : "开启防休眠？", "设备端设置会在断开远控后继续生效。") {
                        self.updateHID("jiggler", active ? "0" : "1")
                    }
                })
            }
        }
        if categories.selectedSegmentIndex == 1 {
            if hid == nil { input.append(Row("computermouse", "设备键鼠设置", "暂不可用")) }
            return [("设备键鼠", input, ""), ("输入", [pasteRow], "")]
        }
        var wakeRows: [Row] = [
            Row("network", "网络唤醒", "输入 MAC 地址") { self.wakePrompt() }
        ]
        for item in hosts {
            guard let raw = item["mac"] as? String, let mac = DeviceEndpoint.mac(raw) else { continue }
            wakeRows.append(Row("desktopcomputer", item["name"] as? String ?? "唤醒", mac) { self.wake(mac) })
        }
        var power: [Row] = []
        if let atx, atx["enabled"] as? Bool == true, atx["busy"] as? Bool != true {
            let led = (atx["leds"] as? DeviceInfo)?["power"] as? Bool
            for (button, label) in [("power", "按电源键"), ("power_long", "长按强制关机"), ("reset", "硬件重启")] {
                power.append(Row("power", "ATX · " + label, led.map { $0 ? "电源灯亮" : "电源灯灭" } ?? "") {
                    self.confirm(label + "？", "这会直接操作受控电脑，可能造成未保存的数据丢失。", danger: true) {
                        self.issue(.power, ["button": button])
                    }
                })
            }
        }
        if hasFinger {
            power.append(Row("hand.tap", "手指机器人", "短按 0.5 秒") {
                self.confirm("触发机械按键？", "请先确认机械臂的位置和目标按键。", danger: true) {
                    self.issue(.press, ["angle_enum": "1", "press_time": "500"])
                }
            })
        }
        var result: [Section] = [("网络唤醒", wakeRows, "")]
        if !power.isEmpty { result.append(("硬件操作", power, "操作前请保存电脑上的工作。")) }
        return result
    }

    private func diskSections(share: Row) -> [Section] {
        var rows: [Row] = []
        guard let disk, disk["enabled"] as? Bool == true, disk["online"] as? Bool != false,
              let drive = disk["drive"] as? DeviceInfo, let connected = drive["connected"] as? Bool,
              disk["busy"] as? Bool != true else {
            return [("虚拟介质", [Row("externaldrive", "设备存储", disk == nil ? "未获取状态" : "暂不可用"), share], "")]
        }
        if connected {
            let current = (drive["image"] as? DeviceInfo)?["name"] as? String
            if let current, DeviceEndpoint.validImage(current) {
                rows.append(Row("eject", "安全弹出虚拟介质", current) {
                    self.confirm("已在电脑上安全移除？", "请先在电脑上完成复制并安全移除 \(current)。确认后断开介质，未写完的数据可能丢失。") {
                        self.eject(current)
                    }
                })
            } else {
                rows.append(Row("externaldrive", "无法识别已连接的介质", "请在设备网页版检查"))
            }
            let hint = drive["rw"] as? Bool == true ? "文件放在根目录，先在电脑上安全移除，再弹出。" : "弹出后仍保留镜像。"
            return [("已连接到电脑", rows, hint), ("其他方式", [share], "")]
        }
        let files = DeviceEndpoint.images(disk) ?? [:]
        if disk["online"] as? Bool == true, disk["busy"] as? Bool == false, drive["rw"] is Bool,
           DeviceEndpoint.images(disk) != nil {
            rows.append(Row("arrow.up.doc", "发送文件到电脑", "单个 ≤ 15 MiB") { self.pick(exchange: true) })
            rows.append(Row("externaldrive", "从电脑取文件", "挂载空白临时盘") { self.createExchange(nil) })
        }
        var result: [Section] = []
        if !rows.isEmpty { result.append(("临时 U 盘 · 16 MiB", rows, "复制到根目录，弹出后点镜像取回文件。")) }
        var temporary: [Row] = []
        var stored = [Row("square.and.arrow.up", "上传到 KVM 存储", "文件或镜像") { self.pick() }, share]
        let names = files.keys.sorted { a, b in
            let left = (files[a] as? DeviceInfo)?["mod_ts"] as? Double ?? 0
            let right = (files[b] as? DeviceInfo)?["mod_ts"] as? Double ?? 0
            return left == right ? a < b : left > right
        }
        for name in names where DeviceEndpoint.validImage(name) {
            guard let item = files[name] as? DeviceInfo, item["complete"] as? Bool != false else { continue }
            let owned = receipts.sizes[name].map { DeviceEndpoint.canUseTemporary(disk, name: name, size: $0) } == true
            let serial = DeviceEndpoint.canUseTemporary(disk, name: name, size: ExchangeDisk.size) ? ExchangeDisk.serial(for: name) : nil
            let action = { self.imageActions(name, item: item, serial: serial, owned: owned) }
            let iso = name.lowercased().hasSuffix(".iso")
            if owned || serial != nil {
                let title = iso ? "剪贴板光驱" : "临时 U 盘"
                let detail = serial != nil ? "取回文件或管理" : "下载或清理"
                temporary.append(Row(iso ? "opticaldisc" : "externaldrive", title + " · " + String(name.dropFirst(6).prefix(6)), detail, tap: action))
            } else {
                let size = (item["size"] as? NSNumber).map { ByteCountFormatter.string(fromByteCount: $0.int64Value, countStyle: .file) }
                stored.append(Row("doc", name, size ?? "", tap: action))
            }
        }
        if !temporary.isEmpty { result.insert(("临时镜像", temporary, "仅本次会话创建的镜像可手动清理。"), at: 0) }
        result.append(("KVM 存储", stored, "传输时请保持前台。"))
        return result
    }

    private func imageActions(_ name: String, item: DeviceInfo, serial: UInt32?, owned: Bool) {
        let menu = UIAlertController(title: name, message: nil, preferredStyle: .actionSheet)
        if let serial {
            menu.addAction(UIAlertAction(title: "取回临时 U 盘文件", style: .default) { _ in
                self.confirm("保存盘内文件？", "导出根目录的全部普通文件。文件夹、隐藏文件和系统文件不会导出。请只保存可信来源的文件。") {
                    self.download(name, serial: serial)
                }
            })
            if owned {
                menu.addAction(UIAlertAction(title: "重新挂载读写 U 盘", style: .default) { _ in
                    self.confirm("允许电脑读写临时盘？", name) { self.mount(name, iso: false, writable: true) }
                })
            }
        }
        menu.addAction(UIAlertAction(title: serial == nil ? "保存到“文件”" : "保存完整镜像", style: .default) { _ in self.download(name) })
        if ["iso", "img"].contains((name as NSString).pathExtension.lowercased()) {
            let iso = name.lowercased().hasSuffix(".iso")
            menu.addAction(UIAlertAction(title: iso ? "挂载只读光驱" : "挂载只读磁盘", style: .default) { _ in
                self.confirm("挂载到受控电脑？", name) { self.mount(name, iso: iso) }
            })
        }
        if owned {
            menu.addAction(UIAlertAction(title: "清理本次临时镜像", style: .destructive) { _ in
                self.confirm("永久删除这个临时镜像？", "\(name)\n将选中并删除整个镜像，包括电脑写入的文件。请先确认已取回所需内容。", danger: true) {
                    self.removeTemporary(name, modified: item["mod_ts"] as? NSNumber)
                }
            })
        }
        menu.addAction(UIAlertAction(title: "取消", style: .cancel))
        menu.popoverPresentationController?.sourceView = view
        menu.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(menu, animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections().count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections()[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections()[section].title }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { sections()[section].note }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections()[indexPath.section].rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "tool") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "tool")
        var content = row.detail.count <= 18 ? UIListContentConfiguration.valueCell() : .subtitleCell()
        content.text = row.label
        content.secondaryText = row.detail.isEmpty ? nil : row.detail
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: row.icon)
        content.imageProperties.tintColor = row.icon == "checkmark.circle.fill" ? ThemePalette.accent : .secondaryLabel
        cell.contentConfiguration = content
        cell.accessoryType = row.tap == nil ? .none : .disclosureIndicator
        cell.selectionStyle = row.tap == nil ? .none : .default
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard job == nil else { return }
        sections()[indexPath.section].rows[indexPath.row].tap?()
        tableView.reloadData()
    }

    private func confirm(_ title: String, _ message: String, danger: Bool = false, run: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "确认", style: danger ? .destructive : .default) { _ in run() })
        present(alert, animated: true)
    }

    private func note(_ text: String) {
        let alert = UIAlertController(title: text, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }

    private func applyMedia() {
        let value = draft
        Task {
            if value.microphone, !(await AVCaptureDevice.requestAccess(for: .audio)) {
                note("请在系统设置中允许麦克风访问")
                return
            }
            if value.camera, !(await AVCaptureDevice.requestAccess(for: .video)) {
                note("请在系统设置中允许相机访问")
                return
            }
            guard self.viewIfLoaded?.window != nil, let session = self.session,
                  session.settingsClient() != nil, value == self.draft else { return }
            self.dismiss(animated: true) { session.changeMedia(value) }
        }
    }

    @objc private func cancelTransfer() {
        job?.cancel()
        navigationItem.rightBarButtonItem?.isEnabled = false
    }

    private func performJob(_ label: String, refresh: Bool = true, success: String? = nil, transfer: Bool = false,
                            work: @escaping (NativeKVMDClient) async throws -> Void) {
        guard job == nil else { return }
        guard let client = session?.settingsClient(), client === initialClient else { note("会话已变化，请重新打开"); return }
        status = label
        navigationItem.prompt = label
        let refreshItem = navigationItem.rightBarButtonItem
        if transfer {
            navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelTransfer))
        } else {
            refreshItem?.isEnabled = false
        }
        isModalInPresentation = true
        navigationController?.isModalInPresentation = true
        job = Task {
            defer {
                self.job = nil
                self.isModalInPresentation = false
                self.navigationController?.isModalInPresentation = false
                refreshItem?.isEnabled = true
                self.navigationItem.rightBarButtonItem = refreshItem
                self.navigationItem.prompt = self.status.isEmpty ? nil : self.status
                self.tableView.reloadData()
            }
            do {
                try await work(client)
                try Task.checkCancellation()
                guard self.session?.settingsClient() === client else { throw NativeSessionError.cancelled }
                self.status = success ?? (refresh ? "操作已提交" : "")
                if refresh { await self.readState(client) }
            } catch {
                if Task.isCancelled {
                    self.status = "已取消，请刷新核对介质状态"
                } else if let error = error as? TransferError {
                    self.status = error.message
                } else if let error = error as? ExchangeDisk.Failure {
                    switch error {
                    case .tooLarge: self.status = "文件超过 15 MiB，可尝试网页版共享"
                    case .empty: self.status = "根目录没有可取回的普通文件"
                    case .invalidName: self.status = "文件名不兼容，请改名或保存完整镜像"
                    case .invalid: self.status = "无法安全读取临时盘，可保存完整镜像"
                    }
                } else if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
                    self.status = "存储空间不足，请检查设备和本机可用空间"
                } else {
                    self.status = "未能确认结果，请刷新检查设备状态"
                }
                if refresh && !Task.isCancelled { await self.readState(client) }
            }
        }
    }

    @objc private func reload() {
        performJob("正在读取设备状态…", refresh: false) { client in await self.readState(client) }
    }

    private func readState(_ client: NativeKVMDClient) async {
        if transfersOnly {
            let state = try? await client.deviceInfo(.media)
            guard !Task.isCancelled, session?.settingsClient() === client else { return }
            disk = state
            return
        }
        async let input = try? client.deviceInfo(.hid)
        async let atx = try? client.deviceInfo(.atx)
        async let finger = try? client.deviceInfo(.finger)
        async let wake = try? client.deviceInfo(.wol)
        async let msd = try? client.deviceInfo(.media)
        let values = await (input, atx, finger, wake, msd)
        guard !Task.isCancelled, session?.settingsClient() === client else { return }
        hid = values.0.map(DeviceHID.init)
        if let hid { session?.setRelativeHID(hid.relative) }
        self.atx = values.1
        hasFinger = values.2?["exist"] as? Bool == true
        hosts = values.3?["devices"] as? [DeviceInfo] ?? []
        disk = values.4
    }

    private func updateHID(_ key: String, _ value: String) {
        performJob("正在更新 USB 设置…") { client in
            _ = try await client.deviceInfo(.mouse, [key:value])
            let hid = DeviceHID(try await client.deviceInfo(.hid))
            self.session?.setRelativeHID(hid.relative)
            guard key == "mouse_output" ? hid.active == value : hid.jiggler == (value == "1") else {
                throw NativeSessionError.invalidResponse
            }
        }
    }

    private func issue(_ api: DeviceEndpoint, _ params: [String:String]) {
        performJob("正在提交…") { client in _ = try await client.deviceInfo(api, params) }
    }

    private func paste() {
        guard let client = session?.settingsClient() else { note("请先连接设备"); return }
        let composer = ClipboardComposer()
        composer.send = { [weak self, weak client] item in
            guard let self else { return }
            guard let client, self.session?.settingsClient() === client else {
                self.note("会话已变化，请重新打开")
                return
            }
            switch item {
            case .type(let text):
                self.performJob("正在输入…", refresh: false, success: "已发送键盘输入") { client in
                    _ = try await client.deviceInfo(.typing, text: text)
                }
            case .file(let fileName, let data):
                self.sendFile(data, named: fileName)
            }
        }
        navigationController?.pushViewController(composer, animated: true)
    }

    private enum TransferError: Error {
        case busy, notMounted, changed, exists
        var message: String {
            switch self {
            case .busy: return "请先确认存储可用并弹出已连接的介质"
            case .notMounted: return "已上传，挂载未确认，请检查介质或使用网页版"
            case .changed: return "介质状态已变化或不支持操作，请刷新检查"
            case .exists: return "文件已存在或无法确认名称，请刷新检查"
            }
        }
    }

    private func sendFile(_ data: Data, named fileName: String) {
        sendTemporary(iso: true, success: "请在电脑光驱中打开 \(fileName)") { _ in
            try ClipboardDisc.make(data: data, fileName: fileName)
        }
    }

    private func createExchange(_ source: URL?) {
        let description = source.map { "\($0.lastPathComponent)\n" } ?? ""
        confirm("挂载读写临时 U 盘？", description + "将在 KVM 存储新建 16 MiB 镜像，电脑可以读写。取回文件请放在根目录。用完后先在电脑上安全移除，再回这里弹出和清理。") {
            self.sendTemporary(iso: false, success: "临时盘已挂载，请在电脑中打开 GLKVM TOUCH") { name in
                guard let serial = ExchangeDisk.serial(for: name) else { throw ExchangeDisk.Failure.invalid }
                guard let source else { return try ExchangeDisk.make(serial: serial) }
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: source)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: ExchangeDisk.maximumFileSize + 1) ?? Data()
                guard try handle.seekToEnd() == UInt64(data.count) else { throw ExchangeDisk.Failure.tooLarge }
                return try ExchangeDisk.make(serial: serial, file: .init(name: source.lastPathComponent, data: data))
            }
        }
    }

    private func transfer(_ client: NativeKVMDClient, name: String, upload: URL? = nil) async throws -> URL? {
        try Task.checkCancellation()
        guard session?.settingsClient() === client else { throw NativeSessionError.cancelled }
        let id = UUID()
        transferID = id
        let label = upload == nil ? "下载" : "上传"
        navigationItem.prompt = label + "中…"
        defer { transferID = nil }
        return try await client.transferImage(name, upload: upload) { [weak self] done, total in
            guard let self, self.transferID == id else { return }
            let percent = total > 0 ? String(format: "%.0f%% · ", min(100, Double(done) / Double(total) * 100)) : ""
            self.navigationItem.prompt = label + " " + percent + ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
        }
    }

    private func sendTemporary(iso: Bool, success: String, make: @escaping @Sendable (String) throws -> Data) {
        let name = "Touch-" + UUID().uuidString + (iso ? ".iso" : ".img")
        performJob("正在准备临时介质…", success: success, transfer: true) { client in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            defer { try? FileManager.default.removeItem(at: url) }
            let size = try await Task.detached(priority: .userInitiated) {
                let contents = try make(name)
                try contents.write(to: url, options: [.atomic, .completeFileProtection])
                return contents.count
            }.value
            let state = try await client.deviceInfo(.media)
            guard DeviceEndpoint.canAttachDisc(state) else { throw TransferError.busy }
            guard let files = DeviceEndpoint.images(state), files[name] == nil else { throw TransferError.exists }
            if !iso {
                guard state["online"] as? Bool == true, state["busy"] as? Bool == false,
                      (state["drive"] as? DeviceInfo)?["rw"] is Bool else { throw TransferError.changed }
            }
            let parts = (state["storage"] as? DeviceInfo)?["parts"] as? DeviceInfo
            if let free = (parts?[""] as? DeviceInfo)?["free"] as? Int, free < size { throw CocoaError(.fileWriteOutOfSpace) }
            _ = try await self.transfer(client, name: name, upload: url)
            self.receipts.sizes[name] = size
            self.navigationItem.rightBarButtonItem?.isEnabled = false
            self.navigationItem.prompt = "正在挂载并核对介质…"
            do {
                try await self.attach(name, iso: iso, writable: !iso, client: client)
            } catch {
                try Task.checkCancellation()
                throw TransferError.notMounted
            }
        }
    }

    private func wakePrompt() {
        let alert = UIAlertController(title: "发送唤醒包", message: "由 KVM 向目标网卡发送", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "AA:BB:CC:DD:EE:FF"; $0.autocapitalizationType = .allCharacters }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "发送", style: .default) { [weak alert] _ in
            guard let mac = DeviceEndpoint.mac(alert?.textFields?.first?.text ?? "") else {
                self.note("请检查 MAC 地址")
                return
            }
            self.issue(.wake, ["mac": mac])
        })
        present(alert, animated: true)
    }

    private func wake(_ mac: String) {
        confirm("向网卡发送唤醒包？", mac) { self.issue(.wake, ["mac": mac]) }
    }

    private func mount(_ name: String, iso: Bool, writable: Bool = false) {
        performJob("正在挂载…") { client in
            try await self.attach(name, iso: iso, writable: writable, client: client)
        }
    }

    private func currentDrive(_ client: NativeKVMDClient) async throws -> DeviceInfo {
        let state = try await client.deviceInfo(.media)
        guard session?.settingsClient() === client else { throw NativeSessionError.cancelled }
        return state
    }

    private func attach(_ name: String, iso: Bool, writable: Bool, client: NativeKVMDClient) async throws {
        let before = try await currentDrive(client)
        guard DeviceEndpoint.canAttachDisc(before), let file = DeviceEndpoint.images(before)?[name] as? DeviceInfo,
              file["complete"] as? Bool != false else { throw TransferError.busy }
        if writable {
            guard !iso, receipts.sizes[name] == ExchangeDisk.size, ExchangeDisk.serial(for: name) != nil,
                  DeviceEndpoint.canUseTemporary(before, name: name, size: ExchangeDisk.size) else { throw TransferError.changed }
        }
        _ = try await client.deviceInfo(.select, ["image": name, "cdrom": iso ? "1" : "0", "rw": writable ? "1" : "0"])
        let state = try await currentDrive(client)
        guard DeviceEndpoint.canAttachDisc(state),
              DeviceEndpoint.matchesDrive(state, name: name, iso: iso, writable: writable, connected: false) else {
            throw TransferError.changed
        }
        _ = try await client.deviceInfo(.connect, ["connected":"1"])
        for delay: UInt64 in [250_000_000, 600_000_000, 900_000_000] {
            try await Task.sleep(nanoseconds: delay)
            let after = try await currentDrive(client)
            if DeviceEndpoint.matchesDrive(after, name: name, iso: iso, writable: writable, connected: true) { return }
        }
        throw TransferError.changed
    }

    private func eject(_ name: String) {
        performJob("正在弹出…", success: "已弹出，镜像仍保留在 KVM") { client in
            let state = try await self.currentDrive(client)
            guard state["busy"] as? Bool != true, let drive = state["drive"] as? DeviceInfo,
                  drive["connected"] as? Bool == true, (drive["image"] as? DeviceInfo)?["name"] as? String == name else {
                throw TransferError.changed
            }
            _ = try await client.deviceInfo(.connect, ["connected": "0"])
            for delay: UInt64 in [250_000_000, 600_000_000, 900_000_000] {
                try await Task.sleep(nanoseconds: delay)
                if DeviceEndpoint.canAttachDisc(try await self.currentDrive(client)) { return }
            }
            throw TransferError.changed
        }
    }

    private func removeTemporary(_ name: String, modified: NSNumber?) {
        guard let size = receipts.sizes[name] else { return }
        performJob("正在核对临时镜像…", success: "已清理所选镜像") { client in
            var state = try await self.currentDrive(client)
            guard DeviceEndpoint.canUseTemporary(state, name: name, size: size),
                  (DeviceEndpoint.images(state)?[name] as? DeviceInfo)?["mod_ts"] as? NSNumber == modified else {
                throw TransferError.changed
            }
            // Firmware reports removable only on the selected image. Never connect it here.
            if ((state["drive"] as? DeviceInfo)?["image"] as? DeviceInfo)?["name"] as? String != name {
                _ = try await client.deviceInfo(.select, ["image": name, "cdrom": name.hasSuffix(".iso") ? "1" : "0", "rw": "0"])
                state = try await self.currentDrive(client)
            }
            guard DeviceEndpoint.canRemoveTemporary(state, name: name, size: size),
                  (DeviceEndpoint.images(state)?[name] as? DeviceInfo)?["mod_ts"] as? NSNumber == modified else {
                throw TransferError.changed
            }
            _ = try await client.deviceInfo(.remove, ["image": name])
            let after = try await self.currentDrive(client)
            guard let files = DeviceEndpoint.images(after), files[name] == nil else { throw TransferError.changed }
            self.receipts.sizes.removeValue(forKey: name)
        }
    }

    private func pick(exchange: Bool = false) {
        pickingExchange = exchange
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func download(_ name: String, serial: UInt32? = nil) {
        performJob("正在准备下载…", refresh: false, transfer: true) { client in
            let before = try await self.currentDrive(client)
            guard DeviceEndpoint.canAttachDisc(before), let item = DeviceEndpoint.images(before)?[name] as? DeviceInfo,
                  item["complete"] as? Bool != false else { throw TransferError.busy }
            if serial != nil && !DeviceEndpoint.canUseTemporary(before, name: name, size: ExchangeDisk.size) {
                throw TransferError.changed
            }
            guard let url = try await self.transfer(client, name: name) else { throw NativeSessionError.invalidResponse }
            let directory = url.deletingLastPathComponent()
            defer { if self.exportDirectory == nil { try? FileManager.default.removeItem(at: directory) } }
            try Task.checkCancellation()
            if let size = item["size"] as? Int, try url.resourceValues(forKeys: [.fileSizeKey]).fileSize != size {
                throw TransferError.changed
            }
            var urls = [url]
            if let serial {
                self.navigationItem.prompt = "正在检查临时盘…"
                urls = try await Task.detached(priority: .userInitiated) {
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    let entries = try ExchangeDisk.files(in: data, serial: serial)
                    guard !entries.isEmpty else { throw ExchangeDisk.Failure.empty }
                    let folder = directory.appendingPathComponent("Files", isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                    return try entries.map { entry in
                        let file = folder.appendingPathComponent(entry.name)
                        try entry.data.write(to: file, options: [.withoutOverwriting, .completeFileProtection])
                        return file
                    }
                }.value
            }
            try Task.checkCancellation()
            guard self.session?.settingsClient() === client, self.viewIfLoaded?.window != nil else {
                throw NativeSessionError.cancelled
            }
            self.exportDirectory = directory
            let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
            picker.delegate = self
            self.present(picker, animated: true)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
        exportDirectory = nil
        pickingExchange = false
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if exportDirectory != nil { documentPickerWasCancelled(controller); return }
        guard let url = urls.first else { return }
        if pickingExchange { pickingExchange = false; createExchange(url); return }
        let name = url.lastPathComponent
        let files = (disk?["storage"] as? DeviceInfo)?["images"] as? DeviceInfo
        guard DeviceEndpoint.validImage(name), files?[name] == nil else { note("名称无效或文件已存在"); return }
        confirm("上传到 KVM 存储？", name) {
            self.performJob("正在准备上传…", success: "已上传至 KVM", transfer: true) { client in
                let state = try await self.currentDrive(client)
                guard DeviceEndpoint.canAttachDisc(state), let files = DeviceEndpoint.images(state), files[name] == nil else {
                    throw TransferError.exists
                }
                _ = try await self.transfer(client, name: name, upload: url)
            }
        }
    }
}

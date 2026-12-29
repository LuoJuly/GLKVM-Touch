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
    private var exported: URL?
    private var status = "正在读取设备能力…"
    private var draft: SessionMedia
    private var observer: NSObjectProtocol?
    private let transfersOnly: Bool

    init(session: NativeWebRTCSession, transfersOnly: Bool = false) {
        self.transfersOnly = transfersOnly
        self.session = session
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
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in
                self?.job?.cancel()
                self?.draft.stopCapture()
                self?.navigationController?.dismiss(animated: false)
            }
        reload()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.isBeingDismissed == true || isBeingDismissed { job?.cancel() }
    }

    deinit {
        job?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let exported { try? FileManager.default.removeItem(at: exported) }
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
        let pasteRow = Row("doc.on.clipboard", "粘贴到电脑", "预览文字或图片，确认后发送") { self.paste() }
        if transfersOnly {
            let share = Row("externaldrive.connected.to.line.below", "双向文件共享", "在设备网页版使用 GLKVM U 盘") {
                self.confirm("转到设备网页版？",
                    "原生连接将停止，可能需要重新登录。进入「虚拟介质 → 挂载到远端 → 文件共享」。电脑可在 GLKVM 盘内取放文件，停止共享后再下载。") {
                    self.dismiss(animated: true, completion: self.openWeb)
                }
            }
            return [
                ("本机与电脑", [pasteRow, share], "单行英文、数字和符号可直接键入。中文、多行文字和图片可通过只读光驱传输。双向共享取决于设备固件。"),
                diskSection()
            ]
        }
        var result: [Section] = []
        var media = [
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
        media.append(Row("globe", "固件 WebRTC (FEC) 与摄像头", "打开完整控制台，在会话设置中选择") {
            self.confirm("切换到设备网页？", "原生传输将停止。摄像头转发需要支持 WebRTC (FEC) 的固件，可能需要重新登录。") {
                let action = self.openWeb
                self.dismiss(animated: true, completion: action)
            }
        })
        if draft != session?.media {
            media.append(Row("checkmark.circle.fill", "应用音视频设置", draft.needsRTC ? "切换到 WebRTC" : "恢复登录时的传输方式") { self.applyMedia() })
        }
        result.append(("音视频", media, "按需启用，取决于设备协商。进入后台停止采集。后台播放仅用于收听远程声音，可能增加流量。"))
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
        input.append(pasteRow)
        result.append(("键鼠", input, ""))
        var power: [Row] = [
            Row("network", "网络唤醒", "输入目标电脑 MAC 地址") { self.wakePrompt() }
        ]
        for item in hosts {
            guard let raw = item["mac"] as? String, let mac = DeviceEndpoint.mac(raw) else { continue }
            power.append(Row("desktopcomputer", item["name"] as? String ?? "唤醒", mac) { self.wake(mac) })
        }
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
        result.append(("唤醒与电源", power, "仅显示设备报告可用的 ATX 与手指机器人。"))
        result.append(diskSection())
        return result
    }

    private func diskSection() -> Section {
        var rows: [Row] = []
        guard let disk, disk["enabled"] as? Bool == true, disk["online"] as? Bool != false,
              let drive = disk["drive"] as? DeviceInfo, let connected = drive["connected"] as? Bool,
              disk["busy"] as? Bool != true else {
            return ("虚拟介质", [Row("externaldrive", "暂不可用", "请确认设备存储已启用且空闲")], status)
        }
        if connected {
            let current = (drive["image"] as? DeviceInfo)?["name"] as? String
            rows.append(Row("eject", "弹出虚拟介质", current ?? "已连接") {
                self.confirm("弹出介质？", "请先在受控电脑上安全移除设备。") {
                    self.issue(.connect, ["connected":"0"])
                }
            })
        } else {
            rows.append(Row("square.and.arrow.up", "上传到 KVM 存储", "从“文件”选择文件或镜像") { self.pick() })
        }
        let files = (disk["storage"] as? DeviceInfo)?["images"] as? DeviceInfo ?? [:]
        for name in files.keys.sorted() where DeviceEndpoint.validImage(name) {
            let complete = (files[name] as? DeviceInfo)?["complete"] as? Bool != false
            guard complete else { continue }
            rows.append(Row("doc", name, "保存到“文件”") { self.download(name) })
            if !connected && ["iso","img"].contains((name as NSString).pathExtension.lowercased()) {
                let iso = name.lowercased().hasSuffix(".iso")
                rows.append(Row(iso ? "opticaldisc" : "externaldrive", iso ? "挂载只读光驱" : "挂载只读磁盘", name) {
                    self.confirm("挂载到受控电脑？", name) { self.mount(name, iso: iso) }
                })
            }
        }
        return ("文件与虚拟介质", rows, "上传和下载使用 KVM 存储区。镜像挂载后在电脑上读取。传输时请保持前台。\n" + status)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections().count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections()[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections()[section].title }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { sections()[section].note }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections()[indexPath.section].rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "tool") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "tool")
        var content = cell.defaultContentConfiguration()
        content.text = row.label
        content.secondaryText = row.detail
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: row.icon)
        content.imageProperties.tintColor = ThemePalette.accent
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

    private func performJob(_ label: String, refresh: Bool = true, success: String? = nil,
                            work: @escaping (NativeKVMDClient) async throws -> Void) {
        guard job == nil else { return }
        guard let client = session?.settingsClient() else { note("会话已变化，请重新打开"); return }
        status = label
        navigationItem.prompt = label
        navigationItem.rightBarButtonItem?.isEnabled = false
        isModalInPresentation = true
        navigationController?.isModalInPresentation = true
        job = Task {
            defer {
                self.job = nil
                self.isModalInPresentation = false
                self.navigationController?.isModalInPresentation = false
                self.navigationItem.rightBarButtonItem?.isEnabled = true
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
                if let error = error as? TransferError {
                    self.status = error.message
                } else {
                    self.status = Task.isCancelled ? "已取消" : "未能确认结果，请刷新检查设备状态"
                }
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
        case busy, notMounted
        var message: String {
            switch self {
            case .busy: return "请先确认存储可用并弹出已连接的介质"
            case .notMounted: return "文件已上传，请刷新检查光驱挂载状态"
            }
        }
    }

    private func sendFile(_ data: Data, named fileName: String) {
        let name = "Touch-\(UUID().uuidString.prefix(10)).iso"
        performJob("正在上传并挂载…", success: "请在电脑光驱中打开 \(fileName)") { client in
            let state = try await client.deviceInfo(.media)
            guard DeviceEndpoint.canAttachDisc(state) else { throw TransferError.busy }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            defer { try? FileManager.default.removeItem(at: url) }
            try await Task.detached(priority: .userInitiated) {
                let contents = try ClipboardDisc.make(data: data, fileName: fileName)
                try contents.write(to: url, options: [.atomic, .completeFileProtection])
            }.value
            try Task.checkCancellation()
            guard self.session?.settingsClient() === client else { throw NativeSessionError.cancelled }
            _ = try await client.transferImage(name, upload: url)
            do {
                let fresh = try await client.deviceInfo(.media)
                guard DeviceEndpoint.canAttachDisc(fresh), self.session?.settingsClient() === client else {
                    throw TransferError.notMounted
                }
                try await self.attach(name, iso: true, client: client)
                for delay: UInt64 in [250_000_000, 600_000_000, 900_000_000] {
                    try await Task.sleep(nanoseconds: delay)
                    guard self.session?.settingsClient() === client else { throw NativeSessionError.cancelled }
                    let state = try await client.deviceInfo(.media)
                    if DeviceEndpoint.matchesReadOnlyDrive(state, name: name, iso: true, connected: true) {
                        return
                    }
                }
                throw TransferError.notMounted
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

    private func mount(_ name: String, iso: Bool) {
        performJob("正在挂载…") { client in
            try await self.attach(name, iso: iso, client: client)
        }
    }

    private func attach(_ name: String, iso: Bool, client: NativeKVMDClient) async throws {
        _ = try await client.deviceInfo(.select, ["image":name, "cdrom":iso ? "1" : "0", "rw":"0"])
        let state = try await client.deviceInfo(.media)
        guard DeviceEndpoint.matchesReadOnlyDrive(state, name: name, iso: iso, connected: false),
              self.session?.settingsClient() === client else { throw NativeSessionError.invalidResponse }
        _ = try await client.deviceInfo(.connect, ["connected":"1"])
    }

    private func pick() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func download(_ name: String) {
        performJob("正在下载，关闭可取消…", refresh: false) { client in
            guard let url = try await client.transferImage(name), self.session?.settingsClient() === client,
                  !Task.isCancelled else { throw NativeSessionError.cancelled }
            self.exported = url
            let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
            picker.delegate = self
            self.present(picker, animated: true)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if let exported { try? FileManager.default.removeItem(at: exported) }
        exported = nil
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if exported != nil { documentPickerWasCancelled(controller); return }
        guard let url = urls.first else { return }
        let name = url.lastPathComponent
        let files = (disk?["storage"] as? DeviceInfo)?["images"] as? DeviceInfo
        guard DeviceEndpoint.validImage(name), files?[name] == nil else { note("名称无效或文件已存在"); return }
        confirm("上传到 KVM 存储？", name) {
            self.performJob("正在上传，关闭可取消…") { client in _ = try await client.transferImage(name, upload: url) }
        }
    }
}

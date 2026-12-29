import UIKit
import CryptoKit

/// Only local preferences. Never apply device-side encoder or EDID settings at login.
struct RemotePreferences {
    let key: String?
    let defaults: UserDefaults

    init(_ identity: DeviceCredentialIdentity? = nil, defaults: UserDefaults = .standard) {
        key = identity.map {
            let id = SHA256.hash(data: Data($0.storageKey.utf8)).map { String(format: "%02x", $0) }.joined()
            return "remote.\(id)."
        }
        self.defaults = defaults
    }

    func scoped(_ name: String) -> String { (key ?? "") + name }
    func value(_ name: String, fallback: Double) -> Double {
        let number = (defaults.object(forKey: scoped(name)) ?? defaults.object(forKey: name)) as? NSNumber
        guard let result = number?.doubleValue, result.isFinite else { return fallback }
        return result
    }
    func configuration(_ name: String) -> Bool {
        let flag = (defaults.object(forKey: scoped(name)) ?? defaults.object(forKey: name)) as? Bool
        return flag ?? (name == "trackpadLoupe" || name == "touchProtection")
    }
    func set(_ value: Any?, _ name: String) { defaults.set(value, forKey: scoped(name)) }

    struct Layout: Codable, Equatable {
        var rotation = 0
        var mode = DesktopViewOptions.Mode.adaptive.rawValue
        var zoom: CGFloat = 1
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lockY: CGFloat?
        var mouseY: CGFloat?
        var viewOptions: DesktopViewOptions {
            DesktopViewOptions(rotation: .init(rawValue: rotation) ?? .upright,
                               mode: .init(rawValue: mode) ?? .adaptive)
        }
    }
    func layout(wide: Bool) -> Layout {
        guard key != nil, let data = defaults.data(forKey: scoped(wide ? "wide" : "tall")),
              let value = try? JSONDecoder().decode(Layout.self, from: data) else { return Layout() }
        return value
    }
    func save(_ layout: Layout, wide: Bool) {
        guard key != nil, let data = try? JSONEncoder().encode(layout) else { return }
        set(data, wide ? "wide" : "tall")
    }

    var toolbar: [String] {
        let stored = defaults.stringArray(forKey: scoped("remoteTools")) ?? defaults.stringArray(forKey: "remoteTools")
        return Self.validTools(stored ?? Self.defaultTools)
    }
    static let defaultTools = ["keyboard", "status", "session", "more"]
    static func validTools(_ stored: [String]) -> [String] {
        var seen = Set<String>()
        var result = stored.filter { defaultTools.contains($0) && seen.insert($0).inserted }
        if !result.contains("more") { result.append("more") }
        return result
    }

    // A blank firmware response denotes a factory configuration, not a writable EDID.
    var previousEdid: String? {
        guard key != nil, let raw = defaults.string(forKey: scoped("lastEDID")) else { return nil }
        return NativeEdidTools.normalize(raw)
    }
    func rememberEDID(_ current: String, replacingWith next: String) {
        guard key != nil, let value = NativeEdidTools.normalize(current),
              let target = NativeEdidTools.normalize(next), value != target else { return }
        set(value, "lastEDID")
    }
}

final class ToolbarEditor: UITableViewController {
    private let preferences: RemotePreferences
    private let onChange: () -> Void
    private var order: [String]
    private var visible: Set<String>
    private let names = ["keyboard":"远程键盘", "status":"连接状态", "session":"会话设置", "more":"更多操作"]

    init(_ preferences: RemotePreferences, onChange: @escaping () -> Void) {
        self.preferences = preferences
        self.onChange = onChange
        let initial = preferences.toolbar
        order = initial + RemotePreferences.defaultTools.filter { !initial.contains($0) }
        visible = Set(initial)
        super.init(style: .insetGrouped)
        title = "悬浮工具栏"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "恢复默认", style: .plain, target: self, action: #selector(restore))
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
    }
    @objc private func close() { dismiss(animated: true) }
    @objc private func restore() {
        order = RemotePreferences.defaultTools
        visible = Set(order)
        save()
        tableView.reloadData()
    }
    private func save() {
        preferences.set(order.filter { visible.contains($0) }, "remoteTools")
        onChange()
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { order.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "拖动右侧手柄排序，轻点切换显示。「更多操作」始终保留，隐藏的功能可从中打开。"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = order[indexPath.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = names[item]
        cell.imageView?.image = UIImage(systemName: visible.contains(item) ? "checkmark.circle.fill" : "circle")
        cell.accessibilityValue = visible.contains(item) ? "显示" : "隐藏"
        cell.showsReorderControl = true
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = order[indexPath.row]
        guard item != "more" else { return }
        if !visible.insert(item).inserted { visible.remove(item) }
        save()
        tableView.reloadRows(at: [indexPath], with: .none)
    }
    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle { .none }
    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool { false }
    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool { true }
    override func tableView(_ tableView: UITableView, moveRowAt from: IndexPath, to: IndexPath) {
        let key = order.remove(at: from.row)
        order.insert(key, at: to.row)
        save()
    }
}

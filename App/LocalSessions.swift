import UIKit
import SafariServices

struct LocalSession: Codable, Equatable {
    let address: String
    let name: String
    private static let key = "local.sessions.v1"

    // History is keyed by HTTPS host and port. A trailing slash or explicit :443
    // should not create a second row for the same device.
    static func endpoint(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        guard let port = url.port, port != 443 else { return host }
        return "\(host):\(port)"
    }

    private static func record(_ url: URL, name: String) -> Self {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        let duplicate = Cloud.localURL(trimmed).map(endpoint) == endpoint(url)
        return Self(address: url.absoluteString, name: duplicate ? "" : trimmed)
    }

    static func list(in defaults: UserDefaults = .standard) -> [LocalSession] {
        if let data = defaults.data(forKey: key),
           let records = try? JSONDecoder().decode([LocalSession].self, from: data) {
            var seen = Set<String>()
            return records.compactMap { entry in
                guard let url = Cloud.localURL(entry.address), seen.insert(endpoint(url)).inserted else { return nil }
                return record(url, name: entry.name)
            }
        }
        if let old = defaults.string(forKey: "localHost"), let url = Cloud.localURL(old) {
            return [record(url, name: defaults.string(forKey: "localAlias") ?? "")]
        }
        return []
    }

    static func displayed(in defaults: UserDefaults = .standard) -> [LocalSession] {
        var pinned: [LocalSession] = [], other: [LocalSession] = []
        for entry in list(in: defaults) {
            guard let url = Cloud.localURL(entry.address) else { continue }
            if RemotePreferences(.local(url: url), defaults: defaults).pinnedDevice {
                pinned.append(entry)
            } else { other.append(entry) }
        }
        return pinned + other
    }

    static func save(_ url: URL, name: String?, in defaults: UserDefaults = .standard,
                     renameOnly: Bool = false) {
        guard let url = Cloud.localURL(url.absoluteString) else { return }
        let target = endpoint(url)
        var entries = list(in: defaults)
        let index = entries.firstIndex { Cloud.localURL($0.address).map(endpoint) == target }
        if renameOnly && index == nil { return }
        if let index { entries.remove(at: index) }
        if let name {
            entries.insert(record(url, name: name), at: renameOnly ? (index ?? 0) : 0)
        } else {
            RemotePreferences(.local(url: url), defaults: defaults).forgetHomeEntry()
        }
        defaults.set(try? JSONEncoder().encode(entries), forKey: key)
        defaults.set(entries.first?.address, forKey: "localHost")
        defaults.set(entries.first?.name, forKey: "localAlias")
    }
}

// Discovery only resolves advertised service names. Never try a password or connect automatically.
final class LocalBrowser: UITableViewController, NetServiceBrowserDelegate, NetServiceDelegate {
    private var browsers = [NetServiceBrowser]()
    private var services = [NetService]()
    private var results = [(String, URL)]()
    var selected: ((URL, String) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "查找本地设备"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        for type in ["_glkvm._tcp.", "_pikvm._tcp.", "_https._tcp.", "_http._tcp."] {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browsers.append(browser)
            browser.searchForServices(ofType: type, inDomain: "local.")
        }
    }
    @objc private func close() { dismiss(animated: true) }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        browsers.forEach { $0.stop() }
        services.forEach { $0.stop() }
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard service.type.contains("kvm") || service.name.lowercased().contains("kvm") ||
              service.name.lowercased().contains("comet") else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5)
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let host = sender.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: ".")) else { return }
        let port = sender.type.hasPrefix("_https.") && sender.port != 443 ? ":\(sender.port)" : ""
        guard let url = Cloud.localURL(host + port), !results.contains(where: { $0.1 == url }) else { return }
        results.append((sender.name, url))
        tableView.reloadData()
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { results.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "仅列出通过 Bonjour 广播的候选设备。请选择可信的主机，核对地址后再连接。若找不到，请检查本地网络权限或手动填写。"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = results[indexPath.row].0
        cell.detailTextLabel?.text = results[indexPath.row].1.absoluteString
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let (name, url) = results[indexPath.row]
        selected?(url, name)
        close()
    }
}

extension Home {
    func manageCloud(invitation: Bool) {
        guard let root = window?.rootViewController, root.presentedViewController == nil else { return }
        if !invitation {
            root.present(SFSafariViewController(url: Cloud.entry), animated: true)
            return
        }
        let alert = UIAlertController(title: "接受设备邀请", message: "在官方云网页确认邀请或绑定设备，完成后返回云访问并刷新列表。网页与本机登录分开。", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "官方邀请链接（可留空）"; $0.keyboardType = .URL; $0.autocapitalizationType = .none }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "打开官方云", style: .default) { [weak alert, weak root] _ in
            let raw = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let url = raw.isEmpty ? Cloud.entry : URL(string: raw), Cloud.allowed(url) else {
                let error = UIAlertController(title: "仅支持官方 HTTPS 链接", message: nil, preferredStyle: .alert)
                error.addAction(UIAlertAction(title: "关闭", style: .default))
                root?.present(error, animated: true)
                return
            }
            root?.present(SFSafariViewController(url: url), animated: true)
        })
        root.present(alert, animated: true)
    }
}

import UIKit

final class KeyboardShelfEditor: UITableViewController {
    typealias Entry = KeyboardShelf.Entry
    var onClose: ((KeyboardShelf?) -> Void)?
    private var draft: KeyboardShelf

    init(shelf: KeyboardShelf) {
        draft = shelf
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "快捷键"
        tableView.rowHeight = 56
        tableView.accessibilityIdentifier = "keyboardEditor"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(save)),
            UIBarButtonItem(image: UIImage(systemName: "plus"), menu: UIMenu(children: [
                UIAction(title: "添加组合键", image: UIImage(systemName: "keyboard")) { [weak self] _ in self?.editChord(nil) },
                UIAction(title: "添加常用文本", image: UIImage(systemName: "text.quote")) { [weak self] _ in self?.editPhrase(nil) }
            ]))
        ]
        navigationItem.rightBarButtonItems?.last?.accessibilityLabel = "添加快捷键或常用文本"
        navigationItem.rightBarButtonItems?.last?.accessibilityIdentifier = "keyboardEditorAdd"
        toolbarItems = [
            UIBarButtonItem(title: "排序", style: .plain, target: self, action: #selector(sortItems)),
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "清空文本", style: .plain, target: self, action: #selector(clearText)),
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "恢复默认", style: .plain, target: self, action: #selector(reset))
        ]
        navigationController?.setToolbarHidden(false, animated: false)
    }

    @objc private func cancel() { onClose?(nil) }
    @objc private func save() {
        do {
            try KeyboardShelfStore.write(draft)
            onClose?(draft)
        } catch {
            note("无法写入本机钥匙串，请稍后再试。")
        }
    }
    @objc private func sortItems() {
        setEditing(!isEditing, animated: true)
        toolbarItems?.first?.title = isEditing ? "完成排序" : "排序"
    }

    private func note(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }

    @objc private func clearText() { confirmReset(all: false) }
    @objc private func reset() { confirmReset(all: true) }
    private func confirmReset(all: Bool) {
        let alert = UIAlertController(title: all ? "恢复默认快捷键？" : "清空全部常用文本？",
            message: all ? "将移除全部自定义组合键、常用文本和收藏，恢复原来的 18 组快捷键。点保存后生效。" :
            "保存后将从本机移除所有常用文本，保留组合键和排序。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: all ? "恢复默认" : "清空", style: .destructive) { [weak self] _ in
            guard let self else { return }
            if all { self.draft = KeyboardShelf() } else { self.draft.clearPhrases() }
            self.tableView.reloadData()
        })
        present(alert, animated: true)
    }

    private func entries(_ section: Int) -> [Entry] { section == 0 ? draft.favorites : draft.others }
    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { entries(section).count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? (draft.favorites.isEmpty ? nil : "收藏") : "快捷键与常用文本"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 ? draft.favorites.isEmpty : true else { return nil }
        return section == 0 ? "点星标置顶，点自定义项可修改，向左滑动可删除。点右上角 ＋ 添加。" :
            "常用文本只保存在本机钥匙串。各设备连接共用此列表，请勿保存密码或验证码。"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let entry = entries(path.section)[path.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = entry.title
        cell.textLabel?.adjustsFontSizeToFitWidth = true
        cell.detailTextLabel?.text = entry.purpose ?? (entry.isPhrase ? "常用文本 · 发送前预览" : "自定义组合键")
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.imageView?.image = UIImage(systemName: entry.isPhrase ? "text.quote" : "keyboard")
        cell.tintColor = ThemePalette.accentStrong
        let star = UIButton(type: .system)
        star.frame.size = CGSize(width: 44, height: 44)
        star.setImage(UIImage(systemName: path.section == 0 ? "star.fill" : "star"), for: .normal)
        star.accessibilityLabel = (path.section == 0 ? "取消收藏 " : "收藏 ") + entry.title
        star.addAction(UIAction { [weak self] _ in self?.favorite(entry) }, for: .touchUpInside)
        cell.accessoryView = star
        cell.showsReorderControl = true
        return cell
    }

    private func favorite(_ entry: Entry) {
        draft.toggleFavorite(entry)
        tableView.reloadData()
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        let entry = entries(path.section)[path.row]
        if entry.purpose != nil { favorite(entry) }
        else if entry.isPhrase { editPhrase(entry) }
        else { editChord(entry) }
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt path: IndexPath) -> UITableViewCell.EditingStyle {
        isEditing || entries(path.section)[path.row].purpose != nil ? .none : .delete
    }
    override func tableView(_ tableView: UITableView, commit style: UITableViewCell.EditingStyle, forRowAt path: IndexPath) {
        guard style == .delete else { return }
        draft.remove(entries(path.section)[path.row])
        tableView.reloadData()
    }
    override func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt source: IndexPath,
                            toProposedIndexPath dest: IndexPath) -> IndexPath {
        source.section == dest.section ? dest : source
    }
    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to dest: IndexPath) {
        draft.move(favorite: source.section == 0, from: source.row, to: dest.row)
    }

    private func editPhrase(_ original: Entry?) {
        var name = "", value = ""
        if case .phrase(let title, let text)? = original { name = title; value = text }
        let alert = UIAlertController(title: "常用文本", message: "支持 1–64 个可打印的英文字符、数字、空格和符号。中文或多行内容请用文件传输。请勿保存密码。", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "显示名称，最多 10 字"
            field.text = name
        }
        alert.addTextField { field in
            field.placeholder = "要键入的文字"
            field.keyboardType = .asciiCapable
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            field.smartQuotesType = .no
            field.smartDashesType = .no
            field.text = value
        }
        let candidate: () -> Entry = { [weak alert] in
            .phrase(name: (alert?.textFields?[0].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    text: alert?.textFields?[1].text ?? "")
        }
        let commit = UIAlertAction(title: "完成", style: .default) { [weak self] _ in
            self?.put(candidate(), replacing: original)
        }
        commit.isEnabled = candidate().valid
        for field in alert.textFields ?? [] {
            field.addAction(UIAction { [weak commit] _ in
                commit?.isEnabled = candidate().valid
            }, for: .editingChanged)
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(commit)
        present(alert, animated: true)
    }

    private func editChord(_ original: Entry?) {
        let editor = ChordEditor(style: .insetGrouped)
        if let original { editor.loadChord(original.title) }
        editor.available = { [weak self] value in
            self?.draft.entries.contains(where: { $0 != original && $0.title == value }) == false
        }
        editor.onAdd = { [weak self] value in self?.put(.chord(value), replacing: original) }
        navigationController?.pushViewController(editor, animated: true)
    }
    private func put(_ entry: Entry, replacing original: Entry?) {
        if draft.put(entry, replacing: original) { tableView.reloadData() }
        else { note("名称或组合键重复，或已达到 32 项自定义内容的上限。") }
    }
}

private final class ChordEditor: UITableViewController {
    var available: ((String) -> Bool)?
    var onAdd: ((String) -> Void)?
    private var modifiers = Set<String>()
    private var key: String?
    private var value: String? { KeyboardInput.customChord(modifiers: modifiers, key: key) }

    func loadChord(_ chord: String) {
        for token in chord.components(separatedBy: "+") {
            if KeyboardInput.modifiers[token] != nil { modifiers.insert(token) }
            else { key = token }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(add))
        update()
    }

    private func update() {
        title = value ?? "选择组合键"
        let unique = value.map { available?($0) ?? true } ?? true
        navigationItem.rightBarButtonItem?.isEnabled = unique && value != nil
        navigationItem.prompt = unique ? nil : "此组合键已存在"
        tableView.reloadData()
    }

    @objc private func add() {
        guard let value else { return }
        onAdd?(value)
        navigationController?.popViewController(animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? KeyboardInput.modifierOrder.count : 1
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "修饰键 · 可多选" : "主键"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 1 ? "至少选择两个按键。符号对应美式键盘主键位，需要上方符号时请同时勾选 Shift。" : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        if path.section == 0 {
            let label = KeyboardInput.modifierOrder[path.row]
            cell.textLabel?.text = label
            cell.accessoryType = modifiers.contains(label) ? .checkmark : .none
        } else {
            let button = UIButton(type: .system)
            button.setTitle((key ?? "选择按键") + "  ﹀", for: .normal)
            button.showsMenuAsPrimaryAction = true
            let groups = KeyboardInput.shortcutGroups.map { name, keys in
                UIMenu(title: name, children: keys.map { label in
                    UIAction(title: label, state: key == label ? .on : .off) { [weak self] _ in
                        self?.key = label
                        self?.update()
                    }
                })
            }
            let none = UIAction(title: "仅使用修饰键") { [weak self] _ in self?.key = nil; self?.update() }
            button.menu = UIMenu(children: [none] + groups.map { $0 as UIMenuElement })
            button.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(button)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                button.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
                button.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                button.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            ])
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        guard path.section == 0 else { return }
        let key = KeyboardInput.modifierOrder[path.row]
        if !modifiers.insert(key).inserted { modifiers.remove(key) }
        update()
    }
}

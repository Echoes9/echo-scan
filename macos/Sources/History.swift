import AppKit

// MARK: - 扫描历史模型

/// 一条扫描历史记录（保存在 UserDefaults，最多保留 30 条；只存路径，不复制文件）
struct ScanHistoryEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    let files: [String]
    let pages: Int
    let format: String        // pdf | jpg | png
    let dpi: Int
    let skippedBlack: Int

    var existingFiles: [String] {
        files.filter { FileManager.default.fileExists(atPath: $0) }
    }

    var formatName: String {
        ["pdf": "PDF", "jpg": "JPEG", "png": "PNG"][format] ?? format.uppercased()
    }

    var summaryText: String {
        var parts = ["\(pages) 页", formatName, "\(dpi) dpi"]
        if files.count > 1 { parts.append("\(files.count) 个文件") }
        if skippedBlack > 0 { parts.append("\(skippedBlack) 页未扫到") }
        return parts.joined(separator: " · ")
    }

    var dateText: String { HistoryFormat.dateTime.string(from: date) }

    var locationText: String {
        guard let first = files.first else { return "（无文件）" }
        if files.count > 1 { return "\(first)  等 \(files.count) 个文件" }
        return first
    }
}

enum HistoryFormat {
    static let dateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}

extension ScanHistoryEntry {
    /// 自检 / 截图用示例记录（只在带 `--demo-history` / `--demo-done` 时使用，不写入配置）
    static var demoEntries: [ScanHistoryEntry] {
        let base = "/tmp/hpdiag-run2/scan-20261231-084234-"
        let now = Date()
        return [
            ScanHistoryEntry(id: UUID(), date: now.addingTimeInterval(-90),
                             files: [base + "1.jpg"], pages: 7, format: "pdf", dpi: 300, skippedBlack: 0),
            ScanHistoryEntry(id: UUID(), date: now.addingTimeInterval(-1800),
                             files: (1...3).map { base + "\($0).jpg" }, pages: 3, format: "jpg", dpi: 300, skippedBlack: 0),
            ScanHistoryEntry(id: UUID(), date: now.addingTimeInterval(-4000),
                             files: [base + "5.jpg"], pages: 1, format: "png", dpi: 150, skippedBlack: 1),
        ]
    }
}

// MARK: - 扫描历史存储

enum HistoryStore {
    static let maxEntries = 30
    private static let key = "echo.scan.history.v1"

    static func load() -> [ScanHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([ScanHistoryEntry].self, from: data) else {
            return []
        }
        return list.sorted { $0.date > $1.date }
    }

    private static func save(_ list: [ScanHistoryEntry]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    @discardableResult
    static func append(files: [URL], pages: Int, format: String, dpi: Int,
                       skippedBlack: Int) -> [ScanHistoryEntry] {
        var list = load()
        let entry = ScanHistoryEntry(id: UUID(), date: Date(), files: files.map { $0.path },
                                     pages: pages, format: format, dpi: dpi, skippedBlack: skippedBlack)
        list.insert(entry, at: 0)
        if list.count > maxEntries {
            list.removeLast(list.count - maxEntries)
        }
        save(list)
        return list
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - 历史记录窗口

/// 扫描历史窗口：列出最近的扫描记录，可逐条「在访达中显示」或清空历史。
final class HistoryWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {

    var onClose: (() -> Void)?
    var onEntriesChanged: (([ScanHistoryEntry]) -> Void)?

    private var entries: [ScanHistoryEntry]
    private let isDemo: Bool
    private var contentHost: NSView?
    private var tableView: NSTableView?
    private var emptyLabel: NSTextField?
    private var clearButton: NSButton?
    private var countLabel: NSTextField?
    private var listHeightConstraint: NSLayoutConstraint?

    /// 自检用：页面内容承载视图（离屏快照目标）
    var contentRoot: NSView? { contentHost }

    init(entries: [ScanHistoryEntry], isDemo: Bool = false) {
        self.entries = entries.sorted { $0.date > $1.date }
        self.isDemo = isDemo
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 330),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "扫描历史"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        contentHost = GlassWindowBackdrop.install(on: window)
        buildUI()
        refresh()
        if let content = contentHost {
            let height = max(300, ceil(content.fittingSize.height))
            window.setContentSize(NSSize(width: 600, height: height))
        }
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 刷新显示内容（再次打开窗口 / 新增记录时调用）
    func reload(_ newEntries: [ScanHistoryEntry]) {
        entries = newEntries.sorted { $0.date > $1.date }
        refresh()
    }

    // MARK: 界面

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    private func buildUI() {
        guard let content = contentHost else { return }

        let iconView = NSImageView()
        iconView.image = UIAppIcon.uiImage(pointSize: 40)
            ?? NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.widthAnchor.constraint(equalToConstant: 40).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 40).isActive = true

        let subtitle = label("最近的扫描记录 · 点击「在访达中显示」定位到已保存的文件", size: 11, color: .secondaryLabelColor)
        subtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 490).isActive = true
        let titleBlock = NSStackView(views: [label("扫描历史", size: 20, weight: .bold), subtitle])
        titleBlock.orientation = .vertical
        titleBlock.alignment = .leading
        titleBlock.spacing = 3

        let header = NSStackView(views: [iconView, titleBlock])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12

        // 列表卡片：透明玻璃卡片 + 系统 NSTableView 滚动列表
        let table = NSTableView()
        table.headerView = nil
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = NSSize(width: 0, height: 0)
        // 行高与底部状态条 / 玻璃按钮一致：开始扫描按钮（46pt）的一半，即 23pt
        table.rowHeight = 23
        table.dataSource = self
        table.delegate = self
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("history"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView = table

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = table
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let empty = label("暂无扫描历史", size: 12, color: .secondaryLabelColor)
        empty.alignment = .center
        empty.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel = empty

        let listContainer = NSView()
        listContainer.translatesAutoresizingMaskIntoConstraints = false
        let listHeight = listContainerHeight()
        let heightConstraint = listContainer.heightAnchor.constraint(equalToConstant: listHeight)
        heightConstraint.isActive = true
        listHeightConstraint = heightConstraint
        listContainer.addSubview(scroll)
        listContainer.addSubview(empty)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: listContainer.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: listContainer.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: listContainer.centerYAnchor),
        ])

        let card = GlassPanel(cornerStyle: .fixed(GlassMetrics.cornerRadius),
                              padding: NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6),
                              glassStyle: .regular,
                              fillColor: .controlBackgroundColor,
                              borderColor: .separatorColor)
        card.setContent(listContainer)

        let count = label("共 0 条记录", size: 11, color: .tertiaryLabelColor)
        countLabel = count

        let clear = NSButton(title: "清空历史", target: self, action: #selector(clearTapped))
        clear.bezelStyle = .rounded
        clear.controlSize = .small
        GlassButtonStyle.apply(to: clear)
        clearButton = clear

        let done = NSButton(title: "完成", target: self, action: #selector(closeWindow))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        GlassButtonStyle.apply(to: done, prominent: true)
        done.setContentHuggingPriority(.required, for: .horizontal)

        let footer = NSStackView(views: [count, NSView(), clear, done])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 10
        footer.distribution = .fill

        let stack = NSStackView(views: [header, card, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 50),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        for item in [header, card, footer] {
            item.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    /// 列表高度随记录数收缩（最多显示 7 行，每行 23pt，与底部状态条 / 玻璃按钮同高）
    private func listContainerHeight() -> CGFloat {
        let rows = max(1, min(entries.count, 7))
        return CGFloat(rows) * 23 + 12
    }

    private func refresh() {
        entries.sort { $0.date > $1.date }
        tableView?.reloadData()
        let isEmpty = entries.isEmpty
        tableView?.isHidden = isEmpty
        emptyLabel?.isHidden = !isEmpty
        clearButton?.isEnabled = !isEmpty
        countLabel?.stringValue = isEmpty ? "暂无扫描历史" : "共 \(entries.count) 条记录"
        let newHeight = listContainerHeight()
        if let constraint = listHeightConstraint, abs(constraint.constant - newHeight) > 0.5 {
            constraint.constant = newHeight
            if let content = contentHost {
                content.layoutSubtreeIfNeeded()
                let target = max(300, ceil(content.fittingSize.height))
                window?.setContentSize(NSSize(width: 600, height: target))
            }
        }
    }

    // MARK: 表格数据源

    func numberOfRows(in tableView: NSTableView) -> Int {
        entries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < entries.count else { return nil }
        let entry = entries[row]

        let cell = NSTableCellView()
        cell.identifier = NSUserInterfaceItemIdentifier("historyCell")

        // 单行紧凑布局：时间 · 规格 · 文件名（完整路径放在悬停提示里）
        let fileName = entry.files.first.map { ($0 as NSString).lastPathComponent } ?? "—"
        var text = "\(entry.dateText)  ·  \(entry.summaryText)  ·  \(fileName)"
        if entry.files.count > 1 { text += " 等 \(entry.files.count) 个文件" }
        let title = label(text, size: 12, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = "\(entry.summaryText)\n\(entry.files.joined(separator: "\n"))"
        title.translatesAutoresizingMaskIntoConstraints = false

        let hasFiles = !entry.existingFiles.isEmpty
        let button = NSButton(title: "在访达中显示", target: self, action: #selector(revealRow(_:)))
        button.bezelStyle = .rounded
        button.controlSize = .small
        GlassButtonStyle.apply(to: button)
        button.tag = row
        button.isEnabled = hasFiles
        button.toolTip = hasFiles ? "在访达中定位这条记录的文件" : "文件已被移动或删除"
        button.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(title)
        cell.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            button.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 96),
            button.heightAnchor.constraint(equalToConstant: 20),
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: 操作

    @objc private func revealRow(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0, row < entries.count else { return }
        let files = entries[row].existingFiles
        guard !files.isEmpty else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting(files.map { URL(fileURLWithPath: $0) })
    }

    @objc private func clearTapped() {
        guard !entries.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "清空全部扫描历史？"
        alert.informativeText = "只会清除历史记录列表，不会删除已保存到本地的扫描文件。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        entries = []
        if !isDemo { HistoryStore.clear() }
        onEntriesChanged?(entries)
        refresh()
    }

    @objc private func closeWindow() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

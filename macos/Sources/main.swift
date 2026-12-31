import AppKit
import CoreGraphics
import ImageIO

// MARK: - 应用委托

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // 清理上次异常退出遗留的扫描临时暂存目录（超过 1 小时的）
        ImageFiles.purgeStaleStaging()
        // 开发自检：强制浅色 / 深色外观（--appearance light|dark），用于在两种外观下核对画面
        if let index = CommandLine.arguments.firstIndex(of: "--appearance"), index + 1 < CommandLine.arguments.count {
            switch CommandLine.arguments[index + 1] {
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            default: break
            }
        }
        buildMenu()
        // 只读诊断：把当前界面渲染路径（液态玻璃 / 回退自绘）与系统版本写入文件，供自动化断言
        GlassEnvironment.writeStatusIfRequested()
        // 开发自检：`--demo-backdrop` 在窗口后面铺一块彩色「桌面」，用于验证整窗磨砂的取色效果
        DevBackdrop.showIfRequested()
        let controller = MainWindowController()
        windowController = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // 开发自检：`--demo-scanning [页码]` 让界面停在「扫描中」状态，便于截取按钮内流光动画与页数计数
        if let index = CommandLine.arguments.firstIndex(of: "--demo-scanning") {
            let arguments = CommandLine.arguments
            let page = (index + 1 < arguments.count ? Int(arguments[index + 1]) : nil) ?? 2
            controller.showDemoScanningState(page: page)
        }

        // 开发自检：`--demo-done` 让主界面停在「扫描完成」状态，便于核对状态长条与按钮
        if CommandLine.arguments.contains("--demo-done") {
            controller.showDemoDoneState()
        }

        // 开发自检：把窗口渲染成 PNG 后退出（不依赖屏幕录制权限）
        if let index = CommandLine.arguments.firstIndex(of: "--snapshot"), index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                if let view = controller.contentRoot,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: path))
                    }
                }
                NSApp.terminate(nil)
            }
        }

        // 开发自检：渲染“设置与权限”窗口
        if let index = CommandLine.arguments.firstIndex(of: "--snapshot-settings"), index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                controller.showSettings()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if let view = controller.settingsContentRoot,
                       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: path))
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        // 开发自检：真实合成画面（含液态玻璃、整窗磨砂取色、下层桌面）——主窗口
        if let index = CommandLine.arguments.firstIndex(of: "--capture"), index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            // 可选 `--capture-delay <秒>`：自定义截图前等待时间（用于核对动画不同相位）
            var delay: Double = 3.2
            if let delayIndex = CommandLine.arguments.firstIndex(of: "--capture-delay"),
               delayIndex + 1 < CommandLine.arguments.count,
               let value = Double(CommandLine.arguments[delayIndex + 1]) {
                delay = max(0.5, value)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if let window = controller.window {
                    DevCapture.capture(window: window, to: path)
                }
                NSApp.terminate(nil)
            }
        }

        // 开发自检：真实合成画面——设置与权限窗口
        if let index = CommandLine.arguments.firstIndex(of: "--capture-settings"), index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                controller.showSettings()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if let window = controller.settingsWindow {
                        DevCapture.capture(window: window, to: path)
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        // 开发自检：真实合成画面——扫描历史窗口
        if let index = CommandLine.arguments.firstIndex(of: "--capture-history"), index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                controller.window?.orderOut(nil)
                controller.showHistory()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if let window = controller.historyWindow {
                        DevCapture.capture(window: window, to: path)
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        // 开发自检：离屏渲染扫描历史窗口
        if let index = CommandLine.arguments.firstIndex(of: "--snapshot-history"), index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                controller.showHistory()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if let view = controller.historyContentRoot,
                       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: path))
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowController?.persistSettings()
        windowController?.shutdownService()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 ECHO 扫描", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "设置…", action: #selector(MainWindowController.showSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 ECHO 扫描", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 ECHO 扫描", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }
}

// MARK: - 自绘控件

final class PointingButton: NSButton {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// 用 drawRect 绘制纯色圆角底（状态胶囊圆点）
final class FilledView: NSView {
    var fillColor: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }
    var radius: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

// MARK: - 主窗口

final class MainWindowController: NSWindowController {

    // MARK: 控件

    private let pillDot = FilledView()
    private let pillText = NSTextField(labelWithString: "正在搜索扫描仪…")
    private let refreshButton = GlassIconButton(symbolName: "arrow.clockwise",
                                                accessibilityLabel: "重新搜索扫描仪",
                                                toolTip: "重新搜索扫描仪")
    private let settingsButton = GlassIconButton(symbolName: "gearshape",
                                                 accessibilityLabel: "设置",
                                                 toolTip: "设置")
    private let devicePopup = NSPopUpButton()

    private let sourceControl = FrostedSegmentedControl(items: ["平板玻璃", "进稿器"])
    private let paperPopup = NSPopUpButton()
    private let colorControl = FrostedSegmentedControl(items: ["彩色", "灰度", "黑白"])
    private let dpiPopup = NSPopUpButton()
    private let formatPopup = NSPopUpButton()
    private let outputField = NSTextField()
    /// 「保存到」路径框的磨砂玻璃底（与纸张 / 质量下拉框同一种半透明材质与曲率）
    private let outputFieldBackground = FrostedControlBackgroundView()
    private let chooseButton = NSButton(title: "更改…", target: nil, action: nil)
    private let autoOpenCheckbox = NSButton(checkboxWithTitle: "扫描完成后自动打开", target: nil, action: nil)
    private let scanButton = ScanActionButtons.make(title: "开始扫描")
    /// 扫描进行时叠在「开始扫描」按钮内的流光动画与页数计数
    private let scanProgressOverlay = ScanButtonProgressOverlay()
    /// 底部状态长条：透明玻璃条 + 居中文字，纵向滚动播放
    private let statusTicker = StatusTickerView()
    /// 结果区两个透明玻璃按钮：历史记录 / 在访达中显示
    private let historyButton = GlassTextButtons.make(title: "历史记录")
    private let revealButton = GlassTextButtons.make(title: "在访达中显示")

    private var isScanning = false
    private var lastOutputs: [URL] = []
    private var devices: [ScanDevice] = []
    private var service: ScannerService?
    private var discovering = false
    private var warmWork: DispatchWorkItem?
    private var preferredHost: String?
    /// 上次手动输入并成功连接的地址（支持 IP、主机名、host:port）
    private var manualHost: String?
    /// 手动地址重连的世代号：发起新的发现 / 手动探测后旧结果作废
    private var manualProbeGeneration = 0
    /// 未发现扫描仪的演示状态（`--demo-nodevice` 自检用，不触发真实发现）
    private var demoNoDevice = false
    private var settingsController: SettingsWindowController?
    private var historyController: HistoryWindowController?

    /// 整窗磨砂玻璃背景之上的内容承载视图（页面所有子视图都加在它里面）
    private var contentHost: NSView?

    /// 自检用：页面内容承载视图（离屏快照目标）
    var contentRoot: NSView? { contentHost }

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "ECHO 扫描"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        self.init(window: window)
        // 整窗磨砂玻璃背景：窗口透明，由 NSVisualEffectView 实时采样后面的桌面 / 其它应用窗口并模糊着色
        contentHost = GlassWindowBackdrop.install(on: window)
        buildUI()
        if let content = contentHost {
            let height = max(360, ceil(content.fittingSize.height))
            window.setContentSize(NSSize(width: 540, height: height))
            window.minSize = NSSize(width: 500, height: height)
        }
        window.center()
        if ProcessInfo.processInfo.arguments.contains("--demo-nodevice") {
            // 自检：停在「未发现扫描仪」状态，用于核对下拉菜单与提示（不启动真实发现）
            demoNoDevice = true
            applyDiscovered([], preferHost: nil)
        } else if ProcessInfo.processInfo.arguments.contains("--demo-connected") {
            // 自检 / 截图：模拟已发现一台扫描仪，不访问网络也不写入用户配置
            let demo = [ScanDevice(host: "192.168.1.31", name: "HP LaserJet Pro MFP M128fn",
                                   esclPort: 80, wsdPort: 3911)]
            devices = demo
            rebuildDeviceMenu(selectHost: demo[0].host)
            setPill("已发现 1 台扫描仪", dot: .systemGreen)
            setStatus("准备就绪")
            updateScanButton()
        } else {
            discoverScanners()
        }
    }

    // MARK: UI 构件

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: size, weight: weight)
        label.textColor = color
        return label
    }

    private func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return view
    }

    private func hairline() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        return line
    }

    private func cardRow(_ title: String?, _ views: [NSView]) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.distribution = .fill
        if let title = title {
            let titleLabel = label(title, size: 12, color: .secondaryLabelColor)
            titleLabel.widthAnchor.constraint(equalToConstant: 52).isActive = true
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(titleLabel)
        }
        views.forEach { row.addArrangedSubview($0) }
        return row
    }

    private func makeTopBar() -> NSStackView {
        pillDot.fillColor = .tertiaryLabelColor
        pillDot.radius = 3.5
        pillDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        pillDot.heightAnchor.constraint(equalToConstant: 7).isActive = true

        pillText.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        pillText.textColor = .secondaryLabelColor
        pillText.lineBreakMode = .byClipping
        pillText.setContentHuggingPriority(.required, for: .horizontal)
        pillText.setContentCompressionResistancePriority(.required, for: .horizontal)

        // 状态胶囊：内容堆栈保持透明，底色 / 描边交给外层玻璃面板（回退时自绘同样形状）
        //
        // 注意：这里只用水平内边距（11）。垂直方向不再给 edgeInsets —— 实测 NSStackView 的上下
        // edgeInsets 在「有玻璃背景」时会被压缩掉（面板高 = 文字高），而在回退路径下却会生效
        // （面板高 = 文字高 + 8），导致两条路径胶囊高度不一致（16pt vs 23pt）。
        // 去掉上下内边距后两条路径都稳定为文字高度（约 15–16pt），与 v2.1 基线（30px）一致。
        let pillContent = NSStackView()
        pillContent.orientation = .horizontal
        pillContent.alignment = .centerY
        pillContent.spacing = 6
        pillContent.edgeInsets = NSEdgeInsets(top: 0, left: 11, bottom: 0, right: 11)
        pillContent.addArrangedSubview(pillDot)
        pillContent.addArrangedSubview(pillText)
        pillContent.setContentHuggingPriority(.required, for: .horizontal)
        pillContent.setContentCompressionResistancePriority(.required, for: .horizontal)

        let pill = GlassPanel(cornerStyle: .capsule,
                              glassStyle: .regular,
                              fillColor: .controlBackgroundColor,
                              borderColor: .separatorColor)
        pill.setContent(pillContent)
        pill.setContentHuggingPriority(.required, for: .horizontal)
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)

        refreshButton.target = self
        refreshButton.action = #selector(refreshDetect)

        settingsButton.target = self
        settingsButton.action = #selector(showSettings)

        let topBar = NSStackView(views: [spacer(), pill, settingsButton, refreshButton])
        topBar.orientation = .horizontal
        topBar.alignment = .centerY
        topBar.spacing = 10
        return topBar
    }

    private func makeHeader() -> NSStackView {
        // 界面内 logo 直接使用 App 图标（与 Dock / Finder / 安装包中的图标保持一致）
        let iconView = NSImageView()
        iconView.image = UIAppIcon.uiImage(pointSize: 40)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.imageAlignment = .alignCenter
        iconView.widthAnchor.constraint(equalToConstant: 38).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 38).isActive = true

        let titleBlock = NSStackView(views: [
            label("ECHO 扫描", size: 22, weight: .bold),
            label("局域网扫描仪 · 自动发现 · 无需驱动", size: 11, color: .secondaryLabelColor),
        ])
        titleBlock.orientation = .vertical
        titleBlock.alignment = .leading
        titleBlock.spacing = 2

        let header = NSStackView(views: [iconView, titleBlock])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12
        return header
    }

    private func makeCard(_ rows: [NSView]) -> GlassPanel {
        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 12
        rows.forEach { inner.addArrangedSubview($0) }
        rows.forEach { $0.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true }

        let card = GlassPanel(cornerStyle: .fixed(GlassMetrics.cornerRadius),
                              padding: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16),
                              glassStyle: .regular,
                              fillColor: .controlBackgroundColor,
                              borderColor: .separatorColor)
        card.setContent(inner)
        return card
    }

    private func setScanTitle(_ text: String) {
        scanButton.applyTitle(text)
    }

    // MARK: 主界面

    private func buildUI() {
        guard let content = contentHost else { return }

        let topBar = makeTopBar()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(topBar)

        devicePopup.addItems(withTitles: ["正在搜索扫描仪…"])
        devicePopup.isEnabled = false
        devicePopup.font = NSFont.systemFont(ofSize: 12)
        devicePopup.target = self
        devicePopup.action = #selector(deviceChanged)
        devicePopup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        devicePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        sourceControl.selectedSegment = 0
        sourceControl.target = self
        sourceControl.action = #selector(sourceChanged)

        paperPopup.addItems(withTitles: PaperSize.all.map { $0.menuTitle })
        selectPaper(id: "a4")
        paperPopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        paperPopup.target = self
        paperPopup.action = #selector(paperChanged)

        colorControl.selectedSegment = 1
        colorControl.target = self
        colorControl.action = #selector(colorChanged)

        dpiPopup.addItems(withTitles: Self.dpiValues.map { "\($0) dpi" })
        dpiPopup.selectItem(at: Self.dpiValues.firstIndex(of: 300) ?? 0)
        dpiPopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        dpiPopup.target = self
        dpiPopup.action = #selector(dpiChanged)

        formatPopup.addItems(withTitles: ["PDF", "JPEG", "PNG"])
        formatPopup.selectItem(at: 0)
        formatPopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)

        let defaultDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        // 「保存到」路径框：透明无边框文本字段放进磨砂玻璃底板，外观与纸张 / 质量下拉框一致
        outputField.stringValue = defaultDir.path
        outputField.font = NSFont.systemFont(ofSize: 12)
        outputField.textColor = .labelColor
        outputField.isEditable = true
        outputField.isSelectable = true
        outputField.isBordered = false
        outputField.isBezeled = false
        outputField.drawsBackground = false
        outputField.backgroundColor = .clear
        outputField.focusRingType = .none
        outputField.lineBreakMode = .byTruncatingMiddle
        outputField.cell?.usesSingleLineMode = true
        outputField.cell?.isScrollable = true
        outputField.translatesAutoresizingMaskIntoConstraints = false
        outputField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        outputField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        outputFieldBackground.translatesAutoresizingMaskIntoConstraints = false
        outputFieldBackground.addSubview(outputField)
        NSLayoutConstraint.activate([
            outputFieldBackground.heightAnchor.constraint(equalToConstant: GlassMetrics.controlHeight),
            outputField.leadingAnchor.constraint(equalTo: outputFieldBackground.leadingAnchor, constant: 9),
            outputField.trailingAnchor.constraint(equalTo: outputFieldBackground.trailingAnchor, constant: -9),
            outputField.centerYAnchor.constraint(equalTo: outputFieldBackground.centerYAnchor),
        ])
        outputFieldBackground.setContentHuggingPriority(.defaultLow, for: .horizontal)
        outputFieldBackground.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chooseButton.target = self
        chooseButton.action = #selector(chooseFolder)
        chooseButton.bezelStyle = .rounded
        chooseButton.controlSize = .small
        // macOS 26+：换成系统原生液态玻璃小按钮（自带悬浮 / 按压动效）；回退路径保持 .rounded
        GlassButtonStyle.apply(to: chooseButton)
        chooseButton.setContentHuggingPriority(.required, for: .horizontal)

        autoOpenCheckbox.state = .on
        autoOpenCheckbox.font = NSFont.systemFont(ofSize: 12)
        autoOpenCheckbox.controlSize = .small
        autoOpenCheckbox.target = self
        autoOpenCheckbox.action = #selector(autoOpenChanged)
        autoOpenCheckbox.setContentHuggingPriority(.required, for: .horizontal)

        scanButton.keyEquivalent = "\r"
        scanButton.target = self
        scanButton.action = #selector(startScan)
        scanButton.heightAnchor.constraint(equalToConstant: 46).isActive = true
        scanButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        setScanTitle("开始扫描")
        // 按钮内的进度层：铺满按钮（子视图叠在按钮内容之上，不拦截点击）
        scanButton.addSubview(scanProgressOverlay)
        NSLayoutConstraint.activate([
            scanProgressOverlay.leadingAnchor.constraint(equalTo: scanButton.leadingAnchor),
            scanProgressOverlay.trailingAnchor.constraint(equalTo: scanButton.trailingAnchor),
            scanProgressOverlay.topAnchor.constraint(equalTo: scanButton.topAnchor),
            scanProgressOverlay.bottomAnchor.constraint(equalTo: scanButton.bottomAnchor),
        ])

        statusTicker.translatesAutoresizingMaskIntoConstraints = false
        statusTicker.heightAnchor.constraint(equalToConstant: StatusTickerView.barHeight).isActive = true

        historyButton.target = self
        historyButton.action = #selector(showHistory)
        historyButton.toolTip = "查看最近的扫描记录"
        revealButton.target = self
        revealButton.action = #selector(revealLast)
        revealButton.isEnabled = false
        revealButton.toolTip = "在访达中显示上次保存的扫描文件"

        // 两个透明玻璃按钮等宽、水平居中
        let actionRow = NSView()
        actionRow.translatesAutoresizingMaskIntoConstraints = false
        historyButton.translatesAutoresizingMaskIntoConstraints = false
        revealButton.translatesAutoresizingMaskIntoConstraints = false
        actionRow.addSubview(historyButton)
        actionRow.addSubview(revealButton)
        NSLayoutConstraint.activate([
            historyButton.topAnchor.constraint(equalTo: actionRow.topAnchor),
            historyButton.bottomAnchor.constraint(equalTo: actionRow.bottomAnchor),
            revealButton.topAnchor.constraint(equalTo: actionRow.topAnchor),
            revealButton.bottomAnchor.constraint(equalTo: actionRow.bottomAnchor),
            historyButton.heightAnchor.constraint(equalToConstant: GlassTextButtonBase.defaultHeight),
            revealButton.heightAnchor.constraint(equalToConstant: GlassTextButtonBase.defaultHeight),
            historyButton.widthAnchor.constraint(equalToConstant: 144),
            revealButton.widthAnchor.constraint(equalToConstant: 144),
            historyButton.trailingAnchor.constraint(equalTo: actionRow.centerXAnchor, constant: -5),
            revealButton.leadingAnchor.constraint(equalTo: actionRow.centerXAnchor, constant: 5),
        ])

        let indent = NSView()
        indent.widthAnchor.constraint(equalToConstant: 62).isActive = true

        let card = makeCard([
            cardRow("扫描仪", [devicePopup]),
            hairline(),
            cardRow("来源", [sourceControl]),
            cardRow("纸张", [paperPopup]),
            cardRow("色彩", [colorControl]),
            cardRow("质量", [dpiPopup, formatPopup, spacer()]),
            cardRow("保存到", [outputFieldBackground, chooseButton]),
            cardRow(nil, [indent, autoOpenCheckbox, spacer()]),
        ])

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        let items: [NSView] = [makeHeader(), card, scanButton, statusTicker, actionRow]
        items.forEach { stack.addArrangedSubview($0) }

        NSLayoutConstraint.activate([
            // 固定内容宽度：提示行移入状态长条后，窗口不再由提示文字宽度撑开，显式保持原宽度（439 + 左右 24 = 487）
            stack.widthAnchor.constraint(equalToConstant: 439),
            topBar.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            topBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            topBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 58),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
        ])
        for item in items {
            item.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            item.setContentHuggingPriority(.required, for: .vertical)
            item.setContentCompressionResistancePriority(.required, for: .vertical)
        }

        window?.initialFirstResponder = scanButton
        restoreSettings()
        updateHint()
    }

    // MARK: 配置持久化（关闭后保留上次配置，下次启动恢复）

    /// 质量下拉框可选分辨率档位（数值即实际 dpi）
    private static let dpiValues = [75, 100, 150, 200, 300, 600, 1200]
    /// v3.2.0 及更早版本按「下标」保存分辨率索引，旧档位用于读旧配置时迁移
    private static let legacyDPIValues = [150, 300, 600, 1200]

    private enum DefaultsKey {
        static let deviceHost = "echo.scan.deviceHost"
        static let source = "echo.scan.source"
        static let paper = "echo.scan.paper"
        static let color = "echo.scan.color"
        /// 分辨率按数值保存（新增档位不会改变已保存值的含义）
        static let dpiValue = "echo.scan.dpiValue"
        /// 旧版本存的是下拉框下标，仅用于迁移读取
        static let dpiIndex = "echo.scan.dpiIndex"
        static let formatIndex = "echo.scan.formatIndex"
        static let outputDir = "echo.scan.outputDir"
        static let autoOpen = "echo.scan.autoOpen"
        /// 上次手动输入并连接成功的地址（发现为空时自动重试一次）
        static let manualAddress = "echo.scan.manualAddress"
    }

    /// 恢复上次退出时的配置（首次启动或未保存过时保持默认值）
    private func restoreSettings() {
        let defaults = UserDefaults.standard
        if let source = defaults.string(forKey: DefaultsKey.source) {
            sourceControl.selectedSegment = source == "adf" ? 1 : 0
        }
        if let paper = defaults.string(forKey: DefaultsKey.paper) {
            selectPaper(id: paper)
        }
        // 色彩：persistSettings 写入的是标识字符串（"color"/"gray"/"lineart"），
        // 因此优先按字符串读取；同时兼容早期版本可能存过的整数索引（0/1/2）。
        if let raw = defaults.object(forKey: DefaultsKey.color) {
            if let identifier = raw as? String {
                let identifiers = ["color", "gray", "lineart"]
                // 未知取值回退到「灰度」，与首次启动的默认值一致
                colorControl.selectedSegment = max(0, min(2, identifiers.firstIndex(of: identifier) ?? 1))
            } else if let index = raw as? Int {
                colorControl.selectedSegment = max(0, min(2, index))
            }
        }
        if let savedDPI = defaults.object(forKey: DefaultsKey.dpiValue) as? Int {
            selectDPI(savedDPI)
        } else if let legacyIndex = defaults.object(forKey: DefaultsKey.dpiIndex) as? Int {
            // 旧配置只有下标：按下标映射回原来那档分辨率再选中（保持用户上次选的清晰度）
            let legacy = Self.legacyDPIValues[max(0, min(Self.legacyDPIValues.count - 1, legacyIndex))]
            selectDPI(legacy)
        }
        if let format = defaults.object(forKey: DefaultsKey.formatIndex) as? Int {
            formatPopup.selectItem(at: max(0, min(2, format)))
        }
        if let dir = defaults.string(forKey: DefaultsKey.outputDir), !dir.isEmpty {
            outputField.stringValue = dir
        }
        if defaults.object(forKey: DefaultsKey.autoOpen) != nil {
            autoOpenCheckbox.state = defaults.bool(forKey: DefaultsKey.autoOpen) ? .on : .off
        }
        preferredHost = defaults.string(forKey: DefaultsKey.deviceHost)
        manualHost = defaults.string(forKey: DefaultsKey.manualAddress)
    }

    /// 保存当前配置到 UserDefaults（各控件变更时及退出时调用）
    func persistSettings() {
        let defaults = UserDefaults.standard
        let options = currentOptions
        defaults.set(options.source, forKey: DefaultsKey.source)
        defaults.set(options.paperSize, forKey: DefaultsKey.paper)
        defaults.set(options.color, forKey: DefaultsKey.color)
        defaults.set(selectedDPI, forKey: DefaultsKey.dpiValue)
        defaults.set(formatPopup.indexOfSelectedItem, forKey: DefaultsKey.formatIndex)
        defaults.set(outputField.stringValue, forKey: DefaultsKey.outputDir)
        defaults.set(autoOpenCheckbox.state == .on, forKey: DefaultsKey.autoOpen)
        if let host = service?.device.host ?? preferredHost {
            defaults.set(host, forKey: DefaultsKey.deviceHost)
        }
    }

    // MARK: 扫描参数

    /// 当前选中的分辨率（dpi）
    private var selectedDPI: Int {
        let index = max(0, min(Self.dpiValues.count - 1, dpiPopup.indexOfSelectedItem))
        return Self.dpiValues[index]
    }

    /// 按分辨率数值选中下拉项；不在可选列表里的值（如手改过的旧配置）就近取最接近档位
    private func selectDPI(_ dpi: Int) {
        if let index = Self.dpiValues.firstIndex(of: dpi) {
            dpiPopup.selectItem(at: index)
            return
        }
        let nearest = Self.dpiValues.min(by: { a, b in
            let da = abs(a - dpi), db = abs(b - dpi)
            return da != db ? da < db : a > b
        }) ?? 300
        dpiPopup.selectItem(at: Self.dpiValues.firstIndex(of: nearest) ?? 0)
    }

    private var currentOptions: ScanOptions {
        let source = sourceControl.selectedSegment == 1 ? "adf" : "platen"
        let color = ["color", "gray", "lineart"][max(0, min(2, colorControl.selectedSegment))]
        let dpi = selectedDPI
        let formats = ["pdf", "jpg", "png"]
        let format = formats[max(0, min(formats.count - 1, formatPopup.indexOfSelectedItem))]
        let dir = URL(fileURLWithPath: (outputField.stringValue as NSString).expandingTildeInPath)
        let papers = PaperSize.all
        let paper = papers[max(0, min(papers.count - 1, paperPopup.indexOfSelectedItem))]
        return ScanOptions(source: source, color: color, dpi: dpi, format: format, outputDir: dir,
                           paperSize: paper.id)
    }

    private func setControlsEnabled(_ enabled: Bool) {
        [sourceControl, paperPopup, colorControl, dpiPopup, formatPopup, outputField, chooseButton, autoOpenCheckbox].forEach {
            $0.isEnabled = enabled
        }
        outputFieldBackground.alphaValue = enabled ? 1.0 : 0.55
        refreshButton.isEnabled = enabled && !discovering
        devicePopup.isEnabled = enabled && !discovering
        // 扫描中（enabled == false 且 isScanning）按钮保持启用外观以显示按钮内的流光进度；
        // 重复点击 / 回车会被 startScan 开头的 isScanning 守卫拦下
        scanButton.isEnabled = enabled ? (service != nil || GlassEnvironment.isDemoConnected) : isScanning
    }

    private func setStatus(_ text: String, color: NSColor = .secondaryLabelColor) {
        statusTicker.setStatus(text, color: color)
    }

    private func setPill(_ text: String, dot: NSColor, warning: Bool = false) {
        pillText.stringValue = text
        pillText.textColor = warning ? .systemOrange : .secondaryLabelColor
        pillDot.fillColor = dot
    }

    // MARK: 设备发现与选择

    @objc private func refreshDetect() { discoverScanners() }

    private func discoverScanners() {
        guard !discovering else { return }
        manualProbeGeneration += 1
        discovering = true
        setPill("正在搜索扫描仪…", dot: .tertiaryLabelColor)
        refreshButton.isEnabled = false
        devicePopup.isEnabled = false
        updateScanButton()
        let previousHost = service?.device.host ?? preferredHost

        Task.detached { [weak self] in
            let found = await ScannerDiscovery.discover()
            await MainActor.run {
                self?.applyDiscovered(found, preferHost: previousHost)
            }
        }
    }

    private func applyDiscovered(_ found: [ScanDevice], preferHost: String?) {
        discovering = false
        manualProbeGeneration += 1
        refreshButton.isEnabled = !isScanning
        devices = found
        if devices.isEmpty {
            service?.shutdown()
            service = nil
            rebuildDeviceMenu(selectHost: nil)
            setPill("未发现扫描仪", dot: .systemOrange, warning: true)
            let emptyHint = "未发现扫描仪：可在下拉菜单选择「手动输入地址…」"
            setStatus(emptyHint)
            updateScanButton()
            // 之前手动输入过地址：发现为空时后台再试一次该地址，成功后自动接入，不必每次重新输入
            if !isScanning, !demoNoDevice, let address = manualHost, !address.isEmpty,
               ScannerDiscovery.parseManualAddress(address) != nil {
                reconnectManualHost(address)
            }
            return
        }
        setPill("已发现 \(devices.count) 台扫描仪", dot: .systemGreen)
        rebuildDeviceMenu(selectHost: preferHost)
        let index = devicePopup.indexOfSelectedItem
        if index >= 0, index < devices.count {
            activateDevice(devices[index])
        }
    }

    /// 未发现扫描仪时，后台重试上次手动输入的地址；成功后加入设备列表并自动连接
    private func reconnectManualHost(_ address: String) {
        manualProbeGeneration += 1
        let generation = manualProbeGeneration
        setStatus("正在尝试上次手动输入的地址：\(address)…")
        Task.detached { [weak self] in
            let device = await ScannerDiscovery.probeHostname(address)
            await MainActor.run {
                guard let self = self, generation == self.manualProbeGeneration,
                      !self.isScanning, self.devices.isEmpty else { return }
                guard let device = device else {
                    self.setStatus("未发现扫描仪：可在下拉菜单选择「手动输入地址…」")
                    return
                }
                self.devices = [device]
                self.rebuildDeviceMenu(selectHost: device.host)
                self.activateDevice(device)
                self.setPill("已连接手动地址", dot: .systemGreen)
            }
        }
    }

    /// 设备下拉菜单里的「手动输入地址…」菜单项标记
    private static let manualAddressTag = 9001

    private func rebuildDeviceMenu(selectHost: String?) {
        devicePopup.removeAllItems()
        if devices.isEmpty {
            // 未发现扫描仪时也保留下拉里的「手动输入地址…」，用户可直接输入 IP / 主机名 / 端口
            devicePopup.addItem(withTitle: "未发现扫描仪")
            devicePopup.menu?.addItem(.separator())
            devicePopup.addItem(withTitle: "手动输入地址…")
            devicePopup.lastItem?.tag = Self.manualAddressTag
            devicePopup.selectItem(at: 0)
            devicePopup.isEnabled = !isScanning
            return
        }
        for device in devices {
            let title = device.name.contains(device.host) ? device.name : "\(device.name)  ·  \(device.host)"
            devicePopup.addItem(withTitle: title)
        }
        devicePopup.menu?.addItem(.separator())
        devicePopup.addItem(withTitle: "手动输入地址…")
        devicePopup.lastItem?.tag = Self.manualAddressTag
        devicePopup.isEnabled = !isScanning
        if let host = selectHost, let index = devices.firstIndex(where: { $0.host == host }) {
            devicePopup.selectItem(at: index)
        } else {
            devicePopup.selectItem(at: 0)
        }
    }

    private func restartDeviceSelection() {
        if let host = service?.device.host, let index = devices.firstIndex(where: { $0.host == host }) {
            devicePopup.selectItem(at: index)
        } else if !devices.isEmpty {
            devicePopup.selectItem(at: 0)
        } else {
            devicePopup.selectItem(at: 0)
        }
    }

    @objc private func deviceChanged() {
        if devicePopup.selectedItem?.tag == Self.manualAddressTag {
            promptManualAddress()
            return
        }
        let index = devicePopup.indexOfSelectedItem
        guard index >= 0, index < devices.count else { return }
        activateDevice(devices[index])
    }

    private func activateDevice(_ device: ScanDevice) {
        warmWork?.cancel()
        service?.shutdown()
        service = ScannerService(device: device)
        if service == nil {
            setStatus("这台设备没有可用的扫描协议", color: .systemRed)
        } else {
            setStatus("准备就绪")
            scheduleWarm()
        }
        preferredHost = device.host
        persistSettings()
        updateScanButton()
    }

    private func promptManualAddress() {
        let alert = NSAlert()
        alert.messageText = "手动输入扫描仪地址"
        alert.informativeText = "输入扫描仪的 IP 地址或主机名，可加端口。\n例如 192.168.1.50、192.168.1.50:8080 或 printer.local"
        alert.addButton(withTitle: "连接")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "192.168.1.50 或 192.168.1.50:8080"
        field.stringValue = service?.device.host ?? manualHost ?? preferredHost ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else {
            restartDeviceSelection()
            return
        }
        let host = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, ScannerDiscovery.parseManualAddress(host) != nil else {
            restartDeviceSelection()
            if !host.isEmpty {
                setStatus("地址格式不正确：\(host)", color: .systemRed)
                NSSound.beep()
            }
            return
        }
        manualProbeGeneration += 1
        let generation = manualProbeGeneration
        setStatus("正在连接 \(host)…")
        Task.detached { [weak self] in
            let found = await ScannerDiscovery.probeHostname(host)
            await MainActor.run {
                guard let self = self, generation == self.manualProbeGeneration else { return }
                if let device = found {
                    if let index = self.devices.firstIndex(where: { $0.host == device.host }) {
                        self.devices[index] = device
                    } else {
                        self.devices.append(device)
                    }
                    // 记住手动输入的地址（含端口），下次发现为空时自动重试
                    self.manualHost = host
                    UserDefaults.standard.set(host, forKey: DefaultsKey.manualAddress)
                    self.rebuildDeviceMenu(selectHost: device.host)
                    self.activateDevice(device)
                    self.setPill("已连接手动地址", dot: .systemGreen)
                } else {
                    self.restartDeviceSelection()
                    self.setStatus("该地址没有响应扫描服务：\(host)", color: .systemRed)
                    NSSound.beep()
                }
            }
        }
    }

    // MARK: 任务预热

    private func scheduleWarm() {
        warmWork?.cancel()
        guard service != nil, !isScanning else { return }
        let options = currentOptions
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.isScanning else { return }
            self.service?.warm(options)
        }
        warmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func updateScanButton() {
        if isScanning {
            // 扫描中保持按钮的高亮玻璃底（按钮内叠加层播放流光与页数）
            scanButton.isEnabled = true
            return
        }
        scanButton.isEnabled = service != nil || GlassEnvironment.isDemoConnected
    }

    func shutdownService() {
        warmWork?.cancel()
        service?.shutdown()
    }

    // MARK: 扫描设置交互

    @objc private func sourceChanged() {
        updateHint()
        persistSettings()
        scheduleWarm()
    }
    @objc private func paperChanged() {
        persistSettings()
        scheduleWarm()
    }
    @objc private func colorChanged() {
        updateHint()
        persistSettings()
        scheduleWarm()
    }
    @objc private func dpiChanged() {
        updateHint()
        persistSettings()
        scheduleWarm()
    }
    @objc private func formatChanged() {
        updateHint()
        persistSettings()
    }
    @objc private func autoOpenChanged() { persistSettings() }

    // MARK: 纸张尺寸

    private func selectPaper(id: String) {
        let papers = PaperSize.all
        if let index = papers.firstIndex(where: { $0.id == id }) {
            paperPopup.selectItem(at: index)
        } else if let index = papers.firstIndex(where: { $0.id == PaperSize.fallback.id }) {
            paperPopup.selectItem(at: index)
        }
    }

    /// 底部提示：常规显示协议说明；「进稿器 + 彩色 + 高分辨率 + 合并 PDF」时改为通用内存/缓冲提醒。
    /// 不同机型的内存/缓冲上限不同（部分机型仅 128 MB 且无硬盘），高分辨率彩色多页时数据量最大，
    /// 降低质量、改用灰度或改存每页 JPEG 可降低设备侧缓冲压力。
    private func updateHint() {
        let dpi = selectedDPI
        let risky = sourceControl.selectedSegment == 1
            && colorControl.selectedSegment == 0
            && dpi >= 600
            && formatPopup.indexOfSelectedItem == 0
        let slowAdfColor = sourceControl.selectedSegment == 1
            && colorControl.selectedSegment == 0
            && dpi >= 300
        if risky {
            statusTicker.setHint("提示：进稿器彩色高分辨率多页数据量大，部分扫描仪内存有限可能中途失败，建议降档或改存 JPEG",
                                 color: .systemOrange)
        } else if slowAdfColor {
            statusTicker.setHint("提示：进稿器彩色高分辨率设备回传较慢，文档建议改灰度或降到 150 dpi 及以下可快数倍",
                                 color: .tertiaryLabelColor)
        } else {
            statusTicker.setHint("支持 eSCL（AirScan）与 WSD 协议的网络扫描仪 · 进稿器多页自动合并",
                                 color: .tertiaryLabelColor)
        }
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: outputField.stringValue)
        panel.prompt = "选择"
        if panel.runModal() == .OK, let url = panel.url {
            outputField.stringValue = url.path
            persistSettings()
        }
    }

    // MARK: 扫描按钮内动画与页数计数

    private var scanProgressPage = 1
    private var scanProgressSkipped = 0

    /// 进入扫描流程：清空页数、按钮自身标题让位给叠加层并启动流光动画
    private func beginScanProgress() {
        scanProgressPage = 1
        scanProgressSkipped = 0
        // 扫描过程中保持按钮的高亮玻璃底（避免禁用态灰底导致页数白字对比度偏低）；
        // 重复点击 / 回车会被 startScan 开头的 isScanning 守卫拦下，不会重入
        scanButton.isEnabled = true
        scanButton.applyTitle("")
        scanProgressOverlay.setText("正在准备扫描…")
        scanProgressOverlay.setAnimating(true)
    }

    /// 跟随引擎进度文案更新按钮内的页数计数
    private func updateScanProgress(with message: String) {
        if message.contains("正在准备") || message.contains("正在创建") {
            scanProgressOverlay.setText("正在准备扫描…")
        } else if message.contains("取回"), let page = ScanProgressText.pageNumber(in: message) {
            scanProgressPage = max(1, page)
            scanProgressOverlay.setText(scanProgressText())
        } else if message.contains("全黑无效帧"), let count = ScanProgressText.firstNumber(in: message) {
            scanProgressSkipped = max(scanProgressSkipped, count)
            scanProgressOverlay.setText(scanProgressText())
        } else if message.contains("正在扫描") {
            scanProgressOverlay.setText(scanProgressText())
        }
    }

    /// 页数计数文案，如「正在扫描 · 第 2 页」「正在扫描 · 第 3 页 · 1 页待补扫」
    private func scanProgressText() -> String {
        var text = "正在扫描 · 第 \(max(1, scanProgressPage)) 页"
        if scanProgressSkipped > 0 {
            text += " · \(scanProgressSkipped) 页待补扫"
        }
        return text
    }

    /// 静止显示一段按钮内文字（等待确认时用，不播放流光）
    private func freezeScanProgress(_ text: String) {
        scanProgressOverlay.setText(text)
        scanProgressOverlay.setAnimating(false)
    }

    /// 播放流光并显示文字（保存中）
    private func animateScanProgress(_ text: String) {
        scanProgressOverlay.setText(text)
        scanProgressOverlay.setAnimating(true)
    }

    /// 扫描结束 / 取消 / 失败：撤掉按钮内叠加层并恢复「开始扫描」标题
    private func resetScanButtonTitle() {
        scanProgressOverlay.reset()
        setScanTitle("开始扫描")
    }

    /// 开发自检：把界面切到「扫描中」视觉状态（`--demo-scanning [页码]`），仅用于截取按钮内动画与页数
    func showDemoScanningState(page: Int) {
        isScanning = true
        setControlsEnabled(false)
        beginScanProgress()
        let message = "正在取回第 \(max(1, page)) 页…"
        updateScanProgress(with: message)
        setStatus(message)
    }

    // MARK: 扫描流程

    @objc private func startScan() {
        guard !isScanning else { return }
        guard let service = service else {
            setStatus("请先选择扫描仪", color: .systemRed)
            return
        }
        let options = currentOptions
        warmWork?.cancel()
        isScanning = true
        setControlsEnabled(false)
        beginScanProgress()
        lastOutputs = []
        revealButton.isEnabled = false
        statusTicker.playbackEnabled = false
        setStatus("准备中…")

        Task.detached { [weak self] in
            do {
                // 扫描过程逐页暂存到临时目录，不写入保存目录；等用户确认后再保存到本地
                let pending = try await service.scan(options) { message in
                    DispatchQueue.main.async {
                        self?.setStatus(message)
                        self?.updateScanProgress(with: message)
                    }
                }
                await MainActor.run {
                    self?.presentScanOutcome(pending)
                }
            } catch {
                await MainActor.run {
                    self?.failScan(error)
                }
            }
        }
    }

    /// 扫描结束后的分流：有纯黑无效帧 → 先提示补扫；否则直接进入保存确认
    private func presentScanOutcome(_ pending: PendingScan) {
        if pending.skippedBlack > 0 {
            presentRescanPrompt(pending)
        } else {
            presentSaveConfirmation(pending)
        }
    }

    private func pageListText(_ pages: [Int]) -> String {
        pages.sorted().map(String.init).joined(separator: "、")
    }

    /// 检测到全黑无效帧时的补扫提示：把这几页重新放入进稿器补扫并填回原位置，避免丢失原稿内容
    private func presentRescanPrompt(_ pending: PendingScan) {
        freezeScanProgress("共 \(pending.pageCount) 页 · \(pending.skippedBlack) 页待补扫")
        setStatus("有 \(pending.skippedBlack) 页未扫到内容，等待补扫…", color: .systemOrange)

        let list = pageListText(pending.blackPages)
        let lines = [
            "第 \(list) 页（共 \(pending.totalPages) 页）扫描仪返回的是纯黑无效帧，原稿内容没有扫到。",
            "已正常扫到 \(pending.pageCount) 页，已暂存在临时目录中。",
            "",
            "这通常是一次进稿器走纸异常（纸张打滑、多张同进或未进纸到位），不是原稿空白。",
            "请检查后把第 \(list) 页按原顺序重新放入进稿器，再点「补扫这几页」。",
        ]
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "有 \(pending.skippedBlack) 页没有扫到内容"
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "补扫这几页")
        alert.addButton(withTitle: "仍然保存已有的 \(pending.pageCount) 页")
        alert.addButton(withTitle: "不保存")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            beginRescan(pending)
        case .alertSecondButtonReturn:
            presentSaveConfirmation(pending)
        default:
            cancelPendingSave(pending)
        }
    }

    /// 补扫：沿用本批的扫描设置再扫一次进稿器，结果由 finishRescan 合并回原位置
    private func beginRescan(_ pending: PendingScan) {
        guard let service = service else {
            cancelPendingSave(pending)
            return
        }
        var options = currentOptions
        options.source = pending.source
        options.format = pending.format
        options.dpi = pending.dpi
        options.outputDir = pending.outputDir

        animateScanProgress("正在补扫 · 请放入原稿")
        setStatus("正在补扫，请稍候…")
        Task.detached { [weak self] in
            do {
                let extra = try await service.scan(options) { message in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        self.setStatus(message)
                        if message.contains("正在准备") || message.contains("正在创建") {
                            self.scanProgressOverlay.setText("正在补扫 · 准备扫描仪…")
                        } else if message.contains("全黑无效帧"), let n = ScanProgressText.firstNumber(in: message) {
                            self.scanProgressOverlay.setText("正在补扫 · 已发现 \(n) 页无效")
                        } else if let page = ScanProgressText.pageNumber(in: message) {
                            self.scanProgressOverlay.setText("正在补扫 · 第 \(page) 页")
                        } else if message.contains("正在扫描") {
                            self.scanProgressOverlay.setText("正在补扫 · 第 1 页")
                        }
                    }
                }
                await MainActor.run {
                    self?.finishRescan(extra, into: pending)
                }
            } catch {
                await MainActor.run {
                    self?.presentRescanFailure(error.localizedDescription, pending: pending)
                }
            }
        }
    }

    private func finishRescan(_ extra: PendingScan, into pending: PendingScan) {
        let merged = pending.mergingRescan(extra)
        if merged.skippedBlack > 0 {
            // 补扫中仍有页被扫成纯黑：继续提示补扫剩下的页
            presentRescanPrompt(merged)
        } else {
            presentSaveConfirmation(merged)
        }
    }

    /// 补扫失败（没取到任何有效页等）：已扫到的页继续保留，可重试补扫或只保存已有页
    private func presentRescanFailure(_ message: String, pending: PendingScan) {
        freezeScanProgress("共 \(pending.pageCount) 页 · \(pending.skippedBlack) 页待补扫")
        setStatus("补扫没有取到有效页面", color: .systemRed)
        NSSound.beep()

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "补扫没有取到有效页面"
        alert.informativeText = """
        \(message)

        已扫到的 \(pending.pageCount) 页仍保留在临时暂存中。请确认把第 \(pageListText(pending.blackPages)) 页放回进稿器后重试，或只保存已有的页。
        """
        alert.addButton(withTitle: "重试补扫")
        alert.addButton(withTitle: "仍然保存已有的 \(pending.pageCount) 页")
        alert.addButton(withTitle: "不保存")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            beginRescan(pending)
        case .alertSecondButtonReturn:
            presentSaveConfirmation(pending)
        default:
            cancelPendingSave(pending)
        }
    }

    /// 扫描取回完成后的保存确认弹窗：点击“保存”才写入保存目录，点“不保存”直接删除临时暂存
    private func presentSaveConfirmation(_ pending: PendingScan) {
        freezeScanProgress("共 \(pending.pageCount) 页 · 等待确认")
        setStatus("扫描完成，等待确认保存…", color: .systemGreen)
        NSSound(named: "Glass")?.play()

        let formatName = ["pdf": "PDF", "jpg": "JPEG", "png": "PNG"][pending.format] ?? pending.format.uppercased()
        // 按设置窗口的整理方式与命名规则计算最终目录与文件名，预览与实际保存保持一致
        let settings = OutputSettings.load()
        let saveDate = Date()
        let finalDir = settings.destination(for: pending.outputDir, date: saveDate)
        let namingContext = NamingContext(date: saveDate, dpi: pending.dpi, color: pending.color,
                                          source: pending.source, pages: pending.pageCount,
                                          sequence: settings.usesSequenceToken
                                              ? OutputSettings.nextSequence(for: saveDate) : 1)
        let fileExtension = pending.format == "jpg" ? "jpg" : (pending.format == "png" ? "png" : "pdf")
        let fileNames = settings.baseNames(format: pending.format, context: namingContext)
            .map { "\($0).\(fileExtension)" }
        let fileNameText: String
        if fileNames.count <= 1 {
            fileNameText = fileNames.first ?? ""
        } else {
            fileNameText = "\(fileNames.first ?? "") … 等 \(fileNames.count) 个文件"
        }
        var lines: [String] = []
        lines.append("共 \(pending.pageCount) 页 · \(formatName) · \(pending.dpi) dpi")
        if pending.skippedBlack > 0 {
            lines.append("注意：第 \(pageListText(pending.blackPages)) 页未扫到内容（扫描仪返回纯黑无效帧），未包含在本次保存中。")
        }
        lines.append("保存位置：\(finalDir.path)")
        lines.append("文件名：\(fileNameText)")
        if settings.mode == .project && settings.sanitizedProject.isEmpty {
            lines.append("提示：已设置按项目名称整理，但项目名称为空，本次仍保存到目标路径。")
        }
        if settings.mode == .date || settings.mode == .project {
            lines.append("（按设置中的整理方式自动新建子文件夹；可在右上角设置中修改）")
        }
        lines.append("页面已逐页暂存在系统临时目录；确认后才会写入保存目录，点“不保存”会删除暂存，不在保存目录留下任何文件。")

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "是否保存扫描件到本地？"
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "不保存")

        if alert.runModal() == .alertFirstButtonReturn {
            setStatus("正在保存到本地…")
            animateScanProgress("正在保存 · 共 \(pending.pageCount) 页")
            Task.detached { [weak self] in
                do {
                    let files = try ImageFiles.commit(pending, settings: settings, date: saveDate)
                    await MainActor.run {
                        self?.finishScan(files: files, pages: pending.pageCount,
                                         format: pending.format, dpi: pending.dpi,
                                         skippedBlack: pending.skippedBlack)
                    }
                } catch {
                    await MainActor.run {
                        self?.failScan(error)
                    }
                }
            }
        } else {
            cancelPendingSave(pending)
        }
    }

    private func cancelPendingSave(_ pending: PendingScan) {
        ImageFiles.discard(pending)
        isScanning = false
        setControlsEnabled(true)
        resetScanButtonTitle()
        lastOutputs = []
        revealButton.isEnabled = false
        statusTicker.playbackEnabled = true
        setStatus("已取消保存，临时暂存已清理")
        scheduleWarm()
    }

    private func finishScan(files: [URL], pages: Int, format: String, dpi: Int, skippedBlack: Int) {
        isScanning = false
        resetScanButtonTitle()
        setControlsEnabled(true)
        lastOutputs = files
        revealButton.isEnabled = true
        statusTicker.playbackEnabled = true
        if skippedBlack > 0 {
            setStatus("扫描完成 · 已保存 \(files.count) 个文件（\(skippedBlack) 页未扫到）", color: .systemOrange)
        } else {
            setStatus("扫描完成 · 已保存 \(files.count) 个文件", color: .systemGreen)
        }
        if !isDemoData {
            HistoryStore.append(files: files, pages: pages, format: format, dpi: dpi, skippedBlack: skippedBlack)
        }
        if autoOpenCheckbox.state == .on, let first = files.first {
            NSWorkspace.shared.open(first)
        }
        scheduleWarm()
    }

    private func failScan(_ error: Error) {
        isScanning = false
        setControlsEnabled(true)
        resetScanButtonTitle()
        lastOutputs = []
        revealButton.isEnabled = false
        statusTicker.playbackEnabled = true
        setStatus(error.localizedDescription, color: .systemRed)
        NSSound.beep()
        scheduleWarm()
    }

    @objc private func revealLast() {
        guard !lastOutputs.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(lastOutputs)
    }

    // MARK: 历史记录

    private var isDemoData: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("--demo-done") || args.contains("--demo-history")
    }

    private func currentHistoryEntries() -> [ScanHistoryEntry] {
        isDemoData ? ScanHistoryEntry.demoEntries : HistoryStore.load()
    }

    @objc func showHistory() {
        let entries = currentHistoryEntries()
        if historyController == nil {
            let controller = HistoryWindowController(entries: entries, isDemo: isDemoData)
            controller.onClose = { [weak self] in
                DispatchQueue.main.async { self?.historyController = nil }
            }
            historyController = controller
        } else {
            historyController?.reload(entries)
        }
        historyController?.showWindow(nil)
        historyController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 自检用：历史窗口
    var historyWindow: NSWindow? { historyController?.window }

    /// 自检用：历史窗口内容承载视图（离屏快照目标）
    var historyContentRoot: NSView? { historyController?.contentRoot }

    /// 开发自检：把主界面切到「最近一次扫描已完成」状态（`--demo-done`），
    /// 便于截图核对状态长条与两个玻璃按钮；不改动真实配置与历史
    func showDemoDoneState() {
        lastOutputs = [URL(fileURLWithPath: "/tmp/hpdiag-run2/scan-20261231-084234-1.jpg")]
        revealButton.isEnabled = true
        setStatus("扫描完成 · 已保存 7 个文件", color: .systemGreen)
    }

    // MARK: 设置与权限入口

    @objc func showSettings() {
        if settingsController == nil {
            // 自检 / 截图：`--settings-demo` 用示例保存整理与命名设置填充设置窗口（不写入用户配置）
            let demo: OutputSettings? = ProcessInfo.processInfo.arguments.contains("--settings-demo")
                ? OutputSettings(mode: .project, projectName: "客户合同",
                                 template: "{project}_{date}_{time}_{dpi}dpi")
                : nil
            let controller = SettingsWindowController(demoSettings: demo)
            // 窗口关闭后释放控制器 / 窗口 / 视图层级，避免设置窗口的图层与控件常驻内存
            controller.onClose = { [weak self] in
                DispatchQueue.main.async { self?.settingsController = nil }
            }
            settingsController = controller
        }
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 自检用：设置窗口
    var settingsWindow: NSWindow? { settingsController?.window }

    /// 自检用：设置窗口内容承载视图（离屏快照目标）
    var settingsContentRoot: NSView? { settingsController?.contentRoot }
}

// MARK: - 设置与权限窗口

/// 配置入口：罗列应用需要的系统权限，并可一键跳转到系统设置对应页面。
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {

    /// 窗口即将关闭时回调（由主窗口释放对控制器的持有，回收设置窗口占用的内存）
    var onClose: (() -> Void)?

    private struct PermissionItem {
        let title: String
        let tag: String
        let detail: String
        let pane: String   // 系统设置“隐私与安全性”下的锚点
    }

    private let items: [PermissionItem] = [
        PermissionItem(title: "本地网络", tag: "必需",
                       detail: "用于在局域网中自动发现并连接网络扫描仪。若提示“未发现扫描仪”，请确认本应用已被允许访问本地网络。",
                       pane: "Privacy_LocalNetwork"),
        PermissionItem(title: "文件与文件夹 · 文稿", tag: "保存时必需",
                       detail: "扫描件默认保存到“文稿”文件夹，首次保存时系统会询问访问权限，请点击“允许”。",
                       pane: "Privacy_FilesAndFolders"),
        PermissionItem(title: "文件与文件夹 · 桌面与下载", tag: "按需",
                       detail: "当你把保存位置改到“桌面”或“下载”文件夹时需要授权。",
                       pane: "Privacy_FilesAndFolders"),
        PermissionItem(title: "完全磁盘访问权限", tag: "可选",
                       detail: "仅当保存位置设在受系统保护的目录（如其他用户目录、外置备份盘）且无法写入时才需要开启。",
                       pane: "Privacy_AllFiles"),
    ]

    /// 整窗磨砂玻璃背景之上的内容承载视图
    private var contentHost: NSView?

    /// 自检用：页面内容承载视图（离屏快照目标）
    var contentRoot: NSView? { contentHost }

    // MARK: 保存与命名设置

    /// 当前保存整理与命名设置
    private var outputSettings = OutputSettings()
    /// 自检 / 截图时用示例值填充界面但不写入用户配置（`--settings-demo`）
    private var isDemoSettings = false
    private let organizePopup = NSPopUpButton()
    private let projectField = NSTextField()
    private let namingPopup = NSPopUpButton()
    private let templateField = NSTextField()
    private let outputHelp = NSTextField(labelWithString: "")
    private let outputPreview = NSTextField(labelWithString: "")
    /// 自定义命名模板行（仅选择「自定义…」时显示）
    private var customTemplateRow: NSStackView?
    /// 自定义模板文本框里上一次的内容（切到预设再切回自定义时不丢失）
    private var customTemplateText: String?
    /// 设置页主堆栈（用于计算窗口高度）
    private var settingsStack: NSStackView?

    convenience init(demoSettings: OutputSettings? = nil) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
            // 与主窗口一致：内容铺满整个窗口（含标题栏区域），标题栏透明以透出磨砂玻璃
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        self.init(window: window)
        window.delegate = self
        outputSettings = demoSettings ?? OutputSettings.load()
        isDemoSettings = demoSettings != nil
        // 整窗磨砂玻璃背景
        contentHost = GlassWindowBackdrop.install(on: window)
        buildUI()
        if let content = contentHost {
            content.layoutSubtreeIfNeeded()
            let stackHeight = settingsStack?.fittingSize.height ?? content.fittingSize.height
            let height = max(360, ceil(stackHeight + 50 + 20))
            window.setContentSize(NSSize(width: 560, height: height))
        }
        window.center()
    }

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        return field
    }

    private func hairline() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        return line
    }

    private func makeRow(_ item: PermissionItem, tagIndex: Int) -> NSStackView {
        let title = label(item.title, size: 13, weight: .semibold)
        let badge = label(item.tag, size: 10, weight: .medium, color: .secondaryLabelColor)
        let titleRow = NSStackView(views: [title, badge])
        titleRow.orientation = .horizontal
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 6

        let detail = label(item.detail, size: 11, color: .secondaryLabelColor)
        detail.widthAnchor.constraint(lessThanOrEqualToConstant: 380).isActive = true

        let textBlock = NSStackView(views: [titleRow, detail])
        textBlock.orientation = .vertical
        textBlock.alignment = .leading
        textBlock.spacing = 3
        textBlock.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let button = NSButton(title: "打开设置", target: self, action: #selector(openPane(_:)))
        button.bezelStyle = .rounded
        button.controlSize = .small
        GlassButtonStyle.apply(to: button)
        button.tag = tagIndex
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [textBlock, button])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.distribution = .fill
        return row
    }

    private func makeCard(_ rows: [NSView]) -> GlassPanel {
        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 12
        rows.forEach { inner.addArrangedSubview($0) }
        rows.forEach { $0.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true }

        let card = GlassPanel(cornerStyle: .fixed(GlassMetrics.cornerRadius),
                              padding: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16),
                              glassStyle: .regular,
                              fillColor: .controlBackgroundColor,
                              borderColor: .separatorColor)
        card.setContent(inner)
        return card
    }

    /// 设置卡片里的一行：左侧固定宽度标题 + 右侧控件
    private func makeSettingRow(_ title: String, _ views: [NSView]) -> NSStackView {
        let titleLabel = label(title, size: 12, color: .secondaryLabelColor)
        titleLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.distribution = .fill
        row.addArrangedSubview(titleLabel)
        views.forEach { row.addArrangedSubview($0) }
        return row
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        label(text, size: 12, weight: .semibold, color: .secondaryLabelColor)
    }

    private func buildUI() {
        guard let content = contentHost else { return }

        let iconView = NSImageView()
        iconView.image = UIAppIcon.uiImage(pointSize: 40)
            ?? NSImage(systemSymbolName: "doc.text.viewfinder", accessibilityDescription: nil)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.widthAnchor.constraint(equalToConstant: 40).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 40).isActive = true

        let subtitle = label("扫描件整理与命名、系统权限；设置修改后立即生效。",
                             size: 11, color: .secondaryLabelColor)
        subtitle.widthAnchor.constraint(lessThanOrEqualToConstant: 460).isActive = true

        // 版本号：直接读 App 包内 Info.plist，随打包版本自动更新，避免两处手写不同步
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? version
        let versionText = build == version ? "版本 v\(version)" : "版本 v\(version)（Build \(build)）"
        let versionLabel = label(versionText, size: 11, weight: .medium, color: .secondaryLabelColor)
        versionLabel.setAccessibilityLabel("应用\(versionText)")
        let titleRow = NSStackView(views: [label("设置", size: 20, weight: .bold), versionLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 8

        let titleBlock = NSStackView(views: [titleRow, subtitle])
        titleBlock.orientation = .vertical
        titleBlock.alignment = .leading
        titleBlock.spacing = 3

        let header = NSStackView(views: [iconView, titleBlock])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12

        // MARK: 保存与命名
        organizePopup.removeAllItems()
        organizePopup.addItems(withTitles: OutputOrganizeMode.allCases.map { $0.title })
        if let index = OutputOrganizeMode.allCases.firstIndex(of: outputSettings.mode) {
            organizePopup.selectItem(at: index)
        }
        organizePopup.font = NSFont.systemFont(ofSize: 12)
        organizePopup.controlSize = .small
        organizePopup.target = self
        organizePopup.action = #selector(organizeChanged)

        for field in [projectField, templateField] {
            field.font = NSFont.systemFont(ofSize: 12)
            field.controlSize = .small
            field.isEditable = true
            field.isSelectable = true
            field.isBezeled = true
            field.bezelStyle = .roundedBezel
            field.lineBreakMode = .byTruncatingTail
            field.cell?.usesSingleLineMode = true
            field.delegate = self
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        projectField.placeholderString = "如：合同 / 客户A"
        projectField.stringValue = outputSettings.projectName
        updateProjectFieldEnabled()

        namingPopup.removeAllItems()
        namingPopup.addItems(withTitles: OutputSettings.presets.map { $0.title } + [OutputSettings.customNamingTitle])
        let initialTemplate = outputSettings.effectiveTemplate
        if let index = OutputSettings.presets.firstIndex(where: {
            $0.template.lowercased() == initialTemplate.lowercased()
        }) {
            namingPopup.selectItem(at: index)
        } else {
            namingPopup.selectItem(at: OutputSettings.presets.count)
            customTemplateText = initialTemplate
        }
        namingPopup.font = NSFont.systemFont(ofSize: 12)
        namingPopup.controlSize = .small
        namingPopup.target = self
        namingPopup.action = #selector(namingChanged)

        templateField.placeholderString = OutputSettings.defaultTemplate
        templateField.stringValue = initialTemplate

        outputHelp.font = NSFont.systemFont(ofSize: 11)
        outputHelp.textColor = .secondaryLabelColor
        outputHelp.lineBreakMode = .byWordWrapping
        outputHelp.maximumNumberOfLines = 0
        outputHelp.cell?.wraps = true
        outputHelp.cell?.isScrollable = false
        outputHelp.preferredMaxLayoutWidth = 448
        outputHelp.stringValue = OutputSettings.placeholderHelp

        outputPreview.font = NSFont.systemFont(ofSize: 11)
        outputPreview.textColor = .secondaryLabelColor
        outputPreview.lineBreakMode = .byWordWrapping
        outputPreview.maximumNumberOfLines = 0
        outputPreview.cell?.wraps = true
        outputPreview.cell?.isScrollable = false
        outputPreview.preferredMaxLayoutWidth = 448

        let templateRow = makeSettingRow("模板", [templateField])
        customTemplateRow = templateRow
        let organizationCard = makeCard([
            makeSettingRow("整理", [organizePopup]),
            makeSettingRow("项目", [projectField]),
            makeSettingRow("命名", [namingPopup]),
            templateRow,
            outputHelp,
            outputPreview,
        ])
        updateCustomNamingVisibility()
        updateOutputPreview()

        // MARK: 系统权限
        var cardRows: [NSView] = []
        for (index, item) in items.enumerated() {
            if index > 0 { cardRows.append(hairline()) }
            cardRows.append(makeRow(item, tagIndex: index))
        }
        let permissionCard = makeCard(cardRows)

        let note = label("说明：修改权限后部分项目需重新启动应用才会生效。权限入口由 macOS 系统设置管理。",
                         size: 11, color: .tertiaryLabelColor)
        note.preferredMaxLayoutWidth = 400
        note.widthAnchor.constraint(lessThanOrEqualToConstant: 400).isActive = true

        let doneButton = NSButton(title: "完成", target: self, action: #selector(closeWindow))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        // macOS 26+：系统原生液态玻璃强调色按钮；回退路径保持 .rounded
        GlassButtonStyle.apply(to: doneButton, prominent: true)
        doneButton.setContentHuggingPriority(.required, for: .horizontal)
        let footer = NSStackView(views: [note, doneButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 12
        footer.distribution = .fill

        let namingTitle = sectionTitle("保存与命名")
        let permissionTitle = sectionTitle("系统权限")
        let stack = NSStackView(views: [header, namingTitle, organizationCard, permissionTitle, permissionCard, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        settingsStack = stack
        stack.setCustomSpacing(6, after: namingTitle)
        stack.setCustomSpacing(6, after: permissionTitle)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            // 顶部留出交通灯（红黄绿按钮）区域：标题栏透明后内容会延伸到窗口顶部
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 50),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        for item in [header, organizationCard, permissionCard, footer] {
            item.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    // MARK: 保存与命名设置交互

    private var selectedOrganizeMode: OutputOrganizeMode {
        let index = organizePopup.indexOfSelectedItem
        let all = OutputOrganizeMode.allCases
        return all[max(0, min(all.count - 1, index))]
    }

    /// 当前选中的命名预设；nil 表示选中了「自定义…」
    private var selectedNamingPreset: OutputSettings.NamingPreset? {
        let index = namingPopup.indexOfSelectedItem
        guard index >= 0, index < OutputSettings.presets.count else { return nil }
        return OutputSettings.presets[index]
    }

    private var isCustomNamingSelected: Bool { selectedNamingPreset == nil }

    /// 当前生效的命名模板：预设用预设模板，自定义用文本框内容
    private var currentTemplate: String {
        selectedNamingPreset?.template ?? templateField.stringValue
    }

    /// 把当前控件值写入设置并保存（自检演示模式不写用户配置）
    private func persistOutputSettings() {
        outputSettings.mode = selectedOrganizeMode
        outputSettings.projectName = projectField.stringValue
        outputSettings.template = currentTemplate
        if !isDemoSettings {
            outputSettings.save()
        }
    }

    private func updateOutputPreview() {
        var preview = OutputSettings(mode: selectedOrganizeMode,
                                     projectName: projectField.stringValue,
                                     template: currentTemplate)
        preview.template = preview.effectiveTemplate
        let lines = OutputSettings.previewLines(
            for: preview,
            sequence: preview.usesSequenceToken ? OutputSettings.nextSequence(for: Date()) : 1)
        var text = "效果示例：\n文件夹：\(lines.folder)\n文件名：\(lines.fileName)"
        if preview.mode == .project && preview.sanitizedProject.isEmpty {
            text += "\n（未填写项目名称时保存到原路径，不新建项目文件夹）"
        }
        if preview.effectiveTemplate.range(of: "{project}", options: .caseInsensitive) != nil,
           preview.mode != .project {
            text += "\n（当前整理方式不是按项目名称，项目名前缀不会生效）"
        }
        outputPreview.stringValue = text
    }

    private func updateProjectFieldEnabled() {
        let enabled = selectedOrganizeMode == .project
        projectField.isEnabled = enabled
        projectField.alphaValue = enabled ? 1.0 : 0.55
    }

    /// 自定义模板行与占位符说明只在选「自定义…」时显示
    private func updateCustomNamingVisibility() {
        let custom = isCustomNamingSelected
        customTemplateRow?.isHidden = !custom
        outputHelp.isHidden = !custom
    }

    /// 根据主堆栈需要的高度调整窗口（展开 / 收起自定义模板行时），保持窗口顶部位置不动
    private func updateWindowHeight() {
        guard let content = contentHost, let window = window else { return }
        settingsStack?.layoutSubtreeIfNeeded()
        content.layoutSubtreeIfNeeded()
        let stackHeight = settingsStack?.fittingSize.height ?? content.fittingSize.height
        let height = max(360, ceil(stackHeight + 50 + 20))
        guard abs(window.frame.height - height) > 0.5 else { return }
        let top = window.frame.maxY
        window.setContentSize(NSSize(width: 560, height: height))
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: top - window.frame.height))
    }

    @objc private func organizeChanged() {
        updateProjectFieldEnabled()
        persistOutputSettings()
        updateOutputPreview()
    }

    @objc private func namingChanged() {
        if let preset = selectedNamingPreset {
            // 切到预设：模板框同步显示预设模板（不覆盖缓存的自定义内容）
            templateField.stringValue = preset.template
        } else {
            // 切到自定义：优先恢复上次自定义的模板
            if let cached = customTemplateText {
                templateField.stringValue = cached
            } else if templateField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                templateField.stringValue = OutputSettings.defaultTemplate
                customTemplateText = templateField.stringValue
            }
        }
        updateCustomNamingVisibility()
        persistOutputSettings()
        updateOutputPreview()
        updateWindowHeight()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === projectField || field === templateField else { return }
        if field === templateField {
            customTemplateText = templateField.stringValue
        }
        persistOutputSettings()
        updateOutputPreview()
    }

    @objc private func openPane(_ sender: NSButton) {
        let index = max(0, min(items.count - 1, sender.tag))
        let pane = items[index].pane
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"),
           NSWorkspace.shared.open(url) {
            return
        }
        if let fallback = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(fallback)
        }
    }

    @objc private func closeWindow() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

// MARK: - 隐藏自检入口

// ECHO扫描 --discover：列出局域网发现的扫描仪
if CommandLine.arguments.contains("--discover") {
    Task {
        let devices = await ScannerDiscovery.discover()
        if devices.isEmpty { print("NO_DEVICES") }
        for device in devices {
            print("DEVICE \(device.name) | \(device.host) | escl=\(device.esclPort.map(String.init) ?? "-") wsd=\(device.wsdPort.map(String.init) ?? "-")")
        }
        exit(0)
    }
    dispatchMain()
}

// ECHO扫描 --test-warm [host] [输出目录]：验证预热任务（后台预建 → 点击扫描直接取图）
if let warmIndex = CommandLine.arguments.firstIndex(of: "--test-warm") {
    let args = CommandLine.arguments
    let host = (warmIndex + 1 < args.count && !args[warmIndex + 1].hasPrefix("--")) ? args[warmIndex + 1] : "192.168.1.31"
    let outDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("echo-scan-warm")
    Task {
        guard let device = await ScannerDiscovery.probeHostname(host) else {
            print("FAIL 未发现设备：\(host)"); exit(1)
        }
        guard let service = ScannerService(device: device) else {
            print("FAIL 无可用协议"); exit(1)
        }
        let options = ScanOptions(source: "platen", color: "gray", dpi: 150, format: "pdf", outputDir: outDir,
                                  paperSize: "a4")
        do {
            // 第 1 次：走协议探测（eSCL 不可用则回退 WSD）
            let s1 = Date()
            let first = try await service.scan(options) { _ in }
            _ = try ImageFiles.commit(first)
            print("首次扫描耗时 \(String(format: "%.2f", Date().timeIntervalSince(s1)))s")
            // 后台预热，等待扫描仪恢复并预建任务
            service.warm(options)
            print("· 已触发后台预热，等待 8 秒…")
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            // 第 2 次：应命中预热任务，仅剩取图时间
            let s2 = Date()
            let pending = try await service.scan(options) { print("· \(String(format: "%.2fs", Date().timeIntervalSince(s2))) \($0)") }
            print("预热后扫描耗时 \(String(format: "%.2f", Date().timeIntervalSince(s2)))s")
            if pending.skippedBlack > 0 { print("· 未扫到内容（全黑无效帧）：第 \(pending.blackPages.map(String.init).joined(separator: "、")) 页") }
            let files = try ImageFiles.commit(pending)
            files.forEach { print("OK \($0.path)") }
            service.shutdown()
            exit(0)
        } catch {
            print("FAIL \(error.localizedDescription)")
            exit(1)
        }
    }
    dispatchMain()
}

// ECHO扫描 --test-scan [host] [输出目录] [--source adf]：开发时验证扫描引擎
if let testIndex = CommandLine.arguments.firstIndex(of: "--test-scan") {
    let args = CommandLine.arguments
    let host = (testIndex + 1 < args.count && !args[testIndex + 1].hasPrefix("--")) ? args[testIndex + 1] : "192.168.1.31"
    let outDir = (testIndex + 2 < args.count && !args[testIndex + 2].hasPrefix("--"))
        ? URL(fileURLWithPath: args[testIndex + 2])
        : URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("echo-scan-selftest")
    var source = "platen"
    if let sIndex = args.firstIndex(of: "--source"), sIndex + 1 < args.count {
        source = args[sIndex + 1]
    }
    var paper = "a4"
    if let pIndex = args.firstIndex(of: "--paper"), pIndex + 1 < args.count {
        paper = PaperSize.resolve(args[pIndex + 1]).id
    }
    var color = "gray"
    if let cIndex = args.firstIndex(of: "--color"), cIndex + 1 < args.count {
        color = args[cIndex + 1]
    }
    var dpi = 150
    if let dIndex = args.firstIndex(of: "--dpi"), dIndex + 1 < args.count, let value = Int(args[dIndex + 1]) {
        dpi = value
    }
    var format = "pdf"
    if let fIndex = args.firstIndex(of: "--format"), fIndex + 1 < args.count {
        format = args[fIndex + 1]
    }
    Task {
        guard let device = await ScannerDiscovery.probeHostname(host) else {
            print("FAIL 未发现设备：\(host)")
            exit(1)
        }
        print("· 设备：\(device.name) [\(device.summary)]")
        guard let service = ScannerService(device: device) else {
            print("FAIL 设备没有可用的扫描协议")
            exit(1)
        }
        let options = ScanOptions(source: source, color: color, dpi: dpi, format: format, outputDir: outDir,
                                  paperSize: paper)
        do {
            let pending = try await service.scan(options) { print("· \($0)") }
            if pending.skippedBlack > 0 { print("· 未扫到内容（全黑无效帧）：第 \(pending.blackPages.map(String.init).joined(separator: "、")) 页") }
            let files = try ImageFiles.commit(pending)
            files.forEach { print("OK \($0.path)") }
            exit(0)
        } catch {
            print("FAIL \(error.localizedDescription)")
            exit(1)
        }
    }
    dispatchMain()
}

// ECHO扫描 --test-merge：开发自检，验证补扫结果按原稿位置并回本批
if CommandLine.arguments.contains("--test-merge") {
    func makeScan(goods: [Int], black: [Int], total: Int) -> PendingScan {
        let pages = goods.map { StagedPage(number: $0, url: URL(fileURLWithPath: "/tmp/echo-scan-stub-\($0).jpg")) }
        return PendingScan(pages: pages, blackPages: black, totalPages: total, dpi: 300, format: "jpg",
                           outputDir: URL(fileURLWithPath: NSTemporaryDirectory()), source: "adf", stageDirs: [])
    }
    func check(_ name: String, _ merged: PendingScan, _ numbers: [Int], _ black: [Int], _ total: Int) -> Bool {
        let ok = merged.pageNumbers == numbers && merged.blackPages == black && merged.totalPages == total
            && merged.pages.count == numbers.count
        print("\(ok ? "PASS" : "FAIL") \(name): pages=\(merged.pageNumbers) black=\(merged.blackPages) total=\(merged.totalPages)")
        return ok
    }
    var allOK = true
    // 原稿 3 页：第 1 页有效，第 2、3 页纯黑；补扫 2 页都正常 → 填回 2、3
    allOK = check("补扫 2 页均正常", makeScan(goods: [1], black: [2, 3], total: 3).mergingRescan(makeScan(goods: [1, 2], black: [], total: 2)),
                  [1, 2, 3], [], 3) && allOK
    // 补扫 2 页：第 1 页正常、第 2 页仍纯黑 → 第 2 页填回，第 3 页仍待补扫
    allOK = check("补扫第 2 页仍黑", makeScan(goods: [1], black: [2, 3], total: 3).mergingRescan(makeScan(goods: [1], black: [2], total: 2)),
                  [1, 2], [3], 3) && allOK
    // 补扫 3 页都正常（多放了一页）→ 第 2、3 页填回，多的一页顺延为第 4 页
    allOK = check("补扫多一页顺延", makeScan(goods: [1], black: [2, 3], total: 3).mergingRescan(makeScan(goods: [1, 2, 3], black: [], total: 3)),
                  [1, 2, 3, 4], [], 4) && allOK
    // 补扫只放了 1 页且正常 → 第 2 页填回，第 3 页仍待补扫
    allOK = check("补扫只补到第 2 页", makeScan(goods: [1], black: [2, 3], total: 3).mergingRescan(makeScan(goods: [1], black: [], total: 1)),
                  [1, 2], [3], 3) && allOK
    // 原稿 7 页、黑页 2、3；补扫 2 页均黑 → 仍缺 2、3
    allOK = check("补扫仍全黑", makeScan(goods: [1, 4, 5, 6, 7], black: [2, 3], total: 7).mergingRescan(makeScan(goods: [], black: [1, 2], total: 2)),
                  [1, 4, 5, 6, 7], [2, 3], 7) && allOK
    // 原稿 7 页、黑页 2、3；补扫 2 页都正常 → 插回 2、3，顺序为 1..7
    allOK = check("七页中补回 2、3", makeScan(goods: [1, 4, 5, 6, 7], black: [2, 3], total: 7).mergingRescan(makeScan(goods: [1, 2], black: [], total: 2)),
                  [1, 2, 3, 4, 5, 6, 7], [], 7) && allOK
    exit(allOK ? 0 : 1)
}

// ECHO扫描 --test-naming：开发自检，验证保存整理（按日期 / 项目）与自定义命名规则
if CommandLine.arguments.contains("--test-naming") {
    var failures = 0
    func check(_ name: String, _ actual: String, _ expected: String) {
        let ok = actual == expected
        if !ok { failures += 1 }
        print("\(ok ? "PASS" : "FAIL") \(name): \(actual)\(ok ? "" : " ≠ 期望 \(expected)")")
    }
    var comps = DateComponents()
    comps.year = 2026; comps.month = 12; comps.day = 31; comps.hour = 9; comps.minute = 38; comps.second = 5
    let date = Calendar.current.date(from: comps) ?? Date()
    let ctx = NamingContext(date: date, dpi: 300, color: "gray", source: "adf", pages: 3)
    let root = URL(fileURLWithPath: "/tmp/root")

    let def = OutputSettings()
    check("默认模板 PDF", def.baseNames(format: "pdf", context: ctx).joined(), "scan-2026-12-31-093805")
    check("默认不建子文件夹", def.destination(for: root, date: date).path, "/tmp/root")

    let dateSettings = OutputSettings(mode: .date, projectName: "", template: "{date}")
    check("按日期建文件夹", dateSettings.destination(for: root, date: date).path, "/tmp/root/2026-12-31")

    let projectSettings = OutputSettings(mode: .project, projectName: "客户/合同:2026",
                                         template: "{project}_{date}_{dpi}dpi_{color}_{source}")
    check("按项目建文件夹并清洗非法字符", projectSettings.destination(for: root, date: date).path, "/tmp/root/客户-合同-2026")
    check("模板占位符渲染", projectSettings.baseNames(format: "pdf", context: ctx).joined(),
          "客户-合同-2026_2026-12-31_300dpi_灰度_进稿器")

    let multi = OutputSettings(mode: .none, projectName: "", template: "{project}-{date}")
    check("空项目占位符 + 多页自动序号", multi.baseNames(format: "jpg", context: ctx).joined(separator: ","),
          "2026-12-31-1,2026-12-31-2,2026-12-31-3")

    let withPage = OutputSettings(mode: .none, projectName: "", template: "{date}_{page}of{pages}")
    check("模板含 {page} 时不重复追加序号", withPage.baseNames(format: "png", context: ctx).joined(separator: ","),
          "2026-12-31_1of3,2026-12-31_2of3,2026-12-31_3of3")

    let pdfPage = OutputSettings(mode: .none, projectName: "", template: "{date}_{page}")
    check("PDF 的 {page} 为空并清理尾部分隔符", pdfPage.baseNames(format: "pdf", context: ctx).joined(), "2026-12-31")

    let singleCtx = NamingContext(date: date, dpi: 300, color: "color", source: "platen", pages: 1)
    check("单页不追加序号", multi.baseNames(format: "jpg", context: singleCtx).joined(), "2026-12-31")

    let emptyTemplate = OutputSettings(mode: .none, projectName: "", template: "   ")
    check("空模板回落默认", emptyTemplate.baseNames(format: "pdf", context: ctx).joined(), "scan-2026-12-31-093805")

    let emptyProject = OutputSettings(mode: .project, projectName: "  /  ", template: "{project}_{date}")
    check("项目名为空回退原路径", emptyProject.destination(for: root, date: date).path, "/tmp/root")
    check("项目名为空时模板清理", emptyProject.baseNames(format: "pdf", context: ctx).joined(), "2026-12-31")

    let preview = OutputSettings.previewLines(for: OutputSettings(mode: .date, projectName: "", template: "scan-{date}-{time}"), now: date)
    check("预览文件夹", preview.folder, "~/Documents/2026-12-31/")
    check("预览文件名", preview.fileName, "scan-2026-12-31-093805.pdf")

    // 命名预设（设置窗口选框）
    check("默认模板匹配预设", OutputSettings.matchingPreset(template: OutputSettings.defaultTemplate)?.title ?? "nil",
          "扫描件 + 日期 + 时间")
    check("非预设模板归为自定义", OutputSettings.matchingPreset(template: "{project}_x") == nil ? "custom" : "preset", "custom")
    let projectTimePreset = OutputSettings.presets.first { $0.title == "项目名 + 日期 + 时间" }?.template ?? ""
    check("项目名预设渲染", projectTimePreset
            .replacingOccurrences(of: "{project}", with: "客户合同")
            .replacingOccurrences(of: "{date}", with: "2026-12-31")
            .replacingOccurrences(of: "{time}", with: "093805"),
          "客户合同-2026-12-31-093805")
    check("连续编号模板匹配预设", OutputSettings.matchingPreset(template: "scan-{date}-{seq}")?.title ?? "nil",
          "扫描件 + 日期 + 连续编号")

    // {seq}：当天连续编号（001 起、三位补零、多页依次递增、不追加 -1）
    let seqSettings = OutputSettings(mode: .none, projectName: "", template: "scan-{date}-{seq}")
    var seqCtx = ctx
    seqCtx.sequence = 7
    check("{seq} 三位补零（PDF）", seqSettings.baseNames(format: "pdf", context: seqCtx).joined(),
          "scan-2026-12-31-007")
    check("{seq} 多页依次递增且不追加 -1", seqSettings.baseNames(format: "jpg", context: seqCtx).joined(separator: ","),
          "scan-2026-12-31-007,scan-2026-12-31-008,scan-2026-12-31-009")
    let seqPageSettings = OutputSettings(mode: .none, projectName: "", template: "{date}_{seq}-{page}")
    check("{seq} 与 {page} 同时使用", seqPageSettings.baseNames(format: "jpg", context: seqCtx).joined(separator: ","),
          "2026-12-31_007-1,2026-12-31_008-2,2026-12-31_009-3")
    let seqPreview = OutputSettings.previewLines(for: seqSettings, now: date, sequence: 12)
    check("{seq} 预览", seqPreview.fileName, "scan-2026-12-31-012.pdf")

    // 当天连续编号持久化：同一天跨批次累加、跨天重置
    let seqSuite = "echo.test.naming.sequence"
    let seqDefaults = UserDefaults(suiteName: seqSuite)!
    seqDefaults.removePersistentDomain(forName: seqSuite)
    check("空记录当天从 001 开始", String(OutputSettings.nextSequence(for: date, defaults: seqDefaults)), "1")
    OutputSettings.advanceSequence(by: 2, for: date, defaults: seqDefaults)
    check("保存 2 个文件后下一个编号", String(OutputSettings.nextSequence(for: date, defaults: seqDefaults)), "3")
    let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
    check("跨天重置为 001", String(OutputSettings.nextSequence(for: nextDay, defaults: seqDefaults)), "1")
    check("跨天不改写前一天记录", String(OutputSettings.nextSequence(for: date, defaults: seqDefaults)), "3")
    OutputSettings.advanceSequence(by: 1, for: nextDay, defaults: seqDefaults)
    check("新一天保存后为 002", String(OutputSettings.nextSequence(for: nextDay, defaults: seqDefaults)), "2")
    check("写入新一天后旧一天重新从 001 开始", String(OutputSettings.nextSequence(for: date, defaults: seqDefaults)), "1")
    let pagePreview = OutputSettings.previewLines(
        for: OutputSettings(mode: .none, projectName: "", template: "scan-{date}_{page}"), now: date)
    check("含 {page} 的模板按多页 JPEG 预览", pagePreview.fileName,
          "scan-2026-12-31_1.jpg、scan-2026-12-31_2.jpg、scan-2026-12-31_3.jpg")

    // 落盘验证：按项目建文件夹 + 模板命名 + 多页序号
    do {
        let tmpRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("echo-naming-\(UUID().uuidString)")
        let stageDir = try ImageFiles.makeStageDir()
        let space = CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw scanFail("无法创建测试位图")
        }
        cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        cg.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        cg.fill(CGRect(x: 5, y: 5, width: 20, height: 20))
        guard let image = cg.makeImage() else { throw scanFail("无法生成测试图像") }
        let page1 = try ImageFiles.stagePage(image, number: 1, in: stageDir, dpi: 150, format: "jpg", rotate180: false)
        let page2 = try ImageFiles.stagePage(image, number: 2, in: stageDir, dpi: 150, format: "jpg", rotate180: false)
        let pending = PendingScan(pages: [page1, page2], blackPages: [], totalPages: 2, dpi: 150,
                                  format: "jpg", outputDir: tmpRoot, source: "adf", stageDirs: [stageDir],
                                  color: "gray")
        let commitSettings = OutputSettings(mode: .project, projectName: "合同 2026",
                                            template: "{project}_{date}_{time}_{page}")
        let files = try ImageFiles.commit(pending, settings: commitSettings, date: date)
        check("落盘目录按项目", files.first?.deletingLastPathComponent().path ?? "",
              tmpRoot.appendingPathComponent("合同 2026").path)
        check("落盘文件名按模板（多页）", files.map { $0.lastPathComponent }.joined(separator: ","),
              "合同 2026_2026-12-31_093805_1.jpg,合同 2026_2026-12-31_093805_2.jpg")
        let exists = files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
        check("落盘文件存在", exists ? "yes" : "no", "yes")
        try? FileManager.default.removeItem(at: tmpRoot)

        // 连续编号落盘：模拟当天已编到 002（下一个 003），多页批次消耗多个编号，下一批接着编
        let tmpRoot2 = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("echo-seq-\(UUID().uuidString)")
        seqDefaults.set("2026-12-31", forKey: OutputSettings.sequenceDayKey)
        seqDefaults.set(3, forKey: OutputSettings.sequenceNextKey)
        let stageDir2 = try ImageFiles.makeStageDir()
        let q1 = try ImageFiles.stagePage(image, number: 1, in: stageDir2, dpi: 150, format: "jpg", rotate180: false)
        let q2 = try ImageFiles.stagePage(image, number: 2, in: stageDir2, dpi: 150, format: "jpg", rotate180: false)
        let pending2 = PendingScan(pages: [q1, q2], blackPages: [], totalPages: 2, dpi: 150,
                                   format: "jpg", outputDir: tmpRoot2, source: "adf", stageDirs: [stageDir2],
                                   color: "gray")
        let seqCommitSettings = OutputSettings(mode: .none, projectName: "", template: "scan-{seq}")
        let files2 = try ImageFiles.commit(pending2, settings: seqCommitSettings, date: date, defaults: seqDefaults)
        check("连续编号落盘文件名（多页）", files2.map { $0.lastPathComponent }.joined(separator: ","),
              "scan-003.jpg,scan-004.jpg")
        check("多页消耗 2 个编号", String(OutputSettings.nextSequence(for: date, defaults: seqDefaults)), "5")
        let stageDir3 = try ImageFiles.makeStageDir()
        let q3 = try ImageFiles.stagePage(image, number: 1, in: stageDir3, dpi: 150, format: "jpg", rotate180: false)
        let pending3 = PendingScan(pages: [q3], blackPages: [], totalPages: 1, dpi: 150,
                                   format: "jpg", outputDir: tmpRoot2, source: "adf", stageDirs: [stageDir3],
                                   color: "gray")
        let files3 = try ImageFiles.commit(pending3, settings: seqCommitSettings, date: date, defaults: seqDefaults)
        check("下一批接着编号（不按批次重置）", files3.map { $0.lastPathComponent }.joined(), "scan-005.jpg")
        check("下一批后下一个编号", String(OutputSettings.nextSequence(for: date, defaults: seqDefaults)), "6")
        try? FileManager.default.removeItem(at: tmpRoot2)
    } catch {
        failures += 1
        print("FAIL 落盘测试异常：\(error.localizedDescription)")
    }
    seqDefaults.removePersistentDomain(forName: seqSuite)
    print(failures == 0 ? "ALL PASS" : "FAILURES: \(failures)")
    exit(failures == 0 ? 0 : 1)
}

// ECHO扫描 --test-manual <地址…>：开发自检，验证手动输入地址的解析与探测（支持 host、host:port、https://…）
if let manualIndex = CommandLine.arguments.firstIndex(of: "--test-manual") {
    let inputs = Array(CommandLine.arguments.dropFirst(manualIndex + 1))
    if inputs.isEmpty {
        print("USAGE: --test-manual <address>…")
        exit(2)
    }
    Task {
        var failures = 0
        for raw in inputs {
            if let parsed = ScannerDiscovery.parseManualAddress(raw) {
                print("PARSE \(raw) → host=\(parsed.host) port=\(parsed.port.map(String.init) ?? "-") tls=\(parsed.tls)")
            } else {
                print("PARSE \(raw) → invalid")
                failures += 1
            }
            if let device = await ScannerDiscovery.probeHostname(raw) {
                print("DEVICE \(raw) → \(device.name) | \(device.host) | escl=\(device.esclPort.map(String.init) ?? "-") wsd=\(device.wsdPort.map(String.init) ?? "-")")
            } else {
                print("NODEVICE \(raw)")
                failures += 1
            }
        }
        exit(failures == 0 ? 0 : 1)
    }
    dispatchMain()
}

// ECHO扫描 --test-black <图片…>：开发自检，逐张打印全黑页判定结果（BLACK / PAGE）
if let blackIndex = CommandLine.arguments.firstIndex(of: "--test-black") {
    let paths = CommandLine.arguments.dropFirst(blackIndex + 1)
    if paths.isEmpty {
        print("USAGE: --test-black <image>…")
        exit(2)
    }
    for path in paths {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let image = ImageFiles.decode(data) else {
            print("FAIL 无法解码：\(path)")
            continue
        }
        print("\(ImageFiles.isAllBlack(image) ? "BLACK" : "PAGE") \(path)")
    }
    exit(0)
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()

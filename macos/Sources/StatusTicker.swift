import AppKit
import QuartzCore

/// 主窗口底部的状态长条：
/// - 透明玻璃长条（与卡片 / 分段控制器同一种玻璃材质与 8pt 圆角）；
/// - 文字水平居中、垂直居中；
/// - 所有文字切换统一用同一种纵向滚动动画：从下往上滚动（旧文字上移退出、新文字从下方进入）；
/// - 空闲时把最近几条稳定状态与提示分段循环滚动播放（扫描进行中暂停回放，只随进度滚动）。
final class StatusTickerView: NSView {

    struct Item: Equatable {
        let text: String
        let color: NSColor
    }

    static let barHeight: CGFloat = 23

    private let panel: GlassPanel
    private let clipView = StatusTickerClipView()
    private var frontLabel = StatusTickerLabel()
    private var backLabel = StatusTickerLabel()

    /// 当前逻辑上应显示的状态（动画结束后的目标）
    private var currentItem: Item
    /// 最近几条稳定状态（不含「正在…」这类过程文案），用于空闲回放
    private var entries: [Item] = []
    /// 提示文本（原底部提示行移入长条）：按当前宽度切成若干段，作为普通条目参与空闲轮播，
    /// 上下滚动把一行显示不完的内容播完
    private var hintText = ""
    private var hintColor: NSColor = .tertiaryLabelColor
    private var hintItems: [Item] = []
    private var hintSplitWidth: CGFloat = -1
    private var playbackTimer: Timer?
    private var generation = 0
    private var isAnimating = false

    private let playbackInterval: TimeInterval = 3.8
    private let animationDuration: TimeInterval = 0.36
    private let maxPlaybackEntries = 6

    /// 空闲时是否播放历史状态（扫描过程中由主窗口暂停）
    var playbackEnabled = true {
        didSet {
            guard oldValue != playbackEnabled else { return }
            if playbackEnabled { schedulePlayback() } else { stopPlayback() }
        }
    }

    var currentText: String { currentItem.text }

    override init(frame frameRect: NSRect) {
        let initial = Item(text: "准备就绪", color: .secondaryLabelColor)
        currentItem = initial
        panel = GlassPanel(cornerStyle: .fixed(GlassMetrics.cornerRadius),
                           padding: NSEdgeInsets(),
                           glassStyle: .clear,
                           fillColor: NSColor.controlBackgroundColor.withAlphaComponent(0.26),
                           borderColor: NSColor.separatorColor.withAlphaComponent(0.50),
                           legacyCornerRadius: GlassMetrics.cornerRadius)
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        clipView.owner = self
        clipView.wantsLayer = true
        clipView.layer?.masksToBounds = true
        clipView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentHost.addSubview(clipView)
        NSLayoutConstraint.activate([
            clipView.leadingAnchor.constraint(equalTo: panel.contentHost.leadingAnchor),
            clipView.trailingAnchor.constraint(equalTo: panel.contentHost.trailingAnchor),
            clipView.topAnchor.constraint(equalTo: panel.contentHost.topAnchor),
            clipView.bottomAnchor.constraint(equalTo: panel.contentHost.bottomAnchor),
        ])

        frontLabel.stringValue = initial.text
        frontLabel.textColor = initial.color
        backLabel.isHidden = true
        clipView.addSubview(frontLabel)
        clipView.addSubview(backLabel)

        entries = [initial]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        playbackTimer?.invalidate()
    }

    /// 裁切区域尺寸确定 / 变化时（布局完成后）把文字重新居中；
    /// 初始化阶段 `clipView` 的 bounds 还是 0，不能在自己的 `layout()` 里直接取用。
    func clipDidLayout() {
        if abs(clipView.bounds.width - hintSplitWidth) > 0.5 {
            let wasShowingHint = hintItems.contains { $0.text == currentItem.text }
            rebuildHintItems()
            if wasShowingHint, !hintItems.contains(where: { $0.text == currentItem.text }) {
                let fallback = entries.last ?? Item(text: "准备就绪", color: .secondaryLabelColor)
                currentItem = fallback
                snap(to: fallback)
            }
            schedulePlayback()
        }
        guard !isAnimating else { return }
        let frame = centeredFrame()
        frontLabel.frame = frame
        backLabel.frame = frame
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopPlayback()
        } else {
            schedulePlayback()
            needsLayout = true
            DispatchQueue.main.async { [weak self] in self?.clipDidLayout() }
        }
    }

    // MARK: 状态更新

    /// 更新状态文字。`animated` 为真时纵向滚动切换（不支持/无窗口/减弱动态效果时直接替换）。
    func setStatus(_ text: String, color: NSColor = .secondaryLabelColor, animated: Bool = true) {
        let item = Item(text: text, color: color)
        if item.text == currentItem.text {
            currentItem = item
            if !isAnimating {
                frontLabel.textColor = color
            }
            if let index = entries.firstIndex(where: { $0.text == text }) {
                entries[index] = item
            }
            return
        }

        let previous = currentItem
        currentItem = item

        // 只把稳定状态放进回放列表；过程文案（正在…/等待确认…）只滚动显示
        let transient = text.contains("正在") || text.contains("等待确认")
        if !transient {
            entries.removeAll { $0.text == text }
            entries.append(item)
            if entries.count > maxPlaybackEntries {
                entries.removeFirst(entries.count - maxPlaybackEntries)
            }
        }

        // 若上一次滚动尚未结束，先让它立即收尾到上一个状态，再从该状态开始新的滚动
        snap(to: previous)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated, window != nil, !isHidden, !reduceMotion {
            startScroll(from: previous, to: item)
        } else {
            snap(to: item)
        }
        schedulePlayback()
    }

    /// 立即定为某个状态（无动画）
    private func snap(to item: Item) {
        generation += 1
        isAnimating = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frontLabel.layer?.removeAllAnimations()
        backLabel.layer?.removeAllAnimations()
        frontLabel.stringValue = item.text
        frontLabel.textColor = item.color
        backLabel.isHidden = true
        frontLabel.isHidden = item.text.isEmpty
        let frame = centeredFrame()
        frontLabel.frame = frame
        backLabel.frame = frame
        CATransaction.commit()
    }

    private func centeredFrame() -> NSRect {
        let bounds = clipView.bounds
        let height: CGFloat = 16
        return NSRect(x: 12, y: max(0, (bounds.height - height) / 2),
                      width: max(0, bounds.width - 24), height: height)
    }

    /// 纵向滚动切换：所有文字切换统一**从下往上**滚动（旧文字上移退出、新文字从下方进入）
    ///
    /// 直接用显式 `CABasicAnimation` 驱动两个标签的图层位置：此前用
    /// `NSAnimationContext` + `animator()` 时新文字图层曾直接跳到终点（旧文字上移、新文字瞬间到位），
    /// 观感接近“秒切”；显式动画保证两个方向都真正平滑移动。
    private func startScroll(from old: Item, to new: Item) {
        let clipBounds = clipView.bounds
        guard clipBounds.width > 1, clipBounds.height > 1,
              let frontLayer = frontLabel.layer, let backLayer = backLabel.layer else {
            snap(to: new)
            return
        }
        let frame = centeredFrame()
        let distance = clipBounds.height

        generation += 1
        let expected = generation
        isAnimating = true

        // 两个标签都先回到居中位置（关闭隐式动画，模型值立即生效）
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frontLayer.removeAllAnimations()
        backLayer.removeAllAnimations()
        frontLabel.stringValue = old.text
        frontLabel.textColor = old.color
        frontLabel.isHidden = old.text.isEmpty
        backLabel.stringValue = new.text
        backLabel.textColor = new.color
        backLabel.isHidden = new.text.isEmpty
        frontLabel.frame = frame
        backLabel.frame = frame
        CATransaction.commit()

        // 未翻转坐标系：从下往上 = 旧文字 position.y 增大（上移出框）、新文字从 position.y - distance 进入
        let center = frontLayer.position
        let upward = CGPoint(x: center.x, y: center.y + distance)
        let below = CGPoint(x: center.x, y: center.y - distance)
        let timing = CAMediaTimingFunction(name: .easeInEaseOut)
        let duration = animationDuration

        let exit = CABasicAnimation(keyPath: "position")
        exit.fromValue = NSValue(point: center)
        exit.toValue = NSValue(point: upward)
        exit.duration = duration
        exit.timingFunction = timing
        exit.fillMode = .forwards
        exit.isRemovedOnCompletion = false
        frontLayer.add(exit, forKey: "echo.scan.tickerSlide")

        let enter = CABasicAnimation(keyPath: "position")
        enter.fromValue = NSValue(point: below)
        enter.toValue = NSValue(point: center)
        enter.duration = duration
        enter.timingFunction = timing
        backLayer.add(enter, forKey: "echo.scan.tickerSlide")

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.generation == expected else { return }
            self.isAnimating = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frontLayer.removeAllAnimations()
            backLayer.removeAllAnimations()
            // 新文字落位后成为前景标签，旧文字标签隐藏
            self.frontLabel.stringValue = new.text
            self.frontLabel.textColor = new.color
            self.frontLabel.isHidden = new.text.isEmpty
            self.frontLabel.frame = frame
            self.backLabel.isHidden = true
            self.backLabel.frame = frame
            CATransaction.commit()
        }
    }

    // MARK: 提示文本（与状态共用同一个玻璃长条）

    /// 更新提示文本（由主窗口 `updateHint()` 在切换来源 / 色彩 / 分辨率 / 格式时调用）。
    /// 提示按长条可用宽度分段，作为条目加入空闲轮播；文本未显示完的字段会上下滚动继续播放。
    func setHint(_ text: String, color: NSColor) {
        guard text != hintText || color != hintColor else { return }
        let wasShowingHint = hintItems.contains { $0.text == currentItem.text }
        hintText = text
        hintColor = color
        rebuildHintItems()
        if wasShowingHint {
            if hintItems.contains(where: { $0.text == currentItem.text }) {
                // 文案未变（仅颜色变化）：直接更新当前显示的颜色
                currentItem = Item(text: currentItem.text, color: color)
                if !isAnimating { frontLabel.textColor = color }
            } else {
                // 提示文案变了：同样用从下往上滚动切到新提示的首段（无提示时回落到最新状态）
                let target = hintItems.first ?? entries.last ?? Item(text: "准备就绪", color: .secondaryLabelColor)
                transition(to: target)
            }
        }
        schedulePlayback()
    }

    /// 文案切换统一入口：从当前文案向上滚出、新文案从下方滚入（不可动画时直接替换）
    private func transition(to item: Item) {
        guard item.text != currentItem.text else {
            currentItem = item
            if !isAnimating { frontLabel.textColor = item.color }
            return
        }
        let previous = currentItem
        currentItem = item
        snap(to: previous)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if window != nil, !isHidden, !reduceMotion {
            startScroll(from: previous, to: item)
        } else {
            snap(to: item)
        }
    }

    private func rebuildHintItems() {
        hintSplitWidth = clipView.bounds.width
        let available = clipView.bounds.width - 24
        let parts = Self.splitText(hintText, width: available, font: StatusTickerLabel.tickerFont)
        hintItems = parts.filter { !$0.isEmpty }.map { Item(text: $0, color: hintColor) }
    }

    /// 空闲回放队列：最新稳定状态 → 提示各分段 → 更早的稳定状态 → 循环
    /// （提示紧跟当前状态之后，保证空闲时很快能轮到；分段逐条上下滚动把长提示播完）
    private var playlist: [Item] {
        guard !hintItems.isEmpty else { return entries }
        let earlier = Array(entries.dropLast())
        let latest = entries.last.map { [$0] } ?? []
        return earlier + latest + hintItems
    }

    /// 按可用宽度把文本切成若干段（每段都能完整显示在一行内）；优先在标点 / 空格处断开，不拆英文单词或数字
    static func splitText(_ text: String, width: CGFloat, font: NSFont) -> [String] {
        guard !text.isEmpty else { return [""] }
        guard width > 1 else { return [text] }
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        func widthOf(_ string: String) -> CGFloat {
            ceil((string as NSString).size(withAttributes: attrs).width)
        }
        let breakChars: Set<Character> = ["，", "。", "；", "：", "、", "！", "？", "…", "）", "」", "”",
                                          ",", ".", ";", ":", "!", "?", " ", "·", "/", "-", "|", ")"]
        var result: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            if widthOf(String(rest)) <= width {
                let tail = String(rest).trimmingCharacters(in: .whitespaces)
                if !tail.isEmpty { result.append(tail) }
                break
            }
            // 二分查找能放下的最大前缀字符数
            var lo = 1, hi = rest.count, best = 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                if widthOf(String(rest.prefix(mid))) <= width {
                    best = mid
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            // 在 [best/2, best] 范围内优先找断点，避免把单词 / 数字拆开
            let chars = Array(rest.prefix(best))
            var cut = best
            for i in stride(from: best - 1, through: max(0, best / 2), by: -1) {
                if breakChars.contains(chars[i]) {
                    cut = i + 1
                    break
                }
            }
            let piece = String(rest.prefix(cut)).trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { result.append(piece) }
            rest = rest.dropFirst(cut)
        }
        return result.isEmpty ? [text] : result
    }

    // MARK: 空闲回放

    private func schedulePlayback() {
        stopPlayback()
        guard playbackEnabled, playlist.count > 1, window != nil else { return }
        let timer = Timer(timeInterval: playbackInterval, repeats: true) { [weak self] _ in
            self?.advancePlayback()
        }
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        playbackTimer = timer
    }

    private func stopPlayback() {
        playbackTimer?.invalidate()
        playbackTimer = nil
    }

    private func advancePlayback() {
        let list = playlist
        guard playbackEnabled, list.count > 1, window != nil, !isAnimating else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // 以当前显示内容在队列里的位置为起点取下一项（当前不在队列里时从队尾接着走）
        let index = list.lastIndex { $0.text == currentItem.text } ?? (list.count - 1)
        let item = list[(index + 1) % list.count]
        guard item.text != currentItem.text else { return }
        let previous = currentItem
        currentItem = item
        snap(to: previous)
        startScroll(from: previous, to: item)
    }
}

/// 状态文字标签：单行居中、不拦截鼠标、可做隐式 frame 动画
private final class StatusTickerLabel: NSTextField {
    static let tickerFont = NSFont.systemFont(ofSize: 12, weight: .medium)

    init(font: NSFont = StatusTickerLabel.tickerFont) {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        alignment = .center
        lineBreakMode = .byTruncatingTail
        maximumNumberOfLines = 1
        cell?.usesSingleLineMode = true
        cell?.wraps = false
        self.font = font
        wantsLayer = true
        layer?.masksToBounds = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 状态文字的裁切容器：自身尺寸变化后通知状态条把标签重新居中
private final class StatusTickerClipView: NSView {
    weak var owner: StatusTickerView?

    override func layout() {
        super.layout()
        owner?.clipDidLayout()
    }
}



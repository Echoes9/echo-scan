import AppKit
import QuartzCore

// MARK: - 统一圆角与控件度量

/// 界面统一的圆角与控件度量：所有自绘 / 可控的圆角表面共用同一曲率半径（8pt）——
/// 卡片、主按钮、分段选择器、路径输入框、按钮内进度层裁剪全部使用 `cornerRadius`，
/// 并尽量贴近系统控件（下拉框 / 玻璃小按钮约 5–7pt）的曲率，避免各处圆角大小不一。
enum GlassMetrics {
    /// 统一圆角半径
    static let cornerRadius: CGFloat = 8
    /// 次级玻璃控件（分段选择器 / 路径输入框）高度：与系统下拉框一致（24pt）
    static let controlHeight: CGFloat = 24
    /// 次级玻璃控件（分段轨道 / 路径输入框底）半透明填充的透明度：对齐系统下拉框的磨砂观感
    static let controlFillAlpha: CGFloat = 0.10
    /// 次级玻璃控件描边透明度
    static let controlStrokeAlpha: CGFloat = 0.08
    /// 次级玻璃控件顶部光泽透明度
    static let controlGlossAlpha: CGFloat = 0.06
}

// MARK: - 磨砂强调色绘制

/// 「磨砂彩色玻璃」的统一画法：高饱和强调色半透明渐变 + 顶部白色受光 + 细白高光描边。
///
/// 为什么不再直接用 `controlAccentColor` 平涂：
/// 系统强调色本身偏灰（默认外观下 sRGB 约 152,168,217，饱和度只有 0.30），
/// 半透明平涂在深色背景上会混成灰蓝「脏」色，也看不出玻璃的通透感。
/// 这里保持色相把饱和度 / 亮度提到彩色玻璃的水平，绘制成「上亮下深」的半透明渐变，
/// 再叠顶部受光和高光描边模拟玻璃厚度；透明度留出约 40%–45%，让下层桌面 / 窗口颜色隐约透上来。
enum FrostedAccentStyle {

    /// 磨砂彩色玻璃的统一参数：分段选择器选中胶囊与「开始扫描」主按钮共用同一组数值，
    /// 保证两处的通透度、顶部受光与高光描边完全一致。
    static let frostedAccentAlpha: CGFloat = 0.40
    static let frostedGlossAlpha: CGFloat = 0.34
    static let frostedStrokeAlpha: CGFloat = 0.47

    /// 「开始扫描」主按钮的参数：与滑块同一种磨砂玻璃画法，但强调色稍加重（主操作更醒目，仍保持半透明）
    static let buttonAccentAlpha: CGFloat = 0.52
    static let buttonGlossAlpha: CGFloat = 0.37
    static let buttonStrokeAlpha: CGFloat = 0.52

    /// 半透明彩色玻璃用的高饱和强调色（保持系统强调色的色相；无彩色强调色时保持灰色仅提亮）
    static func vividAccent(for appearance: NSAppearance) -> NSColor {
        var resolved = NSColor.controlAccentColor
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.controlAccentColor
        }
        guard let base = resolved.usingColorSpace(.sRGB) else { return .systemBlue }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let opaque = NSColor(srgbRed: base.redComponent, green: base.greenComponent, blue: base.blueComponent, alpha: 1)
        opaque.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.05 {
            // 石墨 / 无彩色强调色：保持灰色，只把亮度提到玻璃高光水平
            let level = max(b, 0.92)
            return NSColor(srgbRed: level, green: level, blue: level, alpha: 1)
        }
        let vivid = NSColor(calibratedHue: h, saturation: max(s, 0.72), brightness: max(b, 0.92), alpha: 1)
        return vivid.usingColorSpace(.sRGB) ?? vivid
    }

    /// 向目标色混合（0 = 原色，1 = 目标色），结果保持 sRGB
    static func blend(_ color: NSColor, toward target: NSColor, fraction: CGFloat) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        let t = target.usingColorSpace(.sRGB) ?? target
        let f = max(0, min(1, fraction))
        return NSColor(srgbRed: c.redComponent + (t.redComponent - c.redComponent) * f,
                       green: c.greenComponent + (t.greenComponent - c.greenComponent) * f,
                       blue: c.blueComponent + (t.blueComponent - c.blueComponent) * f,
                       alpha: 1)
    }

    /// 在给定圆角路径内绘制磨砂彩色玻璃
    static func fill(path: NSBezierPath,
                     in rect: NSRect,
                     accentAlpha: CGFloat,
                     glossAlpha: CGFloat,
                     strokeAlpha: CGFloat,
                     appearance: NSAppearance) {
        let accent = vividAccent(for: appearance)
        let top = blend(accent, toward: .white, fraction: 0.34).withAlphaComponent(min(1, accentAlpha * 1.04))
        let middle = accent.withAlphaComponent(accentAlpha)
        let bottom = blend(accent, toward: .black, fraction: 0.12).withAlphaComponent(max(0, accentAlpha * 0.90))

        NSGraphicsContext.saveGraphicsState()
        path.addClip()

        // 主体：上亮下深的彩色玻璃渐变（半透明，下层颜色透上来）
        if let body = NSGradient(colors: [top, middle, bottom], atLocations: [0, 0.5, 1], colorSpace: .sRGB) {
            body.draw(in: rect, angle: -90)
        }
        // 顶部受光：上半部叠一层从亮白到透明的光泽，模拟玻璃厚度受光
        if let gloss = NSGradient(colors: [
            NSColor.white.withAlphaComponent(glossAlpha),
            NSColor.white.withAlphaComponent(glossAlpha * 0.22),
            NSColor.white.withAlphaComponent(0),
        ], atLocations: [0, 0.55, 1], colorSpace: .sRGB) {
            gloss.draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
        }
        NSGraphicsContext.restoreGraphicsState()

        // 高光描边
        if strokeAlpha > 0, let stroke = path.copy() as? NSBezierPath {
            stroke.lineWidth = 1
            NSColor.white.withAlphaComponent(strokeAlpha).setStroke()
            stroke.stroke()
        }
    }
}

// MARK: - 磨砂强调色填充视图（主按钮玻璃面）

/// 一块圆角磨砂彩色玻璃面，可带居中文字与悬停 / 按压状态。
/// 「开始扫描」按钮的可见表面：启用 / 禁用 / 悬停 / 按压都由这层绘制，
/// 下层保留系统原生玻璃按钮负责点击、键盘触发与材质底。
final class FrostedAccentView: NSView {

    var cornerRadius: CGFloat = GlassMetrics.cornerRadius { didSet { needsDisplay = true } }
    /// 主体强调色透明度：与分段选择器选中胶囊一致（`FrostedAccentStyle.frostedAccentAlpha`），
    /// 立体感由渐变 + 顶部受光 + 高光描边补足
    var accentAlpha: CGFloat = FrostedAccentStyle.frostedAccentAlpha { didSet { needsDisplay = true } }
    var glossAlpha: CGFloat = FrostedAccentStyle.frostedGlossAlpha { didSet { needsDisplay = true } }
    var strokeAlpha: CGFloat = FrostedAccentStyle.frostedStrokeAlpha { didSet { needsDisplay = true } }

    /// 悬停：略微提亮并加高光
    var isHovered: Bool = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
    /// 按压：略微加深并加强受光
    var isPressed: Bool = false { didSet { if oldValue != isPressed { needsDisplay = true } } }

    /// 可选居中文字（白色 15pt semibold）
    var title: String = "" { didSet { needsDisplay = true } }

    /// 不拦截鼠标事件：点击、悬停都落到下层按钮上
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(cornerRadius, bounds.height / 2)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)

        let alpha = max(0.18, min(0.85, accentAlpha + (isHovered ? 0.05 : 0) + (isPressed ? -0.06 : 0)))
        let gloss = glossAlpha + (isHovered ? 0.06 : 0) + (isPressed ? 0.06 : 0)
        let stroke = strokeAlpha + (isHovered ? 0.12 : 0)
        FrostedAccentStyle.fill(path: path, in: bounds,
                                accentAlpha: alpha, glossAlpha: gloss, strokeAlpha: stroke,
                                appearance: effectiveAppearance)

        guard !title.isEmpty else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let shadow = NSShadow()
        // v2.8：底色更通透后背景色更容易透上来，白色标题靠阴影保住对比度
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.34)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.96),
            .paragraphStyle: paragraph,
            .shadow: shadow,
        ]
        let text = NSAttributedString(string: title, attributes: attributes)
        let height = ceil(text.size().height)
        text.draw(in: NSRect(x: 12, y: (bounds.height - height) / 2, width: bounds.width - 24, height: height))
    }
}

// MARK: - 次级玻璃控件底板（路径输入框）

/// 「保存到」路径输入框的底板：绘制与系统下拉框（纸张 / 质量）一致的半透明磨砂玻璃填充
/// （`labelColor` 约 10% 叠在整窗磨砂上，背景颜色会透出来）、统一圆角 12、高度 24。
/// 内部放无边框的 `NSTextField`，外观与下拉框对齐，不再是一块不透明的白底。
final class FrostedControlBackgroundView: NSView {

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: GlassMetrics.cornerRadius, yRadius: GlassMetrics.cornerRadius)
        NSColor.labelColor.withAlphaComponent(GlassMetrics.controlFillAlpha).setFill()
        path.fill()

        // 顶部极轻的光泽：让半透明底更像磨砂玻璃而不是灰块
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        if let gloss = NSGradient(colors: [
            NSColor.white.withAlphaComponent(GlassMetrics.controlGlossAlpha),
            NSColor.white.withAlphaComponent(0),
        ]) {
            gloss.draw(in: NSRect(x: 0, y: bounds.midY, width: bounds.width, height: bounds.height / 2), angle: 270)
        }
        NSGraphicsContext.restoreGraphicsState()

        if GlassMetrics.controlStrokeAlpha > 0 {
            NSColor.labelColor.withAlphaComponent(GlassMetrics.controlStrokeAlpha).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}

// MARK: - 磨砂强调色分段选择器

/// 替代系统 `NSSegmentedControl` 的轻量分段选择器：
/// - 轨道为半透明玻璃灰（跟随系统浅色 / 深色调）；
/// - 选中段为「磨砂强调色」胶囊：强调色半透明填充 + 顶部光泽 + 高光描边，下层磨砂背景会透出来；
/// - 未选中段为普通文字，相邻未选中段之间保留细分隔线；
/// - 接口与 NSSegmentedControl 对齐（`selectedSegment` / `target` / `action` / `isEnabled`），
///   点击或按住拖动即切换并触发 action。
final class FrostedSegmentedControl: NSControl {

    // MARK: 配置

    private let titles: [String]

    /// 分段圆角：与全局统一曲率一致（24pt 高度下即胶囊形，与系统玻璃小按钮同曲率）
    private static var cornerRadius: CGFloat { GlassMetrics.cornerRadius }

    /// 选中段强调色透明度：与「开始扫描」主按钮共用同一组磨砂参数（通透磨砂 + 立体观感）
    private let accentAlpha: CGFloat = FrostedAccentStyle.frostedAccentAlpha
    private let glossAlpha: CGFloat = FrostedAccentStyle.frostedGlossAlpha
    private let strokeAlpha: CGFloat = FrostedAccentStyle.frostedStrokeAlpha

    // MARK: 胶囊动效参数

    /// 点击切换：选中胶囊滑到新段的时长（秒）
    private static let slideDuration: CFTimeInterval = 0.28
    /// 拖动松手后吸附到当前选中段的时长（秒）
    private static let snapDuration: CFTimeInterval = 0.22
    /// 滑动曲线的过冲系数（easeOutBack 的 c1）：越大到位时的回弹越明显
    private static let slideOvershoot: CGFloat = 1.2
    /// 松手吸附的过冲系数：比点击切换更收敛
    private static let snapOvershoot: CGFloat = 0.55
    /// 滑动过程中胶囊沿运动方向的最大拉长比例（相对段宽）：模拟液态玻璃被带动的拉伸
    private static let maxStretchRatio: CGFloat = 0.15
    /// 拖动时「段 / 秒」到拉伸量的换算系数（约 16 段/秒即达到最大拉伸）
    private static let dragStretchGain: CGFloat = 0.06
    /// 指针停住后拉伸自然回落的时间常数（秒）
    private static let dragStretchRelax: CFTimeInterval = 0.09
    /// 动画帧间隔（约 60fps）
    private static let frameInterval: CFTimeInterval = 1.0 / 60.0

    // MARK: 状态

    /// 当前选中段（越界时夹到合法范围）
    var selectedSegment: Int = 0 {
        didSet {
            let clamped = max(0, min(titles.count - 1, selectedSegment))
            if clamped != selectedSegment {
                selectedSegment = clamped
                return
            }
            guard selectedSegment != oldValue else { return }
            if isDragging {
                // 拖动中由拖动逻辑直接驱动胶囊位置，这里只重绘
                needsDisplay = true
                return
            }
            // 运行期切换：胶囊从当前位置滑到新的选中段
            animatePill(to: CGFloat(selectedSegment),
                        duration: Self.slideDuration,
                        overshoot: Self.slideOvershoot)
        }
    }

    /// 胶囊中心位置（以「段索引」为单位，可为小数：0 = 第 0 段中心，0.5 = 第 0/1 段交界）
    private var pillPosition: CGFloat = 0

    /// 胶囊拉伸量（0...1，实际像素 = 段宽 × maxStretchRatio × 该值）
    private var pillStretch: CGFloat = 0

    /// 滑动动画状态
    private var motionTimer: Timer?
    /// macOS 14+ 的垂直同步帧回调（优先于 Timer：与屏幕刷新同步，动画更顺滑）
    private var frameLinkStorage: AnyObject?
    private var isTransitioning: Bool = false
    private var transitionStart: CFTimeInterval = 0
    private var transitionFrom: CGFloat = 0
    private var transitionTo: CGFloat = 0
    private var transitionDuration: CFTimeInterval = 0
    private var transitionOvershoot: CGFloat = 0

    /// 按住拖动状态
    private var isDragging: Bool = false
    private var lastDragTime: CFTimeInterval = 0
    private var lastDragX: CGFloat = 0
    private var dragStretchTarget: CGFloat = 0

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1.0 : 0.5
        }
    }

    // MARK: 初始化

    init(items: [String]) {
        titles = items
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        fatalError("FrostedSegmentedControl 仅通过代码创建")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: GlassMetrics.controlHeight)
    }

    // MARK: 几何

    private var segmentWidth: CGFloat {
        guard !titles.isEmpty else { return 0 }
        return bounds.width / CGFloat(titles.count)
    }

    private func segmentRect(_ index: Int) -> NSRect {
        NSRect(x: CGFloat(index) * segmentWidth, y: 0, width: segmentWidth, height: bounds.height)
    }

    private func segmentIndex(at point: NSPoint) -> Int? {
        let width = segmentWidth
        guard width > 0, point.x >= 0, point.x < bounds.width, point.y >= 0, point.y <= bounds.height else { return nil }
        let index = Int(point.x / width)
        return max(0, min(titles.count - 1, index))
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        guard !titles.isEmpty, bounds.width > 1, bounds.height > 1 else { return }

        let width = segmentWidth

        // 轨道：半透明灰（浅色下略压暗、深色下略提亮），透出下层磨砂玻璃；与下拉框 / 路径框同一种材质
        let trackPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                     xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        NSColor.labelColor.withAlphaComponent(GlassMetrics.controlFillAlpha).setFill()
        trackPath.fill()
        if GlassMetrics.controlStrokeAlpha > 0 {
            NSColor.labelColor.withAlphaComponent(GlassMetrics.controlStrokeAlpha).setStroke()
            trackPath.lineWidth = 1
            trackPath.stroke()
        }

        // 选中胶囊的几何：中心由动画状态决定（可为小数，滑动中处于两段之间），
        // 滑动时沿运动方向拉长、到位后恢复原宽，两端夹取在轨道内不溢出。
        let stretch = width * Self.maxStretchRatio * max(0, min(1, pillStretch))
        let pillWidth = min(bounds.width, max(0, width + stretch))
        let desiredX = (pillPosition + 0.5) * width - pillWidth / 2
        let pillMinX = max(0, min(bounds.width - pillWidth, desiredX))
        let pillRect = NSRect(x: pillMinX, y: 0, width: pillWidth, height: bounds.height)
        let pillMaxX = pillRect.maxX

        // 相邻未选中段之间的细分隔线（被胶囊压住的那条自动让位）
        for index in 1..<titles.count {
            let x = (CGFloat(index) * width).rounded() + 0.5
            if x >= pillMinX - 1, x <= pillMaxX + 1 { continue }
            let separator = NSBezierPath()
            separator.move(to: NSPoint(x: x, y: 6))
            separator.line(to: NSPoint(x: x, y: bounds.height - 6))
            separator.lineWidth = 1
            NSColor.labelColor.withAlphaComponent(0.16).setStroke()
            separator.stroke()
        }

        // 选中胶囊：磨砂彩色玻璃（高饱和强调色半透明渐变）
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        FrostedAccentStyle.fill(path: pill, in: pillRect,
                                accentAlpha: accentAlpha, glossAlpha: glossAlpha, strokeAlpha: strokeAlpha,
                                appearance: effectiveAppearance)

        // 文字：颜色 / 字重随胶囊经过的位置平滑过渡（选中段白色 + 阴影，未选中段 labelColor）
        var labelColor = NSColor.labelColor
        effectiveAppearance.performAsCurrentDrawingAppearance { labelColor = NSColor.labelColor }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        for (index, title) in titles.enumerated() {
            // 胶囊中心与第 index 段中心的距离 → 高亮程度（0 = 完全未选中，1 = 完全选中）
            let distance = min(1, abs(pillPosition - CGFloat(index)))
            let highlight = Self.smoothStep(1 - distance)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: highlight >= 0.5 ? .medium : .regular),
                .foregroundColor: Self.highlightColor(from: labelColor, highlight: highlight),
                .paragraphStyle: paragraph,
            ]
            if highlight > 0.02 {
                let textShadow = NSShadow()
                // v2.8：胶囊底色更通透，阴影随高亮程度淡入以保住白字对比度
                textShadow.shadowColor = NSColor.black.withAlphaComponent(0.34 * highlight)
                textShadow.shadowBlurRadius = 2
                textShadow.shadowOffset = NSSize(width: 0, height: -0.5)
                attributes[.shadow] = textShadow
            }
            let text = NSAttributedString(string: title, attributes: attributes)
            let textHeight = ceil(text.size().height)
            let rect = segmentRect(index)
            text.draw(in: NSRect(x: rect.minX + 4, y: rect.midY - textHeight / 2, width: rect.width - 8, height: textHeight))
        }
    }

    /// 平滑阶跃（smoothstep）：把 0…1 的线性过渡变成两端更柔和的曲线
    private static func smoothStep(_ value: CGFloat) -> CGFloat {
        let t = max(0, min(1, value))
        return t * t * (3 - 2 * t)
    }

    /// 段文字颜色插值：highlight = 0 时原样返回 `labelColor`（保留其自身透明度），
    /// highlight = 1 时返回选中态的白色 96%；逐通道插值，保证两端与静态外观完全一致。
    private static func highlightColor(from base: NSColor, highlight: CGFloat) -> NSColor {
        let f = max(0, min(1, highlight))
        guard let from = base.usingColorSpace(.sRGB),
              let to = NSColor.white.withAlphaComponent(0.96).usingColorSpace(.sRGB) else {
            return NSColor.white.withAlphaComponent(0.96)
        }
        return NSColor(srgbRed: from.redComponent + (to.redComponent - from.redComponent) * f,
                       green: from.greenComponent + (to.greenComponent - from.greenComponent) * f,
                       blue: from.blueComponent + (to.blueComponent - from.blueComponent) * f,
                       alpha: from.alphaComponent + (to.alphaComponent - from.alphaComponent) * f)
    }

    // MARK: 交互

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, !titles.isEmpty else { return }
        // 按下即选中（与系统分段控件一致）：未拖动时由滑动动画接管胶囊。
        // 注意：这里绝不能再用「window.nextEvent 阻塞循环」收拖动/抬起事件 ——
        // 阻塞期间 RunLoop 停转、动画定时器不触发，松手后一次性跳到末帧，表现就是点按时动画卡顿。
        // 改由 AppKit 正常派发 mouseDragged / mouseUp 到本视图来驱动拖动与吸附。
        select(at: event, sendAction: true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled, !titles.isEmpty else { return }
        // 按住拖动：胶囊实时跟随指针，跨过段边界时切换选中段并发送 action
        dragPill(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        // 单纯点按（没拖动）：让点击触发的滑动动画继续跑完；拖动过则吸附到当前选中段
        guard isDragging else { return }
        endDrag(with: event)
    }

    private func select(at event: NSEvent, sendAction shouldSend: Bool) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = segmentIndex(at: point), index != selectedSegment else { return }
        selectedSegment = index
        if shouldSend {
            sendAction(action, to: target)
        }
    }

    /// 把点位置换算成胶囊中心位置（以段索引为单位，可为小数），并夹取在合法范围内
    private func pillCenterIndex(for point: NSPoint) -> CGFloat {
        let width = segmentWidth
        guard width > 0, !titles.isEmpty else { return 0 }
        let raw = point.x / width - 0.5
        return max(0, min(CGFloat(titles.count - 1), raw))
    }

    /// 拖动中：胶囊连续跟随指针（不再一段一段跳），移动速度越快拉伸越明显
    private func dragPill(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let now = CACurrentMediaTime()
        if !isDragging {
            isDragging = true
            // 停掉点击触发的滑动动画，改由指针直接驱动胶囊位置
            stopTransition()
            lastDragTime = now
            lastDragX = point.x
            dragStretchTarget = 0
        }
        pillPosition = pillCenterIndex(for: point)
        let dt = now - lastDragTime
        let width = segmentWidth
        if dt > 0.001, width > 0 {
            // 归一化成「段 / 秒」，再换算成拉伸量
            let velocity = abs((point.x - lastDragX) / width) / CGFloat(dt)
            dragStretchTarget = min(1, velocity * Self.dragStretchGain)
        }
        lastDragX = point.x
        lastDragTime = now
        pillStretch = dragStretchTarget
        // 跨过段边界时切换选中段并按原有逻辑触发 action
        if let index = segmentIndex(at: point), index != selectedSegment {
            selectedSegment = index
            sendAction(action, to: target)
        }
        startMotionTimerIfNeeded()
        needsDisplay = true
    }

    /// 松开鼠标：胶囊吸附回当前选中段
    private func endDrag(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        dragStretchTarget = 0
        pillPosition = pillCenterIndex(for: convert(event.locationInWindow, from: nil))
        animatePill(to: CGFloat(selectedSegment),
                    duration: Self.snapDuration,
                    overshoot: Self.snapOvershoot)
    }

    // MARK: 胶囊滑动动画

    /// 视图是否处于可播放动画的状态。
    /// 窗口尚未上屏时（如启动阶段 `restoreSettings()`）直接落位，避免用户看到启动瞬间的滑动。
    private var canAnimate: Bool {
        guard let window else { return false }
        return window.isVisible && !isHiddenOrHasHiddenAncestor && bounds.width > 1
    }

    /// 启动一次胶囊滑动动画（`canAnimate` 为 false 时直接定位）
    private func animatePill(to target: CGFloat, duration: CFTimeInterval, overshoot: CGFloat) {
        guard canAnimate, abs(target - pillPosition) > 0.0001 else {
            stopTransition()
            pillPosition = target
            pillStretch = 0
            needsDisplay = true
            return
        }
        transitionFrom = pillPosition
        transitionTo = target
        transitionStart = CACurrentMediaTime()
        transitionDuration = max(Self.frameInterval, duration)
        transitionOvershoot = overshoot
        isTransitioning = true
        startMotionTimerIfNeeded()
        needsDisplay = true
    }

    /// 结束位置过渡（拖动中不停止定时器）
    private func stopTransition() {
        isTransitioning = false
        if !isDragging {
            stopMotionTimer()
        }
    }

    private func startMotionTimerIfNeeded() {
        guard motionTimer == nil, frameLinkStorage == nil else { return }
        if #available(macOS 14.0, *) {
            // 帧同步回调：跟着屏幕刷新节奏（60Hz / ProMotion 120Hz）推进动画，不掉帧
            let link = displayLink(target: self, selector: #selector(motionTick))
            link.add(to: .main, forMode: .common)
            frameLinkStorage = link
            return
        }
        // macOS 13 回退：60fps Timer（.common 模式，事件跟踪期间也能推进）
        let timer = Timer(timeInterval: Self.frameInterval,
                          target: self,
                          selector: #selector(motionTick),
                          userInfo: nil,
                          repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        motionTimer = timer
    }

    private func stopMotionTimer() {
        if #available(macOS 14.0, *), let link = frameLinkStorage as? CADisplayLink {
            link.invalidate()
        }
        frameLinkStorage = nil
        motionTimer?.invalidate()
        motionTimer = nil
    }

    /// 动画步进：只改内部状态并请求重绘，不触碰约束与布局
    @objc private func motionTick() {
        let now = CACurrentMediaTime()
        var needsRedraw = false

        if isTransitioning {
            let progress = min(1, max(0, CGFloat((now - transitionStart) / transitionDuration)))
            let eased = Self.easeOutBack(progress, overshoot: transitionOvershoot)
            pillPosition = transitionFrom + (transitionTo - transitionFrom) * eased
            pillStretch = Self.stretchEnvelope(progress)
            needsRedraw = true
            if progress >= 1 {
                // 结束：精确落在目标段上并收回拉伸
                isTransitioning = false
                pillPosition = transitionTo
                pillStretch = 0
            }
        }

        if isDragging {
            // 指针停住（不再来拖动事件）时，拉伸量按时间自然回落
            let age = max(0, now - lastDragTime)
            let relaxed = dragStretchTarget * CGFloat(max(0, 1 - age / Self.dragStretchRelax))
            if abs(relaxed - pillStretch) > 0.002 {
                pillStretch = relaxed
                needsRedraw = true
            }
        }

        if !isTransitioning && !isDragging {
            // 静止：收尾并释放定时器
            stopMotionTimer()
            if pillStretch != 0 {
                pillStretch = 0
                needsRedraw = true
            }
        } else if isDragging && !isTransitioning && pillStretch < 0.001 && dragStretchTarget < 0.001 {
            // 拖动中且拉伸已完全回落：停掉空转的定时器（下次拖动事件会重新启动）
            stopMotionTimer()
        }

        if needsRedraw {
            needsDisplay = true
        }
    }

    // MARK: 缓动曲线

    /// easeOutBack：末段轻微过冲再回落，模拟液态玻璃到位的回弹
    private static func easeOutBack(_ t: CGFloat, overshoot c1: CGFloat) -> CGFloat {
        let u = t - 1
        return 1 + (c1 + 1) * u * u * u + c1 * u * u
    }

    /// 拉伸包络：起步快速拉长、中段最大、落位前收回（0 → 1 → 0）
    private static func stretchEnvelope(_ t: CGFloat) -> CGFloat {
        let clamped = Double(max(0, min(1, t)))
        let wave = sin(Double.pi * clamped)
        return CGFloat(1 - pow(1 - wave, 3))
    }

    // MARK: 生命周期

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            // 移出窗口：停止动画与定时器（Timer 会持有 self，不清理会泄漏）
            isDragging = false
            isTransitioning = false
            stopMotionTimer()
        } else if !isTransitioning && !isDragging {
            // 上屏前设置过 selectedSegment（例如启动恢复配置）：直接对齐到选中段，不播动画
            pillPosition = CGFloat(selectedSegment)
            pillStretch = 0
            needsDisplay = true
        }
    }

    deinit {
        if #available(macOS 14.0, *), let link = frameLinkStorage as? CADisplayLink {
            link.invalidate()
        }
        frameLinkStorage = nil
        motionTimer?.invalidate()
        motionTimer = nil
    }
}

import AppKit
import CoreGraphics
import QuartzCore

// MARK: - 液态玻璃运行环境

/// 决定当前进程使用哪一套界面渲染路径。
///
/// - macOS 26 及以上：卡片 / 胶囊 / 主按钮 / 图标按钮都走系统液态玻璃
///   （`NSGlassEffectView` / 原生 `.glass` 按钮）；整窗背景始终使用 `NSVisualEffectView` 磨砂玻璃。
/// - macOS 25 及以下，或命令行带 `--legacy-ui`：卡片 / 胶囊 / 按钮回退到 v2.1 的自绘外观
///   （`controlBackgroundColor` 填充 + `separatorColor` 1px 描边，或强调色填充）。
///
/// `--legacy-ui` 只切换绘制分支，不读写任何配置，便于在任意系统上验证两条渲染路径。
enum GlassEnvironment {

    /// 强制回退到 v2.1 自绘外观的命令行开关
    static let legacyFlag = "--legacy-ui"

    /// 只读诊断开关：`--glass-status <path>`（把渲染路径写入文件，便于自动化断言）
    static let statusFlag = "--glass-status"

    /// 是否被要求强制回退到旧绘制分支
    static var isLegacyForced: Bool {
        ProcessInfo.processInfo.arguments.contains(legacyFlag)
    }

    /// 开发自检开关：`--demo-connected` 让界面临时把主按钮当作「已连接扫描仪」的可用态，
    /// 便于在无扫描仪的机器上截取启用态画面；不改变任何真实扫描逻辑，也不写配置
    static var isDemoConnected: Bool {
        ProcessInfo.processInfo.arguments.contains("--demo-connected")
    }

    /// 当前系统是否提供 NSGlassEffectView（macOS 26.0 起）
    static var isGlassSystemAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    /// 是否真正使用系统液态玻璃（系统支持且未被强制回退）
    static var usesGlassEffect: Bool {
        isGlassSystemAvailable && !isLegacyForced
    }

    /// 诊断文字：说明当前渲染路径与系统版本
    static var statusLine: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        let renderer = usesGlassEffect ? "NSGlassEffectView" : "legacy-draw"
        let buttons = usesGlassEffect ? "native-glass" : "legacy-draw"
        return "renderer=\(renderer) buttons=\(buttons) glass=\(usesGlassEffect ? "on" : "off") legacyFlag=\(isLegacyForced ? "yes" : "no") os=\(os) backdrop=hudWindow"
    }

    /// 把诊断文字写入指定路径（`--glass-status <path>`）；失败时静默忽略，不影响应用行为
    static func writeStatusIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: statusFlag), index + 1 < arguments.count else { return }
        let path = arguments[index + 1]
        try? (statusLine + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}

// MARK: - 整窗磨砂玻璃背景

/// 整窗磨砂玻璃背景：把窗口内容区替换为 `NSVisualEffectView`（behindWindow 混合模式），
/// 由 WindowServer 实时采样窗口后面的桌面壁纸 / 其他应用窗口并做模糊与着色，
/// 因此整窗底色会随下层画面变化（浅色、深色外观都自动适配）。
///
/// 返回的承载视图铺满窗口、随窗口尺寸自动伸缩，页面子视图用 Auto Layout 约束在它内部。
enum GlassWindowBackdrop {

    /// 整窗磨砂材质：`.hudWindow` 的通透度最高、取色最明显（实测浅色/深色外观都会透出下层颜色）
    static let material: NSVisualEffectView.Material = .hudWindow

    /// 给窗口装上磨砂背景，返回页面内容承载视图
    static func install(on window: NSWindow) -> NSView {
        // 窗口本身透明，让磨砂层透出下层画面
        window.isOpaque = false
        window.backgroundColor = .clear

        let backdrop = NSVisualEffectView()
        backdrop.blendingMode = .behindWindow
        backdrop.material = material
        backdrop.state = .active
        backdrop.autoresizingMask = [.width, .height]
        window.contentView = backdrop

        let host = NSView(frame: backdrop.bounds)
        host.autoresizingMask = [.width, .height]
        backdrop.addSubview(host)
        return host
    }
}

// MARK: - 原生液态玻璃按钮样式

/// 把系统按钮切换为 Liquid Glass 外观（macOS 26+）。
///
/// `.glass` 由 AppKit 绘制真实液态玻璃材质，并自带悬停、按压的液态玻璃交互动效；
/// `prominent` 为 true 时用强调色着色（标题由系统绘制为白色）。
/// 回退路径（macOS 25 及以下，或 `--legacy-ui`）不做改动，保持调用方原本的 `.rounded` 外观。
enum GlassButtonStyle {

    static func apply(to button: NSButton, prominent: Bool = false) {
        if #available(macOS 26.0, *), GlassEnvironment.usesGlassEffect {
            button.bezelStyle = .glass
            button.setButtonType(.momentaryPushIn)
            if prominent {
                button.bezelColor = .controlAccentColor
            }
        }
    }
}

// MARK: - 玻璃面板配置

/// 面板圆角策略
enum GlassCornerStyle: Equatable {
    /// 固定圆角（统一使用 `GlassMetrics.cornerRadius` = 12，与全界面曲率一致）
    case fixed(CGFloat)
    /// 胶囊：圆角半径 = 高度 / 2，在 `layout()` 中随高度更新
    case capsule
}

/// 玻璃材质风格（对应 `NSGlassEffectView.Style`）
enum GlassStyle: Equatable {
    /// 常规玻璃：有材质厚度，适合卡片、胶囊
    case regular
    /// 清透玻璃：更透明，适合叠在复杂内容之上的小控件
    case clear
}

// MARK: - 玻璃背景承载

/// 玻璃背景的统一接口。
///
/// 不直接持有 `NSGlassEffectView` 的原因是它带有 `macOS 26.0` 可用性标注，
/// 无法出现在以 macOS 13.0 为部署目标的属性类型里；这里用协议把可用性差异收敛到实现类内部。
protocol GlassBacking: AnyObject {
    /// 承载材质的背景视图
    var view: NSView { get }
    /// 更新材质风格
    func applyStyle(_ style: GlassStyle)
    /// 更新圆角
    func applyCornerRadius(_ radius: CGFloat)
}

/// 仅在 macOS 26+ 创建的玻璃背景包装
@available(macOS 26.0, *)
final class GlassBackingBox: GlassBacking {

    /// 真正的玻璃背景视图
    let view: NSView

    /// 底层玻璃视图
    private let glassView: NSGlassEffectView

    init(style: GlassStyle, cornerRadius: CGFloat) {
        glassView = NSGlassEffectView()
        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.style = GlassBackingBox.effectStyle(for: style)
        glassView.cornerRadius = cornerRadius
        view = glassView
    }

    /// 把本工程的风格枚举映射到系统枚举
    static func effectStyle(for style: GlassStyle) -> NSGlassEffectView.Style {
        switch style {
        case .regular: return .regular
        case .clear: return .clear
        }
    }

    func applyStyle(_ style: GlassStyle) {
        glassView.style = GlassBackingBox.effectStyle(for: style)
    }

    func applyCornerRadius(_ radius: CGFloat) {
        glassView.cornerRadius = radius
    }
}

// MARK: - 玻璃面板（卡片 / 状态胶囊）

/// 可复用的玻璃面板：把内容托管在自己的 `contentHost` 里，背景由系统玻璃或自绘提供。
///
/// 层次结构：
/// ```
/// GlassPanel (Auto Layout 尺寸由外部约束决定)
/// ├── NSGlassEffectView  （仅 macOS 26+ 且未回退；四边贴合，仅提供材质背景）
/// └── contentHost        （四边内缩 padding；内部子视图用 Auto Layout 约束在其中）
/// ```
///
/// 设计要点：
/// 1. **不依赖 `NSGlassEffectView.contentView`**：系统对该属性只有「保证内容在玻璃内部」的弱承诺，
///    其自动布局行为未文档化；这里改用「玻璃视图只画背景 + 兄弟视图 contentHost 承载内容」，
///    高度自适应完全由我们自己的约束链决定。
/// 2. **高度自适应**：contentHost 与面板四边由约束相连，内容的高度直接撑开面板高度，
///    不需要 `intrinsicContentSize`（面板本身没有固有尺寸）。
/// 3. **胶囊圆角**：`layout()` 中按 `bounds.height / 2` 计算并同步给玻璃视图（只在数值变化时写入，
///    避免触发额外的布局循环）；回退绘制在 `draw(_:)` 里读同一个半径。
/// 4. 交互式按钮不使用本类做底：按钮一律用系统原生 `.glass` 按钮（见 `GlassButton` / `GlassIconButton`），
///    这样才有真正的液态玻璃材质与悬停 / 按压动效。
class GlassPanel: NSView {

    // MARK: 外观配置

    /// 圆角策略（固定 / 胶囊）
    var cornerStyle: GlassCornerStyle {
        didSet {
            updateCornerRadius(force: true)
            if !usesGlassEffect { needsDisplay = true }
        }
    }

    /// 玻璃材质风格（仅玻璃路径生效）
    var glassStyle: GlassStyle {
        didSet { glassBacking?.applyStyle(glassStyle) }
    }

    /// 回退路径的填充色
    var fillColor: NSColor {
        didSet { if !usesGlassEffect { needsDisplay = true } }
    }

    /// 回退路径的描边色（nil 表示不描边）
    var borderColor: NSColor? {
        didSet { if !usesGlassEffect { needsDisplay = true } }
    }

    /// 回退路径的圆角覆盖值：用于让回退外观尽量贴合 v2.1
    var legacyCornerRadius: CGFloat? {
        didSet { if !usesGlassEffect { needsDisplay = true } }
    }

    /// 内容承载区：调用方把自己的子视图加到这里
    let contentHost = NSView()

    // MARK: 内部状态

    /// 玻璃背景包装（玻璃路径存在，回退路径为 nil）
    private var glassBacking: GlassBacking?

    /// 当前进程是否走玻璃路径（初始化时固定，运行期不变）
    private let usesGlassEffect: Bool

    /// 最近一次写入玻璃视图的圆角，用于避免 `layout()` 中重复赋值
    private var appliedCornerRadius: CGFloat = -1

    // MARK: 初始化

    /// - Parameters:
    ///   - cornerStyle: 圆角策略
    ///   - padding: 内容区相对面板边缘的内边距
    ///   - glassStyle: 玻璃材质风格
    ///   - fillColor: 回退路径填充色
    ///   - borderColor: 回退路径描边色，nil 不描边
    ///   - legacyCornerRadius: 回退路径圆角覆盖值（nil 时与玻璃路径一致）
    init(cornerStyle: GlassCornerStyle = .fixed(GlassMetrics.cornerRadius),
         padding: NSEdgeInsets = NSEdgeInsets(),
         glassStyle: GlassStyle = .regular,
         fillColor: NSColor = .controlBackgroundColor,
         borderColor: NSColor? = .separatorColor,
         legacyCornerRadius: CGFloat? = nil) {
        self.cornerStyle = cornerStyle
        self.glassStyle = glassStyle
        self.fillColor = fillColor
        self.borderColor = borderColor
        self.legacyCornerRadius = legacyCornerRadius
        self.usesGlassEffect = GlassEnvironment.usesGlassEffect
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        buildHierarchy(padding: padding)
    }

    /// 本工程不通过 nib / storyboard 加载视图；为完整性实现同一套初始化
    required init?(coder: NSCoder) {
        self.cornerStyle = .fixed(GlassMetrics.cornerRadius)
        self.glassStyle = .regular
        self.fillColor = .controlBackgroundColor
        self.borderColor = .separatorColor
        self.legacyCornerRadius = nil
        self.usesGlassEffect = GlassEnvironment.usesGlassEffect
        super.init(coder: coder)
        translatesAutoresizingMaskIntoConstraints = false
        buildHierarchy(padding: NSEdgeInsets())
    }

    // MARK: 视图层次

    /// 搭建「玻璃背景（可选）+ 内容承载区」的层次
    private func buildHierarchy(padding: NSEdgeInsets) {
        if usesGlassEffect, #available(macOS 26.0, *) {
            let backing: GlassBacking = GlassBackingBox(style: glassStyle,
                                                        cornerRadius: initialCornerRadius())
            glassBacking = backing
            let glassView = backing.view
            addSubview(glassView)
            NSLayoutConstraint.activate([
                glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
                glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
                glassView.topAnchor.constraint(equalTo: topAnchor),
                glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentHost)
        NSLayoutConstraint.activate([
            contentHost.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding.left),
            contentHost.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding.right),
            contentHost.topAnchor.constraint(equalTo: topAnchor, constant: padding.top),
            contentHost.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding.bottom),
        ])
    }

    /// 把内容视图放进承载区并四边贴合；内部子视图用 Auto Layout 约束在 `view` 之内
    func setContent(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentHost.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
    }

    // MARK: 布局与绘制

    override func layout() {
        super.layout()
        updateCornerRadius(force: false)
        if !usesGlassEffect {
            // 回退路径的圆角/底色依赖 bounds（胶囊半径随高度变化），尺寸变化后重绘
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // 玻璃路径由 NSGlassEffectView 负责背景，本视图不再自绘
        guard !usesGlassEffect else { return }
        let radius = drawingCornerRadius()
        let rect = borderColor == nil ? bounds : bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        fillColor.setFill()
        path.fill()
        if let border = borderColor {
            border.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    // MARK: 圆角计算

    /// 按当前 bounds 解析圆角半径（胶囊取高度的一半）
    private func resolvedCornerRadius() -> CGFloat {
        switch cornerStyle {
        case .fixed(let radius):
            return max(0, radius)
        case .capsule:
            return max(0, bounds.height / 2)
        }
    }

    /// 回退绘制使用的圆角（支持针对 v2.1 观感的覆盖值）
    private func drawingCornerRadius() -> CGFloat {
        if let override = legacyCornerRadius {
            return max(0, override)
        }
        return resolvedCornerRadius()
    }

    /// 首次创建玻璃视图时使用的圆角
    private func initialCornerRadius() -> CGFloat {
        switch cornerStyle {
        case .fixed(let radius):
            return max(0, radius)
        case .capsule:
            return 0
        }
    }

    /// 把当前圆角同步给玻璃视图；`force` 为 false 时仅在数值变化后写入，避免布局循环
    private func updateCornerRadius(force: Bool) {
        let radius = resolvedCornerRadius()
        guard force || abs(radius - appliedCornerRadius) > 0.01 else { return }
        appliedCornerRadius = radius
        glassBacking?.applyCornerRadius(radius)
    }
}

// MARK: - 主操作按钮（原生液态玻璃）

/// 主操作按钮的公共接口（标题统一走 `applyTitle(_:)`）。
///
/// 注意：这里**不能覆盖 `draw(_:)`** —— `NSButton` 一旦被重写绘制，
/// AppKit 会放弃原生液态玻璃底（`.glass` 退化成只有文字的透明按钮）；
/// 因此玻璃路径与回退路径拆成两个子类，只有回退子类才重写 `draw(_:)`。
class ScanActionButton: NSButton {

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    /// 设置按钮标题（玻璃路径直接用 `title`，回退路径重写为白色属性标题）
    func applyTitle(_ text: String) {
        title = text
    }
}

/// 主操作按钮（玻璃路径）：无边框透明按钮 + 自绘磨砂彩色玻璃面。
///
/// - 外观：`surface`（`FrostedAccentView`）使用与来源 / 色彩分段选择器选中胶囊**完全相同**的磨砂参数
///   （`FrostedAccentStyle.frostedAccentAlpha` 等）：半透明强调色渐变 + 顶部受光 + 高光描边，
///   直接叠在窗口磨砂背景上透出下层颜色；
///   不再叠加系统原生 `.glass` 材质底——原生材质会让按钮比滑块更实、更亮、更偏饱和，质感不统一；
/// - 交互：悬停提亮 + 放大，按压回弹缩小（`CASpringAnimation`），由 `surface` 与按钮图层缩放实现；
/// - 禁用：降低透明度但仍保留强调色玻璃，不再是透明文字按钮。
@available(macOS 26.0, *)
final class GlassButton: ScanActionButton {

    /// 按钮可见的磨砂彩色玻璃面（启用 / 禁用 / 悬停 / 按压都画在这一层）
    private let surface = FrostedAccentView()

    /// 启用态强调色玻璃透明度：与分段选择器同一画法，颜色比滑块稍加重（主操作更醒目）
    static let enabledAccentAlpha: CGFloat = FrostedAccentStyle.buttonAccentAlpha
    /// 禁用态：仍保留可辨认的强调色玻璃，只是更淡（太淡会变成灰块，失去「彩色玻璃」的辨识度）
    static let disabledAccentAlpha: CGFloat = 0.26

    private var currentTitle: String = ""
    private var hoverArea: NSTrackingArea?
    private var currentScale: CGFloat = 1

    /// 逻辑启用状态。原生按钮本身始终保持启用（清玻璃外观）：
    /// 系统禁用态的灰底会把半透明彩色玻璃「染脏」，所以禁用改为只由 surface 画淡色玻璃 + 事件拦截表现。
    private var logicalEnabled: Bool = true

    init(title: String) {
        super.init(frame: .zero)
        // NSButton 的默认标题是 "Button"（不是空字符串）：不清掉的话，原生 `.glass` 按钮会
        // 把 "Button" 画在按钮中央，与 surface 自绘的「开始扫描」叠成文字重影（v2.7 修复）。
        // 注意这里必须写 `self.title`，因为参数 `title` 遮蔽了同名属性。
        self.title = ""
        attributedTitle = NSAttributedString(string: "")
        setButtonType(.momentaryPushIn)
        alignment = .center
        // 透明无边框按钮：不画系统按钮底与系统玻璃材质，外观完全由 surface 的磨砂彩玻璃负责
        // （与分段选择器选中胶囊同一画法，直接透出窗口磨砂背景）
        isBordered = false
        bezelColor = nil
        font = NSFont.systemFont(ofSize: 15, weight: .semibold)

        // 统一圆角曲率：裁剪到全局圆角半径
        wantsLayer = true
        layer?.cornerRadius = GlassMetrics.cornerRadius
        layer?.masksToBounds = true

        surface.translatesAutoresizingMaskIntoConstraints = false
        surface.cornerRadius = GlassMetrics.cornerRadius
        addSubview(surface)
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        applyTitle(title)
        configureSurface()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override var isEnabled: Bool {
        get { logicalEnabled }
        set {
            logicalEnabled = newValue
            super.isEnabled = true
            configureSurface()
            if !newValue {
                surface.isHovered = false
                surface.isPressed = false
                animateScale(to: 1.0, spring: false)
            }
            window?.invalidateCursorRects(for: self)
        }
    }

    override func resetCursorRects() {
        guard logicalEnabled else { return }
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        guard logicalEnabled else { return false }
        return super.sendAction(action, to: target)
    }

    override func performClick(_ sender: Any?) {
        guard logicalEnabled else { return }
        super.performClick(sender)
    }

    override func applyTitle(_ text: String) {
        currentTitle = text
        surface.title = text
        // 原生标题始终保持为空：标题只由 surface 绘制，避免两套标题重叠成重影
        if !self.title.isEmpty { self.title = "" }
        if !attributedTitle.string.isEmpty { attributedTitle = NSAttributedString(string: "") }
    }

    /// 按启用 / 禁用配置玻璃面透明度（禁用仍保留强调色，只是更淡）
    ///
    /// v2.8：主体透明度下调后，略加强顶部 gloss 与高光描边作为「立体感补偿」——
    /// 低不透明度很容易画平，靠顶部受光 + 亮边维持玻璃厚度的层次。
    private func configureSurface() {
        if isEnabled {
            surface.accentAlpha = Self.enabledAccentAlpha
            surface.glossAlpha = FrostedAccentStyle.buttonGlossAlpha
            surface.strokeAlpha = FrostedAccentStyle.buttonStrokeAlpha
        } else {
            surface.accentAlpha = Self.disabledAccentAlpha
            surface.glossAlpha = 0.28
            surface.strokeAlpha = 0.36
        }
    }

    // MARK: 悬停 / 按压动效

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard logicalEnabled else { return }
        surface.isHovered = true
        animateScale(to: 1.012, spring: true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        surface.isHovered = false
        surface.isPressed = false
        animateScale(to: 1.0, spring: true)
    }

    override func mouseDown(with event: NSEvent) {
        guard logicalEnabled else { return }
        surface.isPressed = true
        animateScale(to: 0.972, spring: false)
        super.mouseDown(with: event)
        surface.isPressed = false
        animateScale(to: surface.isHovered ? 1.012 : 1.0, spring: true)
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        guard logicalEnabled else { return }
        surface.isPressed = flag
    }

    /// 以按钮中心为基准的缩放矩阵（不改变 layer.anchorPoint，避免影响 Auto Layout 定位）
    private func scaleTransform(_ scale: CGFloat) -> CATransform3D {
        let cx = bounds.width / 2
        let cy = bounds.height / 2
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    override func layout() {
        super.layout()
        if currentScale != 1 {
            layer?.transform = scaleTransform(currentScale)
        }
    }

    /// 按钮整体缩放动画：按下快速缩小，松开 / 悬停用带回弹的弹簧曲线
    private func animateScale(to scale: CGFloat, spring: Bool) {
        guard let layer, bounds.width > 1, bounds.height > 1 else { return }
        let fromTransform = scaleTransform(currentScale)
        let toTransform = scaleTransform(scale)
        let animation: CAAnimation
        if spring {
            let keyframe = CAKeyframeAnimation(keyPath: "transform")
            let delta = scale - 1
            let overshoot = scale + (delta >= 0 ? delta * 0.55 + 0.004 : -0.004)
            keyframe.values = [
                NSValue(caTransform3D: fromTransform),
                NSValue(caTransform3D: toTransform),
                NSValue(caTransform3D: scaleTransform(overshoot)),
                NSValue(caTransform3D: toTransform),
            ]
            keyframe.keyTimes = [0, 0.45, 0.75, 1]
            keyframe.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeInEaseOut),
                CAMediaTimingFunction(name: .easeOut),
            ]
            keyframe.duration = delta >= 0 ? 0.28 : 0.32
            animation = keyframe
        } else {
            let basic = CABasicAnimation(keyPath: "transform")
            basic.fromValue = NSValue(caTransform3D: fromTransform)
            basic.toValue = NSValue(caTransform3D: toTransform)
            basic.duration = 0.08
            basic.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation = basic
        }
        animation.isRemovedOnCompletion = false
        animation.fillMode = .forwards
        layer.removeAnimation(forKey: "echo.scan.pressScale")
        layer.transform = toTransform
        layer.add(animation, forKey: "echo.scan.pressScale")
        currentScale = scale
    }
}

/// 回退路径（macOS 13–25 或 `--legacy-ui`）：无边框按钮 + 与分段选择器选中胶囊一致的磨砂彩色玻璃面。
final class LegacyScanButton: ScanActionButton {

    init(title: String) {
        super.init(frame: .zero)
        setButtonType(.momentaryPushIn)
        alignment = .center
        isBordered = false
        applyTitle(title)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    /// 白色 15pt semibold 标题（与玻璃路径的按钮文字观感一致：半透明底上靠阴影保住对比度）
    override func applyTitle(_ text: String) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.34)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.96),
            .shadow: shadow,
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        // 与分段选择器选中胶囊同一画法：半透明强调色渐变 + 顶部受光 + 高光描边，透出窗口磨砂背景
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: GlassMetrics.cornerRadius, yRadius: GlassMetrics.cornerRadius)
        FrostedAccentStyle.fill(path: path, in: bounds,
                                accentAlpha: isEnabled ? FrostedAccentStyle.buttonAccentAlpha : 0.26,
                                glossAlpha: isEnabled ? FrostedAccentStyle.buttonGlossAlpha : 0.28,
                                strokeAlpha: isEnabled ? FrostedAccentStyle.buttonStrokeAlpha : 0.36,
                                appearance: effectiveAppearance)
        super.draw(dirtyRect)
    }
}

/// 按当前渲染路径创建主操作按钮（「开始扫描」）
enum ScanActionButtons {
    static func make(title: String) -> ScanActionButton {
        if #available(macOS 26.0, *), GlassEnvironment.usesGlassEffect {
            return GlassButton(title: title)
        }
        return LegacyScanButton(title: title)
    }
}

// MARK: - 图标按钮（原生液态玻璃）

/// 顶栏圆形图标按钮（刷新 / 设置）。
///
/// - macOS 26+：系统原生 `.glass` 按钮，30×30 即圆形玻璃按钮，自带悬停 / 按压动效；
///   禁用态由系统自动降透明。
/// - 回退路径：无边框 SF Symbol 图标按钮（v2.1 外观），禁用时整体降透明。
final class GlassIconButton: NSButton {

    /// 圆形玻璃按钮直径
    static let diameter: CGFloat = 30

    private let usesGlass: Bool

    init(symbolName: String, accessibilityLabel: String, toolTip: String) {
        usesGlass = GlassEnvironment.usesGlassEffect
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabel)
        imagePosition = .imageOnly
        self.toolTip = toolTip
        if #available(macOS 26.0, *), usesGlass {
            bezelStyle = .glass
            setButtonType(.momentaryPushIn)
            title = ""
        } else {
            isBordered = false
            controlSize = .small
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: GlassIconButton.diameter),
            heightAnchor.constraint(equalToConstant: GlassIconButton.diameter),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        usesGlass = GlassEnvironment.usesGlassEffect
        super.init(coder: coder)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override var isEnabled: Bool {
        didSet {
            if !usesGlass {
                alphaValue = isEnabled ? 1.0 : 0.45
            }
        }
    }
}

// MARK: - 真实合成画面自检（开发用）

/// 开发自检：在应用窗口后面放一块彩色渐变「桌面」，用于真实合成截图时验证整窗磨砂玻璃的取色效果。
/// 仅在命令行带 `--demo-backdrop` 时创建，不参与任何业务逻辑，也不写配置。
enum DevBackdrop {

    private static var window: NSWindow?

    /// 若带 `--demo-backdrop`，创建铺满主屏的彩色无边框窗口（置底，不抢焦点和鼠标）
    static func showIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--demo-backdrop"),
              let screen = NSScreen.main else { return }
        let frame = screen.frame
        let backdropWindow = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        backdropWindow.ignoresMouseEvents = true
        backdropWindow.isReleasedWhenClosed = false
        backdropWindow.backgroundColor = .black
        backdropWindow.contentView = DemoBackdropView(frame: NSRect(origin: .zero, size: frame.size))
        backdropWindow.orderFrontRegardless()
        window = backdropWindow
    }
}

/// 彩色渐变色带 + 白色色块（模拟色彩丰富的桌面壁纸）
private final class DemoBackdropView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let colors: [NSColor] = [.systemPink, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemPurple]
        let stripeWidth = bounds.width / CGFloat(colors.count)
        for (index, color) in colors.enumerated() {
            color.setFill()
            NSRect(x: CGFloat(index) * stripeWidth, y: 0, width: stripeWidth + 1, height: bounds.height).fill()
        }
        NSColor.white.withAlphaComponent(0.55).setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - 280, y: bounds.midY - 200, width: 560, height: 400)).fill()
        NSColor.white.withAlphaComponent(0.35).setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX + 80, y: bounds.midY + 40, width: 360, height: 300)).fill()
    }
}

/// 通过 WindowServer 的真实合成画面截取窗口（包含液态玻璃折射、整窗磨砂取色、下层桌面/窗口），
/// 仅用于开发自检 `--capture` / `--capture-settings`；系统不提供该符号时静默跳过。
/// 离屏 `cacheDisplay`（`--snapshot`）无法呈现玻璃材质与磨砂背景，故新增此真实合成通道。
enum DevCapture {

    private typealias CGWindowListCreateImageFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    private static let captureFunction: CGWindowListCreateImageFn? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: CGWindowListCreateImageFn.self)
    }()

    /// 截取整个屏幕的合成画面，按窗口位置（外扩 margin 点）裁切后写入 PNG
    static func capture(window: NSWindow, margin: CGFloat = 14, to path: String) {
        guard let fn = captureFunction, let screen = window.screen ?? NSScreen.main else { return }
        guard let image = fn(.infinite, 1 << 0, 0, 1 << 0)?.takeRetainedValue() else { return }
        let screenFrame = screen.frame
        let frame = window.frame.insetBy(dx: -margin, dy: -margin)
        let scale = CGFloat(image.width) / screenFrame.width
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let crop = CGRect(x: (frame.minX - screenFrame.minX) * scale,
                          y: (screenFrame.maxY - frame.maxY) * scale,
                          width: frame.width * scale,
                          height: frame.height * scale).integral.intersection(full)
        guard !crop.isNull, crop.width > 1, crop.height > 1, let cropped = image.cropping(to: crop) else { return }
        let rep = NSBitmapImageRep(cgImage: cropped)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}

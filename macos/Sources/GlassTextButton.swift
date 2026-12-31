import AppKit

// MARK: - 文字玻璃按钮（历史记录 / 在访达中显示）

/// 底部两个操作按钮的公共接口。与主按钮一样：玻璃路径不重写 `draw(_:)`，
/// 由系统 `.glass` 提供原生液态玻璃底与悬停 / 按压动效；回退路径用子类自绘半透明玻璃。
class GlassTextButtonBase: NSButton {
    static let defaultHeight: CGFloat = 23

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// macOS 26+：系统原生 `.glass` 透明玻璃按钮（清玻璃、无实色着色）
@available(macOS 26.0, *)
final class NativeGlassTextButton: GlassTextButtonBase {

    init(title: String) {
        super.init(frame: .zero)
        bezelStyle = .glass
        setButtonType(.momentaryPushIn)
        self.title = title
        font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        controlSize = .regular
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
}

/// 回退路径（macOS 13–25 或 `--legacy-ui`）：自绘半透明玻璃按钮，统一 8pt 圆角
final class FallbackGlassTextButton: GlassTextButtonBase {

    private let titleText: String

    init(title: String) {
        titleText = title
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryPushIn)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        updateTitleAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isEnabled: Bool {
        didSet {
            updateTitleAppearance()
            needsDisplay = true
        }
    }

    override var isHighlighted: Bool {
        didSet { needsDisplay = true }
    }

    private func updateTitleAppearance() {
        attributedTitle = NSAttributedString(string: titleText, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor,
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(GlassMetrics.cornerRadius, bounds.height / 2)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        // 透明玻璃填充：很低的标签色叠加，下层整窗磨砂颜色能透上来
        let fillAlpha: CGFloat = isHighlighted ? 0.16 : 0.075
        NSColor.labelColor.withAlphaComponent(isEnabled ? fillAlpha : fillAlpha * 0.65).setFill()
        path.fill()
        if let gloss = NSGradient(colors: [
            NSColor.white.withAlphaComponent(isEnabled ? 0.14 : 0.06),
            NSColor.white.withAlphaComponent(0),
        ]) {
            gloss.draw(in: NSRect(x: 0, y: bounds.midY, width: bounds.width, height: bounds.height / 2),
                       angle: 270)
        }
        NSGraphicsContext.restoreGraphicsState()

        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        path.lineWidth = 1
        path.stroke()

        let title = attributedTitle
        let size = title.size()
        let origin = NSPoint(x: (bounds.width - size.width) / 2,
                             y: (bounds.height - size.height) / 2)
        title.draw(at: origin)
    }
}

enum GlassTextButtons {
    static func make(title: String) -> GlassTextButtonBase {
        if #available(macOS 26.0, *), GlassEnvironment.usesGlassEffect {
            return NativeGlassTextButton(title: title)
        }
        return FallbackGlassTextButton(title: title)
    }
}

// MARK: - 界面用缩小版应用图标

/// 界面标题区的应用图标（38/40pt）。直接把图标绘制到 2x 小位图后缓存，
/// 避免整张 1024px 图标常驻内存。
enum UIAppIcon {
    private static var cached: NSImage?

    static func uiImage(pointSize: CGFloat = 40) -> NSImage? {
        if let cached, abs(cached.size.width - pointSize) < 0.5 { return cached }
        let source = NSApp.applicationIconImage ?? Bundle.main.image(forResource: "AppIcon")
        guard let source else {
            return NSImage(systemSymbolName: "doc.text.viewfinder", accessibilityDescription: nil)
        }
        let pixels = Int((pointSize * 2).rounded())
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else {
            return source
        }
        rep.size = NSSize(width: pointSize, height: pointSize)
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            source.draw(in: NSRect(x: 0, y: 0, width: pointSize, height: pointSize),
                        from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize))
        image.addRepresentation(rep)
        cached = image
        return image
    }
}

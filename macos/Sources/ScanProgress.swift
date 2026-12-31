import AppKit
import QuartzCore

// MARK: - 扫描进度文案解析

/// 从扫描引擎的进度文案里提取页数信息（文案由 `Scanners.swift` 的 `progress(...)` 发出）。
enum ScanProgressText {

    /// 提取「第 N 页」里的页码
    static func pageNumber(in text: String) -> Int? {
        guard let head = text.range(of: "第 "),
              let tail = text.range(of: " 页", range: head.upperBound..<text.endIndex) else { return nil }
        return Int(text[head.upperBound..<tail.lowerBound])
    }

    /// 提取文案里的第一个整数（用于「已发现 N 页全黑无效帧…」）
    static func firstNumber(in text: String) -> Int? {
        var digits = ""
        for character in text {
            if character.isNumber {
                digits.append(character)
            } else if !digits.isEmpty {
                break
            }
        }
        return Int(digits)
    }
}

// MARK: - 扫描按钮内的进度动画

/// 扫描进行时叠在「开始扫描」按钮内部的进度层：
/// - 一条斜向的白色高光带（外宽内窄两层）在按钮内循环扫过，模拟液态玻璃的流光；
/// - 中间的白色文字显示页数计数（如「正在扫描 · 第 2 页」）。
///
/// 只负责显示与动画：不拦截鼠标事件（`hitTest` 返回 nil），也不改变按钮本身的标题与可用状态。
final class ScanButtonProgressOverlay: NSView {

    /// 页数 / 状态文字
    private let textLabel = NSTextField(labelWithString: "")

    /// 外层柔光带（宽、淡）与内层高光带（窄、亮）
    private let softSheen = CAGradientLayer()
    private let mainSheen = CAGradientLayer()

    private var animating = false
    private var lastLaidOutSize: CGSize = .zero

    private static let mainDuration: CFTimeInterval = 1.35
    private static let softDuration: CFTimeInterval = 1.75

    // MARK: 初始化

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        for (sheen, alpha) in [(softSheen, CGFloat(0.16)), (mainSheen, CGFloat(0.42))] {
            sheen.colors = [
                NSColor.white.withAlphaComponent(0).cgColor,
                NSColor.white.withAlphaComponent(alpha).cgColor,
                NSColor.white.withAlphaComponent(alpha * 0.85).cgColor,
                NSColor.white.withAlphaComponent(0).cgColor,
            ]
            sheen.locations = [0.0, 0.42, 0.58, 1.0]
            sheen.startPoint = CGPoint(x: 0, y: 0.5)
            sheen.endPoint = CGPoint(x: 1, y: 0.5)
            sheen.isHidden = true
            layer?.addSublayer(sheen)
        }

        textLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        textLabel.textColor = .white
        textLabel.alignment = .center
        textLabel.lineBreakMode = .byTruncatingTail
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textLabel)
        NSLayoutConstraint.activate([
            textLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            textLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            textLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            textLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("ScanButtonProgressOverlay 仅通过代码创建")
    }

    /// 不拦截任何点击 / 悬停事件，事件直接落到下方的按钮上
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: 布局

    override func layout() {
        super.layout()
        // 裁剪圆角与按钮 / 全界面统一（GlassMetrics.cornerRadius），扫光不会溢出按钮轮廓
        layer?.cornerRadius = GlassMetrics.cornerRadius
        guard bounds.width > 1, bounds.height > 1, bounds.size != lastLaidOutSize else { return }
        lastLaidOutSize = bounds.size
        updateSheenGeometry()
        if animating {
            installSheenAnimations()
        }
    }

    // MARK: 对外接口

    /// 更新按钮内的页数 / 状态文字
    func setText(_ text: String) {
        textLabel.stringValue = text
    }

    /// 显示并启动 / 停止扫光动画（显示层始终可见，文字由 `setText` 决定）
    func setAnimating(_ on: Bool) {
        animating = on
        isHidden = false
        if on {
            updateSheenGeometry()
            installSheenAnimations()
        } else {
            mainSheen.removeAllAnimations()
            softSheen.removeAllAnimations()
            mainSheen.isHidden = true
            softSheen.isHidden = true
        }
    }

    /// 隐藏并还原（扫描结束 / 取消 / 失败时调用）
    func reset() {
        animating = false
        isHidden = true
        mainSheen.removeAllAnimations()
        softSheen.removeAllAnimations()
        mainSheen.isHidden = true
        softSheen.isHidden = true
        textLabel.stringValue = ""
    }

    // MARK: 扫光带几何与动画

    private func updateSheenGeometry() {
        let height = bounds.height
        let width = bounds.width
        guard height > 1, width > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mainWidth = max(110, height * 3.0)
        let softWidth = max(220, height * 5.2)
        configureBand(mainSheen, bandWidth: mainWidth, height: height)
        configureBand(softSheen, bandWidth: softWidth, height: height)
        CATransaction.commit()
    }

    private func configureBand(_ band: CAGradientLayer, bandWidth: CGFloat, height: CGFloat) {
        band.bounds = CGRect(x: 0, y: 0, width: bandWidth, height: height * 1.8)
        band.position = CGPoint(x: -bandWidth, y: height / 2)
        band.setAffineTransform(CGAffineTransform(rotationAngle: -0.42))
    }

    private func installSheenAnimations() {
        let width = bounds.width
        let height = bounds.height
        guard width > 1, height > 1 else { return }
        let bands: [(sheen: CAGradientLayer, bandWidth: CGFloat, duration: CFTimeInterval, delay: CFTimeInterval)] = [
            (softSheen, max(220, height * 5.2), Self.softDuration, 0.16),
            (mainSheen, max(110, height * 3.0), Self.mainDuration, 0.0),
        ]
        let now = CACurrentMediaTime()
        for band in bands {
            band.sheen.removeAllAnimations()
            band.sheen.isHidden = false
            let sweep = CABasicAnimation(keyPath: "position.x")
            sweep.fromValue = -band.bandWidth * 0.75
            sweep.toValue = width + band.bandWidth * 0.75
            sweep.duration = band.duration
            sweep.beginTime = now + band.delay
            sweep.repeatCount = .infinity
            sweep.timingFunction = CAMediaTimingFunction(name: .linear)
            sweep.isRemovedOnCompletion = false
            band.sheen.add(sweep, forKey: "echo.scan.sweep")
        }
    }
}

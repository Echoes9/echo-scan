import Foundation
import CoreGraphics
import ImageIO
import AppKit

// MARK: - 错误

struct ScanFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func scanFail(_ message: String) -> ScanFailure { ScanFailure(message: message) }

/// eSCL 服务存在但本机未实现 ScanJobs（例如部分 HP 固件）——用于回退到 WSD
struct ESCLUnsupportedError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - 扫描结果（待确认保存）

/// 一次扫描取回、但尚未写入本地磁盘的结果。
///
/// 暂存到临时目录的一页：扫描过程中按目标格式逐页编码暂存（pdf 为单页 PDF，jpg/png 为对应图片），
/// 内存中不再保留整批 CGImage；用户确认保存后才把这些页移动到保存目录（PDF 逐页合并封装）。
struct StagedPage: Hashable {
    /// 原稿页序号（从 1 开始）；补扫回填后仍按原稿顺序排列
    let number: Int
    /// 临时暂存文件路径
    let url: URL
}

/// 待确认的扫描结果。取回方式：扫描仪按页扫描后通过 HTTP 响应（WSD `RetrieveImage` / eSCL `NextDocument`）
/// 把图像数据直接返回给本机，打印机侧只保留临时扫描任务，不落盘保存文件。
///
/// 依据 M127/M128 的「设备页级缓存 → 按页回传 → 客户端逐页暂存/封装」三级流水模型：
/// 每页取回后立即校验、按需旋转并编码暂存到系统临时目录，随即释放位图，内存占用不随页数线性增长；
/// 保存目录在用户点击“保存”前不落任何文件；取消会立即删除临时暂存目录，异常退出遗留的暂存会在下次启动时清理。
struct PendingScan {
    let pages: [StagedPage]
    /// 扫描仪返回纯黑无效帧的原稿页序号（1 开始），这些页需要补扫
    let blackPages: [Int]
    /// 本批已取回的总帧数（有效页 + 无效帧），补扫多出来的页用它顺延编号
    let totalPages: Int
    let dpi: Int
    let format: String       // pdf | jpg | png
    let outputDir: URL
    let source: String       // platen | adf
    /// 本次（及合并进来的补扫）临时暂存目录，commit/discard 后统一清理
    let stageDirs: [URL]
    /// 色彩标识（color | gray | lineart），用于自定义命名规则里的 {color} 占位符
    var color: String = "color"

    var pageNumbers: [Int] { pages.map { $0.number } }
    var skippedBlack: Int { blackPages.count }
    var pageCount: Int { pages.count }
    var rotate180: Bool { source == "adf" }

    /// 把一次补扫的结果并回本批：
    /// - 补扫的有效页按顺序填回最早的空缺位置（如第 2、3 页）；多余的有效页顺延编号追加到末尾；
    /// - 补扫中再次出现的全黑帧，它对应的位置继续保留为“待补扫”；
    /// - 补扫没有覆盖到的旧空缺继续保留。
    func mergingRescan(_ rescan: PendingScan) -> PendingScan {
        var filled: [Int: StagedPage] = [:]
        for page in pages { filled[page.number] = page }
        var openSlots = blackPages.sorted()
        var stillMissing: [Int] = []
        var nextNumber = max(totalPages, (pageNumbers.max() ?? 0), (blackPages.max() ?? 0)) + 1

        var rescanned: [Int: StagedPage] = [:]
        for page in rescan.pages { rescanned[page.number] = page }
        let blackSet = Set(rescan.blackPages)
        let rescanFrames = max(rescan.totalPages, (rescan.pageNumbers.max() ?? 0), (rescan.blackPages.max() ?? 0))

        if rescanFrames > 0 {
            for number in 1...rescanFrames {
                if let page = rescanned[number] {
                    if !openSlots.isEmpty {
                        let slot = openSlots.removeFirst()
                        filled[slot] = StagedPage(number: slot, url: page.url)
                    } else {
                        filled[nextNumber] = StagedPage(number: nextNumber, url: page.url)
                        nextNumber += 1
                    }
                } else if blackSet.contains(number) {
                    if !openSlots.isEmpty {
                        stillMissing.append(openSlots.removeFirst())
                    } else {
                        stillMissing.append(nextNumber)
                        nextNumber += 1
                    }
                }
            }
        }
        stillMissing.append(contentsOf: openSlots)
        let orderedNumbers = filled.keys.sorted()
        var dirs = stageDirs
        for dir in rescan.stageDirs where !dirs.contains(dir) { dirs.append(dir) }
        return PendingScan(pages: orderedNumbers.compactMap { filled[$0] },
                           blackPages: Array(Set(stillMissing)).sorted(),
                           totalPages: max(totalPages, nextNumber - 1),
                           dpi: dpi, format: format, outputDir: outputDir, source: source,
                           stageDirs: dirs, color: color)
    }
}

// MARK: - 纸张尺寸

/// 支持的纸张尺寸。宽度/高度以毫米记录，按协议换算成各自单位：
/// - WSD `InputMediaSize` / `ScanRegion`：1/1000 英寸
/// - eSCL `ScanRegion`：1/300 英寸
struct PaperSize {
    let id: String
    let title: String
    let widthMM: Double
    let heightMM: Double

    init(id: String, title: String, widthMM: Double, heightMM: Double) {
        self.id = id
        self.title = title
        self.widthMM = widthMM
        self.heightMM = heightMM
    }

    /// WSD 单位：1/1000 英寸
    var wsdWidth: Int { Int((widthMM / 25.4 * 1000.0).rounded()) }
    var wsdHeight: Int { Int((heightMM / 25.4 * 1000.0).rounded()) }
    /// eSCL 单位：1/300 英寸
    var esclWidth: Int { Int((widthMM / 25.4 * 300.0).rounded()) }
    var esclHeight: Int { Int((heightMM / 25.4 * 300.0).rounded()) }

    /// 菜单标题，形如 "A4 · 210×297 mm"
    var menuTitle: String {
        "\(title) · \(Int(widthMM.rounded()))×\(Int(heightMM.rounded())) mm"
    }

    static let all: [PaperSize] = [
        PaperSize(id: "a4", title: "A4", widthMM: 210.0, heightMM: 297.0),
        PaperSize(id: "a5", title: "A5", widthMM: 148.0, heightMM: 210.0),
        PaperSize(id: "b5", title: "B5 (JIS)", widthMM: 182.0, heightMM: 257.0),
        PaperSize(id: "letter", title: "Letter", widthMM: 215.9, heightMM: 279.4),
        PaperSize(id: "legal", title: "Legal", widthMM: 215.9, heightMM: 355.6),
        PaperSize(id: "photo4x6", title: "6寸照片", widthMM: 102.0, heightMM: 152.0),
    ]

    static let fallback = PaperSize.all[0]

    /// 按 id 查纸张；未知 id 回落到 A4，保证永远有可用尺寸
    static func resolve(_ id: String) -> PaperSize {
        all.first(where: { $0.id == id }) ?? fallback
    }

}

// MARK: - 扫描参数

struct ScanOptions {
    var source: String   // platen | adf
    var color: String    // color | gray | lineart
    var dpi: Int
    var format: String   // pdf | jpg | png
    var outputDir: URL
    var paperSize: String = "a4"

    /// 本次扫描实际使用的纸张（未知 id 回落 A4）
    var paper: PaperSize { PaperSize.resolve(paperSize) }
}

// MARK: - XML 工具

func xmlFirstTag(_ xml: String, _ tag: String) -> String? {
    let pattern = "<(?:[\\w.-]+:)?\(tag)(?:\\s[^>]*)?>([^<]*)</(?:[\\w.-]+:)?\(tag)>"
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: (xml as NSString).length)),
          match.numberOfRanges > 1 else { return nil }
    return (xml as NSString).substring(with: match.range(at: 1))
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

func xmlEscape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

func xmlFaultText(_ data: Data) -> String {
    let xml = String(decoding: data, as: UTF8.self)
    let code = xmlFirstTag(xml, "Value") ?? ""
    let reason = xmlFirstTag(xml, "Text") ?? xmlFirstTag(xml, "faultstring") ?? ""
    let combined = (code + " " + reason).trimmingCharacters(in: .whitespaces)
    return combined.isEmpty ? String(xml.prefix(300)) : combined
}

// MARK: - 图像解码与文件输出

/// 一页原始帧的处理结果
enum FetchedPageOutcome {
    case failed
    case black
    case staged(StagedPage)
}

enum ImageFiles {

    static func decode(_ data: Data) -> CGImage? {
        // ShouldCache=false：解码位图不常驻在 ImageIO 缓存里，检测/编码完一页就释放，
        // 避免多页扫描时解码缓存叠加（PDF 仍可直接内嵌 JPEG 原始数据流）
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, options),
           CGImageSourceGetCount(source) > 0,
           let image = CGImageSourceCreateImageAtIndex(source, 0, options) {
            return image
        }
        if let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage { return cg }
        return nil
    }

    /// 处理一页从扫描仪取回的原始图像数据（在调用方的 autoreleasepool 中执行）：
    /// 1. 完整解码后按既有规则判定全黑无效帧（真实黑页/深色照片均已验证）；
    /// 2. 非黑页按目标格式旋转 / 编码暂存；
    /// 3. 原始帧字节在解码后立即释放，降低整页处理期间的峰值内存。
    static func processFetchedPage(_ data: inout Data, number: Int, in dir: URL, dpi: Int,
                                   format: String, rotate180: Bool,
                                   trace: ((String) -> Void)? = nil) throws -> FetchedPageOutcome {
        guard let page = decode(data) else { return .failed }
        data = Data()
        let isBlack = isAllBlack(page)
        trace?("page \(number) decoded \(page.width)x\(page.height) black=\(isBlack)")
        if isBlack { return .black }
        let staged = try stagePage(page, number: number, in: dir, dpi: dpi, format: format,
                                   rotate180: rotate180)
        return .staged(staged)
    }

    /// 将图像整体旋转 180°（进稿器进纸路径的固件输出方向与平板相反，需软件侧矫正）。
    /// 旋转失败（如内存不足以分配整幅位图）时安全回退原图，不阻断扫描流程。
    static func rotated180(_ image: CGImage) -> CGImage {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }
        guard let context = rotatedContext(for: image) else { return image }
        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        context.translateBy(x: CGFloat(width), y: CGFloat(height))
        context.rotate(by: .pi)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    /// 为旋转挑选最省内存的 8bpc 位图上下文：1200dpi A4 单页约 9921×14028 像素，
    /// 灰度用 1 字节/像素、RGB 用 4 字节/像素，避免 16bpc 或多余 alpha 通道让内存翻倍。
    private static func rotatedContext(for image: CGImage) -> CGContext? {
        let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let hasAlpha = imageHasAlpha(image)
        let bitmapInfo: UInt32
        switch space.model {
        case .monochrome:
            bitmapInfo = hasAlpha ? CGImageAlphaInfo.premultipliedLast.rawValue
                                  : CGImageAlphaInfo.none.rawValue
        case .rgb:
            bitmapInfo = hasAlpha ? CGImageAlphaInfo.premultipliedLast.rawValue
                                  : CGImageAlphaInfo.noneSkipLast.rawValue
        default:
            bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        }
        if let context = CGContext(data: nil, width: image.width, height: image.height,
                                   bitsPerComponent: 8, bytesPerRow: 0,
                                   space: space, bitmapInfo: bitmapInfo) {
            return context
        }
        // 色彩空间不受支持（如 CMYK、索引色）时回退到 sRGB 位图
        return CGContext(data: nil, width: image.width, height: image.height,
                         bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// 源图是否带 alpha 通道（扫描图基本都不带）。
    private static func imageHasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    // MARK: 全黑页检测

    /// 判定一页是否为“全黑页”（设备未就绪/进稿器空转时返回的坏帧）。
    ///
    /// 做法：把图像绘制到最长边不超过 64 像素的 8bpc 灰度小图采样，
    /// 与像素格式无关——8bpp 灰度、32bpp 彩色、1bpp 黑白解码后都会落到同一个灰度缓冲区。
    /// 判据：≥97% 采样像素 ≤48、亮像素（≥96）≤1.5% 且平均亮度 ≤8（比纯黑稍放宽以容忍白边，
    /// 但平均亮度卡得很低，避免把深色照片/暗底文稿误判为黑帧）。
    /// 允许一侧细白边（见下方说明），宁可漏判也不误丢用户的正常页面。
    static func isAllBlack(_ image: CGImage) -> Bool {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return false }
        let maxSide = 64
        let longest = max(width, height)
        let scale = longest > maxSide ? Double(maxSide) / Double(longest) : 1.0
        let sampleWidth = max(1, Int((Double(width) * scale).rounded()))
        let sampleHeight = max(1, Int((Double(height) * scale).rounded()))

        var pixels = [UInt8](repeating: 255, count: sampleWidth * sampleHeight)
        let gray = CGColorSpaceCreateDeviceGray()
        let checked: Bool? = pixels.withUnsafeMutableBytes { buffer -> Bool? in
            guard let base = buffer.baseAddress,
                  let context = CGContext(data: base, width: sampleWidth, height: sampleHeight,
                                          bitsPerComponent: 8, bytesPerRow: sampleWidth,
                                          space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return nil
            }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight))
            return true
        }
        guard checked == true else { return false }

        // 判定阈值：全黑页 = 绝大多数采样像素接近纯黑，且几乎没有亮像素。
        // 实测 M128fn 进稿器空转时返回的全黑帧并不是“绝对全黑”：整页约 0.2% 的像素
        // （图像一侧几像素宽的白边）是纯白，降采样到 64px 后该边缘像素会升到 30~50。
        // 旧阈值（99% ≤16 且最亮 ≤24）会漏判这种帧，导致黑页被当成正常页保存。
        // 正常文稿/照片亮部占比远高于 1.5%，不会被误判；平均亮度门槛进一步兜底。
        let darkThreshold: UInt8 = 48
        let brightThreshold: UInt8 = 96
        var dark = 0
        var bright = 0
        var sum = 0
        for value in pixels {
            sum += Int(value)
            if value <= darkThreshold { dark += 1 }
            if value >= brightThreshold { bright += 1 }
        }
        let total = pixels.count
        let mean = Double(sum) / Double(total)
        return dark * 100 >= total * 97 && bright * 200 <= total * 3 && mean <= 8
    }

    // MARK: 输出路径

    /// 统一的文件名时间戳（scan-<yyyyMMdd-HHmmss>）
    static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    // MARK: 逐页暂存（临时目录）

    /// 创建本次扫描专用的临时暂存目录（系统临时目录内，不触碰保存目录）
    static func makeStageDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-scan-stage-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw scanFail("无法创建临时暂存目录：\(error.localizedDescription)")
        }
        return dir
    }

    /// 删除若干暂存目录（扫描失败 / 取消 / 保存完成后清理）
    static func removeStageDirs(_ dirs: [URL]) {
        for dir in dirs {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// 放弃待确认的扫描结果：删除所有临时暂存文件，不在保存目录留下任何文件
    static func discard(_ pending: PendingScan) {
        removeStageDirs(pending.stageDirs)
    }

    /// 启动时清理上次异常退出遗留的暂存目录（只清理 1 小时前的，避免误删正在进行的扫描）
    static func purgeStaleStaging() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: fm.temporaryDirectory,
                                                      includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: []) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for item in items where item.lastPathComponent.hasPrefix("echo-scan-stage-") {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? Date()
            if modified < cutoff { try? fm.removeItem(at: item) }
        }
    }

    /// 把一页有效图像按目标格式暂存到临时目录：
    /// - pdf → 写成一页的 PDF（页面尺寸按像素 × 72/dpi，混合方向不拉伸），确认时按页序合并；
    /// - jpg → 按原质量（0.9）编码为 JPEG，确认时直接移动，不再二次编码；
    /// - png → 编码为 PNG。
    /// `rotate180` 为真（进稿器）时先旋转 180° 再编码。函数返回后位图即可释放，
    /// 内存中不再累积整批页面。
    static func stagePage(_ image: CGImage, number: Int, in dir: URL, dpi: Int, format: String,
                          rotate180: Bool) throws -> StagedPage {
        switch format {
        case "pdf":
            // PDF 直接在页面绘制时旋转 180°，不再额外生成一张旋转后的整页位图（省一份整页内存）
            let url = dir.appendingPathComponent("page-\(number).pdf")
            try writeSinglePagePDF(image, dpi: dpi, rotate180: rotate180, to: url)
            return StagedPage(number: number, url: url)
        case "jpg", "png":
            let page = rotate180 ? rotated180(image) : image
            let isJPEG = format == "jpg"
            let url = dir.appendingPathComponent("page-\(number).\(isJPEG ? "jpg" : "png")")
            // 用 ImageIO 直接编码到文件：不经过 NSBitmapImageRep 的整页副本，也不把编码结果先攒成 Data
            let type = (isJPEG ? "public.jpeg" : "public.png") as CFString
            let properties: CFDictionary? = isJPEG
                ? [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
                : nil
            try writeStageImage(page, type: type, properties: properties, to: url)
            return StagedPage(number: number, url: url)
        default:
            throw scanFail("不支持的输出格式：\(format)")
        }
    }

    private static func writeStageImage(_ image: CGImage, type: CFString, properties: CFDictionary?,
                                        to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
            throw scanFail("暂存扫描页失败：无法创建图像文件。")
        }
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.size] as? Int ?? 0) > 0 else {
            throw scanFail("暂存扫描页失败：图像文件没有写入内容。")
        }
    }

    private static func pageBox(for image: CGImage, dpi: Int) -> CGRect {
        let safeDPI = max(1, dpi)
        let width = max(1.0, CGFloat(image.width) * 72.0 / CGFloat(safeDPI))
        let height = max(1.0, CGFloat(image.height) * 72.0 / CGFloat(safeDPI))
        return CGRect(x: 0, y: 0, width: width, height: height)
    }

    private static func writeSinglePagePDF(_ image: CGImage, dpi: Int, rotate180: Bool, to url: URL) throws {
        var box = pageBox(for: image, dpi: dpi)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw scanFail("暂存扫描页失败：无法写入临时 PDF。")
        }
        let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        let pageInfo = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
        context.beginPDFPage(pageInfo)
        if rotate180 {
            // 与 rotated180(image) 等价：原点平移到右上角后旋转 180°
            context.translateBy(x: box.width, y: box.height)
            context.rotate(by: .pi)
            context.draw(image, in: CGRect(origin: .zero, size: box.size))
        } else {
            context.draw(image, in: box)
        }
        context.endPDFPage()
        context.closePDF()
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.size] as? Int ?? 0) > 0 else {
            throw scanFail("暂存扫描页失败：临时 PDF 没有写入内容。")
        }
    }

    // MARK: 确认保存（把暂存页正式写入保存目录）

    /// 把待确认的暂存页写入保存目录（用户点击“保存”确认后调用）：
    /// - 保存目录按设置窗口的「整理方式」确定：目标路径 / 目标路径/yyyy-MM-dd / 目标路径/项目名；
    /// - 文件名按自定义命名规则（模板 + 占位符）生成，同目录重名自动追加 -2、-3…；
    /// - jpg/png：逐页移动到保存目录；pdf：把各页的单页 PDF 逐页合并为一个文件（页面内容不二次编码）。
    /// `settings` 与 `date` 由确认弹窗传入，保证弹窗预览的目录与文件名与实际写入一致；
    /// 不传时使用当前设置与当前时间。模板使用 `{seq}`（当天连续编号）时，只有文件全部写入成功
    /// 才推进计数器（`defaults` 供测试注入隔离的 UserDefaults）。无论成功还是失败都会清理临时暂存目录。
    static func commit(_ pending: PendingScan, settings: OutputSettings? = nil, date: Date = Date(),
                       defaults: UserDefaults = .standard) throws -> [URL] {
        defer { discard(pending) }
        let ordered = pending.pages.sorted { $0.number < $1.number }
        guard !ordered.isEmpty else {
            throw scanFail("没有可保存的扫描页。")
        }
        let outputSettings = settings ?? OutputSettings.load()
        let dir = outputSettings.destination(for: pending.outputDir, date: date)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw scanFail("无法创建保存目录：\(dir.path)（请检查目录权限或换一个保存位置）")
        }
        let usesSequence = outputSettings.usesSequenceToken
        let sequenceStart = usesSequence ? OutputSettings.nextSequence(for: date, defaults: defaults) : 1
        let context = NamingContext(date: date, dpi: pending.dpi, color: pending.color,
                                    source: pending.source, pages: ordered.count,
                                    sequence: sequenceStart)

        switch pending.format {
        case "pdf":
            let base = outputSettings.baseNames(format: "pdf", context: context).first ?? "scan"
            let url = uniqueURL(dir.appendingPathComponent("\(base).pdf"))
            try assemblePDF(pages: ordered, to: url)
            if usesSequence {
                OutputSettings.advanceSequence(by: 1, for: date, defaults: defaults)
            }
            return [url]
        case "jpg", "png":
            let ext = pending.format == "jpg" ? "jpg" : "png"
            let bases = outputSettings.baseNames(format: pending.format, context: context)
            var outputs: [URL] = []
            for (index, page) in ordered.enumerated() {
                let base = index < bases.count ? bases[index] : "scan-\(timestamp())-\(index + 1)"
                let url = uniqueURL(dir.appendingPathComponent("\(base).\(ext)"))
                try moveVerified(from: page.url, to: url)
                outputs.append(url)
            }
            if usesSequence {
                OutputSettings.advanceSequence(by: outputs.count, for: date, defaults: defaults)
            }
            return outputs
        default:
            throw scanFail("不支持的输出格式：\(pending.format)")
        }
    }

    /// 合并暂存的单页 PDF：单页直接移动；多页用 CGPDFDocument 逐页 drawPDFPage 封装，
    /// 页面内容原样保留（图像不重新压缩），峰值内存与页数无关。
    private static func assemblePDF(pages: [StagedPage], to url: URL) throws {
        if pages.count == 1 {
            try moveVerified(from: pages[0].url, to: url)
            return
        }
        guard let firstDoc = CGPDFDocument(pages[0].url as CFURL), let firstPage = firstDoc.page(at: 1) else {
            throw scanFail("暂存页已损坏，无法生成 PDF。")
        }
        var box = firstPage.getBoxRect(.mediaBox)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw scanFail("PDF 保存失败：\(url.path)。请确认保存目录可写（若系统询问访问“文稿”文件夹请点允许）。")
        }
        for page in pages {
            try autoreleasepool {
                guard let doc = CGPDFDocument(page.url as CFURL), let pdfPage = doc.page(at: 1) else {
                    context.closePDF()
                    try? FileManager.default.removeItem(at: url)
                    throw scanFail("暂存页已损坏，无法生成 PDF。")
                }
                var pageBox = pdfPage.getBoxRect(.mediaBox)
                let boxData = Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size)
                let pageInfo = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
                context.beginPDFPage(pageInfo)
                context.drawPDFPage(pdfPage)
                context.endPDFPage()
            }
        }
        context.closePDF()
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.size] as? Int ?? 0) > 0 else {
            try? FileManager.default.removeItem(at: url)
            throw scanFail("PDF 保存失败：\(url.path)。请确认保存目录可写（若系统询问访问“文稿”文件夹请点允许）。")
        }
    }

    /// 把 URLSession 下载完成的系统临时文件收编到本次扫描的暂存目录（同卷移动，失败回退复制后删除）。
    static func adoptDownloadedFile(from tempURL: URL, to destination: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        do {
            try fm.moveItem(at: tempURL, to: destination)
        } catch {
            do {
                try fm.copyItem(at: tempURL, to: destination)
                try? fm.removeItem(at: tempURL)
            } catch {
                try? fm.removeItem(at: tempURL)
                throw error
            }
        }
    }

    /// 把暂存文件移动到最终路径并确认非空；跨卷移动失败时回退为复制后删除源文件。
    private static func moveVerified(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        do {
            try fm.moveItem(at: source, to: destination)
        } catch {
            do {
                try fm.copyItem(at: source, to: destination)
                try? fm.removeItem(at: source)
            } catch {
                throw scanFail("保存失败：\(destination.lastPathComponent)（\(error.localizedDescription)）。请检查保存目录是否可写。")
            }
        }
        guard let attrs = try? fm.attributesOfItem(atPath: destination.path),
              let size = attrs[.size] as? Int, size > 0 else {
            try? fm.removeItem(at: destination)
            throw scanFail("保存失败：\(destination.lastPathComponent) 没有写入内容。")
        }
    }

    private static func uniqueURL(_ url: URL) -> URL {
        var candidate = url
        var index = 2
        let ext = url.pathExtension
        let base = url.deletingPathExtension()
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = base.appendingPathExtension("\(index)").appendingPathExtension(ext)
            index += 1
        }
        return candidate
    }
}

// MARK: - WSD Scan 驱动（支持 WSD/WS-Scan 的网络扫描仪，不依赖厂商驱动）

/// 直接与扫描仪的 WSD Scan 服务通信：
/// 端点端口/路径由发现阶段探测得到（不写死 3911 或 /scanner），
/// 扫描前先通过标准 `GetScannerElements` 握手读取设备能力（分辨率、色彩、格式、内容类型），
/// 再按设备实际支持情况生成 `ScanTicket` 并请求兼容的传输图像格式。
final class WSDScanner {

    private static let actionPrefix = "http://schemas.microsoft.com/windows/2006/08/wdp/scan/"
    private static let wsaNS = "http://schemas.xmlsoap.org/ws/2004/08/addressing"
    private static let wsdNS = "http://schemas.microsoft.com/windows/2006/08/wdp/scan"
    private static let ownerPrefix = "echo-scan"
    private static let legacyOwnerPrefixes = ["hp-mac-scan"]
    /// 设备未提供能力信息时的通用分辨率兜底档位：只放绝大多数 WSD 扫描仪都支持的常规档位。
    /// 不把 100/200 放进来——无能力信息时原样下发非常规档位，部分设备（如 M128）会静默按更低档扫描，
    /// 导致保存的 dpi 元数据与实际像素不符；非常规档位只在设备能力列表/范围明确支持时才下发。
    private static let defaultResolutions = [75, 150, 300, 600, 1200]

    let host: String
    let port: Int
    let path: String
    private let scannerURL: URL
    /// 能力协商结果缓存（同一台设备同一进程内复用，避免每次扫描都重新 GetScannerElements）
    private let cacheLock = NSLock()
    private var cachedCapabilities: Capabilities?

    init(host: String, port: Int = 3911, path: String = "/scanner") {
        self.host = host
        self.port = port
        let normalized = path.isEmpty ? "/scanner" : (path.hasPrefix("/") ? path : "/" + path)
        self.path = normalized
        self.scannerURL = URL(string: "http://\(host):\(port)\(normalized)")!
    }

    struct JobInfo {
        let id: String
        let token: String
    }

    // MARK: 能力协商（WS-Scan GetScannerElements）

    /// 从 GetScannerElements 响应解析出的设备能力（缺省字段按通用兜底处理）
    struct Capabilities {
        var scannerName: String?
        var formats: [String] = []
        var contentTypes: [String] = []
        var defaultFormat: String?
        var platenResolutions: [Int] = []
        var adfResolutions: [Int] = []
        var platenColors: [String] = []
        var adfColors: [String] = []
        var supportsPlaten = false
        var supportsAdf = false
    }

    /// 解析后的扫描票据参数
    struct ResolvedTicket {
        let source: String
        let colorValue: String
        let dpi: Int
        let format: String        // 协议传输格式：dib / jpeg / png / tiff
        let contentType: String
        let mediaWidth: Int       // 1/1000 英寸
        let mediaHeight: Int
    }

    /// 标准 WS-Scan 能力查询：ScannerDescription / ScannerConfiguration / ScannerStatus / DefaultScanTicket。
    /// 设备不支持或超时返回 nil，调用方回退到通用默认值。
    func fetchCapabilities(timeout: TimeInterval = 4) async -> Capabilities? {
        let names = ["wscn:ScannerDescription", "wscn:ScannerConfiguration", "wscn:ScannerStatus", "wscn:DefaultScanTicket"]
        let requested = names.map { "<sca:Name>\($0)</sca:Name>" }.joined()
        let body = "<sca:GetScannerElementsRequest><sca:RequestedElements>\(requested)</sca:RequestedElements></sca:GetScannerElementsRequest>"
        guard let (status, data) = try? await post("GetScannerElements", body: body, timeout: timeout),
              status == 200 else { return nil }
        return Self.parseCapabilities(String(decoding: data, as: UTF8.self))
    }

    /// 带缓存的能力查询：首次成功后记住结果，后续扫描/预热直接复用
    private func capabilities() async -> Capabilities? {
        cacheLock.lock()
        if let cached = cachedCapabilities {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let fetched = await fetchCapabilities()
        if let fetched {
            cacheLock.lock()
            cachedCapabilities = fetched
            cacheLock.unlock()
        }
        return fetched
    }

    /// 兼容任意命名空间前缀的简单 XML 块 / 列表提取（不依赖第三方库）
    private static func xmlBlock(_ xml: String, _ tag: String) -> String? {
        let pattern = "<(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = xml as NSString
        guard let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func xmlAllValues(_ xml: String, _ tag: String) -> [String] {
        let pattern = "<(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))(?:\\s[^>]*)?>([^<]*)</(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = xml as NSString
        return regex.matches(in: xml, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func normalizeFormat(_ raw: String) -> String {
        let value = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if value.contains("jpeg") || value == "jpg" { return "jpeg" }
        if value.contains("png") { return "png" }
        if value.contains("tif") { return "tiff" }
        if value.contains("dib") || value.contains("bmp") { return "dib" }
        return value
    }

    private static func resolutions(in block: String, containerTag: String) -> [Int] {
        guard let container = xmlBlock(block, containerTag) else { return [] }
        let widthBlock = xmlBlock(container, "Widths") ?? container
        let values = xmlAllValues(widthBlock, "Width").compactMap { Int($0) }
            .filter { $0 >= 50 && $0 <= 2400 }
        return Array(Set(values)).sorted()
    }

    private static func colors(in block: String, containerTag: String) -> [String] {
        guard let container = xmlBlock(block, containerTag) else { return [] }
        return xmlAllValues(container, "ColorEntry").filter { !$0.isEmpty }
    }

    static func parseCapabilities(_ xml: String) -> Capabilities? {
        guard xml.contains("ScannerElements") || xml.contains("ScannerConfiguration") else { return nil }
        var caps = Capabilities()
        if let description = xmlBlock(xml, "ScannerDescription"),
           let name = xmlFirstTag(description, "ScannerName")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            caps.scannerName = name
        }
        if let config = xmlBlock(xml, "ScannerConfiguration") {
            if let device = xmlBlock(config, "DeviceSettings") {
                let rawFormats = xmlAllValues(device, "FormatValue").map(normalizeFormat).filter { !$0.isEmpty }
                caps.formats = Array(Set(rawFormats)).sorted()
                caps.contentTypes = xmlAllValues(device, "ContentTypeValue")
            }
            if let platen = xmlBlock(config, "Platen") {
                caps.supportsPlaten = true
                caps.platenResolutions = resolutions(in: platen, containerTag: "PlatenResolutions")
                caps.platenColors = colors(in: platen, containerTag: "PlatenColor")
            }
            if let adf = xmlBlock(config, "ADF") {
                caps.supportsAdf = true
                caps.adfResolutions = resolutions(in: adf, containerTag: "ADFResolutions")
                caps.adfColors = colors(in: adf, containerTag: "ADFColor")
            }
        }
        if let ticket = xmlBlock(xml, "DefaultScanTicket"),
           let raw = xmlFirstTag(ticket, "Format") {
            let format = normalizeFormat(raw)
            if !format.isEmpty { caps.defaultFormat = format }
        }
        if caps.formats.isEmpty, let fallback = caps.defaultFormat { caps.formats = [fallback] }
        let hasAny = !caps.formats.isEmpty || !caps.contentTypes.isEmpty
            || !caps.platenResolutions.isEmpty || !caps.adfResolutions.isEmpty
            || !caps.platenColors.isEmpty || !caps.adfColors.isEmpty
        return hasAny ? caps : nil
    }

    private static func supportedResolutions(source: String, caps: Capabilities?) -> [Int] {
        if source == "adf", let list = caps?.adfResolutions, !list.isEmpty { return list }
        if source == "platen", let list = caps?.platenResolutions, !list.isEmpty { return list }
        if let list = caps?.platenResolutions, !list.isEmpty { return list }
        if let list = caps?.adfResolutions, !list.isEmpty { return list }
        return defaultResolutions
    }

    /// 取最接近用户请求的设备支持档位（距离相同取较高档）；无能力信息时沿用通用档位
    private static func resolveDPI(_ requested: Int, source: String, caps: Capabilities?) -> Int {
        let list = supportedResolutions(source: source, caps: caps)
        return list.min(by: { a, b in
            let da = abs(a - requested), db = abs(b - requested)
            return da != db ? da < db : a > b
        }) ?? requested
    }

    private static func requestedColorValue(_ option: String) -> String {
        switch option {
        case "color": return "RGB24"
        case "lineart": return "BlackAndWhite1"
        default: return "Grayscale8"
        }
    }

    private static func resolveColor(_ option: String, source: String, caps: Capabilities?) -> String {
        let want = requestedColorValue(option)
        let supported: [String]
        if source == "adf", let list = caps?.adfColors, !list.isEmpty {
            supported = list
        } else if source == "platen", let list = caps?.platenColors, !list.isEmpty {
            supported = list
        } else {
            supported = []
        }
        guard !supported.isEmpty, !supported.contains(want) else { return want }
        for candidate in [want, "Grayscale8", "RGB24", "BlackAndWhite1"] where supported.contains(candidate) {
            return candidate
        }
        return supported[0]
    }

    private static func resolveFormat(caps: Capabilities?) -> String {
        let supported = caps?.formats.filter { !$0.isEmpty } ?? []
        guard !supported.isEmpty else { return caps?.defaultFormat ?? "dib" }
        // 回传效率优先：设备支持压缩格式时用 JPEG/PNG（体积远小于未压缩 DIB，回传更快）；
        // 只有仅支持 DIB 的设备才用 DIB（如 M127/M128 只声明 dib）。都不匹配时用设备列出的第一个。
        for preferred in ["jpeg", "png", "dib", "tiff"] {
            if supported.contains(preferred) { return preferred }
        }
        return supported[0]
    }

    private static func resolveContentType(caps: Capabilities?) -> String {
        let supported = caps?.contentTypes ?? []
        guard !supported.isEmpty else { return "Photo" }
        for preferred in ["Photo", "Auto", "Text", "Mixed", "Halftone"] {
            if let hit = supported.first(where: { $0.caseInsensitiveCompare(preferred) == .orderedSame }) {
                return hit
            }
        }
        return supported[0]
    }

    private static func resolveTicket(_ opt: ScanOptions, caps: Capabilities?) -> ResolvedTicket {
        let source = opt.source == "platen" ? "platen" : "adf"
        let paper = opt.paper
        return ResolvedTicket(source: source,
                              colorValue: resolveColor(opt.color, source: source, caps: caps),
                              dpi: resolveDPI(opt.dpi, source: source, caps: caps),
                              format: resolveFormat(caps: caps),
                              contentType: resolveContentType(caps: caps),
                              mediaWidth: paper.wsdWidth,
                              mediaHeight: paper.wsdHeight)
    }

    private static func documentExtension(for format: String) -> String {
        switch format {
        case "jpeg": return "JPG"
        case "png": return "PNG"
        case "tiff": return "TIF"
        default: return "BMP"
        }
    }

    // MARK: 对外入口

    /// 预建任务：等待空闲 → CreateScanJob（可提前在后台调用，点击扫描时直接取图）
    func prepareJob(_ opt: ScanOptions) async throws -> JobInfo {
        // 与 scan 路径一致：按设备能力协商分辨率/色彩/格式后再建任务，避免预热与正式扫描参数不一致
        let caps = await capabilities()
        let ticket = Self.resolveTicket(opt, caps: caps)
        try await waitUntilFree()
        let job = try await createJob(ticket)
        return JobInfo(id: job.id, token: job.token)
    }

    func scan(_ opt: ScanOptions, progress: @escaping (String) -> Void,
              prepared: JobInfo? = nil) async throws -> PendingScan {
        let caps = await capabilities()
        let ticket = Self.resolveTicket(opt, caps: caps)
        let dpi = ticket.dpi
        var effective = opt
        effective.dpi = dpi

        var job = prepared
        if job == nil {
            progress("正在准备扫描仪…")
            try await waitUntilFree()
            progress("正在创建扫描任务…")
            let created = try await createJob(ticket)
            job = JobInfo(id: created.id, token: created.token)
        }
        guard let currentJob = job else { throw scanFail("创建扫描任务失败。") }

        // 三级流水（设备按页缓存 → 逐页回传 → 本机逐页暂存，内存只保留当前页）：
        // 取回一页 → 校验黑帧 → 立即按目标格式旋转/编码暂存到临时目录并释放位图，
        // 确认前不写保存目录；内存只保留当前页，不随页数累积。
        //
        // 预取流水线：收到上一页的响应后立刻发出下一页的 RetrieveImage 请求，再回头对
        // 本页做 MTOM 提取、解码、黑页检测与暂存。扫描仪收到该请求才开始送入/扫描下一张纸，
        // 这样应用侧处理时间与进纸、扫描下一张的时间重叠，不再叠加到两张纸的间隔上。
        let stageDir = try ImageFiles.makeStageDir()
        var staged: [StagedPage] = []
        var blackPages: [Int] = []
        var retrieved = 0    // 取到的帧数（含无效的全黑帧）
        let multiPage = effective.source != "platen"
        let baseTimeout: TimeInterval = dpi <= 300 ? 60 : (dpi <= 600 ? 180 : 400)
        var prefetch: Task<RetrievedPage, Error>?

        // 诊断开关（默认全部关闭，不影响正常流程）：
        // ECHO_SCAN_PAGE_DELAY_MS：下一页 RetrieveImage 发出前的等待毫秒数（验证固件时序）；
        // ECHO_SCAN_TRACE=1：把每页请求/响应/黑帧判定的时间戳打到 stderr。
        let env = ProcessInfo.processInfo.environment
        let pageDelayMS = env["ECHO_SCAN_PAGE_DELAY_MS"].flatMap(Int.init) ?? 0
        let traceEnabled = env["ECHO_SCAN_TRACE"] != nil
        let traceStart = Date()
        trace("scan start host=\(host):\(port)\(path) source=\(ticket.source) color=\(ticket.colorValue) dpi=\(dpi) transport=\(ticket.format) contentType=\(ticket.contentType) paper=\(effective.paperSize) job=\(currentJob.id)")
        func trace(_ message: String) {
            guard traceEnabled else { return }
            let line = String(format: "[%.3f] %@\n", Date().timeIntervalSince(traceStart), message)
            FileHandle.standardError.write(Data(line.utf8))
        }
        if let caps {
            trace("wsd caps platenRes=\(caps.platenResolutions) adfRes=\(caps.adfResolutions) formats=\(caps.formats) platenColor=\(caps.platenColors) adfColor=\(caps.adfColors)")
        } else {
            trace("wsd caps unavailable, fallback resolutions=\(Self.defaultResolutions)")
        }

        func launchRetrieve(pageIndex: Int) -> Task<RetrievedPage, Error> {
            let timeout = pageIndex == 0 ? baseTimeout : min(baseTimeout, 60)
            let jobID = currentJob.id, token = currentJob.token
            let fileExtension = Self.documentExtension(for: ticket.format)
            let destination = stageDir.appendingPathComponent("response-\(pageIndex + 1).part")
            trace("request page \(pageIndex + 1) launch (delay=\(pageDelayMS)ms, ImagesToTransfer=\(env["ECHO_SCAN_IMAGES_TO_TRANSFER"] ?? "0"))")
            return Task {
                if pageIndex > 0, pageDelayMS > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(pageDelayMS) * 1_000_000)
                }
                let page = try await retrieveToFile(jobID: jobID, token: token, timeout: timeout,
                                                    fileExtension: fileExtension, destination: destination)
                var byteCount = page.errorBody.count
                if let fileURL = page.fileURL,
                   let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size]) as? Int {
                    byteCount = size
                }
                trace("response page \(pageIndex + 1) status=\(page.status) bytes=\(byteCount)")
                return page
            }
        }

        defer { prefetch?.cancel() }
        do {
            pageLoop: while true {
                progress(retrieved == 0 ? "正在扫描…" : "正在取回第 \(retrieved + 1) 页…")
                let page: RetrievedPage
                do {
                    let task = prefetch ?? launchRetrieve(pageIndex: retrieved)
                    prefetch = nil
                    page = try await task.value
                } catch let error as URLError where error.code == .timedOut {
                    if retrieved > 0 { break pageLoop }
                    throw scanFail("取回扫描图像超时，请确认扫描仪在线后重试。")
                }
                if page.status == 200, let responseFile = page.fileURL {
                    // 先发下一页请求，再处理本页（提取 / 解码 / 黑页检测 / 暂存）
                    if multiPage && retrieved + 1 < 99 {
                        prefetch = launchRetrieve(pageIndex: retrieved + 1)
                    }
                    // 回传响应已边收边写入暂存目录：映射读取 multipart 并提取图像部分，随后立即删除原始响应文件
                    var raw: Data
                    do {
                        let mapped = try Data(contentsOf: responseFile, options: .mappedIfSafe)
                        raw = try Self.extractImage(mapped)
                    } catch {
                        try? FileManager.default.removeItem(at: responseFile)
                        if retrieved == 0 {
                            throw scanFail("扫描仪返回的数据里没有图像内容。")
                        }
                        break pageLoop
                    }
                    try? FileManager.default.removeItem(at: responseFile)
                    if let dumpDir = env["ECHO_SCAN_DUMP_DIR"] {
                        let url = URL(fileURLWithPath: dumpDir).appendingPathComponent("frame-\(retrieved + 1).bin")
                        try? raw.write(to: url)
                    }
                    // 每页都在独立的 autoreleasepool 中检测、解码并编码暂存；返回后位图与中间对象立即释放
                    let result: FetchedPageOutcome = try autoreleasepool {
                        try ImageFiles.processFetchedPage(&raw, number: retrieved + 1, in: stageDir,
                                                          dpi: dpi, format: effective.format,
                                                          rotate180: ticket.source == "adf",
                                                          trace: trace)
                    }
                    switch result {
                    case .failed:
                        if retrieved == 0 {
                            throw scanFail("扫描图像解码失败。")
                        }
                        break pageLoop
                    case .black:
                        // 扫描仪把有内容的原稿扫成了纯黑帧：不能当正常页保存，也不能悄悄丢掉，
                        // 记录它在本批中的位置，结束后提示用户重新放入这几页补扫。
                        retrieved += 1
                        blackPages.append(retrieved)
                        progress("已发现 \(blackPages.count) 页全黑无效帧…")
                    case .staged(let stagedPage):
                        retrieved += 1
                        staged.append(stagedPage)
                        trace("page \(retrieved) staged \(stagedPage.url.lastPathComponent)")
                    }
                    if effective.source == "platen" || retrieved >= 99 { break pageLoop }
                    continue
                }
                // 关键：ADF 已取到页后，任何非 200 响应都视为“没有更多页”正常结束，
                // 不同固件的结束文案不一致，不能因为文案不匹配把已扫到的页全部丢弃。
                if retrieved > 0 { break }
                let fault = xmlFaultText(page.errorBody)
                if effective.source == "adf" {
                    throw scanFail("扫描仪没有返回图像（可能进稿器缺纸或卡纸）：\(fault)")
                }
                throw scanFail("取回扫描图像失败（HTTP \(page.status)）：\(fault)")
            }
        } catch {
            prefetch?.cancel()
            ImageFiles.removeStageDirs([stageDir])
            await cancelJob(currentJob.id)
            throw error
        }
        prefetch?.cancel()
        await cancelJob(currentJob.id)

        guard !staged.isEmpty else {
            ImageFiles.removeStageDirs([stageDir])
            if !blackPages.isEmpty {
                throw scanFail("扫描仪返回的页面全是无效全黑帧（可能未就绪或进稿器走纸异常），请检查后重试。")
            }
            throw scanFail("没有取到任何扫描页。")
        }

        return PendingScan(pages: staged, blackPages: blackPages,
                           totalPages: retrieved, dpi: dpi, format: effective.format,
                           outputDir: effective.outputDir, source: effective.source,
                           stageDirs: [stageDir], color: effective.color)
    }

    // MARK: 协议实现

    private func envelope(_ action: String, _ body: String) -> Data {
        let message = """
        <?xml version="1.0" encoding="UTF-8"?>
        <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:a="\(Self.wsaNS)" xmlns:sca="\(Self.wsdNS)" xmlns:wscn="\(Self.wsdNS)">
        <s:Header>
        <a:Action s:mustUnderstand="1">\(action)</a:Action>
        <a:MessageID>urn:uuid:\(UUID().uuidString.lowercased())</a:MessageID>
        <a:To s:mustUnderstand="1">\(scannerURL.absoluteString)</a:To>
        <a:ReplyTo><a:Address>http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</a:Address></a:ReplyTo>
        </s:Header>
        <s:Body>\(body)</s:Body>
        </s:Envelope>
        """
        return Data(message.utf8)
    }

    private func post(_ action: String, body: String, timeout: TimeInterval) async throws -> (Int, Data) {
        let fullAction = Self.actionPrefix + action
        var request = URLRequest(url: scannerURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/soap+xml; charset=utf-8; action=\"\(fullAction)\"",
                         forHTTPHeaderField: "Content-Type")
        request.setValue("WSDAPI", forHTTPHeaderField: "User-Agent")
        request.httpBody = envelope(fullAction, body)
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    struct ActiveJob {
        let id: String
        let owner: String
    }

    private func activeJobs() async -> [ActiveJob]? {
        for _ in 0..<2 {
            do {
                let (status, data) = try await post("GetActiveJobs", body: "<sca:GetActiveJobsRequest/>", timeout: 5)
                guard status == 200 else { return [] }
                return Self.parseActiveJobs(String(decoding: data, as: UTF8.self))
            } catch {
                continue
            }
        }
        return nil
    }

    private func waitUntilFree() async throws {
        let deadline = Date().addingTimeInterval(30)
        while true {
            guard let jobs = await activeJobs() else {
                throw scanFail("扫描服务没有响应（\(host):\(port)\(path)）。请确认扫描仪已开机并与这台 Mac 在同一局域网。")
            }
            var foreign: [ActiveJob] = []
            for job in jobs {
                if Self.isAbandonedByUs(job.owner) {
                    await cancelJob(job.id)
                } else {
                    foreign.append(job)
                }
            }
            if foreign.isEmpty { return }
            if Date() >= deadline {
                throw scanFail("扫描仪正被其他任务占用（任务号 \(foreign[0].id)），请稍后重试。")
            }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    func cancelJob(_ jobID: String) async {
        _ = try? await post("CancelJob",
                            body: "<sca:CancelJobRequest><sca:JobId>\(jobID)</sca:JobId></sca:CancelJobRequest>",
                            timeout: 5)
    }

    private func createJob(_ ticket: ResolvedTicket) async throws -> (id: String, token: String) {
        let owner = Self.currentOwner()
        // ADF 默认 0（扫到进纸器空为止）；诊断用环境变量可改为固定张数，排查固件对 0 的处理差异
        let images = ticket.source == "platen"
            ? 1
            : (ProcessInfo.processInfo.environment["ECHO_SCAN_IMAGES_TO_TRANSFER"].flatMap(Int.init) ?? 0)
        let media: (Int, Int) = (ticket.mediaWidth, ticket.mediaHeight)
        let sourceValue = ticket.source == "platen" ? "Platen" : "ADF"
        let body = """
        <sca:CreateScanJobRequest><sca:ScanTicket>
        <sca:JobDescription><sca:JobName>\(owner)</sca:JobName><sca:JobOriginatingUserName>\(owner)</sca:JobOriginatingUserName><sca:JobInformation>echo-scan</sca:JobInformation></sca:JobDescription>
        <sca:DocumentParameters><sca:Format>\(ticket.format)</sca:Format><sca:ImagesToTransfer>\(images)</sca:ImagesToTransfer><sca:ContentType>\(ticket.contentType)</sca:ContentType>
        <sca:InputSize><sca:InputMediaSize><sca:Width>\(media.0)</sca:Width><sca:Height>\(media.1)</sca:Height></sca:InputMediaSize></sca:InputSize>
        <sca:InputSource>\(sourceValue)</sca:InputSource>
        <sca:MediaSides><sca:MediaFront>
        <sca:ColorProcessing>\(ticket.colorValue)</sca:ColorProcessing>
        <sca:Resolution><sca:Width>\(ticket.dpi)</sca:Width><sca:Height>\(ticket.dpi)</sca:Height></sca:Resolution>
        <sca:ScanRegion><sca:ScanRegionXOffset>0</sca:ScanRegionXOffset><sca:ScanRegionYOffset>0</sca:ScanRegionYOffset><sca:ScanRegionWidth>\(media.0)</sca:ScanRegionWidth><sca:ScanRegionHeight>\(media.1)</sca:ScanRegionHeight></sca:ScanRegion>
        </sca:MediaFront></sca:MediaSides>
        </sca:DocumentParameters>
        </sca:ScanTicket></sca:CreateScanJobRequest>
        """
        let deadline = Date().addingTimeInterval(30)
        while true {
            let (status, data) = try await post("CreateScanJob", body: body, timeout: 60)
            let text = String(decoding: data, as: UTF8.self)
            if status == 200, let id = xmlFirstTag(text, "JobId"), let token = xmlFirstTag(text, "JobToken") {
                return (id, token)
            }
            let fault = xmlFaultText(data)
            if status >= 500, fault.contains("NotAcceptingJobs"), Date() < deadline {
                try await Task.sleep(nanoseconds: 500_000_000)
                continue
            }
            throw scanFail("创建扫描任务失败（HTTP \(status)）：\(fault)")
        }
    }

    /// 一页 RetrieveImage 的流式回传结果
    struct RetrievedPage {
        let status: Int
        /// 状态 200 时：边收边落盘到暂存目录的响应文件（multipart，待提取图像）
        let fileURL: URL?
        /// 非 200 时：小体积 SOAP Fault 文本
        let errorBody: Data
    }

    private func retrieveRequest(jobID: String, token: String, timeout: TimeInterval,
                                 fileExtension: String) -> URLRequest {
        let body = """
        <sca:RetrieveImageRequest>
        <sca:DocumentDescription><sca:DocumentName>IMAGE000.\(fileExtension)</sca:DocumentName></sca:DocumentDescription>
        <sca:JobId>\(jobID)</sca:JobId>
        <sca:JobToken>\(xmlEscape(token))</sca:JobToken>
        </sca:RetrieveImageRequest>
        """
        let fullAction = Self.actionPrefix + "RetrieveImage"
        var request = URLRequest(url: scannerURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/soap+xml; charset=utf-8; action=\"\(fullAction)\"",
                         forHTTPHeaderField: "Content-Type")
        request.setValue("WSDAPI", forHTTPHeaderField: "User-Agent")
        request.httpBody = envelope(fullAction, body)
        return request
    }

    /// 按页流式回传：用下载任务把 RetrieveImage 响应边接收边写入本次扫描的暂存目录，
    /// 不在内存里缓冲整包响应；响应收完后由调用方提取图像部分并逐页暂存。
    private func retrieveToFile(jobID: String, token: String, timeout: TimeInterval,
                                fileExtension: String, destination: URL) async throws -> RetrievedPage {
        let request = retrieveRequest(jobID: jobID, token: token, timeout: timeout,
                                      fileExtension: fileExtension)
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 {
            do {
                try ImageFiles.adoptDownloadedFile(from: tempURL, to: destination)
            } catch {
                throw scanFail("保存回传图像失败：\(error.localizedDescription)")
            }
            return RetrievedPage(status: status, fileURL: destination, errorBody: Data())
        }
        let errorBody = (try? Data(contentsOf: tempURL, options: .mappedIfSafe))?.prefix(65536) ?? Data()
        try? FileManager.default.removeItem(at: tempURL)
        return RetrievedPage(status: status, fileURL: nil, errorBody: Data(errorBody))
    }

    // MARK: 任务归属

    private static func machineID() -> String {
        let name = ProcessInfo.processInfo.hostName
        var hash: UInt32 = 0x811C9DC5
        for byte in name.utf8 {
            hash = (hash ^ UInt32(byte)) &* 0x01000193
        }
        return String(format: "%08x", hash)
    }

    private static func currentOwner() -> String {
        "\(ownerPrefix)/\(machineID())/\(getpid())"
    }

    private static func isAbandonedByUs(_ owner: String) -> Bool {
        for prefix in [ownerPrefix] + legacyOwnerPrefixes {
            if owner == prefix { return true }
            let parts = owner.split(separator: "/", maxSplits: 2).map(String.init)
            guard parts.count == 3, parts[0] == prefix, parts[1] == machineID(),
                  let pid = Int32(parts[2]) else { continue }
            if pid == getpid() { return true }
            if kill(pid, 0) != 0 && errno == ESRCH { return true }
        }
        return false
    }

    private static func parseActiveJobs(_ xml: String) -> [ActiveJob] {
        var chunks: [String] = []
        let pattern = "<(?:\\w+:)?JobSummary>[\\s\\S]*?</(?:\\w+:)?JobSummary>"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = xml as NSString
            for match in regex.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
                chunks.append(ns.substring(with: match.range))
            }
        }
        if chunks.isEmpty {
            chunks = xml.components(separatedBy: "JobSummary>").filter { $0.contains("JobId>") }
        }
        var jobs: [ActiveJob] = []
        for chunk in chunks {
            guard let id = xmlFirstTag(chunk, "JobId") else { continue }
            let owner = xmlFirstTag(chunk, "JobOriginatingUserName") ?? xmlFirstTag(chunk, "JobName") ?? ""
            jobs.append(ActiveJob(id: id, owner: owner))
        }
        return jobs
    }

    // MARK: 图像提取（MTOM/XOP → BMP 数据）

    /// 在 Data 中查找字节序列（不复制整段数据）
    private static func searchBytes(_ needle: [UInt8], in data: Data, from: Data.Index) -> Range<Data.Index>? {
        guard !needle.isEmpty, from < data.endIndex else { return nil }
        return data.range(of: Data(needle), options: [], in: from..<data.endIndex)
    }

    private static func u32le(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> UInt32 {
        UInt32(raw[offset]) | (UInt32(raw[offset + 1]) << 8)
            | (UInt32(raw[offset + 2]) << 16) | (UInt32(raw[offset + 3]) << 24)
    }

    /// 校验 BMP 头并返回截断后的长度；不合法返回 nil。
    private static func bmpLength(_ data: Data) -> Int? {
        data.withUnsafeBytes { raw -> Int? in
            guard raw.count >= 54, raw[0] == 0x42, raw[1] == 0x4D else { return nil }
            let headerSize = Int(u32le(raw, 14))
            let offBits = Int(u32le(raw, 10))
            guard [40, 52, 56, 108, 124].contains(headerSize), offBits >= 54, offBits < raw.count else { return nil }
            let size = Int(u32le(raw, 2))
            return (size >= 54 && size <= raw.count) ? size : raw.count
        }
    }

    /// 把 32 位 BI_RGB 位图第 4 字节统一写成 0xFF（按 BMP 规范该字节是保留位，不是 alpha）。
    ///
    /// HP M128fn 的 WSD 扫描返回 32bpp DIB，第 4 字节并不稳定：多数页是 0xFF，
    /// 偶发页是 0x00（RGB 内容其实是完整的）。macOS 解码后按 32 位位图处理，在旋转/重绘时
    /// 会把第 4 字节当透明度——0x00 的页整页被画成透明，最终保存成纯黑页，只剩第 4 字节为
    /// 0xFF 的几条边缘白边。把该字节归一为不透明后，RGB 内容就完整保留下来。
    private static func makeOpaque32bpp(_ raw: UnsafeMutableRawBufferPointer, dibOffset: Int) -> Bool {
        guard dibOffset >= 0, dibOffset + 40 <= raw.count else { return false }
        let headerSize = Int(u32le(UnsafeRawBufferPointer(raw), dibOffset))
        guard [40, 52, 56, 108, 124].contains(headerSize) else { return false }
        let bpp = Int(raw[dibOffset + 14]) | (Int(raw[dibOffset + 15]) << 8)
        let compression = u32le(UnsafeRawBufferPointer(raw), dibOffset + 16)
        guard bpp == 32, compression == 0 else { return false }   // BI_RGB
        let width = Int(Int32(bitPattern: u32le(UnsafeRawBufferPointer(raw), dibOffset + 4)))
        let height = Int(Int32(bitPattern: u32le(UnsafeRawBufferPointer(raw), dibOffset + 8)))
        let w = abs(width), h = abs(height)
        guard w > 0, h > 0 else { return false }
        let colorsUsed = Int(u32le(UnsafeRawBufferPointer(raw), dibOffset + 32))
        let palette = colorsUsed > 0 ? colorsUsed * 4 : 0
        let start = dibOffset + headerSize + palette
        let rowBytes = w * 4   // 32bpp 行天然 4 字节对齐
        guard start >= 0, h <= (raw.count - start) / rowBytes else { return false }
        let base = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
        for row in 0..<h {
            var i = start + row * rowBytes + 3
            let end = start + (row + 1) * rowBytes
            while i < end {
                base[i] = 0xFF
                i += 4
            }
        }
        return true
    }

    /// 把 MTOM 提取出的位图数据整理成 macOS 可正确解码的 BMP（原地处理，避免多份整页拷贝）：
    /// - 带 BM 文件头：截断到声明长度，并把 32bpp 第 4 字节归一为不透明；
    /// - 无文件头 DIB：一次性拼出「14 字节 BMP 头 + 原始 DIB」并做同样的归一。
    private static func normalizeBMP(_ data: Data) -> Data? {
        if let length = bmpLength(data) {
            var bytes = data
            if length < bytes.count { bytes.removeSubrange(length..<bytes.count) }
            bytes.withUnsafeMutableBytes { raw in
                _ = makeOpaque32bpp(raw, dibOffset: 14)
            }
            return bytes
        }
        // 无文件头的 DIB：补 14 字节 BMP 文件头
        let headerInfo: (headerSize: Int, bpp: Int, colorsUsed: Int)? = data.withUnsafeBytes { raw in
            guard raw.count >= 40 else { return nil }
            let headerSize = Int(u32le(raw, 0))
            guard [40, 52, 56, 108, 124].contains(headerSize) else { return nil }
            let bpp = Int(raw[14]) | (Int(raw[15]) << 8)
            let colorsUsed = Int(u32le(raw, 32))
            return (headerSize, bpp, colorsUsed)
        }
        guard let info = headerInfo else { return nil }
        let palette = info.bpp <= 8 ? (info.colorsUsed > 0 ? info.colorsUsed : (1 << info.bpp)) * 4 : 0
        let offBits = 14 + info.headerSize + palette
        let size = UInt32(14 + data.count)
        let off = UInt32(offBits)
        var out = Data(capacity: 14 + data.count)
        out.append(contentsOf: [0x42, 0x4D,
                                UInt8(size & 0xFF), UInt8((size >> 8) & 0xFF),
                                UInt8((size >> 16) & 0xFF), UInt8((size >> 24) & 0xFF),
                                0, 0, 0, 0,
                                UInt8(off & 0xFF), UInt8((off >> 8) & 0xFF),
                                UInt8((off >> 16) & 0xFF), UInt8((off >> 24) & 0xFF)])
        out.append(data)
        out.withUnsafeMutableBytes { raw in
            _ = makeOpaque32bpp(raw, dibOffset: 14)
        }
        return out
    }

    static func extractImage(_ data: Data) throws -> Data {
        let head = data.prefix(8)
        let jpegMagic: [UInt8] = [0xFF, 0xD8]
        let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        let tiffII: [UInt8] = [0x49, 0x49, 0x2A, 0x00]
        let tiffMM: [UInt8] = [0x4D, 0x4D, 0x00, 0x2A]
        // 直接就是图像 / PDF（eSCL NextDocument 或非 multipart 响应）时原样返回
        if head.starts(with: jpegMagic) || head.starts(with: Array("%PDF".utf8))
            || head.starts(with: pngMagic) || head.starts(with: tiffII) || head.starts(with: tiffMM) {
            return data
        }

        struct PartMarker {
            let header: [UInt8]
            let magics: [[UInt8]]
            let isBMP: Bool
        }
        let crlfcrlf: [UInt8] = [13, 10, 13, 10]
        let boundary: [UInt8] = [13, 10, 45, 45]
        let markers: [PartMarker] = [
            PartMarker(header: Array("image/bmp".utf8), magics: [], isBMP: true),
            PartMarker(header: Array("image/dib".utf8), magics: [], isBMP: true),
            PartMarker(header: Array("image/jpeg".utf8), magics: [jpegMagic], isBMP: false),
            PartMarker(header: Array("image/png".utf8), magics: [pngMagic], isBMP: false),
            PartMarker(header: Array("image/tiff".utf8), magics: [tiffII, tiffMM], isBMP: false),
        ]
        for marker in markers {
            var searchFrom = data.startIndex
            while let typeRange = searchBytes(marker.header, in: data, from: searchFrom) {
                if let headerEnd = searchBytes(crlfcrlf, in: data, from: typeRange.upperBound) {
                    let start = headerEnd.upperBound
                    let end = searchBytes(boundary, in: data, from: start)?.lowerBound ?? data.endIndex
                    if start < end {
                        let part = data.subdata(in: start..<end)
                        if marker.isBMP {
                            if let bmp = normalizeBMP(part) { return bmp }
                        } else if marker.magics.contains(where: { part.starts(with: $0) }) {
                            return part
                        }
                    }
                }
                searchFrom = typeRange.upperBound
            }
        }
        // 兜底：从正文里找带合法文件头的 BMP
        var searchFrom = data.startIndex
        while let mark = searchBytes([0x42, 0x4D], in: data, from: searchFrom) {
            let part = data.subdata(in: mark.lowerBound..<data.endIndex)
            if let length = bmpLength(part) {
                let end = min(part.count, length)
                return Data(part.prefix(end))
            }
            searchFrom = mark.upperBound
        }
        throw scanFail("扫描仪返回的数据里没有图像内容。")
    }
}

// MARK: - eSCL / AirScan 驱动（通用标准协议，多数网络扫描仪支持）

final class ESCLScanner {

    let host: String
    let port: Int
    let tls: Bool
    private let session: URLSession

    init(host: String, port: Int = 80, tls: Bool = false) {
        self.host = host
        self.port = port
        self.tls = tls
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: config)
    }

    var baseURL: URL {
        URL(string: "\(tls ? "https" : "http")://\(host):\(port)")!
    }

    /// 单一来源（平板 / 进稿器）的能力，来自 ScannerCapabilities 中各自的能力块
    struct SourceCaps {
        var maxWidth: Int?
        var maxHeight: Int?
        var resolutions: [Int] = []
        var minDpi: Int?
        var maxDpi: Int?
        var stepDpi: Int?
    }

    struct Capabilities {
        var makeAndModel: String?
        var maxWidth: Int?
        var maxHeight: Int?
        var minDpi: Int?
        var maxDpi: Int?
        var stepDpi: Int?
        var supportsPlaten: Bool
        var supportsAdf: Bool
        var platen: SourceCaps?
        var adf: SourceCaps?
    }

    static func capabilitiesURL(host: String, port: Int, tls: Bool) -> URL? {
        URL(string: "\(tls ? "https" : "http")://\(host):\(port)/eSCL/ScannerCapabilities")
    }

    /// 兼容任意命名空间前缀的简单 XML 块 / 列表提取
    private static func xmlBlock(_ xml: String, _ tag: String) -> String? {
        let pattern = "<(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = xml as NSString
        guard let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func xmlAllValues(_ xml: String, _ tag: String) -> [String] {
        let pattern = "<(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))(?:\\s[^>]*)?>([^<]*)</(?:[A-Za-z0-9_]+:)?\(NSRegularExpression.escapedPattern(for: tag))>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = xml as NSString
        return regex.matches(in: xml, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func parseSource(_ block: String) -> SourceCaps {
        var source = SourceCaps()
        if let w = Int(xmlFirstTag(block, "MaxWidth") ?? ""), w >= 100 { source.maxWidth = w }
        if let h = Int(xmlFirstTag(block, "MaxHeight") ?? ""), h >= 100 { source.maxHeight = h }
        let listed = xmlAllValues(block, "XResolution").compactMap { Int($0) }.filter { $0 >= 50 && $0 <= 2400 }
        if !listed.isEmpty { source.resolutions = Array(Set(listed)).sorted() }
        if let minD = Int(xmlFirstTag(block, "XResolutionMin") ?? ""), minD >= 50 { source.minDpi = minD }
        if let maxD = Int(xmlFirstTag(block, "XResolutionMax") ?? ""), maxD >= 75, maxD <= 2400 { source.maxDpi = maxD }
        if let step = Int(xmlFirstTag(block, "XResolutionStep") ?? ""), step >= 1 { source.stepDpi = step }
        return source
    }

    /// 探测并解析 ScannerCapabilities；非 eSCL 设备返回 nil
    static func fetchCapabilities(host: String, port: Int = 80, tls: Bool = false, timeout: TimeInterval = 2.0,
                                  session: URLSession = .shared) async -> Capabilities? {
        guard let url = capabilitiesURL(host: host, port: port, tls: tls) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let xml = String(decoding: data, as: UTF8.self)
        return parseCapabilities(xml)
    }

    /// 解析 eSCL ScannerCapabilities XML（拆出便于验证与复用）
    static func parseCapabilities(_ xml: String) -> Capabilities? {
        guard xml.contains("ScannerCapabilities") else { return nil }
        var caps = Capabilities(supportsPlaten: false, supportsAdf: false)
        if let model = xmlFirstTag(xml, "MakeAndModel"), !model.isEmpty { caps.makeAndModel = model }
        caps.supportsPlaten = xml.contains("Platen")
        caps.supportsAdf = xml.contains("Adf") || xml.contains("Feeder")
        if let w = Int(xmlFirstTag(xml, "MaxWidth") ?? ""), w >= 600 { caps.maxWidth = w }
        if let h = Int(xmlFirstTag(xml, "MaxHeight") ?? ""), h >= 600 { caps.maxHeight = h }
        if let minD = Int(xmlFirstTag(xml, "XResolutionMin") ?? ""), minD >= 50 { caps.minDpi = minD }
        if let maxD = Int(xmlFirstTag(xml, "XResolutionMax") ?? ""), maxD >= 75, maxD <= 2400 { caps.maxDpi = maxD }
        if let step = Int(xmlFirstTag(xml, "XResolutionStep") ?? ""), step >= 1 { caps.stepDpi = step }

        // 分来源解析：不同设备的平板与进稿器支持的最大尺寸/分辨率可能不同
        if let platenBlock = xmlBlock(xml, "PlatenInputCaps") ?? xmlBlock(xml, "Platen") {
            caps.supportsPlaten = true
            caps.platen = parseSource(platenBlock)
        }
        if let adfRoot = xmlBlock(xml, "Adf") {
            caps.supportsAdf = true
            let adfBlock = xmlBlock(adfRoot, "AdfSimplexInputCaps")
                ?? xmlBlock(adfRoot, "AdfDuplexInputCaps") ?? adfRoot
            caps.adf = parseSource(adfBlock)
        } else if let feeder = xmlBlock(xml, "Feeder") {
            caps.supportsAdf = true
            caps.adf = parseSource(feeder)
        }
        return caps
    }

    func scan(_ opt: ScanOptions, progress: @escaping (String) -> Void) async throws -> PendingScan {
        let caps = await Self.fetchCapabilities(host: host, port: port, tls: tls, timeout: 3)

        let platen = opt.source == "platen"
        let sourceCaps = platen ? caps?.platen : caps?.adf

        // 分辨率收敛到设备支持档位：优先按来源的分辨率列表取最接近档位（同距取较高档），
        // 其次按 XResolutionMin/Max/Step 范围收敛
        var dpi = opt.dpi
        if let listed = sourceCaps?.resolutions, !listed.isEmpty {
            dpi = listed.min(by: { a, b in
                let da = abs(a - dpi), db = abs(b - dpi)
                return da != db ? da < db : a > b
            }) ?? dpi
        } else {
            let minD = sourceCaps?.minDpi ?? caps?.minDpi
            let maxD = sourceCaps?.maxDpi ?? caps?.maxDpi
            let step = sourceCaps?.stepDpi ?? caps?.stepDpi
            if let minD, dpi < minD { dpi = minD }
            if let maxD, dpi > maxD { dpi = maxD }
            if let step, step > 1 {
                let base = minD ?? 75
                let steps = max(1, Int((Double(dpi - base) / Double(step)).rounded()))
                dpi = base + steps * step
            }
        }

        // eSCL 扫描区域单位是 1/300 英寸，按所选纸张换算后再受对应来源的设备上限约束
        let paper = opt.paper
        var width = max(1, paper.esclWidth)
        var height = max(1, paper.esclHeight)
        if let maxW = sourceCaps?.maxWidth ?? caps?.maxWidth { width = min(width, maxW) }
        if let maxH = sourceCaps?.maxHeight ?? caps?.maxHeight { height = min(height, maxH) }

        let colorValue: String
        switch opt.color {
        case "color": colorValue = "RGB24"
        case "lineart": colorValue = "BlackAndWhite1"
        default: colorValue = "Grayscale8"
        }
        let sourceValue = platen ? "Platen" : "Feeder"

        let settings = """
        <?xml version="1.0" encoding="UTF-8"?>
        <scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
          <pwg:Version>2.0</pwg:Version>
          <pwg:ScanRegions>
            <pwg:ScanRegion>
              <pwg:XOffset>0</pwg:XOffset>
              <pwg:YOffset>0</pwg:YOffset>
              <pwg:Width>\(width)</pwg:Width>
              <pwg:Height>\(height)</pwg:Height>
              <pwg:ContentRegionUnits>3</pwg:ContentRegionUnits>
            </pwg:ScanRegion>
          </pwg:ScanRegions>
          <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
          <scan:DocumentFormatExt>image/jpeg</scan:DocumentFormatExt>
          <pwg:InputSource>\(sourceValue)</pwg:InputSource>
          <scan:ColorMode>\(colorValue)</scan:ColorMode>
          <scan:XResolution>\(dpi)</scan:XResolution>
          <scan:YResolution>\(dpi)</scan:YResolution>
        </scan:ScanSettings>
        """

        progress("正在创建扫描任务…")
        var createRequest = URLRequest(url: baseURL.appendingPathComponent("eSCL/ScanJobs"))
        createRequest.httpMethod = "POST"
        createRequest.httpBody = Data(settings.utf8)
        createRequest.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        createRequest.timeoutInterval = 20

        let createData: Data
        let createResponse: URLResponse
        do {
            (createData, createResponse) = try await session.data(for: createRequest)
        } catch let error as URLError where error.code == .timedOut {
            throw scanFail("连接扫描仪超时。")
        }
        let createCode = (createResponse as? HTTPURLResponse)?.statusCode ?? 0
        guard createCode == 201 || createCode == 200 else {
            if createCode == 404 || createCode == 405 || createCode == 501 {
                // 本机声明了 eSCL 但未实现扫描任务接口
                throw ESCLUnsupportedError(message: "eSCL 扫描接口不可用（HTTP \(createCode)）")
            }
            let detail = xmlFaultText(createData)
            throw scanFail("创建扫描任务失败（HTTP \(createCode)）：\(detail)")
        }
        guard let location = (createResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location"),
              let jobURL = URL(string: location, relativeTo: baseURL)?.absoluteURL else {
            throw scanFail("扫描仪没有返回任务地址。")
        }

        // 与 WSD 路径一致：逐页校验后立即旋转/编码暂存到临时目录并释放位图，确认前不写保存目录；
        // 收到上一页后先发出下一页的 NextDocument 请求，再做解码/黑页检测/暂存，
        // 让应用侧处理与扫描仪送纸、扫描下一张的时间重叠。
        let stageDir = try ImageFiles.makeStageDir()
        var staged: [StagedPage] = []
        var blackPages: [Int] = []
        var retrieved = 0    // 取到的帧数（含无效的全黑帧）
        let deadline = Date().addingTimeInterval(dpi >= 600 ? 300 : 120)
        let multiPage = !platen
        struct NextDocumentResult {
            let status: Int
            let fileURL: URL?
        }
        var prefetch: Task<NextDocumentResult, Error>?

        func launchNextDocument(pageIndex: Int) -> Task<NextDocumentResult, Error> {
            let url = jobURL.appendingPathComponent("NextDocument")
            let destination = stageDir.appendingPathComponent("response-\(pageIndex + 1).part")
            return Task {
                var request = URLRequest(url: url)
                request.timeoutInterval = 90
                let (tempURL, response) = try await session.download(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return NextDocumentResult(status: status, fileURL: nil)
                }
                do {
                    try ImageFiles.adoptDownloadedFile(from: tempURL, to: destination)
                } catch {
                    throw scanFail("保存回传图像失败：\(error.localizedDescription)")
                }
                return NextDocumentResult(status: status, fileURL: destination)
            }
        }

        defer { prefetch?.cancel() }
        do {
            pageLoop: while retrieved < 100 {
                progress(retrieved == 0 ? "正在扫描…" : "正在取回第 \(retrieved + 1) 页…")
                let result: NextDocumentResult
                do {
                    let task = prefetch ?? launchNextDocument(pageIndex: retrieved)
                    prefetch = nil
                    result = try await task.value
                } catch let error as URLError where error.code == .timedOut {
                    if retrieved > 0 { break pageLoop }
                    throw scanFail("取回扫描图像超时，请确认扫描仪在线后重试。")
                }
                let status = result.status
                if status == 200, let responseFile = result.fileURL {
                    if multiPage && retrieved + 1 < 100 {
                        prefetch = launchNextDocument(pageIndex: retrieved + 1)
                    }
                    // 回传响应已边收边写入暂存目录：映射读取并提取/校验图像，删除原始响应文件
                    var raw: Data
                    do {
                        let mapped = try Data(contentsOf: responseFile, options: .mappedIfSafe)
                        raw = try WSDScanner.extractImage(mapped)
                    } catch {
                        try? FileManager.default.removeItem(at: responseFile)
                        if retrieved == 0 {
                            throw scanFail("扫描仪返回的数据里没有图像内容。")
                        }
                        break pageLoop
                    }
                    try? FileManager.default.removeItem(at: responseFile)
                    // 每页独立的 autoreleasepool：采样检测黑帧 → 解码 → 旋转/编码暂存，返回后立即释放位图与中间对象
                    let result: FetchedPageOutcome = try autoreleasepool {
                        try ImageFiles.processFetchedPage(&raw, number: retrieved + 1, in: stageDir,
                                                          dpi: dpi, format: opt.format,
                                                          rotate180: opt.source == "adf")
                    }
                    switch result {
                    case .failed:
                        if retrieved == 0 {
                            throw scanFail("扫描仪返回的数据里没有图像内容。")
                        }
                        break pageLoop
                    case .black:
                        retrieved += 1
                        blackPages.append(retrieved)
                        progress("已发现 \(blackPages.count) 页全黑无效帧…")
                    case .staged(let stagedPage):
                        retrieved += 1
                        staged.append(stagedPage)
                    }
                    if platen { break pageLoop }
                    continue
                }
                if status == 404 || status == 410 { break pageLoop }   // 任务结束 / 没有更多页
                if status == 503 || status == 502 || status == 409 || status == 204 {
                    if Date() > deadline { throw scanFail("取回扫描图像超时。") }
                    // 多数设备在“仍在扫描”时返回 503，用较短的轮询间隔尽早接上下一页
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    continue
                }
                throw scanFail("取回扫描图像失败（HTTP \(status)）。")
            }
        } catch {
            prefetch?.cancel()
            ImageFiles.removeStageDirs([stageDir])
            await cancelJob(jobURL)
            throw error
        }
        prefetch?.cancel()

        guard !staged.isEmpty else {
            ImageFiles.removeStageDirs([stageDir])
            if !blackPages.isEmpty {
                throw scanFail("扫描仪返回的页面全是无效全黑帧（可能未就绪或进稿器走纸异常），请检查后重试。")
            }
            throw scanFail("没有取到任何扫描页。")
        }
        return PendingScan(pages: staged, blackPages: blackPages,
                           totalPages: retrieved, dpi: dpi, format: opt.format,
                           outputDir: opt.outputDir, source: opt.source,
                           stageDirs: [stageDir], color: opt.color)
    }

    private func cancelJob(_ jobURL: URL) async {
        var request = URLRequest(url: jobURL)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 5
        _ = try? await session.data(for: request)
    }
}

// MARK: - 任务预热（空闲时后台预先创建一个 WSD 任务，点击“开始扫描”时直接取图）

actor ScanWarmer {

    struct Job: Sendable {
        let id: String
        let token: String
    }

    struct Want {
        let sig: String
        let options: ScanOptions
    }

    private let wsd: WSDScanner
    private var ready: (sig: String, job: Job)?
    private var want: Want?
    private var consumer: (sig: String, options: ScanOptions, cont: CheckedContinuation<Job?, Never>)?
    private var worker: Task<Void, Never>?

    init(wsd: WSDScanner) {
        self.wsd = wsd
    }

    private func dbg(_ msg: String) {
        if ProcessInfo.processInfo.environment["ECHO_DEBUG"] != nil {
            FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
        }
    }

    /// 请求预热：已有同签名任务则不重复创建
    func warm(_ sig: String, _ options: ScanOptions) {
        dbg("warm(\(sig)) ready=\(ready?.sig ?? "nil") want=\(want?.sig ?? "nil")")
        if ready?.sig == sig { return }
        if want?.sig == sig { return }
        if let c = consumer, c.sig == sig { return }
        if let r = ready, r.sig != sig {
            ready = nil
            Task { await wsd.cancelJob(r.job.id) }
        }
        want = Want(sig: sig, options: options)
        pump()
    }

    /// 取用任务：命中预热直接返回；否则排队创建（串行，避免与预热并发建任务）
    func take(_ sig: String, _ options: ScanOptions) async -> Job? {
        dbg("take(\(sig)) ready=\(ready?.sig ?? "nil") want=\(want?.sig ?? "nil") worker=\(worker != nil)")
        if let r = ready, r.sig == sig {
            ready = nil
            return r.job
        }
        if let w = want, w.sig != sig { want = nil }
        if let r = ready, r.sig != sig {
            ready = nil
            Task { await wsd.cancelJob(r.job.id) }
        }
        return await withCheckedContinuation { cont in
            if let c = consumer {
                consumer = nil
                c.cont.resume(returning: nil)
            }
            consumer = (sig, options, cont)
            pump()
        }
    }

    func shutdown() async {
        want = nil
        if let r = ready {
            ready = nil
            await wsd.cancelJob(r.job.id)
        }
        if let c = consumer {
            consumer = nil
            c.cont.resume(returning: nil)
        }
    }

    private func pump() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.run()
        }
    }

    private func run() async {
        while true {
            if let c = consumer {
                consumer = nil
                want = nil
                if let r = ready, r.sig == c.sig {
                    ready = nil
                    c.cont.resume(returning: r.job)
                    continue
                }
                if let r = ready {
                    ready = nil
                    Task { await wsd.cancelJob(r.job.id) }
                }
                if let job = try? await wsd.prepareJob(c.options) {
                    c.cont.resume(returning: Job(id: job.id, token: job.token))
                } else {
                    c.cont.resume(returning: nil)
                }
                continue
            }
            guard let w = want else { break }
            want = nil
            if let r = ready, r.sig == w.sig { continue }
            if let r = ready {
                ready = nil
                Task { await wsd.cancelJob(r.job.id) }
            }
            do {
                let job = try await wsd.prepareJob(w.options)
                dbg("prepareJob ok jid=\(job.id) for \(w.sig)")
                let prepared = Job(id: job.id, token: job.token)
                if let c = consumer, c.sig == w.sig {
                    // 关键：预热建任务的这几秒里用户点了扫描（同签名）——直接把在途任务交给它，
                    // 不再取消重建（否则白白再等 5~10s，还可能撞 NotAcceptingJobs 重试）。
                    consumer = nil
                    if want?.sig == w.sig { want = nil }
                    dbg("handoff \(w.sig) -> consumer")
                    c.cont.resume(returning: prepared)
                } else if want != nil || consumer != nil {
                    // 需求已变成别的签名（或已排队其它请求）：这个任务没人要了，取消后继续服务新需求
                    Task { await wsd.cancelJob(job.id) }
                } else {
                    ready = (w.sig, prepared)
                }
            } catch {
                // 建任务失败：不在这里重试，交给下一轮循环——
                // 有 consumer 在等则进入 consumer 分支重新准备（再失败会以 nil 回退给 wsd.scan 自行创建），
                // 否则直接结束本次预热，等待下次 warm()/take()。
                dbg("prepareJob FAIL: \(error.localizedDescription)")
            }
        }
        worker = nil
        if want != nil || consumer != nil {
            pump()
        }
    }
}

// MARK: - 统一扫描服务（协议选择 + 预热管理）

final class ScannerService {

    let device: ScanDevice
    private let wsd: WSDScanner?
    private let escl: ESCLScanner?
    private let warmer: ScanWarmer?
    private var esclBroken = false

    init?(device: ScanDevice) {
        self.device = device
        let w = device.wsdPort.map { WSDScanner(host: device.host, port: $0, path: device.wsdPath ?? "/scanner") }
        let e = device.esclPort.map { ESCLScanner(host: device.host, port: $0, tls: device.esclTLS) }
        guard w != nil || e != nil else { return nil }
        wsd = w
        escl = e
        warmer = w.map { ScanWarmer(wsd: $0) }
    }

    static func signature(_ opt: ScanOptions) -> String {
        "\(opt.source)|\(opt.color)|\(opt.dpi)|\(opt.paperSize)"
    }

    /// eSCL 优先；若设备 eSCL 扫描接口不可用（已确认）则用 WSD
    private var preferWSD: Bool {
        if escl == nil { return true }
        return esclBroken && wsd != nil
    }

    /// 预热：仅 WSD 设备的平板扫描（空闲时后台预先创建任务）。
    ///
    /// 进稿器（adf）不预热：进稿器里没纸时 CreateScanJob 也会“成功”（0.09s）返回任务，
    /// 但该任务随即失效——之后放纸再 RetrieveImage 会卡约 75 秒后返回 HTTP 400；
    /// 而且提前建 ADF 任务还会带来首帧异常（全黑页）。所以 ADF 只在用户点“开始扫描”时建任务。
    func warm(_ opt: ScanOptions) {
        guard opt.source == "platen" else { return }
        guard preferWSD, let warmer = warmer else { return }
        let sig = Self.signature(opt)
        Task { await warmer.warm(sig, opt) }
    }

    func warmSignature(_ sig: String, _ opt: ScanOptions) {
        guard opt.source == "platen" else { return }
        guard preferWSD, let warmer = warmer else { return }
        Task { await warmer.warm(sig, opt) }
    }

    /// 退出前清理预热任务（带超时，避免阻塞退出流程）
    func shutdown() {
        guard let warmer = warmer else { return }
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await warmer.shutdown()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 1.2)
    }

    func scan(_ opt: ScanOptions, progress: @escaping (String) -> Void) async throws -> PendingScan {
        if !preferWSD, let escl = escl {
            do {
                return try await escl.scan(opt, progress: progress)
            } catch let error as ESCLUnsupportedError {
                esclBroken = true
                guard let wsd = wsd else { throw error }
                return try await scanWSD(wsd, opt, progress: progress)
            }
        }
        guard let wsd = wsd else {
            throw scanFail("这台设备没有可用的扫描协议。")
        }
        return try await scanWSD(wsd, opt, progress: progress)
    }

    private func scanWSD(_ wsd: WSDScanner, _ opt: ScanOptions,
                         progress: @escaping (String) -> Void) async throws -> PendingScan {
        let sig = Self.signature(opt)
        var prepared: WSDScanner.JobInfo?
        if let warmer = warmer {
            if opt.source != "platen" {
                // 进稿器不预热（见 warm 注释）：任务由预热队列串行创建，避免与残留的预热任务并发建任务，
                // 这里补上“准备扫描仪/创建任务”阶段的进度提示（平板命中预热时才真的无需这两步）
                progress("正在准备扫描仪…")
                progress("正在创建扫描任务…")
            }
            if let job = await warmer.take(sig, opt) {
                prepared = WSDScanner.JobInfo(id: job.id, token: job.token)
            }
        }
        return try await wsd.scan(opt, progress: progress, prepared: prepared)
    }
}

import Foundation

// MARK: - 保存整理与命名规则

/// 扫描件保存时的整理方式：直接放在目标路径 / 按日期新建子文件夹 / 按项目名称新建子文件夹。
/// 设置窗口修改后立即写入 UserDefaults，保存扫描件时读取并生效。
enum OutputOrganizeMode: String, CaseIterable {
    case none
    case date
    case project

    var title: String {
        switch self {
        case .none: return "不新建文件夹"
        case .date: return "按日期新建文件夹（yyyy-MM-dd）"
        case .project: return "按项目名称新建文件夹"
        }
    }
}

/// 命名上下文：一次保存中所有页面共用的信息
struct NamingContext {
    var date: Date
    var dpi: Int
    var color: String   // color | gray | lineart（也兼容 WSD 的 RGB24 / Grayscale8 / BlackAndWhite1）
    var source: String  // platen | adf
    var pages: Int      // 本次保存的文件/页数
    /// 当天的连续编号起始值（`{seq}` 占位符）：按保存日期每天从 1 开始，跨批次不重置
    var sequence: Int = 1
}

/// 保存整理与自定义命名规则。
///
/// 占位符（不区分大小写，未知占位符原样保留）：
/// `{date}` 日期 yyyy-MM-dd · `{time}` 时间 HHmmss · `{project}` 项目名称（仅按项目整理时生效）
/// `{dpi}` 分辨率 · `{color}` 色彩 · `{source}` 来源 · `{pages}` 总页数 · `{page}` 页序号（多页 JPEG/PNG）
/// `{seq}` 当天连续编号（001、002…，同一天跨批次接着编，按保存日期每天重置）
/// 扩展名由应用自动追加；模板为空时使用默认模板。
struct OutputSettings {
    static let modeKey = "echo.scan.organizeMode"
    static let projectKey = "echo.scan.projectName"
    static let templateKey = "echo.scan.fileNameTemplate"

    static let defaultTemplate = "scan-{date}-{time}"

    /// 当天连续编号的持久化键：记录「哪一天」+「下一个可用编号」
    static let sequenceDayKey = "echo.scan.sequenceDay"
    static let sequenceNextKey = "echo.scan.sequenceNext"

    /// 设置窗口「命名」选框里的预设方案（用户不必手输占位符；高级需求可选「自定义…」）
    struct NamingPreset {
        let title: String
        let template: String
    }

    static let customNamingTitle = "自定义…"

    static let presets: [NamingPreset] = [
        NamingPreset(title: "扫描件 + 日期 + 时间", template: "scan-{date}-{time}"),
        NamingPreset(title: "扫描件 + 日期 + 连续编号", template: "scan-{date}-{seq}"),
        NamingPreset(title: "扫描件 + 日期", template: "scan-{date}"),
        NamingPreset(title: "项目名 + 日期 + 时间", template: "{project}-{date}-{time}"),
        NamingPreset(title: "项目名 + 日期 + 连续编号", template: "{project}-{date}-{seq}"),
        NamingPreset(title: "项目名 + 日期", template: "{project}-{date}"),
        NamingPreset(title: "项目名 + 扫描件 + 日期", template: "{project}-scan-{date}"),
        NamingPreset(title: "日期 + 时间", template: "{date}-{time}"),
        NamingPreset(title: "日期 + 连续编号", template: "{date}-{seq}"),
        NamingPreset(title: "仅时间", template: "{time}"),
    ]

    /// 找到与模板完全一致的预设；没有匹配（用户自定义过的模板）返回 nil
    static func matchingPreset(template: String) -> NamingPreset? {
        let normalized = template.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return presets.first { $0.template.lowercased() == normalized }
    }

    /// 设置窗口里展示的占位符说明
    static let placeholderHelp = "可用占位符：{date} 日期 · {time} 时间 · {seq} 连续编号（当天 001、002… 跨批次接着编，每天重置） · {project} 项目名 · {dpi} 分辨率 · {color} 色彩 · {source} 来源 · {pages} 总页数 · {page} 页序号（多页 JPEG/PNG，PDF 不适用）"

    var mode: OutputOrganizeMode = .none
    var projectName: String = ""
    var template: String = defaultTemplate

    // MARK: 读取与保存

    static func load(from defaults: UserDefaults = .standard) -> OutputSettings {
        var settings = OutputSettings()
        if let raw = defaults.string(forKey: modeKey), let mode = OutputOrganizeMode(rawValue: raw) {
            settings.mode = mode
        }
        settings.projectName = defaults.string(forKey: projectKey) ?? ""
        let template = (defaults.string(forKey: templateKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        settings.template = template.isEmpty ? defaultTemplate : template
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        defaults.set(projectName, forKey: Self.projectKey)
        defaults.set(effectiveTemplate, forKey: Self.templateKey)
    }

    /// 实际使用的模板（空白时回落默认）
    var effectiveTemplate: String {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultTemplate : trimmed
    }

    /// 模板是否使用 `{seq}`（当天连续编号）
    var usesSequenceToken: Bool {
        effectiveTemplate.range(of: "{seq}", options: .caseInsensitive) != nil
    }

    // MARK: 当天连续编号

    /// 当天下一个可用的连续编号（从 1 开始；跨天自动回到 1，不按批次重置）。
    /// 只读取不占用；只有确认保存并写入成功后才由 `advanceSequence` 推进。
    static func nextSequence(for date: Date, defaults: UserDefaults = .standard) -> Int {
        let day = folderDateFormatter.string(from: date)
        guard defaults.string(forKey: sequenceDayKey) == day else { return 1 }
        let next = defaults.integer(forKey: sequenceNextKey)
        return next >= 1 ? next : 1
    }

    /// 保存成功后推进当天连续编号（按本次实际写入的文件数消耗编号）。
    static func advanceSequence(by count: Int, for date: Date, defaults: UserDefaults = .standard) {
        guard count > 0 else { return }
        let start = nextSequence(for: date, defaults: defaults)
        defaults.set(folderDateFormatter.string(from: date), forKey: sequenceDayKey)
        defaults.set(start + count, forKey: sequenceNextKey)
    }

    /// 清洗后的项目名称（为空表示不建项目文件夹）
    var sanitizedProject: String {
        Self.sanitizeComponent(projectName)
    }

    // MARK: 日期格式

    private static func fixedFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    static let folderDateFormatter = fixedFormatter("yyyy-MM-dd")
    private static let fileDateFormatter = fixedFormatter("yyyy-MM-dd")
    private static let fileTimeFormatter = fixedFormatter("HHmmss")

    // MARK: 目录

    /// 本次保存的最终目录（目标路径，或在其下按日期 / 项目名称新建的子文件夹）
    func destination(for root: URL, date: Date = Date()) -> URL {
        switch mode {
        case .none:
            return root
        case .date:
            let folder = Self.folderDateFormatter.string(from: date)
            return root.appendingPathComponent(folder, isDirectory: true)
        case .project:
            let project = sanitizedProject
            return project.isEmpty ? root : root.appendingPathComponent(project, isDirectory: true)
        }
    }

    // MARK: 文件名

    /// 色彩标识 → 文件名里可读的中文名
    static func colorTitle(_ color: String) -> String {
        switch color.lowercased() {
        case "color", "rgb24", "rgb48": return "彩色"
        case "gray", "grayscale8", "grayscale16": return "灰度"
        case "lineart", "blackandwhite1": return "黑白"
        default: return color
        }
    }

    /// 来源标识 → 文件名里可读的中文名
    static func sourceTitle(_ source: String) -> String {
        source.lowercased() == "adf" ? "进稿器" : "平板"
    }

    /// 清理可作为文件/文件夹名的片段：
    /// 非法字符（`/ \ : * ? " < > |` 与控制字符）替换为 `-`，折叠连续分隔符，去掉首尾空白与 `._-`，限制长度。
    static func sanitizeComponent(_ raw: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { continue }
            switch scalar {
            case "/", "\\", ":", "*", "?", "\"", "<", ">", "|":
                result.append("-")
            default:
                result.append(scalar)
            }
        }
        var text = String(result)
        while text.contains("--") { text = text.replacingOccurrences(of: "--", with: "-") }
        while text.contains("__") { text = text.replacingOccurrences(of: "__", with: "_") }
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        let trimSet = CharacterSet(charactersIn: " .-_")
        text = text.trimmingCharacters(in: trimSet)
        if text.count > 120 {
            text = String(text.prefix(120)).trimmingCharacters(in: trimSet)
        }
        if text == "." || text == ".." { return "" }
        return text
    }

    /// 按模板渲染一个文件名（不含扩展名）；`page` 为 nil 表示不分页（PDF）。
    func renderFileName(template rawTemplate: String? = nil, context: NamingContext, page: Int?) -> String {
        let template = (rawTemplate ?? effectiveTemplate).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = template.isEmpty ? Self.defaultTemplate : template
        var text = resolved
        let replacements: [(String, String)] = [
            ("date", Self.fileDateFormatter.string(from: context.date)),
            ("time", Self.fileTimeFormatter.string(from: context.date)),
            ("project", mode == .project ? sanitizedProject : ""),
            ("dpi", String(context.dpi)),
            ("color", Self.colorTitle(context.color)),
            ("source", Self.sourceTitle(context.source)),
            ("pages", String(context.pages)),
            ("page", page.map(String.init) ?? ""),
            ("seq", String(format: "%03d", max(1, context.sequence))),
        ]
        for (token, value) in replacements {
            text = text.replacingOccurrences(of: "{\(token)}", with: value, options: .caseInsensitive)
        }
        var name = Self.sanitizeComponent(text)
        if name.isEmpty {
            // 模板被清理后为空：回落为默认的时间戳命名
            let fallback = Self.defaultTemplate
                .replacingOccurrences(of: "{date}", with: Self.fileDateFormatter.string(from: context.date))
                .replacingOccurrences(of: "{time}", with: Self.fileTimeFormatter.string(from: context.date))
            name = Self.sanitizeComponent(fallback)
        }
        return name
    }

    /// 为一批保存文件生成基名（不含扩展名）：
    /// - PDF 合并为 1 个文件，`{page}` 为空；
    /// - JPEG / PNG 生成 `context.pages` 个名字：模板含 `{page}` 时替换为页序号，
    ///   否则多页时自动追加 `-1`、`-2`…，单页不追加；
    /// - 模板含 `{seq}`（当天连续编号）时，每个输出文件依次消耗一个编号（`context.sequence + index`），
    ///   多页不再额外追加 `-1`、`-2`（编号本身已区分每页）。
    func baseNames(format: String, context: NamingContext) -> [String] {
        let count = max(1, context.pages)
        let usesSeqToken = usesSequenceToken
        if format == "pdf" {
            return [renderFileName(context: context, page: nil)]
        }
        let usesPageToken = effectiveTemplate.range(of: "{page}", options: .caseInsensitive) != nil
        var names: [String] = []
        for index in 0..<count {
            let page = index + 1
            var pageContext = context
            if usesSeqToken {
                pageContext.sequence = max(1, context.sequence) + index
            }
            var name = renderFileName(context: pageContext, page: usesPageToken ? page : nil)
            if count > 1, !usesPageToken, !usesSeqToken {
                name += "-\(page)"
            }
            names.append(name)
        }
        return names
    }

    /// 设置窗口里的效果预览（示例目标路径 `~/Documents`，示例为 3 页 300 dpi 彩色进稿器）：
    /// 模板含 `{page}`（多页 JPEG/PNG 页序号）时按 3 页 JPEG 展示；否则按合并 PDF 展示。
    /// `sequence` 为示例里的当天连续编号起点（调用方可传当前下一个可用编号，默认 1）。
    static func previewLines(for settings: OutputSettings, now: Date = Date(),
                             sequence: Int = 1) -> (folder: String, fileName: String) {
        let fakeRoot = URL(fileURLWithPath: "/root")
        let resolved = settings.destination(for: fakeRoot, date: now).path
        let suffix = resolved.hasPrefix("/root") ? String(resolved.dropFirst("/root".count)) : ""
        let folder = "~/Documents" + suffix + "/"
        let context = NamingContext(date: now, dpi: 300, color: "color", source: "adf", pages: 3,
                                    sequence: sequence)
        let usesPage = settings.effectiveTemplate.range(of: "{page}", options: .caseInsensitive) != nil
        let format = usesPage ? "jpg" : "pdf"
        let names = settings.baseNames(format: format, context: context).map { "\($0).\(format)" }
        let fileName = names.count <= 1 ? (names.first ?? "scan.pdf") : names.joined(separator: "、")
        return (folder, fileName)
    }
}

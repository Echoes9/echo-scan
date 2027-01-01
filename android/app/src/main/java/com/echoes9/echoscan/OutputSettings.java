package com.echoes9.echoscan;

import android.content.Context;
import android.content.SharedPreferences;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** 保存整理方式、命名模板、当天连续编号。 */
final class OutputSettings {
    static final String PREFS = "echo_scan";
    static final String KEY_MODE = "echo.scan.organizeMode";
    static final String KEY_PROJECT = "echo.scan.projectName";
    static final String KEY_TEMPLATE = "echo.scan.fileNameTemplate";
    static final String KEY_SEQ_DAY = "echo.scan.sequenceDay";
    static final String KEY_SEQ_NEXT = "echo.scan.sequenceNext";

    static final String ROOT_NAME = "ECHO扫描";
    static final String ROOT_DISPLAY = "文档/" + ROOT_NAME;

    static final String DEFAULT_TEMPLATE = "scan-{date}-{time}";
    static final String CUSTOM_TITLE = "自定义…";

    static final String[] PRESET_TITLES = {
            "扫描件 + 日期 + 时间",
            "扫描件 + 日期 + 连续编号",
            "扫描件 + 日期",
            "项目名 + 日期 + 时间",
            "项目名 + 日期 + 连续编号",
            "项目名 + 日期",
            "项目名 + 扫描件 + 日期",
            "日期 + 时间",
            "日期 + 连续编号",
            "仅时间",
    };

    static final String[] PRESET_TEMPLATES = {
            "scan-{date}-{time}",
            "scan-{date}-{seq}",
            "scan-{date}",
            "{project}-{date}-{time}",
            "{project}-{date}-{seq}",
            "{project}-{date}",
            "{project}-scan-{date}",
            "{date}-{time}",
            "{date}-{seq}",
            "{time}",
    };

    static final String PLACEHOLDER_HELP =
            "可用占位符：{date} 日期 · {time} 时间 · {seq} 连续编号（当天 001、002… 跨批次接着编，每天重置） · "
                    + "{project} 项目名 · {dpi} 分辨率 · {color} 色彩 · {source} 来源 · {pages} 总页数 · "
                    + "{page} 页序号（多页 JPEG/PNG，PDF 不适用）";

    String mode = "none"; // none | date | project
    String projectName = "";
    String template = DEFAULT_TEMPLATE;

    static final class NamingContext {
        Date date;
        int dpi;
        String color;
        String source;
        int pages;
        int sequence = 1;

        NamingContext(Date date, int dpi, String color, String source, int pages, int sequence) {
            this.date = date;
            this.dpi = dpi;
            this.color = color;
            this.source = source;
            this.pages = pages;
            this.sequence = sequence;
        }
    }

    static SharedPreferences prefs(Context ctx) {
        return ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    static OutputSettings load(Context ctx) {
        SharedPreferences p = prefs(ctx);
        OutputSettings s = new OutputSettings();
        String mode = p.getString(KEY_MODE, "none");
        if ("date".equals(mode) || "project".equals(mode) || "none".equals(mode)) s.mode = mode;
        s.projectName = p.getString(KEY_PROJECT, "");
        String t = p.getString(KEY_TEMPLATE, "");
        s.template = t == null ? "" : t.trim();
        if (s.template.isEmpty()) s.template = DEFAULT_TEMPLATE;
        return s;
    }

    void save(Context ctx) {
        SharedPreferences.Editor e = prefs(ctx).edit();
        e.putString(KEY_MODE, mode);
        e.putString(KEY_PROJECT, projectName == null ? "" : projectName.trim());
        e.putString(KEY_TEMPLATE, effectiveTemplate());
        e.apply();
    }

    String effectiveTemplate() {
        String t = template == null ? "" : template.trim();
        return t.isEmpty() ? DEFAULT_TEMPLATE : t;
    }

    boolean usesSequenceToken() {
        return Pattern.compile("\\{seq\\}", Pattern.CASE_INSENSITIVE).matcher(effectiveTemplate()).find();
    }

    boolean usesPageToken() {
        return Pattern.compile("\\{page\\}", Pattern.CASE_INSENSITIVE).matcher(effectiveTemplate()).find();
    }

    int matchingPreset() {
        String t = effectiveTemplate().toLowerCase(Locale.ROOT);
        for (int i = 0; i < PRESET_TEMPLATES.length; i++) {
            if (PRESET_TEMPLATES[i].toLowerCase(Locale.ROOT).equals(t)) return i;
        }
        return -1;
    }

    static String formatDate(Date date, String pattern) {
        SimpleDateFormat f = new SimpleDateFormat(pattern, Locale.US);
        return f.format(date);
    }

    static int nextSequence(Context ctx, Date date) {
        SharedPreferences p = prefs(ctx);
        String day = formatDate(date, "yyyy-MM-dd");
        if (!day.equals(p.getString(KEY_SEQ_DAY, ""))) return 1;
        int next = p.getInt(KEY_SEQ_NEXT, 1);
        return Math.max(1, next);
    }

    static void advanceSequence(Context ctx, int count, Date date) {
        if (count <= 0) return;
        SharedPreferences p = prefs(ctx);
        int start = nextSequence(ctx, date);
        p.edit()
                .putString(KEY_SEQ_DAY, formatDate(date, "yyyy-MM-dd"))
                .putInt(KEY_SEQ_NEXT, start + count)
                .apply();
    }

    String sanitizedProject() {
        return sanitize(projectName == null ? "" : projectName);
    }

    String destinationSubfolder(Date date) {
        if ("date".equals(mode)) return formatDate(date, "yyyy-MM-dd");
        if ("project".equals(mode)) {
            String project = sanitizedProject();
            return project.isEmpty() ? "" : project;
        }
        return "";
    }

    String destinationDisplay(Date date) {
        String sub = destinationSubfolder(date);
        return sub.isEmpty() ? ROOT_DISPLAY : ROOT_DISPLAY + "/" + sub;
    }

    static String colorTitle(String color) {
        if (color == null) return "";
        String c = color.toLowerCase(Locale.ROOT);
        if (c.equals("color") || c.equals("rgb24") || c.equals("rgb48")) return "彩色";
        if (c.equals("gray") || c.equals("grayscale8") || c.equals("grayscale16")) return "灰度";
        if (c.equals("lineart") || c.equals("blackandwhite1")) return "黑白";
        return color;
    }

    static String sourceTitle(String source) {
        return "adf".equalsIgnoreCase(source) ? "进稿器" : "平板";
    }

    static String sanitize(String raw) {
        if (raw == null) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < raw.length(); i++) {
            char ch = raw.charAt(i);
            if (ch < 0x20 || ch == 0x7F) continue;
            switch (ch) {
                case '/': case '\\': case ':': case '*': case '?': case '"': case '<': case '>': case '|':
                    sb.append('-');
                    break;
                default:
                    sb.append(ch);
            }
        }
        String text = sb.toString();
        while (text.contains("--")) text = text.replace("--", "-");
        while (text.contains("__")) text = text.replace("__", "_");
        while (text.contains("  ")) text = text.replace("  ", " ");
        text = trimChars(text, " .-_");
        if (text.length() > 120) text = trimChars(text.substring(0, 120), " .-_");
        if (text.equals(".") || text.equals("..")) return "";
        return text;
    }

    private static String trimChars(String s, String chars) {
        int start = 0, end = s.length();
        while (start < end && chars.indexOf(s.charAt(start)) >= 0) start++;
        while (end > start && chars.indexOf(s.charAt(end - 1)) >= 0) end--;
        return s.substring(start, end);
    }

    String renderFileName(String rawTemplate, NamingContext context, Integer page) {
        String tpl = rawTemplate == null ? "" : rawTemplate.trim();
        if (tpl.isEmpty()) tpl = DEFAULT_TEMPLATE;
        String text = tpl;
        String[][] replacements = {
                {"date", formatDate(context.date, "yyyy-MM-dd")},
                {"time", formatDate(context.date, "HHmmss")},
                {"project", "project".equals(mode) ? sanitizedProject() : ""},
                {"dpi", String.valueOf(context.dpi)},
                {"color", colorTitle(context.color)},
                {"source", sourceTitle(context.source)},
                {"pages", String.valueOf(context.pages)},
                {"page", page == null ? "" : String.valueOf(page)},
                {"seq", String.format(Locale.US, "%03d", Math.max(1, context.sequence))},
        };
        for (String[] pair : replacements) {
            Pattern p = Pattern.compile("\\{" + Pattern.quote(pair[0]) + "\\}", Pattern.CASE_INSENSITIVE);
            text = p.matcher(text).replaceAll(Matcher.quoteReplacement(pair[1]));
        }
        String name = sanitize(text);
        if (name.isEmpty()) {
            String fallback = DEFAULT_TEMPLATE
                    .replace("{date}", formatDate(context.date, "yyyy-MM-dd"))
                    .replace("{time}", formatDate(context.date, "HHmmss"));
            name = sanitize(fallback);
        }
        return name;
    }

    List<String> baseNames(String format, NamingContext context) {
        List<String> names = new ArrayList<>();
        if ("pdf".equals(format)) {
            names.add(renderFileName(effectiveTemplate(), context, null));
            return names;
        }
        int count = Math.max(1, context.pages);
        boolean usesSeq = usesSequenceToken();
        boolean usesPage = usesPageToken();
        for (int i = 0; i < count; i++) {
            int page = i + 1;
            NamingContext pageCtx = new NamingContext(context.date, context.dpi, context.color,
                    context.source, context.pages, usesSeq ? Math.max(1, context.sequence) + i : context.sequence);
            String name = renderFileName(effectiveTemplate(), pageCtx, usesPage ? page : null);
            if (count > 1 && !usesPage && !usesSeq) name += "-" + page;
            names.add(name);
        }
        return names;
    }

    /** 设置窗口效果预览：返回 {目标目录, 文件名}。 */
    static String[] previewLines(Context ctx, OutputSettings settings) {
        Date now = new Date();
        int seq = nextSequence(ctx, now);
        String folder = settings.destinationDisplay(now) + "/";
        NamingContext context = new NamingContext(now, 300, "color", "adf", 3, seq);
        boolean usesPage = settings.usesPageToken();
        String format = usesPage ? "jpg" : "pdf";
        List<String> names = settings.baseNames(format, context);
        StringBuilder file = new StringBuilder();
        for (int i = 0; i < names.size(); i++) {
            if (i > 0) file.append("、");
            file.append(names.get(i)).append('.').append(format);
        }
        if (names.isEmpty()) file.append("scan.pdf");
        return new String[]{folder, file.toString()};
    }
}

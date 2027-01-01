package com.echoes9.echoscan;

import android.content.Context;
import android.os.Build;
import android.os.SystemClock;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** WSD / WS-Scan 客户端：SOAP 协商能力、创建任务、逐页 RetrieveImage、13A 提取与暂存。 */
final class WSDScanner {
    private static final String WSA_NS = "http://schemas.xmlsoap.org/ws/2004/08/addressing";
    private static final String WSD_NS = "http://schemas.microsoft.com/windows/2006/08/wdp/scan";
    private static final String ACTION_PREFIX = "http://schemas.microsoft.com/windows/2006/08/wdp/scan/";
    private static final int[] DEFAULT_RESOLUTIONS = {75, 150, 300, 600, 1200};
    private static final String OWNER_PREFIX = "echo-scan";

    final ScanModels.ScanDevice device;
    final String host;
    final int port;
    final String path;
    private final String url;
    private Caps cachedCaps;

    WSDScanner(ScanModels.ScanDevice device) {
        this.device = device;
        this.host = device.host;
        this.port = device.wsdPort == null ? 3911 : device.wsdPort;
        String p = device.wsdPath == null || device.wsdPath.isEmpty() ? "/scanner" : device.wsdPath;
        if (!p.startsWith("/")) p = "/" + p;
        this.path = p;
        this.url = "http://" + host + ":" + port + path;
    }

    static final class Caps {
        String scannerName;
        List<String> formats = new ArrayList<>();
        List<String> contentTypes = new ArrayList<>();
        String defaultFormat;
        List<Integer> platenResolutions = new ArrayList<>();
        List<Integer> adfResolutions = new ArrayList<>();
        List<String> platenColors = new ArrayList<>();
        List<String> adfColors = new ArrayList<>();
        boolean supportsPlaten;
        boolean supportsAdf;
    }

    static final class Ticket {
        String source;
        String colorValue;
        int dpi;
        String format;
        String contentType;
        int mediaWidth;
        int mediaHeight;
    }

    static final class JobInfo {
        final String id;
        final String token;

        JobInfo(String id, String token) {
            this.id = id;
            this.token = token;
        }
    }

    // ------------------------------------------------------------ SOAP 基础

    private String envelope(String action, String body) {
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                + "<s:Envelope xmlns:s=\"http://www.w3.org/2003/05/soap-envelope\" xmlns:a=\"" + WSA_NS
                + "\" xmlns:sca=\"" + WSD_NS + "\" xmlns:wscn=\"" + WSD_NS + "\">\n"
                + "<s:Header>\n"
                + "<a:Action s:mustUnderstand=\"1\">" + action + "</a:Action>\n"
                + "<a:MessageID>urn:uuid:" + UUID.randomUUID().toString().toLowerCase() + "</a:MessageID>\n"
                + "<a:To s:mustUnderstand=\"1\">" + XmlUtil.escape(url) + "</a:To>\n"
                + "<a:ReplyTo><a:Address>http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</a:Address></a:ReplyTo>\n"
                + "</s:Header>\n"
                + "<s:Body>" + body + "</s:Body>\n"
                + "</s:Envelope>";
    }

    private Http.Response post(String action, String body, int readTimeoutMs) throws IOException {
        String fullAction = ACTION_PREFIX + action;
        String contentType = "application/soap+xml; charset=utf-8; action=\"" + fullAction + "\"";
        return Http.post(url, contentType, envelope(fullAction, body), 6000, readTimeoutMs);
    }

    // ------------------------------------------------------------ 能力

    String scannerName() {
        Caps c = capabilities();
        return c == null ? null : c.scannerName;
    }

    Caps capabilities() {
        if (cachedCaps != null) return cachedCaps;
        try {
            Http.Response r = post("GetScannerElements", "<sca:GetScannerElementsRequest><sca:RequestedElements>"
                    + "<sca:Name>wscn:ScannerDescription</sca:Name>"
                    + "<sca:Name>wscn:ScannerConfiguration</sca:Name>"
                    + "<sca:Name>wscn:ScannerStatus</sca:Name>"
                    + "<sca:Name>wscn:DefaultScanTicket</sca:Name>"
                    + "</sca:RequestedElements></sca:GetScannerElementsRequest>", 4000);
            if (r.code == 200) {
                cachedCaps = parseCapabilities(r.text());
                return cachedCaps;
            }
        } catch (Exception ignored) {
        }
        return null;
    }

    private static String normalizeFormat(String raw) {
        String v = raw == null ? "" : raw.trim().toLowerCase();
        if (v.contains("jpeg") || v.equals("jpg")) return "jpeg";
        if (v.contains("png")) return "png";
        if (v.contains("tif")) return "tiff";
        if (v.contains("dib") || v.contains("bmp")) return "dib";
        return v;
    }

    private static List<Integer> parseResolutions(String block, String containerTag) {
        List<Integer> out = new ArrayList<>();
        String container = XmlUtil.block(block, containerTag);
        if (container == null) return out;
        String widths = XmlUtil.block(container, "Widths");
        if (widths == null) widths = container;
        Set<Integer> set = new HashSet<>();
        for (String s : XmlUtil.allValues(widths, "Width")) {
            try {
                int v = Integer.parseInt(s);
                if (v >= 50 && v <= 2400) set.add(v);
            } catch (NumberFormatException ignored) {
            }
        }
        out.addAll(set);
        Collections.sort(out);
        return out;
    }

    private static List<String> parseColors(String block, String containerTag) {
        List<String> out = new ArrayList<>();
        String container = XmlUtil.block(block, containerTag);
        if (container == null) return out;
        for (String s : XmlUtil.allValues(container, "ColorEntry")) {
            if (!s.isEmpty()) out.add(s);
        }
        return out;
    }

    static Caps parseCapabilities(String xml) {
        if (xml == null || (!xml.contains("ScannerElements") && !xml.contains("ScannerConfiguration"))) return null;
        Caps caps = new Caps();
        String desc = XmlUtil.block(xml, "ScannerDescription");
        if (desc != null) {
            String name = XmlUtil.firstTag(desc, "ScannerName");
            if (name != null && !name.isEmpty()) caps.scannerName = name;
        }
        String config = XmlUtil.block(xml, "ScannerConfiguration");
        if (config != null) {
            String dev = XmlUtil.block(config, "DeviceSettings");
            if (dev != null) {
                Set<String> formats = new HashSet<>();
                for (String raw : XmlUtil.allValues(dev, "FormatValue")) {
                    String f = normalizeFormat(raw);
                    if (!f.isEmpty()) formats.add(f);
                }
                caps.formats = new ArrayList<>(formats);
                Collections.sort(caps.formats);
                caps.contentTypes = XmlUtil.allValues(dev, "ContentTypeValue");
            }
            String platen = XmlUtil.block(config, "Platen");
            if (platen != null) {
                caps.supportsPlaten = true;
                caps.platenResolutions = parseResolutions(platen, "PlatenResolutions");
                caps.platenColors = parseColors(platen, "PlatenColor");
            }
            String adf = XmlUtil.block(config, "ADF");
            if (adf != null) {
                caps.supportsAdf = true;
                caps.adfResolutions = parseResolutions(adf, "ADFResolutions");
                caps.adfColors = parseColors(adf, "ADFColor");
            }
        }
        String ticket = XmlUtil.block(xml, "DefaultScanTicket");
        if (ticket != null) {
            String raw = XmlUtil.firstTag(ticket, "Format");
            if (raw != null) {
                String f = normalizeFormat(raw);
                if (!f.isEmpty()) caps.defaultFormat = f;
            }
        }
        if (caps.formats.isEmpty() && caps.defaultFormat != null) caps.formats.add(caps.defaultFormat);
        boolean hasAny = !caps.formats.isEmpty() || !caps.contentTypes.isEmpty()
                || !caps.platenResolutions.isEmpty() || !caps.adfResolutions.isEmpty()
                || !caps.platenColors.isEmpty() || !caps.adfColors.isEmpty();
        return hasAny ? caps : null;
    }

    private static List<Integer> supportedResolutions(String source, Caps caps) {
        if ("adf".equals(source) && caps != null && !caps.adfResolutions.isEmpty()) return caps.adfResolutions;
        if ("platen".equals(source) && caps != null && !caps.platenResolutions.isEmpty()) return caps.platenResolutions;
        if (caps != null && !caps.platenResolutions.isEmpty()) return caps.platenResolutions;
        if (caps != null && !caps.adfResolutions.isEmpty()) return caps.adfResolutions;
        List<Integer> defaults = new ArrayList<>();
        for (int v : DEFAULT_RESOLUTIONS) defaults.add(v);
        return defaults;
    }

    private static int resolveDpi(int requested, String source, Caps caps) {
        List<Integer> list = supportedResolutions(source, caps);
        int best = requested;
        int bestDist = Integer.MAX_VALUE;
        for (int v : list) {
            int d = Math.abs(v - requested);
            if (d < bestDist || (d == bestDist && v > best)) {
                bestDist = d;
                best = v;
            }
        }
        return list.isEmpty() ? requested : best;
    }

    private static String requestedColorValue(String option) {
        if ("color".equals(option)) return "RGB24";
        if ("lineart".equals(option)) return "BlackAndWhite1";
        return "Grayscale8";
    }

    private static String resolveColor(String option, String source, Caps caps) {
        String want = requestedColorValue(option);
        List<String> supported = new ArrayList<>();
        if ("adf".equals(source) && caps != null && !caps.adfColors.isEmpty()) supported = caps.adfColors;
        else if ("platen".equals(source) && caps != null && !caps.platenColors.isEmpty()) supported = caps.platenColors;
        if (supported.isEmpty() || supported.contains(want)) return want;
        for (String candidate : new String[]{want, "Grayscale8", "RGB24", "BlackAndWhite1"}) {
            if (supported.contains(candidate)) return candidate;
        }
        return supported.get(0);
    }

    private static String resolveFormat(Caps caps) {
        List<String> supported = caps == null ? Collections.emptyList() : caps.formats;
        if (supported.isEmpty()) return caps == null || caps.defaultFormat == null ? "dib" : caps.defaultFormat;
        for (String pref : new String[]{"jpeg", "png", "dib", "tiff"}) {
            if (supported.contains(pref)) return pref;
        }
        return supported.get(0);
    }

    private static String resolveContentType(Caps caps) {
        if (caps == null || caps.contentTypes.isEmpty()) return "Photo";
        for (String pref : new String[]{"Photo", "Auto", "Text", "Mixed", "Halftone"}) {
            for (String s : caps.contentTypes) if (s.equalsIgnoreCase(pref)) return s;
        }
        return caps.contentTypes.get(0);
    }

    static Ticket resolveTicket(ScanModels.ScanOptions opt, Caps caps) {
        Ticket t = new Ticket();
        t.source = "platen".equals(opt.source) ? "platen" : "adf";
        t.colorValue = resolveColor(opt.color, t.source, caps);
        t.dpi = resolveDpi(opt.dpi, t.source, caps);
        t.format = resolveFormat(caps);
        t.contentType = resolveContentType(caps);
        t.mediaWidth = opt.paper().wsdWidth();
        t.mediaHeight = opt.paper().wsdHeight();
        return t;
    }

    private static String documentExtension(String format) {
        if ("jpeg".equals(format)) return "JPG";
        if ("png".equals(format)) return "PNG";
        if ("tiff".equals(format)) return "TIF";
        return "BMP";
    }

    // ------------------------------------------------------------ 任务

    private static String machineId() {
        String name = Build.MODEL == null ? "android" : Build.MODEL;
        int hash = 0x811C9DC5;
        for (byte b : name.getBytes()) {
            hash = (hash ^ (b & 0xFF)) * 0x01000193;
        }
        return String.format("%08x", hash);
    }

    private static String currentOwner() {
        return OWNER_PREFIX + "/" + machineId() + "/" + android.os.Process.myPid();
    }

    private void cancelJob(String jobId) {
        if (jobId == null) return;
        try {
            post("CancelJob", "<sca:CancelJobRequest><sca:JobId>" + jobId + "</sca:JobId></sca:CancelJobRequest>", 5000);
        } catch (Exception ignored) {
        }
    }

    /** 清理此前本应用异常退出遗留的 WSD 任务，避免 CreateScanJob 被自己的旧任务阻塞。 */
    private void cancelAbandonedJobs() {
        try {
            Http.Response r = post("GetActiveJobs", "<sca:GetActiveJobsRequest/>", 4000);
            if (r.code != 200) return;
            String xml = r.text();
            Pattern p = Pattern.compile("<(?:\\w+:)?JobSummary>[\\s\\S]*?</(?:\\w+:)?JobSummary>");
            Matcher m = p.matcher(xml);
            while (m.find()) {
                String chunk = m.group();
                String id = XmlUtil.firstTag(chunk, "JobId");
                String owner = XmlUtil.firstTag(chunk, "JobOriginatingUserName");
                if (owner == null) owner = XmlUtil.firstTag(chunk, "JobName");
                if (id != null && owner != null && owner.startsWith(OWNER_PREFIX)) cancelJob(id);
            }
        } catch (Exception ignored) {
        }
    }

    private JobInfo createJob(Ticket ticket) throws ScanModels.ScanException {
        String owner = currentOwner();
        int images = "platen".equals(ticket.source) ? 1 : 0;
        String sourceValue = "platen".equals(ticket.source) ? "Platen" : "ADF";
        String body = "<sca:CreateScanJobRequest><sca:ScanTicket>\n"
                + "<sca:JobDescription><sca:JobName>" + owner + "</sca:JobName>"
                + "<sca:JobOriginatingUserName>" + owner + "</sca:JobOriginatingUserName>"
                + "<sca:JobInformation>echo-scan</sca:JobInformation></sca:JobDescription>\n"
                + "<sca:DocumentParameters><sca:Format>" + ticket.format + "</sca:Format>"
                + "<sca:ImagesToTransfer>" + images + "</sca:ImagesToTransfer>"
                + "<sca:ContentType>" + ticket.contentType + "</sca:ContentType>\n"
                + "<sca:InputSize><sca:InputMediaSize><sca:Width>" + ticket.mediaWidth + "</sca:Width>"
                + "<sca:Height>" + ticket.mediaHeight + "</sca:Height></sca:InputMediaSize></sca:InputSize>\n"
                + "<sca:InputSource>" + sourceValue + "</sca:InputSource>\n"
                + "<sca:MediaSides><sca:MediaFront>\n"
                + "<sca:ColorProcessing>" + ticket.colorValue + "</sca:ColorProcessing>\n"
                + "<sca:Resolution><sca:Width>" + ticket.dpi + "</sca:Width><sca:Height>" + ticket.dpi
                + "</sca:Height></sca:Resolution>\n"
                + "<sca:ScanRegion><sca:ScanRegionXOffset>0</sca:ScanRegionXOffset>"
                + "<sca:ScanRegionYOffset>0</sca:ScanRegionYOffset>"
                + "<sca:ScanRegionWidth>" + ticket.mediaWidth + "</sca:ScanRegionWidth>"
                + "<sca:ScanRegionHeight>" + ticket.mediaHeight + "</sca:ScanRegionHeight></sca:ScanRegion>\n"
                + "</sca:MediaFront></sca:MediaSides>\n"
                + "</sca:DocumentParameters>\n"
                + "</sca:ScanTicket></sca:CreateScanJobRequest>";
        long deadline = System.currentTimeMillis() + 30_000;
        while (true) {
            try {
                Http.Response r = post("CreateScanJob", body, 60000);
                String text = r.text();
                if (r.code == 200) {
                    String id = XmlUtil.firstTag(text, "JobId");
                    String token = XmlUtil.firstTag(text, "JobToken");
                    if (id != null && token != null) return new JobInfo(id, token);
                }
                String fault = XmlUtil.faultText(text);
                if (r.code >= 500 && fault.contains("NotAcceptingJobs") && System.currentTimeMillis() < deadline) {
                    SystemClock.sleep(500);
                    continue;
                }
                throw new ScanModels.ScanException("创建扫描任务失败（HTTP " + r.code + "）：" + fault);
            } catch (IOException e) {
                throw new ScanModels.ScanException("连接扫描仪失败：" + e.getMessage());
            }
        }
    }

    private Http.DownloadResult retrieveToFile(String jobId, String token, int timeoutMs,
                                               String ext, File destination) throws IOException {
        String body = "<sca:RetrieveImageRequest>\n"
                + "<sca:DocumentDescription><sca:DocumentName>IMAGE000." + ext + "</sca:DocumentName></sca:DocumentDescription>\n"
                + "<sca:JobId>" + jobId + "</sca:JobId>\n"
                + "<sca:JobToken>" + XmlUtil.escape(token) + "</sca:JobToken>\n"
                + "</sca:RetrieveImageRequest>";
        String fullAction = ACTION_PREFIX + "RetrieveImage";
        String contentType = "application/soap+xml; charset=utf-8; action=\"" + fullAction + "\"";
        return Http.downloadToFile(url, contentType, envelope(fullAction, body), destination, 8000, timeoutMs);
    }

    // ------------------------------------------------------------ 扫描流程

    ScanModels.PendingScan scan(Context ctx, ScanModels.ScanOptions opt, ScanModels.ProgressListener progress)
            throws ScanModels.ScanException {
        Caps caps = capabilities();
        Ticket ticket = resolveTicket(opt, caps);
        int dpi = ticket.dpi;
        File stageDir = ImagePipeline.makeStageDir(ctx);
        String jobId = null;
        try {
            progress.onProgress("正在准备扫描仪…");
            cancelAbandonedJobs();
            progress.onProgress("正在创建扫描任务…");
            JobInfo job = createJob(ticket);
            jobId = job.id;

            ScanModels.PendingScan pending = new ScanModels.PendingScan();
            pending.dpi = dpi;
            pending.format = opt.format;
            pending.color = opt.color;
            pending.source = ticket.source;
            pending.paperSize = opt.paperSize;
            pending.stageDir = stageDir;

            boolean multiPage = !"platen".equals(ticket.source);
            int timeout = dpi <= 300 ? 60000 : (dpi <= 600 ? 180000 : 400000);
            String ext = documentExtension(ticket.format);
            int retrieved = 0;
            while (retrieved < 99) {
                progress.onProgress(retrieved == 0 ? "正在扫描…" : "正在取回第 " + (retrieved + 1) + " 页…");
                File response = new File(stageDir, "response-" + (retrieved + 1) + ".part");
                Http.DownloadResult result = retrieveToFile(jobId, job.token, timeout, ext, response);
                if (result.code == 200) {
                    ImagePipeline.Outcome outcome;
                    try {
                        outcome = ImagePipeline.processFetchedFile(response, stageDir, retrieved + 1,
                                dpi, opt.format, "adf".equals(ticket.source));
                    } catch (ScanModels.ScanException e) {
                        response.delete();
                        if (retrieved == 0) throw new ScanModels.ScanException(
                                e.getMessage() == null || e.getMessage().isEmpty() ? "扫描图像解码失败。" : e.getMessage());
                        break;
                    }
                    response.delete();
                    if (outcome.kind == ImagePipeline.Outcome.Kind.FAILED) {
                        if (retrieved == 0) throw new ScanModels.ScanException("扫描图像解码失败。");
                        break;
                    } else if (outcome.kind == ImagePipeline.Outcome.Kind.BLACK) {
                        retrieved++;
                        pending.blackPages.add(retrieved);
                        progress.onProgress("已发现 " + pending.blackPages.size() + " 页全黑无效帧…");
                    } else {
                        retrieved++;
                        pending.pages.add(outcome.page);
                    }
                    pending.totalPages = retrieved;
                    if (!multiPage) break;
                } else {
                    response.delete();
                    if (retrieved > 0) break;
                    String fault = XmlUtil.faultText(result.errorBody);
                    if ("adf".equals(ticket.source)) {
                        throw new ScanModels.ScanException("扫描仪没有返回图像（可能进稿器缺纸或卡纸）：" + fault);
                    }
                    throw new ScanModels.ScanException("取回扫描图像失败（HTTP " + result.code + "）：" + fault);
                }
            }
            cancelJob(jobId);
            if (pending.pages.isEmpty()) {
                ImagePipeline.removeStageDir(stageDir);
                if (!pending.blackPages.isEmpty()) {
                    throw new ScanModels.ScanException("扫描仪返回的页面全是无效全黑帧（可能未就绪或进稿器走纸异常），请检查后重试。");
                }
                throw new ScanModels.ScanException("没有取到任何扫描页。");
            }
            return pending;
        } catch (IOException e) {
            cancelJob(jobId);
            ImagePipeline.removeStageDir(stageDir);
            throw new ScanModels.ScanException("取回扫描图像失败：" + (e.getMessage() == null ? "连接中断" : e.getMessage()));
        } catch (ScanModels.ScanException e) {
            cancelJob(jobId);
            ImagePipeline.removeStageDir(stageDir);
            throw e;
        }
    }
}

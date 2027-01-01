package com.echoes9.echoscan;

import android.content.Context;
import android.os.SystemClock;

import java.io.File;
import java.io.IOException;
import java.net.URL;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** eSCL / AirScan 客户端（ScannerCapabilities → ScanJobs → NextDocument）。 */
final class ESCLScanner {
    final String host;
    final int port;
    final boolean tls;
    final String base;

    ESCLScanner(String host, int port, boolean tls) {
        this.host = host;
        this.port = port;
        this.tls = tls;
        this.base = (tls ? "https" : "http") + "://" + host + ":" + port;
    }

    static final class SourceCaps {
        Integer maxWidth;
        Integer maxHeight;
        List<Integer> resolutions = new ArrayList<>();
        Integer minDpi;
        Integer maxDpi;
        Integer stepDpi;
    }

    static final class Capabilities {
        String makeAndModel;
        Integer maxWidth;
        Integer maxHeight;
        Integer minDpi;
        Integer maxDpi;
        Integer stepDpi;
        boolean supportsPlaten;
        boolean supportsAdf;
        SourceCaps platen;
        SourceCaps adf;
    }

    static Capabilities fetchCapabilities(String host, int port, boolean tls, int timeoutMs) {
        String url = (tls ? "https" : "http") + "://" + host + ":" + port + "/eSCL/ScannerCapabilities";
        try {
            Http.Response r = Http.get(url, timeoutMs);
            if (r.code != 200) return null;
            return parseCapabilities(r.text());
        } catch (Exception e) {
            return null;
        }
    }

    private static SourceCaps parseSource(String block) {
        SourceCaps sc = new SourceCaps();
        sc.maxWidth = parsePositiveInt(XmlUtil.firstTag(block, "MaxWidth"), 100);
        sc.maxHeight = parsePositiveInt(XmlUtil.firstTag(block, "MaxHeight"), 100);
        Set<Integer> res = new HashSet<>();
        for (String s : XmlUtil.allValues(block, "XResolution")) {
            try {
                int v = Integer.parseInt(s);
                if (v >= 50 && v <= 2400) res.add(v);
            } catch (NumberFormatException ignored) {
            }
        }
        sc.resolutions = new ArrayList<>(res);
        Collections.sort(sc.resolutions);
        sc.minDpi = parsePositiveInt(XmlUtil.firstTag(block, "XResolutionMin"), 50);
        Integer maxD = parsePositiveInt(XmlUtil.firstTag(block, "XResolutionMax"), 75);
        if (maxD != null && maxD <= 2400) sc.maxDpi = maxD;
        Integer step = parsePositiveInt(XmlUtil.firstTag(block, "XResolutionStep"), 1);
        if (step != null) sc.stepDpi = step;
        return sc;
    }

    private static Integer parsePositiveInt(String s, int min) {
        if (s == null) return null;
        try {
            int v = Integer.parseInt(s.trim());
            return v >= min ? v : null;
        } catch (NumberFormatException e) {
            return null;
        }
    }

    static Capabilities parseCapabilities(String xml) {
        if (xml == null || !xml.contains("ScannerCapabilities")) return null;
        Capabilities caps = new Capabilities();
        String model = XmlUtil.firstTag(xml, "MakeAndModel");
        if (model != null && !model.isEmpty()) caps.makeAndModel = model;
        caps.supportsPlaten = xml.contains("Platen");
        caps.supportsAdf = xml.contains("Adf") || xml.contains("Feeder");
        Integer w = parsePositiveInt(XmlUtil.firstTag(xml, "MaxWidth"), 600);
        if (w != null) caps.maxWidth = w;
        Integer h = parsePositiveInt(XmlUtil.firstTag(xml, "MaxHeight"), 600);
        if (h != null) caps.maxHeight = h;
        caps.minDpi = parsePositiveInt(XmlUtil.firstTag(xml, "XResolutionMin"), 50);
        Integer maxD = parsePositiveInt(XmlUtil.firstTag(xml, "XResolutionMax"), 75);
        if (maxD != null && maxD <= 2400) caps.maxDpi = maxD;
        Integer step = parsePositiveInt(XmlUtil.firstTag(xml, "XResolutionStep"), 1);
        if (step != null) caps.stepDpi = step;

        String platenBlock = XmlUtil.block(xml, "PlatenInputCaps");
        if (platenBlock == null) platenBlock = XmlUtil.block(xml, "Platen");
        if (platenBlock != null) {
            caps.supportsPlaten = true;
            caps.platen = parseSource(platenBlock);
        }
        String adfRoot = XmlUtil.block(xml, "Adf");
        if (adfRoot != null) {
            caps.supportsAdf = true;
            String adfBlock = XmlUtil.block(adfRoot, "AdfSimplexInputCaps");
            if (adfBlock == null) adfBlock = XmlUtil.block(adfRoot, "AdfDuplexInputCaps");
            if (adfBlock == null) adfBlock = adfRoot;
            caps.adf = parseSource(adfBlock);
        } else {
            String feeder = XmlUtil.block(xml, "Feeder");
            if (feeder != null) {
                caps.supportsAdf = true;
                caps.adf = parseSource(feeder);
            }
        }
        return caps;
    }

    private ScanModels.PendingScan doScan(Context ctx, ScanModels.ScanOptions opt, Capabilities caps,
                                          ScanModels.ProgressListener progress) throws ScanModels.ScanException {
        boolean platen = !"adf".equals(opt.source);
        SourceCaps sourceCaps = platen ? (caps == null ? null : caps.platen) : (caps == null ? null : caps.adf);

        int dpi = opt.dpi;
        if (sourceCaps != null && !sourceCaps.resolutions.isEmpty()) {
            int best = dpi, bestDist = Integer.MAX_VALUE;
            for (int v : sourceCaps.resolutions) {
                int d = Math.abs(v - dpi);
                if (d < bestDist || (d == bestDist && v > best)) {
                    bestDist = d;
                    best = v;
                }
            }
            dpi = best;
        } else {
            Integer minD = sourceCaps != null && sourceCaps.minDpi != null ? sourceCaps.minDpi
                    : (caps == null ? null : caps.minDpi);
            Integer maxD = sourceCaps != null && sourceCaps.maxDpi != null ? sourceCaps.maxDpi
                    : (caps == null ? null : caps.maxDpi);
            Integer step = sourceCaps != null && sourceCaps.stepDpi != null ? sourceCaps.stepDpi
                    : (caps == null ? null : caps.stepDpi);
            if (minD != null && dpi < minD) dpi = minD;
            if (maxD != null && dpi > maxD) dpi = maxD;
            if (step != null && step > 1) {
                int baseD = minD != null ? minD : 75;
                int steps = Math.max(1, (int) Math.round((double) (dpi - baseD) / step));
                dpi = baseD + steps * step;
            }
        }

        int width = Math.max(1, opt.paper().esclWidth());
        int height = Math.max(1, opt.paper().esclHeight());
        Integer maxW = sourceCaps != null && sourceCaps.maxWidth != null ? sourceCaps.maxWidth
                : (caps == null ? null : caps.maxWidth);
        Integer maxH = sourceCaps != null && sourceCaps.maxHeight != null ? sourceCaps.maxHeight
                : (caps == null ? null : caps.maxHeight);
        if (maxW != null) width = Math.min(width, maxW);
        if (maxH != null) height = Math.min(height, maxH);

        String colorValue;
        if ("color".equals(opt.color)) colorValue = "RGB24";
        else if ("lineart".equals(opt.color)) colorValue = "BlackAndWhite1";
        else colorValue = "Grayscale8";
        String sourceValue = platen ? "Platen" : "Feeder";

        String settings = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                + "<scan:ScanSettings xmlns:scan=\"http://schemas.hp.com/imaging/escl/2011/05/03\" xmlns:pwg=\"http://www.pwg.org/schemas/2010/12/sm\">\n"
                + "  <pwg:Version>2.0</pwg:Version>\n"
                + "  <pwg:ScanRegions><pwg:ScanRegion>\n"
                + "    <pwg:XOffset>0</pwg:XOffset><pwg:YOffset>0</pwg:YOffset>\n"
                + "    <pwg:Width>" + width + "</pwg:Width><pwg:Height>" + height + "</pwg:Height>\n"
                + "    <pwg:ContentRegionUnits>3</pwg:ContentRegionUnits>\n"
                + "  </pwg:ScanRegion></pwg:ScanRegions>\n"
                + "  <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>\n"
                + "  <scan:DocumentFormatExt>image/jpeg</scan:DocumentFormatExt>\n"
                + "  <pwg:InputSource>" + sourceValue + "</pwg:InputSource>\n"
                + "  <scan:ColorMode>" + colorValue + "</scan:ColorMode>\n"
                + "  <scan:XResolution>" + dpi + "</scan:XResolution>\n"
                + "  <scan:YResolution>" + dpi + "</scan:YResolution>\n"
                + "</scan:ScanSettings>";

        String jobUrl;
        try {
            progress.onProgress("正在创建扫描任务…");
            Http.Response create = Http.post(base + "/eSCL/ScanJobs", "text/xml; charset=utf-8", settings, 8000, 20000);
            if (create.code != 200 && create.code != 201) {
                if (create.code == 404 || create.code == 405 || create.code == 501) {
                    throw new ScanModels.ESCLUnsupportedException("eSCL 扫描接口不可用（HTTP " + create.code + "）");
                }
                throw new ScanModels.ScanException("创建扫描任务失败（HTTP " + create.code + "）："
                        + XmlUtil.faultText(create.text()));
            }
            if (create.location == null || create.location.isEmpty()) {
                throw new ScanModels.ScanException("扫描仪没有返回任务地址。");
            }
            try {
                jobUrl = new URL(new URL(base + "/"), create.location).toString();
            } catch (Exception e) {
                throw new ScanModels.ScanException("扫描仪返回的任务地址无效。");
            }
        } catch (IOException e) {
            throw new ScanModels.ScanException("连接扫描仪失败：" + e.getMessage());
        }

        File stageDir = ImagePipeline.makeStageDir(ctx);
        File currentDest = null;
        boolean success = false;
        try {
            ScanModels.PendingScan pending = new ScanModels.PendingScan();
            pending.dpi = dpi;
            pending.format = opt.format;
            pending.color = opt.color;
            pending.source = opt.source;
            pending.paperSize = opt.paperSize;
            pending.stageDir = stageDir;

            long deadline = System.currentTimeMillis() + (dpi >= 600 ? 300_000L : 120_000L);
            int retrieved = 0;
            String nextUrl = jobUrl + (jobUrl.endsWith("/") ? "" : "/") + "NextDocument";
            while (retrieved < 100) {
                progress.onProgress(retrieved == 0 ? "正在扫描…" : "正在取回第 " + (retrieved + 1) + " 页…");
                File dest = new File(stageDir, "response-" + (retrieved + 1) + ".part");
                currentDest = dest;
                Http.DownloadResult result;
                try {
                    result = Http.downloadToFile(nextUrl, null, null, dest, 8000, 90000);
                } catch (IOException e) {
                    if (retrieved > 0) break;
                    throw new ScanModels.ScanException("取回扫描图像超时，请确认扫描仪在线后重试。");
                }
                if (result.code == 200) {
                    ImagePipeline.Outcome outcome;
                    try {
                        outcome = ImagePipeline.processFetchedFile(dest, stageDir, retrieved + 1,
                                dpi, opt.format, !platen);
                    } catch (ScanModels.ScanException e) {
                        dest.delete();
                        if (retrieved == 0) throw e;
                        break;
                    }
                    dest.delete();
                    if (outcome.kind == ImagePipeline.Outcome.Kind.FAILED) {
                        if (retrieved == 0) throw new ScanModels.ScanException("扫描仪返回的数据里没有图像内容。");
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
                    if (platen) break;
                    continue;
                }
                dest.delete();
                if (result.code == 404 || result.code == 410) break;
                if (result.code == 503 || result.code == 502 || result.code == 409 || result.code == 204) {
                    if (System.currentTimeMillis() > deadline) {
                        throw new ScanModels.ScanException("取回扫描图像超时。");
                    }
                    SystemClock.sleep(150);
                    continue;
                }
                throw new ScanModels.ScanException("取回扫描图像失败（HTTP " + result.code + "）。");
            }
            if (pending.pages.isEmpty()) {
                if (!pending.blackPages.isEmpty()) {
                    throw new ScanModels.ScanException("扫描仪返回的页面全是无效全黑帧（可能未就绪或进稿器走纸异常），请检查后重试。");
                }
                throw new ScanModels.ScanException("没有取到任何扫描页。");
            }
            success = true;
            return pending;
        } finally {
            try {
                Http.delete(jobUrl, 5000);
            } catch (Exception ignored) {
            }
            if (!success) ImagePipeline.removeStageDir(stageDir);
        }
    }

    ScanModels.PendingScan scan(Context ctx, ScanModels.ScanOptions opt, ScanModels.ProgressListener progress)
            throws ScanModels.ScanException {
        Capabilities caps = fetchCapabilities(host, port, tls, 3000);
        return doScan(ctx, opt, caps, progress);
    }
}

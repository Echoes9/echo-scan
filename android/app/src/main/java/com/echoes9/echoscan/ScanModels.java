package com.echoes9.echoscan;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/** 核心数据模型：设备、纸张、扫描参数、待保存结果。 */
final class ScanModels {
    private ScanModels() {}

    static class ScanException extends Exception {
        ScanException(String message) { super(message); }
    }

    /** eSCL 服务存在但本机未实现扫描任务接口（如部分 HP 固件），用于回退 WSD。 */
    static class ESCLUnsupportedException extends ScanException {
        ESCLUnsupportedException(String message) { super(message); }
    }

    static final class ScanDevice {
        String host;
        String name;
        Integer esclPort;
        boolean esclTls;
        Integer wsdPort;
        String wsdPath;

        ScanDevice(String host, String name) {
            this.host = host;
            this.name = name == null || name.isEmpty() ? "扫描仪 (" + host + ")" : name;
        }

        String displayName() {
            String n = name == null || name.isEmpty() ? "扫描仪" : name;
            return n.contains(host) ? n : n + " · " + host;
        }

        String protocols() {
            List<String> parts = new ArrayList<>();
            if (esclPort != null) parts.add("eSCL");
            if (wsdPort != null) parts.add("WSD");
            return String.join(" + ", parts);
        }
    }

    static final class PaperSize {
        final String id;
        final String title;
        final double widthMM;
        final double heightMM;

        PaperSize(String id, String title, double widthMM, double heightMM) {
            this.id = id;
            this.title = title;
            this.widthMM = widthMM;
            this.heightMM = heightMM;
        }

        int wsdWidth() { return (int) Math.round(widthMM / 25.4 * 1000.0); }
        int wsdHeight() { return (int) Math.round(heightMM / 25.4 * 1000.0); }
        int esclWidth() { return (int) Math.round(widthMM / 25.4 * 300.0); }
        int esclHeight() { return (int) Math.round(heightMM / 25.4 * 300.0); }

        String menuTitle() {
            return title + " · " + Math.round(widthMM) + "×" + Math.round(heightMM) + " mm";
        }

        static final PaperSize[] ALL = {
                new PaperSize("a4", "A4", 210.0, 297.0),
                new PaperSize("a5", "A5", 148.0, 210.0),
                new PaperSize("b5", "B5 (JIS)", 182.0, 257.0),
                new PaperSize("letter", "Letter", 215.9, 279.4),
                new PaperSize("legal", "Legal", 215.9, 355.6),
                new PaperSize("photo4x6", "6寸照片", 102.0, 152.0),
        };

        static PaperSize resolve(String id) {
            for (PaperSize p : ALL) if (p.id.equals(id)) return p;
            return ALL[0];
        }

        static String[] titles() {
            String[] out = new String[ALL.length];
            for (int i = 0; i < ALL.length; i++) out[i] = ALL[i].menuTitle();
            return out;
        }

        static int indexOf(String id) {
            for (int i = 0; i < ALL.length; i++) if (ALL[i].id.equals(id)) return i;
            return 0;
        }
    }

    static final class ScanOptions {
        String source = "platen"; // platen | adf
        String color = "color";   // color | gray | lineart
        int dpi = 300;
        String format = "pdf";    // pdf | jpg | png
        String paperSize = "a4";

        PaperSize paper() { return PaperSize.resolve(paperSize); }
    }

    static final class StagedPage {
        final int number;
        final File file;

        StagedPage(int number, File file) {
            this.number = number;
            this.file = file;
        }
    }

    static final class PendingScan {
        final List<StagedPage> pages = new ArrayList<>();
        final List<Integer> blackPages = new ArrayList<>();
        int totalPages;
        int dpi;
        String format;
        String color;
        String source;
        String paperSize;
        File stageDir;

        int pageCount() { return pages.size(); }
        int skippedBlack() { return blackPages.size(); }
    }

    interface ProgressListener {
        void onProgress(String message);
    }
}

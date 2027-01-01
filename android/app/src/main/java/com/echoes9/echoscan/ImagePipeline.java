package com.echoes9.echoscan;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Rect;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;

import androidx.core.content.FileProvider;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;

/** 图像提取/解码、全黑页检测、逐页暂存、保存到系统「文档/ECHO扫描」。 */
final class ImagePipeline {
    private ImagePipeline() {}

    private static final String STAGE_ROOT = "echo-scan-stage";
    private static final int[] DIB_HEADER_SIZES = {40, 52, 56, 108, 124};

    static final class Sink {
        final String uri;
        final String name;
        final String displayPath;

        Sink(String uri, String name, String displayPath) {
            this.uri = uri;
            this.name = name;
            this.displayPath = displayPath;
        }
    }

    static final class Outcome {
        enum Kind {FAILED, BLACK, STAGED}
        final Kind kind;
        final ScanModels.StagedPage page;

        private Outcome(Kind kind, ScanModels.StagedPage page) {
            this.kind = kind;
            this.page = page;
        }

        static Outcome failed() { return new Outcome(Kind.FAILED, null); }
        static Outcome black() { return new Outcome(Kind.BLACK, null); }
        static Outcome staged(ScanModels.StagedPage p) { return new Outcome(Kind.STAGED, p); }
    }

    // ---------------------------------------------------------------- 暂存目录

    static File makeStageDir(Context ctx) throws ScanModels.ScanException {
        File base = new File(ctx.getCacheDir(), STAGE_ROOT);
        if (!base.exists() && !base.mkdirs()) {
            throw new ScanModels.ScanException("无法创建临时暂存目录。");
        }
        File dir = new File(base, UUID.randomUUID().toString());
        if (!dir.mkdirs()) throw new ScanModels.ScanException("无法创建临时暂存目录。");
        return dir;
    }

    static void removeStageDir(File dir) {
        if (dir == null) return;
        File[] files = dir.listFiles();
        if (files != null) for (File f : files) f.delete();
        dir.delete();
    }

    static void purgeStale(Context ctx) {
        File base = new File(ctx.getCacheDir(), STAGE_ROOT);
        File[] dirs = base.listFiles();
        if (dirs == null) return;
        long now = System.currentTimeMillis();
        for (File d : dirs) {
            if (d.isDirectory() && now - d.lastModified() > 3600_000L) removeStageDir(d);
        }
    }

    // ---------------------------------------------------------------- 图像定位与解码

    private static final class Part {
        final int kind; // 0 = BMP/DIB, 1 = JPEG, 2 = PNG, 3 = TIFF
        final long offset;
        final long length;

        Part(int kind, long offset, long length) {
            this.kind = kind;
            this.offset = offset;
            this.length = length;
        }
    }

    private static long findBytes(RandomAccessFile raf, byte[] needle, long from, long end) throws IOException {
        if (needle.length == 0 || from >= end) return -1;
        int overlap = needle.length - 1;
        byte[] tail = new byte[0];
        long pos = from;
        while (pos < end) {
            int want = (int) Math.min(64 * 1024, end - pos);
            byte[] buf = new byte[tail.length + want];
            System.arraycopy(tail, 0, buf, 0, tail.length);
            raf.seek(pos);
            raf.readFully(buf, tail.length, want);
            long base = pos - tail.length;
            int limit = buf.length - needle.length;
            outer:
            for (int i = 0; i <= limit; i++) {
                for (int j = 0; j < needle.length; j++) {
                    if (buf[i + j] != needle[j]) continue outer;
                }
                return base + i;
            }
            int keep = Math.min(overlap, buf.length);
            tail = Arrays.copyOfRange(buf, buf.length - keep, buf.length);
            pos += want;
        }
        return -1;
    }

    private static int readU16(RandomAccessFile raf, long pos) throws IOException {
        raf.seek(pos);
        int b0 = raf.read();
        int b1 = raf.read();
        return (b0 & 0xFF) | ((b1 & 0xFF) << 8);
    }

    private static long readU32(RandomAccessFile raf, long pos) throws IOException {
        raf.seek(pos);
        byte[] b = new byte[4];
        raf.readFully(b);
        return (b[0] & 0xFFL) | ((b[1] & 0xFFL) << 8) | ((b[2] & 0xFFL) << 16) | ((b[3] & 0xFFL) << 24);
    }

    private static int readI32(RandomAccessFile raf, long pos) throws IOException {
        return (int) readU32(raf, pos);
    }

    private static boolean isDibHeaderSize(long value) {
        for (int s : DIB_HEADER_SIZES) if (value == s) return true;
        return false;
    }

    private static Part locateImage(File file) throws IOException, ScanModels.ScanException {
        long len = file.length();
        if (len < 16) throw new ScanModels.ScanException("扫描仪返回的数据里没有图像内容。");
        try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
            byte[] head = new byte[8];
            raf.readFully(head);
            int a0 = head[0] & 0xFF, a1 = head[1] & 0xFF;
            if (a0 == 0xFF && a1 == 0xD8) return new Part(1, 0, len);
            if (a0 == 0x89 && head[1] == 'P' && head[2] == 'N' && head[3] == 'G') return new Part(2, 0, len);
            if ((a0 == 'I' && a1 == 'I' && head[2] == 0x2A && head[3] == 0) ||
                    (a0 == 'M' && a1 == 'M' && head[2] == 0 && head[3] == 0x2A)) return new Part(3, 0, len);
            if (a0 == 'B' && a1 == 'M') return new Part(0, 0, len);
            long firstU32 = readU32(raf, 0);
            if (isDibHeaderSize(firstU32)) {
                int w = readI32(raf, 4);
                int h = readI32(raf, 8);
                if (w > 0 && h != 0 && w < 30000 && Math.abs(h) < 30000) return new Part(0, 0, len);
            }

            byte[] marker = "image/".getBytes(StandardCharsets.US_ASCII);
            long search = 0;
            while (true) {
                long m = findBytes(raf, marker, search, len);
                if (m < 0) break;
                raf.seek(m + 6);
                byte[] sub = new byte[32];
                int n = raf.read(sub, 0, sub.length);
                if (n > 0) {
                    int endIdx = 0;
                    while (endIdx < n) {
                        char c = (char) (sub[endIdx] & 0xFF);
                        if (c == ';' || c == '\r' || c == '\n' || c == ' ' || c == '\t') break;
                        endIdx++;
                    }
                    String subtype = new String(sub, 0, endIdx, StandardCharsets.US_ASCII).toLowerCase(Locale.ROOT);
                    int kind = -1;
                    if (subtype.contains("bmp") || subtype.contains("dib")) kind = 0;
                    else if (subtype.contains("jpeg") || subtype.contains("jpg")) kind = 1;
                    else if (subtype.contains("png")) kind = 2;
                    else if (subtype.contains("tif")) kind = 3;
                    if (kind >= 0) {
                        byte[] crlfcrlf = {13, 10, 13, 10};
                        long headerEnd = findBytes(raf, crlfcrlf, m + 6, len);
                        if (headerEnd >= 0) {
                            long start = headerEnd + 4;
                            byte[] boundary = {13, 10, 45, 45};
                            long boundaryPos = findBytes(raf, boundary, start, len);
                            long end = boundaryPos >= 0 ? boundaryPos : len;
                            if (end > start) {
                                if (kind == 0) {
                                    // 校验确实是合法 DIB / BMP
                                    raf.seek(start);
                                    int b0 = raf.read();
                                    int b1 = raf.read();
                                    boolean ok;
                                    if (b0 == 'B' && b1 == 'M') {
                                        ok = start + 54 <= len && isDibHeaderSize(readU32(raf, start + 14));
                                    } else {
                                        long hs = readU32(raf, start);
                                        ok = isDibHeaderSize(hs);
                                    }
                                    if (ok) return new Part(kind, start, end - start);
                                } else {
                                    return new Part(kind, start, end - start);
                                }
                            }
                        }
                    }
                }
                search = m + 6;
            }

            // 兜底：正文里寻找带合法头的 BM 文件头
            long from = 0;
            while (true) {
                long mark = findBytes(raf, new byte[]{'B', 'M'}, from, len);
                if (mark < 0) break;
                if (mark + 54 <= len && isDibHeaderSize(readU32(raf, mark + 14))) {
                    long size = readU32(raf, mark + 2);
                    long partLen = (size >= 54 && mark + size <= len) ? size : len - mark;
                    return new Part(0, mark, partLen);
                }
                from = mark + 2;
            }
        }
        throw new ScanModels.ScanException("扫描仪返回的数据里没有图像内容。");
    }

    private static Bitmap decodePart(File source, Part part, File stageDir) throws ScanModels.ScanException {
        try {
            if (part.kind == 0) return decodeDib(source, part, stageDir);
            File target = source;
            File tempPart = null;
            if (part.offset != 0 || part.length != source.length()) {
                tempPart = new File(stageDir, "part-" + UUID.randomUUID() + ".bin");
                try (RandomAccessFile raf = new RandomAccessFile(source, "r");
                     OutputStream os = new FileOutputStream(tempPart)) {
                    raf.seek(part.offset);
                    byte[] buf = new byte[64 * 1024];
                    long remain = part.length;
                    while (remain > 0) {
                        int n = raf.read(buf, 0, (int) Math.min(buf.length, remain));
                        if (n <= 0) break;
                        os.write(buf, 0, n);
                        remain -= n;
                    }
                }
                target = tempPart;
            }
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inPreferredConfig = Bitmap.Config.ARGB_8888;
            Bitmap bitmap = BitmapFactory.decodeFile(target.getAbsolutePath(), opts);
            if (tempPart != null) tempPart.delete();
            if (bitmap == null) throw new ScanModels.ScanException("扫描图像解码失败。");
            return bitmap;
        } catch (OutOfMemoryError e) {
            throw new ScanModels.ScanException("图像过大，内存不足，请降低分辨率后重试。");
        } catch (IOException e) {
            throw new ScanModels.ScanException("读取扫描图像失败：" + e.getMessage());
        }
    }

    private static Bitmap decodeDib(File source, Part part, File stageDir) throws IOException, ScanModels.ScanException {
        try (RandomAccessFile raf = new RandomAccessFile(source, "r")) {
            long start = part.offset;
            raf.seek(start);
            int b0 = raf.read(), b1 = raf.read();
            boolean hasBm = (b0 == 'B' && b1 == 'M');
            long dibOffset = hasBm ? start + 14 : start;
            long headerSize = readU32(raf, dibOffset);
            if (!isDibHeaderSize(headerSize)) throw new ScanModels.ScanException("不支持的位图格式。");
            int width = readI32(raf, dibOffset + 4);
            int rawHeight = readI32(raf, dibOffset + 8);
            int bpp = readU16(raf, dibOffset + 14);
            long compression = readU32(raf, dibOffset + 16);
            long colorsUsed = readU32(raf, dibOffset + 32);
            boolean topDown = rawHeight < 0;
            int height = Math.abs(rawHeight);
            if (width <= 0 || height <= 0 || width > 30000 || height > 30000) {
                throw new ScanModels.ScanException("位图尺寸无效。");
            }
            if (compression != 0 || (bpp != 32 && bpp != 24 && bpp != 8 && bpp != 1)) {
                return decodeBmpFallback(source, part, stageDir);
            }
            int paletteCount = 0;
            int[] palette = null;
            if (bpp <= 8) {
                paletteCount = (int) (colorsUsed > 0 ? colorsUsed : (1L << bpp));
                paletteCount = Math.min(paletteCount, 256);
                palette = new int[paletteCount];
                long palOff = dibOffset + headerSize;
                for (int i = 0; i < paletteCount; i++) {
                    raf.seek(palOff + i * 4L);
                    int pb = raf.read(), pg = raf.read(), pr = raf.read();
                    raf.read();
                    palette[i] = 0xFF000000 | ((pr & 0xFF) << 16) | ((pg & 0xFF) << 8) | (pb & 0xFF);
                }
            }
            long pixelStart;
            if (hasBm) {
                long offBits = readU32(raf, start + 10);
                if (offBits >= 54 && start + offBits < start + part.length) {
                    pixelStart = start + offBits;
                } else {
                    pixelStart = dibOffset + headerSize + paletteCount * 4L;
                }
            } else {
                pixelStart = dibOffset + headerSize + paletteCount * 4L;
            }
            long rowStride = (((long) width * bpp + 31) / 32) * 4;
            long required = pixelStart + rowStride * height;
            if (required > start + part.length + 8) {
                // 数据截断
                throw new ScanModels.ScanException("位图数据不完整。");
            }
            Bitmap bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
            int maxChunkBytes = 4 * 1024 * 1024;
            int rowsPerChunk = Math.max(1, (int) Math.min(height, maxChunkBytes / Math.max(1, rowStride)));
            int[] pixels = new int[rowsPerChunk * width];
            byte[] row = new byte[(int) rowStride];
            for (int chunkStart = 0; chunkStart < height; chunkStart += rowsPerChunk) {
                int rows = Math.min(rowsPerChunk, height - chunkStart);
                for (int j = 0; j < rows; j++) {
                    int logicalRow = chunkStart + j;
                    int sourceRow = topDown ? logicalRow : (height - 1 - logicalRow);
                    raf.seek(pixelStart + sourceRow * rowStride);
                    raf.readFully(row, 0, (int) rowStride);
                    int base = j * width;
                    if (bpp == 32) {
                        for (int x = 0; x < width; x++) {
                            int o = x * 4;
                            int blue = row[o] & 0xFF;
                            int green = row[o + 1] & 0xFF;
                            int red = row[o + 2] & 0xFF;
                            // 第 4 字节按 BMP 规范是保留位，统一忽略 alpha，避免 0x00 被当成透明
                            pixels[base + x] = 0xFF000000 | (red << 16) | (green << 8) | blue;
                        }
                    } else if (bpp == 24) {
                        for (int x = 0; x < width; x++) {
                            int o = x * 3;
                            int blue = row[o] & 0xFF;
                            int green = row[o + 1] & 0xFF;
                            int red = row[o + 2] & 0xFF;
                            pixels[base + x] = 0xFF000000 | (red << 16) | (green << 8) | blue;
                        }
                    } else if (bpp == 8) {
                        for (int x = 0; x < width; x++) {
                            int idx = row[x] & 0xFF;
                            pixels[base + x] = idx < paletteCount ? palette[idx]
                                    : (0xFF000000 | (idx << 16) | (idx << 8) | idx);
                        }
                    } else { // 1bpp
                        for (int x = 0; x < width; x++) {
                            int idx = (row[x >> 3] >> (7 - (x & 7))) & 1;
                            pixels[base + x] = idx < paletteCount ? palette[idx] : (idx == 1 ? 0xFFFFFFFF : 0xFF000000);
                        }
                    }
                }
                bitmap.setPixels(pixels, 0, width, 0, chunkStart, width, rows);
            }
            return bitmap;
        } catch (OutOfMemoryError e) {
            throw new ScanModels.ScanException("图像过大，内存不足，请降低分辨率后重试。");
        }
    }

    private static Bitmap decodeBmpFallback(File source, Part part, File stageDir) throws IOException, ScanModels.ScanException {
        File temp = new File(stageDir, "fallback-" + UUID.randomUUID() + ".bmp");
        try (RandomAccessFile raf = new RandomAccessFile(source, "r");
             OutputStream os = new FileOutputStream(temp)) {
            raf.seek(part.offset);
            byte[] first = new byte[(int) Math.min(2, part.length)];
            raf.readFully(first);
            boolean hasBm = first.length >= 2 && first[0] == 'B' && first[1] == 'M';
            long totalLen = part.length + (hasBm ? 0 : 14);
            if (!hasBm) {
                long dibSize = readU32(raf, part.offset);
                int bpp = readU16(raf, part.offset + 14);
                long colorsUsed = readU32(raf, part.offset + 32);
                long palette = bpp <= 8 ? (colorsUsed > 0 ? colorsUsed : (1L << bpp)) * 4 : 0;
                long offBits = 14 + dibSize + palette;
                byte[] header = new byte[14];
                header[0] = 'B'; header[1] = 'M';
                long size = totalLen;
                header[2] = (byte) size; header[3] = (byte) (size >> 8);
                header[4] = (byte) (size >> 16); header[5] = (byte) (size >> 24);
                header[10] = (byte) offBits; header[11] = (byte) (offBits >> 8);
                header[12] = (byte) (offBits >> 16); header[13] = (byte) (offBits >> 24);
                os.write(header);
            }
            raf.seek(part.offset);
            byte[] buf = new byte[64 * 1024];
            long remain = part.length;
            while (remain > 0) {
                int n = raf.read(buf, 0, (int) Math.min(buf.length, remain));
                if (n <= 0) break;
                os.write(buf, 0, n);
                remain -= n;
            }
        }
        Bitmap bitmap = BitmapFactory.decodeFile(temp.getAbsolutePath());
        temp.delete();
        if (bitmap == null) throw new ScanModels.ScanException("不支持的位图格式。");
        return bitmap;
    }

    private static Bitmap rotate180(Bitmap src) {
        try {
            Matrix matrix = new Matrix();
            matrix.postRotate(180);
            Bitmap out = Bitmap.createBitmap(src, 0, 0, src.getWidth(), src.getHeight(), matrix, false);
            if (out != src) src.recycle();
            return out;
        } catch (OutOfMemoryError e) {
            return src;
        }
    }

    private static boolean isAllBlack(Bitmap bitmap) {
        int width = bitmap.getWidth();
        int height = bitmap.getHeight();
        if (width <= 0 || height <= 0) return false;
        int maxSide = 64;
        float scale = Math.max(width, height) > maxSide ? (float) maxSide / Math.max(width, height) : 1f;
        int sw = Math.max(1, Math.round(width * scale));
        int sh = Math.max(1, Math.round(height * scale));
        Bitmap small = Bitmap.createBitmap(sw, sh, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(small);
        Paint paint = new Paint();
        paint.setFilterBitmap(true);
        canvas.drawBitmap(bitmap, null, new Rect(0, 0, sw, sh), paint);
        int[] pixels = new int[sw * sh];
        small.getPixels(pixels, 0, sw, 0, 0, sw, sh);
        small.recycle();
        int dark = 0, bright = 0;
        long sum = 0;
        for (int p : pixels) {
            int r = (p >> 16) & 0xFF;
            int g = (p >> 8) & 0xFF;
            int b = p & 0xFF;
            int lum = (299 * r + 587 * g + 114 * b) / 1000;
            sum += lum;
            if (lum <= 48) dark++;
            if (lum >= 96) bright++;
        }
        int total = pixels.length;
        double mean = (double) sum / total;
        return dark * 100L >= total * 97L && bright * 200L <= total * 3L && mean <= 8.0;
    }

    // ---------------------------------------------------------------- 逐页处理

    static Outcome processFetchedFile(File responseFile, File stageDir, int number, int dpi,
                                      String format, boolean rotate180) throws ScanModels.ScanException {
        Part part;
        try {
            part = locateImage(responseFile);
        } catch (IOException e) {
            throw new ScanModels.ScanException("读取扫描图像失败：" + e.getMessage());
        }
        Bitmap page = decodePart(responseFile, part, stageDir);
        boolean black = isAllBlack(page);
        if (black) {
            page.recycle();
            return Outcome.black();
        }
        if (rotate180) page = rotate180(page);
        try {
            String ext = "png".equals(format) ? "png" : "jpg";
            File target = new File(stageDir, "page-" + number + "." + ext);
            try (OutputStream os = new FileOutputStream(target)) {
                Bitmap.CompressFormat cf = "png".equals(format)
                        ? Bitmap.CompressFormat.PNG : Bitmap.CompressFormat.JPEG;
                int quality = "png".equals(format) ? 100 : 90;
                if (!page.compress(cf, quality, os)) {
                    throw new ScanModels.ScanException("暂存扫描页失败：图像编码失败。");
                }
            }
            page.recycle();
            if (!target.exists() || target.length() == 0) {
                throw new ScanModels.ScanException("暂存扫描页失败：图像文件没有写入内容。");
            }
            return Outcome.staged(new ScanModels.StagedPage(number, target));
        } catch (IOException e) {
            page.recycle();
            throw new ScanModels.ScanException("暂存扫描页失败：" + e.getMessage());
        }
    }

    // ---------------------------------------------------------------- 保存

    private static final class SavedFiles {
        final List<Sink> sinks = new ArrayList<>();
    }

    static List<Sink> commit(Context ctx, ScanModels.PendingScan pending, OutputSettings settings, Date date)
            throws ScanModels.ScanException {
        try {
            List<ScanModels.StagedPage> ordered = new ArrayList<>(pending.pages);
            Collections.sort(ordered, Comparator.comparingInt(p -> p.number));
            if (ordered.isEmpty()) throw new ScanModels.ScanException("没有可保存的扫描页。");
            String sub = settings.destinationSubfolder(date);
            boolean usesSeq = settings.usesSequenceToken();
            int seqStart = usesSeq ? OutputSettings.nextSequence(ctx, date) : 1;
            OutputSettings.NamingContext naming = new OutputSettings.NamingContext(
                    date, pending.dpi, pending.color, pending.source, ordered.size(), seqStart);
            Set<String> existing = existingNames(ctx, sub);
            List<Sink> outputs = new ArrayList<>();
            if ("pdf".equals(pending.format)) {
                String base = settings.baseNames("pdf", naming).get(0);
                String name = uniqueName(base, "pdf", existing);
                File tempDir = new File(ctx.getCacheDir(), "echo-scan-out-" + UUID.randomUUID());
                if (!tempDir.mkdirs()) throw new ScanModels.ScanException("无法创建临时输出目录。");
                File pdf = new File(tempDir, name);
                try {
                    List<File> jpegs = new ArrayList<>();
                    for (ScanModels.StagedPage p : ordered) jpegs.add(p.file);
                    PdfWriter.assemble(jpegs, pending.dpi, pdf);
                    outputs.add(saveFile(ctx, pdf, name, "application/pdf", sub));
                } finally {
                    pdf.delete();
                    tempDir.delete();
                }
                if (usesSeq) OutputSettings.advanceSequence(ctx, 1, date);
            } else {
                String format = "jpg".equals(pending.format) ? "jpg" : "png";
                String ext = "jpg".equals(format) ? "jpg" : "png";
                String mime = "jpg".equals(format) ? "image/jpeg" : "image/png";
                List<String> bases = settings.baseNames(format, naming);
                for (int i = 0; i < ordered.size(); i++) {
                    String base = i < bases.size() ? bases.get(i) : "scan";
                    String name = uniqueName(base, ext, existing);
                    outputs.add(saveFile(ctx, ordered.get(i).file, name, mime, sub));
                }
                if (usesSeq) OutputSettings.advanceSequence(ctx, outputs.size(), date);
            }
            return outputs;
        } catch (IOException e) {
            throw new ScanModels.ScanException("保存扫描件失败：" + e.getMessage());
        } finally {
            removeStageDir(pending.stageDir);
        }
    }

    private static String uniqueName(String base, String ext, Set<String> existing) {
        String clean = base == null || base.trim().isEmpty() ? "scan" : base.trim();
        String candidate = clean + "." + ext;
        if (!existing.contains(candidate)) {
            existing.add(candidate);
            return candidate;
        }
        int n = 2;
        while (true) {
            candidate = clean + "-" + n + "." + ext;
            if (!existing.contains(candidate)) {
                existing.add(candidate);
                return candidate;
            }
            n++;
        }
    }

    private static String relativeFolder(String sub) {
        String base = Environment.DIRECTORY_DOCUMENTS + "/" + OutputSettings.ROOT_NAME;
        return sub == null || sub.isEmpty() ? base + "/" : base + "/" + sub + "/";
    }

    private static String displayFolder(String sub) {
        return sub == null || sub.isEmpty() ? OutputSettings.ROOT_DISPLAY : OutputSettings.ROOT_DISPLAY + "/" + sub;
    }

    private static Set<String> existingNames(Context ctx, String sub) {
        Set<String> names = new HashSet<>();
        if (Build.VERSION.SDK_INT >= 29) {
            try {
                String rel = relativeFolder(sub);
                Uri collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY);
                try (android.database.Cursor c = ctx.getContentResolver().query(collection,
                        new String[]{MediaStore.MediaColumns.DISPLAY_NAME},
                        MediaStore.MediaColumns.RELATIVE_PATH + "=?", new String[]{rel}, null)) {
                    if (c != null) {
                        while (c.moveToNext()) names.add(c.getString(0));
                    }
                }
            } catch (Exception ignored) {
            }
        } else {
            File dir = legacyDir(sub);
            File[] files = dir.listFiles();
            if (files != null) for (File f : files) names.add(f.getName());
        }
        return names;
    }

    private static File legacyDir(String sub) {
        File root = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
                OutputSettings.ROOT_NAME);
        return sub == null || sub.isEmpty() ? root : new File(root, sub);
    }

    private static Sink saveFile(Context ctx, File source, String name, String mime, String sub)
            throws IOException, ScanModels.ScanException {
        String display = displayFolder(sub) + "/" + name;
        if (Build.VERSION.SDK_INT >= 29) {
            ContentResolver resolver = ctx.getContentResolver();
            ContentValues values = new ContentValues();
            values.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
            values.put(MediaStore.MediaColumns.MIME_TYPE, mime);
            values.put(MediaStore.MediaColumns.RELATIVE_PATH, relativeFolder(sub));
            values.put(MediaStore.MediaColumns.IS_PENDING, 1);
            Uri collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY);
            Uri uri = resolver.insert(collection, values);
            if (uri == null) throw new ScanModels.ScanException("无法在「文档」中创建文件：" + name);
            OutputStream rawOut = resolver.openOutputStream(uri);
            if (rawOut == null) {
                resolver.delete(uri, null, null);
                throw new IOException("无法写入文件");
            }
            try (InputStream in = new FileInputStream(source);
                 OutputStream out = rawOut) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            } catch (IOException e) {
                resolver.delete(uri, null, null);
                throw e;
            }
            ContentValues done = new ContentValues();
            done.put(MediaStore.MediaColumns.IS_PENDING, 0);
            resolver.update(uri, done, null, null);
            return new Sink(uri.toString(), name, display);
        } else {
            File dir = legacyDir(sub);
            if (!dir.exists() && !dir.mkdirs()) throw new IOException("无法创建保存目录");
            File outFile = new File(dir, name);
            try (InputStream in = new FileInputStream(source);
                 OutputStream out = new FileOutputStream(outFile)) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            }
            Uri uri = FileProvider.getUriForFile(ctx, ctx.getPackageName() + ".files", outFile);
            return new Sink(uri.toString(), name, display);
        }
    }
}

package com.echoes9.echoscan;

import android.graphics.BitmapFactory;

import java.io.BufferedOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.FilterOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** 轻量 PDF 合并器：把逐页暂存的 JPEG 直接作为 DCTDecode 图像流嵌入，不二次编码。 */
final class PdfWriter {
    private PdfWriter() {}

    private static final class Counter extends FilterOutputStream {
        long count = 0;

        Counter(OutputStream out) { super(out); }

        @Override public void write(int b) throws IOException {
            out.write(b);
            count++;
        }

        @Override public void write(byte[] b, int off, int len) throws IOException {
            out.write(b, off, len);
            count += len;
        }

        void ascii(String s) throws IOException {
            write(s.getBytes(StandardCharsets.US_ASCII));
        }
    }

    private static final class PageInfo {
        File jpeg;
        int pxWidth;
        int pxHeight;
        long jpegLength;
        double widthPt;
        double heightPt;
    }

    static void assemble(List<File> jpegs, int dpi, File output) throws IOException {
        List<PageInfo> pages = new ArrayList<>();
        int safeDpi = Math.max(1, dpi);
        for (File jpeg : jpegs) {
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inJustDecodeBounds = true;
            BitmapFactory.decodeFile(jpeg.getAbsolutePath(), opts);
            if (opts.outWidth <= 0 || opts.outHeight <= 0) {
                throw new IOException("无法读取扫描页图像：" + jpeg.getName());
            }
            PageInfo info = new PageInfo();
            info.jpeg = jpeg;
            info.pxWidth = opts.outWidth;
            info.pxHeight = opts.outHeight;
            info.jpegLength = jpeg.length();
            info.widthPt = Math.max(1.0, opts.outWidth * 72.0 / safeDpi);
            info.heightPt = Math.max(1.0, opts.outHeight * 72.0 / safeDpi);
            pages.add(info);
        }
        if (pages.isEmpty()) throw new IOException("没有可合并的扫描页。");

        int n = pages.size();
        int totalObjects = 2 + n * 3;
        long[] offsets = new long[totalObjects + 1];

        try (Counter out = new Counter(new BufferedOutputStream(new FileOutputStream(output), 64 * 1024))) {
            out.ascii("%PDF-1.4\n");
            out.write(new byte[]{(byte) 0xE2, (byte) 0xE3, (byte) 0xCF, (byte) 0xD3, '\n'});

            offsets[1] = out.count;
            out.ascii("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");

            offsets[2] = out.count;
            StringBuilder kids = new StringBuilder();
            for (int i = 0; i < n; i++) {
                if (i > 0) kids.append(' ');
                kids.append(3 + i * 3).append(" 0 R");
            }
            out.ascii("2 0 obj\n<< /Type /Pages /Kids [" + kids + "] /Count " + n + " >>\nendobj\n");

            byte[] buffer = new byte[64 * 1024];
            for (int i = 0; i < n; i++) {
                PageInfo p = pages.get(i);
                String w = String.format(Locale.US, "%.2f", p.widthPt);
                String h = String.format(Locale.US, "%.2f", p.heightPt);
                int pageObj = 3 + i * 3;
                int contentObj = pageObj + 1;
                int imageObj = pageObj + 2;

                offsets[pageObj] = out.count;
                out.ascii(pageObj + " 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 " + w + " " + h
                        + "] /Resources << /XObject << /Im0 " + imageObj + " 0 R >> >> /Contents "
                        + contentObj + " 0 R >>\nendobj\n");

                String content = "q " + w + " 0 0 " + h + " 0 0 cm /Im0 Do Q";
                byte[] contentBytes = content.getBytes(StandardCharsets.US_ASCII);
                offsets[contentObj] = out.count;
                out.ascii(contentObj + " 0 obj\n<< /Length " + contentBytes.length + " >>\nstream\n");
                out.write(contentBytes);
                out.ascii("\nendstream\nendobj\n");

                offsets[imageObj] = out.count;
                out.ascii(imageObj + " 0 obj\n<< /Type /XObject /Subtype /Image /Width " + p.pxWidth
                        + " /Height " + p.pxHeight + " /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length "
                        + p.jpegLength + " >>\nstream\n");
                try (InputStream in = new FileInputStream(p.jpeg)) {
                    int read;
                    while ((read = in.read(buffer)) > 0) out.write(buffer, 0, read);
                }
                out.ascii("\nendstream\nendobj\n");
            }

            long xrefOffset = out.count;
            out.ascii("xref\n0 " + (totalObjects + 1) + "\n");
            out.ascii("0000000000 65535 f \n");
            for (int i = 1; i <= totalObjects; i++) {
                out.ascii(String.format(Locale.US, "%010d 00000 n \n", offsets[i]));
            }
            out.ascii("trailer\n<< /Size " + (totalObjects + 1) + " /Root 1 0 R >>\nstartxref\n"
                    + xrefOffset + "\n%%EOF\n");
        }
    }
}

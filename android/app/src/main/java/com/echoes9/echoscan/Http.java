package com.echoes9.echoscan;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.security.cert.X509Certificate;
import javax.net.ssl.HostnameVerifier;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/** 扫描仪局域网 HTTP(S) 通信（自签名证书的本地 HTTPS 也允许连接）。 */
final class Http {
    private Http() {}

    private static SSLSocketFactory sslFactory;
    private static final HostnameVerifier LOCAL_HOST_VERIFIER = (hostname, session) -> true;

    private static synchronized SSLSocketFactory sslFactory() {
        if (sslFactory != null) return sslFactory;
        try {
            SSLContext context = SSLContext.getInstance("TLS");
            context.init(null, new TrustManager[]{new X509TrustManager() {
                @Override public void checkClientTrusted(X509Certificate[] chain, String authType) {}
                @Override public void checkServerTrusted(X509Certificate[] chain, String authType) {}
                @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
            }}, new SecureRandom());
            sslFactory = context.getSocketFactory();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
        return sslFactory;
    }

    static final class Response {
        final int code;
        final byte[] body;
        final String location;

        Response(int code, byte[] body, String location) {
            this.code = code;
            this.body = body == null ? new byte[0] : body;
            this.location = location;
        }

        String text() { return new String(body, StandardCharsets.UTF_8); }
    }

    static final class DownloadResult {
        final int code;
        final long bytes;
        final byte[] errorBody;
        final String location;

        DownloadResult(int code, long bytes, byte[] errorBody, String location) {
            this.code = code;
            this.bytes = bytes;
            this.errorBody = errorBody == null ? new byte[0] : errorBody;
            this.location = location;
        }
    }

    private static HttpURLConnection open(String url, String method, String contentType, byte[] body,
                                          int connectMs, int readMs) throws IOException {
        URL u = new URL(url);
        HttpURLConnection conn = (HttpURLConnection) u.openConnection();
        if (conn instanceof HttpsURLConnection) {
            HttpsURLConnection https = (HttpsURLConnection) conn;
            https.setSSLSocketFactory(sslFactory());
            https.setHostnameVerifier(LOCAL_HOST_VERIFIER);
        }
        conn.setConnectTimeout(Math.max(100, connectMs));
        conn.setReadTimeout(Math.max(100, readMs));
        conn.setInstanceFollowRedirects(false);
        conn.setUseCaches(false);
        conn.setRequestMethod(method);
        conn.setRequestProperty("Accept-Encoding", "identity");
        conn.setRequestProperty("User-Agent", "WSDAPI");
        if (body != null) {
            conn.setDoOutput(true);
            if (contentType != null) conn.setRequestProperty("Content-Type", contentType);
            conn.setFixedLengthStreamingMode(body.length);
            try (OutputStream os = conn.getOutputStream()) {
                os.write(body);
            }
        }
        return conn;
    }

    static Response request(String url, String method, String contentType, byte[] body,
                            int connectMs, int readMs) throws IOException {
        HttpURLConnection conn = open(url, method, contentType, body, connectMs, readMs);
        try {
            int code = conn.getResponseCode();
            InputStream stream = code >= 200 && code < 400 ? conn.getInputStream() : conn.getErrorStream();
            byte[] data = stream == null ? new byte[0] : readAll(stream, 8 * 1024 * 1024);
            return new Response(code, data, conn.getHeaderField("Location"));
        } finally {
            conn.disconnect();
        }
    }

    static Response get(String url, int timeoutMs) throws IOException {
        return request(url, "GET", null, null, timeoutMs, timeoutMs);
    }

    static Response post(String url, String contentType, String body, int connectMs, int readMs) throws IOException {
        return request(url, "POST", contentType, body == null ? null : body.getBytes(StandardCharsets.UTF_8),
                connectMs, readMs);
    }

    static Response delete(String url, int timeoutMs) throws IOException {
        return request(url, "DELETE", null, null, timeoutMs, timeoutMs);
    }

    /** 边收边写文件（GET 或 POST），避免整包响应驻留内存。 */
    static DownloadResult downloadToFile(String url, String contentType, String body, File dest,
                                         int connectMs, int readMs) throws IOException {
        String method = body == null ? "GET" : "POST";
        byte[] bytes = body == null ? null : body.getBytes(StandardCharsets.UTF_8);
        HttpURLConnection conn = open(url, method, contentType, bytes, connectMs, readMs);
        try {
            int code = conn.getResponseCode();
            String location = conn.getHeaderField("Location");
            if (code == 200) {
                long total = 0;
                try (InputStream in = conn.getInputStream();
                     OutputStream out = new FileOutputStream(dest)) {
                    byte[] buf = new byte[64 * 1024];
                    int n;
                    while ((n = in.read(buf)) > 0) {
                        out.write(buf, 0, n);
                        total += n;
                    }
                }
                return new DownloadResult(code, total, null, location);
            }
            InputStream err = conn.getErrorStream();
            byte[] error = err == null ? new byte[0] : readAll(err, 65536);
            return new DownloadResult(code, 0, error, location);
        } finally {
            conn.disconnect();
        }
    }

    static byte[] readAll(InputStream in, int limit) throws IOException {
        try (InputStream stream = in) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = stream.read(buf)) > 0) {
                int remain = limit - out.size();
                if (remain <= 0) break;
                out.write(buf, 0, Math.min(n, remain));
            }
            return out.toByteArray();
        }
    }
}

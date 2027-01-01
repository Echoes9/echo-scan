package com.echoes9.echoscan;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Handler;
import android.os.Looper;

import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

/** 三路发现：eSCL Bonjour(_uscan._tcp)、WS-Discovery 组播、网段端口扫描兜底。 */
final class Discovery {
    private Discovery() {}

    private static final int[] ESCL_PORTS = {80, 443, 8080, 8443};
    private static final int[] WSD_PORTS = {3911, 8018, 53048, 5357};
    private static final String[] WSD_PATHS = {"/scanner", "/ws/scan", "/ws/scanner", "/WS-Scan"};
    private static final int[] SWEEP_PORTS = {80, 443, 8080, 8443, 3911, 8018, 53048, 5357};

    static final class ManualTarget {
        final String host;
        final Integer port;
        final boolean tls;

        ManualTarget(String host, Integer port, boolean tls) {
            this.host = host;
            this.port = port;
            this.tls = tls;
        }
    }

    static ManualTarget parseManualAddress(String raw) {
        if (raw == null) return null;
        String target = raw.trim();
        target = target.replaceAll("^[\"'“”‘’\\s]+|[\"'“”‘’\\s]+$", "");
        if (target.isEmpty()) return null;
        boolean tls = false;
        int scheme = target.indexOf("://");
        if (scheme >= 0) {
            tls = target.substring(0, scheme).equalsIgnoreCase("https");
            target = target.substring(scheme + 3);
        }
        int slash = target.indexOf('/');
        if (slash >= 0) target = target.substring(0, slash);
        Integer port = null;
        if (!target.contains("::")) {
            int colon = target.lastIndexOf(':');
            if (colon > 0) {
                String portText = target.substring(colon + 1);
                try {
                    int value = Integer.parseInt(portText);
                    if (value >= 1 && value <= 65535) {
                        port = value;
                        target = target.substring(0, colon);
                    }
                } catch (NumberFormatException ignored) {
                }
            }
        }
        String host = target.trim();
        if (host.isEmpty()) return null;
        return new ManualTarget(host, port, tls);
    }

    static String resolveIPv4(String host) {
        try {
            InetAddress[] all = InetAddress.getAllByName(host);
            for (InetAddress a : all) if (a instanceof Inet4Address) return a.getHostAddress();
            return all.length > 0 ? all[0].getHostAddress() : null;
        } catch (Exception e) {
            return null;
        }
    }

    // ------------------------------------------------------------ 公共入口

    static List<ScanModels.ScanDevice> discoverBlocking(Context ctx, ScanModels.ProgressListener listener) {
        Context app = ctx.getApplicationContext();
        info(listener, "正在搜索局域网扫描仪…");

        ExecutorService pool = Executors.newFixedThreadPool(4);
        try {
            final List<ScanModels.ScanDevice> nsdCandidates = Collections.synchronizedList(new ArrayList<>());
            Future<?> nsdFuture = pool.submit(() -> nsdDiscover(app, nsdCandidates));
            Future<List<ScanModels.ScanDevice>> wsdFuture = pool.submit(() -> wsdMulticastDevices(app));

            List<ScanModels.ScanDevice> wsdCandidates = Collections.emptyList();
            try {
                wsdCandidates = wsdFuture.get(2300, TimeUnit.MILLISECONDS);
            } catch (Exception ignored) {
                wsdFuture.cancel(true);
            }
            try { nsdFuture.get(4, TimeUnit.SECONDS); } catch (Exception ignored) {}

            Set<String> fastHosts = new HashSet<>();
            List<Callable<ScanModels.ScanDevice>> tasks = new ArrayList<>();
            for (ScanModels.ScanDevice c : new ArrayList<>(nsdCandidates)) {
                if (c.host == null || !fastHosts.add(c.host)) continue;
                final String h = c.host;
                final Integer port = c.esclPort;
                final boolean tls = c.esclTls;
                final String fallback = c.name;
                tasks.add(() -> {
                    Set<Integer> ports = new HashSet<>();
                    if (port != null) ports.add(port);
                    for (int p : ESCL_PORTS) ports.add(p);
                    for (int p : WSD_PORTS) ports.add(p);
                    return probeHost(h, ports, false, null, null, fallback);
                });
            }
            for (ScanModels.ScanDevice c : wsdCandidates) {
                if (c.host == null || !fastHosts.add(c.host)) continue;
                final String h = c.host;
                final Integer wsdPort = c.wsdPort;
                final String wsdPath = c.wsdPath;
                final String fallback = c.name;
                tasks.add(() -> {
                    Set<Integer> ports = new HashSet<>();
                    if (wsdPort != null) ports.add(wsdPort);
                    for (int p : ESCL_PORTS) ports.add(p);
                    for (int p : WSD_PORTS) ports.add(p);
                    return probeHost(h, ports, false, wsdPort, wsdPath, fallback);
                });
            }

            List<ScanModels.ScanDevice> fast = runProbeTasks(tasks, 20);
            if (!fast.isEmpty()) {
                info(listener, "已发现 " + fast.size() + " 台扫描仪");
                return fast;
            }

            // 兜底：扫描本机各网卡所在 /24 网段的常见扫描端口
            info(listener, "未发现广播设备，正在扫描局域网网段…");
            List<ScanModels.ScanDevice> swept = sweep(app);
            info(listener, swept.isEmpty() ? "未发现扫描仪" : "已发现 " + swept.size() + " 台扫描仪");
            return swept;
        } finally {
            pool.shutdownNow();
        }
    }

    private static void info(ScanModels.ProgressListener listener, String msg) {
        if (listener != null) listener.onProgress(msg);
    }

    private static List<ScanModels.ScanDevice> runProbeTasks(List<Callable<ScanModels.ScanDevice>> tasks, int threads) {
        if (tasks.isEmpty()) return Collections.emptyList();
        ExecutorService ex = Executors.newFixedThreadPool(Math.min(threads, tasks.size()));
        List<ScanModels.ScanDevice> out = Collections.synchronizedList(new ArrayList<>());
        try {
            List<Future<ScanModels.ScanDevice>> futures = new ArrayList<>();
            for (Callable<ScanModels.ScanDevice> t : tasks) futures.add(ex.submit(t));
            for (Future<ScanModels.ScanDevice> f : futures) {
                try {
                    ScanModels.ScanDevice d = f.get(15, TimeUnit.SECONDS);
                    if (d != null) out.add(d);
                } catch (Exception ignored) {
                }
            }
        } finally {
            ex.shutdownNow();
        }
        return merge(out);
    }

    // ------------------------------------------------------------ Bonjour / NSD

    private static void nsdDiscover(Context app, List<ScanModels.ScanDevice> out) {
        Handler main = new Handler(Looper.getMainLooper());
        CountDownLatch done = new CountDownLatch(1);
        AtomicBoolean finished = new AtomicBoolean(false);
        final NsdManager nsd = (NsdManager) app.getSystemService(Context.NSD_SERVICE);
        if (nsd == null) return;
        final Object resolveLock = new Object();
        final Set<String> resolving = Collections.synchronizedSet(new HashSet<>());

        main.post(() -> {
            NsdManager.DiscoveryListener listener = new NsdManager.DiscoveryListener() {
                @Override public void onDiscoveryStarted(String regType) {}
                @Override public void onServiceFound(NsdServiceInfo serviceInfo) {
                    String name = serviceInfo.getServiceName();
                    if (name == null || !resolving.add(name)) return;
                    try {
                        nsd.resolveService(serviceInfo, new NsdManager.ResolveListener() {
                            @Override public void onResolveFailed(NsdServiceInfo info, int errorCode) {
                                resolving.remove(name);
                            }

                            @Override public void onServiceResolved(NsdServiceInfo info) {
                                resolving.remove(name);
                                if (info.getHost() == null) return;
                                String host = info.getHost().getHostAddress();
                                int port = info.getPort();
                                boolean tls = port == 443 || port == 8443;
                                try {
                                    Map<String, byte[]> attrs = info.getAttributes();
                                    if (attrs != null) {
                                        for (Map.Entry<String, byte[]> e : attrs.entrySet()) {
                                            if ("tls".equalsIgnoreCase(e.getKey()) && e.getValue() != null) {
                                                String v = new String(e.getValue(), StandardCharsets.UTF_8).trim();
                                                if (v.equalsIgnoreCase("1") || v.equalsIgnoreCase("true")) tls = true;
                                            }
                                        }
                                    }
                                } catch (Exception ignored) {
                                }
                                ScanModels.ScanDevice d = new ScanModels.ScanDevice(host,
                                        info.getServiceName() == null ? "扫描仪 (" + host + ")" : info.getServiceName());
                                d.esclPort = port;
                                d.esclTls = tls;
                                out.add(d);
                            }
                        });
                    } catch (Exception e) {
                        resolving.remove(name);
                    }
                }

                @Override public void onServiceLost(NsdServiceInfo serviceInfo) {}
                @Override public void onDiscoveryStopped(String serviceType) {}
                @Override public void onStartDiscoveryFailed(String serviceType, int errorCode) {
                    if (finished.compareAndSet(false, true)) done.countDown();
                }
                @Override public void onStopDiscoveryFailed(String serviceType, int errorCode) {}
            };
            try {
                nsd.discoverServices("_uscan._tcp", NsdManager.PROTOCOL_DNS_SD, listener);
            } catch (Exception e) {
                if (finished.compareAndSet(false, true)) done.countDown();
                return;
            }
            main.postDelayed(() -> {
                if (finished.compareAndSet(false, true)) {
                    try { nsd.stopServiceDiscovery(listener); } catch (Exception ignored) {}
                    done.countDown();
                }
            }, 2200);
        });
        try { done.await(3200, TimeUnit.MILLISECONDS); } catch (InterruptedException ignored) {}
    }

    // ------------------------------------------------------------ WS-Discovery

    private static List<ScanModels.ScanDevice> wsdMulticastDevices(Context app) {
        WifiManager.MulticastLock lock = null;
        DatagramSocket socket = null;
        List<ScanModels.ScanDevice> found = new ArrayList<>();
        try {
            WifiManager wm = (WifiManager) app.getSystemService(Context.WIFI_SERVICE);
            if (wm != null) {
                lock = wm.createMulticastLock("echo-scan-discovery");
                lock.setReferenceCounted(false);
                lock.acquire();
            }
            socket = new DatagramSocket();
            socket.setSoTimeout(250);
            socket.setBroadcast(true);
            String probe = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                    + "<e:Envelope xmlns:e=\"http://www.w3.org/2003/05/soap-envelope\" xmlns:w=\"http://schemas.xmlsoap.org/ws/2004/08/addressing\" xmlns:d=\"http://schemas.xmlsoap.org/ws/2005/04/discovery\">\n"
                    + "<e:Header><w:MessageID>urn:uuid:" + java.util.UUID.randomUUID().toString().toLowerCase() + "</w:MessageID>\n"
                    + "<w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>\n"
                    + "<w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header>\n"
                    + "<e:Body><d:Probe/></e:Body></e:Envelope>";
            byte[] payload = probe.getBytes(StandardCharsets.UTF_8);
            DatagramPacket out = new DatagramPacket(payload, payload.length,
                    InetAddress.getByName("239.255.255.250"), 3702);
            socket.send(out);
            long deadline = System.currentTimeMillis() + 1700;
            Set<String> seen = new HashSet<>();
            byte[] buffer = new byte[8192];
            while (System.currentTimeMillis() < deadline) {
                try {
                    DatagramPacket in = new DatagramPacket(buffer, buffer.length);
                    socket.receive(in);
                    String text = new String(buffer, 0, in.getLength(), StandardCharsets.UTF_8);
                    ScanModels.ScanDevice d = parseProbeMatch(text);
                    if (d != null && seen.add(d.host + ":" + d.wsdPort + (d.wsdPath == null ? "" : d.wsdPath))) {
                        found.add(d);
                    }
                } catch (SocketTimeoutException ignored) {
                } catch (IOException ignored) {
                    break;
                }
            }
        } catch (Exception ignored) {
        } finally {
            if (socket != null) socket.close();
            if (lock != null) {
                try { lock.release(); } catch (Exception ignored) {}
            }
        }
        return found;
    }

    private static ScanModels.ScanDevice parseProbeMatch(String text) {
        String xaddrs = XmlUtil.firstTag(text, "XAddrs");
        if (xaddrs == null || xaddrs.isEmpty()) return null;
        String types = XmlUtil.firstTag(text, "Types");
        String lowerTypes = types == null ? "" : types.toLowerCase();
        if (!lowerTypes.contains("scan") && !xaddrs.toLowerCase().contains("/scanner")) return null;
        String[] urls = xaddrs.trim().split("\\s+");
        String chosenHost = null;
        boolean chosenV4 = false;
        int chosenPort = 3911;
        String chosenPath = null;
        for (String raw : urls) {
            try {
                URI uri = URI.create(raw);
                String h = uri.getHost();
                if (h == null || h.isEmpty()) continue;
                boolean v4 = !h.contains(":") && h.matches("[0-9.]+");
                if (chosenHost != null && (chosenV4 || !v4)) continue;
                chosenHost = h;
                chosenV4 = v4;
                chosenPort = uri.getPort() > 0 ? uri.getPort() : ("https".equalsIgnoreCase(uri.getScheme()) ? 443 : 80);
                String path = uri.getPath();
                chosenPath = path == null || path.isEmpty() ? null : path;
            } catch (Exception ignored) {
            }
        }
        if (chosenHost == null) return null;
        ScanModels.ScanDevice d = new ScanModels.ScanDevice(chosenHost, "扫描仪 (" + chosenHost + ")");
        d.wsdPort = chosenPort;
        d.wsdPath = chosenPath;
        return d;
    }

    // ------------------------------------------------------------ 网段扫描

    private static List<String> localSubnetBases() {
        Set<String> bases = new HashSet<>();
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress addr : Collections.list(ni.getInetAddresses())) {
                    if (!(addr instanceof Inet4Address)) continue;
                    String ip = addr.getHostAddress();
                    String[] parts = ip.split("\\.");
                    if (parts.length == 4) bases.add(parts[0] + "." + parts[1] + "." + parts[2]);
                }
            }
        } catch (Exception ignored) {
        }
        return new ArrayList<>(bases);
    }

    private static boolean localHost(String ip) {
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses())) {
                    if (a.getHostAddress().equals(ip)) return true;
                }
            }
        } catch (Exception ignored) {
        }
        return false;
    }

    private static List<ScanModels.ScanDevice> sweep(Context app) {
        List<String> bases = localSubnetBases();
        if (bases.isEmpty()) return Collections.emptyList();
        final Map<String, Set<Integer>> openByHost = new ConcurrentHashMap<>();
        ExecutorService ex = Executors.newFixedThreadPool(64);
        try {
            List<Future<?>> futures = new ArrayList<>();
            for (String base : bases) {
                for (int last = 1; last <= 254; last++) {
                    final String ip = base + "." + last;
                    if (localHost(ip)) continue;
                    for (final int port : SWEEP_PORTS) {
                        futures.add(ex.submit(() -> {
                            try (Socket socket = new Socket()) {
                                socket.connect(new InetSocketAddress(ip, port), 220);
                                openByHost.computeIfAbsent(ip, k -> ConcurrentHashMap.newKeySet()).add(port);
                            } catch (Exception ignored) {
                            }
                        }));
                    }
                }
            }
            try {
                for (Future<?> f : futures) {
                    try { f.get(12, TimeUnit.SECONDS); } catch (Exception ignored) {}
                }
            } catch (Exception ignored) {
            }
        } finally {
            ex.shutdownNow();
        }
        if (openByHost.isEmpty()) return Collections.emptyList();
        List<Callable<ScanModels.ScanDevice>> tasks = new ArrayList<>();
        for (Map.Entry<String, Set<Integer>> e : openByHost.entrySet()) {
            final String ip = e.getKey();
            final Set<Integer> ports = new HashSet<>(e.getValue());
            tasks.add(() -> probeHost(ip, ports, false, null, null, null));
        }
        return runProbeTasks(tasks, 8);
    }

    // ------------------------------------------------------------ 单主机探测

    static ScanModels.ScanDevice probeHostname(String raw) {
        ManualTarget target = parseManualAddress(raw);
        if (target == null) return null;
        String ip = resolveIPv4(target.host);
        if (ip == null) ip = target.host;
        if (target.port != null) {
            boolean tls = target.tls || target.port == 443 || target.port == 8443;
            Set<Integer> ports = new HashSet<>();
            ports.add(target.port);
            ScanModels.ScanDevice d = probeHost(ip, ports, tls, target.port, null, null);
            if (d != null) return d;
        }
        Set<Integer> common = new HashSet<>();
        for (int p : ESCL_PORTS) common.add(p);
        for (int p : WSD_PORTS) common.add(p);
        if (target.port != null) common.add(target.port);
        return probeHost(ip, common, target.tls, target.port, null, null);
    }

    private static boolean wsdAlive(String ip, int port, String path, int timeoutMs) {
        String url = "http://" + ip + ":" + port + path;
        String action = "http://schemas.microsoft.com/windows/2006/08/wdp/scan/GetActiveJobs";
        String body = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
                + "<s:Envelope xmlns:s=\"http://www.w3.org/2003/05/soap-envelope\" xmlns:w=\"http://schemas.xmlsoap.org/ws/2004/08/addressing\" xmlns:sca=\"http://schemas.microsoft.com/windows/2006/08/wdp/scan\">"
                + "<s:Header><w:Action s:mustUnderstand=\"1\">" + action + "</w:Action>"
                + "<w:MessageID>urn:uuid:" + java.util.UUID.randomUUID().toString().toLowerCase() + "</w:MessageID>"
                + "<w:To s:mustUnderstand=\"1\">" + url + "</w:To>"
                + "<w:ReplyTo><w:Address>http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</w:Address></w:ReplyTo></s:Header>"
                + "<s:Body><sca:GetActiveJobsRequest/></s:Body></s:Envelope>";
        try {
            Http.Response r = Http.post(url, "application/soap+xml; charset=utf-8; action=\"" + action + "\"",
                    body, timeoutMs, timeoutMs);
            return r.code >= 200 && r.code < 300 && r.text().contains("GetActiveJobsResponse");
        } catch (Exception e) {
            return false;
        }
    }

    /**
     * 探测一台主机：在候选端口上确认 eSCL 能力与 WSD 扫描端点。
     * @param forceTls 手动 https:// 或指定 TLS 端口时对 eSCL 强制 HTTPS
     * @param extraWsdPort 额外按 WSD 探测的端口（手动指定非标准端口时）
     */
    private static ScanModels.ScanDevice probeHost(String ip, Set<Integer> ports, boolean forceTls,
                                                   Integer extraWsdPort, String advertisedPath, String fallbackName) {
        ScanModels.ScanDevice device = new ScanModels.ScanDevice(ip, fallbackName == null ? "扫描仪 (" + ip + ")" : fallbackName);

        // 1) eSCL 能力探测
        List<Integer> esclCandidates = new ArrayList<>(ports);
        Collections.sort(esclCandidates);
        ESCLScanner.Capabilities esclCaps = null;
        for (int port : esclCandidates) {
            boolean tls = forceTls || port == 443 || port == 8443;
            if (forceTls && extraWsdPort != null && port == extraWsdPort && !isEsclLike(port)) {
                // 手动指定的端口按 TLS 处理
            }
            ESCLScanner.Capabilities caps = ESCLScanner.fetchCapabilities(ip, port, tls, 700);
            if (caps != null) {
                device.esclPort = port;
                device.esclTls = tls;
                esclCaps = caps;
                break;
            }
        }

        // 2) WSD 端点探测
        List<Integer> wsdCandidates = new ArrayList<>();
        for (int p : WSD_PORTS) if (ports.contains(p)) wsdCandidates.add(p);
        if (extraWsdPort != null && !wsdCandidates.contains(extraWsdPort)) wsdCandidates.add(0, extraWsdPort);
        if (esclCaps == null && wsdCandidates.isEmpty()) return null;

        List<String> paths = new ArrayList<>();
        if (advertisedPath != null && !advertisedPath.isEmpty()) {
            paths.add(advertisedPath.startsWith("/") ? advertisedPath : "/" + advertisedPath);
        }
        for (String p : WSD_PATHS) if (!paths.contains(p)) paths.add(p);

        outer:
        for (int port : wsdCandidates) {
            for (String path : paths) {
                if (wsdAlive(ip, port, path, 600)) {
                    device.wsdPort = port;
                    device.wsdPath = path;
                    break outer;
                }
            }
        }
        if (device.esclPort == null && device.wsdPort == null) return null;

        // 3) 名称
        String name = null;
        if (esclCaps != null && esclCaps.makeAndModel != null && !esclCaps.makeAndModel.isEmpty()) {
            name = esclCaps.makeAndModel;
        } else if (device.wsdPort != null) {
            String wsdName = new WSDScanner(device).scannerName();
            if (wsdName != null && !wsdName.isEmpty()) name = wsdName;
        }
        if (name == null || name.isEmpty()) name = fallbackName == null ? "扫描仪 (" + ip + ")" : fallbackName;
        device.name = name;
        return device;
    }

    private static boolean isEsclLike(int port) {
        return port == 80 || port == 443 || port == 8080 || port == 8443;
    }

    static List<ScanModels.ScanDevice> merge(List<ScanModels.ScanDevice> devices) {
        Map<String, ScanModels.ScanDevice> byHost = new LinkedHashMap<>();
        for (ScanModels.ScanDevice d : devices) {
            if (d == null) continue;
            ScanModels.ScanDevice existing = byHost.get(d.host);
            if (existing == null) {
                byHost.put(d.host, d);
                continue;
            }
            if (existing.esclPort == null && d.esclPort != null) {
                existing.esclPort = d.esclPort;
                existing.esclTls = d.esclTls;
            }
            if (existing.wsdPort == null && d.wsdPort != null) {
                existing.wsdPort = d.wsdPort;
                existing.wsdPath = d.wsdPath;
            } else if (existing.wsdPort != null && existing.wsdPort.equals(d.wsdPort)
                    && existing.wsdPath == null && d.wsdPath != null) {
                existing.wsdPath = d.wsdPath;
            }
            if (d.name != null && !d.name.isEmpty()
                    && (existing.name == null || existing.name.isEmpty() || existing.name.startsWith("扫描仪 ("))) {
                existing.name = d.name;
            }
        }
        List<ScanModels.ScanDevice> list = new ArrayList<>(byHost.values());
        Collections.sort(list, Comparator.comparing(d -> d.name == null ? "" : d.name));
        return list;
    }
}

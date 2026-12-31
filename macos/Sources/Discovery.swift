import Foundation

// MARK: - 设备模型

struct ScanDevice: Hashable {
    var host: String          // IP 或主机名
    var name: String          // 显示名
    var esclPort: Int? = nil  // eSCL（AirScan）端口
    var esclTLS: Bool = false
    var wsdPort: Int? = nil   // WSD Scan 端口
    var wsdPath: String? = nil // WSD Scan 端点路径（WS-Discovery XAddrs 或探测得到；nil 时默认 /scanner）

    var summary: String {
        var parts: [String] = []
        if esclPort != nil { parts.append("eSCL") }
        if wsdPort != nil { parts.append("WSD") }
        return parts.joined(separator: " + ")
    }
}

// MARK: - 局域网扫描仪发现

enum ScannerDiscovery {

    /// 三路并行发现：Bonjour（_uscan._tcp）、WS-Discovery 组播、网段端口扫描，结果合并去重后全部返回。
    ///
    /// 网段扫描使用原生非阻塞 socket 批量探测端口（不产生 CFNetwork 对象），完整扫描本机各网卡所在
    /// /24 网段并枚举全部监听常见扫描端口的设备；即使 Bonjour / 组播已发现设备也会跑完，避免漏掉
    /// 不广播、不响应组播的扫描仪。
    static func discover() async -> [ScanDevice] {
        async let bonjour = bonjourDevices(timeout: 1.6)
        async let wsd = Task.detached { wsdMulticastDevices(timeout: 1.4) }.value
        async let sweep = sweepDevices()
        let bonjourFound = await bonjour
        let wsdRaw = await wsd
        let wsdFound = await verifyWSDEndpoints(wsdRaw)
        let sweptFound = await sweep
        return merge(bonjourFound + wsdFound + sweptFound)
    }

    /// 手动输入的地址解析结果
    struct ManualTarget: Equatable {
        let host: String
        let port: Int?
        let tls: Bool
    }

    /// 解析手动输入的地址：支持 IP / 主机名 / `host:port` / 带协议与路径的 URL，
    /// 例如 `192.168.1.50`、`192.168.1.50:8080`、`https://printer.local:8443/eSCL`
    static func parseManualAddress(_ raw: String) -> ManualTarget? {
        var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        target = target.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ "))
        guard !target.isEmpty else { return nil }
        var tls = false
        if let schemeRange = target.range(of: "://") {
            let scheme = target[..<schemeRange.lowerBound].lowercased()
            tls = scheme == "https"
            target = String(target[schemeRange.upperBound...])
        }
        if let slash = target.firstIndex(of: "/") {
            target = String(target[..<slash])
        }
        var port: Int?
        if let colon = target.lastIndex(of: ":"), !target.contains("::") {
            let portText = String(target[target.index(after: colon)...])
            if let value = Int(portText), (1...65535).contains(value) {
                port = value
                target = String(target[..<colon])
            }
        }
        let host = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return nil }
        return ManualTarget(host: host, port: port, tls: tls)
    }

    /// 手动输入地址：解析主机名（可带端口）后探测该地址。
    /// 指定了端口时优先只探测该端口（遵守用户输入）；端口上没有扫描服务时再回退到常见端口全量探测。
    static func probeHostname(_ host: String) async -> ScanDevice? {
        guard let parsed = parseManualAddress(host) else { return nil }
        let ip = resolveIPv4(parsed.host) ?? parsed.host
        if let port = parsed.port {
            let tls = parsed.tls || port == 443 || port == 8443
            let device = await probeHost(ip, candidatePorts: [UInt16(port)], forceTLS: tls,
                                         explicitWSDPorts: [port], timeout: 1.4)
            if let device { return device }
        }
        return await probeHost(ip, timeout: parsed.port == nil ? 1.6 : 1.2)
    }

    // MARK: 单主机探测

    /// eSCL 常用端口与 TLS 对应关系（只是兜底探测范围；Bonjour / WS-Discovery 会给出实际端口）
    private static let esclPortSchemes: [(port: Int, tls: Bool)] = [
        (80, false), (443, true), (8080, false), (8443, true),
    ]

    /// WSD / WS-Scan 服务候选端口：
    /// 3911（多家 WSD 扫描仪的扫描服务）、HP WSD 端点 8018、WS-Scan 53048、Windows WSDAPI 5357。
    /// 厂商与固件不同开放情况不同，最终以端口探测 + SOAP 确认结果为准。
    private static let wsdPortCandidates: [Int] = [3911, 8018, 53048, 5357]

    /// 不同厂商/固件的 WS-Scan 服务路径常见命名（WS-Discovery XAddrs 明确给出路径时优先用 XAddrs）
    private static let wsdPathCandidates: [String] = ["/scanner", "/ws/scan", "/ws/scanner", "/WS-Scan"]

    /// 手动 / 单地址探测：探测 eSCL 常用端口与 WSD 候选端口
    static func probeHost(_ ip: String, session: URLSession? = nil, timeout: TimeInterval = 0.8) async -> ScanDevice? {
        await probeHost(ip, candidatePorts: [80, 443, 8080, 8443, 3911, 8018, 53048, 5357],
                        session: session, timeout: timeout)
    }

    /// 按「已确认开放的端口集合」探测主机：对开放端口做 eSCL 能力请求与 WSD SOAP 请求确认，
    /// 不假设 eSCL 只在 80、WSD 只在 3911；支持 HTTPS 与自定义端点路径。
    /// - forceTLS：手动输入 `https://…` 时对候选端口强制按 HTTPS 探测；
    /// - explicitWSDPorts：手动指定的端口即使不在常见 WSD 端口列表里，也按 WSD 探测一次。
    private static func probeHost(_ ip: String, candidatePorts: Set<UInt16>, advertisedWSDPath: String? = nil,
                                  forceTLS: Bool = false, explicitWSDPorts: [Int] = [],
                                  session: URLSession? = nil, timeout: TimeInterval = 0.8) async -> ScanDevice? {
        let sess = session ?? URLSession.shared
        var device = ScanDevice(host: ip, name: "")

        let tlsPorts: Set<UInt16> = Set(esclPortSchemes.filter { $0.tls }.map { UInt16($0.port) })
        let esclCandidates = candidatePorts.sorted().map { (port: Int($0), tls: forceTLS || tlsPorts.contains($0)) }
        var candidateWSD = wsdPortCandidates.filter { candidatePorts.contains(UInt16($0)) }
        for port in explicitWSDPorts where !candidateWSD.contains(port) {
            candidateWSD.append(port)
        }
        let wsdCandidates = candidateWSD

        async let capsTask = firstESCLCapabilities(host: ip, candidates: esclCandidates, timeout: timeout, session: sess)
        async let wsdTask = firstWSDEndpoint(ip: ip, ports: wsdCandidates, advertisedPath: advertisedWSDPath,
                                             session: sess, timeout: timeout)
        let capsResult = await capsTask
        let wsdFound = await wsdTask

        if let capsResult {
            device.esclPort = capsResult.port
            device.esclTLS = capsResult.tls
            if let model = capsResult.caps.makeAndModel, !model.isEmpty {
                device.name = model
            }
        }
        if let endpoint = wsdFound {
            device.wsdPort = endpoint.port
            device.wsdPath = endpoint.path
        }
        guard device.esclPort != nil || device.wsdPort != nil else { return nil }
        if device.name.isEmpty {
            device.name = "扫描仪 (\(ip))"
        }
        return device
    }

    /// 按端口顺序尝试获取 eSCL 能力，命中即返回（带命中的端口与 TLS 标记）
    private static func firstESCLCapabilities(host: String, candidates: [(port: Int, tls: Bool)],
                                              timeout: TimeInterval, session: URLSession)
        async -> (port: Int, tls: Bool, caps: ESCLScanner.Capabilities)? {
        for candidate in candidates {
            if let caps = await ESCLScanner.fetchCapabilities(host: host, port: candidate.port, tls: candidate.tls,
                                                              timeout: timeout, session: session) {
                return (candidate.port, candidate.tls, caps)
            }
        }
        return nil
    }

    /// 按端口与路径顺序确认 WSD 扫描服务端点：命中即返回 (端口, 路径)。
    /// 若 WS-Discovery 给了端点路径会先验证它（有些设备 XAddrs 指向设备级端点而非扫描服务），
    /// 再依次尝试常见 WS-Scan 路径。
    private static func firstWSDEndpoint(ip: String, ports: [Int], advertisedPath: String? = nil,
                                         session: URLSession, timeout: TimeInterval) async -> (port: Int, path: String)? {
        for port in ports {
            var paths: [String] = []
            if let advertised = advertisedPath, !advertised.isEmpty {
                paths.append(advertised.hasPrefix("/") ? advertised : "/" + advertised)
            }
            for path in wsdPathCandidates where !paths.contains(path) { paths.append(path) }
            for path in paths {
                if await wsdAlive(ip: ip, port: port, path: path, session: session, timeout: timeout) {
                    return (port, path)
                }
            }
        }
        return nil
    }

    /// 用真实的 WSD `GetActiveJobs` SOAP 请求确认扫描服务（比只看 HTTP 端口更准确）：
    /// 只有返回 HTTP 2xx 且响应体是 GetActiveJobs 的 SOAP 响应才算命中；
    /// 设备级端点收到扫描 action 通常返回 400/501 SOAP Fault，不会被误判。
    private static func wsdAlive(ip: String, port: Int, path: String, session: URLSession,
                                 timeout: TimeInterval) async -> Bool {
        guard let url = URL(string: "http://\(ip):\(port)\(path)") else { return false }
        let action = "http://schemas.microsoft.com/windows/2006/08/wdp/scan/GetActiveJobs"
        let body = """
        <?xml version="1.0" encoding="UTF-8"?>
        <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:sca="http://schemas.microsoft.com/windows/2006/08/wdp/scan"><s:Header><w:Action s:mustUnderstand="1">\(action)</w:Action><w:MessageID>urn:uuid:\(UUID().uuidString.lowercased())</w:MessageID><w:To s:mustUnderstand="1">\(url.absoluteString)</w:To><w:ReplyTo><w:Address>http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</w:Address></w:ReplyTo></s:Header><s:Body><sca:GetActiveJobsRequest/></s:Body></s:Envelope>
        """
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/soap+xml; charset=utf-8; action=\"\(action)\"", forHTTPHeaderField: "Content-Type")
        request.setValue("WSDAPI", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(body.utf8)
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else { return false }
        let text = String(decoding: data, as: UTF8.self)
        return text.contains("GetActiveJobsResponse")
    }

    /// 对 WS-Discovery 组播发现的设备验证并解析真实 WSD 端点路径（避免直接信任 XAddrs 路径导致扫描失败）
    private static func verifyWSDEndpoints(_ devices: [ScanDevice], timeout: TimeInterval = 1.0) async -> [ScanDevice] {
        guard devices.contains(where: { $0.wsdPort != nil }) else { return devices }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 4
        config.waitsForConnectivity = false
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var result: [ScanDevice] = []
        for device in devices {
            guard let port = device.wsdPort else {
                result.append(device)
                continue
            }
            var verified = device
            if let endpoint = await firstWSDEndpoint(ip: device.host, ports: [port],
                                                     advertisedPath: device.wsdPath, session: session,
                                                     timeout: timeout) {
                verified.wsdPort = endpoint.port
                verified.wsdPath = endpoint.path
            }
            result.append(verified)
        }
        return result
    }

    // MARK: 结果合并

    private static func merge(_ devices: [ScanDevice]) -> [ScanDevice] {
        var byHost: [String: ScanDevice] = [:]
        for device in devices {
            if var existing = byHost[device.host] {
                if existing.esclPort == nil, let port = device.esclPort {
                    existing.esclPort = port
                    existing.esclTLS = device.esclTLS
                }
                if existing.wsdPort == nil, let port = device.wsdPort {
                    existing.wsdPort = port
                    existing.wsdPath = device.wsdPath
                } else if existing.wsdPort == device.wsdPort, existing.wsdPath == nil, let path = device.wsdPath {
                    existing.wsdPath = path
                }
                if !device.name.isEmpty, existing.name.isEmpty || existing.name.hasPrefix("扫描仪 (") {
                    existing.name = device.name
                }
                byHost[device.host] = existing
            } else {
                byHost[device.host] = device
            }
        }
        return byHost.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: 主机名解析

    static func resolveIPv4(_ host: String) -> String? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &info) == 0, let first = info else { return nil }
        defer { freeaddrinfo(info) }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard let sockaddrPtr = first.pointee.ai_addr,
              getnameinfo(sockaddrPtr, socklen_t(sockaddrPtr.pointee.sa_len),
                          &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: buffer)
    }

    // MARK: Bonjour（_uscan._tcp）

    private static var activeFinders: [BonjourFinder] = []

    static func releaseFinder(_ finder: BonjourFinder) {
        activeFinders.removeAll { $0 === finder }
    }

    private static func bonjourDevices(timeout: TimeInterval) async -> [ScanDevice] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[ScanDevice], Never>) in
            let finder = BonjourFinder()
            DispatchQueue.main.async {
                activeFinders.append(finder)
                finder.start(timeout: timeout) { devices in
                    continuation.resume(returning: devices)
                }
            }
        }
    }

    // MARK: WS-Discovery 组播探测

    private static func wsdMulticastDevices(timeout: TimeInterval) -> [ScanDevice] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = 0
        local.sin_addr = in_addr(s_addr: INADDR_ANY)
        _ = withUnsafePointer(to: &local) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        let probe = """
        <?xml version="1.0" encoding="UTF-8"?>
        <e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery">
        <e:Header><w:MessageID>urn:uuid:\(UUID().uuidString.lowercased())</w:MessageID>
        <w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>
        <w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header>
        <e:Body><d:Probe/></e:Body></e:Envelope>
        """
        let payload = Data(probe.utf8)

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = UInt16(3702).bigEndian
        inet_pton(AF_INET, "239.255.255.250", &dest.sin_addr)
        _ = withUnsafePointer(to: &dest) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, (payload as NSData).bytes, payload.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        let deadline = Date().addingTimeInterval(timeout)
        var found: [ScanDevice] = []
        var seen = Set<String>()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while Date() < deadline {
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &fromLen)
                }
            }
            if n <= 0 { continue }
            let text = String(decoding: buffer[0..<n], as: UTF8.self)
            if let device = parseProbeMatch(text), !seen.contains(device.host) {
                seen.insert(device.host)
                found.append(device)
            }
        }
        return found
    }

    private static func parseProbeMatch(_ text: String) -> ScanDevice? {
        guard let xaddrs = xmlFirstTag(text, "XAddrs") else { return nil }
        let types = (xmlFirstTag(text, "Types") ?? "").lowercased()
        guard types.contains("scan") || xaddrs.lowercased().contains("/scanner") else { return nil }
        // XAddrs 可能同时列出 IPv4 与 IPv6 地址（如 HP 设备），优先取 IPv4 地址
        let urls = xaddrs.split(whereSeparator: { $0 == " " || $0 == "\n" })
            .compactMap { URL(string: String($0)) }
            .filter { $0.host != nil }
        guard let url = urls.first(where: { !($0.host ?? "").contains(":") }) ?? urls.first,
              let host = url.host else { return nil }
        let port = url.port ?? (url.scheme == "https" ? 443 : 80)
        let path = url.path.isEmpty ? nil : url.path
        return ScanDevice(host: host, name: "扫描仪 (\(host))", esclPort: nil, esclTLS: false,
                          wsdPort: port, wsdPath: path)
    }

    // MARK: 网段探测（兜底：处理不支持组播/Bonjour 的设备）

    private static func localSubnetBases() -> [String] {
        var bases = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                let parts = ip.split(separator: ".")
                if parts.count == 4 {
                    bases.insert("\(parts[0]).\(parts[1]).\(parts[2])")
                }
            }
        }
        return Array(bases)
    }

    /// 批量非阻塞 TCP 端口探测：对一批 IP 的多个端口同时发起非阻塞 connect，再用 poll 等待结果。
    /// 返回「主机 → 开放的端口列表」。纯 POSIX socket，不创建 URLSession / CFNetwork 对象。
    private static func tcpOpenPorts(_ ips: [String], ports: [UInt16], timeout: TimeInterval) -> [String: [UInt16]] {
        struct Pending {
            let fd: Int32
            let host: String
            let port: UInt16
        }
        var pending: [Pending] = []
        var openPorts: [String: Set<UInt16>] = [:]

        for ip in ips {
            for port in ports {
                let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
                guard fd >= 0 else { continue }
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = port.bigEndian
                guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else {
                    close(fd)
                    continue
                }
                let flags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
                let result = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if result == 0 {
                    openPorts[ip, default: []].insert(port)
                    close(fd)
                } else if errno == EINPROGRESS {
                    pending.append(Pending(fd: fd, host: ip, port: port))
                } else {
                    close(fd)
                }
            }
        }
        guard !pending.isEmpty else {
            return openPorts.mapValues { $0.sorted() }
        }

        var activeIndices = Array(pending.indices)
        var pollfds = activeIndices.map {
            pollfd(fd: pending[$0].fd, events: Int16(POLLOUT), revents: 0)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while !activeIndices.isEmpty {
            let ms = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            if ms <= 0 { break }
            let ready = poll(&pollfds, nfds_t(pollfds.count), ms)
            if ready <= 0 { break }
            var nextIndices: [Int] = []
            var nextPoll: [pollfd] = []
            for (k, pfd) in pollfds.enumerated() {
                let idx = activeIndices[k]
                if pfd.revents != 0 {
                    var soError: Int32 = 0
                    var len = socklen_t(MemoryLayout<Int32>.size)
                    if getsockopt(pfd.fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0, soError == 0 {
                        openPorts[pending[idx].host, default: []].insert(pending[idx].port)
                    }
                } else {
                    nextIndices.append(idx)
                    nextPoll.append(pfd)
                }
            }
            activeIndices = nextIndices
            pollfds = nextPoll
        }
        pending.forEach { close($0.fd) }
        return openPorts.mapValues { $0.sorted() }
    }

    /// 网段扫描枚举：先原生 socket 批量探测常见扫描端口，再对端口开放的主机并发做协议确认，收集全部扫描仪。
    private static func sweepDevices() async -> [ScanDevice] {
        let bases = localSubnetBases()
        guard !bases.isEmpty else { return [] }

        // 常见扫描服务端口：eSCL(80/443/8080/8443) + WSD/WS-Scan(3911/8018/53048/5357)
        // 只影响兜底扫描范围；实际设备优先由 Bonjour / WS-Discovery 给出端口
        let ports: [UInt16] = [80, 443, 8080, 8443, 3911, 8018, 53048, 5357]
        // 每批 20 台 × 8 端口 = 160 个 socket，低于常见 256 文件描述符上限
        let batchSize = 20
        var openByHost: [String: [UInt16]] = [:]

        for base in bases {
            let ips = (1...254).map { "\(base).\($0)" }
            var start = 0
            while start < ips.count {
                let end = min(start + batchSize, ips.count)
                let batch = Array(ips[start..<end])
                let open = await withCheckedContinuation { (continuation: CheckedContinuation<[String: [UInt16]], Never>) in
                    DispatchQueue.global(qos: .utility).async {
                        continuation.resume(returning: tcpOpenPorts(batch, ports: ports, timeout: 0.25))
                    }
                }
                for (host, hostPorts) in open {
                    openByHost[host] = hostPorts
                }
                start = end
            }
        }
        guard !openByHost.isEmpty else { return [] }

        // 仅对端口开放的主机做协议确认（通常个位数）；限制并发 4，复用同一个无缓存临时会话
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.8
        config.timeoutIntervalForResource = 2.0
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 1
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let hosts = openByHost.keys.sorted()
        var results: [ScanDevice] = []
        let confirmConcurrency = 4
        var index = 0
        while index < hosts.count {
            let end = min(index + confirmConcurrency, hosts.count)
            let chunk = Array(hosts[index..<end])
            let found = await withTaskGroup(of: ScanDevice?.self) { group -> [ScanDevice] in
                for host in chunk {
                    let hostPorts = Set(openByHost[host] ?? [])
                    group.addTask {
                        await probeHost(host, candidatePorts: hostPorts, session: session, timeout: 0.7)
                    }
                }
                var devices: [ScanDevice] = []
                for await device in group {
                    if let device { devices.append(device) }
                }
                return devices
            }
            results.append(contentsOf: found)
            index = end
        }
        return results
    }
}

// MARK: - Bonjour 浏览与解析

final class BonjourFinder: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {

    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var devices: [ScanDevice] = []
    private var seenHosts = Set<String>()
    private var completion: (([ScanDevice]) -> Void)?
    private var finished = false

    func start(timeout: TimeInterval, completion: @escaping ([ScanDevice]) -> Void) {
        self.completion = completion
        browser.delegate = self
        browser.searchForServices(ofType: "_uscan._tcp.", inDomain: "local.")
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browser.stop()
        services.forEach { $0.stop() }
        let result = devices
        let callback = completion
        completion = nil
        ScannerDiscovery.releaseFinder(self)
        callback?(result)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard !finished else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 1.2)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        finish()
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard !finished else { return }
        guard sender.port > 0, let host = Self.host(of: sender) else { return }
        guard !seenHosts.contains(host) else { return }
        seenHosts.insert(host)
        devices.append(ScanDevice(host: host, name: sender.name, esclPort: sender.port, esclTLS: false, wsdPort: nil))
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {}

    private static func host(of service: NetService) -> String? {
        if let addresses = service.addresses {
            for addr in addresses {
                let ip = addr.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> String? in
                    guard let base = buf.baseAddress else { return nil }
                    let sa = base.assumingMemoryBound(to: sockaddr.self).pointee
                    guard sa.sa_family == sa_family_t(AF_INET) else { return nil }
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let saPtr = base.assumingMemoryBound(to: sockaddr.self)
                    if getnameinfo(saPtr, socklen_t(sa.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        return String(cString: host)
                    }
                    return nil
                }
                if let ip = ip { return ip }
            }
        }
        if let hostName = service.hostName {
            var h = hostName
            while h.hasSuffix(".") { h.removeLast() }
            if !h.isEmpty {
                return ScannerDiscovery.resolveIPv4(h) ?? h
            }
        }
        return nil
    }
}

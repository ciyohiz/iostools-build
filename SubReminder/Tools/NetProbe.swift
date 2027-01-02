import Foundation
import Combine
import Darwin

// MARK: - ICMP 报文

struct ICMPEchoReply {
    let sequence: UInt16
    let ttl: UInt8?
}

enum ICMPPacket {

    /// 16 位反码求和校验
    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            sum += (UInt32(bytes[i]) << 8) | UInt32(bytes[i + 1])
            i += 2
        }
        if i < bytes.count {
            sum += UInt32(bytes[i]) << 8
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return ~UInt16(sum & 0xFFFF)
    }

    /// 构造 ICMP Echo Request（type 8 / code 0）
    static func echoRequest(identifier: UInt16, sequence: UInt16, payloadSize: Int = 32) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 8 + payloadSize)
        bytes[0] = 8
        bytes[1] = 0
        bytes[4] = UInt8((identifier >> 8) & 0xFF)
        bytes[5] = UInt8(identifier & 0xFF)
        bytes[6] = UInt8((sequence >> 8) & 0xFF)
        bytes[7] = UInt8(sequence & 0xFF)
        if payloadSize > 0 {
            for i in 0..<payloadSize {
                bytes[8 + i] = UInt8((i + 1) & 0xFF)
            }
        }
        let sum = checksum(bytes)
        bytes[2] = UInt8((sum >> 8) & 0xFF)
        bytes[3] = UInt8(sum & 0xFF)
        return bytes
    }
}

// MARK: - 底层 ICMP 收发

enum NetTool {

    /// 把域名或 IP 解析成 IPv4 点分字符串；失败返回 nil
    static func resolveIPv4(_ host: String) -> String? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM

        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(trimmed, nil, &hints, &result) == 0, let first = result else {
            return nil
        }
        defer { freeaddrinfo(first) }

        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            if let addr = info.pointee.ai_addr {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = getnameinfo(addr,
                                     socklen_t(info.pointee.ai_addrlen),
                                     &buffer,
                                     socklen_t(buffer.count),
                                     nil, 0, NI_NUMERICHOST)
                if rc == 0 {
                    let ip = String(cString: buffer)
                    if !ip.isEmpty { return ip }
                }
            }
            cursor = info.pointee.ai_next
        }
        return nil
    }

    /// 创建 ICMP 数据报套接字（与苹果 SimplePing 同款，无需 root）
    static func makeICMPSocket(ipv4: String) -> (fd: Int32, addr: sockaddr_in)? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return nil }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        guard inet_pton(AF_INET, ipv4, &addr.sin_addr) == 1 else {
            close(fd)
            return nil
        }
        return (fd, addr)
    }

    /// 发送一个 Echo Request
    static func sendEcho(fd: Int32, addr: sockaddr_in, identifier: UInt16, sequence: UInt16) -> Bool {
        let packet = ICMPPacket.echoRequest(identifier: identifier, sequence: sequence)
        var target = addr
        let sent: Int = packet.withUnsafeBytes { raw -> Int in
            withUnsafePointer(to: &target) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa -> Int in
                    sendto(fd,
                           raw.baseAddress,
                           packet.count,
                           0,
                           sa,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return sent == packet.count
    }

    /// 解析回包：兼容带/不带 IPv4 头两种内核返回形式
    private static func parseEchoReply(_ buffer: [UInt8], length: Int) -> ICMPEchoReply? {
        guard length >= 8 else { return nil }
        var offset = 0
        var ttl: UInt8?
        if (buffer[0] >> 4) == 4 {
            let headerLength = Int(buffer[0] & 0x0F) * 4
            guard headerLength >= 20, length >= headerLength + 8 else { return nil }
            ttl = buffer[8]
            offset = headerLength
        }
        guard buffer[offset] == 0, buffer[offset + 1] == 0 else { return nil }
        let sequence = (UInt16(buffer[offset + 6]) << 8) | UInt16(buffer[offset + 7])
        return ICMPEchoReply(sequence: sequence, ttl: ttl)
    }

    /// 在 deadline 之前等待指定序号的 Echo Reply
    static func waitReply(fd: Int32,
                          expectedAddress: sockaddr_in,
                          sequence: UInt16,
                          sentAt: Date,
                          deadline: Date) -> (rtt: Double, ttl: UInt8?)? {
        var buffer = [UInt8](repeating: 0, count: 1024)

        while true {
            let remainingMs = Int(deadline.timeIntervalSinceNow * 1000)
            if remainingMs <= 0 { return nil }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let rc = poll(&pfd, 1, Int32(min(remainingMs, 100)))
            if rc < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if rc == 0 { continue }

            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received: Int = withUnsafeMutablePointer(to: &from) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa -> Int in
                    recvfrom(fd, &buffer, buffer.count, 0, sa, &fromLength)
                }
            }
            if received < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                return nil
            }
            guard from.sin_addr.s_addr == expectedAddress.sin_addr.s_addr else { continue }
            guard let reply = parseEchoReply(buffer, length: received) else { continue }
            guard reply.sequence == sequence else { continue }

            let rtt = max(0, Date().timeIntervalSince(sentAt) * 1000)
            return (rtt, reply.ttl)
        }
    }

    /// 单次探测，用于局域网扫描
    static func pingOnce(ipv4: String, timeout: TimeInterval, identifier: UInt16) -> (rtt: Double, ttl: UInt8?)? {
        guard let (fd, addr) = makeICMPSocket(ipv4: ipv4) else { return nil }
        defer { close(fd) }

        let sentAt = Date()
        guard sendEcho(fd: fd, addr: addr, identifier: identifier, sequence: 1) else { return nil }
        return waitReply(fd: fd,
                         expectedAddress: addr,
                         sequence: 1,
                         sentAt: sentAt,
                         deadline: sentAt.addingTimeInterval(timeout))
    }
}

// MARK: - Ping 引擎

struct PingResult: Identifiable {
    let id = UUID()
    let sequence: Int
    let rttMs: Double?
    let ttl: UInt8?
    let message: String
}

struct PingSummary {
    let host: String
    let ip: String
    let sent: Int
    let received: Int
    let minMs: Double?
    let avgMs: Double?
    let maxMs: Double?

    var lossPercent: Double {
        guard sent > 0 else { return 0 }
        return Double(sent - received) / Double(sent) * 100
    }
}

final class PingEngine: ObservableObject {

    @Published var isRunning = false
    @Published var resolvedIP: String?
    @Published var results: [PingResult] = []
    @Published var summary: PingSummary?
    @Published var errorText: String?

    private let lock = NSLock()
    private var cancelled = false
    private let queue = DispatchQueue(label: "tools.ping", qos: .userInitiated)

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func start(host rawHost: String, count: Int = 4) {
        let target = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            errorText = "请输入 IP 地址或域名"
            return
        }
        guard !isRunning else { return }

        lock.lock()
        cancelled = false
        lock.unlock()

        resolvedIP = nil
        results = []
        summary = nil
        errorText = nil
        isRunning = true

        queue.async { [weak self] in
            guard let self = self else { return }

            guard let ip = NetTool.resolveIPv4(target) else {
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.errorText = "无法解析「\(target)」，请检查地址"
                }
                return
            }
            DispatchQueue.main.async { self.resolvedIP = ip }

            guard let (fd, addr) = NetTool.makeICMPSocket(ipv4: ip) else {
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.errorText = "无法创建 ICMP 套接字"
                }
                return
            }
            defer { close(fd) }

            let identifier = UInt16(truncatingIfNeeded: getpid())
            var sent = 0
            var received = 0
            var rtts: [Double] = []

            for seq in 1...count {
                if self.isCancelled { break }

                let sentAt = Date()
                let sentOK = NetTool.sendEcho(fd: fd, addr: addr, identifier: identifier, sequence: UInt16(seq))
                if sentOK { sent += 1 }

                let deadline = sentAt.addingTimeInterval(1.0)
                let reply: (rtt: Double, ttl: UInt8?)? = sentOK
                    ? NetTool.waitReply(fd: fd, expectedAddress: addr, sequence: UInt16(seq), sentAt: sentAt, deadline: deadline)
                    : nil

                if self.isCancelled { break }

                let result: PingResult
                if let reply = reply {
                    received += 1
                    rtts.append(reply.rtt)
                    let rttText = String(format: "%.1f", reply.rtt)
                    let ttlText = reply.ttl.map { " TTL=\($0)" } ?? ""
                    result = PingResult(sequence: seq,
                                        rttMs: reply.rtt,
                                        ttl: reply.ttl,
                                        message: "来自 \(ip) 的回复：时间 \(rttText) ms\(ttlText)")
                } else {
                    result = PingResult(sequence: seq,
                                        rttMs: nil,
                                        ttl: nil,
                                        message: sentOK ? "请求超时" : "发送失败")
                }

                DispatchQueue.main.async {
                    self.results.append(result)
                }

                if seq < count {
                    self.waitBetweenPings(0.25)
                }
            }

            let avg: Double? = rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count)
            let summary = PingSummary(host: target,
                                      ip: ip,
                                      sent: sent,
                                      received: received,
                                      minMs: rtts.min(),
                                      avgMs: avg,
                                      maxMs: rtts.max())

            DispatchQueue.main.async {
                self.summary = summary
                self.isRunning = false
            }
        }
    }

    func stop() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private func waitBetweenPings(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if isCancelled { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
}

// MARK: - 局域网扫描

struct LANInterface {
    let name: String
    let ip: String
    let mask: String
}

struct LanDevice: Identifiable, Equatable {
    let ip: String
    let rttMs: Double
    let ttl: UInt8?
    var hostname: String?

    var id: String { ip }
}

final class LanScanner: ObservableObject {

    @Published var isScanning = false
    @Published var localIP: String?
    @Published var subnetDescription: String?
    @Published var devices: [LanDevice] = []
    @Published var scannedCount = 0
    @Published var totalCount = 0
    @Published var errorText: String?

    private let lock = NSLock()
    private var cancelled = false
    private let queue = DispatchQueue(label: "tools.lanscan", qos: .userInitiated)

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func start() {
        guard !isScanning else { return }

        lock.lock()
        cancelled = false
        lock.unlock()

        errorText = nil
        devices = []
        scannedCount = 0
        totalCount = 0
        subnetDescription = nil
        isScanning = true

        queue.async { [weak self] in
            guard let self = self else { return }

            guard let iface = LanScanner.primaryInterface(),
                  let ipValue = LanScanner.ipToUInt32(iface.ip),
                  let maskValue = LanScanner.ipToUInt32(iface.mask) else {
                DispatchQueue.main.async {
                    self.isScanning = false
                    self.errorText = "没有找到可用的 Wi-Fi 局域网连接"
                }
                return
            }
            DispatchQueue.main.async { self.localIP = iface.ip }

            let hostBits = ~maskValue
            let network = ipValue & maskValue
            var hostValues: [UInt32] = []
            let description: String

            if hostBits >= 3 && hostBits <= 255 {
                // /24 及更小网段，整段扫描
                let broadcast = network | hostBits
                var v = network + 1
                while v < broadcast {
                    if v != ipValue { hostValues.append(v) }
                    v += 1
                }
                description = "\(LanScanner.uint32ToIP(network))/\(maskValue.nonzeroBitCount)"
            } else if hostBits > 255 {
                // 比 /24 更大的网段（如 /16），只扫本机所在的 /24
                let base = ipValue & 0xFFFF_FF00
                var v = base + 1
                while v < base + 255 {
                    if v != ipValue { hostValues.append(v) }
                    v += 1
                }
                description = "\(LanScanner.uint32ToIP(base))/24（网段较大，仅扫描本机 /24）"
            } else {
                DispatchQueue.main.async {
                    self.isScanning = false
                    self.errorText = "当前网络不支持局域网扫描"
                }
                return
            }

            let hosts = hostValues.map { LanScanner.uint32ToIP($0) }
            let total = hosts.count
            DispatchQueue.main.async {
                self.totalCount = total
                self.scannedCount = 0
                self.subnetDescription = description
            }

            let identifier = UInt16(truncatingIfNeeded: getpid())
            let semaphore = DispatchSemaphore(value: 32)
            let group = DispatchGroup()
            let worker = DispatchQueue.global(qos: .userInitiated)
            let countLock = NSLock()
            var finished = 0

            for host in hosts {
                if self.isCancelled { break }
                semaphore.wait()
                if self.isCancelled {
                    semaphore.signal()
                    break
                }
                group.enter()
                worker.async {
                    let reply = NetTool.pingOnce(ipv4: host, timeout: 0.7, identifier: identifier)
                    if let reply = reply {
                        let device = LanDevice(ip: host, rttMs: reply.rtt, ttl: reply.ttl, hostname: nil)
                        DispatchQueue.main.async {
                            self.addDevice(device)
                        }
                        self.resolveHostname(ip: host)
                    }

                    countLock.lock()
                    finished += 1
                    let done = finished
                    countLock.unlock()

                    DispatchQueue.main.async {
                        if done > self.scannedCount {
                            self.scannedCount = done
                        }
                    }
                    semaphore.signal()
                    group.leave()
                }
            }
            group.wait()

            DispatchQueue.main.async {
                self.isScanning = false
            }
        }
    }

    func stop() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private func addDevice(_ device: LanDevice) {
        if let index = devices.firstIndex(where: { $0.ip == device.ip }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        devices.sort { (LanScanner.ipToUInt32($0.ip) ?? 0) < (LanScanner.ipToUInt32($1.ip) ?? 0) }
    }

    private func resolveHostname(ip: String) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let name = LanScanner.reverseName(ip: ip) else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let index = self.devices.firstIndex(where: { $0.ip == ip }) {
                    self.devices[index].hostname = name
                }
            }
        }
    }

    // MARK: 本机网卡

    static func activeIPv4Interfaces() -> [LANInterface] {
        var results: [LANInterface] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return results }
        defer { freeifaddrs(ifaddr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            cursor = current.pointee.ifa_next
            let flags = current.pointee.ifa_flags
            guard (flags & UInt32(IFF_UP)) != 0, (flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            guard let addrPtr = current.pointee.ifa_addr,
                  addrPtr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            guard let maskPtr = current.pointee.ifa_netmask else { continue }

            let name = String(cString: current.pointee.ifa_name)
            let ip = numericHost(addrPtr)
            let mask = numericHost(maskPtr)
            if !ip.isEmpty && !mask.isEmpty {
                results.append(LANInterface(name: name, ip: ip, mask: mask))
            }
        }
        return results
    }

    static func primaryInterface() -> LANInterface? {
        let all = activeIPv4Interfaces()
        let usable = all.filter { item in
            guard let maskValue = ipToUInt32(item.mask) else { return false }
            let hostBits = ~maskValue
            return hostBits >= 3
        }
        if let en0 = usable.first(where: { $0.name == "en0" }) { return en0 }
        if let en = usable.first(where: { $0.name.hasPrefix("en") }) { return en }
        return usable.first
    }

    private static func numericHost(_ addr: UnsafePointer<sockaddr>) -> String {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let length = socklen_t(addr.pointee.sa_len)
        let rc = getnameinfo(addr, length, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
        guard rc == 0 else { return "" }
        return String(cString: buffer)
    }

    // MARK: IP 转换

    static func ipToUInt32(_ ip: String) -> UInt32? {
        var addr = in_addr()
        guard inet_pton(AF_INET, ip, &addr) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    static func uint32ToIP(_ value: UInt32) -> String {
        let a = (value >> 24) & 0xFF
        let b = (value >> 16) & 0xFF
        let c = (value >> 8) & 0xFF
        let d = value & 0xFF
        return "\(a).\(b).\(c).\(d)"
    }

    static func reverseName(ip: String) -> String? {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return nil }

        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let rc: Int32 = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa -> Int32 in
                getnameinfo(sa,
                            socklen_t(MemoryLayout<sockaddr_in>.size),
                            &buffer,
                            socklen_t(buffer.count),
                            nil, 0, NI_NAMEREQD)
            }
        }
        guard rc == 0 else { return nil }
        let name = String(cString: buffer)
        if name.isEmpty || name == ip { return nil }
        return name
    }
}

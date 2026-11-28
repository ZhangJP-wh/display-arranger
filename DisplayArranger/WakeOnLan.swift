import Darwin
import Foundation

/// The Mac mini on the home LAN. Addresses were measured on 2026-11-28.
enum WakeTarget {
    static let hostname = "PingMac-mini.local"
    static let fallbackIPv4 = "192.168.1.125"
    /// Current private Wi-Fi MAC, then the hardware Wi-Fi and Ethernet MACs.
    /// Sending to all three still has a chance if the private address changes
    /// or the Ethernet cable is plugged in later.
    static let macStrings = [
        "ba:db:4a:c2:5b:af",
        "5c:1b:f4:9b:90:e9",
        "5c:1b:f4:9b:0a:20"
    ]
}

struct LANInterface: Equatable {
    let name: String
    let address: String
    let broadcast: String
}

enum IPv4Address {
    static func parse(_ string: String) -> UInt32? {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let octet = UInt32(part), octet <= 255 else { return nil }
            value = (value << 8) | octet
        }
        return value
    }

    static func dotted(_ value: UInt32) -> String {
        "\((value >> 24) & 0xff).\((value >> 16) & 0xff).\((value >> 8) & 0xff).\(value & 0xff)"
    }

    static func matches(_ address: String, network: String, prefixLength: Int) -> Bool {
        guard let addr = parse(address), let net = parse(network) else { return false }
        guard (0...32).contains(prefixLength) else { return false }
        if prefixLength == 0 { return true }
        let mask = UInt32.max << (32 - prefixLength)
        return (addr & mask) == (net & mask)
    }

    static func isLoopback(_ address: String) -> Bool {
        matches(address, network: "127.0.0.0", prefixLength: 8)
    }

    static func isLinkLocal(_ address: String) -> Bool {
        matches(address, network: "169.254.0.0", prefixLength: 16)
    }

    /// Tailscale CGNAT: 100.64.0.0–100.127.255.255.
    static func isCGNAT(_ address: String) -> Bool {
        matches(address, network: "100.64.0.0", prefixLength: 10)
    }

    /// Benchmark / Shadowrocket fake-IP range: 198.18.0.0–198.19.255.255.
    static func isBenchmarkRange(_ address: String) -> Bool {
        matches(address, network: "198.18.0.0", prefixLength: 15)
    }

    static func broadcast(address: String, netmask: String) -> String? {
        guard let addr = parse(address), let mask = parse(netmask) else { return nil }
        return dotted(addr | ~mask)
    }
}

enum LANInterfacePolicy {
    static func isExcludedName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let prefixes = ["lo", "utun", "ipsec", "awdl", "llw", "gif", "stf", "p2p"]
        return prefixes.contains { lower == $0 || lower.hasPrefix($0) }
    }

    static func isExcludedAddress(_ address: String) -> Bool {
        address == "0.0.0.0"
            || IPv4Address.isLoopback(address)
            || IPv4Address.isLinkLocal(address)
            || IPv4Address.isCGNAT(address)
            || IPv4Address.isBenchmarkRange(address)
    }

    static func shouldSend(from interface: LANInterface) -> Bool {
        !isExcludedName(interface.name) && !isExcludedAddress(interface.address)
    }

    static func selectSenders(from interfaces: [LANInterface]) -> [LANInterface] {
        interfaces.filter(shouldSend(from:))
    }
}

enum MagicPacket {
    static func parseMAC(_ string: String) -> [UInt8]? {
        let separators = CharacterSet(charactersIn: ":-")
        let parts = string.components(separatedBy: separators)
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        for part in parts {
            guard part.count == 2, let value = UInt8(part, radix: 16) else { return nil }
            bytes.append(value)
        }
        return bytes
    }

    static func bytes(for mac: [UInt8]) -> [UInt8] {
        guard mac.count == 6 else { return [] }
        var packet: [UInt8] = Array(repeating: 0xFF, count: 6)
        packet.reserveCapacity(102)
        for _ in 0..<16 {
            packet.append(contentsOf: mac)
        }
        return packet
    }
}

struct WakeSendResult {
    var macs: [String] = []
    var senders: [LANInterface] = []
    var ports: [UInt16] = [9, 7]
    var packetsAttempted = 0
    var packetsSent = 0
    var errors: [String] = []

    var didSend: Bool { packetsSent > 0 }

    var logLine: String {
        let macText = macs.isEmpty ? "无" : macs.joined(separator: "、")
        if senders.isEmpty {
            return "没有找到合适的家里网络接口，未发送唤醒信号。目标网卡地址：\(macText)。"
        }
        let destText = senders.map { sender in
            "\(sender.name) \(sender.address) → \(sender.broadcast)"
        }.joined(separator: "；")
        let portText = ports.map(String.init).joined(separator: "、")
        return "已发出唤醒信号。网卡地址：\(macText)。从 \(destText)，端口 \(portText)。成功 \(packetsSent)/\(packetsAttempted)。"
    }
}

enum WakeOnLan {
    static let ports: [UInt16] = [9, 7]

    static func availableSenders() -> [LANInterface] {
        LANInterfacePolicy.selectSenders(from: listIPv4Interfaces())
    }

    static func sendMagicPackets() -> WakeSendResult {
        var result = WakeSendResult()
        result.macs = WakeTarget.macStrings
        result.ports = ports
        result.senders = availableSenders()

        var packets: [(String, [UInt8])] = []
        for text in WakeTarget.macStrings {
            guard let mac = MagicPacket.parseMAC(text) else {
                result.errors.append("无法识别网卡地址 \(text)")
                continue
            }
            let packet = MagicPacket.bytes(for: mac)
            guard packet.count == 102 else {
                result.errors.append("无法生成 \(text) 的唤醒包")
                continue
            }
            packets.append((text, packet))
        }

        if result.senders.isEmpty {
            return result
        }

        for sender in result.senders {
            for port in ports {
                for (macText, packet) in packets {
                    result.packetsAttempted += 1
                    if let error = send(packet: packet, from: sender, port: port) {
                        result.errors.append("\(sender.name) \(sender.broadcast):\(port)（\(macText)）：\(error)")
                    } else {
                        result.packetsSent += 1
                    }
                }
            }
        }
        return result
    }

    /// Prefers the .local hostname, then the measured LAN address.
    static func isMiniReachable() -> Bool {
        ping(WakeTarget.hostname) || ping(WakeTarget.fallbackIPv4)
    }

    static func ping(_ host: String, timeout: TimeInterval = 1.0) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/ping")
        let timeoutSec = max(1, Int(timeout.rounded(.up)))
        let waitMs = max(200, Int(timeout * 1000))
        process.arguments = ["-c", "1", "-n", "-t", "\(timeoutSec)", "-W", "\(waitMs)", host]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        let deadline = Date().addingTimeInterval(timeout + 0.4)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            let killDeadline = Date().addingTimeInterval(0.4)
            while process.isRunning, Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            return false
        }
        return process.terminationStatus == 0
    }

    private static func send(packet: [UInt8], from sender: LANInterface, port: UInt16) -> String? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return posixError("无法创建套接字") }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))

        // Bind to the real LAN address and pin the interface. The default route
        // on the Air often goes through a utun (Shadowrocket), so a packet sent
        // only to 255.255.255.255 can be swallowed by the VPN.
        let ifindex = if_nametoindex(sender.name)
        if ifindex != 0 {
            var idx = ifindex
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout.size(ofValue: idx)))
        }

        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = 0
        guard inetPton(sender.address, into: &local.sin_addr) else {
            return "无法识别本机地址 \(sender.address)"
        }
        let bindOK = withUnsafePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOK == 0 else { return posixError("无法绑定 \(sender.address)") }

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = port.bigEndian
        guard inetPton(sender.broadcast, into: &dest.sin_addr) else {
            return "无法识别广播地址 \(sender.broadcast)"
        }
        let sent = packet.withUnsafeBytes { buffer in
            withUnsafePointer(to: &dest) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buffer.baseAddress, buffer.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else { return posixError("发送失败") }
        return nil
    }

    private static func inetPton(_ text: String, into address: UnsafeMutablePointer<in_addr>) -> Bool {
        text.withCString { inet_pton(AF_INET, $0, address) == 1 }
    }

    private static func posixError(_ prefix: String) -> String {
        let detail = String(cString: strerror(errno))
        return "\(prefix)（\(detail)）"
    }

    private static func listIPv4Interfaces() -> [LANInterface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }

        var found: [LANInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let pointer = cursor {
            defer { cursor = pointer.pointee.ifa_next }
            let flags = Int32(pointer.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addrPtr = pointer.pointee.ifa_addr, addrPtr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: pointer.pointee.ifa_name)
            guard let address = ipv4String(addrPtr) else { continue }
            var broadcast = ""
            if (flags & IFF_BROADCAST) != 0, let broadPtr = pointer.pointee.ifa_dstaddr {
                broadcast = ipv4String(broadPtr) ?? ""
            }
            if broadcast.isEmpty || broadcast == "0.0.0.0",
               let maskPtr = pointer.pointee.ifa_netmask,
               let mask = ipv4String(maskPtr),
               let computed = IPv4Address.broadcast(address: address, netmask: mask) {
                broadcast = computed
            }
            guard !broadcast.isEmpty, broadcast != "0.0.0.0" else { continue }
            found.append(LANInterface(name: name, address: address, broadcast: broadcast))
        }
        return found
    }

    private static func ipv4String(_ pointer: UnsafePointer<sockaddr>) -> String? {
        pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { inet in
            var addr = inet.pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
            return String(cString: buffer)
        }
    }
}

import Darwin
import Foundation

/// Listens on real LAN addresses only and asks macOS to treat the user as active,
/// which turns the display on. It does not change energy-saver settings.
final class ScreenLightServer {
    static let shared = ScreenLightServer()

    private var sockets: [String: Int32] = [:]
    private var lastLight: Date?
    private let queue = DispatchQueue(label: "local.displayarranger.screenlight.listen")

    func start() {
        queue.async { [weak self] in
            self?.run()
        }
    }

    private func run() {
        HelperLog.write("开始听家里网络上的点亮请求。")
        while true {
            refreshSockets()
            guard !sockets.isEmpty else {
                Thread.sleep(forTimeInterval: 2)
                continue
            }
            var polls = sockets.values.map { fd in
                pollfd(fd: fd, events: Int16(truncatingIfNeeded: POLLIN), revents: 0)
            }
            let ready = poll(&polls, nfds_t(polls.count), 1000)
            if ready <= 0 { continue }
            for item in polls where (Int32(item.revents) & POLLIN) != 0 {
                receive(on: item.fd)
            }
        }
    }

    private func refreshSockets() {
        let wanted = Set(WakeOnLan.availableSenders().map(\.address))
        for (address, fd) in sockets where !wanted.contains(address) {
            close(fd)
            sockets.removeValue(forKey: address)
        }
        for interface in WakeOnLan.availableSenders() where sockets[interface.address] == nil {
            if let fd = bindSocket(interface) {
                sockets[interface.address] = fd
                HelperLog.write("正在听 \(interface.name) \(interface.address) 的点亮请求。")
            }
        }
    }

    private func bindSocket(_ interface: LANInterface) -> Int32? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        let ifindex = if_nametoindex(interface.name)
        if ifindex != 0 {
            var idx = ifindex
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout.size(ofValue: idx)))
        }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = ScreenLightProtocol.port.bigEndian
        guard inetPton(interface.address, into: &local.sin_addr) else {
            close(fd)
            return nil
        }
        let bound = withUnsafePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private func receive(on fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 256)
        var source = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let received = withUnsafeMutablePointer(to: &source) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { addr in
                recvfrom(fd, &buffer, buffer.count, 0, addr, &length)
            }
        }
        guard received > 0 else { return }
        let packet = Data(buffer.prefix(Int(received)))
        let now = Date()
        guard ScreenLightProtocol.verify(packet, now: now, kind: ScreenLightProtocol.requestKind) != nil else {
            return
        }
        let nonce = packet.subdata(in: 16..<32)
        if ScreenLightGate.shouldActivate(last: lastLight, now: now) {
            lastLight = now
            HelperLog.write("收到点亮请求，正在点亮屏幕。")
            DisplayActivator.lightScreen()
        } else {
            HelperLog.write("刚点亮过，这次只回复收到。")
        }
        let ack = ScreenLightProtocol.makeAck(nonce: nonce, now: now)
        _ = ack.withUnsafeBytes { bytes in
            withUnsafePointer(to: &source) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { addr in
                    sendto(fd, bytes.baseAddress, ack.count, 0, addr, length)
                }
            }
        }
    }

    private func inetPton(_ text: String, into address: UnsafeMutablePointer<in_addr>) -> Bool {
        text.withCString { inet_pton(AF_INET, $0, address) == 1 }
    }
}

enum DisplayActivator {
    /// `caffeinate -u` declares the user active, which turns the panel on.
    /// It does not write pmset or energy-saver settings.
    static let assertionSeconds = 3
    private static var running: Process?

    static func lightScreen() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        process.arguments = ["-u", "-t", "\(assertionSeconds)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        running = process
        do {
            try process.run()
        } catch {
            HelperLog.write("没能点亮屏幕：\(error.localizedDescription)")
        }
    }
}

enum HelperLog {
    static func write(_ line: String) {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
        let url = folder.appendingPathComponent("点亮屏幕.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) \(line)\n"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = text.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        }
        _ = text.withCString { fputs($0, stderr) }
    }
}

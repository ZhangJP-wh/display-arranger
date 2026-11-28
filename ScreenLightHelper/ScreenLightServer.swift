import Darwin
import Foundation

/// Listens on real LAN addresses only and asks macOS to treat the user as active,
/// which turns the display on. It does not change energy-saver settings.
final class ScreenLightServer {
    static let shared = ScreenLightServer()

    private struct BoundSocket {
        var name: String
        var address: String
        var fd: Int32
        var isBroadcast: Bool
    }

    private var sockets: [BoundSocket] = []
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
            var polls = sockets.map { socket in
                pollfd(fd: socket.fd, events: Int16(truncatingIfNeeded: POLLIN), revents: 0)
            }
            let ready = poll(&polls, nfds_t(polls.count), 1000)
            if ready <= 0 { continue }
            for item in polls where (Int32(item.revents) & POLLIN) != 0 {
                receive(on: item.fd)
            }
        }
    }

    private func refreshSockets() {
        let interfaces = WakeOnLan.availableSenders()
        let wanted = Set(interfaces.flatMap { ["\($0.name) \($0.address)", "\($0.name) \($0.broadcast)"] })
        sockets.removeAll { socket in
            let key = "\(socket.name) \(socket.address)"
            if wanted.contains(key) { return false }
            close(socket.fd)
            return true
        }
        for interface in interfaces {
            ensureBound(interface, address: interface.address, isBroadcast: false)
            if interface.broadcast != interface.address {
                ensureBound(interface, address: interface.broadcast, isBroadcast: true)
            }
        }
    }

    private func ensureBound(_ interface: LANInterface, address: String, isBroadcast: Bool) {
        if sockets.contains(where: { $0.name == interface.name && $0.address == address }) { return }
        guard let fd = bindSocket(interface, address: address) else { return }
        sockets.append(BoundSocket(name: interface.name, address: address, fd: fd, isBroadcast: isBroadcast))
        HelperLog.write("正在听 \(interface.name) \(address) 的点亮请求。")
    }

    private func bindSocket(_ interface: LANInterface, address: String) -> Int32? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        let ifindex = if_nametoindex(interface.name)
        if ifindex != 0 {
            var idx = ifindex
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout.size(ofValue: idx)))
        }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = ScreenLightProtocol.port.bigEndian
        guard inetPton(address, into: &local.sin_addr) else {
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

    /// Ack from the interface's own address, even if the request arrived on the broadcast socket.
    private func replyFileDescriptor(for received: BoundSocket) -> Int32 {
        if !received.isBroadcast { return received.fd }
        if let unicast = sockets.first(where: { $0.name == received.name && !$0.isBroadcast }) {
            return unicast.fd
        }
        return received.fd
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
        if let rejection = ScreenLightProtocol.rejection(
            of: packet,
            now: now,
            expectedKind: ScreenLightProtocol.requestKind
        ) {
            HelperLog.write(rejection.logLine)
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
        let replyFd: Int32
        if let received = sockets.first(where: { $0.fd == fd }) {
            replyFd = replyFileDescriptor(for: received)
        } else {
            replyFd = fd
        }
        let sent = ack.withUnsafeBytes { bytes in
            withUnsafePointer(to: &source) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { addr in
                    sendto(replyFd, bytes.baseAddress, ack.count, 0, addr, length)
                }
            }
        }
        if sent != ack.count {
            HelperLog.write("点亮回复没有从局域网地址发出。")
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

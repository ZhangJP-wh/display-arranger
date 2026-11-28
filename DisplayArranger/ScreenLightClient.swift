import Darwin
import Foundation

/// Best-effort request to the Mini helper. Failure must not stop arranging.
enum ScreenLight {
    private static let stateLock = NSLock()
    private static var flight = ScreenLightFlight()

    static func request(shouldStop: () -> Bool = { false }) -> ScreenLightResult {
        let now = Date()
        stateLock.lock()
        let action = flight.onRequest(now: now)
        stateLock.unlock()
        switch action {
        case .recentSuccess:
            return .acknowledged
        case .alreadyRunning:
            return .cancelled
        case .start:
            break
        }

        let result = perform(shouldStop: shouldStop)
        stateLock.lock()
        flight.onFinish(result, now: Date())
        stateLock.unlock()
        return result
    }

    private static func perform(shouldStop: () -> Bool) -> ScreenLightResult {
        let senders = WakeOnLan.availableSenders()
        guard !senders.isEmpty else { return .noRoute }
        let broadcasts = senders.map(\.broadcast)
        // First burst does not wait on hostname lookup. Broadcast matches the path
        // that already delivers wake packets when a VPN owns the default route.
        let quick = ScreenLightProtocol.destinations(
            fallback: WakeTarget.fallbackIPv4,
            resolved: [],
            broadcasts: broadcasts
        )
        if let early = burst(senders: senders, targets: quick, attempts: 1, shouldStop: shouldStop) {
            return early
        }
        if shouldStop() { return .cancelled }
        let full = ScreenLightProtocol.destinations(
            fallback: WakeTarget.fallbackIPv4,
            resolved: resolveIPv4(WakeTarget.hostname),
            broadcasts: broadcasts
        )
        if let later = burst(
            senders: senders,
            targets: full,
            attempts: ScreenLightProtocol.clientAttempts - 1,
            shouldStop: shouldStop
        ) {
            return later
        }
        return .noResponse
    }

    /// `.acknowledged` or `.cancelled` stops the caller. Nil means no ack yet.
    private static func burst(
        senders: [LANInterface],
        targets: [String],
        attempts: Int,
        shouldStop: () -> Bool
    ) -> ScreenLightResult? {
        guard attempts > 0, !targets.isEmpty else { return nil }
        for attempt in 1...attempts {
            if shouldStop() { return .cancelled }
            let nonce = randomNonce()
            let packet = ScreenLightProtocol.makeRequest(now: Date(), nonce: nonce)
            for sender in senders {
                if shouldStop() { return .cancelled }
                if exchange(packet: packet, nonce: nonce, from: sender, to: targets) {
                    return .acknowledged
                }
            }
            if attempt < attempts {
                Thread.sleep(forTimeInterval: ScreenLightProtocol.attemptGap)
            }
        }
        return nil
    }

    private static func randomNonce() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: UInt8.min...UInt8.max)
        }
        return Data(bytes)
    }

    private static func resolveIPv4(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &info) == 0, let first = info else { return [] }
        defer { freeaddrinfo(first) }
        var found: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let pointer = cursor {
            if let addr = pointer.pointee.ai_addr,
               addr.pointee.sa_family == sa_family_t(AF_INET),
               let text = ipv4String(addr) {
                found.append(text)
            }
            cursor = pointer.pointee.ai_next
        }
        return found
    }

    /// Sends one packet to every target, then waits once. Broadcast uses the
    /// same LAN interface as wake-on-LAN so a VPN default route is not required.
    private static func exchange(packet: Data, nonce: Data, from sender: LANInterface, to targets: [String]) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        var timeout = timeval(tv_sec: Int(ScreenLightProtocol.ackWait), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let ifindex = if_nametoindex(sender.name)
        if ifindex != 0 {
            var idx = ifindex
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout.size(ofValue: idx)))
        }

        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = 0
        guard inetPton(sender.address, into: &local.sin_addr) else { return false }
        let bound = withUnsafePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return false }

        var sentAny = false
        for host in targets {
            var dest = sockaddr_in()
            dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dest.sin_family = sa_family_t(AF_INET)
            dest.sin_port = ScreenLightProtocol.port.bigEndian
            guard inetPton(host, into: &dest.sin_addr) else { continue }
            let sent = packet.withUnsafeBytes { buffer in
                withUnsafePointer(to: &dest) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, buffer.baseAddress, buffer.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if sent == packet.count { sentAny = true }
        }
        guard sentAny else { return false }

        var buffer = [UInt8](repeating: 0, count: 128)
        let received = recv(fd, &buffer, buffer.count, 0)
        guard received == ScreenLightProtocol.messageLength else { return false }
        let reply = Data(buffer.prefix(Int(received)))
        guard let message = ScreenLightProtocol.verify(reply, now: Date(), kind: ScreenLightProtocol.ackKind) else {
            return false
        }
        return message.nonce == nonce
    }

    private static func inetPton(_ text: String, into address: UnsafeMutablePointer<in_addr>) -> Bool {
        text.withCString { inet_pton(AF_INET, $0, address) == 1 }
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

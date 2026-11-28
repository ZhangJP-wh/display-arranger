import CryptoKit
import Foundation

/// Shared request the Air app sends so the Mini helper can light the local display.
/// A built-in check rejects stray LAN packets. This is not a password the user types,
/// and nothing in this type prints the key material.
enum ScreenLightProtocol {
    static let port: UInt16 = 53531
    static let timestampWindow: TimeInterval = 90
    /// Several bursts, each covering unicast and LAN broadcast, then one ack wait.
    static let clientAttempts = 5
    static let attemptGap: TimeInterval = 0.2
    static let ackWait: TimeInterval = 1.0
    static let messageLength = 64
    static let requestKind: UInt8 = 1
    static let ackKind: UInt8 = 2

    private static let magic = Data("DAL1".utf8)

    struct Message: Equatable {
        var kind: UInt8
        var timestamp: Int64
        var nonce: Data
    }

    static func makeRequest(now: Date, nonce: Data) -> Data {
        seal(kind: requestKind, timestamp: Int64(now.timeIntervalSince1970), nonce: nonce)
    }

    static func makeAck(nonce: Data, now: Date) -> Data {
        seal(kind: ackKind, timestamp: Int64(now.timeIntervalSince1970), nonce: nonce)
    }

    static func verify(_ data: Data, now: Date, kind: UInt8) -> Message? {
        guard rejection(of: data, now: now, expectedKind: kind) == nil else { return nil }
        let timestamp = readBigEndianInt64(data, at: 8)
        let nonce = data.subdata(in: 16..<32)
        return Message(kind: kind, timestamp: timestamp, nonce: nonce)
    }

    /// Why a packet was ignored. The text never includes key material.
    static func rejection(of data: Data, now: Date, expectedKind: UInt8) -> ScreenLightRejection? {
        if data.count != messageLength { return .truncated }
        if data.prefix(4) != magic { return .badMagic }
        if data[4] != expectedKind { return .wrongKind }
        let timestamp = readBigEndianInt64(data, at: 8)
        let skew = abs(TimeInterval(timestamp) - now.timeIntervalSince1970)
        if skew > timestampWindow { return .expiredTimestamp }
        let provided = data.subdata(in: 32..<64)
        let expected = hmac(over: data.prefix(32))
        if !constantTimeEqual(provided, expected) { return .checkMismatch }
        return nil
    }

    /// Unicast first, then the LAN broadcast, then any extra resolved addresses.
    static func targetOrder(fallback: String, resolved: [String]) -> [String] {
        destinations(fallback: fallback, resolved: resolved, broadcasts: [])
    }

    static func destinations(fallback: String, resolved: [String], broadcasts: [String]) -> [String] {
        var ordered: [String] = []
        func append(_ value: String) {
            guard !value.isEmpty, value != "0.0.0.0", !ordered.contains(value) else { return }
            ordered.append(value)
        }
        append(fallback)
        for value in broadcasts { append(value) }
        for value in resolved { append(value) }
        return ordered
    }

    private static func seal(kind: UInt8, timestamp: Int64, nonce: Data) -> Data {
        var body = Data()
        body.append(contentsOf: magic)
        body.append(kind)
        body.append(contentsOf: [0, 0, 0])
        body.appendBigEndian(timestamp)
        let nonceBytes = Data(nonce.prefix(16))
        body.append(contentsOf: nonceBytes)
        if nonceBytes.count < 16 {
            body.append(Data(repeating: 0, count: 16 - nonceBytes.count))
        }
        precondition(body.count == 32)
        body.append(hmac(over: body))
        return body
    }

    private static func hmac(over body: Data) -> Data {
        let key = SymmetricKey(data: ScreenLightSecret.material)
        let code = HMAC<SHA256>.authenticationCode(for: body, using: key)
        return Data(code)
    }

    private static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (left, right) in zip(lhs, rhs) {
            diff |= left ^ right
        }
        return diff == 0
    }

    private static func readBigEndianInt64(_ data: Data, at offset: Int) -> Int64 {
        var value: UInt64 = 0
        for index in 0..<8 {
            value = (value << 8) | UInt64(data[offset + index])
        }
        return Int64(bitPattern: value)
    }
}

enum ScreenLightResult: Equatable {
    case acknowledged
    case noResponse
    case noRoute
    case cancelled
}

enum ScreenLightRejection: Equatable {
    case truncated
    case badMagic
    case wrongKind
    case expiredTimestamp
    case checkMismatch

    /// Shown in the helper log. Must not include key material.
    var logLine: String {
        switch self {
        case .truncated: return "丢掉一个点亮请求：长度不对。"
        case .badMagic: return "丢掉一个点亮请求：开头对不上。"
        case .wrongKind: return "丢掉一个点亮请求：类型不对。"
        case .expiredTimestamp: return "丢掉一个点亮请求：时间对不上。"
        case .checkMismatch: return "丢掉一个点亮请求：校验没通过。"
        }
    }
}

enum LightFeedback {
    static let inProgress = "正在点亮屏幕。"
    static let succeeded = "屏幕已点亮。"
    static let failed = "没有点亮成功。"
}

/// One in-flight light is enough. A click that arrives while it runs joins it
/// instead of starting another, and a success just now can be reused.
struct ScreenLightFlight {
    static let reuseInterval: TimeInterval = 2

    enum Action: Equatable {
        case start
        case alreadyRunning
        case recentSuccess
    }

    private(set) var inFlight = false
    private var lastSuccess: Date?

    mutating func onRequest(now: Date) -> Action {
        if inFlight { return .alreadyRunning }
        if let lastSuccess, now.timeIntervalSince(lastSuccess) < Self.reuseInterval {
            return .recentSuccess
        }
        inFlight = true
        return .start
    }

    mutating func onFinish(_ result: ScreenLightResult, now: Date) {
        inFlight = false
        if result == .acknowledged {
            lastSuccess = now
        }
    }
}

/// Avoid lighting the panel again if several requests arrive together.
enum ScreenLightGate {
    static let minimumInterval: TimeInterval = 3

    static func shouldActivate(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= minimumInterval
    }
}

enum ScreenLightSecret {
    /// 32 bytes shared by the Air app and the Mini helper. Do not write this into logs.
    static let material = Data([
        0xA4, 0x17, 0xC3, 0x8E, 0x52, 0x0B, 0xD9, 0x61,
        0xF0, 0x2C, 0x7A, 0x95, 0x3E, 0xB8, 0x14, 0x6D,
        0x88, 0xE1, 0x47, 0x0F, 0xC6, 0x5A, 0x93, 0x2B,
        0x71, 0xDE, 0x08, 0x4C, 0xB5, 0x36, 0x9A, 0xF2
    ])
}

private extension Data {
    mutating func appendBigEndian(_ value: Int64) {
        var remaining = value.bigEndian
        // Data.withUnsafeBytes hides the global inside this extension.
        Swift.withUnsafeBytes(of: &remaining) { buffer in
            append(contentsOf: buffer)
        }
    }
}

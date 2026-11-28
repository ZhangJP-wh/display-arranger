import CryptoKit
import Foundation

/// Shared request the Air app sends so the Mini helper can light the local display.
/// A built-in check rejects stray LAN packets. This is not a password the user types,
/// and nothing in this type prints the key material.
enum ScreenLightProtocol {
    static let port: UInt16 = 53531
    static let timestampWindow: TimeInterval = 90
    static let clientAttempts = 3
    static let attemptGap: TimeInterval = 0.35
    static let ackWait: TimeInterval = 0.6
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
        guard data.count == messageLength else { return nil }
        guard data.prefix(4) == magic else { return nil }
        guard data[4] == kind else { return nil }
        let timestamp = readBigEndianInt64(data, at: 8)
        let skew = abs(TimeInterval(timestamp) - now.timeIntervalSince1970)
        guard skew <= timestampWindow else { return nil }
        let nonce = data.subdata(in: 16..<32)
        let provided = data.subdata(in: 32..<64)
        let expected = hmac(over: data.prefix(32))
        guard constantTimeEqual(provided, expected) else { return nil }
        return Message(kind: kind, timestamp: timestamp, nonce: nonce)
    }

    /// Numeric address first, then any extra resolved addresses, without duplicates.
    static func targetOrder(fallback: String, resolved: [String]) -> [String] {
        var ordered: [String] = []
        func append(_ value: String) {
            guard !value.isEmpty, !ordered.contains(value) else { return }
            ordered.append(value)
        }
        append(fallback)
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

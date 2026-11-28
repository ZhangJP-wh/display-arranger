import XCTest

final class ScreenLightProtocolTests: XCTestCase {
    func testRequestRoundTripAndFixedLength() {
        let now = Date(timeIntervalSince1970: 1_763_000_000)
        let nonce = Data(repeating: 0x11, count: 16)
        let packet = ScreenLightProtocol.makeRequest(now: now, nonce: nonce)
        XCTAssertEqual(packet.count, ScreenLightProtocol.messageLength)
        XCTAssertEqual(packet.prefix(4), Data("DAL1".utf8))
        XCTAssertEqual(packet[4], ScreenLightProtocol.requestKind)
        let message = ScreenLightProtocol.verify(packet, now: now, kind: ScreenLightProtocol.requestKind)
        XCTAssertEqual(message?.nonce, nonce)
        XCTAssertEqual(message?.kind, ScreenLightProtocol.requestKind)
    }

    func testAckUsesSameNonceAndRejectsRequestKind() {
        let now = Date(timeIntervalSince1970: 1_763_000_100)
        let nonce = Data(repeating: 0x22, count: 16)
        let ack = ScreenLightProtocol.makeAck(nonce: nonce, now: now)
        XCTAssertEqual(ack.count, 64)
        XCTAssertEqual(ScreenLightProtocol.verify(ack, now: now, kind: ScreenLightProtocol.ackKind)?.nonce, nonce)
        XCTAssertNil(ScreenLightProtocol.verify(ack, now: now, kind: ScreenLightProtocol.requestKind))
    }

    func testRejectsTamperedCheckAndStaleTimestamp() {
        let now = Date(timeIntervalSince1970: 1_763_000_200)
        let nonce = Data(repeating: 0x33, count: 16)
        var packet = ScreenLightProtocol.makeRequest(now: now, nonce: nonce)
        packet[40] ^= 0x01
        XCTAssertNil(ScreenLightProtocol.verify(packet, now: now, kind: ScreenLightProtocol.requestKind))

        let stale = ScreenLightProtocol.makeRequest(now: now.addingTimeInterval(-120), nonce: nonce)
        XCTAssertNil(ScreenLightProtocol.verify(stale, now: now, kind: ScreenLightProtocol.requestKind))
        let future = ScreenLightProtocol.makeRequest(now: now.addingTimeInterval(120), nonce: nonce)
        XCTAssertNil(ScreenLightProtocol.verify(future, now: now, kind: ScreenLightProtocol.requestKind))
        let fresh = ScreenLightProtocol.makeRequest(now: now.addingTimeInterval(10), nonce: nonce)
        XCTAssertNotNil(ScreenLightProtocol.verify(fresh, now: now, kind: ScreenLightProtocol.requestKind))
    }

    func testRetryBudgetAndTargetOrder() {
        XCTAssertEqual(ScreenLightProtocol.clientAttempts, 3)
        XCTAssertGreaterThan(ScreenLightProtocol.attemptGap, 0)
        XCTAssertLessThan(ScreenLightProtocol.attemptGap, 1)
        XCTAssertEqual(ScreenLightProtocol.port, 53531)
        XCTAssertEqual(
            ScreenLightProtocol.targetOrder(fallback: "192.168.1.125", resolved: [
                "192.168.1.125",
                "192.168.1.200"
            ]),
            ["192.168.1.125", "192.168.1.200"]
        )
        XCTAssertEqual(
            ScreenLightProtocol.targetOrder(fallback: "192.168.1.125", resolved: []),
            ["192.168.1.125"]
        )
    }

    func testLightGateAllowsALaterRequest() {
        let now = Date(timeIntervalSince1970: 50)
        XCTAssertTrue(ScreenLightGate.shouldActivate(last: nil, now: now))
        XCTAssertFalse(ScreenLightGate.shouldActivate(last: now, now: now.addingTimeInterval(2)))
        XCTAssertTrue(ScreenLightGate.shouldActivate(last: now, now: now.addingTimeInterval(3)))
    }
}

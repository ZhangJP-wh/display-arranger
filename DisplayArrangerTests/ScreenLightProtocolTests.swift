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
        XCTAssertEqual(ScreenLightProtocol.clientAttempts, 5)
        XCTAssertGreaterThanOrEqual(ScreenLightProtocol.ackWait, 1)
        XCTAssertGreaterThan(ScreenLightProtocol.attemptGap, 0)
        XCTAssertLessThan(ScreenLightProtocol.attemptGap, 1)
        XCTAssertEqual(ScreenLightProtocol.port, 53531)
        XCTAssertEqual(
            ScreenLightProtocol.destinations(
                fallback: "192.168.1.125",
                resolved: ["192.168.1.125", "10.0.0.2"],
                broadcasts: ["192.168.1.255", "192.168.1.255", "0.0.0.0"]
            ),
            ["192.168.1.125", "192.168.1.255", "10.0.0.2"]
        )
        XCTAssertEqual(
            ScreenLightProtocol.targetOrder(fallback: "192.168.1.125", resolved: []),
            ["192.168.1.125"]
        )
    }

    func testRepeatedClicksDoNotStartAnotherRequest() {
        var flight = ScreenLightFlight()
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(flight.onRequest(now: now), .start)
        XCTAssertEqual(flight.onRequest(now: now.addingTimeInterval(0.2)), .alreadyRunning)
        flight.onFinish(.acknowledged, now: now.addingTimeInterval(0.4))
        XCTAssertEqual(flight.onRequest(now: now.addingTimeInterval(0.5)), .recentSuccess)
        XCTAssertEqual(flight.onRequest(now: now.addingTimeInterval(3)), .start)
    }

    func testFailedLightDoesNotStick() {
        var flight = ScreenLightFlight()
        let now = Date(timeIntervalSince1970: 2_000)
        XCTAssertEqual(flight.onRequest(now: now), .start)
        flight.onFinish(.noResponse, now: now)
        XCTAssertEqual(flight.onRequest(now: now.addingTimeInterval(0.1)), .start)
    }

    func testMenuStatusAfterLighting() {
        XCTAssertEqual(LightFeedback.inProgress, "正在点亮屏幕。")
        XCTAssertEqual(LightFeedback.succeeded, "屏幕已点亮。")
        XCTAssertEqual(LightFeedback.failed, "没有点亮成功。")
        XCTAssertTrue(LightFeedback.inProgress.contains("正在点亮"))
        XCTAssertFalse(LightFeedback.succeeded.contains("正在"))
        XCTAssertFalse(LightFeedback.failed.contains("正在"))
    }

    func testRejectionReasonsDoNotMentionKeyMaterial() {
        let now = Date(timeIntervalSince1970: 1_763_000_300)
        let nonce = Data(repeating: 0x44, count: 16)
        XCTAssertEqual(ScreenLightProtocol.rejection(of: Data([0x00]), now: now, expectedKind: 1), .truncated)
        var badMagic = ScreenLightProtocol.makeRequest(now: now, nonce: nonce)
        badMagic[0] = 0x00
        XCTAssertEqual(ScreenLightProtocol.rejection(of: badMagic, now: now, expectedKind: 1), .badMagic)
        let ack = ScreenLightProtocol.makeAck(nonce: nonce, now: now)
        XCTAssertEqual(ScreenLightProtocol.rejection(of: ack, now: now, expectedKind: 1), .wrongKind)
        let stale = ScreenLightProtocol.makeRequest(now: now.addingTimeInterval(-120), nonce: nonce)
        XCTAssertEqual(ScreenLightProtocol.rejection(of: stale, now: now, expectedKind: 1), .expiredTimestamp)
        var tampered = ScreenLightProtocol.makeRequest(now: now, nonce: nonce)
        tampered[40] ^= 0x01
        XCTAssertEqual(ScreenLightProtocol.rejection(of: tampered, now: now, expectedKind: 1), .checkMismatch)
        XCTAssertNil(ScreenLightProtocol.rejection(of: ScreenLightProtocol.makeRequest(now: now, nonce: nonce), now: now, expectedKind: 1))
        for reason in [ScreenLightRejection.truncated, .badMagic, .wrongKind, .expiredTimestamp, .checkMismatch] {
            XCTAssertFalse(reason.logLine.contains("0x"))
            XCTAssertFalse(reason.logLine.isEmpty)
        }
    }

    func testLightGateAllowsALaterRequest() {
        let now = Date(timeIntervalSince1970: 50)
        XCTAssertTrue(ScreenLightGate.shouldActivate(last: nil, now: now))
        XCTAssertFalse(ScreenLightGate.shouldActivate(last: now, now: now.addingTimeInterval(2)))
        XCTAssertTrue(ScreenLightGate.shouldActivate(last: now, now: now.addingTimeInterval(3)))
    }
}

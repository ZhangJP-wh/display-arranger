import XCTest

final class WakeOnLanTests: XCTestCase {
    func testMagicPacketBytes() {
        let mac = MagicPacket.parseMAC("ba:db:4a:c2:5b:af")
        XCTAssertEqual(mac, [0xba, 0xdb, 0x4a, 0xc2, 0x5b, 0xaf])
        let packet = MagicPacket.bytes(for: mac!)
        XCTAssertEqual(packet.count, 102)
        XCTAssertEqual(Array(packet.prefix(6)), Array(repeating: UInt8(0xFF), count: 6))
        for index in 0..<16 {
            let start = 6 + index * 6
            XCTAssertEqual(Array(packet[start..<(start + 6)]), mac)
        }
    }

    func testMACParsingAcceptsColonAndHyphen() {
        let colon = MagicPacket.parseMAC("5c:1b:f4:9b:90:e9")
        let hyphen = MagicPacket.parseMAC("5C-1B-F4-9B-90-E9")
        XCTAssertEqual(colon, [0x5c, 0x1b, 0xf4, 0x9b, 0x90, 0xe9])
        XCTAssertEqual(colon, hyphen)
        XCTAssertEqual(
            MagicPacket.parseMAC("5c:1b:f4:9b:0a:20"),
            [0x5c, 0x1b, 0xf4, 0x9b, 0x0a, 0x20]
        )
    }

    func testMACParsingRejectsInvalid() {
        XCTAssertNil(MagicPacket.parseMAC(""))
        XCTAssertNil(MagicPacket.parseMAC("ba:db:4a:c2:5b"))
        XCTAssertNil(MagicPacket.parseMAC("ba:db:4a:c2:5b:af:00"))
        XCTAssertNil(MagicPacket.parseMAC("ba:db:4a:c2:5b:zz"))
        XCTAssertNil(MagicPacket.parseMAC("ba:db:4a:c2:5b:a"))
        XCTAssertNil(MagicPacket.parseMAC("not-a-mac-address"))
        XCTAssertEqual(MagicPacket.bytes(for: [0x01, 0x02]), [])
    }

    func testWakeTargetListsAllKnownMACs() {
        XCTAssertEqual(WakeTarget.hostname, "PingMac-mini.local")
        XCTAssertEqual(WakeTarget.fallbackIPv4, "192.168.1.125")
        XCTAssertEqual(WakeTarget.macStrings, [
            "ba:db:4a:c2:5b:af",
            "5c:1b:f4:9b:90:e9",
            "5c:1b:f4:9b:0a:20"
        ])
        XCTAssertEqual(WakeTarget.macStrings.compactMap(MagicPacket.parseMAC).count, 3)
    }

    func testLANInterfaceSelectionExcludesVPNAndLinkLocal() {
        let candidates = [
            LANInterface(name: "en0", address: "192.168.1.90", broadcast: "192.168.1.255"),
            LANInterface(name: "en0", address: "169.254.10.20", broadcast: "169.254.255.255"),
            LANInterface(name: "utun4", address: "198.18.0.2", broadcast: "198.18.255.255"),
            LANInterface(name: "utun3", address: "100.64.1.2", broadcast: "100.127.255.255"),
            LANInterface(name: "en1", address: "100.80.1.1", broadcast: "100.80.255.255"),
            LANInterface(name: "en2", address: "198.19.1.8", broadcast: "198.19.255.255"),
            LANInterface(name: "lo0", address: "127.0.0.1", broadcast: "127.255.255.255"),
            LANInterface(name: "awdl0", address: "192.168.1.40", broadcast: "192.168.1.255")
        ]
        let selected = LANInterfacePolicy.selectSenders(from: candidates)
        XCTAssertEqual(selected, [
            LANInterface(name: "en0", address: "192.168.1.90", broadcast: "192.168.1.255")
        ])
    }

    func testLANInterfaceSelectionKeepsHomeLAN() {
        let home = LANInterface(name: "en0", address: "192.168.1.90", broadcast: "192.168.1.255")
        let office = LANInterface(name: "en1", address: "10.0.0.15", broadcast: "10.0.0.255")
        let campus = LANInterface(name: "en2", address: "172.16.4.8", broadcast: "172.16.4.255")
        XCTAssertEqual(
            LANInterfacePolicy.selectSenders(from: [home, office, campus]),
            [home, office, campus]
        )
        XCTAssertFalse(LANInterfacePolicy.shouldSend(from: LANInterface(
            name: "utun0",
            address: "192.168.1.90",
            broadcast: "192.168.1.255"
        )))
    }

    func testIPv4RangeEdgesForExcludedNetworks() {
        XCTAssertFalse(IPv4Address.isCGNAT("100.63.255.255"))
        XCTAssertTrue(IPv4Address.isCGNAT("100.64.0.0"))
        XCTAssertTrue(IPv4Address.isCGNAT("100.127.255.255"))
        XCTAssertFalse(IPv4Address.isCGNAT("100.128.0.0"))

        XCTAssertFalse(IPv4Address.isBenchmarkRange("198.17.255.255"))
        XCTAssertTrue(IPv4Address.isBenchmarkRange("198.18.0.0"))
        XCTAssertTrue(IPv4Address.isBenchmarkRange("198.19.255.255"))
        XCTAssertFalse(IPv4Address.isBenchmarkRange("198.20.0.0"))

        XCTAssertTrue(IPv4Address.isLinkLocal("169.254.0.1"))
        XCTAssertFalse(IPv4Address.isLinkLocal("192.168.1.90"))
        XCTAssertEqual(IPv4Address.broadcast(address: "192.168.1.90", netmask: "255.255.255.0"), "192.168.1.255")
        XCTAssertEqual(IPv4Address.parse("192.168.1.90"), 0xC0A8015A)
        XCTAssertNil(IPv4Address.parse("192.168.1"))
        XCTAssertNil(IPv4Address.parse("192.168.1.256"))
    }
}

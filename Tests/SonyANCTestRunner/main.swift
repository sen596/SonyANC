import Foundation
import SonyMDRProtocol
import SonyANCCore

// MARK: - Lightweight Zero-Dependency Test Runner

final class TestSuite {
    private var passed = 0
    private var failed = 0
    private let startTime = Date()

    func assert(_ condition: @autoclosure () -> Bool, _ message: String = "Assertion failed", file: String = #file, line: Int = #line) {
        if !condition() {
            print("  ❌ Assertion Failed: \(message) [\(URL(fileURLWithPath: file).lastPathComponent):\(line)]")
            failed += 1
        }
    }

    func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: String = #file, line: Int = #line) {
        if actual != expected {
            let prefix = message.isEmpty ? "" : "\(message) — "
            print("  ❌ Assertion Failed: \(prefix)expected \(expected), got \(actual) [\(URL(fileURLWithPath: file).lastPathComponent):\(line)]")
            failed += 1
        }
    }

    func runTest(name: String, block: () -> Void) {
        let t0 = Date()
        let initialFailed = failed
        block()
        let dt = Date().timeIntervalSince(t0)
        let delta = failed - initialFailed
        if delta == 0 {
            passed += 1
            print("  ✔ \(name) passed (\(String(format: "%.3f", dt))s)")
        } else {
            print("  ✖ \(name) FAILED (\(delta) assertion failure(s))")
        }
    }

    func summary() -> Bool {
        let totalTime = Date().timeIntervalSince(startTime)
        print("\n" + String(repeating: "=", count: 56))
        print("Test Results: \(passed) passed, \(failed) failed in \(String(format: "%.3f", totalTime))s")
        print(String(repeating: "=", count: 56))
        return failed == 0
    }
}

final class MockMediaController: MediaPlaybackControlling {
    private(set) var pauseCount = 0
    private(set) var playCount = 0

    func pause() {
        pauseCount += 1
    }

    func play() {
        playCount += 1
    }
}

func waitUntil(timeout: TimeInterval = 1.0, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return true
        }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return condition()
}

func pumpMainRunLoop(for duration: TimeInterval = 0.05) {
    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(duration))
}

func connectAndDrain(_ controller: SonyHeadphonesController, _ transport: MockBluetoothTransport) -> Bool {
    let expectedInitialCount = SonyCommandBuilder.initialQueries(protocolVersion: transport.protocolVersion).count
        + (transport.protocolVersion == .v1 ? 1 : 0)
    var done = false
    controller.connect { ok in done = ok }
    let ok = waitUntil(timeout: 3.0) {
        done && controller.connectionStatus == .connected && transport.sentPackets.count >= expectedInitialCount
    }
    pumpMainRunLoop(for: 0.02)
    for pkt in transport.sentPackets {
        var buf = pkt
        for msg in SonyPacketFraming.extractFramedMessages(from: &buf) {
            transport.simulateIncoming(bytes: SonyPacketFraming.packageAck(forReceivedSeq: msg.seqNumber))
        }
    }
    pumpMainRunLoop(for: 0.02)
    transport.clearSentPackets()
    return ok
}

func makeTestController() -> (SonyHeadphonesController, MockBluetoothTransport, MockMediaController, UserDefaults, String) {
    let suiteName = "com.sonyanc.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    let transport = MockBluetoothTransport()
    let media = MockMediaController()
    let controller = SonyHeadphonesController(
        transport: transport,
        mediaController: media,
        userDefaults: defaults,
        startWatchdog: false
    )
    return (controller, transport, media, defaults, suiteName)
}

// MARK: - Test Execution

let suite = TestSuite()
print("\n=== SonyANC Automated Protocol & Domain Test Suite ===")

// 1. Sony MDR Byte Escaping & Malformed Rejection
suite.runTest(name: "Sony MDR Byte Escaping & Strict Unescaping") {
    let raw: [UInt8] = [0x01, 0x3c, 0x02, 0x3d, 0x03, 0x3e, 0x04]
    let escaped = SonyPacketFraming.escape(raw)
    suite.assertEqual(
        escaped,
        [0x01, 0x3d, 0x2c, 0x02, 0x3d, 0x2d, 0x03, 0x3d, 0x2e, 0x04],
        "Control bytes 0x3c/0x3d/0x3e must map to 0x3d + 0x2c/0x2d/0x2e"
    )
    suite.assert(!escaped.contains(0x3e), "Escaped stream must not contain raw start byte 0x3e")
    suite.assert(!escaped.contains(0x3c), "Escaped stream must not contain raw end byte 0x3c")
    suite.assertEqual(SonyPacketFraming.tryUnescape(escaped), raw, "Strict unescape must roundtrip")

    // Trailing lone 0x3d and invalid escape code must return nil
    suite.assert(SonyPacketFraming.tryUnescape([0x01, 0x3d]) == nil, "Trailing escape sentry must return nil")
    suite.assert(SonyPacketFraming.tryUnescape([0x01, 0x3d, 0x99]) == nil, "Unknown escape code must return nil")
}

// 2. Checksum Calculation Including 8-Bit Overflow
suite.runTest(name: "Table 1 Checksum Verification & Overflow") {
    let testData: [UInt8] = [0x0c, 0x01, 0x00, 0x00, 0x00, 0x02, 0x10, 0x00]
    suite.assertEqual(SonyPacketFraming.checksum(testData), 0x1f)

    let overflowData: [UInt8] = [0xff, 0x05]
    suite.assertEqual(SonyPacketFraming.checksum(overflowData), 0x04, "Checksum must wrap mod 256")
}

// 3. Full Wire Packet Roundtrip Including Control-Byte Payloads & Control-Byte Checksums
suite.runTest(name: "Wire-Packet Roundtrip with Escaped Payloads & Checksums") {
    let payload: [UInt8] = [0x68, 0x3e, 0x3c, 0x3d, 0x02, 0x01, 0x00, 0x14]
    let packet = SonyPacketFraming.package(payload: payload, dataType: 12, seq: 1)
    suite.assertEqual(packet.first, SonyPacketFraming.startByte)
    suite.assertEqual(packet.last, SonyPacketFraming.endByte)

    var buffer = packet
    let extracted = SonyPacketFraming.extractFramedMessages(from: &buffer)
    suite.assertEqual(extracted.count, 1)
    suite.assertEqual(extracted.first?.dataType, 12)
    suite.assertEqual(extracted.first?.seqNumber, 1)
    suite.assertEqual(extracted.first?.payload, payload)
    suite.assert(buffer.isEmpty)

    // Craft payload whose unescaped header+payload checksum equals 0x3c, 0x3d, or 0x3e
    for targetChecksum: UInt8 in [0x3c, 0x3d, 0x3e] {
        // Header sum: dataType(12) + seq(0) + size(1 -> 0,0,0,1) = 13 (0x0d)
        let neededByte = targetChecksum &- 0x0d
        let pkt = SonyPacketFraming.package(payload: [neededByte], dataType: 12, seq: 0)
        // Only outer delimiters should be 0x3e and 0x3c
        let inner = Array(pkt.dropFirst().dropLast())
        suite.assert(!inner.contains(0x3e) && !inner.contains(0x3c), "Escaped checksum \(targetChecksum) must not leak delimiters")
        var buf = pkt
        let msgs = SonyPacketFraming.extractPayloads(from: &buf)
        suite.assertEqual(msgs, [[neededByte]])
    }
}

// 4. Fragmented RFCOMM Stream Reassembly (Single-Byte & Mid-Packet Splits)
suite.runTest(name: "Fragmented RFCOMM Stream Reassembly") {
    let payload: [UInt8] = [0x11, 0x00, 0x55, 0x01]
    let packet = SonyPacketFraming.package(payload: payload, dataType: 12, seq: 1)

    var streamBuffer: [UInt8] = []
    for (idx, byte) in packet.enumerated() {
        streamBuffer.append(byte)
        let out = SonyPacketFraming.extractPayloads(from: &streamBuffer)
        if idx < packet.count - 1 {
            suite.assert(out.isEmpty, "Partial frame must not emit early")
        } else {
            suite.assertEqual(out, [payload])
            suite.assert(streamBuffer.isEmpty)
        }
    }
}

// 5. Regression: Corrupt Truncated 0x3e Preamble Resyncs to Subsequent Valid Frame
suite.runTest(name: "Corrupt Preamble Resyncs to Valid Frame") {
    let validPayload: [UInt8] = [0x11, 0x00, 0x4b, 0x00]
    let validPacket = SonyPacketFraming.package(payload: validPayload, dataType: 12, seq: 0)

    var streamBuffer: [UInt8] = [0x99, 0x3e, 0x01, 0x02, 0x03] // Truncated unclosed frame
    streamBuffer.append(contentsOf: validPacket)

    let extracted = SonyPacketFraming.extractPayloads(from: &streamBuffer)
    suite.assertEqual(extracted, [validPayload], "Resync must recover valid packet after truncated 0x3e")
    suite.assert(streamBuffer.isEmpty, "All bytes through valid frame end must be consumed")
}

// 6. Regression: Complete Frame + Long Incomplete Frame Must Not Double-Slice
suite.runTest(name: "Complete Frame Followed by Incomplete Trailing Frame") {
    let p1: [UInt8] = [0x11, 0x00, 0x50, 0x00]
    let p2: [UInt8] = [0x67, 0x02, 0x11, 0x02, 0x00, 0x01, 0x00, 0x0f]
    let f1 = SonyPacketFraming.package(payload: p1, dataType: 12, seq: 0)
    let f2 = SonyPacketFraming.package(payload: p2, dataType: 12, seq: 1)

    // Ensure incomplete tail of f2 is longer than f1's end index
    let splitPoint = f2.count - 2
    var streamBuffer = f1 + Array(f2[0..<splitPoint])

    let batch1 = SonyPacketFraming.extractPayloads(from: &streamBuffer)
    suite.assertEqual(batch1, [p1], "First frame must be extracted")
    suite.assertEqual(streamBuffer, Array(f2[0..<splitPoint]), "Remaining incomplete frame must remain intact")

    streamBuffer.append(contentsOf: f2[splitPoint...])
    let batch2 = SonyPacketFraming.extractPayloads(from: &streamBuffer)
    suite.assertEqual(batch2, [p2], "Trailing frame must complete cleanly when remaining bytes arrive")
    suite.assert(streamBuffer.isEmpty)
}

// 7. Regression: Empty & 1-Byte Payloads Never Crash Any Parser
suite.runTest(name: "Empty & Short Payloads Never Crash Parsers") {
    for sample: [UInt8] in [[], [0x05], [0x11], [0x57], [0x67], [0x83], [0xa5], [0xd7], [0xe7], [0xf7], [0x33]] {
        suite.assert(SonyPayloadParser.parseBattery(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseNCASM(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseEqualizer(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parsePlaybackAction(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseSpeakToChat(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseAutoPowerOff(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseWearDetection(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseTouchSensor(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseMultipoint(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseConnectionQuality(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseAudioCodec(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseDSEE(payload: sample, protocolVersion: .v1) == nil)
        suite.assert(SonyPayloadParser.parseDSEE(payload: sample, protocolVersion: .v2) == nil)
        suite.assert(SonyPayloadParser.parseOptimizerStatus(payload: sample) == nil)
        suite.assert(SonyPayloadParser.parseDeviceInfo(payload: sample) == nil)
    }
}

// 8. NCASM V1 & V2 Parsing
suite.runTest(name: "NCASM V1 & V2 Telemetry Parsing") {
    let ancV1 = SonyPayloadParser.parseNCASM(payload: [0x67, 0x02, 0x01, 0x02, 0x02, 0x01, 0x00, 0x00])
    suite.assertEqual(ancV1?.mode, .anc)
    suite.assert(ancV1?.ambientVolume == nil)
    suite.assertEqual(ancV1?.isAdjusting, false)

    let asmV1 = SonyPayloadParser.parseNCASM(payload: [0x69, 0x02, 0x10, 0x02, 0x00, 0x01, 0x01, 0x14])
    suite.assertEqual(asmV1?.mode, .ambient)
    suite.assertEqual(asmV1?.ambientVolume, 20)
    suite.assertEqual(asmV1?.voiceFocus, true)
    suite.assertEqual(asmV1?.isAdjusting, true)

    let offV1 = SonyPayloadParser.parseNCASM(payload: [0x67, 0x02, 0x00, 0x02, 0x00, 0x01, 0x00, 0x00])
    suite.assertEqual(offV1?.mode, .off)

    let ancV2 = SonyPayloadParser.parseNCASM(payload: [0x67, 0x17, 0x01, 0x01, 0x00, 0x00, 0x01])
    suite.assertEqual(ancV2?.mode, .anc)

    let asmV2 = SonyPayloadParser.parseNCASM(payload: [0x67, 0x17, 0x01, 0x01, 0x01, 0x01, 0x0f])
    suite.assertEqual(asmV2?.mode, .ambient)
    suite.assertEqual(asmV2?.ambientVolume, 15)
    suite.assertEqual(asmV2?.voiceFocus, true)
}

// 9. Battery V1 & V2 Parsing (Preserves Raw Percentage Fix & Ignores V2 Codec)
suite.runTest(name: "Battery V1/V2 Parsing & Codec Non-Collision") {
    let bat10 = SonyPayloadParser.parseBattery(payload: [0x11, 0x00, 0x0a, 0x00])
    suite.assertEqual(bat10?.level, 10, "0x0a must remain 10% (not 100%)")
    suite.assertEqual(bat10?.isCharging, false)

    let bat90 = SonyPayloadParser.parseBattery(payload: [0x11, 0x00, 0x5a, 0x01])
    suite.assertEqual(bat90?.level, 90)
    suite.assertEqual(bat90?.isCharging, true)

    let bat100 = SonyPayloadParser.parseBattery(payload: [0x23, 0x00, 0x64, 0x01])
    suite.assertEqual(bat100?.level, 100)
    suite.assertEqual(bat100?.isCharging, true)

    // V2 Codec reply [0x13, 0x02, 0x10] must NOT parse as battery
    suite.assert(SonyPayloadParser.parseBattery(payload: [0x13, 0x02, 0x10]) == nil)
}

// 10. Audio Codec V1 & V2 Parsing
suite.runTest(name: "Audio Codec V1 & V2 Parsing") {
    suite.assertEqual(SonyPayloadParser.parseAudioCodec(payload: [0x19, 0x00, 0x01]), .sbc)
    suite.assertEqual(SonyPayloadParser.parseAudioCodec(payload: [0x19, 0x00, 0x02]), .aac)
    suite.assertEqual(SonyPayloadParser.parseAudioCodec(payload: [0x1b, 0x00, 0x10]), .ldac)
    suite.assertEqual(SonyPayloadParser.parseAudioCodec(payload: [0x13, 0x02, 0x20]), .aptx)
    suite.assertEqual(SonyPayloadParser.parseAudioCodec(payload: [0x13, 0x02, 0x21]), .aptxHd)
}

// 11. Equalizer Parsing (`0x57` / `0x59` Full & 4-Byte Off)
suite.runTest(name: "Equalizer Parsing (Full & Preset-Only Off)") {
    let eqFull = SonyPayloadParser.parseEqualizer(payload: [0x57, 0x01, 0xa0, 0x06, 0x0e, 0x0a, 0x0b, 0x0c, 0x0e, 0x14])
    suite.assertEqual(eqFull?.presetId, 0xa0)
    suite.assertEqual(eqFull?.clearBass, 4)
    suite.assertEqual(eqFull?.bands, [0, 1, 2, 4, 10])

    let eqOffNotify = SonyPayloadParser.parseEqualizer(payload: [0x59, 0x01, 0x00, 0x00])
    suite.assertEqual(eqOffNotify?.presetId, 0x00)
    suite.assertEqual(eqOffNotify?.clearBass, 0)
    suite.assertEqual(eqOffNotify?.bands, [0, 0, 0, 0, 0])
}

// 12. Auto Power Off V1 & V2 Parsing and Encoding
suite.runTest(name: "Auto Power Off V1/V2 Mapping & Real Capture Verification") {
    // Real WH-1000XM4 capture: f7 04 01 10 00 -> When taken off
    suite.assertEqual(SonyPayloadParser.parseAutoPowerOff(payload: [0xf7, 0x04, 0x01, 0x10, 0x00]), .whenTakenOff)
    suite.assertEqual(SonyPayloadParser.parseAutoPowerOff(payload: [0xf7, 0x04, 0x01, 0x11, 0x00]), .off)
    suite.assertEqual(SonyPayloadParser.parseAutoPowerOff(payload: [0xf9, 0x04, 0x01, 0x00, 0x00]), .after5Min)
    suite.assertEqual(SonyPayloadParser.parseAutoPowerOff(payload: [0xf7, 0x04, 0x01, 0x01, 0x01]), .after30Min)
    suite.assertEqual(SonyPayloadParser.parseAutoPowerOff(payload: [0xf7, 0x04, 0x01, 0x02, 0x02]), .after1Hour)
    suite.assertEqual(SonyPayloadParser.parseAutoPowerOff(payload: [0xf7, 0x04, 0x01, 0x03, 0x03]), .after3Hours)

    for option in AutoPowerOffOption.allCases {
        let v1Cmd = SonyCommandBuilder.autoPowerOffSet(option: option, protocolVersion: .v1)
        suite.assertEqual(v1Cmd[3], option.activeElementId)
        suite.assertEqual(v1Cmd[4], option.selectTimeId)

        let v2Cmd = SonyCommandBuilder.autoPowerOffSet(option: option, protocolVersion: .v2)
        suite.assertEqual(v2Cmd[0], 0x28)
        let decodedV2 = SonyPayloadParser.parseAutoPowerOff(payload: [0x27, 0x05, v2Cmd[2], v2Cmd[3]])
        suite.assertEqual(decodedV2, option)
    }
}

// 13. Speak-to-Chat, Touch Sensor, Wear Detection, DSEE Non-Collision
suite.runTest(name: "System, Touch, Wear Detection & DSEE Non-Collision") {
    suite.assertEqual(SonyPayloadParser.parseSpeakToChat(payload: [0xf9, 0x05, 0x02, 0x00]), false)
    suite.assertEqual(SonyPayloadParser.parseSpeakToChat(payload: [0xf9, 0x05, 0x01, 0x01]), true)
    suite.assertEqual(SonyPayloadParser.parseSpeakToChat(payload: [0xf7, 0x0c, 0x00]), true)

    suite.assertEqual(SonyPayloadParser.parseTouchSensor(payload: [0xd7, 0xd1, 0x01, 0x01]), true)
    suite.assertEqual(SonyPayloadParser.parseTouchSensor(payload: [0xd9, 0xd1, 0x01, 0x00]), false)

    suite.assertEqual(SonyPayloadParser.parseWearDetection(payload: [0xf7, 0x03, 0x00, 0x01]), true)
    suite.assertEqual(SonyPayloadParser.parseWearDetection(payload: [0xf7, 0x03, 0x01, 0x00]), false, "payload[2]==0x01 must not override payload[3]==0x00")
    suite.assert(SonyPayloadParser.parseWearDetection(payload: [0xf7, 0x01, 0x00, 0x01]) == nil, "Unrelated subtype 0x01 must not parse as wear detection")

    // V1 Connection Quality [0xe7, 0x01, 0x00, 0x00] must NOT be misread as DSEE
    suite.assert(SonyPayloadParser.parseDSEE(payload: [0xe7, 0x01, 0x00, 0x00], protocolVersion: .v1) == nil)
    suite.assertEqual(SonyPayloadParser.parseDSEE(payload: [0xe7, 0x02, 0x00, 0x01], protocolVersion: .v1), true)
    suite.assertEqual(SonyPayloadParser.parseDSEE(payload: [0xe7, 0x01, 0x01], protocolVersion: .v2), true)
}

// 14. Multipoint, Connection Quality, Optimizer & Device Info
suite.runTest(name: "Multipoint, Connection Quality, Optimizer & Device Info") {
    suite.assertEqual(SonyPayloadParser.parseMultipoint(payload: [0xd7, 0xd2, 0x01, 0x01]), true)
    suite.assertEqual(SonyPayloadParser.parseMultipoint(payload: [0xd7, 0xd2, 0x00, 0x00]), true)
    suite.assertEqual(SonyPayloadParser.parseMultipoint(payload: [0xd7, 0xd2, 0x01, 0x00]), false)
    suite.assertEqual(SonyPayloadParser.parseMultipoint(payload: [0xd7, 0xd2, 0x01, 0x01]), true)
    // Table 2 0x37/0x39 0x01 is the paired-device list, not a multipoint boolean
    suite.assertEqual(SonyPayloadParser.parseMultipoint(payload: [0x37, 0x01, 0x01]), nil)

    // Synthetic Table 2 paired/connected device list (no real addresses or names)
    var deviceList: [UInt8] = [0x37, 0x01, 0x03]
    deviceList.append(contentsOf: Array("00:11:22:33:44:55".utf8) + [0x01, 0x0a] + Array("Test Phone".utf8))
    deviceList.append(contentsOf: Array("66:77:88:99:AA:BB".utf8) + [0x02, 0x08] + Array("Test Mac".utf8))
    deviceList.append(contentsOf: Array("CC:DD:EE:FF:00:11".utf8) + [0x00, 0x06] + Array("Old TV".utf8))
    deviceList.append(0x01)
    let parsedDevices = SonyPayloadParser.parseConnectedDevices(payload: deviceList)
    suite.assertEqual(parsedDevices?.count, 3)
    suite.assertEqual(parsedDevices?.filter(\.isConnected).map(\.name), ["Test Phone", "Test Mac"])

    suite.assertEqual(SonyPayloadParser.parseConnectionQuality(payload: [0xe7, 0x00, 0x00]), true)
    suite.assertEqual(SonyPayloadParser.parseConnectionQuality(payload: [0xe7, 0x01, 0x00, 0x01]), false)

    suite.assertEqual(SonyPayloadParser.parseOptimizerStatus(payload: [0x83, 0x01, 0x00, 0x00]), false)
    suite.assertEqual(SonyPayloadParser.parseOptimizerStatus(payload: [0x85, 0x01, 0x00, 0x10]), true)
    suite.assertEqual(SonyPayloadParser.parseOptimizerStatus(payload: [0x85, 0x01, 0x00, 0x11]), false)

    // DeviceInfo: [0x05, type, length, utf8...]
    let modelBytes: [UInt8] = [0x05, 0x01, 0x0a] + Array("WH-1000XM4".utf8)
    let fwBytes: [UInt8] = [0x05, 0x02, 0x05] + Array("2.5.0".utf8)
    suite.assertEqual(SonyPayloadParser.parseDeviceInfo(payload: modelBytes)?.modelName, "WH-1000XM4")
    suite.assertEqual(SonyPayloadParser.parseDeviceInfo(payload: fwBytes)?.firmwareVersion, "2.5.0")
}

// 15. SonyCommandBuilder V1 & V2 Commands
suite.runTest(name: "SonyCommandBuilder Payload Generation") {
    let v1Anc = SonyCommandBuilder.ncasmSet(mode: .anc, ambientVolume: 10, voiceFocus: false, isDragging: false, protocolVersion: .v1)
    suite.assertEqual(v1Anc, [0x68, 0x02, 0x11, 0x02, 0x02, 0x01, 0x00, 0x00])

    let v1Drag = SonyCommandBuilder.ncasmSet(mode: .ambient, ambientVolume: 15, voiceFocus: true, isDragging: true, protocolVersion: .v1)
    suite.assertEqual(v1Drag, [0x68, 0x02, 0x10, 0x02, 0x00, 0x01, 0x01, 15])

    let v2Asm = SonyCommandBuilder.ncasmSet(mode: .ambient, ambientVolume: 12, voiceFocus: true, isDragging: false, protocolVersion: .v2)
    suite.assertEqual(v2Asm, [0x68, 0x17, 0x01, 0x01, 0x01, 0x01, 12])

    // Short bands get padded and gains clamped to [-10, +10] -> [0, 20]
    let eqCmd = SonyCommandBuilder.equalizerSetCustom(bands: [15, -20], clearBass: 5, protocolVersion: .v1)
    suite.assertEqual(eqCmd, [0x58, 0x01, 0xa0, 0x06, 15, 20, 0, 10, 10, 10])
}

// 16. Controller Integration: Incoming DATA_MDR / DATA_MDR_NO2 ACK & Sequence Sync
suite.runTest(name: "Controller ACK Emission & Sequence Alternation") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))

    // Incoming DATA_MDR (seq=0) -> ACK must have seq=1
    let incomingMDR = SonyPacketFraming.package(payload: [0x11, 0x00, 0x46, 0x00], dataType: SonyDataType.dataMDR.rawValue, seq: 0)
    transport.simulateIncoming(bytes: incomingMDR)
    suite.assert(waitUntil { transport.sentPackets.count == 1 && controller.batteryLevel == 70 })

    if let ackRaw = transport.sentPackets.first {
        var buf = ackRaw
        let ackMsgs = SonyPacketFraming.extractFramedMessages(from: &buf)
        suite.assertEqual(ackMsgs.count, 1)
        suite.assertEqual(ackMsgs.first?.dataType, SonyDataType.ack.rawValue)
        suite.assertEqual(ackMsgs.first?.seqNumber, 1)
        suite.assertEqual(ackMsgs.first?.payload, [])
    }

    // Incoming DATA_MDR_NO2 (14, seq=1) with paired-device list -> ACK must have seq=0 & populate connectedDeviceInfo
    transport.clearSentPackets()
    var t2Payload: [UInt8] = [0x37, 0x01, 0x02]
    t2Payload.append(contentsOf: Array("00:11:22:33:44:55".utf8) + [0x01, 0x0a] + Array("Test Phone".utf8))
    t2Payload.append(contentsOf: Array("66:77:88:99:AA:BB".utf8) + [0x02, 0x08] + Array("Test Mac".utf8))
    t2Payload.append(0x01)
    let incomingT2 = SonyPacketFraming.package(payload: t2Payload, dataType: SonyDataType.dataMDRNo2.rawValue, seq: 1)
    transport.simulateIncoming(bytes: incomingT2)
    suite.assert(waitUntil { transport.sentPackets.count == 1 && controller.connectedDeviceInfo == "Test Mac • Test Phone" })
    if let ackRaw = transport.sentPackets.first {
        var buf = ackRaw
        let ackMsgs = SonyPacketFraming.extractFramedMessages(from: &buf)
        suite.assertEqual(ackMsgs.first?.dataType, SonyDataType.ack.rawValue)
        suite.assertEqual(ackMsgs.first?.seqNumber, 0)
    }
}

// 17. Controller Integration: Retransmission Deduplication
suite.runTest(name: "Controller Deduplicates Retransmitted Sensor Frames") {
    let (controller, transport, media, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))

    let pauseFrame = SonyPacketFraming.package(payload: [0xa5, 0x01, 0x00, 0x02], dataType: SonyDataType.dataMDR.rawValue, seq: 0)
    transport.simulateIncoming(bytes: pauseFrame)
    transport.simulateIncoming(bytes: pauseFrame) // Retransmission with identical seq + payload

    suite.assert(waitUntil { transport.sentPackets.count == 2 && media.pauseCount == 1 }, "Both frames must be ACKed and pause triggered once")
    pumpMainRunLoop()
    suite.assertEqual(media.pauseCount, 1, "Duplicate retransmitted pause frame must only pause media once")
}

// 18. Controller Integration: Wear Detection 3-Guard Logic
suite.runTest(name: "Wear Detection 3-Guard State Machine") {
    let (controller, _, media, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let t0 = Date(timeIntervalSince1970: 1_000_000)

    // Put on without prior removal -> no play
    controller.autoResumeEnabled = true
    controller.handlePlaybackActionReceived(action: .play, now: t0)
    suite.assertEqual(media.playCount, 0)

    // Remove headphones -> pauses media
    controller.handlePlaybackActionReceived(action: .pause, now: t0)
    suite.assertEqual(media.pauseCount, 1)
    suite.assertEqual(controller.isWearing, false)

    // Immediate desk bounce (+1.5s < 3.0s) -> ignored
    controller.handlePlaybackActionReceived(action: .play, now: t0.addingTimeInterval(1.5))
    suite.assertEqual(media.playCount, 0)

    // Re-remove then put on after 4s with autoResume OFF -> ignored
    controller.handlePlaybackActionReceived(action: .pause, now: t0.addingTimeInterval(5.0))
    controller.autoResumeEnabled = false
    controller.handlePlaybackActionReceived(action: .play, now: t0.addingTimeInterval(9.0))
    suite.assertEqual(media.playCount, 0)

    // Remove and put on after 4s with autoResume ON -> resumes once
    controller.autoResumeEnabled = true
    controller.handlePlaybackActionReceived(action: .pause, now: t0.addingTimeInterval(10.0))
    controller.handlePlaybackActionReceived(action: .play, now: t0.addingTimeInterval(14.0))
    suite.assertEqual(media.playCount, 1)

    // Second put-on without intermediate removal -> ignored
    controller.handlePlaybackActionReceived(action: .play, now: t0.addingTimeInterval(20.0))
    suite.assertEqual(media.playCount, 1)
}

// 19. Controller Integration: V2 Codec & EQ Preset Sync
suite.runTest(name: "Controller Handles V2 Codec [0x13 0x02] & EQ Preset Name Sync") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    transport.protocolVersion = .v2
    suite.assert(connectAndDrain(controller, transport))

    // Set initial battery to 77%
    transport.simulateIncoming(bytes: SonyPacketFraming.package(payload: [0x23, 0x00, 0x4d, 0x00], dataType: 12, seq: 0))
    suite.assert(waitUntil { controller.batteryLevel == 77 })

    // Send V2 LDAC codec [0x13, 0x02, 0x10] -> must update activeCodec, NOT batteryLevel
    transport.simulateIncoming(bytes: SonyPacketFraming.package(payload: [0x13, 0x02, 0x10], dataType: 12, seq: 1))
    suite.assert(waitUntil { controller.activeCodec == "LDAC" })
    suite.assertEqual(controller.batteryLevel, 77)

    // EQ preset Bright (0x10)
    transport.simulateIncoming(bytes: SonyPacketFraming.package(payload: [0x57, 0x01, 0x10, 0x06, 0x0a, 0x0a, 0x0b, 0x0c, 0x0e, 0x0e], dataType: 12, seq: 0))
    suite.assert(waitUntil { controller.selectedPresetName == "Bright" && controller.eqBands == [0, 1, 2, 4, 4, 0] })
}

// 20. Controller Integration: EQ Preset CRUD & Safety Guards
suite.runTest(name: "EQ Preset CRUD & Built-In Overwrite Protection") {
    let (controller, _, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assertEqual(controller.selectedPresetName, "Flat (Off)")

    let conflict = controller.saveCustomPresetProfile(name: "Bright", bands: [1, 2], clearBass: 3)
    suite.assertEqual(conflict, .conflictWithBuiltIn)

    let saved = controller.saveCustomPresetProfile(name: "Studio", bands: [1, 2], clearBass: 3)
    suite.assertEqual(saved, .saved)
    suite.assertEqual(controller.selectedPresetName, "Studio")
    let studioProfile = controller.savedPresets.first(where: { $0.name == "Studio" })
    suite.assertEqual(studioProfile?.bands, [1, 2, 0, 0, 0, 3], "Short band arrays must pad cleanly to 5 bands + clearBass")

    suite.assertEqual(controller.renameCustomPresetProfile(oldName: "Studio", newName: "Bright"), .conflictWithBuiltIn)
    suite.assertEqual(controller.renameCustomPresetProfile(oldName: "Studio", newName: "Studio Mix"), .renamed)
    suite.assertEqual(controller.selectedPresetName, "Studio Mix")

    controller.deletePresetProfile(name: "Studio Mix")
    suite.assert(controller.savedPresets.contains(where: { $0.name == "Studio Mix" }) == false)
    suite.assertEqual(controller.selectedPresetName, "Manual")
}

// 21. Controller Integration: Optimizer & NCASM State Independence
suite.runTest(name: "Optimizer State Not Clobbered by NCASM Packets") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))

    controller.sendOptimizerCommand()
    suite.assertEqual(controller.isOptimizing, true)

    // NCASM notification while optimizing must NOT clear isOptimizing
    let ncasmMsg = SonyPacketFraming.package(payload: [0x69, 0x02, 0x01, 0x02, 0x02, 0x01, 0x00, 0x00], dataType: 12, seq: 0)
    transport.simulateIncoming(bytes: ncasmMsg)
    suite.assert(waitUntil { controller.currentMode == .anc })
    suite.assertEqual(controller.isOptimizing, true, "NCASM update must not overwrite NC Optimizer state")

    // Optimizer end status (0x11) clears isOptimizing
    let optEnd = SonyPacketFraming.package(payload: [0x85, 0x01, 0x00, 0x11], dataType: 12, seq: 1)
    transport.simulateIncoming(bytes: optEnd)
    suite.assert(waitUntil { controller.isOptimizing == false })
}

// 22. Controller Integration: Multipoint/Quality Do Not Falsely Claim LDAC & Disconnect Drops Sends
suite.runTest(name: "Codec Honesty & Disconnected Send Guard") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))
    controller.activeCodec = "AAC"

    controller.sendSoundQualityModeCommand(prioritizeQuality: true)
    suite.assert(waitUntil { transport.sentPackets.count == 3 })
    suite.assertEqual(controller.activeCodec, "AAC", "Sound Quality toggle must wait for firmware codec telemetry instead of guessing LDAC")

    controller.disconnect()
    suite.assert(waitUntil { controller.connectionStatus == .disconnected })
    pumpMainRunLoop(for: 0.02)
    transport.clearSentPackets()

    controller.sendModeCommand(mode: .off)
    pumpMainRunLoop()
    suite.assert(transport.sentPackets.isEmpty, "Packets must not queue or transmit while disconnected")
}

// 23. Controller Integration: Battery Nil While Disconnected & Safe Reconnect Guards
suite.runTest(name: "Battery Unknown While Disconnected & Reconnect Guards") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // Initial state must never fake 100% battery when disconnected
    suite.assertEqual(controller.batteryLevel, nil, "Initial disconnected batteryLevel must be nil")
    suite.assertEqual(controller.isCharging, false)

    // refreshOrConnect() must not trigger connect() when headphones are physically off
    transport.isPhysicalDeviceConnected = false
    controller.refreshOrConnect()
    pumpMainRunLoop(for: 0.02)
    suite.assertEqual(transport.connectCallCount, 0, "refreshOrConnect must not attempt connect when device is off")

    // fetchSystemBatteryLevel() must not populate battery while disconnected
    transport.fallbackBatteryLevel = 88
    controller.fetchSystemBatteryLevel()
    pumpMainRunLoop(for: 0.02)
    suite.assertEqual(controller.batteryLevel, nil, "Fallback battery must not populate while disconnected")

    // Connect, receive battery telemetry, then simulate link drop -> battery resets to nil
    transport.isPhysicalDeviceConnected = true
    suite.assert(connectAndDrain(controller, transport))
    let battFrame = SonyPacketFraming.package(payload: [0x11, 0x00, 0x55, 0x01], dataType: SonyDataType.dataMDR.rawValue, seq: 0)
    transport.simulateIncoming(bytes: battFrame)
    suite.assert(waitUntil { controller.batteryLevel == 85 && controller.isCharging == true })

    transport.simulateDisconnect()
    suite.assert(waitUntil { controller.connectionStatus == .disconnected && controller.batteryLevel == nil && controller.isCharging == false })

    // Failed reconnect keeps battery nil
    transport.connectResult = .failure(.powerOffOrUnreachable)
    var ok: Bool?
    controller.connect(showUserAlert: false, forceReconnect: true) { ok = $0 }
    suite.assert(waitUntil { ok == false && controller.connectionStatus == .disconnected })
    suite.assertEqual(controller.batteryLevel, nil)
    suite.assertEqual(controller.isCharging, false)
}

// 24. Controller Integration: V2 INIT_REPLY Releases Queued Queries
suite.runTest(name: "V2 Init Handshake Releases Queued Initial Queries") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    transport.protocolVersion = .v2
    var done = false
    controller.connect { ok in done = ok }
    suite.assert(waitUntil { done && controller.connectionStatus == .connected && transport.sentPackets.count == 1 }, "Only INIT_REQUEST should be sent before INIT_REPLY")

    let expectedTotal = SonyCommandBuilder.initialQueries(protocolVersion: .v2).count
    let initReply = SonyPacketFraming.package(payload: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], dataType: SonyDataType.dataMDR.rawValue, seq: 0)
    transport.simulateIncoming(bytes: initReply)

    // Note: incoming DATA_MDR also triggers 1 host ACK frame
    suite.assert(waitUntil(timeout: 0.3) { transport.sentPackets.count >= expectedTotal + 1 }, "INIT_REPLY must immediately release remaining V2 initial queries")
}

// 25. Controller Integration: ACK Timeout Retries Unacked Command & ACK Cancels Retry
suite.runTest(name: "ACK Timeout Retries Unacked Command & ACK Cancels Retry") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))

    // Without ACK: should transmit once and retry once after ~0.6s
    controller.sendDSEECommand(enabled: true)
    suite.assert(waitUntil(timeout: 0.2) { transport.sentPackets.count == 1 })
    suite.assert(waitUntil(timeout: 1.0) { transport.sentPackets.count == 2 }, "Unacked control command must retry")

    // ACK the first command to cancel its remaining retry
    if let firstSent = transport.sentPackets.first {
        var buf = firstSent
        if let msg = SonyPacketFraming.extractFramedMessages(from: &buf).first {
            transport.simulateIncoming(bytes: SonyPacketFraming.packageAck(forReceivedSeq: msg.seqNumber))
        }
    }
    pumpMainRunLoop(for: 0.05)

    // With ACK: should transmit once and NOT retry after ~0.6s
    transport.clearSentPackets()
    controller.sendDSEECommand(enabled: false)
    suite.assert(waitUntil(timeout: 0.2) { transport.sentPackets.count == 1 })
    if let sent = transport.sentPackets.first {
        var buf = sent
        if let msg = SonyPacketFraming.extractFramedMessages(from: &buf).first {
            transport.simulateIncoming(bytes: SonyPacketFraming.packageAck(forReceivedSeq: msg.seqNumber))
        }
    }
    pumpMainRunLoop(for: 0.75)
    suite.assertEqual(transport.sentPackets.count, 1, "ACKed command must not be retransmitted")
}

// 26. Security & Privacy: PII Redaction Strips Paired Device MACs & Names from Telemetry Logs
suite.runTest(name: "PII Redaction Strips Paired Device MACs & Names from Telemetry Logs") {
    var t2Payload: [UInt8] = [0x37, 0x01, 0x02]
    t2Payload.append(contentsOf: Array("AA:BB:CC:DD:EE:FF".utf8) + [0x02, 0x0c] + Array("SecretLaptop".utf8))
    t2Payload.append(contentsOf: Array("11:22:33:44:55:66".utf8) + [0x01, 0x0b] + Array("SecretPhone".utf8))
    t2Payload.append(0x01)

    let summary37 = SonyHeadphonesController.sanitizedPayloadSummary(t2Payload)
    suite.assertEqual(summary37, "37 01 <paired_devices=2 REDACTED>")
    // Must not contain hex of "AA:BB" ("41 41 3a 42 42") or "Secret" ("53 65 63 72 65 74")
    suite.assert(!summary37.contains("41 41"), "MAC bytes must never appear in telemetry summary")
    suite.assert(!summary37.contains("53 65"), "Device name bytes must never appear in telemetry summary")

    let summary1d = SonyHeadphonesController.sanitizedPayloadSummary([0x1d, 0x00, 0xaa, 0xbb, 0xcc])
    suite.assertEqual(summary1d, "1d <device_info REDACTED>")

    // Non-PII numeric payloads (e.g. battery) remain intact for protocol diagnostics
    let summaryBatt = SonyHeadphonesController.sanitizedPayloadSummary([0x11, 0x00, 0x5a, 0x00])
    suite.assertEqual(summaryBatt, "11 00 5a 00")
}

// 27. Security / DoS: Oversized Unclosed Stream Frame Cap Prevents Memory Exhaustion & Resyncs
suite.runTest(name: "Oversized Unclosed Stream Frame Cap Prevents Memory Exhaustion & Resyncs") {
    // 20 KB of unclosed `0x3e` garbage without `0x3c`
    var hugeGarbage: [UInt8] = [SonyPacketFraming.startByte] + Array(repeating: 0x41, count: 20_000)
    let msgs1 = SonyPacketFraming.extractFramedMessages(from: &hugeGarbage)
    suite.assert(msgs1.isEmpty)
    suite.assert(hugeGarbage.isEmpty, "Oversized unclosed frame exceeding maxFrameBodyBytes must be dropped")

    // Controller integration: 25 KB garbage followed immediately by a valid 73% battery frame
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }
    suite.assert(connectAndDrain(controller, transport))

    let validBatt = SonyPacketFraming.package(payload: [0x11, 0x00, 73, 0x00], dataType: SonyDataType.dataMDR.rawValue, seq: 0)
    let floodThenValid: [UInt8] = [SonyPacketFraming.startByte] + Array(repeating: 0x55, count: 25_000) + validBatt
    transport.simulateIncoming(bytes: floodThenValid)
    suite.assert(waitUntil { controller.batteryLevel == 73 }, "Valid frame after oversized flood must still decode")
}

// 28. Protocol & Domain: WH-1000XM4 4-Byte Connection Quality & Case-Insensitive Custom Presets
suite.runTest(name: "WH-1000XM4 4-Byte Connection Quality & Case-Insensitive Custom Presets") {
    // Real WH-1000XM4 4-byte `0xe7 0x00 <paramType> <value>` format
    suite.assertEqual(SonyPayloadParser.parseConnectionQuality(payload: [0xe7, 0x00, 0x01, 0x00]), true, "4-byte 0x00 value must decode as Sound Quality Priority")
    suite.assertEqual(SonyPayloadParser.parseConnectionQuality(payload: [0xe7, 0x00, 0x01, 0x10]), false, "4-byte 0x10 value must decode as Stable Connection Priority")
    suite.assertEqual(SonyPayloadParser.parseConnectionQuality(payload: [0xe9, 0x00, 0x01, 0x01]), false)

    // Case-insensitive custom preset deduplication & rename/delete
    let (controller, _, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assertEqual(controller.saveCustomPresetProfile(name: "Warmth", bands: [1, 1, 0, -1, -2], clearBass: 2), .saved)
    suite.assertEqual(controller.saveCustomPresetProfile(name: "warmth", bands: [2, 2, 0, -1, -2], clearBass: 3), .saved)
    let warmthMatches = controller.savedPresets.filter { !$0.isBuiltIn && $0.name.lowercased() == "warmth" }
    suite.assertEqual(warmthMatches.count, 1, "Case-variant save must update existing custom preset instead of duplicating")

    suite.assertEqual(controller.saveCustomPresetProfile(name: "Night", bands: [0, 0, 0, -2, -3], clearBass: -1), .saved)
    suite.assertEqual(controller.renameCustomPresetProfile(oldName: "Night", newName: "WARMTH"), .duplicateName)
    controller.deletePresetProfile(name: "NIGHT")
    suite.assert(controller.savedPresets.contains(where: { $0.name.lowercased() == "night" }) == false)
}

// 29. Concurrency & Session Isolation: Disconnect Cancels Paced Queries & Wear Set Precedes Get
suite.runTest(name: "Disconnect Cancels Paced Queries & Wear Set Precedes Get") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // Verify wearDetectionSet (`f8 03`) precedes `systemParamGet 0x03` (`f6 03`) on V1 connect
    var connected = false
    controller.connect { connected = $0 }
    let expectedInitial = SonyCommandBuilder.initialQueries(protocolVersion: .v1).count + 1
    suite.assert(waitUntil(timeout: 3.0) { connected && transport.sentPackets.count >= expectedInitial })

    var sentPayloads: [[UInt8]] = []
    for pkt in transport.sentPackets {
        var buf = pkt
        sentPayloads.append(contentsOf: SonyPacketFraming.extractPayloads(from: &buf))
    }
    let setIdx = sentPayloads.firstIndex(where: { $0.first == 0xf8 && $0.count >= 2 && $0[1] == 0x03 })
    let getIdx = sentPayloads.firstIndex(where: { $0 == [0xf6, 0x03] })
    suite.assert(setIdx != nil && getIdx != nil && setIdx! < getIdx!, "wearDetectionSet (0xf8 0x03) must precede systemParamGet (0xf6 0x03)")

    // Immediate disconnect after connect() must cancel remaining paced queries
    controller.disconnect()
    suite.assert(waitUntil { controller.connectionStatus == .disconnected })
    transport.clearSentPackets()

    controller.connect(forceReconnect: true)
    pumpMainRunLoop(for: 0.06) // ~1-2 paced queries sent out of 16
    controller.disconnect()
    suite.assert(waitUntil { controller.connectionStatus == .disconnected })
    let countAtDisconnect = transport.sentPackets.count
    pumpMainRunLoop(for: 0.65)
    suite.assertEqual(transport.sentPackets.count, countAtDisconnect, "Leftover paced queries from disconnected session must not fire")
}

// 30. Regression (H1): Interleaved Table 2 Frame Must Not Suppress Legitimate Repeat Table 1 Event
suite.runTest(name: "Interleaved Table 2 Frame Allows Repeat Table 1 Event") {
    let (controller, transport, media, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))

    let pauseFrame = SonyPacketFraming.package(payload: [0xa6, 0x01, 0x00, 0x02], dataType: SonyDataType.dataMDR.rawValue, seq: 0)
    var t2Payload: [UInt8] = [0x39, 0x01, 0x01]
    t2Payload.append(contentsOf: Array("00:11:22:33:44:55".utf8) + [0x01, 0x08] + Array("Test Mac".utf8))
    let t2Frame = SonyPacketFraming.package(payload: t2Payload, dataType: SonyDataType.dataMDRNo2.rawValue, seq: 1)

    transport.simulateIncoming(bytes: pauseFrame)
    transport.simulateIncoming(bytes: t2Frame)
    transport.simulateIncoming(bytes: pauseFrame)

    suite.assert(waitUntil { media.pauseCount == 2 }, "Repeat Table 1 pause after an interleaved Table 2 frame must NOT be dropped")
}

// 31. Regression (H2): Unqueued Packet ACK Must Not Cancel Newer Queued Retry
suite.runTest(name: "Unqueued Packet ACK Does Not Cancel Queued Retry") {
    let (controller, transport, _, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))

    // Send 2 unqueued packets (seq=0, seq=1), then 1 queued DSEE command (seq=0).
    controller.sendRawPacket(payload: [0x10, 0x00], retryIfUnacked: false) // seq=0
    controller.sendRawPacket(payload: [0x66, 0x02], retryIfUnacked: false) // seq=1
    controller.sendDSEECommand(enabled: true)                              // seq=0 (queued for retry)
    suite.assert(waitUntil(timeout: 0.3) { transport.sentPackets.count == 3 })

    // ACK for the FIRST packet (seq=0 -> host expects ACK seq=1) arrives.
    transport.simulateIncoming(bytes: SonyPacketFraming.packageAck(forReceivedSeq: 0))
    // DSEE command (packet #3, also seq=0) was NOT ACKed and must still retry after ~0.6s.
    suite.assert(waitUntil(timeout: 1.0) { transport.sentPackets.count >= 4 }, "ACK for earlier unqueued seq=0 must not cancel queued DSEE retry")

    // Clean up pending retries on disconnect
    controller.disconnect()
    suite.assert(waitUntil { controller.connectionStatus == .disconnected })
}

// 32. Security (H4): Broadened PII Redaction Covers Table 2 Subtypes & 0x1f Notify
suite.runTest(name: "Broadened PII Redaction Covers All Peripheral & Device Info Opcodes") {
    let extendedT2: [UInt8] = [0x37, 0x02, 0x01] + Array("AA:BB:CC:DD:EE:FF".utf8) + Array("Alice".utf8)
    let sum37_02 = SonyHeadphonesController.sanitizedPayloadSummary(extendedT2)
    suite.assertEqual(sum37_02, "37 02 <peripheral REDACTED>")
    suite.assert(!sum37_02.contains("41 41"), "Extended Table 2 MAC bytes must be redacted")

    let outboundT2: [UInt8] = [0x34, 0x01, 0x01]
    suite.assertEqual(SonyHeadphonesController.sanitizedPayloadSummary(outboundT2), "34 01 <paired_devices=1 REDACTED>")

    let notify1f: [UInt8] = [0x1f, 0x00, 0xaa, 0xbb, 0xcc]
    suite.assertEqual(SonyHeadphonesController.sanitizedPayloadSummary(notify1f), "1f <device_info REDACTED>")
}

// 33. Regression (M1/M3): Bounce Keeps isWearing False, Disconnect Clears AutoPause & Preset Cancels Pending EQ
suite.runTest(name: "Wear Bounce, Cross-Session AutoPause Reset & EQ Preset Cancellation") {
    let (controller, transport, media, defaults, suiteName) = makeTestController()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    suite.assert(connectAndDrain(controller, transport))

    let t0 = Date(timeIntervalSince1970: 2_000_000)
    controller.autoResumeEnabled = true
    controller.handlePlaybackActionReceived(action: .pause, now: t0)
    suite.assertEqual(controller.isWearing, false)

    // Immediate bounce (<3.0s) must keep isWearing == false
    controller.handlePlaybackActionReceived(action: .play, now: t0.addingTimeInterval(1.0))
    suite.assertEqual(controller.isWearing, false, "Rejected desk bounce must not flip isWearing to true")

    // Disconnect + reconnect clears didAutoPauseMedia so later put-on does not ghost-play
    controller.disconnect()
    suite.assert(waitUntil { controller.connectionStatus == .disconnected })
    suite.assert(connectAndDrain(controller, transport))
    controller.handlePlaybackActionReceived(action: .play, now: t0.addingTimeInterval(60.0))
    suite.assertEqual(media.playCount, 0, "Stale didAutoPauseMedia must not survive disconnect")

    // Wait for any initial query ACKs to settle so `connectAndDrain` leaves the transport clean
    controller.sendEqualizerCommand(bands: [5, 5, 5, 5, 5], clearBass: 5) // immediate send #1
    controller.sendEqualizerCommand(bands: [8, 8, 8, 8, 8], clearBass: 8) // scheduled pendingEQWorkItem
    let bassBoost = EQPresetProfile.builtInProfiles.first(where: { $0.name == "Bass Boost" })!
    suite.assert(waitUntil { transport.sentPackets.count == 1 })
    controller.applyPresetProfile(bassBoost) // send #2, cancels pendingEQWorkItem
    suite.assert(waitUntil { transport.sentPackets.count == 2 }, "applyPresetProfile must enqueue immediately (isConnected=\(transport.isConnected), count=\(transport.sentPackets.count))")
    pumpMainRunLoop(for: 0.15)
    suite.assertEqual(controller.selectedPresetName, "Bass Boost")
    let eqPayloads = transport.sentPackets.flatMap { pkt -> [[UInt8]] in
        var b = pkt
        return SonyPacketFraming.extractPayloads(from: &b)
    }
    suite.assertEqual(transport.sentPackets.count, 2, "Cancelled pendingEQWorkItem must not fire after applyPresetProfile (got \(eqPayloads))")
}

let allPassed = suite.summary()
exit(allPassed ? 0 : 1)

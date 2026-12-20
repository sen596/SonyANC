import Foundation

/// Decodes raw Sony MDR protocol payloads into strongly typed Swift data structures.
/// Every parser strictly validates payload length before indexing to guarantee crash-freedom on malformed frames.
public struct SonyPayloadParser {

    public struct BatteryInfo: Equatable {
        public let level: Int
        public let isCharging: Bool

        public init(level: Int, isCharging: Bool) {
            self.level = level
            self.isCharging = isCharging
        }
    }

    public struct NCASMInfo: Equatable {
        public let mode: ANCMode
        public let ambientVolume: Int?
        public let voiceFocus: Bool
        public let isAdjusting: Bool

        public init(mode: ANCMode, ambientVolume: Int?, voiceFocus: Bool, isAdjusting: Bool) {
            self.mode = mode
            self.ambientVolume = ambientVolume
            self.voiceFocus = voiceFocus
            self.isAdjusting = isAdjusting
        }
    }

    public struct EqualizerInfo: Equatable {
        public let presetId: Int
        public let clearBass: Int
        public let bands: [Int] // 5 bands [-10...+10]

        public init(presetId: Int, clearBass: Int, bands: [Int]) {
            self.presetId = presetId
            self.clearBass = clearBass
            self.bands = bands
        }
    }

    public struct DeviceInfo: Equatable {
        public let modelName: String?
        public let firmwareVersion: String?

        public init(modelName: String?, firmwareVersion: String?) {
            self.modelName = modelName
            self.firmwareVersion = firmwareVersion
        }
    }

    public struct PairedDeviceInfo: Equatable {
        public let name: String
        public let status: UInt8 // 0 = disconnected, 1 = connected, 2 = active/connected

        public var isConnected: Bool { status >= 1 }

        public init(name: String, status: UInt8) {
            self.name = name
            self.status = status
        }
    }

    /// Parses battery telemetry.
    /// - V1: `[0x11 / 0x13, 0x00, level (0-100), isCharging?]`
    /// - V2: `[0x23 / 0x25, 0x00, level (0-100), isCharging?]`
    public static func parseBattery(payload: [UInt8]) -> BatteryInfo? {
        guard payload.count >= 3 else { return nil }

        let cmd = payload[0]
        let subType = payload[1]
        let isV1Battery = (cmd == 0x11 || cmd == 0x13) && subType == 0x00
        let isV2Battery = (cmd == 0x23 || cmd == 0x25) && subType == 0x00
        guard isV1Battery || isV2Battery else { return nil }

        let level = min(max(Int(payload[2]), 0), 100)
        let isCharging = payload.count >= 4 ? (payload[3] == 0x01) : false
        return BatteryInfo(level: level, isCharging: isCharging)
    }

    /// Parses Noise Cancelling / Ambient Sound Mode telemetry (V1 sub `0x02`, V2 sub `0x17`).
    public static func parseNCASM(payload: [UInt8]) -> NCASMInfo? {
        guard payload.count >= 2, payload[0] == 0x67 || payload[0] == 0x69 else { return nil }

        // V1: [0x67/0x69, 0x02, effect, settingType, dualSingle, asmSettingType, voice, vol]
        if payload[1] == 0x02 {
            guard payload.count >= 8 else { return nil }
            let effect = payload[2]
            let enabled = effect != 0x00
            let dualSingle = payload[4]
            let voice = payload[6] == 0x01
            let rawVol = Int(payload[7])
            let isAdjusting = (effect == 0x10)

            let mode: ANCMode
            if !enabled {
                mode = .off
            } else if dualSingle != 0x00 {
                mode = .anc
            } else {
                mode = .ambient
            }

            let ambientVol: Int? = (mode == .ambient && rawVol >= 1 && rawVol <= 20) ? rawVol : nil
            return NCASMInfo(
                mode: mode,
                ambientVolume: ambientVol,
                voiceFocus: voice,
                isAdjusting: isAdjusting
            )
        }

        // V2: [0x67/0x69, 0x17, notDragging, effect, settingType(0=NC/1=ASM), voice, level]
        if payload[1] == 0x17 {
            guard payload.count >= 7 else { return nil }
            let enabled = payload[3] != 0x00
            let isAmbient = payload[4] != 0x00
            let voice = payload[5] != 0x00
            let rawVol = Int(payload[6])
            let isAdjusting = payload[2] == 0x00

            let mode: ANCMode
            if !enabled {
                mode = .off
            } else {
                mode = isAmbient ? .ambient : .anc
            }

            let ambientVol: Int? = (mode == .ambient && rawVol >= 1 && rawVol <= 20) ? rawVol : nil
            return NCASMInfo(
                mode: mode,
                ambientVolume: ambientVol,
                voiceFocus: voice,
                isAdjusting: isAdjusting
            )
        }

        return nil
    }

    /// Parses Equalizer settings response (`0x57`) or notification (`0x59`).
    /// Supports both 10-byte full band payloads (`bands_size >= 6`) and 4-byte Off/preset-only payloads (`bands_size == 0`).
    public static func parseEqualizer(payload: [UInt8]) -> EqualizerInfo? {
        guard payload.count >= 4, payload[0] == 0x57 || payload[0] == 0x59 else { return nil }

        let preset = Int(payload[2])
        let bandsSize = Int(payload[3])

        if bandsSize == 0 {
            return EqualizerInfo(presetId: preset, clearBass: 0, bands: [0, 0, 0, 0, 0])
        }

        guard bandsSize >= 6, payload.count >= 10 else { return nil }
        let clearBass = Int(payload[4]) - 10
        let bands = payload[5...9].map { Int($0) - 10 }
        return EqualizerInfo(presetId: preset, clearBass: clearBass, bands: Array(bands))
    }

    /// Parses Playback / Optical Wear Sensor trigger event (`0xa5 / 0xa6`).
    public static func parsePlaybackAction(payload: [UInt8]) -> PlaybackAction? {
        guard payload.count >= 4, (payload[0] == 0xa5 || payload[0] == 0xa6), payload[1] == 0x01 else {
            return nil
        }
        return PlaybackAction(rawValue: payload[3])
    }

    /// Parses Speak-to-Chat state from `SYSTEM_PARAM` (`0xf7 / 0xf9`) V1 (`0x05`) or V2 (`0x0c`).
    public static func parseSpeakToChat(payload: [UInt8]) -> Bool? {
        guard payload.count >= 3, payload[0] == 0xf7 || payload[0] == 0xf9 else { return nil }

        if payload[1] == 0x05, payload.count >= 4 {
            return payload[3] == 0x01
        }
        if payload[1] == 0x0c {
            return payload[2] == 0x00
        }
        return nil
    }

    /// Parses Auto Power Off option from V1 (`0xf7 / 0xf9 0x04`) or V2 (`0x27 0x05`).
    public static func parseAutoPowerOff(payload: [UInt8]) -> AutoPowerOffOption? {
        guard payload.count >= 4 else { return nil }

        if (payload[0] == 0xf7 || payload[0] == 0xf9), payload[1] == 0x04 {
            return AutoPowerOffOption.from(activeElementId: payload[3])
        }
        if payload[0] == 0x27, payload[1] == 0x05 {
            return AutoPowerOffOption.from(v2Code0: payload[2], code1: payload[3])
        }
        return nil
    }

    /// Parses Wear Detection auto-pause enable state (`0xf7 / 0xf9 0x03`).
    public static func parseWearDetection(payload: [UInt8]) -> Bool? {
        guard payload.count >= 4, (payload[0] == 0xf7 || payload[0] == 0xf9), payload[1] == 0x03 else {
            return nil
        }
        return payload[3] == 0x01
    }

    /// Parses Touch Sensor Control Panel enable state (`0xd7 / 0xd9 0xd1`).
    public static func parseTouchSensor(payload: [UInt8]) -> Bool? {
        guard payload.count >= 4, (payload[0] == 0xd7 || payload[0] == 0xd9), payload[1] == 0xd1 else {
            return nil
        }
        return payload[3] == 0x01
    }

    /// Parses Multipoint / "Connect to 2 devices simultaneously" enable state.
    /// Carried via Table 1 General Setting slot `0xd2` (`0xd7 / 0xd9 0xd2 <common> <enabled>`).
    /// Note: Table 2 `0x37 / 0x39 0x01` is the paired-device list (not a boolean), parsed by `parseConnectedDevices`.
    public static func parseMultipoint(payload: [UInt8]) -> Bool? {
        guard payload.count >= 4, (payload[0] == 0xd7 || payload[0] == 0xd9), payload[1] == 0xd2 else {
            return nil
        }
        if payload[2] == 0x00 {
            return payload[3] == 0x00
        }
        return payload[3] == 0x01
    }

    /// Parses Table 2 (`DATA_MDR_NO2`) paired/connected device list (`0x33/0x35/0x37/0x39 0x01`).
    /// Wire layout: `[cmd, 0x01, count, (17B ASCII MAC, 1B status, 1B nameLen, nameBytes...)*count, ...]`.
    public static func parseConnectedDevices(payload: [UInt8]) -> [PairedDeviceInfo]? {
        guard payload.count >= 3,
              (payload[0] == 0x33 || payload[0] == 0x35 || payload[0] == 0x37 || payload[0] == 0x39),
              payload[1] == 0x01 else {
            return nil
        }

        let count = Int(payload[2])
        var idx = 3
        var devices: [PairedDeviceInfo] = []
        devices.reserveCapacity(count)

        for _ in 0..<count {
            // 17-byte ASCII MAC + 1-byte status + 1-byte name length
            guard idx + 19 <= payload.count else { return nil }
            let status = payload[idx + 17]
            let nameLen = Int(payload[idx + 18])
            let nameStart = idx + 19
            let nameEnd = nameStart + nameLen
            guard nameEnd <= payload.count else { return nil }

            let nameSlice = Array(payload[nameStart..<nameEnd])
            let name = String(bytes: nameSlice, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) ?? ""
            if !name.isEmpty {
                devices.append(PairedDeviceInfo(name: name, status: status))
            }
            idx = nameEnd
        }

        return devices
    }

    /// Parses Bluetooth Connection Quality Priority mode (`0xe7 / 0xe9`).
    /// `true` = Priority on Sound Quality, `false` = Priority on Stable Connection.
    public static func parseConnectionQuality(payload: [UInt8]) -> Bool? {
        guard payload.count >= 3, payload[0] == 0xe7 || payload[0] == 0xe9 else { return nil }

        if payload[1] == 0x00 {
            // WH-1000XM4 sends 4-byte `[0xe7, 0x00, paramType, value]` (e.g. `e7 00 01 00` / `e7 00 01 10`);
            // 3-byte `[0xe7, 0x00, value]` is also supported.
            if payload.count >= 4 {
                return payload[3] == 0x00
            }
            return payload[2] == 0x00
        }
        if payload.count >= 4, payload[1] == 0x01, payload[2] == 0x00 {
            return payload[3] == 0x00
        }
        return nil
    }

    /// Parses Audio Codec from Table 1 `0x19 / 0x1b` or V2 `0x13 0x02`.
    public static func parseAudioCodec(payload: [UInt8]) -> AudioCodec? {
        guard payload.count >= 3 else { return nil }

        if payload[0] == 0x19 || payload[0] == 0x1b {
            return AudioCodec.from(rawCode: payload[2])
        }
        if payload[0] == 0x13, payload[1] == 0x02 {
            return AudioCodec.from(rawCode: payload[2])
        }
        return nil
    }

    /// Parses DSEE Extreme upscaling effect status.
    /// - V1: `[0xe7 / 0xe9, 0x02, commonStatus, enabled]`
    /// - V2: `[0xe7 / 0xe9, 0x01, enabled]` (exact 3-byte frame, only when `protocolVersion == .v2`)
    public static func parseDSEE(payload: [UInt8], protocolVersion: SonyProtocolVersion = .v1) -> Bool? {
        guard payload.count >= 3 else { return nil }

        if (payload[0] == 0xe7 || payload[0] == 0xe9), payload[1] == 0x02, payload.count >= 4 {
            return payload[3] == 0x01
        }
        if protocolVersion == .v2, (payload[0] == 0xe7 || payload[0] == 0xe9), payload[1] == 0x01, payload.count == 3 {
            return payload[2] != 0x00
        }
        return nil
    }

    /// Parses NC Optimizer active state from `0x83 / 0x85`.
    /// Returns `true` while optimizing (`0x01`, `0x02`, `0x10`) and `false` when idle/completed (`0x00`, `0x11`).
    public static func parseOptimizerStatus(payload: [UInt8]) -> Bool? {
        guard payload.count >= 4, (payload[0] == 0x83 || payload[0] == 0x85), payload[1] == 0x01 else {
            return nil
        }
        let status = payload[3]
        return !(status == 0x00 || status == 0x11)
    }

    /// Parses `CONNECT_RET_DEVICE_INFO` (`0x05`) for model name (`0x01`) or firmware version (`0x02`).
    /// Wire layout: `[0x05, inquiredType, stringLength, utf8Bytes...]`.
    public static func parseDeviceInfo(payload: [UInt8]) -> DeviceInfo? {
        guard payload.count >= 4, payload[0] == 0x05 else { return nil }

        let inquiredType = payload[1]
        let declaredLen = Int(payload[2])
        let sliceEnd = min(3 + declaredLen, payload.count)
        guard sliceEnd > 3 else { return nil }

        let rawSlice = Array(payload[3..<sliceEnd])
        guard let decoded = String(bytes: rawSlice, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
              !decoded.isEmpty else {
            return nil
        }

        switch inquiredType {
        case 0x01:
            return DeviceInfo(modelName: decoded, firmwareVersion: nil)
        case 0x02:
            return DeviceInfo(modelName: nil, firmwareVersion: decoded)
        default:
            return nil
        }
    }
}

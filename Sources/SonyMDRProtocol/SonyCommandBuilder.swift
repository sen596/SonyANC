import Foundation

/// Pure stateless builders for outgoing Sony MDR Table 1 and Table 2 command payloads.
public struct SonyCommandBuilder {

    public static func clampEQGain(_ gain: Int) -> UInt8 {
        let clamped = max(-10, min(10, gain))
        return UInt8(clamped + 10)
    }

    /// Builds an NCASM parameter set payload for V1 (`0x02`) or V2 (`0x17`).
    public static func ncasmSet(
        mode: ANCMode,
        ambientVolume: Int,
        voiceFocus: Bool,
        isDragging: Bool = false,
        protocolVersion: SonyProtocolVersion = .v1
    ) -> [UInt8] {
        let clampedVol = UInt8(max(1, min(20, ambientVolume)))

        switch protocolVersion {
        case .v1:
            let effect: UInt8 = (mode == .off) ? 0x00 : (isDragging ? 0x10 : 0x11)
            let dualSingle: UInt8 = (mode == .anc) ? 0x02 : 0x00
            let voiceVal: UInt8 = (mode == .ambient && voiceFocus) ? 0x01 : 0x00
            let volVal: UInt8 = (mode == .ambient) ? clampedVol : 0x00
            return [
                SonyTable1Opcode.ncasmSetParam.rawValue,
                0x02,
                effect,
                0x02,
                dualSingle,
                0x01,
                voiceVal,
                volVal
            ]

        case .v2:
            let notDragging: UInt8 = isDragging ? 0x00 : 0x01
            let effect: UInt8 = (mode == .off) ? 0x00 : 0x01
            let settingType: UInt8 = (mode == .ambient) ? 0x01 : 0x00
            let voiceVal: UInt8 = (mode == .ambient && voiceFocus) ? 0x01 : 0x00
            let levelVal: UInt8 = (mode == .ambient) ? clampedVol : 0x01
            return [
                SonyTable1Opcode.ncasmSetParam.rawValue,
                0x17,
                notDragging,
                effect,
                settingType,
                voiceVal,
                levelVal
            ]
        }
    }

    /// Builds an Equalizer preset selection payload (`0x58`).
    public static func equalizerSetPreset(
        presetId: UInt8,
        protocolVersion: SonyProtocolVersion = .v1
    ) -> [UInt8] {
        let inquiredType: UInt8 = (protocolVersion == .v2) ? 0x00 : 0x01
        return [SonyTable1Opcode.eqSetParam.rawValue, inquiredType, presetId, 0x00]
    }

    /// Builds a custom 5-band Equalizer + Clear Bass payload (`0x58 ... 0xa0 0x06 ...`).
    /// Input `bands` is safely padded with `0` or truncated to exactly 5 bands.
    public static func equalizerSetCustom(
        bands: [Int],
        clearBass: Int,
        protocolVersion: SonyProtocolVersion = .v1
    ) -> [UInt8] {
        let inquiredType: UInt8 = (protocolVersion == .v2) ? 0x00 : 0x01
        var normalized = Array(bands.prefix(5))
        while normalized.count < 5 {
            normalized.append(0)
        }

        var payload: [UInt8] = [
            SonyTable1Opcode.eqSetParam.rawValue,
            inquiredType,
            0xa0,
            0x06,
            clampEQGain(clearBass)
        ]
        for gain in normalized {
            payload.append(clampEQGain(gain))
        }
        return payload
    }

    /// Builds an Auto Power Off command payload for V1 (`0xf8 0x04`) or V2 (`0x28 0x05`).
    public static func autoPowerOffSet(
        option: AutoPowerOffOption,
        protocolVersion: SonyProtocolVersion = .v1
    ) -> [UInt8] {
        switch protocolVersion {
        case .v1:
            return [
                SonyTable1Opcode.systemParamSet.rawValue,
                0x04,
                0x01,
                option.activeElementId,
                option.selectTimeId
            ]
        case .v2:
            return [
                SonyTable1Opcode.apoV2Set.rawValue,
                0x05,
                option.activeElementId,
                option.selectTimeId
            ]
        }
    }

    /// Builds a DSEE Extreme command payload for V1 (`0xe8 0x02`) or V2 (`0xe8 0x01`).
    public static func dseeSet(
        enabled: Bool,
        protocolVersion: SonyProtocolVersion = .v1
    ) -> [UInt8] {
        let flag: UInt8 = enabled ? 0x01 : 0x00
        switch protocolVersion {
        case .v1:
            return [SonyTable1Opcode.audioSettingSetParam.rawValue, 0x02, 0x00, flag]
        case .v2:
            return [SonyTable1Opcode.audioSettingSetParam.rawValue, 0x01, flag]
        }
    }

    /// Builds a Speak-to-Chat command payload for V1 (`0xf8 0x05`) or V2 (`0xf8 0x0c`).
    public static func speakToChatSet(
        enabled: Bool,
        protocolVersion: SonyProtocolVersion = .v1
    ) -> [UInt8] {
        switch protocolVersion {
        case .v1:
            return [SonyTable1Opcode.systemParamSet.rawValue, 0x05, 0x01, enabled ? 0x01 : 0x00]
        case .v2:
            return [SonyTable1Opcode.systemParamSet.rawValue, 0x0c, enabled ? 0x00 : 0x01, 0x01]
        }
    }

    public static func touchSensorSet(enabled: Bool) -> [UInt8] {
        [SonyTable1Opcode.generalSettingSetParam.rawValue, 0xd1, 0x01, enabled ? 0x01 : 0x00]
    }

    public static func wearDetectionSet(enabled: Bool) -> [UInt8] {
        [SonyTable1Opcode.systemParamSet.rawValue, 0x03, 0x00, enabled ? 0x01 : 0x00]
    }

    public static func multipointSet(enabled: Bool) -> [(dataType: SonyDataType, payload: [UInt8])] {
        let flag: UInt8 = enabled ? 0x01 : 0x00
        return [
            (.dataMDR, [SonyTable1Opcode.generalSettingSetParam.rawValue, 0xd2, 0x01, flag]),
            (.dataMDRNo2, [SonyTable2Opcode.periSetStatus.rawValue, 0x01, flag])
        ]
    }

    public static func connectionQualitySet(
        prioritizeQuality: Bool,
        protocolVersion: SonyProtocolVersion = .v1
    ) -> [[UInt8]] {
        let modeByte: UInt8 = prioritizeQuality ? 0x00 : 0x01
        switch protocolVersion {
        case .v1:
            return [
                [SonyTable1Opcode.audioSettingSetParam.rawValue, 0x00, modeByte],
                [SonyTable1Opcode.audioSettingSetParam.rawValue, 0x01, 0x00, modeByte]
            ]
        case .v2:
            // Avoid colliding with V2 DSEE Extreme (`0xe8 0x01 <enabled>`).
            return [
                [SonyTable1Opcode.audioSettingSetParam.rawValue, 0x00, modeByte]
            ]
        }
    }

    public static func optimizerStart() -> [UInt8] {
        [SonyTable1Opcode.optSetStatus.rawValue, 0x01, 0x00, 0x01]
    }

    public static func optimizerCancel() -> [UInt8] {
        [SonyTable1Opcode.optSetStatus.rawValue, 0x01, 0x00, 0x00]
    }

    public static func powerOff() -> [UInt8] {
        [SonyTable1Opcode.powerOff.rawValue, 0x00, 0x01]
    }

    public static func batteryQuery(protocolVersion: SonyProtocolVersion) -> [UInt8] {
        switch protocolVersion {
        case .v1:
            return [SonyTable1Opcode.batteryGetParam.rawValue, 0x00]
        case .v2:
            return [SonyTable1Opcode.powerOff.rawValue, 0x00] // 0x22 0x00 = V2 BATTERY_GET
        }
    }

    /// Returns ordered initial telemetry queries tailored to the active protocol generation.
    public static func initialQueries(protocolVersion: SonyProtocolVersion) -> [(dataType: SonyDataType, payload: [UInt8])] {
        switch protocolVersion {
        case .v1:
            return [
                (.dataMDR, [SonyTable1Opcode.batteryGetParam.rawValue, 0x00]),
                (.dataMDR, [SonyTable1Opcode.ncasmGetParam.rawValue, 0x02]),
                (.dataMDR, [SonyTable1Opcode.eqGetParam.rawValue, 0x01]),
                (.dataMDR, [SonyTable1Opcode.audioSettingGetParam.rawValue, 0x02]), // DSEE Extreme
                (.dataMDR, [SonyTable1Opcode.systemParamGet.rawValue, 0x04]),       // Auto Power Off
                (.dataMDR, [SonyTable1Opcode.systemParamGet.rawValue, 0x05]),       // Speak-to-Chat
                (.dataMDR, [SonyTable1Opcode.generalSettingGetParam.rawValue, 0xd1]), // Touch sensor
                (.dataMDR, [SonyTable1Opcode.generalSettingGetParam.rawValue, 0xd2]), // Multipoint GS
                (.dataMDRNo2, [SonyTable2Opcode.periGetParam.rawValue, 0x01]),      // Multipoint Table 2
                (.dataMDR, [SonyTable1Opcode.optGetStatus.rawValue, 0x01]),         // NC Optimizer
                (.dataMDR, [SonyTable1Opcode.audioSettingGetParam.rawValue, 0x00]), // Connection Quality
                (.dataMDR, [SonyTable1Opcode.systemParamGet.rawValue, 0x03]),       // Wear detection
                (.dataMDR, [SonyTable1Opcode.audioCodecGet.rawValue, 0x00]),        // Codec V1
                (.dataMDR, [SonyTable1Opcode.connectGetDeviceInfo.rawValue, 0x02]), // Firmware
                (.dataMDR, [SonyTable1Opcode.connectGetDeviceInfo.rawValue, 0x01])  // Model Name
            ]

        case .v2:
            return [
                (.dataMDR, [SonyTable1Opcode.initRequest.rawValue, 0x00]),
                (.dataMDR, batteryQuery(protocolVersion: .v2)),
                (.dataMDR, [SonyTable1Opcode.ncasmGetParam.rawValue, 0x17]),
                (.dataMDR, [SonyTable1Opcode.eqGetParam.rawValue, 0x00]),
                (.dataMDR, [SonyTable1Opcode.audioSettingGetParam.rawValue, 0x01]), // DSEE V2
                (.dataMDR, [SonyTable1Opcode.apoV2Get.rawValue, 0x05]),             // APO V2
                (.dataMDR, [SonyTable1Opcode.systemParamGet.rawValue, 0x0c]),       // Speak-to-Chat V2
                (.dataMDR, [SonyTable1Opcode.codecV2Get.rawValue, 0x02]),           // Codec V2
                (.dataMDR, [SonyTable1Opcode.connectGetDeviceInfo.rawValue, 0x02]), // Firmware
                (.dataMDR, [SonyTable1Opcode.connectGetDeviceInfo.rawValue, 0x01])  // Model Name
            ]
        }
    }
}

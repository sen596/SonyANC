import Foundation

// MARK: - Safe Collection Access

public extension Collection {
    /// Safe element access returning `nil` if index is out of bounds.
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Protocol Version & Frame Types

/// Sony Multi-Device Remote (MDR) protocol generation.
public enum SonyProtocolVersion: Equatable, Codable {
    case v1
    case v2
}

/// Wire frame `dataType` header byte values.
public enum SonyDataType: UInt8 {
    case data       = 0
    case ack        = 1
    case dataMDR    = 12
    case dataCommon = 13
    case dataMDRNo2 = 14
}

// MARK: - Active Noise Control Modes

public enum ANCMode: Int, CaseIterable, Identifiable, Codable {
    case off = 0
    case ambient = 1
    case anc = 2

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .ambient: return "Ambient Sound"
        case .anc: return "Noise Cancelling"
        }
    }
}

// MARK: - Bluetooth RFCOMM Connection Status

public enum ConnectionStatus: Equatable {
    case disconnected
    case connecting
    case connected

    public var isConnected: Bool {
        self == .connected
    }
}

// MARK: - Playback Action from Headphone Hardware

public enum PlaybackAction: UInt8 {
    case play = 0x01
    case pause = 0x02
}

// MARK: - Bluetooth Audio Codecs

public enum AudioCodec: Equatable {
    case sbc
    case aac
    case ldac
    case aptx
    case aptxHd
    case unknown(UInt8)

    public var displayName: String {
        switch self {
        case .sbc: return "SBC"
        case .aac: return "AAC"
        case .ldac: return "LDAC"
        case .aptx: return "aptX"
        case .aptxHd: return "aptX HD"
        case .unknown: return "Unknown"
        }
    }

    public static func from(rawCode: UInt8) -> AudioCodec {
        switch rawCode {
        case 0x01: return .sbc
        case 0x02: return .aac
        case 0x03, 0x10: return .ldac
        case 0x04, 0x20: return .aptx
        case 0x05, 0x21: return .aptxHd
        default: return .unknown(rawCode)
        }
    }
}

// MARK: - Auto Power Off Options

/// Sony MDR Auto Power Off duration options and their wire element codes.
public enum AutoPowerOffOption: Int, CaseIterable, Identifiable, Equatable, Codable {
    case off = 0
    case after5Min = 1
    case after30Min = 2
    case after1Hour = 3
    case after3Hours = 4
    case whenTakenOff = 5

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off (Never)"
        case .after5Min: return "5 Minutes"
        case .after30Min: return "30 Minutes"
        case .after1Hour: return "1 Hour"
        case .after3Hours: return "3 Hours"
        case .whenTakenOff: return "When taken off"
        }
    }

    /// Primary active element ID byte (Table 1 V1 `0xf7`/`0xf8` sub `0x04`, and first code byte in V2 `0x27`/`0x28` sub `0x05`).
    public var activeElementId: UInt8 {
        switch self {
        case .off: return 0x11
        case .after5Min: return 0x00
        case .after30Min: return 0x01
        case .after1Hour: return 0x02
        case .after3Hours: return 0x03
        case .whenTakenOff: return 0x10
        }
    }

    /// Secondary select-time ID byte used by V1 & V2 Auto Power Off packets.
    public var selectTimeId: UInt8 {
        switch self {
        case .off, .whenTakenOff: return 0x00
        case .after5Min: return 0x00
        case .after30Min: return 0x01
        case .after1Hour: return 0x02
        case .after3Hours: return 0x03
        }
    }

    /// Resolves a V1 Auto Power Off active element ID (`0xf7`/`0xf9 0x04 <common> <elemId>`).
    public static func from(activeElementId: UInt8) -> AutoPowerOffOption? {
        switch activeElementId {
        case 0x11: return .off
        case 0x00: return .after5Min
        case 0x01: return .after30Min
        case 0x02: return .after1Hour
        case 0x03: return .after3Hours
        case 0x10: return .whenTakenOff
        default: return nil
        }
    }

    /// Resolves a V2 Auto Power Off 2-byte pair (`0x27 0x05 <c0> <c1>`).
    public static func from(v2Code0: UInt8, code1: UInt8) -> AutoPowerOffOption? {
        for option in AutoPowerOffOption.allCases where option.activeElementId == v2Code0 && option.selectTimeId == code1 {
            return option
        }
        return from(activeElementId: v2Code0)
    }
}

// MARK: - Sony Multi-Device Remote Protocol Table 1 Opcodes

public enum SonyTable1Opcode: UInt8 {
    // Initialization & Device Information
    case initRequest              = 0x00
    case initReply                = 0x01
    case connectGetDeviceInfo     = 0x04
    case connectRetDeviceInfo     = 0x05

    // Battery Status (V1 & V2)
    case batteryGetParam          = 0x10
    case batteryRetParam          = 0x11
    case batteryNotifyParam       = 0x13
    case batteryV2Ret             = 0x23
    case batteryV2Notify          = 0x25

    // Audio Codec (V1 & V2)
    case codecV2Get               = 0x12
    case audioCodecGet            = 0x18
    case audioCodecRet            = 0x19
    case audioCodecNotify         = 0x1b
    case bluetoothDeviceInfoRet   = 0x1d

    // Power & Auto Power Off V2
    case powerOff                 = 0x22
    case apoV2Get                 = 0x26
    case apoV2Ret                 = 0x27
    case apoV2Set                 = 0x28

    // Equalizer
    case eqGetParam               = 0x56
    case eqRetParam               = 0x57
    case eqSetParam               = 0x58
    case eqNotifyParam            = 0x59

    // Noise Cancellation & Ambient Sound Mode (NCASM)
    case ncasmGetParam            = 0x66
    case ncasmRetParam            = 0x67
    case ncasmSetParam            = 0x68
    case ncasmNotifyParam         = 0x69

    // Atmospheric Pressure & NC Optimizer
    case optGetCapability         = 0x81
    case optGetStatus             = 0x82
    case optRetStatus             = 0x83
    case optSetStatus             = 0x84
    case optNotifyStatus          = 0x85
    case optGetParam              = 0x86
    case optRetParam              = 0x87
    case optSetParam              = 0x88
    case optNotifyParam           = 0x89

    // Playback Control (Hardware Wear Sensor Emit)
    case playGetCapability        = 0xa1
    case playRetCapability        = 0xa2
    case playGetStatus            = 0xa3
    case playRetStatus            = 0xa4
    case playSetStatus            = 0xa5
    case playNotifyStatus         = 0xa6
    case playSetParam             = 0xa9

    // General Settings (Touch Sensor Panel, Multipoint)
    case generalSettingGetParam    = 0xd6
    case generalSettingRetParam    = 0xd7
    case generalSettingSetParam    = 0xd8
    case generalSettingNotifyParam = 0xd9

    // Audio Settings (Connection Quality, DSEE Extreme)
    case audioSettingGetParam     = 0xe6
    case audioSettingRetParam     = 0xe7
    case audioSettingSetParam     = 0xe8
    case audioSettingNotifyParam  = 0xe9

    // System Settings (Auto Power Off, Speak-to-Chat, Wearing Detection)
    case systemStatusGet          = 0xf2
    case systemStatusRet          = 0xf3
    case systemStatusSet          = 0xf4
    case systemStatusNotify       = 0xf5
    case systemParamGet           = 0xf6
    case systemParamRet           = 0xf7
    case systemParamSet           = 0xf8
    case systemParamNotify        = 0xf9
}

// MARK: - Sony Multi-Device Remote Protocol Table 2 Opcodes (`DATA_MDR_NO2`)

public enum SonyTable2Opcode: UInt8 {
    case periRetStatus    = 0x33
    case periSetStatus    = 0x34
    case periNotifyStatus = 0x35
    case periGetParam     = 0x36
    case periRetParam     = 0x37
    case periSetParam     = 0x38
    case periNotifyParam  = 0x39
}

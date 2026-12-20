import Foundation

/// Equalizer preset profile model for both built-in Sony curves and custom user presets.
public struct EQPresetProfile: Codable, Identifiable, Equatable {
    public var id: String { name }
    public var name: String
    public let presetId: UInt8
    public let bands: [Int] // 5 bands [-10...+10] + Clear Bass
    public let isBuiltIn: Bool

    public init(name: String, presetId: UInt8, bands: [Int], isBuiltIn: Bool) {
        self.name = name
        self.presetId = presetId
        self.bands = bands
        self.isBuiltIn = isBuiltIn
    }

    public static let builtInProfiles: [EQPresetProfile] = [
        EQPresetProfile(name: "Manual", presetId: 0xa0, bands: [0, 0, 0, 0, 0, 0], isBuiltIn: true),
        EQPresetProfile(name: "Flat (Off)", presetId: 0x00, bands: [0, 0, 0, 0, 0, 0], isBuiltIn: true),
        EQPresetProfile(name: "Bright", presetId: 0x10, bands: [0, 1, 2, 4, 4, 0], isBuiltIn: true),
        EQPresetProfile(name: "Excited", presetId: 0x11, bands: [2, 1, 0, 2, 4, 4], isBuiltIn: true),
        EQPresetProfile(name: "Mellow", presetId: 0x12, bands: [-2, -1, 0, -1, -2, 1], isBuiltIn: true),
        EQPresetProfile(name: "Relaxed", presetId: 0x13, bands: [-1, -1, 0, 0, -1, 0], isBuiltIn: true),
        EQPresetProfile(name: "Vocal", presetId: 0x14, bands: [-1, 2, 3, 1, -1, 1], isBuiltIn: true),
        EQPresetProfile(name: "Treble Boost", presetId: 0x15, bands: [0, 0, 2, 4, 5, 0], isBuiltIn: true),
        EQPresetProfile(name: "Bass Boost", presetId: 0x16, bands: [3, 2, 0, 0, 0, 6], isBuiltIn: true),
        EQPresetProfile(name: "Speech", presetId: 0x17, bands: [-1, 3, 2, 0, -2, -2], isBuiltIn: true)
    ]

    public static func builtInName(forPresetId id: UInt8) -> String? {
        builtInProfiles.first(where: { $0.presetId == id })?.name
    }
}

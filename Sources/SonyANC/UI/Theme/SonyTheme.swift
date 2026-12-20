import SwiftUI
import SonyMDRProtocol

/// Unified Design System tokens for the Sony Control Center UI.
public struct SonyTheme {
    /// Sony signature dark red detail accent color.
    public static let accentRed = Color(red: 0.75, green: 0.12, blue: 0.18)

    /// Accent color for NC Optimizer calibration indicators.
    public static let tealAccent = Color(red: 0.12, green: 0.74, blue: 0.72)

    /// Card background for settings rows and groups.
    public static let cardBackground = Color.primary.opacity(0.04)

    /// Subtle divider color.
    public static let divider = Color.secondary.opacity(0.15)

    /// Standard corner radius for cards and buttons.
    public static let cornerRadius: CGFloat = 8.0

    /// Returns dynamic battery gauge tint based on charge level.
    public static func batteryColor(for level: Int) -> Color {
        if level > 50 { return .green }
        if level > 20 { return .orange }
        return .red
    }

    /// Returns SF Symbol icon name matching battery level and charging status.
    public static func batteryIconName(for level: Int, isCharging: Bool) -> String {
        if isCharging {
            return "battery.100.bolt"
        }
        switch level {
        case 85...100: return "battery.100"
        case 60..<85:  return "battery.75"
        case 35..<60:  return "battery.50"
        case 15..<35:  return "battery.25"
        default:       return "battery.0"
        }
    }
}

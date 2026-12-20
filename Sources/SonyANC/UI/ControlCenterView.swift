import AppKit
import SwiftUI
import SonyANCCore
import SonyMDRProtocol

private enum HeadphoneArtworkCache {
    private static var cache: [String: NSImage] = [:]

    static func image(for modelName: String) -> NSImage? {
        let normalized = modelName.lowercased()
        let resourceName = normalized.contains("xm5") ? "wh1000xm5" : "wh1000xm4"

        if let cached = cache[resourceName] {
            return cached
        }

        let candidateNames = resourceName == "wh1000xm5"
            ? ["wh1000xm5", "wh1000xm4"]
            : ["wh1000xm4", "WH1000XM4 Background Removed"]

        for name in candidateNames {
            if let path = Bundle.main.path(forResource: name, ofType: "png"),
               let img = NSImage(contentsOfFile: path) {
                cache[resourceName] = img
                return img
            }
            if let resURL = Bundle.main.url(forResource: name, withExtension: "png"),
               let img = NSImage(contentsOf: resURL) {
                cache[resourceName] = img
                return img
            }
        }

        #if DEBUG
        let devPaths = resourceName == "wh1000xm5"
            ? ["Resources/Assets/wh1000xm5.png", "Resources/Assets/wh1000xm4.png"]
            : ["Resources/Assets/wh1000xm4.png", "WH1000XM4 Background Removed.png"]
        for path in devPaths {
            if let img = NSImage(contentsOfFile: path) {
                cache[resourceName] = img
                return img
            }
        }
        #endif
        return nil
    }
}

struct ControlCenterView: View {
    @ObservedObject var controller = SonyHeadphonesController.shared
    @State private var launchOnLogin = LaunchAtLoginManager.isEnabled

    private let darkRedDetail = SonyTheme.accentRed
    private let cardBg = SonyTheme.cardBackground

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 20) {
                headerSection

                Divider()
                    .background(SonyTheme.divider)

                noiseControlSection
                    .disabled(controller.connectionStatus != .connected)
                    .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)

                Divider()
                    .background(SonyTheme.divider)

                EqualizerView(controller: controller)
                    .disabled(controller.connectionStatus != .connected)
                    .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)

                Divider()
                    .background(SonyTheme.divider)

                hardwareAndSystemSection
            }
            .padding(20)
        }
        .accentColor(darkRedDetail)
        .onAppear {
            self.launchOnLogin = LaunchAtLoginManager.isEnabled
        }
        .background(
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow).ignoresSafeArea()
        )
    }

    // MARK: - Header Section

    private var headerSection: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 16) {
                VStack(spacing: 3) {
                    Text(formattedModelName)
                        .font(.custom("Helvetica Neue", size: 18).weight(.bold))
                        .foregroundColor(.primary)
                    Text("Wireless Noise Canceling Stereo Headset")
                        .font(.custom("Helvetica Neue", size: 11).weight(.regular))
                        .foregroundColor(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)

                ZStack {
                    if let image = HeadphoneArtworkCache.image(for: controller.modelName) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 230, height: 230)
                            .shadow(color: darkRedDetail.opacity(0.35), radius: 20, x: 0, y: 6)
                    } else {
                        HeadphoneSilhouette()
                            .stroke(darkRedDetail, lineWidth: 2.5)
                            .frame(width: 170, height: 170)
                            .shadow(color: darkRedDetail.opacity(0.6), radius: 16, x: 0, y: 0)
                    }
                }
                .frame(width: 240, height: 230)
                .frame(maxWidth: .infinity, alignment: .center)

                // Battery Gauge & Connection Info
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.08), lineWidth: 3.5)
                            .frame(width: 38, height: 38)

                        if controller.connectionStatus == .connected, let level = controller.batteryLevel {
                            Circle()
                                .trim(from: 0.0, to: Double(level) / 100.0)
                                .stroke(SonyTheme.batteryColor(for: level), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                                .frame(width: 38, height: 38)
                                .rotationEffect(.degrees(-90))

                            HStack(spacing: 1) {
                                if controller.isCharging {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundColor(.green)
                                }
                                Text("\(level)%")
                                    .font(.custom("Helvetica Neue", size: 9.5).weight(.bold))
                                    .foregroundColor(.primary)
                            }
                        } else {
                            Text("—")
                                .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                                .foregroundColor(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(connectionStatusLabel)
                            .font(.custom("Helvetica Neue", size: 12).weight(.bold))
                            .foregroundColor(.primary)
                        HStack(spacing: 6) {
                            Text(formattedModelName)
                                .font(.custom("Helvetica Neue", size: 10).weight(.regular))
                                .foregroundColor(.secondary)

                            if controller.connectionStatus == .connected, !controller.activeCodec.isEmpty {
                                codecBadge(controller.activeCodec.uppercased())
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // Top-Right Action Stack: Turn Off, Reconnect, NC Optimizer
            VStack(spacing: 12) {
                Button(action: {
                    controller.sendPowerOff()
                }) {
                    ZStack {
                        Circle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 36, height: 36)
                        Image(systemName: "power")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.red)
                    }
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(controller.connectionStatus != .connected)
                .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)
                .help("Turn Off Headphones")

                Button(action: {
                    controller.connect(showUserAlert: true, forceReconnect: true)
                }) {
                    ZStack {
                        Circle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 36, height: 36)
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)
                    }
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(controller.connectionStatus == .connecting)
                .help("Reconnect Headphones")

                Button(action: {
                    controller.sendOptimizerCommand()
                }) {
                    ZStack {
                        Circle()
                            .fill(controller.isOptimizing ? SonyTheme.tealAccent.opacity(0.18) : Color.primary.opacity(0.08))
                            .frame(width: 36, height: 36)
                        if controller.isOptimizing {
                            ProgressView()
                                .scaleEffect(0.6)
                        } else {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(SonyTheme.tealAccent)
                        }
                    }
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(controller.connectionStatus != .connected)
                .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)
                .help(controller.isOptimizing ? "Cancel NC Optimizer (⌃⌥O)" : "Start NC Optimizer (⌃⌥O)")

                AppInfoButton(circleSize: 36, iconSize: 14)
            }
        }
        .padding(.bottom, 6)
    }

    // MARK: - Noise Control Section

    private var noiseControlSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HeaderLabel(title: "Noise Control Mode")

            HStack(spacing: 8) {
                ModeTabButton(title: "Noise Cancelling", isActive: controller.currentMode == .anc, accentColor: darkRedDetail) {
                    controller.sendModeCommand(mode: .anc)
                }
                .help("Noise Cancelling (⌃⌥A toggles ANC / Ambient)")
                ModeTabButton(title: "Ambient Sound", isActive: controller.currentMode == .ambient, accentColor: darkRedDetail) {
                    controller.sendModeCommand(mode: .ambient)
                }
                .help("Ambient Sound (⌃⌥A toggles ANC / Ambient)")
                ModeTabButton(title: "Off", isActive: controller.currentMode == .off, accentColor: darkRedDetail) {
                    controller.sendModeCommand(mode: .off)
                }
            }
            .frame(height: 36)

            if controller.currentMode == .ambient {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ambient Sound Level")
                        .font(.custom("Helvetica Neue", size: 10).weight(.bold))
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)

                    DiscreteAmbientSlider(
                        value: Binding(
                            get: { max(1, min(20, controller.ambientVolume)) },
                            set: { controller.ambientVolume = max(1, min(20, $0)) }
                        ),
                        darkRedDetail: darkRedDetail
                    ) { newVol, isDragging in
                        controller.sendModeCommand(mode: .ambient, volume: newVol, isDragging: isDragging)
                    }

                    Toggle("Focus on Voice", isOn: Binding(
                        get: { controller.voiceFocus },
                        set: { controller.sendModeCommand(mode: .ambient, voice: $0) }
                    ))
                    .toggleStyle(CheckboxToggleStyle(tint: darkRedDetail))
                    .font(.custom("Helvetica Neue", size: 11).weight(.regular))
                }
                .padding(10)
                .background(cardBg)
                .cornerRadius(8)
            }
        }
    }

    // MARK: - Hardware Features & System Section

    private var hardwareAndSystemSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HeaderLabel(title: "Hardware Features & System")

            VStack(spacing: 8) {
                VStack(spacing: 8) {
                // Row 1: Sony DSEE Extreme
                SettingRowCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sony DSEE Extreme upscaling")
                                .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                .foregroundColor(.primary)
                            Text("Restores high-range sound lost in compression")
                                .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 12)
                        Toggle("", isOn: Binding(
                            get: { controller.dseeEnabled },
                            set: { controller.sendDSEECommand(enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: darkRedDetail))
                    }
                }

                // Row 2: Automatic Power Off
                SettingRowCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatic Power Off")
                                .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                .foregroundColor(.primary)
                            Text("Turn off headphones when idle or taken off")
                                .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 12)
                        Picker("", selection: Binding(
                            get: { controller.autoPowerOffIndex },
                            set: { controller.sendAutoPowerOffCommand(index: $0) }
                        )) {
                            ForEach(AutoPowerOffOption.allCases) { option in
                                Text(option.displayName).tag(option.rawValue)
                            }
                        }
                        .pickerStyle(MenuPickerStyle())
                        .frame(width: 135)
                    }
                }

                // Row 3: Touch Sensor Control Panel
                SettingRowCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Touch Sensor Control Panel")
                                .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                .foregroundColor(.primary)
                            Text("Enable right ear-cup touch gesture surface")
                                .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 12)
                        Toggle("", isOn: Binding(
                            get: { controller.touchSensorEnabled },
                            set: { controller.sendTouchSensorCommand(enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: darkRedDetail))
                    }
                }

                // Row 4: Speak-to-Chat
                SettingRowCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Speak-to-Chat")
                                .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                .foregroundColor(.primary)
                            Text("Auto-pause music & switch to Ambient when speaking")
                                .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 12)
                        Toggle("", isOn: Binding(
                            get: { controller.speakToChatEnabled },
                            set: { controller.sendSpeakToChatCommand(enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: darkRedDetail))
                    }
                }

                // Row 5: Multipoint (2 Devices)
                SettingRowCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Connect to 2 devices simultaneously")
                                    .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                    .foregroundColor(.primary)

                                Text(controller.multipointEnabled ? "Dual Device (AAC)" : "Single Device")
                                    .font(.custom("Helvetica Neue", size: 8.5).weight(.bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(controller.multipointEnabled ? Color.secondary.opacity(0.12) : darkRedDetail.opacity(0.16))
                                    .foregroundColor(controller.multipointEnabled ? .secondary : darkRedDetail)
                                    .cornerRadius(4)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .stroke(controller.multipointEnabled ? Color.secondary.opacity(0.18) : darkRedDetail.opacity(0.35), lineWidth: 0.8)
                                    )
                            }

                            if controller.multipointEnabled {
                                Text("Dual-device mode active. Audio operates in AAC/SBC (LDAC disabled by Sony DSP limitation).")
                                    .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                    .foregroundColor(.secondary)
                            } else {
                                Text("Single-device mode active. Enables Sound Quality Priority without multipoint DSP restrictions.")
                                    .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer(minLength: 12)
                        Toggle("", isOn: Binding(
                            get: { controller.multipointEnabled },
                            set: { controller.sendMultipointCommand(enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: darkRedDetail))
                    }
                }

                // Row 7: Bluetooth Connection Quality
                SettingRowCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Bluetooth Connection Quality")
                                    .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                    .foregroundColor(.primary)

                                if controller.connectionStatus == .connected, !controller.activeCodec.isEmpty {
                                codecBadge(controller.activeCodec.uppercased())
                            }
                            }

                            if controller.soundQualityPrior {
                                if controller.multipointEnabled {
                                    Text("Sound Quality Priority selected, but Dual-Device mode restricts protocol to AAC.")
                                        .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                        .foregroundColor(.secondary)
                                } else {
                                    Text("Priority on Sound Quality — Highest available bitrate (AAC on macOS; LDAC up to 990 kbps on supported hosts).")
                                        .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                        .foregroundColor(.secondary)
                                }
                            } else {
                                Text("Priority on Stable Connection — Prioritizes connection robustness in congested RF environments (AAC/SBC).")
                                    .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer(minLength: 12)
                        Picker("", selection: Binding(
                            get: { controller.soundQualityPrior },
                            set: { controller.sendSoundQualityModeCommand(prioritizeQuality: $0) }
                        )) {
                            Text("Priority on Sound Quality").tag(true)
                            Text("Priority on Stable Connection").tag(false)
                        }
                        .pickerStyle(MenuPickerStyle())
                        .frame(width: 195)
                    }
                }
                }
                .disabled(controller.connectionStatus != .connected)
                .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)

                // Row 8: Connected Device Info (from live Table 2 telemetry)
                if controller.connectionStatus == .connected, !controller.connectedDeviceInfo.isEmpty {
                    SettingRowCard {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Connected Device")
                                    .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                    .foregroundColor(.primary)
                                Text("Active Bluetooth audio target(s)")
                                    .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                    .foregroundColor(.secondary)
                            }
                            Spacer(minLength: 12)
                            Text(controller.connectedDeviceInfo)
                                .font(.custom("Helvetica Neue", size: 11).weight(.semibold))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }

                // Row 9: Launch at Login
                SettingRowCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Launch app automatically at login")
                                .font(.custom("Helvetica Neue", size: 11.5).weight(.bold))
                                .foregroundColor(.primary)
                            Text("Start SonyANC background agent on macOS boot")
                                .font(.custom("Helvetica Neue", size: 9.5).weight(.regular))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 12)
                        Toggle("", isOn: Binding(
                            get: { launchOnLogin },
                            set: { newValue in
                                if let errorMessage = LaunchAtLoginManager.setEnabled(newValue) {
                                    launchOnLogin = LaunchAtLoginManager.isEnabled
                                    let alert = NSAlert()
                                    alert.messageText = "Launch at Login"
                                    alert.informativeText = errorMessage
                                    alert.alertStyle = .warning
                                    alert.addButton(withTitle: "OK")
                                    alert.runModal()
                                } else {
                                    launchOnLogin = newValue
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: darkRedDetail))
                    }
                }
            }
        }
    }

    // MARK: - Formatting Helpers

    private var connectionStatusLabel: String {
        switch controller.connectionStatus {
        case .connected: return "Connected"
        case .connecting: return "Connecting..."
        case .disconnected: return "Disconnected"
        }
    }

    private var formattedModelName: String {
        let raw = controller.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "Sony WH-1000XM4" }
        return raw.uppercased().hasPrefix("SONY") ? raw : "Sony \(raw)"
    }

    private func codecBadge(_ codec: String) -> some View {
        let isLDAC = codec == "LDAC"
        return Text(codec)
            .font(.custom("Helvetica Neue", size: 8.5).weight(.bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(isLDAC ? darkRedDetail.opacity(0.16) : Color.secondary.opacity(0.12))
            .foregroundColor(isLDAC ? darkRedDetail : .secondary)
            .cornerRadius(4)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isLDAC ? darkRedDetail.opacity(0.35) : Color.secondary.opacity(0.18), lineWidth: 0.8)
            )
    }
}

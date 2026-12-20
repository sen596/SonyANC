import SwiftUI
import SonyANCCore
import SonyMDRProtocol

struct PopoverView: View {
    @ObservedObject var controller = SonyHeadphonesController.shared
    var onOpenSettings: () -> Void
    var onQuit: () -> Void

    private let darkRedDetail = SonyTheme.accentRed

    var body: some View {
        VStack(spacing: 10) {
            // Top Status Bar: Battery Level, Connection Dot, Model Name, and Codec Badge
            HStack(alignment: .center) {
                HStack(spacing: 4) {
                    if controller.connectionStatus == .connected, let level = controller.batteryLevel {
                        Image(systemName: SonyTheme.batteryIconName(for: level, isCharging: controller.isCharging))
                            .foregroundColor(SonyTheme.batteryColor(for: level))
                            .font(.system(size: 11, weight: .bold))
                        Text("\(level)%")
                            .font(.custom("Helvetica Neue", size: 10.5).weight(.bold))
                            .foregroundColor(.primary)
                    } else {
                        Image(systemName: "battery.0")
                            .foregroundColor(.secondary)
                            .font(.system(size: 11, weight: .bold))
                        Text("—")
                            .font(.custom("Helvetica Neue", size: 10.5).weight(.bold))
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 4) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6, height: 6)
                    Text(controller.modelName.isEmpty ? "WH-1000XM4" : controller.modelName)
                        .font(.custom("Helvetica Neue", size: 10).weight(.medium))
                        .foregroundColor(.secondary)
                }

                if controller.multipointEnabled {
                    HStack(spacing: 2.5) {
                        Image(systemName: "link")
                            .font(.system(size: 7.5, weight: .bold))
                        Text("2 DEVS")
                            .font(.custom("Helvetica Neue", size: 7.5).weight(.bold))
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.12))
                    .foregroundColor(darkRedDetail)
                    .cornerRadius(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.secondary.opacity(0.18), lineWidth: 0.8)
                    )
                }

                if controller.connectionStatus == .connected, !controller.activeCodec.isEmpty {
                    let codecUpper = controller.activeCodec.uppercased()
                    let isLDAC = codecUpper == "LDAC"
                    Text(codecUpper)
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
            .padding(.horizontal, 2)
            .padding(.bottom, 2)

            // Mode Selectors (ANC, AMBIENT, OFF)
            HStack(spacing: 8) {
                ModeButton(title: "ANC", isActive: controller.currentMode == .anc, activeColor: darkRedDetail) {
                    controller.sendModeCommand(mode: .anc)
                }
                .help("Noise Cancelling (⌃⌥A toggles ANC / Ambient)")
                ModeButton(title: "AMBIENT", isActive: controller.currentMode == .ambient, activeColor: darkRedDetail) {
                    controller.sendModeCommand(mode: .ambient)
                }
                .help("Ambient Sound (⌃⌥A toggles ANC / Ambient)")
                ModeButton(title: "OFF", isActive: controller.currentMode == .off, activeColor: darkRedDetail) {
                    controller.sendModeCommand(mode: .off)
                }
            }
            .frame(height: 34)
            .disabled(controller.connectionStatus != .connected)
            .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)

            // Ambient Sound Settings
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
                .padding(8)
                .background(Color.primary.opacity(0.04))
                .cornerRadius(8)
                .disabled(controller.connectionStatus != .connected)
                .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)
            }

            Divider()
                .background(SonyTheme.divider)

            // Footer Row 1: Turn Off | Reconnect | Optimizer
            HStack(spacing: 8) {
                Button(action: {
                    controller.sendPowerOff()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "power")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.red)
                        Text("Turn Off")
                            .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                            .foregroundColor(.primary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(8)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(controller.connectionStatus != .connected)
                .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)
                .help("Turn off headphones")

                Button(action: {
                    controller.connect(showUserAlert: true, forceReconnect: true)
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.primary)
                        Text(controller.connectionStatus == .connecting ? "Connecting..." : "Reconnect")
                            .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(8)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(controller.connectionStatus == .connecting)

                Button(action: {
                    controller.sendOptimizerCommand()
                }) {
                    HStack(spacing: 3) {
                        if controller.isOptimizing {
                            ProgressView()
                                .scaleEffect(0.5)
                        } else {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(SonyTheme.tealAccent)
                            Text("Optimizer")
                                .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(controller.isOptimizing ? SonyTheme.tealAccent.opacity(0.16) : Color.primary.opacity(0.06))
                    .cornerRadius(8)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(controller.connectionStatus != .connected)
                .opacity(controller.connectionStatus == .connected ? 1.0 : 0.5)
                .help(controller.isOptimizing ? "Cancel NC Optimizer (⌃⌥O)" : "Start NC Optimizer (⌃⌥O)")
            }
            .frame(height: 34)

            // Footer Row 2: Open Control Center + Info
            HStack(spacing: 8) {
                Button(action: onOpenSettings) {
                    HStack {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11))
                            .foregroundColor(darkRedDetail)
                        Text("Open Control Center")
                            .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                            .foregroundColor(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Color.primary.opacity(0.04))
                    .cornerRadius(8)
                }
                .buttonStyle(PlainButtonStyle())

                AppInfoButton(circleSize: 32, iconSize: 13)
            }

            // Footer Row 3: Quit
            Button(action: onQuit) {
                Text("Quit Sony Control")
                    .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(8)
            }
            .buttonStyle(PlainButtonStyle())
            .frame(height: 32)
        }
        .padding(14)
        .frame(width: 330)
        .background(
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            }
        )
        .cornerRadius(16)
    }

    private var statusDotColor: Color {
        switch controller.connectionStatus {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .gray
        }
    }
}

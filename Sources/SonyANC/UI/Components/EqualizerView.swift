import AppKit
import SwiftUI
import SonyANCCore
import SonyMDRProtocol

/// 5-Band Graphic Equalizer + Clear Bass control section with preset profile management.
struct EqualizerView: View {
    @ObservedObject var controller: SonyHeadphonesController

    private let darkRedDetail = SonyTheme.accentRed
    private let cardBg = SonyTheme.cardBackground
    private let bandLabels = ["400", "1k", "2.5k", "6.3k", "16k"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                HeaderLabel(title: "Equalizer")
                Spacer()

                Menu {
                    Section(header: Text("Built-in Presets")) {
                        ForEach(controller.savedPresets.filter { $0.isBuiltIn }) { profile in
                            Button(action: {
                                controller.applyPresetProfile(profile)
                            }) {
                                HStack {
                                    Text(profile.name)
                                    if controller.selectedPresetName == profile.name {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    let customPresets = controller.savedPresets.filter { !$0.isBuiltIn }
                    if !customPresets.isEmpty {
                        Section(header: Text("My Saved Presets")) {
                            ForEach(customPresets) { profile in
                                Menu {
                                    Button("Apply '\(profile.name)'") {
                                        controller.applyPresetProfile(profile)
                                    }
                                    Button("Rename...") {
                                        openRenamePresetAlert(oldName: profile.name)
                                    }
                                    Button("Delete Preset") {
                                        controller.deletePresetProfile(name: profile.name)
                                    }
                                } label: {
                                    HStack {
                                        Text(profile.name)
                                        if controller.selectedPresetName == profile.name {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .bold))
                        Text("Preset: \(controller.selectedPresetName)")
                            .font(.custom("Helvetica Neue", size: 12).weight(.bold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(darkRedDetail.opacity(0.18))
                    .cornerRadius(7)
                }
                .menuStyle(BorderlessButtonMenuStyle())

                Button(action: {
                    openSavePresetAlert()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 11, weight: .bold))
                        Text("Save Preset")
                            .font(.custom("Helvetica Neue", size: 12).weight(.bold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.08))
                    .cornerRadius(7)
                }
                .buttonStyle(PlainButtonStyle())
            }

            HStack(spacing: 4) {
                scaleAxisColumn(zeroLabel: "0 dB", alignment: .trailing)

                HStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { bandIdx in
                        let rawVal = controller.eqBands[safe: bandIdx] ?? 0
                        let clampedVal = max(-10, min(10, rawVal))

                        VStack(spacing: 6) {
                            ZStack(alignment: .center) {
                                eqTickMarks(majorWidth: 14, minorWidth: 8, zeroWidth: 20)

                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color.primary.opacity(0.14))
                                    .frame(width: 4, height: 180)

                                let offset = (CGFloat(clampedVal) / 10.0) * 85.0
                                Circle()
                                    .fill(darkRedDetail)
                                    .frame(width: 16, height: 16)
                                    .shadow(color: darkRedDetail.opacity(0.4), radius: 4)
                                    .offset(y: -offset)
                            }
                            .frame(height: 180)
                            .frame(maxWidth: .infinity)
                            .background(Color.primary.opacity(0.001))
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { val in
                                let pct = 1.0 - (val.location.y / 180.0)
                                let boundedVal = min(max(pct, 0.0), 1.0)
                                let gain = Int(round(boundedVal * 20.0)) - 10
                                guard gain != clampedVal else { return }

                                var bands = Array(controller.eqBands.prefix(5))
                                while bands.count < 5 { bands.append(0) }
                                bands[bandIdx] = gain
                                let cb = controller.eqBands[safe: 5] ?? 0
                                controller.sendEqualizerCommand(bands: bands, clearBass: cb)
                            })

                            Text(bandLabels[safe: bandIdx] ?? "")
                                .font(.custom("Helvetica Neue", size: 10).weight(.bold))
                                .foregroundColor(.secondary)

                            Text(gainLabel(clampedVal))
                                .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                                .foregroundColor(darkRedDetail)
                        }
                    }
                }

                Divider()
                    .padding(.horizontal, 4)

                // Clear Bass Sub-Bass Slider
                let rawCB = controller.eqBands[safe: 5] ?? 0
                let clampedCB = max(-10, min(10, rawCB))

                VStack(spacing: 6) {
                    ZStack(alignment: .center) {
                        eqTickMarks(majorWidth: 16, minorWidth: 10, zeroWidth: 24)

                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.primary.opacity(0.14))
                            .frame(width: 5, height: 180)

                        let offset = (CGFloat(clampedCB) / 10.0) * 85.0
                        Circle()
                            .fill(darkRedDetail)
                            .frame(width: 16, height: 16)
                            .shadow(color: darkRedDetail.opacity(0.4), radius: 4)
                            .offset(y: -offset)
                    }
                    .frame(height: 180)
                    .frame(maxWidth: .infinity)
                    .background(Color.primary.opacity(0.001))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { val in
                        let pct = 1.0 - (val.location.y / 180.0)
                        let boundedVal = min(max(pct, 0.0), 1.0)
                        let gain = Int(round(boundedVal * 20.0)) - 10
                        guard gain != clampedCB else { return }

                        var bands = Array(controller.eqBands.prefix(5))
                        while bands.count < 5 { bands.append(0) }
                        controller.sendEqualizerCommand(bands: bands, clearBass: gain)
                    })

                    Text("CLEAR BASS")
                        .font(.custom("Helvetica Neue", size: 8.5).weight(.bold))
                        .foregroundColor(.secondary)

                    Text(gainLabel(clampedCB))
                        .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                        .foregroundColor(darkRedDetail)
                }

                scaleAxisColumn(zeroLabel: "0", alignment: .leading)
            }
            .padding(12)
            .background(cardBg)
            .cornerRadius(10)
        }
    }

    private func scaleAxisColumn(zeroLabel: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text("+10").font(.custom("Helvetica Neue", size: 11).weight(.bold)).foregroundColor(darkRedDetail)
            Spacer()
            Text("+5").font(.custom("Helvetica Neue", size: 9.5).weight(.medium)).foregroundColor(.secondary)
            Spacer()
            Text(zeroLabel).font(.custom("Helvetica Neue", size: 11).weight(.bold)).foregroundColor(darkRedDetail)
            Spacer()
            Text("-5").font(.custom("Helvetica Neue", size: 9.5).weight(.medium)).foregroundColor(.secondary)
            Spacer()
            Text("-10").font(.custom("Helvetica Neue", size: 11).weight(.bold)).foregroundColor(darkRedDetail)
        }
        .frame(height: 180)
        .padding(.bottom, 28)
    }

    private func eqTickMarks(majorWidth: CGFloat, minorWidth: CGFloat, zeroWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<21, id: \.self) { tickIdx in
                let val = 10 - tickIdx
                Rectangle()
                    .fill(val == 0 ? darkRedDetail.opacity(0.95) : (val % 5 == 0 ? Color.primary.opacity(0.4) : Color.primary.opacity(0.12)))
                    .frame(width: val == 0 ? zeroWidth : (val % 5 == 0 ? majorWidth : minorWidth), height: val == 0 ? 1.5 : 1)
                if tickIdx < 20 {
                    Spacer()
                }
            }
        }
        .frame(height: 180)
    }

    private func gainLabel(_ val: Int) -> String {
        val > 0 ? "+\(val)" : "\(val)"
    }

    // MARK: - Preset Save / Rename Alerts

    private func openSavePresetAlert() {
        let alert = NSAlert()
        alert.messageText = "Save Custom Equalizer Preset"
        alert.informativeText = "Enter a unique name for your custom EQ profile:"
        alert.addButton(withTitle: "Save Profile")
        alert.addButton(withTitle: "Cancel")

        let inputTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        inputTextField.placeholderString = "e.g. Bass Boost Extreme"
        alert.accessoryView = inputTextField

        if alert.runModal() == .alertFirstButtonReturn {
            let name = inputTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }

            let cb = controller.eqBands[safe: 5] ?? 0
            let bands5 = Array(controller.eqBands.prefix(5))
            let result = controller.saveCustomPresetProfile(name: name, bands: bands5, clearBass: cb)
            if result == .conflictWithBuiltIn {
                presentConflictAlert(
                    title: "Reserved Preset Name",
                    message: "'\(name)' matches a built-in Sony preset name. Please choose a different name."
                )
            }
        }
    }

    private func openRenamePresetAlert(oldName: String) {
        let alert = NSAlert()
        alert.messageText = "Rename Preset Profile"
        alert.informativeText = "Enter new name for '\(oldName)':"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")

        let inputTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        inputTextField.stringValue = oldName
        alert.accessoryView = inputTextField

        if alert.runModal() == .alertFirstButtonReturn {
            let newName = inputTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty && newName != oldName else { return }

            let result = controller.renameCustomPresetProfile(oldName: oldName, newName: newName)
            if result == .conflictWithBuiltIn || result == .duplicateName {
                presentConflictAlert(
                    title: "Preset Name Unavailable",
                    message: "A preset named '\(newName)' already exists. Please choose a unique name."
                )
            }
        }
    }

    private func presentConflictAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

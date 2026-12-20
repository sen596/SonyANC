# AGENTS.md — SonyANC Engineering Handbook

This file provides high-signal context for AI coding agents and human contributors working in this repository.

## Project Overview

**SonyANC** is a native macOS menu bar & Control Center app (`Swift 5.8+`, `SwiftUI` + `AppKit`, zero external dependencies) for controlling Sony **WH-1000XM4** (and compatible Sony MDR V1/V2 headsets) directly over Bluetooth RFCOMM.

## Architecture & Module Boundaries

`Package.swift` enforces strict SwiftPM target boundaries:

1. **`Sources/SonyMDRProtocol/`** (`SonyMDRProtocol` library — pure `Foundation` only):
   - `SonyCommand.swift`: Domain enums, `SonyProtocolVersion`, `SonyDataType`, `AutoPowerOffOption`, `SonyTable1Opcode`, `SonyTable2Opcode`.
   - `SonyPacketFraming.swift`: Wire framing (`0x3e` / `0x3c`), byte escaping (`0x3d` + `0x2c/0x2d/0x2e`), 8-bit sum checksum, stream defragmentation + corrupt-preamble resync.
   - `SonyPayloadParser.swift`: Crash-safe pure decoders for every V1 and V2 telemetry message.
   - `SonyCommandBuilder.swift`: Stateless V1/V2 command payload builders.
   - **Rule**: Never import `AppKit`, `SwiftUI`, `Cocoa`, or `IOBluetooth` in `SonyMDRProtocol`.

2. **`Sources/SonyANCCore/`** (`SonyANCCore` library — depends on `SonyMDRProtocol`):
   - `Bluetooth/BluetoothTransport.swift`: `BluetoothTransport` protocol + `MockBluetoothTransport` for offline testing.
   - `Bluetooth/IOBluetoothTransport.swift`: `IOBluetoothRFCOMMChannel` implementation running I/O on a dedicated serial `ioQueue`.
   - `Controller/EQPresetProfile.swift`: Built-in and custom EQ preset models.
   - `Controller/SonyHeadphonesController.swift`: Observable state machine, ACK/sequence coordination, retransmission deduplication, wear-detection 3-guard playback automation, EQ preset CRUD.
   - `System/TelemetryLogger.swift`, `SystemMediaController.swift`, `LaunchAtLoginManager.swift`.
   - **Rule**: Never import `SwiftUI` in `SonyANCCore`.

3. **`Sources/SonyANC/`** (`SonyANC` executable — depends on `SonyANCCore`, `SonyMDRProtocol`):
   - `main.swift`, `App/AppDelegate.swift`, `App/MenuBarManager.swift`.
   - `UI/`: `ControlCenterView.swift`, `PopoverView.swift`, `Components/`, `Theme/`.

4. **`Tests/SonyANCTestRunner/`**:
   - Standalone executable test suite (`SonyANCTestRunner`) using `MockBluetoothTransport` and `MockMediaController` so tests pass even in Command Line Tools environments without Xcode/`xctest`.

## Canonical Commands

`make test`, `make build`, and `make build-universal` automatically use SwiftPM when Xcode is installed and fall back to modular `swiftc` (`scripts/clt_build.sh`) on Command Line Tools–only Macs, while `Package.swift` provides full Xcode / SourceKit-LSP / CI SwiftPM support.

```bash
make test              # Runs ./scripts/test.sh (SwiftPM or modular CLT swiftc)
make build             # Builds native SonyANC.app bundle
make build-universal   # Builds Universal (arm64 + x86_64) SonyANC.app bundle
make run               # Builds and opens SonyANC.app
make clean             # Removes SonyANC.app, .build/, and release archives
```

## Non-Negotiable Invariants

- **Sony MDR Byte Escaping**: `0x3c -> 0x3d 0x2c`, `0x3d -> 0x3d 0x2d`, `0x3e -> 0x3d 0x2e` (decimal 44/45/46). Never revert to `0x60/0x61/0x62`.
- **Battery Scale**: WH-1000XM4 sends raw percentages `0...100` (`0x0a == 10%`). Never multiply values `<= 10` by `10`.
- **ACK & Sequence Alternation**: Every incoming `DATA_MDR` (`12`) and `DATA_MDR_NO2` (`14`) frame must be acknowledged with `dataType: 1, seq: 1 - (receivedSeq & 1)`. Deduplicate identical `(dataType, seq, payload)` retransmissions before triggering side effects (like media pause/play).
- **Thread Safety**:
  - `@Published` properties and `Timer`s on `SonyHeadphonesController` must only mutate/schedule on `DispatchQueue.main`.
  - Protocol `toggleState`, `streamBuffer`, and deduplication state are serialized on `protocolQueue`.
  - `IOBluetoothRFCOMMChannel.writeSync` runs strictly on `IOBluetoothTransport.ioQueue` — never on the main thread.
- **Zero-Width Geometry Safety**: Always guard `usableWidth` with `max(1, ...)` inside SwiftUI `GeometryReader` before dividing or converting to `Int`.
- **No Unbounded Logs or Repeated Disk Image Loads**: All file logging goes through `TelemetryLogger.shared` (2 MB auto-rotation); UI artwork must be cached.

## Adding a New Headphone Feature

1. Add opcode(s) to `SonyCommand.swift`, builder to `SonyCommandBuilder.swift`, and pure parser to `SonyPayloadParser.swift`.
2. Add unit tests for both V1/V2 wire bytes and edge cases in `Tests/SonyANCTestRunner/main.swift`.
3. Wire state & control method in `SonyHeadphonesController.swift` + integration test using `MockBluetoothTransport`.
4. Add UI controls in `Sources/SonyANC/UI/` using `SonyTheme` tokens, then run `make test && swift build`.

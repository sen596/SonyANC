# Contributing to SonyANC

Thank you for your interest in contributing to **SonyANC**! Please follow the guidelines below to keep the codebase clean, deterministic, and easy for both humans and AI agents to navigate.

---

## 🏛️ Architectural Principles

1. **SwiftPM-Enforced Module Separation**:
   - `Sources/SonyMDRProtocol/`: Pure `Foundation` only — wire framing, byte escaping, checksums, command builders, and payload parsers. **No `AppKit`, `SwiftUI`, or `IOBluetooth` imports.**
   - `Sources/SonyANCCore/`: Transport abstractions (`BluetoothTransport`, `IOBluetoothTransport`), `SonyHeadphonesController`, and macOS system services (`SystemMediaController`, `LaunchAtLoginManager`, `TelemetryLogger`).
   - `Sources/SonyANC/`: AppKit menu bar lifecycle (`MenuBarManager`, `AppDelegate`) and SwiftUI presentation (`ControlCenterView`, `PopoverView`, `Components/`, `Theme/`).

2. **Zero External Dependencies**:
   - Rely exclusively on standard Apple frameworks (`Foundation`, `AppKit`, `SwiftUI`, `IOBluetooth`, `ServiceManagement`, `Carbon`, `os.log`).

3. **Thread Safety & Memory Hygiene**:
   - Mutate `@Published` properties and schedule `Timer`s strictly on `DispatchQueue.main`.
   - Never capture `self` strongly in async closures or timers — use `[weak self]`.
   - Never perform synchronous Bluetooth writes on the main thread (`IOBluetoothTransport` serializes I/O on `ioQueue`).
   - Avoid force unwraps (`!`) and unchecked array indexing (`payload[i]` without checking `payload.count`).

---

## 🛠️ Development Workflow

### Prerequisites
- macOS 12.0 or later
- Swift 5.8+ (Xcode or Command Line Tools)

### Commands

`make test`, `make build`, and `make build-universal` automatically use SwiftPM when Xcode is installed and fall back to modular `swiftc` (`scripts/clt_build.sh`) on Command Line Tools–only Macs. `Package.swift` also supports Xcode, SourceKit-LSP, and CI SwiftPM builds directly.

```bash
# Run automated protocol & controller tests
make test

# Build native .app bundle
make build

# Build Universal (arm64 + x86_64) .app bundle
make build-universal
```

---

## 🔬 Adding Protocol Features

1. Update `SonyCommand.swift`, `SonyCommandBuilder.swift`, and `SonyPayloadParser.swift` in `Sources/SonyMDRProtocol/`.
2. Document the V1/V2 wire layout in `docs/PROTOCOL.md`.
3. Add unit and controller integration tests in `Tests/SonyANCTestRunner/main.swift` using `MockBluetoothTransport`.
4. Ensure `make test && swift build` passes with zero errors or warnings.

---

## 📝 Pull Request Checklist

- [ ] Code compiles cleanly via `swift build` and `make build-universal` with zero warnings.
- [ ] `make test` passes (`0 failed`).
- [ ] Protocol changes are documented in `docs/PROTOCOL.md`.
- [ ] Commits follow Conventional Commits (`feat:`, `fix:`, `refactor:`, `docs:`, `test:`).

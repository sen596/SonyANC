# SonyANC — Native macOS Controller for Sony WH-1000XM4 & MDR Headphones

<div align="center">

![macOS Version](https://img.shields.io/badge/macOS-12.0%2B-blue?logo=apple&style=flat-square)
![Architecture](https://img.shields.io/badge/Architecture-Universal%20(Apple%20Silicon%20%2B%20Intel)-purple?style=flat-square)
![Language](https://img.shields.io/badge/Swift-5.8%2B-orange?logo=swift&style=flat-square)
![UI Framework](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-red?style=flat-square)
![Bluetooth](https://img.shields.io/badge/Bluetooth-IOBluetooth%20RFCOMM-007AFF?logo=bluetooth&style=flat-square)
![Tests](https://img.shields.io/badge/Unit%20Tests-33%20Passed%20%7C%200%20Failed-success?style=flat-square)
![License](https://img.shields.io/badge/License-Apache%202.0-blue?style=flat-square)

**Ditch the phone app.** SonyANC brings native macOS menu bar & Control Center control to your **Sony WH-1000XM4** (and compatible Sony MDR V1/V2 headphones) — zero Electron, zero bloat, zero external dependencies.

> **Why SonyANC?** Sony's official *Sound Connect* mobile app feels cluttered and forces you to grab your phone just to adjust your headphones while working at your Mac. **SonyANC** fills that gap by combining full hardware functionality with an original, user-focused interface grounded in modern **Human-Computer Interaction (HCI), UI, and UX principles** — giving you effortless, distraction-free control right from your desktop.
>
> **Authorship:** Concept and interface are completely designed by **sen_596**. AI tools were used solely to assist with coding implementation and protocol reverse engineering.

[Features](#-features) •
[Roadmap](#-roadmap) •
[Supported Headphones](#-supported-headphones) •
[Architecture](#-system-architecture) •
[Protocol Spec](docs/PROTOCOL.md) •
[Build & Run](#-build--development) •
[Support](#-support-the-project)

</div>

---

> **Disclaimer:** **SonyANC** is an unofficial, independent, open-source utility created for interoperability with Sony headphones on macOS. It is **not** affiliated with, endorsed by, or sponsored by Sony Corporation. *Sony*, *WH-1000XM4*, *DSEE Extreme*, and *Speak-to-Chat* are trademarks of Sony Corporation.

---

## 📸 Screenshots

| Control Center | Equalizer & Settings | Menu Bar |
| :---: | :---: | :---: |
| ![SonyANC Control Center](docs/images/control-center.png) | ![SonyANC Equalizer & Settings](docs/images/equalizer.png) | ![SonyANC Menu Bar Popover](docs/images/menu-bar.png) |

---

## ✨ Features

- **Menu Bar Popover & Full Control Center** — Native SwiftUI + AppKit interface with Light & Dark Mode support and zero-lag controls.
- **Noise Control & Ambient Sound** — Instant switching between **Noise Cancelling**, **Ambient Sound** (1–20 discrete slider + *Focus on Voice*), and **Off**.
- **5-Band Graphic Equalizer + Clear Bass** — Built-in Sony presets plus custom preset save, rename, and delete persisted locally.
- **Live Connected Device View** — Displays currently connected Bluetooth audio target(s) directly from Table 2 headphone telemetry (no MAC addresses stored).
- **Power & Hardware Settings** — **DSEE Extreme**, **Speak-to-Chat**, **Touch Sensor Panel**, **Auto Power Off**, **Multipoint (2 Devices)**, **NC Optimizer**, **Connection Quality Priority**, **Remote Power Off**, and **Launch at Login**.
- **Global Keyboard Shortcuts** — Optional convenience hotkeys registered via macOS (`⌃⌥A` toggles between ANC and Ambient Sound; `⌃⌥O` starts or cancels the NC Optimizer). Both only trigger when your headphones are connected.
- **Honest Battery & Codec Reporting** — Shows real firmware battery percentage (never fakes `100%` offline) and hides unsettled `0x00` codec bytes. *(Note: macOS Bluetooth supports **AAC** and **SBC** only — LDAC is not supported by macOS.)*

---

## 🗺️ Roadmap

- **Wear Detection (Auto-Pause / Auto-Resume)** — The headphone optical sensor events are already received reliably, and a cross-app macOS playback pause/resume pipeline that works reliably across browsers and standalone players (without requiring Accessibility permissions) is planned for a future release.
- **Expanded V2 Headset Support** — Live packet captures and full feature parity for WH-1000XM5, WF-1000XM4/XM5, and WH-CH720N.

---

## 🎧 Supported Headphones

| Model | Protocol | Status |
| :--- | :---: | :--- |
| **WH-1000XM4** | V1 | Fully tested on real hardware |
| **WH-1000XM3** | V1 | Compatible (untested on hardware) |
| **WH-1000XM5, WF-1000XM4, WF-1000XM5, WH-CH720N, WH-CH710N** | V1 / V2 | Experimental (core ANC, EQ, battery, codec, DSEE, APO, Speak-to-Chat; PRs welcome!) |

---

## 🏗️ System Architecture

The codebase is organized as a multi-target **Swift Package** (`Package.swift`) with compiler-enforced module boundaries:

```mermaid
graph TD
    subgraph UI_Layer["SonyANC (Presentation & App Lifecycle)"]
        MB["MenuBarManager & AppDelegate"]
        PV["PopoverView & ControlCenterView"]
        EQ["EqualizerView & DiscreteAmbientSlider"]
        TH["SonyTheme & VisualEffectView"]
        PV --> MB
        PV --> EQ
        PV --> TH
    end

    subgraph Core_Layer["SonyANCCore (Domain, HAL & System Services)"]
        HC["SonyHeadphonesController"]
        BT["BluetoothTransport / IOBluetoothTransport"]
        MC["SystemMediaController (MediaRemote)"]
        LA["LaunchAtLoginManager (SMAppService)"]
        TL["TelemetryLogger (Rotating File + os.log)"]
        HC --> BT
        HC --> MC
        HC --> LA
        HC --> TL
    end

    subgraph Protocol_Layer["SonyMDRProtocol (Pure Foundation)"]
        PF["SonyPacketFraming"]
        PP["SonyPayloadParser"]
        CB["SonyCommandBuilder"]
        SC["SonyCommand"]
    end

    UI_Layer --> Core_Layer
    Core_Layer --> Protocol_Layer
    UI_Layer --> Protocol_Layer
```

### Repository Layout

| Target / Path | Responsibility |
| :--- | :--- |
| [`Sources/SonyMDRProtocol/`](Sources/SonyMDRProtocol/) | Pure `Foundation` wire framing (`0x3e`/`0x3c`, `0x3d` escaping), checksums, command builders, and crash-safe V1/V2 payload decoders. Zero AppKit/IOBluetooth imports. |
| [`Sources/SonyANCCore/`](Sources/SonyANCCore/) | `BluetoothTransport` protocol, `IOBluetoothTransport` (serial `ioQueue`), `SonyHeadphonesController` state machine (with ACK retries & V2 handshake gating), rotating `TelemetryLogger`, `SystemMediaController`, and `LaunchAtLoginManager`. |
| [`Sources/SonyANC/`](Sources/SonyANC/) | macOS app entrypoint, `MenuBarManager` (global hotkeys `⌃⌥A` / `⌃⌥O`, non-activating popover), and SwiftUI Control Center UI. |
| [`Tests/SonyANCTestRunner/`](Tests/SonyANCTestRunner/) | Deterministic 33-suite test runner exercising protocol framing, PII redaction, DoS stream bounds, V1/V2 parsers, and full `SonyHeadphonesController` integration using `MockBluetoothTransport`. |
| [`Resources/`](Resources/) | `Info.plist` template and bundled headphone artwork (`Resources/Assets/wh1000xm4.png`). |
| [`scripts/`](scripts/) | `test.sh` and `build.sh` (`--universal` support for `arm64` + `x86_64`). |
| [`docs/PROTOCOL.md`](docs/PROTOCOL.md) | Complete Sony MDR V1/V2 wire specification and opcode matrix. |

---

## 🔬 Protocol & Engineering Highlights

All payloads are wrapped with start/end delimiters and escaped with `0x3D`:

```text
[0x3E] [Type] [Seq] [Length (4B BE)] [Payload (N Bytes)] [Checksum] [0x3C]
```

- **Byte Escaping**: `0x3C` → `0x3D 0x2C`, `0x3D` → `0x3D 0x2D`, `0x3E` → `0x3D 0x2E`.
- **Host ACKs, Retries & Deduplication**: Incoming `DATA_MDR` (`12`) and `DATA_MDR_NO2` (`14`) frames are acknowledged immediately (`dataType: 1, seq: 1 - (seq & 1)`), duplicate retransmissions are suppressed, and high-level user commands automatically retry up to 2 times if unacknowledged.
- **Paced Initial Queries**: Spaces V1 initial telemetry queries `35ms` apart so hardware replies aren't dropped; gates V2 queries on `INIT_REPLY` (`0x01`) with a short fallback timeout.
- **Thread-Safe Serial RFCOMM I/O**: All `IOBluetoothRFCOMMChannel` writes run on a dedicated serial `ioQueue`, while `@Published` UI state updates strictly on `DispatchQueue.main`.

See [`docs/PROTOCOL.md`](docs/PROTOCOL.md) for the full V1/V2 opcode tables.

---

## 🧪 Automated Testing

Run the full deterministic protocol and controller test suite (no Bluetooth hardware or Xcode required — `make test` automatically uses SwiftPM when Xcode is present or modular `swiftc` via `scripts/clt_build.sh` on Command Line Tools–only Macs):

```bash
make test
```

---

## 🛠️ Build & Development

### System Requirements
- **macOS**: 12.0 (Monterey) or later
- **Architectures**: Apple Silicon (`arm64`) & Intel (`x86_64`)
- **Toolchain**: Swift 5.8+ (Xcode or Apple Command Line Tools)

### Quick Start Commands

```bash
make test              # Run automated unit & integration tests (33 suites)
make build             # Assemble native SonyANC.app bundle
make build-universal   # Assemble Universal (arm64 + x86_64) SonyANC.app bundle
make run               # Build and launch SonyANC.app
make package           # Create Universal release archive (.zip + .sha256)
make install           # Install into /Applications
```

---

## 🤝 Contributing

Contributions — especially live packet captures and testing on **WH-1000XM5 / WH-CH720N / WF-1000XM4 / WF-1000XM5** — are very welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/PROTOCOL.md](docs/PROTOCOL.md) to get started.

---

## ☕ Support the Project

Feel free to download, use, and contribute to the project by leaving a comment with suggestions, helping with testing and improvements, or buying me a coffee ☕️ to support this and many more quality projects to come — all open-sourced to the community. Appreciate it! 🙏

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20on%20Ko--fi-FF5E5B?logo=ko-fi&logoColor=white&style=flat-square)](https://ko-fi.com/sen_596)

Starring the repo ⭐ also helps others discover it!

---

## 📄 License

This project is licensed under the [Apache License 2.0](LICENSE) — see [NOTICE](NOTICE) for attribution details.

---

Enjoy listening to your favorite music! 🎧

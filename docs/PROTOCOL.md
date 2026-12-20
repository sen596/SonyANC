# Sony MDR Protocol Specification (V1 & V2)

This document summarizes the reverse-engineered Sony Multi-Device Remote (MDR) protocol over Bluetooth Classic RFCOMM used by **SonyANC**.

## 1. RFCOMM Service Discovery

| Generation | Typical Devices | RFCOMM Service UUID |
| :--- | :--- | :--- |
| **Protocol V1** | WH-1000XM4, WH-1000XM3 | `96CC203E-5068-46AD-B32D-E316F5E069BA` |
| **Protocol V2** | WH-1000XM5, WH-CH720N, WF-1000XM5 | `956C7B26-D49A-4BA8-B03F-B17D393CB6E2` |

`IOBluetoothTransport` probes V1 UUID first, then V2 UUID, and falls back to service name `"Serial HPC"` on channel `9`.

---

## 2. Wire Packet Framing

Every packet transmitted or received across RFCOMM uses delimiter markers and byte escaping:

```text
+------------+---------------------------------------------+------------+
| START 0x3E | Escaped(Type + Seq + Len(4B BE) + Payload + CRC) | END 0x3C |
+------------+---------------------------------------------+------------+
```

### Frame Fields (Unescaped)

| Offset | Size | Field | Description |
| :--- | :---: | :--- | :--- |
| `0` | 1 B | `dataType` | `0x01` (`ACK`), `0x0C` (`DATA_MDR` Table 1), `0x0E` (`DATA_MDR_NO2` Table 2) |
| `1` | 1 B | `seqNumber` | 1-bit alternating sequence (`0x00` / `0x01`) |
| `2..5` | 4 B | `payloadLength` | Big-endian `UInt32` length of `payload` |
| `6..N` | `N` B | `payload` | Command opcode + arguments |
| `6+N` | 1 B | `checksum` | 8-bit wrapping sum `(&+)` of bytes `0..<(6+N)` |

### Byte Escaping Rules

Any occurrence of `0x3C`, `0x3D`, or `0x3E` inside the unescaped frame body (including header, length, payload, or checksum) is replaced with a 2-byte escape sequence prefixed by `0x3D`:

| Raw Byte | ASCII / Decimal | Escaped Sequence |
| :---: | :---: | :---: |
| `0x3C` | `'<'` (60) | `0x3D 0x2C` (`61, 44`) |
| `0x3D` | `'='` (61) | `0x3D 0x2D` (`61, 45`) |
| `0x3E` | `'>'` (62) | `0x3D 0x2E` (`61, 46`) |

### Host ACKs & Retransmission Handling

- When the headset sends a `DATA_MDR` (`12`) or `DATA_MDR_NO2` (`14`) frame with sequence `s`, the host immediately replies with:
  - `dataType = 1` (`ACK`)
  - `seq = 1 - (s & 1)`
  - `payload = []`
- Because the headset retransmits unacknowledged frames, the host deduplicates consecutive identical `(dataType, seqNumber, payload)` tuples so side effects (such as optical wear-sensor media pause) trigger only once per transition.

---

## 3. Command & Telemetry Matrix

### Power, Device Info & Battery

| Feature | V1 Payload | V2 Payload | Notes |
| :--- | :--- | :--- | :--- |
| **Init Handshake** | — | `00 00` -> `01 ...` | Required on V2 devices before GET queries |
| **Device Info** | `04 01` / `04 02` -> `05 <type> <len> <utf8...>` | Same | `01` = Model Name, `02` = Firmware Version |
| **Battery** | `10 00` -> `11/13 00 <0..100> <chg>` | `22 00` -> `23/25 00 <0..100> <chg>` | Raw percentage `0..100` (e.g. `0x0a == 10%`) |
| **Power Off** | `22 00 01` | `22 00 01` | Powers down headset |

### Noise Cancelling & Ambient Sound Mode (NCASM)

- **V1 (`inquired_type = 0x02`)**:
  - `66 02` -> `67/69 02 <effect> <settingType> <dualSingle> <asmSettingType> <voice> <level>`
  - Set: `[0x68, 0x02, effect (0x00=Off, 0x10=Adjusting, 0x11=Complete), 0x02, dualSingle (0x02=DualNC, 0x00=ASM/Off), 0x01, voice (0/1), level (1..20)]`
- **V2 (`inquired_type = 0x17`)**:
  - `66 17` -> `67/69 17 <notDragging> <effect> <settingType (0=NC,1=ASM)> <voice> <level>`
  - Set: `[0x68, 0x17, notDragging (0/1), effect (0/1), settingType (0/1), voice (0/1), level (1..20)]`

### Equalizer (`0x56 / 0x57 / 0x58 / 0x59`)

- V1 uses `inquired_type = 0x01`; V2 uses `inquired_type = 0x00`.
- Preset select: `[0x58, <inq>, <presetId>, 0x00]`
  - `0x00` Flat/Off, `0x10` Bright, `0x11` Excited, `0x12` Mellow, `0x13` Relaxed, `0x14` Vocal, `0x15` Treble Boost, `0x16` Bass Boost, `0x17` Speech, `0xA0` Manual/Custom
- Custom bands: `[0x58, <inq>, 0xA0, 0x06, clearBass+10, b1+10, b2+10, b3+10, b4+10, b5+10]` (each band in `-10...+10`).
- Telemetry `0x57` / `0x59` can report either `bands_size == 0` (4 bytes) or `bands_size == 6` (10 bytes).

### Auto Power Off (`APO`)

| Option | UI Index | V1 (`0xF7`/`0xF8 0x04`) | V2 (`0x27`/`0x28 0x05`) |
| :--- | :---: | :--- | :--- |
| Off (Never) | `0` | `f8 04 01 11 00` | `28 05 11 00` |
| 5 Minutes | `1` | `f8 04 01 00 00` | `28 05 00 00` |
| 30 Minutes | `2` | `f8 04 01 01 01` | `28 05 01 01` |
| 1 Hour | `3` | `f8 04 01 02 02` | `28 05 02 02` |
| 3 Hours | `4` | `f8 04 01 03 03` | `28 05 03 03` |
| When taken off | `5` | `f8 04 01 10 00` | `28 05 10 00` |

### Audio, Multipoint & Hardware Sensors

- **Audio Codec**: V1 `18 00` -> `19/1b 00 <code>`; V2 `12 02` -> `13 02 <code>` (`0x01`=SBC, `0x02`=AAC, `0x03/0x10`=LDAC, `0x04/0x20`=aptX, `0x05/0x21`=aptX HD).
- **DSEE Extreme**: V1 `e6 02` / `e8 02 00 <0/1>`; V2 `e6 01` / `e8 01 <0/1>`.
- **Connection Quality**: `e6 00` / `e8 00 <0=Quality, 1=Stable>` (`0xe7 0x01 0x00 <mode>`).
- **NC Optimizer**: `82 01` / `84 01 00 <1=Start, 0=Cancel>` -> `83/85 01 <common> <status>` (`0x00`=Idle, `0x01/0x02/0x10`=Active, `0x11`=Complete).
- **Touch Sensor Panel**: `d6 d1` / `d8 d1 01 <0/1>`.
- **Multipoint**: Table 1 `d6 d2` / `d8 d2 01 <0/1>` & Table 2 (`DATA_MDR_NO2`) `36 01` / `34 01 <0/1>`.
- **Speak-to-Chat**: V1 `f6 05` / `f8 05 01 <0/1>`; V2 `f6 0c` / `f8 0c <enabled ? 0 : 1> 01`.
- **Wear Detection**: `f6 03` / `f8 03 00 <0/1>`; emits `a5/a6 01 00 <0x01=putOn, 0x02=takenOff>`.

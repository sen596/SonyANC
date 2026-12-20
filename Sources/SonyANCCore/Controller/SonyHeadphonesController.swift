import AppKit
import Foundation
import IOKit
import SonyMDRProtocol

/// Outcome of saving or renaming a custom EQ preset profile.
public enum PresetMutationResult: Equatable {
    case saved
    case renamed
    case conflictWithBuiltIn
    case duplicateName
    case emptyName
    case notFound
}

/// Primary controller managing Bluetooth RFCOMM connection, Sony MDR protocol state,
/// wear-sensor playback automation, and SwiftUI reactive bindings.
public final class SonyHeadphonesController: NSObject, ObservableObject {
    public static let shared = SonyHeadphonesController()

    private enum DefaultsKeys {
        static let userEQPresets = "userEQPresets"
        static let wearDetectionEnabled = "wearDetectionEnabled"
        static let autoResumeEnabled = "autoResumeEnabled"
    }

    private struct ReceivedFrameKey: Equatable {
        let dataType: UInt8
        let seqNumber: UInt8
        let payload: [UInt8]
    }

    // MARK: - Published Properties for SwiftUI Binding

    @Published public var connectionStatus: ConnectionStatus = .disconnected
    @Published public var batteryLevel: Int? = nil
    @Published public var isCharging: Bool = false
    @Published public var currentMode: ANCMode = .anc

    @Published public var ambientVolume: Int = 20 {
        didSet {
            if ambientVolume < 1 { ambientVolume = 1 }
            else if ambientVolume > 20 { ambientVolume = 20 }
        }
    }

    @Published public var voiceFocus: Bool = false
    @Published public var activeCodec: String = ""
    @Published public var isOptimizing: Bool = false
    @Published public var firmwareVersion: String = ""
    @Published public var modelName: String = "WH-1000XM4"
    @Published public var connectedDeviceInfo: String = ""
    @Published public var savedPresets: [EQPresetProfile] = []
    @Published public var protocolVersion: SonyProtocolVersion = .v1
    @Published public var dseeEnabled: Bool = false
    @Published public var touchSensorEnabled: Bool = true
    @Published public var autoPowerOffIndex: Int = AutoPowerOffOption.whenTakenOff.rawValue
    @Published public var speakToChatEnabled: Bool = false
    @Published public var wearDetectionEnabled: Bool = true {
        didSet {
            userDefaults.set(wearDetectionEnabled, forKey: DefaultsKeys.wearDetectionEnabled)
        }
    }
    @Published public var isWearing: Bool = true
    @Published public var autoResumeEnabled: Bool = false {
        didSet {
            userDefaults.set(autoResumeEnabled, forKey: DefaultsKeys.autoResumeEnabled)
        }
    }
    @Published public var soundQualityPrior: Bool = true
    @Published public var multipointEnabled: Bool = false

    // 5-band EQ: 400Hz, 1kHz, 2.5kHz, 6.3kHz, 16kHz + Clear Bass
    @Published public var eqBands: [Int] = [0, 0, 0, 0, 0, 0]
    @Published public var selectedPresetName: String = "Flat (Off)"

    // MARK: - Dependencies & Synchronization

    private let transport: BluetoothTransport
    private let mediaController: MediaPlaybackControlling
    private let userDefaults: UserDefaults

    private struct PendingAckEntry {
        let id: UInt64
        let opcode: UInt8?
        let packet: [UInt8]
        let seq: UInt8
        let payloadHex: String
        var retryCount: Int
        var workItem: DispatchWorkItem?
    }

    private struct InFlightPacket {
        let seq: UInt8
        let ackEntryID: UInt64?
        let sentAt: Date
    }

    private let connectLock = NSLock()
    private var isConnectInFlight: Bool = false
    private var connectionAttemptID: UInt64 = 0
    private var _powerOffCooldownUntil: Date = .distantPast
    private var _lastAutoConnectFailure: Date = .distantPast

    private var powerOffCooldownUntil: Date {
        get { connectLock.lock(); defer { connectLock.unlock() }; return _powerOffCooldownUntil }
        set { connectLock.lock(); _powerOffCooldownUntil = newValue; connectLock.unlock() }
    }

    private var lastAutoConnectFailure: Date {
        get { connectLock.lock(); defer { connectLock.unlock() }; return _lastAutoConnectFailure }
        set { connectLock.lock(); _lastAutoConnectFailure = newValue; connectLock.unlock() }
    }

    private let protocolQueue = DispatchQueue(label: "com.sonyanc.protocol.state")
    private var protocolSessionID: UInt64 = 0
    private var activeProtocolVersion: SonyProtocolVersion = .v1
    private var toggleState: UInt8 = 0
    private var inFlightPackets: [InFlightPacket] = []
    private var lastOutboundSendTime: Date = .distantPast
    private var nextPendingAckID: UInt64 = 1
    private var streamBuffer: [UInt8] = []
    private var lastReceivedFrame: ReceivedFrameKey?
    private var lastReceivedFrameTime: Date = .distantPast
    private var pendingAckQueue: [PendingAckEntry] = []
    private var pendingV2InitialQueries: [(dataType: SonyDataType, payload: [UInt8])] = []
    private var v2InitFallbackWorkItem: DispatchWorkItem?

    private static let ackRetryDelay: TimeInterval = 0.6
    private static let maxAckRetries: Int = 2
    private static let maxPendingAckQueueSize: Int = 16
    private static let maxInFlightPackets: Int = 32
    private static let inFlightExpiryWindow: TimeInterval = 1.5
    private static let retransmitDedupWindow: TimeInterval = 2.0
    private static let v2InitFallbackDelay: TimeInterval = 0.35

    private var didAutoPauseMedia: Bool = false
    private var lastRemovalTime: Date = .distantPast
    private var hasReceivedRFCOMMBattery: Bool = false
    private var lastModeCommandTime: Date = .distantPast
    private var lastRequestedMode: ANCMode?

    // Main-thread timers & EQ throttling
    private var keepAliveTimer: Timer?
    private var reconnectTimer: Timer?
    private var optimizerTimeoutTimer: Timer?
    private var lastEQSendTime: Date = .distantPast
    private var pendingEQWorkItem: DispatchWorkItem?

    public convenience override init() {
        self.init(
            transport: IOBluetoothTransport(),
            mediaController: SystemMediaController.shared,
            userDefaults: .standard,
            startWatchdog: true
        )
    }

    public init(
        transport: BluetoothTransport,
        mediaController: MediaPlaybackControlling,
        userDefaults: UserDefaults = .standard,
        startWatchdog: Bool = true
    ) {
        self.transport = transport
        self.mediaController = mediaController
        self.userDefaults = userDefaults
        super.init()

        if userDefaults.object(forKey: DefaultsKeys.wearDetectionEnabled) != nil {
            self.wearDetectionEnabled = userDefaults.bool(forKey: DefaultsKeys.wearDetectionEnabled)
        }
        if userDefaults.object(forKey: DefaultsKeys.autoResumeEnabled) != nil {
            self.autoResumeEnabled = userDefaults.bool(forKey: DefaultsKeys.autoResumeEnabled)
        }

        loadPresetProfiles()
        wireTransportCallbacks()

        if startWatchdog {
            transport.startMonitoringDeviceConnections { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    let now = Date()
                    guard self.connectionStatus == .disconnected,
                          now >= self.powerOffCooldownUntil,
                          now.timeIntervalSince(self.lastAutoConnectFailure) >= 15.0 else {
                        return
                    }
                    self.connect()
                }
            }
            startConnectionWatchdog()
        }
    }

    deinit {
        pendingEQWorkItem?.cancel()
        v2InitFallbackWorkItem?.cancel()
        for entry in pendingAckQueue {
            entry.workItem?.cancel()
        }
        let kt = keepAliveTimer
        let rt = reconnectTimer
        let ot = optimizerTimeoutTimer
        if Thread.isMainThread {
            kt?.invalidate()
            rt?.invalidate()
            ot?.invalidate()
        } else {
            DispatchQueue.main.async {
                kt?.invalidate()
                rt?.invalidate()
                ot?.invalidate()
            }
        }
    }

    // MARK: - Telemetry Logging

    public static func logTelemetry(_ message: String) {
        TelemetryLogger.shared.log(message, category: "Controller")
    }

    /// Formats an incoming or outgoing payload for telemetry logging while redacting PII (paired device MACs and names).
    public static func sanitizedPayloadSummary(_ payload: [UInt8]) -> String {
        guard let cmd = payload.first else { return "" }

        // Redact ALL Table 2 peripheral opcodes (`0x33/0x34/0x35/0x37/0x38/0x39`), which carry MACs & names.
        if cmd == SonyTable2Opcode.periRetStatus.rawValue ||
           cmd == SonyTable2Opcode.periSetStatus.rawValue ||
           cmd == SonyTable2Opcode.periNotifyStatus.rawValue ||
           cmd == SonyTable2Opcode.periRetParam.rawValue ||
           cmd == SonyTable2Opcode.periSetParam.rawValue ||
           cmd == SonyTable2Opcode.periNotifyParam.rawValue {
            if payload.count >= 3, payload[1] == 0x01 {
                return String(format: "%02x 01 <paired_devices=%d REDACTED>", cmd, payload[2])
            }
            if payload.count >= 2 {
                return String(format: "%02x %02x <peripheral REDACTED>", cmd, payload[1])
            }
            return String(format: "%02x <peripheral REDACTED>", cmd)
        }

        // Redact Table 1 Bluetooth device info response (`0x1d`) and notification (`0x1f`).
        if cmd == SonyTable1Opcode.bluetoothDeviceInfoRet.rawValue || cmd == 0x1f {
            return String(format: "%02x <device_info REDACTED>", cmd)
        }

        return payload.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    // MARK: - Connection Lifecycle

    public func refreshOrConnect() {
        if connectionStatus == .connected, transport.isConnected {
            queryBatteryAndMode()
        } else if transport.isPhysicalDeviceConnected, Date() >= powerOffCooldownUntil {
            connect()
        }
    }

    public func connect(
        showUserAlert: Bool = false,
        forceReconnect: Bool = false,
        completion: ((Bool) -> Void)? = nil
    ) {
        if forceReconnect {
            powerOffCooldownUntil = .distantPast
            lastAutoConnectFailure = .distantPast
        }
        if !forceReconnect && connectionStatus == .connected && transport.isConnected {
            queryBatteryAndMode()
            completion?(true)
            return
        }

        connectLock.lock()
        if !forceReconnect && (isConnectInFlight || connectionStatus == .connecting) {
            connectLock.unlock()
            completion?(false)
            return
        }
        isConnectInFlight = true
        connectionAttemptID &+= 1
        let attemptID = connectionAttemptID
        connectLock.unlock()

        // Reset session state before opening the channel so early incoming bytes are never wiped.
        resetProtocolSession()
        updateStatus(.connecting)

        transport.connect(forceReconnect: forceReconnect) { [weak self] result in
            guard let self = self else { return }

            self.connectLock.lock()
            let isCurrentAttempt = (self.connectionAttemptID == attemptID)
            if isCurrentAttempt {
                self.isConnectInFlight = false
            }
            self.connectLock.unlock()

            guard isCurrentAttempt else {
                completion?(false)
                return
            }

            switch result {
            case .success(let version):
                self.protocolQueue.async { [weak self] in
                    self?.activeProtocolVersion = version
                }
                DispatchQueue.main.async {
                    self.connectLock.lock()
                    let stillCurrent = (self.connectionAttemptID == attemptID)
                    self.connectLock.unlock()
                    guard stillCurrent else {
                        completion?(false)
                        return
                    }

                    self.lastAutoConnectFailure = .distantPast
                    self.protocolVersion = version
                    if let name = self.transport.connectedDeviceName, !name.isEmpty {
                        self.modelName = name
                    }
                    self.connectionStatus = .connected
                    self.startKeepAlive()
                    self.queryInitialTelemetry(for: version)
                    completion?(true)
                }

            case .failure(let error):
                DispatchQueue.main.async {
                    self.connectLock.lock()
                    let stillCurrent = (self.connectionAttemptID == attemptID)
                    self.connectLock.unlock()
                    guard stillCurrent else {
                        completion?(false)
                        return
                    }

                    self.connectionStatus = .disconnected
                    self.batteryLevel = nil
                    self.isCharging = false
                    self.activeCodec = ""
                    self.connectedDeviceInfo = ""
                    if !showUserAlert && error != .alreadyConnecting {
                        self.lastAutoConnectFailure = Date()
                    }
                    if showUserAlert && error != .alreadyConnecting {
                        self.presentConnectionErrorAlert(error)
                    }
                    completion?(false)
                }
            }
        }
    }

    public func disconnect() {
        connectLock.lock()
        isConnectInFlight = false
        connectionAttemptID &+= 1
        connectLock.unlock()

        resetProtocolSession()
        transport.disconnect()
        DispatchQueue.main.async {
            self.keepAliveTimer?.invalidate()
            self.keepAliveTimer = nil
            self.optimizerTimeoutTimer?.invalidate()
            self.optimizerTimeoutTimer = nil
            self.pendingEQWorkItem?.cancel()
            self.pendingEQWorkItem = nil
            self.isOptimizing = false
            self.didAutoPauseMedia = false
            self.batteryLevel = nil
            self.isCharging = false
            self.activeCodec = ""
            self.connectedDeviceInfo = ""
            self.connectionStatus = .disconnected
        }
    }

    // MARK: - Telemetry Interrogation

    private func queryInitialTelemetry(for version: SonyProtocolVersion) {
        let queries = SonyCommandBuilder.initialQueries(protocolVersion: version)
        if version == .v2, let initQuery = queries.first {
            // Send V2 INIT_REQUEST first; wait for INIT_REPLY (`0x01`) or brief fallback timeout.
            let remaining = Array(queries.dropFirst())
            protocolQueue.async { [weak self] in
                guard let self = self else { return }
                let sessionID = self.protocolSessionID
                self.v2InitFallbackWorkItem?.cancel()
                self.pendingV2InitialQueries = remaining
                let fallback = DispatchWorkItem { [weak self] in
                    guard let self = self, self.protocolSessionID == sessionID else { return }
                    self.flushPendingV2InitialQueries(reason: "fallback timeout")
                }
                self.v2InitFallbackWorkItem = fallback
                self.protocolQueue.asyncAfter(deadline: .now() + Self.v2InitFallbackDelay, execute: fallback)
            }
            sendRawPacket(payload: initQuery.payload, dataType: initQuery.dataType)
        } else {
            var allQueries = queries
            if version == .v1 {
                // Apply persisted wear-detection preference BEFORE querying `f6 03` so the readback
                // confirms the newly applied state rather than racing against an older firmware value.
                let wearSet = (SonyDataType.dataMDR, SonyCommandBuilder.wearDetectionSet(enabled: wearDetectionEnabled))
                if let getIdx = allQueries.firstIndex(where: { $0.payload == [SonyTable1Opcode.systemParamGet.rawValue, 0x03] }) {
                    allQueries.insert(wearSet, at: getIdx)
                } else {
                    allQueries.append(wearSet)
                }
            }
            // Pace initial queries (35ms apart) on `protocolQueue` bound to `protocolSessionID`
            // so a quick disconnect/reconnect cleanly cancels remaining queries from the old session.
            protocolQueue.async { [weak self] in
                guard let self = self else { return }
                let sessionID = self.protocolSessionID
                for (index, item) in allQueries.enumerated() {
                    let delay = Double(index) * 0.035
                    if delay == 0 {
                        self.sendPacketOnProtocolQueue(payload: item.payload, dataType: item.dataType, retryIfUnacked: false)
                    } else {
                        self.protocolQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                            guard let self = self, self.protocolSessionID == sessionID else { return }
                            self.sendPacketOnProtocolQueue(payload: item.payload, dataType: item.dataType, retryIfUnacked: false)
                        }
                    }
                }
            }
        }
        transport.querySystemBatteryFallback { [weak self] level in
            guard let level = level else { return }
            DispatchQueue.main.async {
                guard let self = self,
                      self.connectionStatus == .connected,
                      !self.hasReceivedRFCOMMBattery else { return }
                self.batteryLevel = min(max(level, 0), 100)
            }
        }
    }

    private func flushPendingV2InitialQueries(reason: String) {
        v2InitFallbackWorkItem?.cancel()
        v2InitFallbackWorkItem = nil
        guard !pendingV2InitialQueries.isEmpty else { return }

        let queries = pendingV2InitialQueries
        pendingV2InitialQueries.removeAll()
        let sessionID = protocolSessionID
        Self.logTelemetry("V2 INIT handshake complete (\(reason)); sending \(queries.count) initial queries")
        for (index, item) in queries.enumerated() {
            let delay = Double(index) * 0.02
            if delay == 0 {
                sendPacketOnProtocolQueue(payload: item.payload, dataType: item.dataType, retryIfUnacked: false)
            } else {
                protocolQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self = self, self.protocolSessionID == sessionID else { return }
                    self.sendPacketOnProtocolQueue(payload: item.payload, dataType: item.dataType, retryIfUnacked: false)
                }
            }
        }
    }

    private func queryBatteryAndMode() {
        sendRawPacket(payload: SonyCommandBuilder.batteryQuery(protocolVersion: protocolVersion))
        let ncasmInq: UInt8 = (protocolVersion == .v2) ? 0x17 : 0x02
        sendRawPacket(payload: [SonyTable1Opcode.ncasmGetParam.rawValue, ncasmInq])
    }

    // MARK: - Packet Transmission

    public func sendRawPacket(
        payload: [UInt8],
        dataType: SonyDataType = .dataMDR,
        retryIfUnacked: Bool = false
    ) {
        guard transport.isConnected else { return }

        protocolQueue.async { [weak self] in
            self?.sendPacketOnProtocolQueue(payload: payload, dataType: dataType, retryIfUnacked: retryIfUnacked)
        }
    }

    private func sendPacketOnProtocolQueue(
        payload: [UInt8],
        dataType: SonyDataType,
        retryIfUnacked: Bool
    ) {
        guard transport.isConnected else { return }

        let now = Date()
        inFlightPackets.removeAll { now.timeIntervalSince($0.sentAt) > Self.inFlightExpiryWindow }
        lastOutboundSendTime = now

        let seq = toggleState
        toggleState = (seq == 0 ? 1 : 0)

        let packet = SonyPacketFraming.package(payload: payload, dataType: dataType.rawValue, seq: seq)
        let sanitizedHex = Self.sanitizedPayloadSummary(payload)
        Self.logTelemetry("SEND [type=\(dataType.rawValue) seq=\(seq)] [\(sanitizedHex)]")

        transport.send(data: packet)

        var ackEntryID: UInt64?
        if retryIfUnacked && (dataType == .dataMDR || dataType == .dataMDRNo2) {
            // Cancel obsolete pending retries for the same command opcode (e.g. rapid ANC <-> Ambient switching)
            // so stale retries never revert the headphones back to a previous state.
            if let opcode = payload.first, opcode == SonyTable1Opcode.ncasmSetParam.rawValue || opcode == SonyTable1Opcode.eqSetParam.rawValue {
                let staleIndices = pendingAckQueue.indices.filter { pendingAckQueue[$0].opcode == opcode }
                for idx in staleIndices.reversed() {
                    let stale = pendingAckQueue.remove(at: idx)
                    stale.workItem?.cancel()
                    inFlightPackets.removeAll { $0.ackEntryID == stale.id }
                }
            }
            let entryID = nextPendingAckID
            nextPendingAckID &+= 1
            ackEntryID = entryID
            enqueueAckRetry(id: entryID, opcode: payload.first, seq: seq, packet: packet, payloadHex: sanitizedHex, retryCount: 0)
        }

        if inFlightPackets.count >= Self.maxInFlightPackets {
            inFlightPackets.removeFirst()
        }
        inFlightPackets.append(InFlightPacket(seq: seq, ackEntryID: ackEntryID, sentAt: now))

        DispatchQueue.main.async { [weak self] in
            self?.resetKeepAlive()
        }
    }

    private func enqueueAckRetry(id: UInt64, opcode: UInt8?, seq: UInt8, packet: [UInt8], payloadHex: String, retryCount: Int) {
        if let existingIdx = pendingAckQueue.firstIndex(where: { $0.id == id }) {
            pendingAckQueue[existingIdx].workItem?.cancel()
            pendingAckQueue.remove(at: existingIdx)
        }
        while pendingAckQueue.count >= Self.maxPendingAckQueueSize {
            let dropped = pendingAckQueue.removeFirst()
            dropped.workItem?.cancel()
        }

        let sessionID = protocolSessionID
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self,
                  self.protocolSessionID == sessionID,
                  self.transport.isConnected,
                  let idx = self.pendingAckQueue.firstIndex(where: { $0.id == id }) else {
                return
            }

            let entry = self.pendingAckQueue[idx]
            if entry.retryCount < Self.maxAckRetries {
                let nextRetry = entry.retryCount + 1
                self.lastOutboundSendTime = Date()
                if !self.inFlightPackets.contains(where: { $0.ackEntryID == id }) {
                    if self.inFlightPackets.count >= Self.maxInFlightPackets {
                        self.inFlightPackets.removeFirst()
                    }
                    self.inFlightPackets.append(InFlightPacket(seq: seq, ackEntryID: id, sentAt: Date()))
                }
                Self.logTelemetry("RETRY #\(nextRetry) [seq=\(seq)] [\(entry.payloadHex)] (no ACK)")
                self.transport.send(data: entry.packet)
                self.enqueueAckRetry(
                    id: id,
                    opcode: entry.opcode,
                    seq: seq,
                    packet: entry.packet,
                    payloadHex: entry.payloadHex,
                    retryCount: nextRetry
                )
            } else {
                Self.logTelemetry("ACK timeout after \(Self.maxAckRetries) retries [seq=\(seq)] [\(entry.payloadHex)]")
                self.pendingAckQueue.remove(at: idx)
                self.inFlightPackets.removeAll { $0.ackEntryID == id }
            }
        }

        pendingAckQueue.append(
            PendingAckEntry(
                id: id,
                opcode: opcode,
                packet: packet,
                seq: seq,
                payloadHex: payloadHex,
                retryCount: retryCount,
                workItem: workItem
            )
        )
        protocolQueue.asyncAfter(deadline: .now() + Self.ackRetryDelay, execute: workItem)
    }

    // MARK: - High-Level Controls

    /// Switches noise control mode and ambient volume level.
    public func sendModeCommand(
        mode: ANCMode,
        volume: Int? = nil,
        voice: Bool? = nil,
        isDragging: Bool = false
    ) {
        if let v = volume {
            self.ambientVolume = max(1, min(20, v))
        }
        if let vc = voice {
            self.voiceFocus = vc
        }
        self.currentMode = mode
        if !isDragging {
            self.lastModeCommandTime = Date()
            self.lastRequestedMode = mode
        }

        let payload = SonyCommandBuilder.ncasmSet(
            mode: mode,
            ambientVolume: self.ambientVolume,
            voiceFocus: self.voiceFocus,
            isDragging: isDragging,
            protocolVersion: self.protocolVersion
        )
        sendRawPacket(payload: payload, retryIfUnacked: !isDragging)
    }

    /// Toggles the touch sensor control panel on the right earcup.
    public func sendTouchSensorCommand(enabled: Bool) {
        self.touchSensorEnabled = enabled
        sendRawPacket(payload: SonyCommandBuilder.touchSensorSet(enabled: enabled), retryIfUnacked: true)
    }

    /// Triggers or cancels the Atmospheric Pressure and Ear Seal NC Optimizer.
    public func sendOptimizerCommand() {
        if self.isOptimizing {
            sendRawPacket(payload: SonyCommandBuilder.optimizerCancel(), retryIfUnacked: true)
            self.isOptimizing = false
            optimizerTimeoutTimer?.invalidate()
            optimizerTimeoutTimer = nil
            return
        }

        self.isOptimizing = true
        sendRawPacket(payload: SonyCommandBuilder.optimizerStart(), retryIfUnacked: true)

        let scheduleTimer = { [weak self] in
            guard let self = self else { return }
            self.optimizerTimeoutTimer?.invalidate()
            let timer = Timer(timeInterval: 25.0, repeats: false) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.isOptimizing = false
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.optimizerTimeoutTimer = timer
        }
        if Thread.isMainThread {
            scheduleTimer()
        } else {
            DispatchQueue.main.async(execute: scheduleTimer)
        }
    }

    /// Sets Auto Power Off duration index.
    public func sendAutoPowerOffCommand(index: Int) {
        let option = AutoPowerOffOption(rawValue: index) ?? .whenTakenOff
        self.autoPowerOffIndex = option.rawValue
        sendRawPacket(payload: SonyCommandBuilder.autoPowerOffSet(option: option, protocolVersion: protocolVersion), retryIfUnacked: true)
    }

    /// Toggles Speak-to-Chat.
    public func sendSpeakToChatCommand(enabled: Bool) {
        self.speakToChatEnabled = enabled
        sendRawPacket(payload: SonyCommandBuilder.speakToChatSet(enabled: enabled, protocolVersion: protocolVersion), retryIfUnacked: true)
    }

    /// Toggles Wear Detection auto-pause on the headphone firmware.
    public func sendWearDetectionCommand(enabled: Bool) {
        self.wearDetectionEnabled = enabled
        Self.logTelemetry("Wear Detection: Setting hardware auto-pause to \(enabled ? "ENABLED" : "DISABLED")")
        sendRawPacket(payload: SonyCommandBuilder.wearDetectionSet(enabled: enabled), retryIfUnacked: true)
    }

    /// Handles physical wearing state transitions reported by the optical sensor (`0xa5 / 0xa6`).
    public func handlePlaybackActionReceived(action: PlaybackAction, now: Date = Date()) {
        Self.logTelemetry("Wear Sensor Event: \(action == .play ? "PUT ON (0x01)" : "TAKEN OFF (0x02)")")

        switch action {
        case .pause:
            self.isWearing = false
            guard wearDetectionEnabled else { return }
            self.lastRemovalTime = now
            self.didAutoPauseMedia = true
            Self.logTelemetry("Wear Detection: Taken OFF -> Pausing macOS media")
            mediaController.pause()

        case .play:
            guard wearDetectionEnabled else {
                self.isWearing = true
                return
            }
            let elapsed = now.timeIntervalSince(lastRemovalTime)

            // Guard 1: Reject immediate desk bounces, earcups collapsing, or handling within 3.0s of removal
            guard elapsed >= 3.0 else {
                Self.logTelemetry("Wear Detection: Ignored immediate contact bounce (\(String(format: "%.1f", elapsed))s < 3.0s)")
                return
            }

            self.isWearing = true

            // Guard 2: Only auto-resume if user explicitly enabled auto-resume
            guard autoResumeEnabled else {
                self.didAutoPauseMedia = false
                Self.logTelemetry("Wear Detection: Put ON detected, but auto-resume is OFF")
                return
            }

            // Guard 3: Only resume if media was actually auto-paused by taking off the headphones
            guard didAutoPauseMedia else {
                Self.logTelemetry("Wear Detection: Put ON detected, but media was not auto-paused by removal")
                return
            }

            self.didAutoPauseMedia = false
            Self.logTelemetry("Wear Detection: Put ON after \(String(format: "%.1f", elapsed))s -> Resuming macOS media")
            mediaController.play()
        }
    }

    /// Toggles Multipoint ("Connect to 2 devices simultaneously").
    public func sendMultipointCommand(enabled: Bool) {
        self.multipointEnabled = enabled
        Self.logTelemetry("Setting Multipoint (Dual Devices): \(enabled ? "ENABLED" : "DISABLED")")

        for item in SonyCommandBuilder.multipointSet(enabled: enabled) {
            sendRawPacket(payload: item.payload, dataType: item.dataType, retryIfUnacked: true)
        }

        if enabled {
            self.soundQualityPrior = false
            for payload in SonyCommandBuilder.connectionQualitySet(prioritizeQuality: false, protocolVersion: protocolVersion) {
                sendRawPacket(payload: payload, retryIfUnacked: true)
            }
        }

        // Query actual negotiated codec from firmware rather than guessing
        let codecQuery: [UInt8] = (protocolVersion == .v2)
            ? [SonyTable1Opcode.codecV2Get.rawValue, 0x02]
            : [SonyTable1Opcode.audioCodecGet.rawValue, 0x00]
        sendRawPacket(payload: codecQuery)
    }

    /// Toggles Priority on Sound Quality vs Stable Connection.
    public func sendSoundQualityModeCommand(prioritizeQuality: Bool) {
        self.soundQualityPrior = prioritizeQuality
        Self.logTelemetry("Setting Sound Quality Priority: \(prioritizeQuality ? "Quality" : "Stable Connection")")

        for payload in SonyCommandBuilder.connectionQualitySet(prioritizeQuality: prioritizeQuality, protocolVersion: protocolVersion) {
            sendRawPacket(payload: payload, retryIfUnacked: true)
        }

        if prioritizeQuality && multipointEnabled {
            self.multipointEnabled = false
            for item in SonyCommandBuilder.multipointSet(enabled: false) {
                sendRawPacket(payload: item.payload, dataType: item.dataType, retryIfUnacked: true)
            }
        }

        let codecQuery: [UInt8] = (protocolVersion == .v2)
            ? [SonyTable1Opcode.codecV2Get.rawValue, 0x02]
            : [SonyTable1Opcode.audioCodecGet.rawValue, 0x00]
        sendRawPacket(payload: codecQuery)
    }

    /// Sends 5-band EQ + Clear Bass with drag throttling.
    public func sendEqualizerCommand(bands: [Int], clearBass: Int) {
        var fullBands = Array(bands.prefix(5)).map { max(-10, min(10, $0)) }
        while fullBands.count < 5 {
            fullBands.append(0)
        }
        let clampedBass = max(-10, min(10, clearBass))
        self.eqBands = fullBands + [clampedBass]
        self.selectedPresetName = "Manual"

        let now = Date()
        let timeSinceLast = now.timeIntervalSince(lastEQSendTime)

        pendingEQWorkItem?.cancel()

        if timeSinceLast >= 0.06 {
            executeSendEQ(bands: fullBands, clearBass: clampedBass)
            lastEQSendTime = now
        } else {
            let delay = 0.06 - timeSinceLast
            let workItem = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.executeSendEQ(bands: fullBands, clearBass: clampedBass)
                self.lastEQSendTime = Date()
            }
            pendingEQWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    // MARK: - Power Off & DSEE Extreme

    public func sendPowerOff() {
        guard connectionStatus == .connected, transport.isConnected else { return }
        powerOffCooldownUntil = Date().addingTimeInterval(15.0)
        sendRawPacket(payload: SonyCommandBuilder.powerOff(), retryIfUnacked: true)
    }

    public func sendDSEECommand(enabled: Bool) {
        self.dseeEnabled = enabled
        sendRawPacket(payload: SonyCommandBuilder.dseeSet(enabled: enabled, protocolVersion: protocolVersion), retryIfUnacked: true)
    }

    // MARK: - Preset Profile Management

    public func loadPresetProfiles() {
        if let data = userDefaults.data(forKey: DefaultsKeys.userEQPresets),
           let decoded = try? JSONDecoder().decode([EQPresetProfile].self, from: data) {
            let customUserPresets = decoded.filter { !$0.isBuiltIn }
            self.savedPresets = EQPresetProfile.builtInProfiles + customUserPresets
        } else {
            self.savedPresets = EQPresetProfile.builtInProfiles
            savePresetProfilesToDisk()
        }
    }

    public func applyPresetProfile(_ profile: EQPresetProfile) {
        pendingEQWorkItem?.cancel()
        pendingEQWorkItem = nil

        self.selectedPresetName = profile.name
        var bands5 = Array(profile.bands.prefix(5)).map { max(-10, min(10, $0)) }
        while bands5.count < 5 {
            bands5.append(0)
        }
        let cb = max(-10, min(10, profile.bands.count > 5 ? profile.bands[5] : 0))
        self.eqBands = bands5 + [cb]

        if profile.name == "Manual" || !profile.isBuiltIn {
            executeSendEQ(bands: bands5, clearBass: cb)
        } else {
            sendRawPacket(
                payload: SonyCommandBuilder.equalizerSetPreset(
                    presetId: profile.presetId,
                    protocolVersion: protocolVersion
                ),
                retryIfUnacked: true
            )
        }
    }

    @discardableResult
    public func saveCustomPresetProfile(name: String, bands: [Int], clearBass: Int) -> PresetMutationResult {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .emptyName }

        if EQPresetProfile.builtInProfiles.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return .conflictWithBuiltIn
        }

        pendingEQWorkItem?.cancel()
        pendingEQWorkItem = nil

        var bands5 = Array(bands.prefix(5)).map { max(-10, min(10, $0)) }
        while bands5.count < 5 {
            bands5.append(0)
        }
        let clampedBass = max(-10, min(10, clearBass))
        let fullBands = bands5 + [clampedBass]
        let newProfile = EQPresetProfile(name: trimmed, presetId: 0xa0, bands: fullBands, isBuiltIn: false)

        if let idx = savedPresets.firstIndex(where: { !$0.isBuiltIn && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            savedPresets[idx] = newProfile
        } else {
            savedPresets.append(newProfile)
        }
        self.selectedPresetName = trimmed
        savePresetProfilesToDisk()
        executeSendEQ(bands: bands5, clearBass: clampedBass)
        return .saved
    }

    @discardableResult
    public func renameCustomPresetProfile(oldName: String, newName: String) -> PresetMutationResult {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .emptyName }

        guard let idx = savedPresets.firstIndex(where: { !$0.isBuiltIn && $0.name.caseInsensitiveCompare(oldName) == .orderedSame }) else {
            return .notFound
        }
        if EQPresetProfile.builtInProfiles.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return .conflictWithBuiltIn
        }
        let existingOriginalName = savedPresets[idx].name
        if savedPresets.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame && $0.name.caseInsensitiveCompare(existingOriginalName) != .orderedSame }) {
            return .duplicateName
        }

        let old = savedPresets[idx]
        savedPresets[idx] = EQPresetProfile(
            name: trimmed,
            presetId: old.presetId,
            bands: old.bands,
            isBuiltIn: false
        )
        if selectedPresetName.caseInsensitiveCompare(existingOriginalName) == .orderedSame {
            selectedPresetName = trimmed
        }
        savePresetProfilesToDisk()
        return .renamed
    }

    public func deletePresetProfile(name: String) {
        savedPresets.removeAll { !$0.isBuiltIn && $0.name.caseInsensitiveCompare(name) == .orderedSame }
        savePresetProfilesToDisk()
        if selectedPresetName.caseInsensitiveCompare(name) == .orderedSame {
            selectedPresetName = "Manual"
        }
    }

    private func savePresetProfilesToDisk() {
        let customOnly = savedPresets.filter { !$0.isBuiltIn }
        if let encoded = try? JSONEncoder().encode(customOnly) {
            userDefaults.set(encoded, forKey: DefaultsKeys.userEQPresets)
        }
    }

    private func executeSendEQ(bands: [Int], clearBass: Int) {
        let payload = SonyCommandBuilder.equalizerSetCustom(
            bands: bands,
            clearBass: clearBass,
            protocolVersion: protocolVersion
        )
        sendRawPacket(payload: payload, retryIfUnacked: true)
    }

    // MARK: - Incoming Stream & Telemetry Decoding

    private func wireTransportCallbacks() {
        transport.onDataReceived = { [weak self] bytes in
            self?.handleIncomingBytes(bytes)
        }
        transport.onStateChanged = { [weak self] newStatus in
            if newStatus == .disconnected {
                self?.connectLock.lock()
                self?.isConnectInFlight = false
                self?.connectLock.unlock()
                self?.resetProtocolSession()
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.connectionStatus = newStatus
                if newStatus == .disconnected {
                    self.keepAliveTimer?.invalidate()
                    self.keepAliveTimer = nil
                    self.optimizerTimeoutTimer?.invalidate()
                    self.optimizerTimeoutTimer = nil
                    self.pendingEQWorkItem?.cancel()
                    self.pendingEQWorkItem = nil
                    self.isOptimizing = false
                    self.didAutoPauseMedia = false
                    self.batteryLevel = nil
                    self.isCharging = false
                    self.activeCodec = ""
                    self.connectedDeviceInfo = ""
                }
            }
        }
        transport.onConnectedDeviceInfo = { [weak self] deviceName, version in
            self?.protocolQueue.async {
                self?.activeProtocolVersion = version
            }
            DispatchQueue.main.async {
                self?.modelName = deviceName
                self?.protocolVersion = version
            }
        }
    }

    private func resetProtocolSession(protocolVersion: SonyProtocolVersion? = nil) {
        protocolQueue.async { [weak self] in
            guard let self = self else { return }
            self.protocolSessionID &+= 1
            if let version = protocolVersion {
                self.activeProtocolVersion = version
            }
            self.toggleState = 0
            self.inFlightPackets.removeAll()
            self.lastOutboundSendTime = .distantPast
            self.streamBuffer.removeAll()
            self.lastReceivedFrame = nil
            self.lastReceivedFrameTime = .distantPast
            self.v2InitFallbackWorkItem?.cancel()
            self.v2InitFallbackWorkItem = nil
            self.pendingV2InitialQueries.removeAll()
            for entry in self.pendingAckQueue {
                entry.workItem?.cancel()
            }
            self.pendingAckQueue.removeAll()
        }
        DispatchQueue.main.async { [weak self] in
            self?.hasReceivedRFCOMMBattery = false
        }
    }

    private func handleIncomingBytes(_ incomingBytes: [UInt8]) {
        guard !incomingBytes.isEmpty else { return }

        protocolQueue.async { [weak self] in
            guard let self = self else { return }

            // Process incoming bytes in bounded 4 KB chunks so even oversized reads stay within `maxStreamBufferBytes`.
            var offset = 0
            let chunkSize = 4096
            while offset < incomingBytes.count {
                let end = min(offset + chunkSize, incomingBytes.count)
                self.streamBuffer.append(contentsOf: incomingBytes[offset..<end])
                offset = end

                let messages = SonyPacketFraming.extractFramedMessages(from: &self.streamBuffer)
                if self.streamBuffer.count > SonyPacketFraming.maxStreamBufferBytes {
                    self.streamBuffer.removeFirst(self.streamBuffer.count - SonyPacketFraming.maxStreamBufferBytes)
                }

                for msg in messages {
                    if msg.dataType == SonyDataType.ack.rawValue {
                        let now = Date()
                        self.inFlightPackets.removeAll { now.timeIntervalSince($0.sentAt) > Self.inFlightExpiryWindow }
                        let ackedSeq = 1 - (msg.seqNumber & 1)
                        if let matchIdx = self.inFlightPackets.firstIndex(where: { $0.seq == ackedSeq }) {
                            let matched = self.inFlightPackets.remove(at: matchIdx)
                            if let entryID = matched.ackEntryID {
                                self.inFlightPackets.removeAll { $0.ackEntryID == entryID }
                                if let qIdx = self.pendingAckQueue.firstIndex(where: { $0.id == entryID }) {
                                    let pending = self.pendingAckQueue.remove(at: qIdx)
                                    pending.workItem?.cancel()
                                }
                            }
                        } else if let qIdx = self.pendingAckQueue.firstIndex(where: { $0.seq == ackedSeq }) {
                            let pending = self.pendingAckQueue.remove(at: qIdx)
                            pending.workItem?.cancel()
                            self.inFlightPackets.removeAll { $0.ackEntryID == pending.id }
                        }
                        // Only resync `toggleState` when no additional pipelined burst packets remain in flight.
                        if self.inFlightPackets.isEmpty {
                            self.toggleState = msg.seqNumber & 1
                        }
                        continue
                    }

                    if msg.dataType == SonyDataType.dataMDR.rawValue || msg.dataType == SonyDataType.dataMDRNo2.rawValue {
                        let ackPacket = SonyPacketFraming.packageAck(forReceivedSeq: msg.seqNumber)
                        self.transport.send(data: ackPacket)

                        // Deduplicate immediate retransmitted frames across a single link sequence stream.
                        let now = Date()
                        let key = ReceivedFrameKey(dataType: msg.dataType, seqNumber: msg.seqNumber, payload: msg.payload)
                        if self.lastReceivedFrame == key,
                           now.timeIntervalSince(self.lastReceivedFrameTime) < Self.retransmitDedupWindow {
                            continue
                        }
                        self.lastReceivedFrame = key
                        self.lastReceivedFrameTime = now
                    }

                    self.parseIncomingPayload(msg.payload)
                }
            }
        }
    }

    private func parseIncomingPayload(_ payload: [UInt8]) {
        guard let cmd = payload.first else { return }

        Self.logTelemetry("RECV [\(Self.sanitizedPayloadSummary(payload))]")

        switch cmd {
        case SonyTable1Opcode.initReply.rawValue:
            flushPendingV2InitialQueries(reason: "initReply 0x01 received")

        // 0x13 is shared by V1 `batteryNotifyParam` (sub 0x00) and V2 `codecV2Ret` (sub 0x02).
        case SonyTable1Opcode.batteryNotifyParam.rawValue:
            if payload.count >= 3, payload[1] == 0x02 {
                if let codec = SonyPayloadParser.parseAudioCodec(payload: payload) {
                    applyCodecUpdate(codec)
                }
            } else if let info = SonyPayloadParser.parseBattery(payload: payload) {
                applyBatteryUpdate(info)
            }

        case SonyTable1Opcode.batteryRetParam.rawValue,
             SonyTable1Opcode.batteryV2Ret.rawValue,
             SonyTable1Opcode.batteryV2Notify.rawValue:
            if let info = SonyPayloadParser.parseBattery(payload: payload) {
                applyBatteryUpdate(info)
            }

        case SonyTable1Opcode.ncasmRetParam.rawValue, SonyTable1Opcode.ncasmNotifyParam.rawValue:
            if let info = SonyPayloadParser.parseNCASM(payload: payload) {
                DispatchQueue.main.async {
                    let withinEchoWindow = Date().timeIntervalSince(self.lastModeCommandTime) < 0.45
                    if withinEchoWindow, let requested = self.lastRequestedMode, info.mode != requested {
                        return
                    }
                    if info.mode == self.lastRequestedMode {
                        self.lastRequestedMode = nil
                    }
                    self.currentMode = info.mode
                    if let vol = info.ambientVolume {
                        self.ambientVolume = vol
                    }
                    self.voiceFocus = info.voiceFocus
                }
            }

        case SonyTable1Opcode.optRetStatus.rawValue, SonyTable1Opcode.optNotifyStatus.rawValue:
            if let optimizing = SonyPayloadParser.parseOptimizerStatus(payload: payload) {
                DispatchQueue.main.async {
                    self.isOptimizing = optimizing
                    if !optimizing {
                        self.optimizerTimeoutTimer?.invalidate()
                        self.optimizerTimeoutTimer = nil
                    }
                }
            }

        case SonyTable1Opcode.eqRetParam.rawValue, SonyTable1Opcode.eqNotifyParam.rawValue:
            if let info = SonyPayloadParser.parseEqualizer(payload: payload) {
                DispatchQueue.main.async {
                    self.eqBands = info.bands + [info.clearBass]
                    self.selectedPresetName = self.resolvePresetName(
                        presetId: UInt8(clamping: info.presetId),
                        fullBands: info.bands + [info.clearBass]
                    )
                }
            }

        case SonyTable1Opcode.playSetStatus.rawValue, SonyTable1Opcode.playNotifyStatus.rawValue:
            if let action = SonyPayloadParser.parsePlaybackAction(payload: payload) {
                DispatchQueue.main.async {
                    self.handlePlaybackActionReceived(action: action)
                }
            }

        case SonyTable1Opcode.systemParamRet.rawValue, SonyTable1Opcode.systemParamNotify.rawValue:
            if let stc = SonyPayloadParser.parseSpeakToChat(payload: payload) {
                DispatchQueue.main.async {
                    self.speakToChatEnabled = stc
                }
            }
            if let apoOption = SonyPayloadParser.parseAutoPowerOff(payload: payload) {
                DispatchQueue.main.async {
                    self.autoPowerOffIndex = apoOption.rawValue
                }
            }
            if let wearEnabled = SonyPayloadParser.parseWearDetection(payload: payload) {
                DispatchQueue.main.async {
                    self.wearDetectionEnabled = wearEnabled
                }
            }

        case SonyTable1Opcode.apoV2Ret.rawValue:
            if let apoOption = SonyPayloadParser.parseAutoPowerOff(payload: payload) {
                DispatchQueue.main.async {
                    self.autoPowerOffIndex = apoOption.rawValue
                }
            }

        case SonyTable1Opcode.generalSettingRetParam.rawValue, SonyTable1Opcode.generalSettingNotifyParam.rawValue:
            if let touch = SonyPayloadParser.parseTouchSensor(payload: payload) {
                DispatchQueue.main.async {
                    self.touchSensorEnabled = touch
                }
            }
            if let mp = SonyPayloadParser.parseMultipoint(payload: payload) {
                DispatchQueue.main.async {
                    self.multipointEnabled = mp
                    if mp {
                        self.soundQualityPrior = false
                    }
                }
            }

        case SonyTable2Opcode.periRetStatus.rawValue,
             SonyTable2Opcode.periNotifyStatus.rawValue,
             SonyTable2Opcode.periRetParam.rawValue,
             SonyTable2Opcode.periNotifyParam.rawValue:
            if let devices = SonyPayloadParser.parseConnectedDevices(payload: payload) {
                let connected = devices
                    .filter { $0.isConnected }
                    .sorted { $0.status > $1.status }
                    .map { $0.name }
                let summary = connected.joined(separator: " • ")
                DispatchQueue.main.async {
                    self.connectedDeviceInfo = summary
                }
            }

        case SonyTable1Opcode.audioSettingRetParam.rawValue, SonyTable1Opcode.audioSettingNotifyParam.rawValue:
            if let dsee = SonyPayloadParser.parseDSEE(payload: payload, protocolVersion: activeProtocolVersion) {
                DispatchQueue.main.async {
                    self.dseeEnabled = dsee
                }
            }
            if let isQualityPrior = SonyPayloadParser.parseConnectionQuality(payload: payload) {
                DispatchQueue.main.async {
                    self.soundQualityPrior = isQualityPrior
                }
            }

        case SonyTable1Opcode.audioCodecRet.rawValue, SonyTable1Opcode.audioCodecNotify.rawValue:
            if let codec = SonyPayloadParser.parseAudioCodec(payload: payload) {
                applyCodecUpdate(codec)
            }

        case SonyTable1Opcode.connectRetDeviceInfo.rawValue:
            if let info = SonyPayloadParser.parseDeviceInfo(payload: payload) {
                DispatchQueue.main.async {
                    if let fw = info.firmwareVersion {
                        self.firmwareVersion = fw
                    }
                    if let model = info.modelName {
                        self.modelName = model
                    }
                }
            }

        default:
            break
        }
    }

    private func applyBatteryUpdate(_ info: SonyPayloadParser.BatteryInfo) {
        Self.logTelemetry("Battery Status Received: \(info.level)% (charging: \(info.isCharging))")
        DispatchQueue.main.async {
            self.hasReceivedRFCOMMBattery = true
            self.batteryLevel = info.level
            self.isCharging = info.isCharging
        }
    }

    private func applyCodecUpdate(_ codec: AudioCodec) {
        if case .unknown(let raw) = codec {
            Self.logTelemetry("Audio Codec unsettled/unknown raw code: \(String(format: "0x%02x", raw))")
            return
        }
        DispatchQueue.main.async {
            self.activeCodec = codec.displayName
        }
    }

    private func resolvePresetName(presetId: UInt8, fullBands: [Int]) -> String {
        if presetId == 0xa0 {
            if let current = savedPresets.first(where: { !$0.isBuiltIn && $0.name.caseInsensitiveCompare(selectedPresetName) == .orderedSame && $0.bands == fullBands }) {
                return current.name
            }
            if selectedPresetName == "Manual" {
                return "Manual"
            }
            if let customMatch = savedPresets.first(where: { !$0.isBuiltIn && $0.bands == fullBands }) {
                return customMatch.name
            }
            return "Manual"
        }
        return EQPresetProfile.builtInName(forPresetId: presetId) ?? "Manual"
    }

    // MARK: - Native macOS Bluetooth Battery Fallback

    public func fetchSystemBatteryLevel() {
        guard connectionStatus == .connected else { return }
        sendRawPacket(payload: SonyCommandBuilder.batteryQuery(protocolVersion: protocolVersion))
        guard !hasReceivedRFCOMMBattery else { return }

        transport.querySystemBatteryFallback { [weak self] level in
            guard let level = level else { return }
            DispatchQueue.main.async {
                guard let self = self,
                      self.connectionStatus == .connected,
                      !self.hasReceivedRFCOMMBattery else { return }
                self.batteryLevel = min(max(level, 0), 100)
            }
        }
    }

    // MARK: - Keep-Alive & Watchdog Timers

    private func updateStatus(_ status: ConnectionStatus) {
        if Thread.isMainThread {
            self.connectionStatus = status
        } else {
            DispatchQueue.main.async {
                self.connectionStatus = status
            }
        }
    }

    private func startKeepAlive() {
        let schedule = { [weak self] in
            guard let self = self else { return }
            self.keepAliveTimer?.invalidate()
            let timer = Timer(timeInterval: 20.0, repeats: true) { [weak self] _ in
                guard let self = self, self.connectionStatus == .connected else { return }
                self.fetchSystemBatteryLevel()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.keepAliveTimer = timer
        }
        if Thread.isMainThread {
            schedule()
        } else {
            DispatchQueue.main.async(execute: schedule)
        }
    }

    private func resetKeepAlive() {
        keepAliveTimer?.fireDate = Date().addingTimeInterval(20.0)
    }

    private func startConnectionWatchdog() {
        let schedule = { [weak self] in
            guard let self = self else { return }
            self.reconnectTimer?.invalidate()
            let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                let now = Date()
                guard self.connectionStatus == .disconnected,
                      now >= self.powerOffCooldownUntil,
                      now.timeIntervalSince(self.lastAutoConnectFailure) >= 15.0 else {
                    return
                }
                // Check IOBluetooth link status off the main thread so UI never stalls.
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    guard let self = self, self.transport.isPhysicalDeviceConnected else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, self.connectionStatus == .disconnected else { return }
                        self.connect()
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.reconnectTimer = timer
        }
        if Thread.isMainThread {
            schedule()
        } else {
            DispatchQueue.main.async(execute: schedule)
        }
    }

    private func presentConnectionErrorAlert(_ error: BluetoothConnectionError) {
        if error == .alreadyConnecting {
            return
        }
        guard let app = NSApp else {
            Self.logTelemetry("Connection error alert suppressed (headless): \(error)")
            return
        }
        let alert = NSAlert()
        switch error {
        case .bluetoothOff:
            alert.messageText = "Bluetooth Is Turned Off"
            alert.informativeText = "Turn on Bluetooth in System Settings, then try reconnecting."
            alert.alertStyle = .informational
        case .deviceNotFound:
            alert.messageText = "Headphones Not Found"
            alert.informativeText = "Please pair your Sony headphones via macOS Bluetooth Settings."
            alert.alertStyle = .warning
        case .powerOffOrUnreachable:
            alert.messageText = "Headphones Powered Off"
            alert.informativeText = "Your headphones appear to be powered off or out of range. Power them on and try again."
            alert.alertStyle = .informational
        case .alreadyConnecting:
            return
        case .rfcommOpenFailed(let code):
            alert.messageText = "Could Not Connect"
            alert.informativeText = Self.friendlyRFCOMMErrorMessage(for: code)
            alert.alertStyle = .warning
        }
        alert.addButton(withTitle: "OK")
        app.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private static func friendlyRFCOMMErrorMessage(for code: Int32) -> String {
        switch code {
        case kIOReturnBusy, kIOReturnExclusiveAccess:
            return "The headphones control channel is currently busy (another app may be using it). Close other Sony apps and try again."
        case kIOReturnUnsupported:
            return "Your headphones did not expose a compatible control channel. Try reconnecting or re-pairing them in Bluetooth Settings."
        default:
            return "Unable to open the headphone control channel. Make sure your headphones are powered on, in range, and connected to this Mac."
        }
    }
}

import Foundation
import IOBluetooth
import IOKit
import SonyMDRProtocol

/// Concrete macOS `IOBluetoothRFCOMMChannel` transport implementation.
/// Serializes all channel mutations and synchronous writes on a dedicated serial `DispatchQueue`.
public final class IOBluetoothTransport: NSObject, BluetoothTransport, IOBluetoothRFCOMMChannelDelegate {
    public var onDataReceived: (([UInt8]) -> Void)?
    public var onStateChanged: ((ConnectionStatus) -> Void)?
    public var onConnectedDeviceInfo: ((_ deviceName: String, _ protocolVersion: SonyProtocolVersion) -> Void)?

    private static let targetDeviceNames = [
        "WH-1000XM4", "WH-1000XM5", "WH-1000XM3", "WH-CH720N", "WH-CH710N", "WF-1000XM4", "WF-1000XM5"
    ]

    // Sony MDR V1 RFCOMM Service UUID: 96cc203e-5068-46ad-b32d-e316f5e069ba
    private static let serviceUUIDV1Bytes: [UInt8] = [
        0x96, 0xcc, 0x20, 0x3e, 0x50, 0x68, 0x46, 0xad,
        0xb3, 0x2d, 0xe3, 0x16, 0xf5, 0xe0, 0x69, 0xba
    ]

    // Sony MDR V2 RFCOMM Service UUID: 956c7b26-d49a-4ba8-b03f-b17d393cb6e2
    private static let serviceUUIDV2Bytes: [UInt8] = [
        0x95, 0x6c, 0x7b, 0x26, 0xd4, 0x9a, 0x4b, 0xa8,
        0xb0, 0x3f, 0xb1, 0x7d, 0x39, 0x3c, 0xb6, 0xe2
    ]

    private let ioQueue = DispatchQueue(label: "com.sonyanc.rfcomm.io", qos: .userInitiated)
    private let stateLock = NSLock()

    private var activeChannel: IOBluetoothRFCOMMChannel?
    private var _isConnected: Bool = false
    private var isConnecting: Bool = false
    private var connectGeneration: UInt64 = 0
    private var _connectedDeviceName: String?
    private var detectedProtocolVersion: SonyProtocolVersion = .v1
    private var connectNotification: IOBluetoothUserNotification?
    private var isRegisteringConnectNotification: Bool = false
    private var deviceAvailableHandler: (() -> Void)?

    public override init() {
        super.init()
    }

    deinit {
        stopMonitoringDeviceConnections()
    }

    public var isConnected: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isConnected
    }

    public var isPhysicalDeviceConnected: Bool {
        stateLock.lock()
        let alreadyOpen = _isConnected
        let connectingNow = isConnecting
        stateLock.unlock()

        if alreadyOpen {
            return true
        }
        // Avoid probing IOBluetoothDevice concurrently while `ioQueue` is mid-connection.
        if connectingNow {
            return false
        }
        return findTargetDevice()?.isConnected() ?? false
    }

    public var connectedDeviceName: String? {
        stateLock.lock()
        if let cached = _connectedDeviceName {
            stateLock.unlock()
            return cached
        }
        let connectingNow = isConnecting
        stateLock.unlock()

        // Avoid blocking callers with synchronous XPC while holding `stateLock` or mid-connection.
        if connectingNow {
            return nil
        }
        return findTargetDevice()?.name
    }

    private func isConnectStale(generation: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return connectGeneration != generation
    }

    public func connect(
        forceReconnect: Bool,
        completion: @escaping (Result<SonyProtocolVersion, BluetoothConnectionError>) -> Void
    ) {
        stateLock.lock()
        if !forceReconnect && isConnecting {
            stateLock.unlock()
            completion(.failure(.alreadyConnecting))
            return
        }
        if !forceReconnect, _isConnected {
            let version = detectedProtocolVersion
            stateLock.unlock()
            completion(.success(version))
            return
        }
        connectGeneration &+= 1
        let myGeneration = connectGeneration
        isConnecting = true
        stateLock.unlock()

        ioQueue.async { [weak self] in
            guard let self = self else { return }

            if self.isConnectStale(generation: myGeneration) {
                completion(.failure(.alreadyConnecting))
                return
            }

            if forceReconnect {
                self.closeChannelOnIOQueue(keepConnectingFlag: true)
                // Give macOS bluetoothd time to finish tearing down the previous RFCOMM channel.
                Thread.sleep(forTimeInterval: 0.35)
                if self.isConnectStale(generation: myGeneration) {
                    completion(.failure(.alreadyConnecting))
                    return
                }
            }

            if let host = IOBluetoothHostController.default(),
               host.powerState == kBluetoothHCIPowerStateOFF {
                self.finishConnect(generation: myGeneration, result: .failure(.bluetoothOff), completion: completion)
                return
            }

            guard let device = self.findTargetDevice() else {
                self.finishConnect(generation: myGeneration, result: .failure(.deviceNotFound), completion: completion)
                return
            }

            if !device.isConnected() {
                let openConnResult = device.openConnection()
                guard openConnResult == kIOReturnSuccess else {
                    TelemetryLogger.shared.log(
                        "openConnection failed with status: \(openConnResult)",
                        category: "Bluetooth"
                    )
                    self.finishConnect(generation: myGeneration, result: .failure(.powerOffOrUnreachable), completion: completion)
                    return
                }
                Thread.sleep(forTimeInterval: 0.3)
                if self.isConnectStale(generation: myGeneration) {
                    completion(.failure(.alreadyConnecting))
                    return
                }
                guard device.isConnected() else {
                    self.finishConnect(generation: myGeneration, result: .failure(.powerOffOrUnreachable), completion: completion)
                    return
                }
            }

            let sdpResult = device.performSDPQuery(nil)
            if self.isConnectStale(generation: myGeneration) {
                completion(.failure(.alreadyConnecting))
                return
            }
            if sdpResult != kIOReturnSuccess {
                TelemetryLogger.shared.log(
                    "performSDPQuery failed with status: \(sdpResult)",
                    category: "Bluetooth"
                )
                let hasCachedServices = (device.services as? [IOBluetoothSDPServiceRecord])?.isEmpty == false
                if !device.isConnected() || Self.isUnreachableError(sdpResult) || !hasCachedServices {
                    self.finishConnect(generation: myGeneration, result: .failure(.powerOffOrUnreachable), completion: completion)
                    return
                }
            }

            guard let (channelID, version) = self.resolveRFCOMMChannelAndVersion(for: device) else {
                self.finishConnect(generation: myGeneration, result: .failure(.rfcommOpenFailed(kIOReturnUnsupported)), completion: completion)
                return
            }

            var channel: IOBluetoothRFCOMMChannel?
            var openResult = device.openRFCOMMChannelSync(&channel, withChannelID: channelID, delegate: self)

            // During forceReconnect, macOS bluetoothd may still be releasing the old RFCOMM channel.
            // Retry once silently before surfacing an error alert.
            if openResult != kIOReturnSuccess, forceReconnect, device.isConnected() {
                Thread.sleep(forTimeInterval: 0.5)
                if self.isConnectStale(generation: myGeneration) {
                    completion(.failure(.alreadyConnecting))
                    return
                }
                channel = nil
                openResult = device.openRFCOMMChannelSync(&channel, withChannelID: channelID, delegate: self)
            }

            guard openResult == kIOReturnSuccess, let openedChannel = channel else {
                TelemetryLogger.shared.log(
                    "openRFCOMMChannelSync (ch=\(channelID)) failed with status: \(openResult)",
                    category: "Bluetooth"
                )
                if !device.isConnected() || Self.isUnreachableError(openResult) {
                    self.finishConnect(generation: myGeneration, result: .failure(.powerOffOrUnreachable), completion: completion)
                } else {
                    self.finishConnect(generation: myGeneration, result: .failure(.rfcommOpenFailed(openResult)), completion: completion)
                }
                return
            }

            if self.isConnectStale(generation: myGeneration) {
                openedChannel.setDelegate(nil)
                openedChannel.close()
                completion(.failure(.alreadyConnecting))
                return
            }

            let deviceName = device.name ?? "WH-1000XM4"
            self.stateLock.lock()
            // Re-check staleness atomically before committing `activeChannel`.
            guard self.connectGeneration == myGeneration else {
                self.stateLock.unlock()
                openedChannel.setDelegate(nil)
                openedChannel.close()
                completion(.failure(.alreadyConnecting))
                return
            }
            self.activeChannel = openedChannel
            self._isConnected = true
            self.isConnecting = false
            self._connectedDeviceName = deviceName
            self.detectedProtocolVersion = version
            self.stateLock.unlock()

            self.onConnectedDeviceInfo?(deviceName, version)
            self.onStateChanged?(.connected)
            completion(.success(version))
        }
    }

    @discardableResult
    public func send(data: [UInt8]) -> Bool {
        guard !data.isEmpty, isConnected else { return false }

        ioQueue.async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let channel = self._isConnected ? self.activeChannel : nil
            self.stateLock.unlock()

            guard let ch = channel, ch.isOpen() else { return }
            let rawMTU = Int(ch.getMTU())
            let maxChunk = max(1, min(rawMTU > 0 ? rawMTU : 512, Int(UInt16.max)))

            var buffer = data
            var shouldDisconnect = false
            buffer.withUnsafeMutableBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var offset = 0
                while offset < rawBuf.count {
                    let chunkLen = min(maxChunk, rawBuf.count - offset)
                    let status = ch.writeSync(base.advanced(by: offset), length: UInt16(chunkLen))
                    if status != kIOReturnSuccess {
                        TelemetryLogger.shared.log(
                            "RFCOMM writeSync failed with status: \(status)",
                            category: "Bluetooth"
                        )
                        if Self.isUnreachableError(status) {
                            shouldDisconnect = true
                        }
                        break
                    }
                    offset += chunkLen
                }
            }
            if shouldDisconnect {
                self.closeChannelOnIOQueue()
                self.onStateChanged?(.disconnected)
            }
        }
        return true
    }

    public func disconnect() {
        stateLock.lock()
        connectGeneration &+= 1
        isConnecting = false
        stateLock.unlock()

        ioQueue.async { [weak self] in
            guard let self = self else { return }
            self.closeChannelOnIOQueue()
            self.onStateChanged?(.disconnected)
        }
    }

    public func querySystemBatteryFallback(completion: @escaping (Int?) -> Void) {
        stateLock.lock()
        let connectingNow = isConnecting
        stateLock.unlock()
        if connectingNow {
            completion(nil)
            return
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else {
                completion(nil)
                return
            }
            self.stateLock.lock()
            let stillConnecting = self.isConnecting
            self.stateLock.unlock()
            if stillConnecting {
                completion(nil)
                return
            }

            guard let dev = self.findTargetDevice(),
                  dev.isConnected() else {
                completion(nil)
                return
            }

            // 1. Safe IOBluetoothDevice KVC inspection (guarded by `responds(to:)`)
            let singleSelector = NSSelectorFromString("batteryPercentSingle")
            if dev.responds(to: singleSelector),
               let val = (dev.value(forKey: "batteryPercentSingle") as? NSNumber)?.intValue,
               val > 0 {
                completion(min(val, 100))
                return
            }

            let combinedSelector = NSSelectorFromString("batteryPercentCombined")
            if dev.responds(to: combinedSelector),
               let val = (dev.value(forKey: "batteryPercentCombined") as? NSNumber)?.intValue,
               val > 0 {
                completion(min(val, 100))
                return
            }

            // 2. Fallback to direct ioreg invocation without shell wrapper
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
            process.arguments = ["-c", "AppleDeviceManagementHIDEventService", "-r", "-l"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
                // Drain stdout BEFORE waitUntilExit() to prevent >64KB kernel pipe buffer deadlock.
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0,
                      let output = String(data: data, encoding: .utf8) else {
                    completion(nil)
                    return
                }

                let addr = dev.addressString?.replacingOccurrences(of: ":", with: "-").lowercased() ?? ""
                let devName = dev.name?.lowercased() ?? ""
                // Split by top-level IORegistry entry markers (`+-o `) so nested dicts stay intact.
                let entries = output.components(separatedBy: "+-o ")

                for entry in entries {
                    let lowerEntry = entry.lowercased()
                    let matchesAddr = !addr.isEmpty && lowerEntry.contains(addr)
                    let matchesName = !devName.isEmpty && lowerEntry.contains(devName)
                    guard matchesAddr || matchesName else { continue }

                    if let range = entry.range(of: "\"BatteryPercent\" = ") {
                        let sub = entry[range.upperBound...]
                        if let end = sub.firstIndex(of: "\n") {
                            let numStr = sub[..<end].trimmingCharacters(in: .whitespaces)
                            if let lvl = Int(numStr) {
                                completion(min(max(lvl, 0), 100))
                                return
                            }
                        }
                    }
                }
            } catch {
                TelemetryLogger.shared.log(
                    "ioreg battery query failed: \(error.localizedDescription)",
                    category: "Bluetooth"
                )
            }

            completion(nil)
        }
    }

    public func startMonitoringDeviceConnections(onDeviceAvailable: @escaping () -> Void) {
        stateLock.lock()
        deviceAvailableHandler = onDeviceAvailable
        let shouldRegister = (connectNotification == nil && !isRegisteringConnectNotification)
        if shouldRegister {
            isRegisteringConnectNotification = true
        }
        stateLock.unlock()

        if shouldRegister {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let note = IOBluetoothDevice.register(
                    forConnectNotifications: self,
                    selector: #selector(self.deviceConnectedNotification(_:device:))
                )
                self.stateLock.lock()
                if self.connectNotification == nil {
                    self.connectNotification = note
                    self.isRegisteringConnectNotification = false
                    self.stateLock.unlock()
                } else {
                    self.isRegisteringConnectNotification = false
                    self.stateLock.unlock()
                    note?.unregister()
                }
            }
        }
    }

    public func stopMonitoringDeviceConnections() {
        stateLock.lock()
        let note = connectNotification
        connectNotification = nil
        isRegisteringConnectNotification = false
        deviceAvailableHandler = nil
        stateLock.unlock()

        guard let note = note else { return }
        if Thread.isMainThread {
            note.unregister()
        } else {
            DispatchQueue.main.async {
                note.unregister()
            }
        }
    }

    // MARK: - IOBluetoothRFCOMMChannelDelegate

    public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        if status != kIOReturnSuccess {
            TelemetryLogger.shared.log("rfcommChannelOpenComplete failed with status: \(status)", category: "Bluetooth")
            stateLock.lock()
            let wasOpen = (activeChannel === rfcommChannel)
            if wasOpen {
                activeChannel = nil
                _isConnected = false
            }
            stateLock.unlock()
            if wasOpen {
                onStateChanged?(.disconnected)
            }
        }
    }

    public func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data: UnsafeMutableRawPointer!, length: Int) {
        guard let data = data, length > 0, let incomingChannel = rfcommChannel else { return }
        stateLock.lock()
        let active = activeChannel
        let connected = _isConnected
        stateLock.unlock()

        guard connected, let active = active, active.getID() == incomingChannel.getID() else { return }

        let ptr = data.assumingMemoryBound(to: UInt8.self)
        let bytes = Array(UnsafeBufferPointer(start: ptr, count: length))
        onDataReceived?(bytes)
    }

    public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        stateLock.lock()
        let matchesActive = (activeChannel === rfcommChannel)
        if matchesActive {
            activeChannel = nil
            _isConnected = false
            isConnecting = false
        }
        stateLock.unlock()

        if matchesActive {
            onStateChanged?(.disconnected)
        }
    }

    // MARK: - Private Helpers

    @objc private func deviceConnectedNotification(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard isTargetDevice(device) else {
            return
        }
        stateLock.lock()
        let handler = deviceAvailableHandler
        stateLock.unlock()
        handler?()
    }

    private func isTargetDevice(_ device: IOBluetoothDevice) -> Bool {
        if hasSonyMDRService(device) {
            return true
        }
        guard let name = device.name else { return false }
        return Self.targetDeviceNames.contains(where: { name.contains($0) })
    }

    private func hasSonyMDRService(_ device: IOBluetoothDevice) -> Bool {
        guard let services = device.services as? [IOBluetoothSDPServiceRecord], !services.isEmpty else {
            return false
        }
        let uuidV1 = IOBluetoothSDPUUID(bytes: Self.serviceUUIDV1Bytes, length: Self.serviceUUIDV1Bytes.count)
        let uuidV2 = IOBluetoothSDPUUID(bytes: Self.serviceUUIDV2Bytes, length: Self.serviceUUIDV2Bytes.count)
        return services.contains { service in
            service.hasService(from: [uuidV1]) || service.hasService(from: [uuidV2])
        }
    }

    private func findTargetDevice() -> IOBluetoothDevice? {
        guard let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return nil
        }
        // Prefer an already-connected target device when multiple Sony headsets are paired.
        let matching = devices.filter { isTargetDevice($0) }
        return matching.first(where: { $0.isConnected() }) ?? matching.first
    }

    private func resolveRFCOMMChannelAndVersion(for device: IOBluetoothDevice) -> (BluetoothRFCOMMChannelID, SonyProtocolVersion)? {
        let uuidV1 = IOBluetoothSDPUUID(bytes: Self.serviceUUIDV1Bytes, length: Self.serviceUUIDV1Bytes.count)
        let uuidV2 = IOBluetoothSDPUUID(bytes: Self.serviceUUIDV2Bytes, length: Self.serviceUUIDV2Bytes.count)

        if let services = device.services as? [IOBluetoothSDPServiceRecord], !services.isEmpty {
            for service in services where service.hasService(from: [uuidV1]) {
                var tempID: BluetoothRFCOMMChannelID = 0
                if service.getRFCOMMChannelID(&tempID) == kIOReturnSuccess {
                    return (tempID, .v1)
                }
            }
            for service in services where service.hasService(from: [uuidV2]) {
                var tempID: BluetoothRFCOMMChannelID = 0
                if service.getRFCOMMChannelID(&tempID) == kIOReturnSuccess {
                    return (tempID, .v2)
                }
            }
            for service in services where service.getServiceName() == "Serial HPC" {
                var tempID: BluetoothRFCOMMChannelID = 0
                if service.getRFCOMMChannelID(&tempID) == kIOReturnSuccess {
                    return (tempID, .v1)
                }
            }
            // Non-empty SDP table without any Sony MDR service -> do not blindly open channel 9.
            return nil
        }

        // Only fall back to channel 9 when SDP cache is empty and device name matches a known Sony model.
        if let name = device.name, Self.targetDeviceNames.contains(where: { name.contains($0) }) {
            return (9, .v1)
        }
        return nil
    }

    private func closeChannelOnIOQueue(keepConnectingFlag: Bool = false) {
        stateLock.lock()
        let channel = activeChannel
        activeChannel = nil
        _isConnected = false
        if !keepConnectingFlag {
            isConnecting = false
        }
        stateLock.unlock()

        channel?.setDelegate(nil)
        channel?.close()
    }

    private static func isUnreachableError(_ code: IOReturn) -> Bool {
        switch code {
        case kIOReturnOffline,
             kIOReturnNotResponding,
             kIOReturnNoDevice,
             kIOReturnNotReady,
             kIOReturnTimeout,
             kIOReturnNotOpen,
             kIOReturnAborted:
            return true
        default:
            return false
        }
    }

    private func finishConnect(
        generation: UInt64,
        result: Result<SonyProtocolVersion, BluetoothConnectionError>,
        completion: @escaping (Result<SonyProtocolVersion, BluetoothConnectionError>) -> Void
    ) {
        stateLock.lock()
        guard connectGeneration == generation else {
            stateLock.unlock()
            completion(.failure(.alreadyConnecting))
            return
        }
        isConnecting = false
        if case .failure = result {
            _isConnected = false
            activeChannel = nil
        }
        stateLock.unlock()

        if case .failure = result {
            onStateChanged?(.disconnected)
        }
        completion(result)
    }
}

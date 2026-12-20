import Foundation
import SonyMDRProtocol

/// Errors emitted while establishing a Bluetooth RFCOMM connection.
public enum BluetoothConnectionError: Error, Equatable {
    case bluetoothOff
    case deviceNotFound
    case powerOffOrUnreachable
    case alreadyConnecting
    case rfcommOpenFailed(Int32)
}

/// Abstract transport layer for communicating with Sony headphones.
/// Enables dependency injection and deterministic unit testing without physical Bluetooth hardware.
public protocol BluetoothTransport: AnyObject {
    /// Callback triggered whenever raw bytes arrive from the physical or mock link.
    var onDataReceived: (([UInt8]) -> Void)? { get set }

    /// Callback triggered whenever the underlying link closes or drops unexpectedly.
    var onStateChanged: ((ConnectionStatus) -> Void)? { get set }

    /// Callback triggered when device identification and protocol generation are resolved.
    var onConnectedDeviceInfo: ((_ deviceName: String, _ protocolVersion: SonyProtocolVersion) -> Void)? { get set }

    /// Indicates whether an RFCOMM channel (or mock link) is currently open.
    var isConnected: Bool { get }

    /// Indicates whether the target Sony headset currently has an active macOS Bluetooth link.
    var isPhysicalDeviceConnected: Bool { get }

    /// Name of the currently paired/target Sony device, if available.
    var connectedDeviceName: String? { get }

    /// Connects to the paired Sony headset.
    func connect(forceReconnect: Bool, completion: @escaping (Result<SonyProtocolVersion, BluetoothConnectionError>) -> Void)

    /// Dispatches raw framed bytes across the underlying transport.
    @discardableResult
    func send(data: [UInt8]) -> Bool

    /// Closes the active transport channel.
    func disconnect()

    /// Queries macOS HID/Bluetooth battery level as a pre-RFCOMM fallback.
    func querySystemBatteryFallback(completion: @escaping (Int?) -> Void)

    /// Begins monitoring OS Bluetooth device connection notifications.
    func startMonitoringDeviceConnections(onDeviceAvailable: @escaping () -> Void)
}

/// Deterministic in-memory mock transport for automated testing.
public final class MockBluetoothTransport: BluetoothTransport {
    public var onDataReceived: (([UInt8]) -> Void)?
    public var onStateChanged: ((ConnectionStatus) -> Void)?
    public var onConnectedDeviceInfo: ((_ deviceName: String, _ protocolVersion: SonyProtocolVersion) -> Void)?

    private let lock = NSLock()
    private var _isConnected: Bool = false
    private var _isPhysicalDeviceConnected: Bool = true
    private var _connectedDeviceName: String? = "WH-1000XM4"
    private var _protocolVersion: SonyProtocolVersion = .v1
    private var _connectResult: Result<SonyProtocolVersion, BluetoothConnectionError>?
    private var _fallbackBatteryLevel: Int?
    private var _sentPackets: [[UInt8]] = []
    private var _connectCallCount: Int = 0
    private var _disconnectCallCount: Int = 0

    public var isConnected: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _isConnected }
        set { lock.lock(); _isConnected = newValue; lock.unlock() }
    }

    public var isPhysicalDeviceConnected: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _isPhysicalDeviceConnected }
        set { lock.lock(); _isPhysicalDeviceConnected = newValue; lock.unlock() }
    }

    public var connectedDeviceName: String? {
        get { lock.lock(); defer { lock.unlock() }; return _connectedDeviceName }
        set { lock.lock(); _connectedDeviceName = newValue; lock.unlock() }
    }

    public var protocolVersion: SonyProtocolVersion {
        get { lock.lock(); defer { lock.unlock() }; return _protocolVersion }
        set { lock.lock(); _protocolVersion = newValue; lock.unlock() }
    }

    public var connectResult: Result<SonyProtocolVersion, BluetoothConnectionError>? {
        get { lock.lock(); defer { lock.unlock() }; return _connectResult }
        set { lock.lock(); _connectResult = newValue; lock.unlock() }
    }

    public var fallbackBatteryLevel: Int? {
        get { lock.lock(); defer { lock.unlock() }; return _fallbackBatteryLevel }
        set { lock.lock(); _fallbackBatteryLevel = newValue; lock.unlock() }
    }

    public var sentPackets: [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        return _sentPackets
    }

    public var connectCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _connectCallCount
    }

    public var disconnectCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _disconnectCallCount
    }

    public init() {}

    public func connect(
        forceReconnect: Bool,
        completion: @escaping (Result<SonyProtocolVersion, BluetoothConnectionError>) -> Void
    ) {
        lock.lock()
        _connectCallCount += 1
        if _isConnected && !forceReconnect {
            let version = _protocolVersion
            lock.unlock()
            completion(.success(version))
            return
        }
        let result = _connectResult ?? .success(_protocolVersion)
        let name = _connectedDeviceName ?? "WH-1000XM4"
        switch result {
        case .success(let version):
            _protocolVersion = version
            _isConnected = true
            lock.unlock()
            onConnectedDeviceInfo?(name, version)
            onStateChanged?(.connected)
            completion(.success(version))
        case .failure(let error):
            _isConnected = false
            lock.unlock()
            onStateChanged?(.disconnected)
            completion(.failure(error))
        }
    }

    @discardableResult
    public func send(data: [UInt8]) -> Bool {
        lock.lock()
        guard _isConnected else {
            lock.unlock()
            return false
        }
        _sentPackets.append(data)
        lock.unlock()
        return true
    }

    public func disconnect() {
        lock.lock()
        _disconnectCallCount += 1
        _isConnected = false
        lock.unlock()
        onStateChanged?(.disconnected)
    }

    public func querySystemBatteryFallback(completion: @escaping (Int?) -> Void) {
        completion(fallbackBatteryLevel)
    }

    public func startMonitoringDeviceConnections(onDeviceAvailable: @escaping () -> Void) {}

    /// Simulates incoming bytes from the headphones.
    public func simulateIncoming(bytes: [UInt8]) {
        onDataReceived?(bytes)
    }

    /// Simulates an unexpected RFCOMM link drop.
    public func simulateDisconnect() {
        isConnected = false
        onStateChanged?(.disconnected)
    }

    /// Clears captured outbound packets.
    public func clearSentPackets() {
        lock.lock()
        _sentPackets.removeAll()
        lock.unlock()
    }
}

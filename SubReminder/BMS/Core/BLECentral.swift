import Foundation
import CoreBluetooth
import Combine

enum BLEError: LocalizedError {
    case poweredOff
    case notConnected
    case missingCharacteristic(String)
    case timeout(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .poweredOff:
            return "蓝牙未开启"
        case .notConnected:
            return "设备未连接"
        case .missingCharacteristic(let name):
            return "固件中没有 \(name) 特征"
        case .timeout(let name):
            return "\(name)超时"
        case .failed(let name):
            return name
        }
    }
}

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var lastSeen: Date
    /// 广播里带 FEF5（SUOTA）服务，基本可以确定是这块屏
    var hasSUOTA: Bool = false
}

/// 单例式 BLE 中央控制器：负责扫描、连接、发现服务、串行写入。
/// 所有 CBCentralManager 回调都跑在主队列，写入按队列串行执行，避免多个特征写入互相踩。
final class BLECentral: NSObject, ObservableObject {

    let log = EventLog()

    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isConnected = false
    @Published private(set) var ready = false
    @Published private(set) var connectedName = ""
    @Published private(set) var connectedID: UUID?
    @Published private(set) var rssi: Int?
    @Published private(set) var characteristicCount = 0
    @Published private(set) var writeLimit = 20

    /// 连接断开时回调（OTA 流程依赖它判断设备是否已经重启）
    var onDisconnect: (() -> Void)?

    lazy var updater = SUOTAUpdater(central: self)
    lazy var screenConfig = ScreenConfig(central: self)

    private(set) var peripheral: CBPeripheral?

    private var manager: CBCentralManager!
    private var found: [UUID: CBPeripheral] = [:]
    private var chars: [String: CBCharacteristic] = [:]
    private var handlers: [String: (Data) -> Void] = [:]
    private var notifyHandlers: [String: (Error?) -> Void] = [:]
    private var readHandlers: [String: (Result<Data, Error>) -> Void] = [:]
    private var connectHandler: ((Result<Void, Error>) -> Void)?
    private var connectWatchdog: DispatchWorkItem?
    private var pendingServices = 0
    private var scanToken = 0

    private struct WriteOp {
        let characteristic: CBCharacteristic
        let data: Data
        let type: CBCharacteristicWriteType
        let done: (Error?) -> Void
    }

    private var writes: [WriteOp] = []
    private var writing = false

    override init() {
        super.init()
        manager = CBCentralManager(delegate: self,
                                   queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    // MARK: - 扫描

    func startScan() {
        guard manager.state == .poweredOn else {
            log.add("蓝牙未就绪（\(stateText(manager.state))），无法扫描")
            return
        }
        guard !isScanning else { return }
        devices.removeAll()
        found.removeAll()
        isScanning = true
        scanToken += 1
        let token = scanToken
        manager.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        log.add("开始扫描…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self = self, self.isScanning, self.scanToken == token else { return }
            self.stopScan()
            self.log.add("扫描 20 秒，自动停止")
        }
    }

    func stopScan() {
        guard isScanning else { return }
        manager.stopScan()
        isScanning = false
        log.add("停止扫描，共发现 \(devices.count) 个设备")
    }

    // MARK: - 连接

    func connect(_ device: DiscoveredDevice, completion: @escaping (Result<Void, Error>) -> Void) {
        guard manager.state == .poweredOn else {
            completion(.failure(BLEError.poweredOff))
            return
        }
        guard let target = found[device.id] else {
            completion(.failure(BLEError.failed("设备已不在扫描列表，请重新扫描")))
            return
        }
        stopScan()
        if let current = peripheral {
            manager.cancelPeripheralConnection(current)
        }
        connectHandler = completion
        peripheral = target
        target.delegate = self
        manager.connect(target, options: nil)
        log.add("连接 \(device.name)…")

        let item = DispatchWorkItem { [weak self] in
            guard let self = self, let handler = self.connectHandler else { return }
            self.connectHandler = nil
            self.manager.cancelPeripheralConnection(target)
            handler(.failure(BLEError.timeout("连接")))
        }
        connectWatchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: item)
    }

    func disconnect() {
        guard let target = peripheral else { return }
        manager.cancelPeripheralConnection(target)
    }

    // MARK: - 特征操作

    func key(_ uuid: CBUUID) -> String {
        return uuid.uuidString.uppercased()
    }

    func characteristic(_ uuid: CBUUID) -> CBCharacteristic? {
        return chars[key(uuid)]
    }

    func setNotify(_ enabled: Bool, for characteristic: CBCharacteristic, completion: ((Error?) -> Void)? = nil) {
        guard let target = peripheral else {
            completion?(BLEError.notConnected)
            return
        }
        if let completion = completion {
            notifyHandlers[key(characteristic.uuid)] = completion
        }
        target.setNotifyValue(enabled, for: characteristic)
    }

    func observe(_ uuid: CBUUID, handler: @escaping (Data) -> Void) {
        handlers[key(uuid)] = handler
    }

    /// 读取一次特征值。连续读同一个特征时请串行调用；底层只保留一个一次性回调。
    func read(_ uuid: CBUUID) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            guard let target = peripheral,
                  let characteristic = characteristic(uuid) else {
                continuation.resume(throwing: BLEError.missingCharacteristic(uuid.uuidString))
                return
            }
            readHandlers[key(uuid)] = { result in
                continuation.resume(with: result)
            }
            target.readValue(for: characteristic)
        }
    }

    func write(_ data: Data,
               to characteristic: CBCharacteristic,
               type: CBCharacteristicWriteType = .withResponse,
               completion: @escaping (Error?) -> Void) {
        guard peripheral != nil else {
            completion(BLEError.notConnected)
            return
        }
        writes.append(WriteOp(characteristic: characteristic, data: data, type: type, done: completion))
        drainWrites()
    }

    func cancelWrites() {
        let pending = writes
        writes.removeAll()
        writing = false
        for op in pending {
            op.done(BLEError.failed("已取消"))
        }
    }

    private func drainWrites() {
        while !writing {
            guard !writes.isEmpty else { return }
            guard let target = peripheral else {
                let pending = writes
                writes.removeAll()
                for op in pending { op.done(BLEError.notConnected) }
                return
            }
            let op = writes[0]
            if op.type == .withoutResponse {
                target.writeValue(op.data, for: op.characteristic, type: .withoutResponse)
                writes.removeFirst()
                op.done(nil)
                continue
            }
            writing = true
            target.writeValue(op.data, for: op.characteristic, type: .withResponse)
            return
        }
    }

    private func finishConnect(_ result: Result<Void, Error>) {
        let handler = connectHandler
        connectHandler = nil
        switch result {
        case .success:
            ready = true
            log.add("服务发现完成，共 \(chars.count) 个特征")
        case .failure(let error):
            ready = false
            log.add("准备失败：\(error.localizedDescription)")
        }
        handler?(result)
    }

    private func stateText(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "已就绪"
        case .poweredOff: return "已关闭"
        case .unauthorized: return "无权限"
        case .unsupported: return "不支持"
        case .resetting: return "重置中"
        default: return "未知"
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BLECentral: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        state = central.state
        log.add("蓝牙状态：\(stateText(central.state))")
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        guard RSSI.intValue != 127, RSSI.intValue < 0 else { return }
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = advName ?? peripheral.name ?? "未命名设备"
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let hasSUOTA = advertised.contains(CBUUID(string: "FEF5"))
        found[peripheral.identifier] = peripheral
        let item = DiscoveredDevice(id: peripheral.identifier,
                                    name: name,
                                    rssi: RSSI.intValue,
                                    lastSeen: Date(),
                                    hasSUOTA: hasSUOTA)
        if let index = devices.firstIndex(where: { $0.id == item.id }) {
            devices[index] = item
        } else {
            devices.append(item)
            log.add("发现 \(name)  \(RSSI.intValue) dBm")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        self.peripheral = peripheral
        peripheral.delegate = self
        connectedName = peripheral.name ?? ""
        connectedID = peripheral.identifier
        isConnected = true
        ready = false
        writeLimit = max(20, peripheral.maximumWriteValueLength(for: .withResponse))
        log.add("已连接，开始发现服务…（单次可写 \(writeLimit) 字节）")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        isConnected = false
        let failure = error ?? BLEError.failed("连接失败")
        log.add("连接失败：\(failure.localizedDescription)")
        finishConnect(.failure(failure))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let wasConnected = isConnected
        isConnected = false
        ready = false
        chars.removeAll()
        handlers.removeAll()
        notifyHandlers.removeAll()
        let pendingReads = readHandlers
        let pendingWrites = writes
        readHandlers.removeAll()
        characteristicCount = 0
        writeLimit = 20
        writes.removeAll()
        writing = false
        for completion in pendingReads.values {
            completion(.failure(BLEError.notConnected))
        }
        for operation in pendingWrites {
            operation.done(BLEError.notConnected)
        }
        if let error = error {
            log.add("连接断开：\(error.localizedDescription)")
        } else if wasConnected {
            log.add("连接已断开")
        }
        if wasConnected {
            onDisconnect?()
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BLECentral: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            log.add("发现服务失败：\(error.localizedDescription)")
            finishConnect(.failure(error))
            return
        }
        chars.removeAll()
        let services = peripheral.services ?? []
        pendingServices = services.count
        if services.isEmpty {
            finishConnect(.success(()))
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        if let characteristics = service.characteristics {
            for characteristic in characteristics {
                chars[key(characteristic.uuid)] = characteristic
            }
        }
        pendingServices -= 1
        if pendingServices <= 0 {
            characteristicCount = chars.count
            finishConnect(.success(()))
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        let key = key(characteristic.uuid)
        if let error = error {
            if let readHandler = readHandlers.removeValue(forKey: key) {
                readHandler(.failure(error))
            }
            return
        }
        guard let data = characteristic.value else { return }
        handlers[key]?(data)
        if let readHandler = readHandlers.removeValue(forKey: key) {
            readHandler(.success(data))
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        let handler = notifyHandlers.removeValue(forKey: key(characteristic.uuid))
        handler?(error)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard writing else { return }
        writing = false
        guard !writes.isEmpty else { return }
        let op = writes.removeFirst()
        op.done(error)
        drainWrites()
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        rssi = RSSI.intValue
    }
}

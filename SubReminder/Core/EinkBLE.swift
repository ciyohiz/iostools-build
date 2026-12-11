import Foundation
import CoreBluetooth

/// 墨水屏时钟的蓝牙校时客户端。
/// 协议：服务 b7e1a000-…，时间特征 b7e1a001-… 写 8 字节小端 Unix 秒；
/// 信息特征 b7e1a002-… 可读，返回 "固件版本|当前 epoch"。
final class EinkBLEManager: NSObject, ObservableObject {

    enum Link: Equatable {
        case bluetoothOff
        case unauthorized
        case idle
        case scanning
        case connecting(String)
        case connected(String)
        case synced(String, Date)
        case failed(String)
    }

    static let serviceUUID = CBUUID(string: "b7e1a000-1c3d-4a5e-9f20-6d8c2b4e7a10")
    static let timeUUID = CBUUID(string: "b7e1a001-1c3d-4a5e-9f20-6d8c2b4e7a10")
    static let infoUUID = CBUUID(string: "b7e1a002-1c3d-4a5e-9f20-6d8c2b4e7a10")
    static let namePrefix = "EPD-CLOCK"

    @Published private(set) var link: Link = .idle
    @Published private(set) var lastSync: Date?
    @Published private(set) var deviceInfo: String?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var timeChar: CBCharacteristic?
    private var infoChar: CBCharacteristic?
    private var wantsSync = false
    private var scanTimeout: DispatchWorkItem?

    var isBusy: Bool {
        switch link {
        case .scanning, .connecting: return true
        default: return false
        }
    }

    var isConnected: Bool {
        if case .connected = link { return true }
        return false
    }

    // MARK: - 对外操作

    /// 进入页面时调用：自动扫描、连接、校时
    func start() {
        wantsSync = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: true])
        } else {
            beginScanIfPossible()
        }
    }

    /// 离开页面时调用：断开并停止扫描
    func stop() {
        wantsSync = false
        scanTimeout?.cancel()
        scanTimeout = nil
        central?.stopScan()
        if let peripheral = peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        timeChar = nil
        infoChar = nil
        if !isBusy { link = .idle }
    }

    /// 手动校时：已连上就再写一次；没连上就重新扫描
    func syncNow() {
        wantsSync = true
        if let peripheral = peripheral, let timeChar = timeChar, peripheral.state == .connected {
            writeTime(on: peripheral, characteristic: timeChar)
        } else {
            beginScanIfPossible()
        }
    }

    // MARK: - 内部

    private func beginScanIfPossible() {
        guard let central = central, central.state == .poweredOn else { return }
        scanTimeout?.cancel()
        central.stopScan()
        link = .scanning
        central.scanForPeripherals(withServices: [Self.serviceUUID],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])

        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, case .scanning = self.link else { return }
            self.central?.stopScan()
            self.link = .failed("没找到设备，确认屏幕已经进入蓝牙校时窗口")
        }
        scanTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
    }

    private func writeTime(on peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        var epoch = Int64(Date().timeIntervalSince1970)
        var little = epoch.littleEndian
        let data = withUnsafeBytes(of: &little) { Data($0) }
        peripheral.writeValue(data, for: characteristic, type: .withResponse)
    }
}

// MARK: - CBCentralManagerDelegate

extension EinkBLEManager: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if wantsSync { beginScanIfPossible() }
        case .unauthorized:
            link = .unauthorized
        case .poweredOff, .unsupported, .resetting, .unknown:
            link = .bluetoothOff
        @unknown default:
            link = .bluetoothOff
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let name = peripheral.name
            ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? Self.namePrefix
        guard name.hasPrefix(Self.namePrefix) || peripheral.name?.hasPrefix(Self.namePrefix) == true else { return }

        central.stopScan()
        scanTimeout?.cancel()
        self.peripheral = peripheral
        peripheral.delegate = self
        link = .connecting(name)
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let name = peripheral.name ?? Self.namePrefix
        link = .connecting(name)
        peripheral.discoverServices([Self.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        self.peripheral = nil
        link = .failed("连接失败：\(error?.localizedDescription ?? "未知原因")")
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        self.peripheral = nil
        timeChar = nil
        infoChar = nil
        /* 校时成功后主动断开是正常流程，保留「已校时」状态给界面看 */
        if case .synced = link { return }
        link = .idle
    }
}

// MARK: - CBPeripheralDelegate

extension EinkBLEManager: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
            link = .failed("设备上没有找到校时服务")
            return
        }
        peripheral.discoverCharacteristics([Self.timeUUID, Self.infoUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard error == nil else {
            link = .failed("读取特征失败：\(error!.localizedDescription)")
            return
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == Self.timeUUID { timeChar = characteristic }
            if characteristic.uuid == Self.infoUUID { infoChar = characteristic }
        }
        let name = peripheral.name ?? Self.namePrefix
        link = .connected(name)

        if let timeChar = timeChar {
            writeTime(on: peripheral, characteristic: timeChar)
        } else {
            link = .failed("设备没有时间特征")
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        let name = peripheral.name ?? Self.namePrefix
        if let error = error {
            link = .failed("写入失败：\(error.localizedDescription)")
            return
        }
        let now = Date()
        lastSync = now
        link = .synced(name, now)

        if let infoChar = infoChar {
            peripheral.readValue(for: infoChar)
        }

        // 给设备一点时间把画面刷出来，再断开省电
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            if let peripheral = self.peripheral {
                self.central?.cancelPeripheralConnection(peripheral)
            }
            self.wantsSync = false
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard error == nil, let data = characteristic.value else { return }
        deviceInfo = String(data: data, encoding: .utf8)
    }
}

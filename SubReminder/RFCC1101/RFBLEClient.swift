import Foundation
import CoreBluetooth
import Combine

struct RFDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
}

enum RFBLEConnectionState: Equatable {
    case idle
    case scanning
    case connecting(String)
    case connected
    case failed(String)

    var text: String {
        switch self {
        case .idle: return "未连接"
        case .scanning: return "正在扫描 RF-C3…"
        case .connecting(let name): return "正在连接 \(name)…"
        case .connected: return "已连接"
        case .failed(let message): return message
        }
    }
}

/// RF·C3_CC1101 v2.8.0 BLE JSON 通道。
/// 协议见固件工程 BLE_PROTOCOL.md：NUS Service，TX Notify 按 \n 分隔 JSON。
@MainActor
final class RFBLEClient: NSObject, ObservableObject {
    static let serviceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    static let rxUUID = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    static let txUUID = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

    @Published private(set) var connectionState: RFBLEConnectionState = .idle
    @Published private(set) var devices: [RFDevice] = []
    @Published private(set) var connectedName: String?
    @Published private(set) var status: [String: Any]?
    @Published private(set) var logLines: [String] = []
    @Published var notice: String?

    private lazy var central = CBCentralManager(delegate: self, queue: .main)
    private var peripheral: CBPeripheral?
    private var rxCharacteristic: CBCharacteristic?
    private var txCharacteristic: CBCharacteristic?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var scanTimer: Timer?
    private var connectTimer: Timer?
    private var rxBuffer = Data()
    private var nextRequestID = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var timeouts: [Int: Timer] = [:]

    var isConnected: Bool { connectionState == .connected }

    var listenMask: Int {
        intValue("listenMask") ?? 0
    }

    var listening: Bool {
        boolValue("listening") ?? false
    }

    var autoSave: Bool {
        if let cfg = status?["config"] as? [String: Any] {
            return cfg["autoSave"] as? Bool ?? false
        }
        return false
    }

    var bitMask: Int {
        if let cfg = status?["config"] as? [String: Any] {
            return cfg["bitMask"] as? Int ?? 0
        }
        return 0
    }

    var repeatCount: Int {
        if let cfg = status?["config"] as? [String: Any] {
            return cfg["repeatCount"] as? Int ?? 1
        }
        return 1
    }

    func intValue(_ key: String) -> Int? {
        if let v = status?[key] as? Int { return v }
        if let n = status?[key] as? NSNumber { return n.intValue }
        return nil
    }

    func boolValue(_ key: String) -> Bool? {
        if let v = status?[key] as? Bool { return v }
        if let n = status?[key] as? NSNumber { return n.boolValue }
        return nil
    }

    func stringValue(_ key: String) -> String? {
        status?[key] as? String
    }

    // MARK: - 扫描连接

    func startScan() {
        guard central.state == .poweredOn else {
            if central.state == .unauthorized {
                fail("没有蓝牙权限，请在系统设置中允许蓝牙")
            } else if central.state == .poweredOff {
                fail("蓝牙未开启")
            } else {
                fail("蓝牙尚未就绪")
            }
            return
        }

        devices = []
        discovered.removeAll()
        connectionState = .scanning
        appendLog("开始扫描 RF-C3 设备")
        // 部分固件/iOS 组合在广播包中携带 128-bit Service UUID 不稳定；
        // 先全量扫描，再按设备名或 NUS UUID 过滤。
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.stopScan()
            }
        }
    }

    func stopScan() {
        scanTimer?.invalidate()
        scanTimer = nil
        if central.state == .poweredOn { central.stopScan() }
        if connectionState == .scanning { connectionState = .idle }
    }

    func connect(_ device: RFDevice) {
        guard let target = discovered[device.id] else {
            fail("设备已离开扫描范围，请重新扫描")
            return
        }
        stopScan()
        connectTimer?.invalidate()
        if let old = peripheral, old.identifier != target.identifier {
            central.cancelPeripheralConnection(old)
        }
        peripheral = target
        target.delegate = self
        connectedName = device.name
        connectionState = .connecting(device.name)
        central.connect(target, options: nil)

        connectTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isConnected else { return }
                if let p = self.peripheral { self.central.cancelPeripheralConnection(p) }
                self.fail("连接超时，请靠近设备后重试")
            }
        }
    }

    func disconnect() {
        connectTimer?.invalidate()
        connectTimer = nil
        scanTimer?.invalidate()
        scanTimer = nil
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        resetLink()
        connectionState = .idle
        connectedName = nil
    }

    private func resetLink() {
        for (_, cont) in pending {
            cont.resume(throwing: RFClientError.notConnected)
        }
        pending.removeAll()
        timeouts.values.forEach { $0.invalidate() }
        timeouts.removeAll()
        rxBuffer.removeAll()
        rxCharacteristic = nil
        txCharacteristic = nil
        connectTimer?.invalidate()
        connectTimer = nil
    }

    private func fail(_ message: String) {
        connectionState = .failed(message)
        notice = message
        appendLog(message)
    }

    // MARK: - JSON 请求

    @discardableResult
    func request(_ command: String,
                 extra: [String: Any] = [:],
                 timeout: TimeInterval = 6) async throws -> [String: Any] {
        guard isConnected, let rx = rxCharacteristic, let p = peripheral else {
            throw RFClientError.notConnected
        }

        let id = nextRequestID
        nextRequestID += 1
        var payload = extra
        payload["id"] = id
        payload["cmd"] = command

        guard JSONSerialization.isValidJSONObject(payload),
              var data = try? JSONSerialization.data(withJSONObject: payload) else {
            throw RFClientError.encode
        }
        data.append(0x0A)

        let maxWrite = p.maximumWriteValueLength(for: .withResponse)
        guard data.count <= maxWrite else { throw RFClientError.tooLarge }

        return try await withCheckedThrowingContinuation { cont in
            pending[id] = cont
            timeouts[id] = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.timeouts.removeValue(forKey: id)?.invalidate()
                    if let waiting = self.pending.removeValue(forKey: id) {
                        waiting.resume(throwing: RFClientError.timeout(command))
                    }
                }
            }
            p.writeValue(data, for: rx, type: .withResponse)
            self.appendLog("→ \(command) #\(id)")
        }
    }

    func refresh() async {
        do {
            _ = try await request("state")
        } catch {
            notice = error.localizedDescription
        }
    }

    func setListening(_ enabled: Bool) async {
        do {
            _ = try await request("listen", extra: ["enable": enabled])
        } catch {
            notice = error.localizedDescription
        }
    }

    func setBandMask(_ mask: Int) async {
        guard mask > 0 else {
            notice = "至少保留一个监听频段"
            return
        }
        do {
            _ = try await request("bands", extra: ["mask": mask])
        } catch {
            notice = error.localizedDescription
        }
    }

    func setAutoSave(_ enabled: Bool) async {
        do {
            _ = try await request("config", extra: ["autoSave": enabled])
        } catch {
            notice = error.localizedDescription
        }
    }

    func setBitMask(_ mask: Int) async {
        guard mask > 0 else {
            notice = "24/32bit 至少选择一项"
            return
        }
        do {
            _ = try await request("config", extra: ["bitMask": mask])
        } catch {
            notice = error.localizedDescription
        }
    }

    func setRepeatCount(_ count: Int) async {
        do {
            _ = try await request("config", extra: ["repeatCount": count])
        } catch {
            notice = error.localizedDescription
        }
    }

    private func handleIncoming(_ data: Data) {
        rxBuffer.append(data)
        while let newline = rxBuffer.firstIndex(of: 0x0A) {
            let lineData = rxBuffer.subdata(in: 0..<newline)
            rxBuffer.removeSubrange(0...newline)
            guard !lineData.isEmpty,
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                appendLog("收到无法解析的数据")
                continue
            }
            handleJSON(json)
        }
    }

    private func handleJSON(_ json: [String: Any]) {
        if let cmd = json["cmd"] as? String {
            appendLog("← \(cmd)")
            if ["state", "listen", "bands", "config"].contains(cmd),
               json["ok"] as? Bool != false {
                status = json
            }
        }

        if let id = json["id"] as? Int,
           let cont = pending.removeValue(forKey: id) {
            timeouts.removeValue(forKey: id)?.invalidate()
            if json["ok"] as? Bool == false {
                let error = json["error"] as? String ?? "device_error"
                let detail = json["detail"] as? String
                cont.resume(throwing: RFClientError.device(error, detail))
            } else {
                cont.resume(returning: json)
            }
        }
    }

    private func appendLog(_ text: String) {
        let stamp = DateFormatter.timeFormatter.string(from: Date())
        logLines.append("\(stamp) \(text)")
        if logLines.count > 30 { logLines.removeFirst(logLines.count - 30) }
    }
}

extension RFBLEClient: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            if central.state == .poweredOn, connectionState == .scanning {
                startScan()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let advertisedUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let peripheralName = peripheral.name ?? localName
        let matchesName = peripheralName?.range(of: "RF-C3", options: .caseInsensitive) != nil
        let matchesService = advertisedUUIDs.contains(Self.serviceUUID)
        guard matchesName || matchesService else { return }

        Task { @MainActor in
            let name = peripheralName ?? "RF-C3"
            let device = RFDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
            discovered[peripheral.identifier] = peripheral
            if let idx = devices.firstIndex(where: { $0.id == device.id }) {
                devices[idx] = device
            } else {
                devices.append(device)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            connectTimer?.invalidate()
            connectionState = .connected
            appendLog("已连接，发现服务…")
            peripheral.discoverServices([Self.serviceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            resetLink()
            fail("连接失败：\(error?.localizedDescription ?? "未知错误")")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            resetLink()
            connectionState = .idle
            connectedName = nil
            appendLog("连接已断开")
        }
    }
}

extension RFBLEClient: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let error { fail("服务发现失败：\(error.localizedDescription)"); return }
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
                fail("未找到 RF BLE 服务")
                return
            }
            peripheral.discoverCharacteristics([Self.rxUUID, Self.txUUID], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        Task { @MainActor in
            if let error { fail("特征发现失败：\(error.localizedDescription)"); return }
            guard let chars = service.characteristics else { return }
            for ch in chars {
                if ch.uuid == Self.rxUUID { rxCharacteristic = ch }
                if ch.uuid == Self.txUUID {
                    txCharacteristic = ch
                    peripheral.setNotifyValue(true, for: ch)
                }
            }
            if rxCharacteristic != nil && txCharacteristic != nil {
                appendLog("BLE 通道就绪")
                _ = try? await request("state")
            } else {
                fail("BLE 特征不完整")
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard characteristic.uuid == RFBLEClient.txUUID, let data = characteristic.value else { return }
        Task { @MainActor in
            handleIncoming(data)
        }
    }
}

enum RFClientError: LocalizedError {
    case notConnected
    case encode
    case tooLarge
    case timeout(String)
    case device(String, String?)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "BLE 尚未连接"
        case .encode: return "请求编码失败"
        case .tooLarge: return "单条 BLE 请求超过 MTU"
        case .timeout(let cmd): return "等待设备响应超时：\(cmd)"
        case .device(let error, let detail):
            if let detail { return "\(error)：\(detail)" }
            return error
        }
    }
}

private extension DateFormatter {
    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

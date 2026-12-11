import Foundation
import CoreBluetooth
import CryptoKit

// MARK: - 扫描到的设备

struct ChargerDiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var advertisement: ChargerAdvertisement?
    var lastSeen: Date

    static func == (lhs: ChargerDiscoveredDevice, rhs: ChargerDiscoveredDevice) -> Bool {
        return lhs.id == rhs.id
    }
}

// MARK: - 日志

struct ChargerLogEntry: Identifiable {
    let id = UUID()
    let time: Date
    let text: String
}

// MARK: - 固件升级阶段

enum ChargerFirmwarePhase: Equatable {
    case idle
    case preparing
    case sending
    case validating
    case success
    case failed

    var text: String {
        switch self {
        case .idle: return "待升级"
        case .preparing: return "准备中"
        case .sending: return "写入固件"
        case .validating: return "设备校验中"
        case .success: return "升级成功"
        case .failed: return "升级失败"
        }
    }

    var isRunning: Bool {
        return self == .preparing || self == .sending || self == .validating
    }
}

// MARK: - 蓝牙管理器

final class ChargerBLEManager: NSObject, ObservableObject {
    static let shared = ChargerBLEManager()

    // 对外状态
    @Published var bluetoothState: CBManagerState = .unknown
    @Published var isScanning = false
    @Published var devices: [ChargerDiscoveredDevice] = []
    @Published var recentDevices: [ChargerSavedDevice] = ChargerSavedDevice.loadAll()
    @Published var isConnected = false
    @Published var isConnecting = false
    @Published var connectedDevice: ChargerDiscoveredDevice?
    @Published var realtime: ChargerRealtimeInfo?
    @Published var basicSettings: ChargerSettingInfo?
    @Published var advancedSettings: ChargerAdvancedSettings?
    @Published var logs: [ChargerLogEntry] = []
    @Published var toast: String?
    @Published var lastError: String?
    @Published var calibrationValue: UInt16?
    @Published var deviceLocked: Bool = false

    // 固件升级
    @Published var firmwarePhase: ChargerFirmwarePhase = .idle
    @Published var firmwareProgress: Double = 0
    @Published var firmwareMessage: String = ""
    @Published var firmwareFileName: String = ""
    @Published var firmwareSHA256: String = ""
    @Published var firmwareFileSize: Int = 0

    // 内部对象
    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var initialReadDone = false

    private var connectedPeripheral: CBPeripheral?
    private var serviceMap: [String: CBService] = [:]
    private var characteristicMap: [String: CBCharacteristic] = [:]
    private var calibrationCompletion: ((ChargerCalibrationResponse) -> Void)?
    private var calibrationTimer: Timer?
    private var calibrationPending = false

    // 固件升级内部状态
    private var firmwareData: Data?
    private var firmwarePackets: [Data] = []
    private var firmwarePacketIndex = 0
    private var firmwareTimeoutTimer: Timer?
    private var firmwareSendingTimer: Timer?
    private let firmwareChunkSize = 200
    private let firmwarePacketInterval: TimeInterval = 0.05

    private override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: - 日志

    func log(_ text: String) {
        let entry = ChargerLogEntry(time: Date(), text: text)
        DispatchQueue.main.async {
            self.logs.insert(entry, at: 0)
            if self.logs.count > 400 {
                self.logs.removeLast(self.logs.count - 400)
            }
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    private func show(_ message: String) {
        DispatchQueue.main.async {
            self.toast = message
        }
    }

    // MARK: - 扫描

    func startScan() {
        guard central.state == .poweredOn else {
            show("蓝牙未开启")
            return
        }
        if isScanning { return }
        devices.removeAll()
        isScanning = true
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        log("开始扫描（前缀 BF_Charger_）")
    }

    func stopScan() {
        guard isScanning else { return }
        central.stopScan()
        isScanning = false
        log("停止扫描")
    }

    // MARK: - 连接

    func connect(_ device: ChargerDiscoveredDevice) {
        guard let peripheral = peripherals[device.id] else {
            show("设备句柄失效，请重新扫描")
            return
        }
        stopScan()
        isConnecting = true
        lastError = nil
        log("连接设备 \(device.name)")
        central.connect(peripheral, options: nil)
    }

    func disconnect() {
        if let p = connectedPeripheral {
            central.cancelPeripheralConnection(p)
            log("断开连接 \(p.name ?? "")")
        }
        cleanupConnection()
    }

    private func cleanupConnection() {
        stopFirmwareTimers()
        connectedPeripheral = nil
        connectedDevice = nil
        serviceMap.removeAll()
        characteristicMap.removeAll()
        initialReadDone = false
        isConnected = false
        isConnecting = false
        realtime = nil
        basicSettings = nil
        advancedSettings = nil
        calibrationPending = false
        calibrationCompletion = nil
        calibrationTimer?.invalidate()
        calibrationTimer = nil
        if firmwarePhase.isRunning {
            firmwarePhase = .failed
            firmwareMessage = "连接已断开"
        }
    }

    // MARK: - 读取

    func readBasicSettings() {
        guard let c = characteristicMap["FF12"] else {
            log("FF12 特征尚未就绪")
            return
        }
        connectedPeripheral?.readValue(for: c)
        log("读取基础设置 FF12")
    }

    func readAdvancedSettings() {
        guard let c = characteristicMap["FF14"] else {
            log("FF14 特征尚未就绪")
            return
        }
        connectedPeripheral?.readValue(for: c)
        log("读取高级设置 FF14")
    }

    // MARK: - 写入

    @discardableResult
    private func write(_ data: Data, key: String, verbose: Bool = true) -> Bool {
        guard let p = connectedPeripheral, let c = characteristicMap[key] else {
            show("设备未提供 \(key) 特征")
            return false
        }
        let type: CBCharacteristicWriteType = c.properties.contains(.write) ? .withResponse : .withoutResponse
        p.writeValue(data, for: c, type: type)
        if verbose {
            log("写入 \(key)：\(ChargerByteUtil.hexSpaced(data))")
        }
        return true
    }

    func writeNormalSetting(_ setting: ChargerNormalSetting) {
        guard isConnected else { show("设备未连接"); return }
        if write(setting.toFrame(), key: "FF22") {
            show("常规设置已发送")
        }
    }

    func writeAdvanced(_ settings: ChargerAdvancedSettings, protocolVersion: String) {
        guard isConnected else { show("设备未连接"); return }
        if write(settings.toFrame(protocolVersion: protocolVersion), key: "FF14") {
            show("高级设置已发送")
        }
    }

    func readConfig() {
        guard let c = characteristicMap["FF40"] else {
            show("设备未提供 FF40 特征")
            return
        }
        connectedPeripheral?.readValue(for: c)
        log("读取完整配置 FF40")
    }

    func writeConfig(_ config: ChargerCurveConfig) {
        guard isConnected else { show("设备未连接"); return }
        if write(config.toFrame(), key: "FF40") {
            show("完整曲线配置已发送")
        }
    }

    func setDeviceLock(_ locked: Bool) {
        guard isConnected else { show("设备未连接"); return }
        var b = [UInt8](repeating: 0, count: 3)
        b[0] = locked ? 161 : 168
        let crc = ChargerCRC16.calculate([b[0]])
        b[1] = UInt8(crc >> 8)
        b[2] = UInt8(crc & 0xFF)
        if write(Data(b), key: "FF18") {
            deviceLocked = locked
            show(locked ? "已发送锁定命令" : "已发送解锁命令")
        }
    }

    // MARK: - 电压校准

    func calibrate(increase: Bool, completion: @escaping (ChargerCalibrationResponse) -> Void) {
        guard isConnected, let c = characteristicMap["FF13"] else {
            completion(ChargerCalibrationResponse(currentValue: 0, status: .timeout, crcValid: false))
            return
        }
        calibrationCompletion = completion
        calibrationPending = true
        calibrationTimer?.invalidate()
        calibrationTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            guard let self = self, self.calibrationPending else { return }
            self.calibrationPending = false
            self.calibrationCompletion?(ChargerCalibrationResponse(currentValue: 0, status: .timeout, crcValid: false))
            self.calibrationCompletion = nil
        }
        var b = [UInt8](repeating: 0, count: 3)
        b[0] = increase ? 0 : 1
        let crc = ChargerCRC16.calculate([b[0]])
        b[1] = UInt8(crc >> 8)
        b[2] = UInt8(crc & 0xFF)
        if let p = connectedPeripheral {
            let type: CBCharacteristicWriteType = c.properties.contains(.write) ? .withResponse : .withoutResponse
            p.writeValue(Data(b), for: c, type: type)
            log("电压校准 \(increase ? "增加" : "减小")")
        }
    }

    // MARK: - 固件升级

    func loadFirmware(url: URL) {
        do {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard data.count > 0 else {
                show("固件文件为空")
                return
            }
            firmwareData = data
            firmwareFileName = url.lastPathComponent
            firmwareFileSize = data.count
            let digest = SHA256.hash(data: data)
            firmwareSHA256 = digest.map { String(format: "%02x", $0) }.joined()
            firmwarePhase = .idle
            firmwareProgress = 0
            firmwareMessage = "已选择 \(url.lastPathComponent)"
            log("载入固件 \(url.lastPathComponent)，\(data.count) 字节")
        } catch {
            show("读取固件失败：\(error.localizedDescription)")
        }
    }

    func clearFirmware() {
        firmwareData = nil
        firmwareFileName = ""
        firmwareSHA256 = ""
        firmwareFileSize = 0
        firmwarePhase = .idle
        firmwareProgress = 0
        firmwareMessage = ""
    }

    func startFirmwareUpgrade() {
        guard isConnected, let peripheral = connectedPeripheral else {
            show("设备未连接")
            return
        }
        guard let data = firmwareData, data.count > 0 else {
            show("请先选择固件文件")
            return
        }
        guard characteristicMap["FF30"] != nil,
              characteristicMap["FF31"] != nil,
              characteristicMap["FF32"] != nil,
              characteristicMap["FF33"] != nil else {
            show("设备不支持固件升级（缺少 FF03 服务）")
            return
        }
        let maxLen = peripheral.maximumWriteValueLength(for: .withResponse)
        if maxLen > 0 && maxLen < 204 {
            show("当前连接写入长度不足（\(maxLen) 字节），无法升级")
            return
        }

        firmwarePhase = .preparing
        firmwareProgress = 0
        firmwareMessage = "计算校验值…"
        firmwarePacketIndex = 0
        firmwarePackets.removeAll()

        let bytes = [UInt8](data)
        let packetCount = (bytes.count + firmwareChunkSize - 1) / firmwareChunkSize
        for i in 0..<packetCount {
            let start = i * firmwareChunkSize
            let end = min(start + firmwareChunkSize, bytes.count)
            let chunk = Array(bytes[start..<end])
            firmwarePackets.append(ChargerFirmwareFrames.dataPacket(index: UInt16(i & 0xFFFF), payload: chunk))
        }

        let digest = SHA256.hash(data: data)
        let sha = [UInt8](digest)
        let name = String(firmwareFileName.prefix(32))
        let meta = ChargerFirmwareFrames.metadata(fileSize: UInt32(bytes.count),
                                           fileName: name,
                                           sha256: sha,
                                           packetCount: UInt16(packetCount & 0xFFFF))
        log("开始升级：\(bytes.count) 字节，\(packetCount) 包，SHA256 \(firmwareSHA256)")
        if !write(meta, key: "FF30") {
            firmwarePhase = .failed
            firmwareMessage = "元数据发送失败"
            return
        }
        firmwarePhase = .sending
        sendNextFirmwarePacket()
    }

    private func sendNextFirmwarePacket() {
        guard firmwarePhase == .sending else { return }
        if firmwarePacketIndex >= firmwarePackets.count {
            sendFirmwareStartCommand()
            return
        }
        let packet = firmwarePackets[firmwarePacketIndex]
        if !write(packet, key: "FF31", verbose: false) {
            firmwarePhase = .failed
            firmwareMessage = "数据包发送失败（\(firmwarePacketIndex)）"
            return
        }
        firmwarePacketIndex += 1
        firmwareProgress = min(0.99, Double(firmwarePacketIndex) / Double(max(1, firmwarePackets.count)))
        firmwareMessage = "写入中 \(firmwarePacketIndex)/\(firmwarePackets.count)"

        var delay = firmwarePacketInterval
        if firmwarePacketIndex % 5 == 0 { delay += firmwarePacketInterval }
        firmwareSendingTimer?.invalidate()
        firmwareSendingTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.sendNextFirmwarePacket()
        }
    }

    private func sendFirmwareStartCommand() {
        guard write(ChargerFirmwareFrames.command(1), key: "FF33") else {
            firmwarePhase = .failed
            firmwareMessage = "启动命令发送失败"
            return
        }
        firmwarePhase = .validating
        firmwareProgress = 1.0
        firmwareMessage = "设备校验中，请勿断电…"
        log("固件下发完成，等待设备校验")
        firmwareTimeoutTimer?.invalidate()
        firmwareTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 120.0, repeats: false) { [weak self] _ in
            guard let self = self, self.firmwarePhase == .validating else { return }
            self.firmwarePhase = .failed
            self.firmwareMessage = "设备校验超时（120 秒）"
            self.log("固件校验超时")
        }
    }

    private func stopFirmwareTimers() {
        firmwareSendingTimer?.invalidate()
        firmwareSendingTimer = nil
        firmwareTimeoutTimer?.invalidate()
        firmwareTimeoutTimer = nil
    }

    private func handleFirmwareStatus(_ bytes: [UInt8]) {
        guard let first = bytes.first else { return }
        log("固件状态：\(first)")
        guard let status = ChargerFirmwareStatus(rawValue: first) else { return }
        switch status {
        case .success:
            stopFirmwareTimers()
            firmwarePhase = .success
            firmwareProgress = 1.0
            firmwareMessage = "升级成功，请按提示断电重启设备"
        case .failed:
            stopFirmwareTimers()
            firmwarePhase = .failed
            firmwareMessage = "设备报告升级失败"
        case .validating:
            firmwarePhase = .validating
            firmwareMessage = "设备校验中，请勿断电…"
        case .transmitting:
            firmwarePhase = .sending
        }
    }

    var firmwareDataIsEmpty: Bool {
        return firmwareData == nil || (firmwareData?.isEmpty ?? true)
    }

    // MARK: - 设备持久化

    func rememberConnectedDevice() {
        guard let d = connectedDevice else { return }
        let saved = ChargerSavedDevice(id: d.id.uuidString,
                                name: d.name,
                                eg1155Id: d.advertisement?.eg1155Id ?? "",
                                firmwareVersion: d.advertisement?.firmwareVersion ?? "",
                                lastConnected: Date())
        ChargerSavedDevice.remember(saved)
        recentDevices = ChargerSavedDevice.loadAll()
    }
}

// MARK: - CBCentralManagerDelegate

extension ChargerBLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        DispatchQueue.main.async {
            self.bluetoothState = central.state
        }
        switch central.state {
        case .poweredOn:
            log("蓝牙已就绪")
        case .poweredOff:
            log("蓝牙已关闭")
            DispatchQueue.main.async {
                self.isScanning = false
                self.isConnected = false
            }
        case .unauthorized:
            log("蓝牙未授权")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let name = peripheral.name ?? advName
        guard name.contains("BF_Charger") else { return }

        var payload: [UInt8] = []
        if let m = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
            payload = [UInt8](m)
        } else if let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
                  let first = serviceData.values.first {
            payload = [UInt8](first)
        }
        let adv = ChargerBroadcastParser.parse(payload)
        peripherals[peripheral.identifier] = peripheral

        let device = ChargerDiscoveredDevice(id: peripheral.identifier,
                                      name: name,
                                      rssi: RSSI.intValue,
                                      advertisement: adv,
                                      lastSeen: Date())
        DispatchQueue.main.async {
            if let index = self.devices.firstIndex(where: { $0.id == device.id }) {
                // 合并时保留已解析到的广播
                if device.advertisement != nil {
                    self.devices[index] = device
                } else {
                    self.devices[index].rssi = device.rssi
                    self.devices[index].lastSeen = device.lastSeen
                }
            } else {
                self.devices.append(device)
            }
            self.devices.sort { $0.rssi > $1.rssi }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        connectedPeripheral = peripheral
        isConnected = true
        isConnecting = false
        if let d = devices.first(where: { $0.id == peripheral.identifier }) {
            connectedDevice = d
        } else {
            connectedDevice = ChargerDiscoveredDevice(id: peripheral.identifier,
                                               name: peripheral.name ?? "BF_Charger",
                                               rssi: 0,
                                               advertisement: nil,
                                               lastSeen: Date())
        }
        log("已连接 \(peripheral.name ?? "")，开始发现服务")
        peripheral.discoverServices(nil)
        rememberConnectedDevice()
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        isConnecting = false
        lastError = error?.localizedDescription ?? "连接失败"
        log("连接失败：\(lastError ?? "")")
        show("连接失败：\(lastError ?? "")")
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        log("设备已断开 \(peripheral.name ?? "")")
        cleanupConnection()
        if let e = error {
            show("连接断开：\(e.localizedDescription)")
        }
    }
}

// MARK: - CBPeripheralDelegate

extension ChargerBLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = error {
            log("发现服务失败：\(e.localizedDescription)")
            return
        }
        for service in peripheral.services ?? [] {
            let key = service.uuid.uuidString.uppercased()
            serviceMap[key] = service
            peripheral.discoverCharacteristics(nil, for: service)
        }
        log("发现服务：\((peripheral.services ?? []).map { $0.uuid.uuidString }.joined(separator: ", "))")
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        if let e = error {
            log("发现特征失败：\(e.localizedDescription)")
            return
        }
        for c in service.characteristics ?? [] {
            let uuid = c.uuid.uuidString.uppercased()
            let short = shortUUID(uuid)
            characteristicMap[short] = c
            if short == "FF11" || short == "FF13" || short == "FF32" {
                peripheral.setNotifyValue(true, for: c)
            }
            log("特征 \(short) 属性 \(propertiesText(c.properties))")
        }
        if !initialReadDone && characteristicMap["FF12"] != nil && characteristicMap["FF14"] != nil {
            initialReadDone = true
            readBasicSettings()
            readAdvancedSettings()
        }
    }

    private func shortUUID(_ uuid: String) -> String {
        if uuid.count == 4 { return uuid }
        if uuid.hasPrefix("0000") && uuid.count >= 8 {
            let start = uuid.index(uuid.startIndex, offsetBy: 4)
            let end = uuid.index(start, offsetBy: 4)
            return String(uuid[start..<end])
        }
        return uuid.uppercased()
    }

    private func propertiesText(_ p: CBCharacteristicProperties) -> String {
        var items: [String] = []
        if p.contains(.read) { items.append("read") }
        if p.contains(.write) { items.append("write") }
        if p.contains(.writeWithoutResponse) { items.append("writeNoRsp") }
        if p.contains(.notify) { items.append("notify") }
        return items.joined(separator: "|")
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let e = error {
            log("读取 \(characteristic.uuid.uuidString) 失败：\(e.localizedDescription)")
            return
        }
        guard let value = characteristic.value else { return }
        let bytes = [UInt8](value)
        let key = shortUUID(characteristic.uuid.uuidString.uppercased())
        switch key {
        case "FF11":
            if let info = ChargerRealtimeInfo.parse(bytes) {
                DispatchQueue.main.async {
                    self.realtime = info
                    self.deviceLocked = info.isLocked
                }
            }
        case "FF12":
            if let info = ChargerSettingInfo.parse(bytes) {
                DispatchQueue.main.async { self.basicSettings = info }
                log("基础设置：目标 \(String(format: "%.2f", info.targetVoltage))V / \(String(format: "%.2f", info.targetCurrent))A，上限 \(String(format: "%.1f", info.maxVoltage))V / \(String(format: "%.1f", info.maxCurrent))A / \(String(format: "%.0f", info.maxPower))W")
            }
        case "FF14":
            if let info = ChargerAdvancedSettings.parse(bytes) {
                DispatchQueue.main.async { self.advancedSettings = info }
                log("高级设置：风扇 \(info.fanSpeedPercentage)%，定时 \(info.timerEnabled ? "开" : "关")，恒功率 \(info.constantPowerEnabled ? "开" : "关")")
            }
        case "FF13":
            if calibrationPending, let resp = ChargerCalibrationResponse.parse(bytes) {
                calibrationPending = false
                calibrationTimer?.invalidate()
                calibrationTimer = nil
                DispatchQueue.main.async { self.calibrationValue = resp.currentValue }
                calibrationCompletion?(resp)
                calibrationCompletion = nil
                log("校准响应：\(resp.currentValue)，\(resp.status.text)")
            }
        case "FF32":
            handleFirmwareStatus(bytes)
        case "FF40":
            log("FF40 返回：\(ChargerByteUtil.hexSpaced(bytes))")
        default:
            log("收到 \(key)：\(ChargerByteUtil.hexSpaced(bytes))")
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let e = error {
            log("写入 \(characteristic.uuid.uuidString) 失败：\(e.localizedDescription)")
            if firmwarePhase == .sending {
                DispatchQueue.main.async {
                    self.firmwarePhase = .failed
                    self.firmwareMessage = "写入失败：\(e.localizedDescription)"
                }
                stopFirmwareTimers()
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        let key = shortUUID(characteristic.uuid.uuidString.uppercased())
        if let e = error {
            log("订阅 \(key) 失败：\(e.localizedDescription)")
        } else {
            log("订阅 \(key) \(characteristic.isNotifying ? "成功" : "关闭")")
        }
    }
}

// MARK: - 最近设备

struct ChargerSavedDevice: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var eg1155Id: String
    var firmwareVersion: String
    var lastConnected: Date

    static let key = "bf_recent_devices"

    static func loadAll() -> [ChargerSavedDevice] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ChargerSavedDevice].self, from: data)) ?? []
    }

    static func saveAll(_ list: [ChargerSavedDevice]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func remember(_ device: ChargerSavedDevice) {
        var list = loadAll()
        list.removeAll { $0.eg1155Id == device.eg1155Id || $0.id == device.id }
        list.insert(device, at: 0)
        if list.count > 10 { list = Array(list.prefix(10)) }
        saveAll(list)
    }
}

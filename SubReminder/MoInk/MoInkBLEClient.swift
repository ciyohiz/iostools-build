import Foundation
import CoreBluetooth
import Combine

struct MoInkBLEDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    var rssi: Int
}

enum MoInkBLEState: Equatable {
    case idle
    case scanning
    case connecting(String)
    case connected
    case failed(String)

    var text: String {
        switch self {
        case .idle: return "未连接"
        case .scanning: return "正在扫描…"
        case .connecting(let name): return "正在连接 \(name)…"
        case .connected: return "已连接"
        case .failed(let message): return message
        }
    }
}

private final class MoInkBLECommand {
    let payload: [String: Any]
    let timeout: TimeInterval
    let completion: (Result<Data, Error>) -> Void

    init(payload: [String: Any],
         timeout: TimeInterval,
         completion: @escaping (Result<Data, Error>) -> Void) {
        self.payload = payload
        self.timeout = timeout
        self.completion = completion
    }
}

final class MoInkBLEClient: NSObject, ObservableObject {
    static let serviceUUID = CBUUID(string: "7A1C0001-6D6F-696E-6B00-000000000001")
    static let commandUUID = CBUUID(string: "7A1C0001-6D6F-696E-6B00-000000000002")
    static let dataUUID = CBUUID(string: "7A1C0001-6D6F-696E-6B00-000000000003")
    static let statusUUID = CBUUID(string: "7A1C0001-6D6F-696E-6B00-000000000004")

    @Published private(set) var state: MoInkBLEState = .idle
    @Published private(set) var devices: [MoInkBLEDevice] = []
    @Published private(set) var connectedName: String?
    @Published private(set) var isReady = false
    @Published private(set) var lastError: String?
    @Published private(set) var transferProgress: Double?
    @Published private(set) var transferText = ""

    private lazy var central: CBCentralManager = CBCentralManager(
        delegate: self,
        queue: .main,
        options: [CBCentralManagerOptionShowPowerAlertKey: true]
    )
    private var peripheral: CBPeripheral?
    private var commandChar: CBCharacteristic?
    private var dataChar: CBCharacteristic?
    private var statusChar: CBCharacteristic?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var scanTimer: Timer?
    private var connectTimer: Timer?

    private var token: String?
    private var commandQueue: [MoInkBLECommand] = []
    private var activeCommand: MoInkBLECommand?
    private var commandTimer: Timer?
    private var commandWriteStep: (() -> Void)?
    private var commandWriteCompletion: ((Result<Void, Error>) -> Void)?
    private var pendingReadyWrite: (() -> Void)?
    private var binaryAbort: ((Error) -> Void)?

    private var statusChunks: [Int: Data] = [:]
    private var statusTotal = 0
    private var connectCompletion: ((Result<Void, Error>) -> Void)?
    private var shouldScanWhenReady = false

    override init() {
        super.init()
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    var isScanning: Bool {
        if case .scanning = state { return true }
        return false
    }

    // MARK: - 扫描 / 连接

    func startScan() {
        guard central.state == .poweredOn else {
            shouldScanWhenReady = true
            if central.state == .unauthorized {
                fail("没有蓝牙权限，请到系统设置里允许墨印使用蓝牙")
            } else if central.state == .poweredOff {
                fail("蓝牙未开启，请先在系统设置里打开蓝牙")
            }
            return
        }
        if isConnected { return }

        shouldScanWhenReady = false
        devices = []
        discovered.removeAll()
        state = .scanning
        lastError = nil
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            self?.stopScan()
        }
    }

    func stopScan() {
        scanTimer?.invalidate()
        scanTimer = nil
        if central.state == .poweredOn {
            central.stopScan()
        }
        if case .scanning = state {
            state = isConnected ? .connected : .idle
        }
    }

    func connect(to device: MoInkBLEDevice,
                 completion: @escaping (Result<Void, Error>) -> Void) {
        guard central.state == .poweredOn else {
            completion(.failure(MoInkAPIError(message: "蓝牙未开启")))
            return
        }
        guard let target = discovered[device.id] ?? peripheral, target.identifier == device.id else {
            completion(.failure(MoInkAPIError(message: "设备已离开扫描范围，请重新扫描")))
            return
        }
        stopScan()
        if peripheral?.identifier == target.identifier && isReady {
            completion(.success(()))
            return
        }

        if let old = connectCompletion {
            old(.failure(MoInkAPIError(message: "已切换到另一台设备")))
            connectCompletion = nil
        }
        if let old = peripheral {
            central.cancelPeripheralConnection(old)
        }
        resetConnectionState(keepDevices: true)
        connectCompletion = completion
        peripheral = target
        target.delegate = self
        connectedName = device.name
        state = .connecting(device.name)
        lastError = nil
        central.connect(target, options: nil)

        connectTimer?.invalidate()
        connectTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if !self.isReady {
                self.fail("连接超时，请靠近设备后重试")
                if let p = self.peripheral {
                    self.central.cancelPeripheralConnection(p)
                }
                self.connectCompletion?(.failure(MoInkAPIError(message: "连接超时")))
                self.connectCompletion = nil
            }
        }
    }

    func disconnect() {
        shouldScanWhenReady = false
        stopScan()
        connectTimer?.invalidate()
        connectTimer = nil
        if let completion = connectCompletion {
            completion(.failure(MoInkAPIError(message: "已取消连接")))
            connectCompletion = nil
        }
        if let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
        resetConnectionState(keepDevices: true)
        connectedName = nil
        state = .idle
    }

    private func resetConnectionState(keepDevices: Bool) {
        connectTimer?.invalidate()
        connectTimer = nil
        commandTimer?.invalidate()
        commandTimer = nil
        commandWriteStep = nil
        commandWriteCompletion = nil
        if let active = activeCommand {
            active.completion(.failure(MoInkAPIError(message: "蓝牙连接已断开")))
            activeCommand = nil
        }
        for item in commandQueue {
            item.completion(.failure(MoInkAPIError(message: "蓝牙连接已断开")))
        }
        commandQueue.removeAll()
        pendingReadyWrite = nil
        binaryAbort?(MoInkAPIError(message: "蓝牙连接已断开"))
        binaryAbort = nil
        token = nil
        isReady = false
        commandChar = nil
        dataChar = nil
        statusChar = nil
        statusChunks.removeAll()
        statusTotal = 0
        transferProgress = nil
        transferText = ""
        if !keepDevices { devices = [] }
    }

    private func fail(_ message: String) {
        lastError = message
        state = .failed(message)
    }

    // MARK: - 命令

    func send(_ payload: [String: Any],
              timeout: TimeInterval = 15,
              completion: @escaping (Result<Data, Error>) -> Void) {
        commandQueue.append(MoInkBLECommand(payload: payload, timeout: timeout, completion: completion))
        pumpCommand()
    }

    private func pumpCommand() {
        guard activeCommand == nil,
              !commandQueue.isEmpty,
              let p = peripheral, p.state == .connected,
              let ch = commandChar else { return }

        let command = commandQueue.removeFirst()
        var body = command.payload
        let cmd = (body["cmd"] as? String) ?? ""
        if cmd != "info" {
            guard let token = token else {
                command.completion(.failure(MoInkAPIError(message: "蓝牙尚未完成鉴权，请重新连接")))
                pumpCommand()
                return
            }
            body["tok"] = token
        }

        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body, options: []) else {
            command.completion(.failure(MoInkAPIError(message: "命令格式错误")))
            pumpCommand()
            return
        }
        guard data.count <= 320 else {
            command.completion(.failure(MoInkAPIError(message: "命令过长（\(data.count) B），请改用 WiFi 通道")))
            pumpCommand()
            return
        }

        activeCommand = command
        writeCommandData(data, peripheral: p, characteristic: ch) { [weak self] result in
            if case .failure(let error) = result {
                self?.finishActive(.failure(error))
            }
        }
        commandTimer?.invalidate()
        commandTimer = Timer.scheduledTimer(withTimeInterval: command.timeout, repeats: false) { [weak self] _ in
            self?.finishActive(.failure(MoInkAPIError(message: "蓝牙命令超时，请重试")))
        }
    }

    private func writeCommandData(_ data: Data,
                                  peripheral p: CBPeripheral,
                                  characteristic ch: CBCharacteristic,
                                  completion: @escaping (Result<Void, Error>) -> Void) {
        let maxLen = p.maximumWriteValueLength(for: .withResponse)
        if data.count <= maxLen {
            p.writeValue(data, for: ch, type: .withResponse)
            completion(.success(()))
            return
        }

        let payload = max(1, maxLen - 5)
        var packets: [Data] = []
        var offset = 0
        while offset < data.count {
            let n = min(payload, data.count - offset)
            var packet = Data([0x43])
            var off = UInt16(offset)
            var total = UInt16(data.count)
            packet.append(contentsOf: withUnsafeBytes(of: &off) { Array($0) })
            packet.append(contentsOf: withUnsafeBytes(of: &total) { Array($0) })
            packet.append(data.subdata(in: offset..<(offset + n)))
            packets.append(packet)
            offset += n
        }

        commandWriteCompletion = completion
        var index = 0
        func sendNext() {
            guard index < packets.count else {
                let done = commandWriteCompletion
                commandWriteCompletion = nil
                commandWriteStep = nil
                done?(.success(()))
                return
            }
            let packet = packets[index]
            index += 1
            commandWriteStep = { sendNext() }
            p.writeValue(packet, for: ch, type: .withResponse)
        }
        sendNext()
    }

    private func finishActive(_ result: Result<Data, Error>) {
        guard let command = activeCommand else { return }
        activeCommand = nil
        commandTimer?.invalidate()
        commandTimer = nil
        commandWriteStep = nil
        commandWriteCompletion = nil
        command.completion(result)
        pumpCommand()
    }

    private func handleStatus(_ data: Data) {
        guard data.count >= 5, data[0] == 0x53 else { return }
        let seq = Int(data[1]) | (Int(data[2]) << 8)
        let total = Int(data[3]) | (Int(data[4]) << 8)
        guard total > 0, total <= 64 else { return }
        if seq == 0 {
            statusChunks.removeAll()
            statusTotal = total
        }
        guard total == statusTotal, seq < total else { return }
        statusChunks[seq] = data.subdata(in: 5..<data.count)
        guard statusChunks.count == total else { return }

        var joined = Data()
        for i in 0..<total {
            guard let part = statusChunks[i] else { return }
            joined.append(part)
        }
        statusChunks.removeAll()
        handleStatusJSON(joined)
    }

    private func handleStatusJSON(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return }

        if let evt = dict["evt"] as? String, evt == "progress" {
            let done = (dict["done"] as? NSNumber)?.doubleValue ?? 0
            let total = (dict["total"] as? NSNumber)?.doubleValue ?? 0
            if total > 0 {
                transferProgress = min(1.0, max(0.0, done / total))
                transferText = "已传输 \(Int(done / 1024)) / \(Int(total / 1024)) KB"
            }
            return
        }

        guard activeCommand != nil else { return }
        if let err = dict["err"] as? String {
            finishActive(.failure(MoInkAPIError(message: bleErrorMessage(err))))
        } else if dict["ok"] as? Int == 1 {
            finishActive(.success(data))
        } else {
            finishActive(.success(data))
        }
    }

    private func bleErrorMessage(_ code: String) -> String {
        switch code {
        case "auth": return "蓝牙鉴权失败，请断开后重新连接"
        case "busy": return "设备正忙（可能在上传或刷新），稍后再试"
        case "bad offset": return "传输校验失败，请重试"
        case "frame crc": return "画面数据校验失败，请重试"
        case "ota crc": return "固件校验失败，请重试"
        case "ota erase": return "固件分区擦除失败"
        case "ota write": return "固件写入失败"
        case "ota image": return "固件镜像不匹配"
        case "no frame": return "设备没有收到完整画面"
        case "gallery full": return "图库已满"
        case "bad slot": return "这张图已不在"
        case "no host": return "和风 Host 不能为空"
        default: return "设备返回：\(code)"
        }
    }

    // MARK: - 二进制传输

    private func writeDataPacket(_ packet: Data,
                                 completion: @escaping (Result<Void, Error>) -> Void) {
        guard let p = peripheral, let ch = dataChar else {
            completion(.failure(MoInkAPIError(message: "蓝牙数据通道未就绪")))
            return
        }
        if p.canSendWriteWithoutResponse {
            p.writeValue(packet, for: ch, type: .withoutResponse)
            completion(.success(()))
        } else {
            pendingReadyWrite = { [weak self] in
                guard let self = self, let p = self.peripheral, let ch = self.dataChar else {
                    completion(.failure(MoInkAPIError(message: "蓝牙数据通道已断开")))
                    return
                }
                p.writeValue(packet, for: ch, type: .withoutResponse)
                completion(.success(()))
            }
        }
    }

    private func sendBinary(_ data: Data,
                            progress: @escaping (Int, Int) -> Void,
                            completion: @escaping (Result<Void, Error>) -> Void) {
        guard let p = peripheral else {
            completion(.failure(MoInkAPIError(message: "蓝牙未连接")))
            return
        }
        let maxLen = max(24, Int(p.maximumWriteValueLength(for: .withoutResponse)))
        let chunkSize = max(20, min(240, maxLen - 4))
        var offset = 0
        var finished = false

        func finish(_ result: Result<Void, Error>) {
            guard !finished else { return }
            finished = true
            self.binaryAbort = nil
            completion(result)
        }
        self.binaryAbort = { error in finish(.failure(error)) }

        func nextChunk() {
            if offset >= data.count {
                finish(.success(()))
                return
            }
            let n = min(chunkSize, data.count - offset)
            var packet = Data()
            var off = UInt32(offset)
            packet.append(contentsOf: withUnsafeBytes(of: &off) { Array($0) })
            packet.append(data.subdata(in: offset..<(offset + n)))

            writeDataPacket(packet) { result in
                switch result {
                case .failure(let error):
                    finish(.failure(error))
                case .success:
                    offset += n
                    progress(offset, data.count)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) {
                        nextChunk()
                    }
                }
            }
        }
        nextChunk()
    }

    func uploadFirmware(_ data: Data,
                        completion: @escaping (Result<Void, Error>) -> Void) {
        guard isReady else {
            completion(.failure(MoInkAPIError(message: "蓝牙未连接")))
            return
        }
        guard data.count > 1024 else {
            completion(.failure(MoInkAPIError(message: "文件太小，不像是固件")))
            return
        }
        transferProgress = 0
        transferText = "正在擦除固件分区…"
        let crc = MoInkBLEClient.crc32(data)
        send(["cmd": "ota_begin", "len": data.count, "crc32": Int(crc)], timeout: 60) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                self.transferProgress = nil
                self.transferText = ""
                completion(.failure(error))
            case .success:
                self.transferText = "正在传输固件…"
                self.sendBinary(data, progress: { done, total in
                    self.transferProgress = Double(done) / Double(max(1, total))
                    self.transferText = "正在传输固件 \(done / 1024) / \(total / 1024) KB"
                }) { result in
                    switch result {
                    case .failure(let error):
                        self.transferProgress = nil
                        self.transferText = ""
                        completion(.failure(error))
                    case .success:
                        self.transferText = "校验并切换启动分区…"
                        self.send(["cmd": "ota_end"], timeout: 45) { result in
                            self.transferProgress = nil
                            self.transferText = ""
                            completion(result.map { _ in () })
                        }
                    }
                }
            }
        }
    }

    func uploadFrame(_ frame: Data,
                     save: Bool,
                     show: Bool,
                     completion: @escaping (Result<Void, Error>) -> Void) {
        guard isReady else {
            completion(.failure(MoInkAPIError(message: "蓝牙未连接")))
            return
        }
        guard frame.count >= 16 else {
            completion(.failure(MoInkAPIError(message: "画面数据不完整")))
            return
        }
        let crc = MoInkBLEClient.crc32(frame)
        send(["cmd": "frame_begin", "len": frame.count, "crc32": Int(crc),
              "save": save ? 1 : 0, "show": show ? 1 : 0], timeout: 30) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                self.sendBinary(frame, progress: { _, _ in }) { result in
                    switch result {
                    case .failure(let error):
                        completion(.failure(error))
                    case .success:
                        self.send(["cmd": "frame_end"], timeout: 45) { result in
                            completion(result.map { _ in () })
                        }
                    }
                }
            }
        }
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB88320
                } else {
                    crc >>= 1
                }
            }
        }
        return crc ^ 0xFFFFFFFF
    }

    private func requestInfo(afterNotify: Bool) {
        guard let p = peripheral, p.state == .connected else { return }
        send(["cmd": "info"], timeout: 12) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                self.connectTimer?.invalidate()
                self.connectCompletion?(.failure(error))
                self.connectCompletion = nil
                self.fail(error.localizedDescription)
            case .success(let data):
                guard let object = try? JSONSerialization.jsonObject(with: data),
                      let dict = object as? [String: Any],
                      let token = dict["ble_token"] as? String, !token.isEmpty else {
                    let error = MoInkAPIError(message: "设备没有返回蓝牙令牌")
                    self.connectCompletion?(.failure(error))
                    self.connectCompletion = nil
                    self.fail(error.localizedDescription)
                    return
                }
                self.token = token.uppercased()
                self.isReady = true
                self.connectTimer?.invalidate()
                self.state = .connected
                self.lastError = nil
                self.connectCompletion?(.success(()))
                self.connectCompletion = nil
                self.pumpCommand()
            }
        }
    }
}

extension MoInkBLEClient: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if shouldScanWhenReady {
                startScan()
            }
        case .poweredOff:
            fail("蓝牙未开启，请先在系统设置里打开蓝牙")
        case .unauthorized:
            fail("没有蓝牙权限，请到系统设置里允许墨印使用蓝牙")
        case .unsupported:
            fail("这台设备不支持蓝牙")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        guard let rawName = advName ?? (services.contains(MoInkBLEClient.serviceUUID) ? "MoInk" : nil) else { return }
        let looksLikeMoInk = rawName.hasPrefix("MoInk") || services.contains(MoInkBLEClient.serviceUUID)
        guard looksLikeMoInk else { return }
        let name = rawName.isEmpty ? "MoInk" : rawName
        let device = MoInkBLEDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
        discovered[peripheral.identifier] = peripheral
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
            devices.sort { $0.rssi > $1.rssi }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        self.peripheral = peripheral
        peripheral.delegate = self
        state = .connecting(peripheral.name ?? connectedName ?? "设备")
        peripheral.discoverServices([MoInkBLEClient.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        connectTimer?.invalidate()
        let message = error?.localizedDescription ?? "连接失败"
        connectCompletion?(.failure(MoInkAPIError(message: message)))
        connectCompletion = nil
        fail(message)
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        connectTimer?.invalidate()
        let wasReady = isReady
        resetConnectionState(keepDevices: true)
        connectedName = nil
        state = .idle
        if let error = error, wasReady {
            lastError = "蓝牙已断开：\(error.localizedDescription)"
        }
        if let completion = connectCompletion {
            completion(.failure(MoInkAPIError(message: "蓝牙连接已断开")))
            connectCompletion = nil
        }
    }
}

extension MoInkBLEClient: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        if let error = error {
            fail("发现服务失败：\(error.localizedDescription)")
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == MoInkBLEClient.serviceUUID }) else {
            fail("设备没有提供 MoInk BLE 服务")
            return
        }
        peripheral.discoverCharacteristics([MoInkBLEClient.commandUUID,
                                            MoInkBLEClient.dataUUID,
                                            MoInkBLEClient.statusUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        if let error = error {
            fail("发现特征失败：\(error.localizedDescription)")
            return
        }
        for char in service.characteristics ?? [] {
            switch char.uuid {
            case MoInkBLEClient.commandUUID: commandChar = char
            case MoInkBLEClient.dataUUID: dataChar = char
            case MoInkBLEClient.statusUUID: statusChar = char
            default: break
            }
        }
        guard commandChar != nil, dataChar != nil, statusChar != nil else {
            fail("BLE 特征不完整，请确认固件为 R2.0.0")
            return
        }
        if let status = statusChar {
            peripheral.setNotifyValue(true, for: status)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier,
              characteristic.uuid == MoInkBLEClient.statusUUID else { return }
        if let error = error {
            fail("订阅状态通知失败：\(error.localizedDescription)")
            return
        }
        if characteristic.isNotifying {
            requestInfo(afterNotify: true)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier,
              error == nil, characteristic.uuid == MoInkBLEClient.statusUUID,
              let data = characteristic.value else { return }
        handleStatus(data)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier,
              characteristic.uuid == MoInkBLEClient.commandUUID else { return }
        if let error = error {
            let completion = commandWriteCompletion
            commandWriteCompletion = nil
            commandWriteStep = nil
            completion?(.failure(MoInkAPIError(message: "蓝牙写入失败：\(error.localizedDescription)")))
            if completion == nil, activeCommand != nil {
                finishActive(.failure(MoInkAPIError(message: "蓝牙写入失败：\(error.localizedDescription)")))
            }
            return
        }
        if let step = commandWriteStep {
            commandWriteStep = nil
            step()
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral.identifier == self.peripheral?.identifier,
              let action = pendingReadyWrite else { return }
        pendingReadyWrite = nil
        action()
    }
}


import Foundation
import Combine
import CoreBluetooth

struct TLDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
}

struct TLBatteryInfo: Equatable {
    var mv: Int
    var pct: Int
    var low: Bool
}

struct TLSR8250Info: Equatable {
    var major = 0
    var minor = 0
    var state = 0
    var mv = 0
    var low = false
    var width = 0
    var height = 0

    var stateText: String {
        switch state {
        case 0: return "空闲"
        case 1: return "刷屏中"
        case 2: return "低电"
        default: return "状态 \(state)"
        }
    }

    var versionText: String { "v\(major).\(minor)" }
    var geometryText: String { (width > 0 && height > 0) ? "\(width)×\(height)" : "—" }
}

enum TLSR8250Error: LocalizedError {
    case notConnected
    case noDevice
    case timeout(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "蓝牙未连接"
        case .noDevice: return "还没有选择价签，请先扫描"
        case .timeout(let name): return "\(name)超时"
        case .failed(let message): return message
        }
    }
}

/// AESL0213C-TLSR8250 2.13" 三色价签 BLE 客户端（InkCard 协议 + Telink BLE OTA）。
/// 移植自 webapp 的 lib/ble.ts / lib/ota.ts / pages/tools/BleOtaPage.tsx。
final class TLSR8250Client: NSObject, ObservableObject {

    static let inkServiceUUID = CBUUID(string: "FE01")
    static let inkCharUUID = CBUUID(string: "FE02")
    static let otaServiceUUID = CBUUID(string: "00010203-0405-0607-0809-0a0b0c0d1912")
    static let otaCharUUID = CBUUID(string: "00010203-0405-0607-0809-0a0b0c0d2b12")
    static let namePrefixes = ["EPD213_", "InkCard_", "ATC_"]
    static let lowBatMv = 2550

    // MARK: - Published state

    @Published private(set) var managerState: CBManagerState = .unknown
    @Published private(set) var devices: [TLDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isConnected = false
    @Published private(set) var connecting = false
    @Published private(set) var connectedName = ""
    @Published private(set) var hasInkCard = false
    @Published private(set) var hasOta = false
    @Published var selectedID: UUID?
    @Published var info: TLSR8250Info?
    @Published var battery: TLBatteryInfo?
    @Published var logLines: [String] = []
    @Published var statusText = "先扫描并连接 EPD213_ 价签"
    @Published var toast: String?
    @Published var toastIsError = false
    @Published var uploading = false
    @Published var progress = 0
    @Published var progressText = "推送到墨水屏"
    @Published var otaRunning = false
    @Published var otaProgress = 0.0
    @Published var otaStatus = ""

    // MARK: - Private state

    private var central: CBCentralManager!
    private var found: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var inkChar: CBCharacteristic?
    private var otaChar: CBCharacteristic?
    private var scannedChars: [CBUUID: CBCharacteristic] = [:]
    private var pendingServices = 0
    private var scanToken = UUID()
    private var otaCancelled = false
    private var toastClearItem: DispatchWorkItem?

    private var connectCont: CheckedContinuation<Void, Error>?
    private var connectWatchdog: DispatchWorkItem?
    private var writeCont: CheckedContinuation<Void, Error>?
    private var writeWatchdog: DispatchWorkItem?
    private var writeUUID: CBUUID?
    private var readCont: CheckedContinuation<Data, Error>?
    private var readWatchdog: DispatchWorkItem?
    private var readUUID: CBUUID?
    private var readyCont: CheckedContinuation<Void, Error>?
    private var readyWatchdog: DispatchWorkItem?
    private var ackWaiter: (op: UInt8, cont: CheckedContinuation<Data, Error>)?
    private var ackWatchdog: DispatchWorkItem?
    private var earlyAck: [UInt8: Data] = [:]

    var selectedDevice: TLDevice? {
        if let id = selectedID, let d = devices.first(where: { $0.id == id }) { return d }
        return devices.first
    }

    var isBusy: Bool { uploading || otaRunning }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    // MARK: - Log / toast

    private func nowStr() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: Date())
    }

    func appendLog(_ message: String) {
        logLines.append("[\(nowStr())] \(message)")
        if logLines.count > 260 {
            logLines.removeFirst(logLines.count - 260)
        }
    }

    func setToast(_ message: String, _ isError: Bool = false) {
        toast = message
        toastIsError = isError
        toastClearItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.toast = nil
        }
        toastClearItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)
    }

    // MARK: - 扫描

    func startScan() {
        guard central.state == .poweredOn else {
            appendLog("蓝牙未就绪，无法扫描")
            setToast("蓝牙未开启或无权限", true)
            return
        }
        guard !isScanning else { return }
        devices.removeAll()
        found.removeAll()
        selectedID = nil
        isScanning = true
        statusText = "正在扫描 EPD213_ 价签…"
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        appendLog("开始扫描…")
        let token = UUID()
        scanToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.isScanning, self.scanToken == token else { return }
            self.stopScan()
            self.appendLog("扫描 20 秒，自动停止")
        }
    }

    func stopScan() {
        guard isScanning else { return }
        central.stopScan()
        isScanning = false
        appendLog("停止扫描，共发现 \(devices.count) 个设备")
        if !isConnected && devices.isEmpty {
            statusText = "没扫到 EPD213_ 价签，确认设备已上电后重试"
        }
    }

    func disconnect() {
        if let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
    }

    // MARK: - 连接

    func connectSelected() {
        guard !connecting else { return }
        Task { @MainActor in
            do {
                try await self.connectSelectedAsync()
            } catch {
                self.setToast("连接失败：\(error.localizedDescription)", true)
            }
        }
    }

    @MainActor
    func connectSelectedAsync() async throws {
        if isConnected { return }
        guard let device = selectedDevice else { throw TLSR8250Error.noDevice }
        try await connect(device)
    }

    @MainActor
    func connect(_ device: TLDevice) async throws {
        guard central.state == .poweredOn else {
            throw TLSR8250Error.failed("蓝牙未开启或无权限")
        }
        guard let target = found[device.id] else {
            throw TLSR8250Error.failed("设备已不在扫描列表，请重新扫描")
        }
        if isConnected && peripheral?.identifier == device.id { return }
        stopScan()
        if let old = peripheral {
            central.cancelPeripheralConnection(old)
        }
        failPending(TLSR8250Error.notConnected)
        scannedChars.removeAll()
        inkChar = nil
        otaChar = nil
        hasInkCard = false
        hasOta = false
        earlyAck.removeAll()
        connecting = true
        statusText = "正在连接 \(device.name)…"
        appendLog("连接 \(device.name)…")
        peripheral = target
        target.delegate = self
        defer { connecting = false }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connectCont = cont
            central.connect(target, options: nil)
            let item = DispatchWorkItem { [weak self, weak target] in
                guard let self, let pending = self.connectCont else { return }
                self.connectCont = nil
                if let t = target { self.central.cancelPeripheralConnection(t) }
                pending.resume(throwing: TLSR8250Error.timeout("连接"))
            }
            connectWatchdog = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: item)
        }
    }

    private func failPending(_ error: Error) {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        if let cont = connectCont {
            connectCont = nil
            cont.resume(throwing: error)
        }
        writeWatchdog?.cancel()
        writeWatchdog = nil
        if let cont = writeCont {
            writeCont = nil
            writeUUID = nil
            cont.resume(throwing: error)
        }
        readWatchdog?.cancel()
        readWatchdog = nil
        if let cont = readCont {
            readCont = nil
            readUUID = nil
            cont.resume(throwing: error)
        }
        readyWatchdog?.cancel()
        readyWatchdog = nil
        if let cont = readyCont {
            readyCont = nil
            cont.resume(throwing: error)
        }
        ackWatchdog?.cancel()
        ackWatchdog = nil
        if let waiter = ackWaiter {
            ackWaiter = nil
            waiter.cont.resume(throwing: error)
        }
    }

    // MARK: - 底层读写

    @MainActor
    private func waitCanSend() async throws {
        guard let p = peripheral else { throw TLSR8250Error.notConnected }
        if p.canSendWriteWithoutResponse { return }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            readyCont = cont
            let item = DispatchWorkItem { [weak self] in
                guard let self, let pending = self.readyCont else { return }
                self.readyCont = nil
                pending.resume(throwing: TLSR8250Error.timeout("蓝牙发送缓冲"))
            }
            readyWatchdog = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
        }
    }

    @MainActor
    private func writeValue(_ data: Data, to ch: CBCharacteristic) async throws {
        guard let p = peripheral, isConnected else { throw TLSR8250Error.notConnected }
        if ch.properties.contains(.writeWithoutResponse) {
            try await waitCanSend()
            p.writeValue(data, for: ch, type: .withoutResponse)
        } else {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                writeCont = cont
                writeUUID = ch.uuid
                p.writeValue(data, for: ch, type: .withResponse)
                let item = DispatchWorkItem { [weak self] in
                    guard let self, let pending = self.writeCont else { return }
                    self.writeCont = nil
                    self.writeUUID = nil
                    pending.resume(throwing: TLSR8250Error.timeout("写入"))
                }
                writeWatchdog = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
            }
        }
    }

    @MainActor
    private func readChar(_ ch: CBCharacteristic) async throws -> Data {
        guard let p = peripheral, isConnected else { throw TLSR8250Error.notConnected }
        guard ch.properties.contains(.read) else { return Data() }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            readCont = cont
            readUUID = ch.uuid
            p.readValue(for: ch)
            let item = DispatchWorkItem { [weak self] in
                guard let self, let pending = self.readCont else { return }
                self.readCont = nil
                self.readUUID = nil
                pending.resume(throwing: TLSR8250Error.timeout("读取"))
            }
            readWatchdog = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
        }
    }

    @MainActor
    private func waitForAck(_ op: UInt8, timeout: TimeInterval, label: String) async throws -> Data {
        if let early = earlyAck.removeValue(forKey: op) {
            return early
        }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            if let old = ackWaiter {
                ackWatchdog?.cancel()
                old.cont.resume(throwing: TLSR8250Error.failed("新的等待替换了旧的等待"))
            }
            ackWaiter = (op, cont)
            let item = DispatchWorkItem { [weak self] in
                guard let self, let waiter = self.ackWaiter, waiter.op == op else { return }
                self.ackWaiter = nil
                waiter.cont.resume(throwing: TLSR8250Error.timeout(label))
            }
            ackWatchdog = item
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
        }
    }

    // MARK: - 设备信息 / 电池

    private func reportBattery(mv: Int, lowFlag: Bool) {
        if mv <= 0 { return }
        let info = TLCodec.batteryInfo(mv: mv, lowFlag: lowFlag)
        battery = info
        appendLog(String(format: "VBAT: %.2fV (%d%%)%@", Double(mv) / 1000.0, info.pct, info.low ? " [LOW]" : ""))
    }

    @MainActor
    private func sendInfoRequest() async {
        guard isConnected, let ink = inkChar else { return }
        do {
            try await writeValue(Data([0x04]), to: ink)
            appendLog("INK> INFO (0x04)")
        } catch {
            appendLog("INFO 请求失败：\(error.localizedDescription)")
        }
    }

    func readDeviceInfo() {
        guard isConnected, let ink = inkChar else {
            setToast("请先连接蓝牙设备", true)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.writeValue(Data([0x04]), to: ink)
                self.appendLog("INK> INFO (0x04)")
                self.setToast("已请求设备电量与固件信息", false)
            } catch {
                self.setToast("请求失败：\(error.localizedDescription)", true)
            }
        }
    }

    private func handleInkNotify(_ data: Data) {
        let bytes = [UInt8](data)
        appendLog("INK< " + TLCodec.hex(data.prefix(12)))
        let op = bytes[0]

        if op == 0x85 {
            if bytes.count >= 7 {
                let mv = Int(bytes[4]) | (Int(bytes[5]) << 8)
                let low = bytes[6] == 1
                var inf = info ?? TLSR8250Info()
                inf.major = Int(bytes[1])
                inf.minor = Int(bytes[2])
                inf.state = Int(bytes[3])
                inf.mv = mv
                inf.low = low
                if bytes.count >= 11 {
                    inf.width = Int(bytes[7]) | (Int(bytes[8]) << 8)
                    inf.height = Int(bytes[9]) | (Int(bytes[10]) << 8)
                }
                info = inf
                if mv > 0 { reportBattery(mv: mv, lowFlag: low) }
                appendLog("INFO FW v\(inf.major).\(inf.minor) state=\(inf.state) \(inf.geometryText)")
            }
            if let waiter = ackWaiter, waiter.op == op {
                ackWatchdog?.cancel()
                ackWaiter = nil
                waiter.cont.resume(returning: data)
            }
            return
        }

        if let waiter = ackWaiter, waiter.op == op {
            ackWatchdog?.cancel()
            ackWaiter = nil
            waiter.cont.resume(returning: data)
            return
        }

        // 没有等待者：缓存起来，避免紧跟其后的 waitForAck 错过
        if op == 0x81 || op == 0x82 || op == 0x83 || op == 0x84 {
            earlyAck[op] = data
        }

        if op == 0x84 {
            let mv = bytes.count >= 4 ? (Int(bytes[2]) | (Int(bytes[3]) << 8)) : 0
            let low = bytes.count >= 5 && bytes[4] == 1
            if mv > 0 { reportBattery(mv: mv, lowFlag: low) }
            uploading = false
            progress = 100
            progressText = "刷新完成"
            let ok = bytes.count >= 2 && bytes[1] == 0
            setToast(ok ? "墨水屏刷新完成！" : "墨水屏刷新超时，请检查画面", !ok)
        }
    }

    // MARK: - 推图（START / DATA / COMMIT）

    func push(payload: Data) {
        guard !uploading, !otaRunning else { return }
        Task { @MainActor in
            if !self.isConnected {
                do {
                    try await self.connectSelectedAsync()
                } catch {
                    self.setToast("推图失败：\(error.localizedDescription)", true)
                    return
                }
            }
            await self.doPush(payload)
        }
    }

    @MainActor
    private func doPush(_ raw: Data) async {
        guard !uploading else { return }
        guard let ink = inkChar else {
            setToast("请先连接蓝牙设备", true)
            return
        }
        uploading = true
        earlyAck.removeAll()
        progress = 5
        progressText = "准备数据..."
        do {
            let rle = TLCodec.encodeInkRle(raw)
            let useRle = rle.count < raw.count
            var payload = useRle ? rle : raw
            var mode: UInt8 = useRle ? 1 : 0
            appendLog("推图：原始 \(raw.count)B → \(payload.count)B（mode=\(mode)，\(useRle ? "RLE" : "raw")）")

            var finished = false
            while !finished {
                let start = TLCodec.inkStart(mode: mode, payload: payload)
                appendLog("INK> START mode=\(mode) len=\(payload.count)")
                progress = 10
                progressText = "等待设备响应..."
                var ackData: Data?
                for attempt in 0..<4 {
                    try await writeValue(start, to: ink)
                    do {
                        ackData = try await waitForAck(0x81, timeout: 2.5, label: "设备握手")
                        break
                    } catch TLSR8250Error.timeout {
                        if attempt < 3 {
                            appendLog("握手超时，重试 \(attempt + 1)/3")
                            progressText = "等待设备响应... (重试 \(attempt + 1)/3)"
                            continue
                        }
                        throw TLSR8250Error.failed("设备无响应（可能正在刷新墨水屏或蓝牙信号弱），请稍后重试")
                    }
                }
                guard let ack = ackData, ack.count >= 2 else {
                    throw TLSR8250Error.failed("设备无响应")
                }
                let b = [UInt8](ack)
                let status = b[1]
                if b.count >= 6 {
                    reportBattery(mv: Int(b[3]) | (Int(b[4]) << 8), lowFlag: b[5] == 1)
                }
                if status == 1 {
                    throw TLSR8250Error.failed("墨水屏正在刷新中，请稍后再试")
                }
                if status == 2 && mode == 1 {
                    appendLog("固件拒绝 RLE，回退 raw 模式重发")
                    setToast("检测到旧版固件，自动切换兼容模式传输（建议 OTA 升级提速）", false)
                    mode = 0
                    payload = raw
                    continue
                }
                if status != 0 {
                    throw TLSR8250Error.failed("固件版本不兼容或图像参数异常，请通过 BLE OTA 升级至最新固件")
                }
                let chunkParam = (b.count > 2 && b[2] != 0) ? Int(b[2]) : 160
                let chunkSize = min(160, max(20, chunkParam))
                let total = max(1, (payload.count + chunkSize - 1) / chunkSize)
                appendLog("START ACK：chunk=\(chunkSize)，共 \(total) 包")

                for seq in 0..<total {
                    let pkt = TLCodec.inkChunk(seq: seq, payload: payload, chunk: chunkSize)
                    try await writeValue(pkt, to: ink)
                    let ack2Data = try await waitForAck(0x82, timeout: 10, label: "分包应答")
                    let b2 = [UInt8](ack2Data)
                    if b2.count < 2 || b2[1] != 0 {
                        throw TLSR8250Error.failed("分包校验出错，请重试")
                    }
                    let pct = min(95, 12 + Int((Double(seq + 1) / Double(total) * 83).rounded()))
                    progress = pct
                    progressText = "传输中 \(pct)%"
                }

                progress = 96
                progressText = "校验并刷新..."
                appendLog("INK> COMMIT (0x03)")
                try await writeValue(Data([0x03]), to: ink)
                let ack3Data = try await waitForAck(0x83, timeout: 10, label: "提交应答")
                let b3 = [UInt8](ack3Data)
                if b3.count < 2 || b3[1] != 0 {
                    let code: UInt8 = b3.count >= 2 ? b3[1] : 0xff
                    let msg: String
                    switch code {
                    case 1: msg = "整图 CRC 校验失败，请重试"
                    case 2: msg = "设备正在刷新或状态异常，请稍后再试"
                    case 3: msg = "压缩数据解压失败，请重试"
                    default: msg = "设备提交刷新失败，请重试"
                    }
                    throw TLSR8250Error.failed(msg)
                }

                progress = 98
                progressText = "墨水屏刷新中（约 15 秒）..."
                setToast("传输完成！墨水屏正在刷新（约 15 秒）", false)

                do {
                    let ack4Data = try await waitForAck(0x84, timeout: 28, label: "刷新完成回报")
                    let b4 = [UInt8](ack4Data)
                    let mv = b4.count >= 4 ? (Int(b4[2]) | (Int(b4[3]) << 8)) : 0
                    let low = b4.count >= 5 && b4[4] == 1
                    if mv > 0 { reportBattery(mv: mv, lowFlag: low) }
                    progress = 100
                    progressText = "刷新完成"
                    if b4.count >= 2 && b4[1] != 0 {
                        setToast("墨水屏刷新超时，请检查画面", true)
                    } else if mv > 0 && (low || mv < TLSR8250Client.lowBatMv) {
                        setToast(String(format: "刷新完成！注意电量偏低（%.2fV），请及时更换电池", Double(mv) / 1000.0), true)
                    } else {
                        setToast("墨水屏刷新完成！", false)
                    }
                } catch TLSR8250Error.timeout {
                    progress = 100
                    progressText = "已提交刷新"
                    setToast("已提交刷新，约 15 秒后完成（未收到完成回报）", false)
                }
                finished = true
            }
        } catch {
            progress = 0
            progressText = "推送到墨水屏"
            setToast("推送失败：\(error.localizedDescription)", true)
            appendLog("推送失败：\(error.localizedDescription)")
        }
        uploading = false
    }

    // MARK: - 低电提示页

    func triggerLowBatteryScreen() {
        guard isConnected, inkChar != nil else {
            setToast("请先连接蓝牙设备", true)
            return
        }
        guard !uploading, !otaRunning else { return }
        Task { @MainActor in
            await self.doLowBattery()
        }
    }

    @MainActor
    private func doLowBattery() async {
        guard let ink = inkChar else { return }
        uploading = true
        earlyAck.removeAll()
        progress = 96
        progressText = "正在触发低电提示画面..."
        appendLog("INK> TEST_LOWBAT (0x05)")
        do {
            try await writeValue(Data([0x05]), to: ink)
            let ackData = try await waitForAck(0x84, timeout: 28, label: "低电页刷新回报")
            let b = [UInt8](ackData)
            let mv = b.count >= 4 ? (Int(b[2]) | (Int(b[3]) << 8)) : 0
            let low = b.count >= 5 && b[4] == 1
            if mv > 0 { reportBattery(mv: mv, lowFlag: low) }
            progress = 100
            progressText = "低电提示页完成"
            setToast("低电提示页已刷新完成", false)
        } catch {
            progress = 0
            progressText = "推送到墨水屏"
            setToast("低电测试失败：\(error.localizedDescription)", true)
        }
        uploading = false
    }
}

// MARK: - CBCentralManagerDelegate

extension TLSR8250Client: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        managerState = central.state
        switch central.state {
        case .poweredOn:
            appendLog("蓝牙已就绪")
        case .poweredOff:
            appendLog("蓝牙已关闭")
            setToast("请打开蓝牙", true)
        case .unauthorized:
            appendLog("无蓝牙权限")
            setToast("未授权使用蓝牙，请在系统设置中允许", true)
        case .unsupported:
            appendLog("此设备不支持 BLE")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard RSSI.intValue != 127, RSSI.intValue < 0 else { return }
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let advServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = advName ?? peripheral.name ?? ""
        let matched = TLSR8250Client.namePrefixes.contains(where: { name.hasPrefix($0) })
            || advServices.contains(TLSR8250Client.inkServiceUUID)
        guard matched else { return }
        found[peripheral.identifier] = peripheral
        let item = TLDevice(id: peripheral.identifier, name: name.isEmpty ? "EPD213" : name, rssi: RSSI.intValue)
        if let index = devices.firstIndex(where: { $0.id == item.id }) {
            devices[index] = item
        } else {
            devices.append(item)
            appendLog("发现 \(item.name)  \(item.rssi) dBm")
        }
        if selectedID == nil { selectedID = item.id }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        self.peripheral = peripheral
        peripheral.delegate = self
        connectedName = peripheral.name ?? ""
        scannedChars.removeAll()
        pendingServices = 0
        appendLog("已连接，正在发现服务…")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral?.identifier == peripheral.identifier else { return }
        let msg = error?.localizedDescription ?? "连接失败"
        finishFailure(TLSR8250Error.failed(msg))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral?.identifier == peripheral.identifier else { return }
        let wasConnected = isConnected
        isConnected = false
        connecting = false
        hasInkCard = false
        hasOta = false
        inkChar = nil
        otaChar = nil
        scannedChars.removeAll()
        failPending(TLSR8250Error.notConnected)
        if uploading {
            uploading = false
            progress = 0
            progressText = "推送到墨水屏"
        }
        if let error = error {
            appendLog("连接断开：\(error.localizedDescription)")
        } else if wasConnected {
            appendLog("连接已断开")
        }
        if wasConnected {
            setToast("蓝牙已断开")
        }
    }
}

// MARK: - CBPeripheralDelegate

extension TLSR8250Client: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            finishFailure(error)
            return
        }
        let services = peripheral.services ?? []
        pendingServices = services.count
        if services.isEmpty {
            finishSetup()
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let characteristics = service.characteristics {
            for ch in characteristics {
                scannedChars[ch.uuid] = ch
            }
        }
        pendingServices -= 1
        if pendingServices <= 0 {
            finishSetup()
        }
    }

    private func finishSetup() {
        inkChar = scannedChars[TLSR8250Client.inkCharUUID]
        otaChar = scannedChars[TLSR8250Client.otaCharUUID]
        hasInkCard = inkChar != nil
        hasOta = otaChar != nil
        appendLog("服务发现完成：InkCard=\(hasInkCard ? "有" : "无")，OTA=\(hasOta ? "有" : "无")")
        if !hasInkCard && !hasOta {
            finishFailure(TLSR8250Error.failed("设备不包含 InkCard 或 Telink OTA 服务"))
            return
        }
        if let ink = inkChar {
            peripheral?.setNotifyValue(true, for: ink)
        } else {
            finishConnected()
        }
    }

    private func finishConnected() {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        isConnected = true
        connecting = false
        let name = peripheral?.name ?? connectedName
        connectedName = name.isEmpty ? "墨水屏" : name
        statusText = hasInkCard ? "已连接 \(connectedName)" : "已连接 \(connectedName)（仅 OTA 服务）"
        appendLog("已连接 \(connectedName)（\(hasInkCard ? "InkCard" : "OTA")）")
        setToast("已连接 \(connectedName)，可以开始使用", false)
        let cont = connectCont
        connectCont = nil
        cont?.resume()
        if hasInkCard {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let self, self.isConnected, self.hasInkCard, !self.uploading else { return }
                await self.sendInfoRequest()
            }
        }
    }

    private func finishFailure(_ error: Error) {
        connectWatchdog?.cancel()
        connectWatchdog = nil
        let cont = connectCont
        connectCont = nil
        connecting = false
        isConnected = false
        statusText = "连接失败：\(error.localizedDescription)"
        appendLog("连接失败：\(error.localizedDescription)")
        setToast("连接失败：\(error.localizedDescription)", true)
        cont?.resume(throwing: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == TLSR8250Client.inkCharUUID else { return }
        if let error = error {
            if connectCont != nil { finishFailure(error) }
        } else if connectCont != nil {
            finishConnected()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        if let cont = readCont, readUUID == uuid {
            readWatchdog?.cancel()
            readWatchdog = nil
            readCont = nil
            readUUID = nil
            if let error = error {
                cont.resume(throwing: error)
            } else {
                cont.resume(returning: characteristic.value ?? Data())
            }
        }
        guard uuid == TLSR8250Client.inkCharUUID, error == nil,
              let data = characteristic.value, !data.isEmpty else { return }
        handleInkNotify(data)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard writeUUID == characteristic.uuid, let cont = writeCont else { return }
        writeWatchdog?.cancel()
        writeWatchdog = nil
        writeCont = nil
        writeUUID = nil
        if let error = error {
            cont.resume(throwing: error)
        } else {
            cont.resume()
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if let cont = readyCont {
            readyCont = nil
            readyWatchdog?.cancel()
            readyWatchdog = nil
            cont.resume()
        }
    }
}

// MARK: - Telink BLE OTA（移植自 lib/ota.ts 与 BleOtaPage.tsx）

extension TLSR8250Client {

    func startOTA(_ image: TLSROtaImage) {
        guard !otaRunning else { return }
        guard !uploading else {
            setToast("正在刷图，请等刷完再升级", true)
            return
        }
        otaRunning = true
        otaCancelled = false
        otaProgress = 0
        otaStatus = "准备升级 \(image.fileName)（\(image.rawSize) B，共 \(image.blockCount) 块）"
        Task { @MainActor in
            await self.runOTA(image)
        }
    }

    func cancelOTA() {
        if otaRunning {
            otaCancelled = true
            otaStatus = "正在取消…"
        }
    }

    @MainActor
    private func runOTA(_ image: TLSROtaImage) async {
        defer {
            otaRunning = false
            uploading = false
        }
        let startDate = Date()
        do {
            if !isConnected {
                otaStatus = "尚未连接，正在连接价签…"
                try await connectSelectedAsync()
            }
            guard let ch = otaChar else {
                throw TLSR8250Error.failed("该设备不包含 Telink OTA 服务（00010203-…1912），无法升级")
            }
            uploading = true
            appendLog("OTA 开始：\(image.fileName)，\(image.rawSize)B → \(image.blockCount) 块")

            otaStatus = "发送 OTA 启动指令 (00ff / 01ff)..."
            try await Task.sleep(nanoseconds: 300_000_000)
            try await writeValue(Data([0x00, 0xff]), to: ch)
            try await writeValue(Data([0x01, 0xff]), to: ch)
            try await Task.sleep(nanoseconds: 300_000_000)

            let withoutResponse = ch.properties.contains(.writeWithoutResponse)
            let total = image.blockCount
            for blk in 0..<total {
                if otaCancelled {
                    otaStatus = "已取消升级"
                    appendLog("OTA 已取消")
                    return
                }
                let pct = Int(Double(blk) / Double(total) * 100)
                let sec = String(format: "%.1f", Date().timeIntervalSince(startDate))
                otaProgress = Double(blk) / Double(max(1, total))
                otaStatus = "正在发送 \(blk + 1) / \(total) 块（\(pct)%）· \(sec)s"
                try await writeValue(image.blockData(blk), to: ch)
                if withoutResponse {
                    try? await Task.sleep(nanoseconds: 4_000_000)
                }
                if (blk + 1) % 8 == 0 {
                    if ch.properties.contains(.read) {
                        _ = try? await readChar(ch)
                    } else {
                        try? await Task.sleep(nanoseconds: 12_000_000)
                    }
                }
            }

            if otaCancelled {
                otaStatus = "已取消升级"
                appendLog("OTA 已取消")
                return
            }
            try await writeValue(image.endData, to: ch)
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(startDate))
            otaProgress = 1.0
            otaStatus = "升级完成！耗时 \(elapsed)s，设备正在重启"
            appendLog("OTA 完成，耗时 \(elapsed)s")
        } catch {
            if otaCancelled {
                otaStatus = "已取消升级"
                appendLog("OTA 已取消")
            } else {
                otaStatus = "升级失败：\(error.localizedDescription)"
                appendLog("OTA 失败：\(error.localizedDescription)")
            }
        }
    }
}
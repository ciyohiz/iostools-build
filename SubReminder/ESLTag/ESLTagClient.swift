import Foundation
import Combine
import CoreBluetooth

enum ESLTagError: LocalizedError {
    case noDevice
    case missingCharacteristic(String)
    case invalidImage(String)
    case timeout(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noDevice:
            return "还没有选择价签"
        case .missingCharacteristic(let name):
            return "固件中缺少特征 \(name)"
        case .invalidImage(let message):
            return message
        case .timeout(let name):
            return "\(name)超时"
        case .failed(let message):
            return message
        }
    }
}

struct ESLVersionInfo: Equatable {
    var otaVersion = ""
    var sdkVersion = ""
    var compatID = ""
    var suotaHex = ""
    var softwareRevision = ""
    var firmwareRevision = ""

    var displayLines: [String] {
        var lines: [String] = []
        lines.append(otaVersion.isEmpty ? "OTA 版本：旧固件未上报编号" : "OTA 版本：\(otaVersion)")
        if !sdkVersion.isEmpty { lines.append("DIS 软件版本：\(sdkVersion)") }
        if !compatID.isEmpty { lines.append("兼容标识：\(compatID)") }
        if !suotaHex.isEmpty { lines.append("SUOTA 协议版本：\(suotaHex)") }
        if otaVersion.isEmpty {
            lines.append("ESL213-OTA-00106 及更早版本只上报 SDK 号；00107 或更新固件可直接显示 OTA 编号。")
        }
        return lines
    }
}

struct ESLFirmwareImage {
    let data: Data
    let codeSize: Int
    let note: String?
    let fileName: String

    var summary: String {
        var text = "\(fileName)  \(data.count) B（code \(codeSize) B）"
        if let note { text += " · \(note)" }
        return text
    }

    /// 对齐 PC 端 ble_suota.load_image()：
    /// 接受 0x7051 SUOTA 镜像，也能从整片 multi-part bin 中抠出内嵌镜像。
    static func load(url: URL) throws -> ESLFirmwareImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }

        let raw = try Data(contentsOf: url)
        guard raw.count >= 64 else {
            throw ESLTagError.invalidImage("文件太小，不像 SUOTA 镜像。")
        }

        func readCodeSize(at offset: Int) -> Int {
            Int(UInt32(raw[offset + 4])
                | (UInt32(raw[offset + 5]) << 8)
                | (UInt32(raw[offset + 6]) << 16)
                | (UInt32(raw[offset + 7]) << 24))
        }

        var start = 0
        var codeSize = 0
        var note: String?

        if raw[0] == 0x70 && raw[1] == 0x51 {
            codeSize = readCodeSize(at: 0)
        } else {
            var candidates: [(offset: Int, size: Int, hasAA: Bool)] = []
            var offset = 0
            let marker = Data([0x70, 0x51])

            while offset < raw.count - 64 {
                guard let range = raw.range(of: marker, in: offset..<(raw.count - 1)) else { break }
                let candidateOffset = range.lowerBound
                offset = candidateOffset + 1

                let size = readCodeSize(at: candidateOffset)
                guard size >= 1024,
                      size <= 0x30000,
                      candidateOffset + 64 + size <= raw.count else { continue }

                candidates.append((candidateOffset, size, raw[candidateOffset + 2] == 0xAA))
            }

            guard let chosen = candidates.first(where: { $0.hasAA }) ?? candidates.first else {
                throw ESLTagError.invalidImage("这不是 SUOTA 镜像，也没有在整包中找到可识别的 0x7051 镜像段。")
            }

            start = chosen.offset
            codeSize = chosen.size
            note = "从整包偏移 0x\(String(format: "%X", start)) 处取出镜像段"
        }

        guard codeSize > 0, start + 64 + codeSize <= raw.count else {
            throw ESLTagError.invalidImage("镜像头 code_size=\(codeSize) 与文件长度 \(raw.count) 对不上。")
        }

        return ESLFirmwareImage(
            data: raw.subdata(in: start..<(start + 64 + codeSize)),
            codeSize: codeSize,
            note: note,
            fileName: url.lastPathComponent
        )
    }
}

@MainActor
final class ESLTagClient: ObservableObject {

    // MARK: - UUID

    static let commandUUID = CBUUID(string: "c0339b97-4239-4aea-a775-988f9c4d2548")
    static let statusUUID = CBUUID(string: "f2edaa0b-ce5d-4897-ab67-d6f7a3cc453a")

    static let memDevUUID = CBUUID(string: "8082caa8-41a6-4021-91c6-56f9b954cc34")
    static let gpioMapUUID = CBUUID(string: "724249f0-5ec3-4b5f-8804-42345af08651")
    static let memInfoUUID = CBUUID(string: "6c53db25-47a1-45fe-a022-7c92fb334fd4")
    static let patchLenUUID = CBUUID(string: "9d84b9a3-000c-49d8-9183-855b673fda31")
    static let patchDataUUID = CBUUID(string: "457871e8-d516-4ca1-9116-57d0b17b9cb2")
    static let suotaStatusUUID = CBUUID(string: "5f78df94-798c-46f5-990a-b3eb6a065c88")
    static let suotaVersionUUID = CBUUID(string: "64b4e8b5-0de5-401b-a21d-acc8db3b913a")
    static let firmwareRevisionUUID = CBUUID(string: "00002a26-0000-1000-8000-00805f9b34fb")
    static let softwareRevisionUUID = CBUUID(string: "00002a28-0000-1000-8000-00805f9b34fb")

    private static let epoch = Date(timeIntervalSince1970: 946684800) // 2000-01-01 00:00 UTC

    // MARK: - Published state

    let central = BLECentral()

    @Published var selectedID: UUID?
    @Published var isBusy = false
    @Published var statusText = "先扫描并选择 Tag-* 价签。"
    @Published var errorText: String?
    @Published var panelText = "尚未读取"
    @Published var versionInfo: ESLVersionInfo?
    @Published var progress: Double?
    @Published var logLines: [String] = []

    var tags: [DiscoveredDevice] {
        central.devices
            .filter { $0.name.hasPrefix("Tag-") }
            .sorted { $0.rssi > $1.rssi }
    }

    var selectedDevice: DiscoveredDevice? {
        if let selectedID, let device = tags.first(where: { $0.id == selectedID }) {
            return device
        }
        return tags.first
    }

    var canRun: Bool {
        !isBusy && selectedDevice != nil
    }

    private var cancellables = Set<AnyCancellable>()
    private var otaTask: Task<Void, Never>?
    private var otaCancelled = false
    private var awaitingEndStatus = false
    private var endStatusContinuation: CheckedContinuation<UInt8, Error>?
    private var endStatusTimeout: DispatchWorkItem?
    private var lastSUOTAStatus: UInt8?

    init() {
        central.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        central.$devices
            .sink { [weak self] devices in
                guard let self else { return }
                let tags = devices
                    .filter { $0.name.hasPrefix("Tag-") }
                    .sorted { $0.rssi > $1.rssi }
                if self.selectedID == nil || !tags.contains(where: { $0.id == self.selectedID }) {
                    self.selectedID = tags.first?.id
                }
            }
            .store(in: &cancellables)

        central.onDisconnect = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.awaitingEndStatus {
                    self.awaitingEndStatus = false
                    self.endStatusTimeout?.cancel()
                    self.endStatusTimeout = nil
                    let continuation = self.endStatusContinuation
                    self.endStatusContinuation = nil
                    continuation?.resume(throwing: ESLTagError.failed("等待校验时连接断开"))
                }
            }
        }
    }

    // MARK: - Scan / connection

    func startScan() {
        errorText = nil
        central.startScan()
        statusText = "正在扫描 Tag-* 价签…"
    }

    func stopScan() {
        central.stopScan()
        statusText = "已停止扫描。"
    }

    private func connectSelected() async throws -> DiscoveredDevice {
        guard let device = selectedDevice else { throw ESLTagError.noDevice }

        if central.isConnected, central.connectedID == device.id {
            return device
        }

        central.stopScan()
        statusText = "正在连接 \(device.name)…"

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            central.connect(device) { result in
                continuation.resume(with: result)
            }
        }
        return device
    }

    private func disconnectAfterOperation(wait seconds: Double = 0) {
        Task { [weak self] in
            guard let self else { return }
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            if self.central.isConnected { self.central.disconnect() }
        }
    }

    // MARK: - Time / panel

    func syncCurrentTime() {
        syncTime(Date())
    }

    func syncTime(_ date: Date) {
        let when = DateFormatter.eslDateTime.string(from: date)
        run(title: "蓝牙校时 \(when)") {
            let device = try await self.connectSelected()
            let secs = Self.localSecondsSince2000(date)
            let command = "TIME(\(secs))"
            try await self.write(Self.commandUUID, Data(command.utf8))
            self.appendLog("\(device.name) ← \(command)")

            // 给固件时间完成整屏刷新和断连落盘，避免断开瞬间与刷屏抢 SPI。
            try await Task.sleep(nanoseconds: 2_000_000_000)
            self.disconnectAfterOperation()
            return "校时成功：\(when)（\(secs) 秒）"
        }
    }

    func setPanel(_ token: String) {
        let label = token == "a53" ? "122×250（A53 大屏）" : "104×212（A41 小屏）"
        run(title: "下发面板 \(label)") {
            let device = try await self.connectSelected()
            let command = "PANEL(\(token))"
            try await self.write(Self.commandUUID, Data(command.utf8))
            self.appendLog("\(device.name) ← \(command)")

            // 面板型号真实变化时，固件会在 ATT 响应后延迟重启；主动断链是预期行为。
            try await Task.sleep(nanoseconds: 900_000_000)
            self.disconnectAfterOperation()
            self.panelText = label
            return "面板已下发：\(label)。若分辨率发生变化，价签会自动重启，蓝牙断开几秒到二十几秒。"
        }
    }

    func readPanel() {
        run(title: "读取当前面板几何") {
            _ = try await self.connectSelected()
            let data = try await self.read(Self.statusUUID)
            self.disconnectAfterOperation(wait: 0.2)

            guard data.count >= 14 else {
                self.panelText = "状态特征长度不足（\(data.count) B）"
                return "没读到完整几何字段。"
            }

            let width = UInt16(data[10]) | (UInt16(data[11]) << 8)
            let height = UInt16(data[12]) | (UInt16(data[13]) << 8)
            self.panelText = "\(width)×\(height)"
            return "当前面板几何：\(width)×\(height)"
        }
    }

    func readVersions() {
        run(title: "查询固件版本") {
            _ = try await self.connectSelected()

            // 串行读取，避免部分 DA14585 固件的 GATT 读请求并发时丢回调。
            let sw = await self.readText(Self.softwareRevisionUUID)
            let fw = await self.readText(Self.firmwareRevisionUUID)
            let hex = await self.readHex(Self.suotaVersionUUID)
            self.disconnectAfterOperation(wait: 0.2)

            var info = ESLVersionInfo(
                suotaHex: hex,
                softwareRevision: sw,
                firmwareRevision: fw
            )

            func looksLikeOTA(_ text: String) -> Bool {
                let upper = text.uppercased()
                return upper.contains("OTA-") || upper.hasPrefix("ESL213")
            }

            if looksLikeOTA(sw) {
                info.otaVersion = sw
            } else if looksLikeOTA(fw) {
                info.otaVersion = fw
            }

            for revision in [sw, fw] where !revision.isEmpty {
                if !looksLikeOTA(revision), !revision.hasPrefix("U1-") {
                    info.sdkVersion = revision
                    break
                }
            }

            if !fw.isEmpty, fw != info.otaVersion, fw != info.sdkVersion {
                if fw.hasPrefix("U1-") || !looksLikeOTA(fw) {
                    info.compatID = fw
                }
            }

            self.versionInfo = info
            return info.displayLines.joined(separator: "\n")
        }
    }

    // MARK: - OTA

    func startOTA(_ image: ESLFirmwareImage) {
        guard !isBusy else { return }
        otaCancelled = false
        progress = 0
        isBusy = true
        errorText = nil
        statusText = "正在连接并准备升级…"
        appendLog("=== OTA 开始：\(image.summary) ===")

        otaTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.pushImage(image)
                self.progress = 1
                self.statusText = "升级成功，价签正在重启。"
                self.appendLog("✅ CMP_OK，已通知重启")
            } catch is CancellationError {
                self.statusText = "已取消升级；未发送 IMG_END，价签不会切换 bank。"
                self.appendLog("用户取消 OTA")
                self.disconnectAfterOperation()
            } catch {
                self.errorText = error.localizedDescription
                self.statusText = "升级失败：\(error.localizedDescription)"
                self.appendLog("❌ \(error.localizedDescription)")
                self.disconnectAfterOperation()
            }
            self.isBusy = false
            self.otaTask = nil
        }
    }

    func cancelOTA() {
        otaCancelled = true
        otaTask?.cancel()
        central.cancelWrites()
        statusText = "正在取消…"
    }

    private func pushImage(_ image: ESLFirmwareImage) async throws {
        _ = try await connectSelected()

        guard let statusChar = central.characteristic(Self.suotaStatusUUID),
              central.characteristic(Self.gpioMapUUID) != nil,
              central.characteristic(Self.memDevUUID) != nil,
              central.characteristic(Self.patchLenUUID) != nil,
              central.characteristic(Self.patchDataUUID) != nil else {
            throw ESLTagError.missingCharacteristic("SUOTA")
        }

        central.observe(Self.suotaStatusUUID) { [weak self] data in
            Task { @MainActor in
                guard let self, let code = data.first else { return }
                self.lastSUOTAStatus = code
                if code != 0x02 {
                    self.appendLog("status 0x\(String(format: "%02X", code)) \(Self.statusName(code))")
                }
                if self.awaitingEndStatus {
                    self.awaitingEndStatus = false
                    self.endStatusTimeout?.cancel()
                    self.endStatusTimeout = nil
                    let continuation = self.endStatusContinuation
                    self.endStatusContinuation = nil
                    continuation?.resume(returning: code)
                }
            }
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            central.setNotify(true, for: statusChar) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }

        if let version = try? await read(Self.suotaVersionUUID) {
            appendLog("SUOTA 版本：\(version.map { String(format: "%02X", $0) }.joined(separator: " "))")
        }

        let maxWrite = max(20, min(244, central.writeLimit))
        appendLog("MTU 单写 \(maxWrite) B，协议块 244 B")

        // 已验证的 ESL213 顺序：先 GPIO_MAP，再 MEM_DEV=0x13000002（自动选非活动 bank）。
        try await write(Self.gpioMapUUID, le32(0x05060300))
        try await Task.sleep(nanoseconds: 200_000_000)
        try await write(Self.memDevUUID, le32(0x13000002))
        try await Task.sleep(nanoseconds: 300_000_000)

        var payload = image.data
        let xor = payload.reduce(0 as UInt8) { $0 ^ $1 }
        payload.append(xor)

        let blockSize = 244
        var sent = 0
        let total = payload.count
        let blockCount = (total + blockSize - 1) / blockSize

        while sent < total {
            try Task.checkCancellation()
            if otaCancelled { throw CancellationError() }

            let blockEnd = min(sent + blockSize, total)
            let block = payload.subdata(in: sent..<blockEnd)

            try await write(Self.patchLenUUID, le16(UInt16(block.count)))

            var offset = 0
            while offset < block.count {
                try Task.checkCancellation()
                let end = min(offset + maxWrite, block.count)
                try await write(Self.patchDataUUID, block.subdata(in: offset..<end))
                offset = end
            }

            sent = blockEnd
            progress = Double(sent) / Double(total)
            if sent % (blockSize * 20) == 0 || sent == total {
                statusText = "传输中 \(sent)/\(total) B（\(blockCount) 块）"
            }
        }

        try await Task.sleep(nanoseconds: 500_000_000)
        if let info = try? await read(Self.memInfoUUID) {
            appendLog("MEM_INFO：\(info.map { String(format: "%02X", $0) }.joined(separator: " "))")
        }

        statusText = "数据发完，等待设备校验 CRC…"
        let endCode = try await waitForEndStatus(timeout: 40)
        guard endCode == 0x02 else {
            throw ESLTagError.failed("IMG_END 返回 \(Self.statusName(endCode))（0x\(String(format: "%02X", endCode))），不发送重启命令。")
        }

        try await Task.sleep(nanoseconds: 300_000_000)
        do {
            try await write(Self.memDevUUID, le32(0xFD000000))
        } catch {
            // 重启瞬间断链是正常现象。
            appendLog("REBOOT 写入被断连打断（正常）：\(error.localizedDescription)")
        }

        try await Task.sleep(nanoseconds: 1_000_000_000)
        disconnectAfterOperation()
    }

    private func waitForEndStatus(timeout: TimeInterval) async throws -> UInt8 {
        try await withCheckedThrowingContinuation { continuation in
            endStatusContinuation = continuation
            awaitingEndStatus = true

            let work = DispatchWorkItem { [weak self] in
                guard let self, self.awaitingEndStatus else { return }
                self.awaitingEndStatus = false
                self.endStatusContinuation = nil
                continuation.resume(throwing: ESLTagError.timeout("等待 IMG_END 校验"))
            }
            endStatusTimeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
        }
    }

    // MARK: - Helpers

    private func run(title: String, work: @escaping () async throws -> String) {
        guard !isBusy else { return }
        isBusy = true
        errorText = nil
        progress = nil
        statusText = title

        Task { [weak self] in
            guard let self else { return }
            do {
                let message = try await work()
                self.statusText = message
                self.appendLog(message)
            } catch is CancellationError {
                self.statusText = "已取消。"
            } catch {
                self.errorText = error.localizedDescription
                self.statusText = error.localizedDescription
                self.appendLog("❌ \(error.localizedDescription)")
            }
            self.isBusy = false
        }
    }

    private func read(_ uuid: CBUUID) async throws -> Data {
        guard central.characteristic(uuid) != nil else {
            throw ESLTagError.missingCharacteristic(uuid.uuidString)
        }
        return try await central.read(uuid)
    }

    private func readText(_ uuid: CBUUID) async -> String {
        guard let data = try? await read(uuid) else { return "" }
        return String(data: data, encoding: .utf8)?
            .split(separator: "\0", maxSplits: 1)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func readHex(_ uuid: CBUUID) async -> String {
        guard let data = try? await read(uuid), !data.isEmpty else { return "" }
        return data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private func write(_ uuid: CBUUID, _ data: Data) async throws {
        guard let characteristic = central.characteristic(uuid) else {
            throw ESLTagError.missingCharacteristic(uuid.uuidString)
        }

        // 命令很短；OTA 数据由上层按 ATT 可写长度切片。这里仍保留通用切片保护。
        let maxWrite = max(20, central.writeLimit)
        var offset = 0
        while offset < data.count {
            let end = min(offset + maxWrite, data.count)
            let chunk = data.subdata(in: offset..<end)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                central.write(chunk, to: characteristic) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            offset = end
        }
    }

    private func appendLog(_ text: String) {
        logLines.append(text)
        if logLines.count > 240 {
            logLines.removeFirst(logLines.count - 240)
        }
    }

    private func le16(_ value: UInt16) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 2)
    }

    private func le32(_ value: UInt32) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 4)
    }

    static func localSecondsSince2000(_ date: Date) -> Int {
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let wallAsUTC = utc.date(from: components) ?? date
        return Int(wallAsUTC.timeIntervalSince(epoch))
    }

    static func statusName(_ code: UInt8) -> String {
        let names: [UInt8: String] = [
            0x00: "OK",
            0x01: "SRV_STARTED",
            0x02: "CMP_OK",
            0x03: "SRV_EXIT",
            0x04: "CRC_ERR",
            0x05: "PATCH_LEN_ERR",
            0x06: "EXT_MEM_WRITE_ERR",
            0x07: "INT_MEM_ERR",
            0x08: "INVAL_MEM_TYPE",
            0x09: "APP_ERROR",
            0x10: "IMG_STARTED",
            0x11: "INVAL_IMG_BANK",
            0x12: "INVAL_IMG_HDR",
            0x13: "INVAL_IMG_SIZE",
            0x14: "INVAL_PRODUCT_HDR",
            0x15: "SAME_IMG_ERR",
            0x16: "EXT_MEM_READ_ERR",
            0x17: "IMG_VERSION_STR_ERR",
            0x18: "IMG_VERSION_ROLLBACK_ERR",
            0x19: "LOCKED_ERR"
        ]
        return names[code] ?? "UNKNOWN"
    }
}

private extension DateFormatter {
    static let eslDateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}

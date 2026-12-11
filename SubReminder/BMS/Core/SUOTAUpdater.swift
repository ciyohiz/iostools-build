import Foundation
import Combine
import CoreBluetooth

/// 手机端 SUOTA 升级，顺序按 DA14585 SDK 官方流程：
///
///   1. 打开 STATUS 通知
///   2. 写 MEM_DEV = 0x13000000（开始写入 SPI flash bank 0），等状态 0x10
///   3. 等 2.0 s，让屏幕断电池、熄屏，SPI 总线交接完成
///   4. 写 GPIO_MAP = 0x05060300（SPI 引脚映射，不写第一块之后 flash 就失联）
///   5. 每块：写 PATCH_LEN(2 字节) → 写 PATCH_DATA → 等状态 0x00/0x02
///   6. 写 MEM_DEV = 0xFE000000（结束），等状态 0x02（CRC 通过）
///   7. 设备约 1.5 s 后自动重启
///
/// 镜像尾必须追加 1 字节 XOR，使整包异或为 0；这一步在 start() 里自动补。
final class SUOTAUpdater: ObservableObject {

    enum Phase: String, Equatable {
        case idle = "待机"
        case preparing = "准备"
        case starting = "启动镜像下载"
        case uploading = "传输中"
        case finishing = "等待 CRC 校验"
        case finished = "升级完成"
        case failed = "失败"
        case cancelled = "已取消"
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var message = "选择 fw_image 固件后开始升级"
    @Published private(set) var sentBytes = 0
    @Published private(set) var totalBytes = 0
    @Published private(set) var speedText = ""
    @Published private(set) var isRunning = false
    @Published private(set) var chunkUsed = 0
    @Published private(set) var xorByte: UInt8 = 0

    private let central: BLECentral
    private var profile = SUOTAProfile()
    private var payload = Data()
    private var chunk = 244
    private var offset = 0
    private var blockIndex = 0
    private var blockCount = 0
    private var startedAt = Date()
    private var statusWaiter: ((UInt8) -> Void)?
    private var statusTimer: DispatchWorkItem?
    /// 状态通知可能比写完成回调先到，先缓存一条，等 waitStatus 来取
    private var lastStatus: UInt8?
    private var settled = false

    init(central: BLECentral) {
        self.central = central
        central.onDisconnect = { [weak self] in
            self?.handleDisconnect()
        }
    }

    // MARK: - 对外

    func start(image: Data, name: String, profile: SUOTAProfile) {
        guard !isRunning else { return }
        guard central.isConnected else {
            message = "请先连接屏幕"
            return
        }
        guard image.count > 64 else {
            message = "固件文件太小，不像 SUOTA 镜像"
            return
        }

        self.profile = profile
        settled = false
        lastStatus = nil
        offset = 0
        blockIndex = 0
        isRunning = true
        phase = .preparing
        progress = 0
        sentBytes = 0
        speedText = ""

        // 计算 XOR 并追加到镜像末尾，使整包异或为 0
        var check: UInt8 = 0
        for byte in image {
            check ^= byte
        }
        xorByte = check
        var body = image
        body.append(check)
        payload = body
        totalBytes = payload.count
        message = "准备升级 \(name)"

        central.log.add("=== OTA 开始：\(name)，镜像 \(image.count) B，尾部 XOR 0x\(hex(check))，合计 \(payload.count) B ===")

        guard let statusCharacteristic = central.characteristic(profile.statusUUID) else {
            fail("固件里找不到 STATUS 特征，是不是跑了不带 OTA 的固件？")
            return
        }

        central.observe(profile.statusUUID) { [weak self] data in
            self?.handleStatus(data)
        }

        central.setNotify(true, for: statusCharacteristic) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.fail("打开状态通知失败：\(error.localizedDescription)")
                return
            }
            self.central.log.add("状态通知已打开")
            self.stepMemDev()
        }
    }

    func cancel() {
        guard isRunning else { return }
        isRunning = false
        settled = true
        statusWaiter = nil
        statusTimer?.cancel()
        statusTimer = nil
        central.cancelWrites()
        phase = .cancelled
        message = "已取消，屏幕需要重新上电"
        central.log.add("用户取消升级")
        writeExitService()
    }

    // MARK: - 流程

    private func stepMemDev() {
        guard isRunning else { return }
        guard let pinMap = central.characteristic(profile.gpioMapUUID),
              let memDev = central.characteristic(profile.memDevUUID),
              let patchLen = central.characteristic(profile.patchLenUUID),
              let patchData = central.characteristic(profile.patchDataUUID) else {
            fail("固件里缺少 SUOTA 特征，确认屏跑的是带 OTA 的固件")
            return
        }

        let limit = central.writeLimit
        chunk = min(profile.maxChunk, max(20, limit))
        chunkUsed = chunk
        if limit < 64 {
            central.log.add("⚠️ 系统协商的可写长度只有 \(limit) 字节（MTU \(limit + 3)），传输会比较慢")
        }

        phase = .starting
        message = "请求写入 SPI flash bank 0"
        central.log.add("MTU 可写 \(limit) 字节，每块 \(chunk) 字节")

        // 必须先写 MEM_DEV。设备的 GPIO_MAP 处理函数只在 mem_dev 已经是
        // 图像设备时才接受引脚映射；先写 GPIO_MAP 会被回 0x08
        // INVAL_MEM_TYPE，且此时 App 还没开始等 0x10，会直接以 0% 失败。
        central.write(le32(profile.memImageSpiBank0), to: memDev) { [weak self] error in
            guard let self = self, self.check(error) else { return }
            self.central.log.add("已请求写入 SPI flash bank 0，等 IMG_STARTED")
            self.waitStatus([0x10], timeout: 8, label: "等待设备进入接收状态") { [weak self] code in
                guard let self = self else { return }
                guard let status = code, status == 0x10 else {
                    self.fail("设备没有进入接收状态")
                    return
                }
                self.central.log.add("设备已进入接收状态，等屏幕断电池 \(self.profile.settleSeconds) 秒")
                self.message = "等待屏幕断电池 / 熄屏"
                DispatchQueue.main.asyncAfter(deadline: .now() + self.profile.settleSeconds) { [weak self] in
                    guard let self = self, self.isRunning else { return }
                    self.stepPinMap(pinMap: pinMap, patchLen: patchLen, patchData: patchData)
                }
            }
        }
    }

    private func stepPinMap(pinMap: CBCharacteristic,
                            patchLen: CBCharacteristic,
                            patchData: CBCharacteristic) {
        guard isRunning else { return }
        phase = .starting
        message = "写 SPI 引脚映射 0x\(String(format: "%08X", profile.gpioMapValue))"
        central.write(le32(profile.gpioMapValue), to: pinMap) { [weak self] error in
            guard let self = self, self.check(error) else { return }
            self.central.log.add("引脚映射已写入，开始传输")
            self.beginUpload(patchLen: patchLen, patchData: patchData)
        }
    }

    private func beginUpload(patchLen: CBCharacteristic, patchData: CBCharacteristic) {
        phase = .uploading
        offset = 0
        blockIndex = 0
        blockCount = (payload.count + chunk - 1) / chunk
        startedAt = Date()
        message = "开始传输，共 \(blockCount) 块"
        central.log.add("共 \(payload.count) B / \(blockCount) 块")
        sendNextBlock(patchLen: patchLen, patchData: patchData)
    }

    private func sendNextBlock(patchLen: CBCharacteristic, patchData: CBCharacteristic) {
        guard isRunning else { return }
        if offset >= payload.count {
            finishImage()
            return
        }

        let end = min(offset + chunk, payload.count)
        let block = payload.subdata(in: offset..<end)
        blockIndex += 1
        let current = blockIndex

        central.write(le16(UInt16(block.count)), to: patchLen) { [weak self] error in
            guard let self = self, self.check(error) else { return }
            self.central.write(block, to: patchData) { [weak self] error in
                guard let self = self, self.check(error) else { return }
                self.waitStatus([0x00, 0x02], timeout: 20, label: "等待第 \(current) 块确认") { [weak self] code in
                    guard let self = self else { return }
                    guard let code = code, code == 0x00 || code == 0x02 else {
                        self.fail("第 \(current) 块未被接受")
                        return
                    }
                    self.offset = end
                    self.sentBytes = end
                    self.progress = Double(end) / Double(self.payload.count)
                    self.refreshSpeed()
                    self.sendNextBlock(patchLen: patchLen, patchData: patchData)
                }
            }
        }
    }

    private func finishImage() {
        guard isRunning else { return }
        guard let memDev = central.characteristic(profile.memDevUUID) else {
            fail("MEM_DEV 特征丢失")
            return
        }
        phase = .finishing
        progress = 1
        message = "数据发完，等待设备校验 CRC"
        central.log.add("全部 \(payload.count) B 已发送，请求结束镜像")

        central.write(le32(profile.memImageEnd), to: memDev) { [weak self] error in
            guard let self = self, self.check(error) else { return }
            self.waitStatus([0x02, 0x04], timeout: 20, label: "等待 CRC 校验") { [weak self] code in
                guard let self = self else { return }
                guard let status = code else {
                    self.fail("设备未回报升级结果")
                    return
                }
                if status == 0x02 {
                    self.finishSuccess()
                } else if status == 0x04 {
                    self.fail("CRC 校验失败（CRC_ERR），屏幕仍会从旧固件启动")
                } else {
                    self.fail("设备未确认升级结果（\(SUOTAStatus.name(status))）")
                }
            }
        }
    }

    private func finishSuccess() {
        guard !settled else { return }
        settled = true
        isRunning = false
        statusWaiter = nil
        statusTimer?.cancel()
        statusTimer = nil
        phase = .finished
        progress = 1
        message = "升级完成，屏幕约 1.5 秒后自动重启"
        central.log.add("✅ CRC 通过，镜像已置为有效，屏幕即将重启")
    }

    private func fail(_ reason: String) {
        guard !settled else { return }
        settled = true
        isRunning = false
        statusWaiter = nil
        statusTimer?.cancel()
        statusTimer = nil
        phase = .failed
        message = reason
        central.log.add("❌ \(reason)")
        writeExitService()
    }

    /// 失败后尽量退出 SUOTA 服务，让固件把面板和 SPI 总线接回去
    private func writeExitService() {
        guard central.isConnected, let memDev = central.characteristic(profile.memDevUUID) else { return }
        central.write(le32(profile.memServiceExit), to: memDev) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.central.log.add("退出 SUOTA 失败：\(error.localizedDescription)")
            } else {
                self.central.log.add("已发送退出 SUOTA（0xFFFFFFFF）")
            }
        }
    }

    // MARK: - 状态机

    private func handleStatus(_ data: Data) {
        guard let code = data.first else { return }
        central.log.add("状态 \(SUOTAStatus.name(code))")

        if let waiter = statusWaiter {
            statusWaiter = nil
            statusTimer?.cancel()
            statusTimer = nil
            waiter(code)
            return
        }

        lastStatus = code

        // 没有等待者时收到致命错误，直接中止
        if SUOTAStatus.isFatal(code) && isRunning {
            fail("设备报错 \(SUOTAStatus.name(code))")
        }
    }

    private func waitStatus(_ accepted: Set<UInt8>,
                            timeout: TimeInterval,
                            label: String,
                            then: @escaping (UInt8?) -> Void) {
        guard isRunning else { return }

        // 先看缓存里有没有已经到过的状态
        if let cached = lastStatus {
            lastStatus = nil
            if accepted.contains(cached) {
                then(cached)
            } else {
                fail("\(label)：设备返回 \(SUOTAStatus.name(cached))")
            }
            return
        }

        statusWaiter = { [weak self] code in
            guard let self = self else { return }
            if accepted.contains(code) {
                then(code)
            } else {
                self.fail("\(label)：设备返回 \(SUOTAStatus.name(code))")
            }
        }

        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.statusWaiter != nil else { return }
            self.statusWaiter = nil
            self.statusTimer = nil
            self.fail("\(label)超时")
        }
        statusTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
    }

    private func handleDisconnect() {
        guard isRunning else { return }
        if phase == .finishing || (totalBytes > 0 && sentBytes >= totalBytes) {
            finishSuccess()
        } else {
            fail("连接中断，升级未完成（屏幕重新上电即可回到旧固件）")
        }
    }

    // MARK: - 工具

    private func check(_ error: Error?) -> Bool {
        if let error = error {
            fail("写入失败：\(error.localizedDescription)")
            return false
        }
        return true
    }

    private func refreshSpeed() {
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed > 0.5 else { return }
        let speed = Double(sentBytes) / elapsed
        let remain = max(0, totalBytes - sentBytes)
        let eta = speed > 1 ? Double(remain) / speed : 0
        speedText = String(format: "%.1f KB/s · 约剩 %.0f 秒", speed / 1024, eta)
    }

    private func le16(_ value: UInt16) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 2)
    }

    private func le32(_ value: UInt32) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 4)
    }

    private func hex(_ value: UInt8) -> String {
        return String(format: "%02X", value)
    }
}

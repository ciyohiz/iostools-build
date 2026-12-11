import Foundation
import Combine
import CoreBluetooth

/// 屏幕设置：八个 1 字节开关（FE01~FE09、FE0E）、校时（FE0B）
/// 和两个只读诊断（FE06 / FE07）。写入立即生效并保存到屏幕 flash。
final class ScreenConfig: ObservableObject {

    @Published private(set) var values: [UInt16: Bool] = [:]
    @Published private(set) var recordHex = ""
    @Published private(set) var otaDiagHex = ""
    @Published private(set) var lastResult = ""
    @Published private(set) var synced = false

    /// FE0B 回读出来的屏幕时间，或刚才校时的结果
    @Published private(set) var screenTimeText = "—"
    @Published private(set) var timeSupported = false
    @Published private(set) var timeSyncInFlight = false

    /// FE0C 屏幕电源（固件不持久化，开机强制亮屏）
    @Published private(set) var screenOn = true
    @Published private(set) var screenSupported = false

    /// FE0D 背光亮度 0–255
    @Published private(set) var brightness = 255
    @Published private(set) var brightnessSupported = false

    private let central: BLECentral
    private var cancellables: Set<AnyCancellable> = []
    private var autoSyncToken = 0

    init(central: BLECentral) {
        self.central = central
        central.$ready
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] ready in
                guard let self = self else { return }
                if ready {
                    /* 从 didDiscoverCharacteristics 回调里退一帧再发读请求，
                       避免在服务发现回调堆栈里直接操作 CBPeripheral。 */
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, self.central.isConnected else { return }
                        self.readAll()
                        self.scheduleAutoSync()
                    }
                } else {
                    self.synced = false
                    self.timeSyncInFlight = false
                    self.timeSupported = false
                    self.screenSupported = false
                    self.brightnessSupported = false
                }
            }
            .store(in: &cancellables)
    }

    func readAll() {
        guard central.isConnected else {
            lastResult = "未连接"
            return
        }
        synced = false
        lastResult = "读取中…"
        var missing: [String] = []

        for item in ScreenSwitch.all {
            let uuid = ScreenConfigProfile.characteristic(item.id)
            guard let characteristic = central.characteristic(uuid) else {
                missing.append(name(item.id))
                continue
            }
            central.observe(uuid) { [weak self] data in
                guard let self = self, let value = data.first else { return }
                self.values[item.id] = value != 0
            }
            central.peripheral?.readValue(for: characteristic)
        }

        for (uuid, isRecord) in [(ScreenConfigProfile.diagRecordUUID, true),
                                 (ScreenConfigProfile.diagOtaUUID, false)] {
            guard let characteristic = central.characteristic(uuid) else {
                missing.append(uuid.uuidString)
                continue
            }
            central.observe(uuid) { [weak self] data in
                guard let self = self else { return }
                let text = data.map { String(format: "%02X", $0) }.joined(separator: " ")
                if isRecord {
                    self.recordHex = text
                } else {
                    self.otaDiagHex = text
                }
            }
            central.peripheral?.readValue(for: characteristic)
        }

        readScreen()
        readBrightness()
        readTime()

        synced = true
        if missing.isEmpty {
            lastResult = "已读取当前设置"
            central.log.add("已读取屏幕设置")
        } else {
            lastResult = "缺少特征：" + missing.joined(separator: "、")
            central.log.add("读取设置缺特征：\(missing.joined(separator: "、"))")
        }
    }

    // MARK: - 屏幕电源与亮度

    private func readScreen() {
        let uuid = ScreenConfigProfile.screenUUID
        guard let characteristic = central.characteristic(uuid) else {
            screenSupported = false
            screenOn = true
            return
        }
        screenSupported = true
        central.observe(uuid) { [weak self] data in
            guard let self = self, let value = data.first else { return }
            self.screenOn = value != 0
        }
        central.peripheral?.readValue(for: characteristic)
    }

    private func readBrightness() {
        let uuid = ScreenConfigProfile.brightnessUUID
        guard let characteristic = central.characteristic(uuid) else {
            brightnessSupported = false
            brightness = 255
            return
        }
        brightnessSupported = true
        central.observe(uuid) { [weak self] data in
            guard let self = self, let value = data.first else { return }
            self.brightness = Int(value)
        }
        central.peripheral?.readValue(for: characteristic)
    }

    func setScreen(on: Bool) {
        let previous = screenOn
        screenOn = on
        guard central.isConnected else {
            lastResult = "未连接"
            screenOn = previous
            return
        }
        let uuid = ScreenConfigProfile.screenUUID
        guard let characteristic = central.characteristic(uuid) else {
            lastResult = "当前屏幕固件不支持屏幕开关（需 V1.22 及以上）"
            central.log.add(lastResult)
            screenSupported = false
            screenOn = previous
            return
        }
        screenSupported = true
        central.write(Data([on ? 0x01 : 0x00]), to: characteristic) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.screenOn = previous
                self.lastResult = "屏幕开关写入失败：\(error.localizedDescription)"
                self.central.log.add(self.lastResult)
            } else {
                self.lastResult = on ? "屏幕已打开" : "屏幕已关闭"
                self.central.log.add(self.lastResult)
            }
        }
    }

    /// 拖动时只更新本地数值，不写 BLE；松手后调用 commitBrightness()
    func previewBrightness(_ value: Int) {
        brightness = min(255, max(0, value))
    }

    func commitBrightness() {
        let value = UInt8(clamping: brightness)
        guard central.isConnected else {
            lastResult = "未连接"
            return
        }
        let uuid = ScreenConfigProfile.brightnessUUID
        guard let characteristic = central.characteristic(uuid) else {
            lastResult = "当前屏幕固件不支持亮度调节（需 V1.22 及以上）"
            central.log.add(lastResult)
            brightnessSupported = false
            return
        }
        brightnessSupported = true
        central.write(Data([value]), to: characteristic) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.lastResult = "亮度写入失败：\(error.localizedDescription)"
                self.central.log.add(self.lastResult)
                self.central.peripheral?.readValue(for: characteristic)
            } else {
                self.lastResult = "亮度已设为 \(value)"
                self.central.log.add(self.lastResult)
            }
        }
    }

    // MARK: - 校时

    private func readTime() {
        let uuid = ScreenConfigProfile.timeUUID
        guard let characteristic = central.characteristic(uuid) else {
            timeSupported = false
            screenTimeText = "—"
            return
        }
        timeSupported = true
        central.observe(uuid) { [weak self] data in
            self?.updateScreenTime(data)
        }
        central.peripheral?.readValue(for: characteristic)
    }

    /// 每次连接自动校时一次：等设置读取的几帧回来后再写，避免和读请求抢。
    private func scheduleAutoSync() {
        autoSyncToken += 1
        let token = autoSyncToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self,
                  self.autoSyncToken == token,
                  self.central.isConnected,
                  self.timeSupported else { return }
            self.syncTime(auto: true)
        }
    }

    func syncTime(auto: Bool = false) {
        guard central.isConnected else {
            lastResult = "未连接"
            return
        }
        let uuid = ScreenConfigProfile.timeUUID
        guard let characteristic = central.characteristic(uuid) else {
            lastResult = "当前屏幕固件不支持校时（需 V1.18 及以上）"
            central.log.add(lastResult)
            return
        }
        guard !timeSyncInFlight else { return }
        timeSyncInFlight = true
        let now = Date()
        central.write(Self.timePayload(now), to: characteristic) { [weak self] error in
            guard let self = self else { return }
            self.timeSyncInFlight = false
            if let error = error {
                self.lastResult = "校时失败：\(error.localizedDescription)"
                self.central.log.add(self.lastResult)
            } else {
                self.screenTimeText = Self.timeText(now) + "（刚由手机校时）"
                self.lastResult = auto ? "已连接，已按手机时间校时" : "已按手机时间校时"
                self.central.log.add("校时 \(Self.timeText(now))")
            }
        }
    }

    private func updateScreenTime(_ data: Data) {
        guard data.count >= 7 else { return }
        if data[0] == 0 && data[1] == 0 && data[2] == 0 {
            screenTimeText = "—（屏幕未校时）"
            return
        }
        screenTimeText = String(format: "%04d-%02d-%02d %02d:%02d:%02d",
                                2000 + Int(data[0]), Int(data[1]), Int(data[2]),
                                Int(data[3]), Int(data[4]), Int(data[5]))
    }

    /// 7 字节：年-2000 / 月 / 日 / 时 / 分 / 秒 / 星期（0 = 周日）。
    /// 星期只用于回读核对，固件会按日期自己算。
    static func timePayload(_ date: Date) -> Data {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
        let year = UInt8(clamping: (c.year ?? 2000) - 2000)
        let month = UInt8(clamping: c.month ?? 1)
        let day = UInt8(clamping: c.day ?? 1)
        let hour = UInt8(clamping: c.hour ?? 0)
        let minute = UInt8(clamping: c.minute ?? 0)
        let second = UInt8(clamping: c.second ?? 0)
        let weekday = UInt8(clamping: (c.weekday ?? 1) - 1)
        return Data([year, month, day, hour, minute, second, weekday])
    }

    static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    // MARK: - 开关

    func set(_ id: UInt16, on: Bool) {
        values[id] = on
        guard central.isConnected else {
            lastResult = "未连接"
            return
        }
        let uuid = ScreenConfigProfile.characteristic(id)
        guard let characteristic = central.characteristic(uuid) else {
            lastResult = "固件里没有 \(name(id))"
            central.log.add(lastResult)
            return
        }
        central.write(Data([on ? 0x01 : 0x00]), to: characteristic) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.lastResult = "\(self.name(id)) 写入失败：\(error.localizedDescription)"
                self.central.log.add(self.lastResult)
            } else {
                self.lastResult = "\(self.name(id)) = \(on ? 1 : 0) 已写入"
                self.central.log.add("写入 \(self.name(id)) = \(on ? 1 : 0)")
            }
        }
    }

    private func name(_ id: UInt16) -> String {
        if let item = ScreenSwitch.all.first(where: { $0.id == id }) {
            return "\(item.title)(\(String(format: "0x%04X", id)))"
        }
        return String(format: "0x%04X", id)
    }
}

import Foundation

// MARK: - ChargerCRC16

/// 与小程序一致的 ChargerCRC16：多项式 0x8005，初值 0xFFFF，大端存放
enum ChargerCRC16 {
    static let table: [UInt16] = {
        var t = [UInt16](repeating: 0, count: 256)
        for i in 0..<256 {
            var crc = UInt16(i) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x8005
                } else {
                    crc = crc << 1
                }
            }
            t[i] = crc
        }
        return t
    }()

    static func calculate(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in bytes {
            let idx = Int(((crc >> 8) ^ UInt16(b)) & 0xFF)
            crc = (crc << 8) ^ table[idx]
        }
        return crc
    }

    static func calculate(_ data: Data) -> UInt16 {
        return calculate([UInt8](data))
    }

    /// 在末尾追加 ChargerCRC16（大端）
    static func append(_ bytes: [UInt8]) -> [UInt8] {
        let crc = calculate(bytes)
        return bytes + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
    }

    /// 校验末尾两字节 CRC
    static func check(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 2 else { return false }
        let body = Array(bytes[0..<(bytes.count - 2)])
        let expected = (UInt16(bytes[bytes.count - 2]) << 8) | UInt16(bytes[bytes.count - 1])
        return calculate(body) == expected
    }
}

// MARK: - 字节工具

enum ChargerByteUtil {
    static func u16(_ b: [UInt8], _ i: Int) -> UInt16 {
        guard i + 1 < b.count else { return 0 }
        return (UInt16(b[i]) << 8) | UInt16(b[i + 1])
    }

    static func i16(_ b: [UInt8], _ i: Int) -> Int16 {
        return Int16(bitPattern: u16(b, i))
    }

    static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        guard i + 3 < b.count else { return 0 }
        return (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])
    }

    static func setU16(_ b: inout [UInt8], _ i: Int, _ v: UInt16) {
        guard i + 1 < b.count else { return }
        b[i] = UInt8(v >> 8)
        b[i + 1] = UInt8(v & 0xFF)
    }

    static func setU32(_ b: inout [UInt8], _ i: Int, _ v: UInt32) {
        guard i + 3 < b.count else { return }
        b[i] = UInt8((v >> 24) & 0xFF)
        b[i + 1] = UInt8((v >> 16) & 0xFF)
        b[i + 2] = UInt8((v >> 8) & 0xFF)
        b[i + 3] = UInt8(v & 0xFF)
    }

    static func hex(_ bytes: ArraySlice<UInt8>) -> String {
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    static func hex(_ bytes: [UInt8]) -> String {
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    static func hexSpaced(_ bytes: [UInt8]) -> String {
        return bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func hexSpaced(_ data: Data) -> String {
        return hexSpaced([UInt8](data))
    }

    static func data(_ bytes: [UInt8]) -> Data {
        return Data(bytes)
    }
}

// MARK: - 广播数据

struct ChargerAdvertisement: Equatable {
    var magic: UInt16
    var protocolVersion: String
    var firmwareVersion: String   // 12 位十六进制
    var eg1155Id: String          // 16 位十六进制
    var lockStatus: UInt8?
    var deviceType: UInt8
    var crcValid: Bool
    var rawLength: Int

    var deviceTypeText: String {
        return String(format: "BF%03X", Int(deviceType))
    }

    /// 固件版本格式化为日期：202509251433 -> 2025-09-25 14:33
    /// 6 字节为 BCD 编码（年4位 + 月日时分各2位），转 hex 后恰好 12 个字符
    var firmwareDateText: String {
        let s = firmwareVersion
        guard s.count == 12 else { return firmwareVersion }
        func num(_ offset: Int, _ length: Int) -> Int {
            let start = s.index(s.startIndex, offsetBy: offset)
            let end = s.index(start, offsetBy: length)
            return Int(s[start..<end]) ?? 0
        }
        let yy = num(0, 4)
        let mm = num(4, 2)
        let dd = num(6, 2)
        let hh = num(8, 2)
        let mi = num(10, 2)
        if yy >= 2000 && mm >= 1 && mm <= 12 && dd >= 1 && dd <= 31 && hh < 24 && mi < 60 {
            return String(format: "%04d-%02d-%02d %02d:%02d", yy, mm, dd, hh, mi)
        }
        return firmwareVersion
    }
}

enum ChargerBroadcastParser {
    /// 解析厂商广播。iOS 的 manufacturerData 前 2 字节通常是 Company ID，需要兼容跳过
    static func parse(_ bytes: [UInt8]) -> ChargerAdvertisement? {
        // 优先尝试去掉 2 字节 Company ID 后再解析（iOS manufacturerData 常见格式）
        if bytes.count > 20 {
            if let adv = parsePayload(Array(bytes.dropFirst(2))), adv.crcValid {
                return adv
            }
        }
        if let adv = parsePayload(bytes), adv.crcValid {
            return adv
        }
        // CRC 不通过时仍返回结构解析结果，界面会标红提示
        if bytes.count > 20, let adv = parsePayload(Array(bytes.dropFirst(2))) {
            return adv
        }
        return parsePayload(bytes)
    }

    private static func parsePayload(_ b: [UInt8]) -> ChargerAdvertisement? {
        guard b.count >= 20 && b.count <= 32 else { return nil }
        let magic = (UInt16(b[0]) << 8) | UInt16(b[1])
        let proto = "\(b[2]).\(b[3])"
        let fw = ChargerByteUtil.hex(b[4..<10])
        let eid = ChargerByteUtil.hex(b[10..<18])
        guard eid != "0000000000000000" || magic != 0 else { return nil }
        var lock: UInt8? = nil
        if b.count >= 22 { lock = b[18] }
        let type = b.count >= 20 ? b[19] : 0
        let crcValid = ChargerCRC16.check(b)
        // 长度超过 22 且 CRC 不正确，视为误解析
        if b.count > 22 && !crcValid { return nil }
        return ChargerAdvertisement(magic: magic,
                             protocolVersion: proto,
                             firmwareVersion: fw,
                             eg1155Id: eid,
                             lockStatus: lock,
                             deviceType: type,
                             crcValid: crcValid,
                             rawLength: b.count)
    }
}

// MARK: - 实时参数（FF01 / FF11，26 字节）

enum ChargerBatteryType {
    static func name(_ code: Int) -> String {
        switch code {
        case 0: return "铅酸模式"
        case 1: return "锂电模式"
        case 17: return "常开模式"
        case 240: return "开环模式"
        case 241: return "老化模式"
        default: return "未知(\(code))"
        }
    }
}

struct ChargerRealtimeInfo: Equatable {
    var batteryTypeCode: Int = 0
    var batteryTypeName: String = "未知"
    var fullVoltage: Double = 0        // V
    var maxCurrent: Double = 0         // A
    var statusCode: UInt8 = 0
    var chargeSegments: Int = 0
    var currentChargePercent: Int = 0
    var faultBits: UInt16 = 0
    var faultText: String = "正常"
    var realtimeCurrent: Double = 0    // A
    var realtimeVoltage: Double = 0    // V
    var chassisTemp: Double = 0        // ℃
    var heatsinkTemp: Double = 0       // ℃
    var totalCapacity: Double = 0      // kWh
    var batteryLevel: Int = 0
    var busVoltage: Double = 0         // V
    var isLocked: Bool = false
    var crcValid: Bool = false
    var updatedAt: Date = Date()

    var workStatus: String {
        switch statusCode {
        case 0: return "未接电池"
        case 1: return "充电中"
        case 2: return "充电完成"
        default: return "未知"
        }
    }

    var power: Double {
        return realtimeVoltage * realtimeCurrent
    }

    static func parse(_ bytes: [UInt8]) -> ChargerRealtimeInfo? {
        guard bytes.count >= 26 else { return nil }
        var info = ChargerRealtimeInfo()
        info.batteryTypeCode = Int(bytes[0])
        info.batteryTypeName = ChargerBatteryType.name(Int(bytes[0]))
        info.fullVoltage = Double(ChargerByteUtil.u16(bytes, 1)) / 100.0
        info.maxCurrent = Double(ChargerByteUtil.u16(bytes, 3)) / 100.0
        info.statusCode = bytes[5]
        info.chargeSegments = Int(bytes[6])
        info.currentChargePercent = 25 * Int(bytes[7])
        info.faultBits = ChargerByteUtil.u16(bytes, 8)
        info.faultText = faultText(info.faultBits)
        info.realtimeCurrent = Double(ChargerByteUtil.u16(bytes, 10)) / 100.0
        info.realtimeVoltage = Double(ChargerByteUtil.u16(bytes, 12)) / 100.0
        info.chassisTemp = Double(ChargerByteUtil.i16(bytes, 14))
        info.heatsinkTemp = Double(ChargerByteUtil.i16(bytes, 16))
        info.totalCapacity = Double(ChargerByteUtil.u16(bytes, 18)) / 100.0
        info.batteryLevel = Int(bytes[20])
        info.busVoltage = Double(ChargerByteUtil.u16(bytes, 21)) / 100.0
        info.isLocked = bytes[23] == 161
        info.crcValid = ChargerCRC16.check(bytes)
        info.updatedAt = Date()
        return info
    }

    static func faultText(_ bits: UInt16) -> String {
        if bits == 0 { return "正常" }
        let map: [(UInt16, String)] = [
            (16384, "硬件过流"),
            (8192, "软件过流"),
            (4096, "输出欠压"),
            (2048, "超时保护"),
            (1024, "过温保护"),
            (512, "输入过压"),
            (256, "输入欠压"),
            (1, "用户关机")
        ]
        var names: [String] = []
        for (bit, name) in map where (bits & bit) == bit {
            names.append(name)
        }
        return names.isEmpty ? "未知(0x\(String(format: "%04X", bits)))" : names.joined(separator: "、")
    }
}

// MARK: - 基础设置（FF01 / FF12，19 字节）

struct ChargerSettingInfo: Equatable {
    var auxiliaryMode: UInt8 = 0
    var targetVoltage: Double = 0
    var targetCurrent: Double = 0
    var voltageCalib: UInt16 = 0
    var equalizationVoltage: Double = 0
    var equalizationCurrent: Double = 0
    var maxVoltage: Double = 0
    var maxCurrent: Double = 0
    var maxPower: Double = 0
    var crcValid: Bool = false
    var updatedAt: Date = Date()

    var isForceActivationOn: Bool { return (auxiliaryMode & 1) != 0 }
    var isEqualizationOn: Bool { return (auxiliaryMode & 2) != 0 }

    static func parse(_ bytes: [UInt8]) -> ChargerSettingInfo? {
        guard bytes.count >= 19 else { return nil }
        var s = ChargerSettingInfo()
        s.auxiliaryMode = bytes[0]
        s.targetVoltage = Double(ChargerByteUtil.u16(bytes, 1)) / 100.0
        s.targetCurrent = Double(ChargerByteUtil.u16(bytes, 3)) / 100.0
        s.voltageCalib = ChargerByteUtil.u16(bytes, 5)
        s.equalizationVoltage = Double(ChargerByteUtil.u16(bytes, 7)) / 100.0
        s.equalizationCurrent = Double(ChargerByteUtil.u16(bytes, 9)) / 100.0
        s.maxVoltage = Double(ChargerByteUtil.u16(bytes, 11)) / 100.0
        s.maxCurrent = Double(ChargerByteUtil.u16(bytes, 13)) / 100.0
        s.maxPower = Double(ChargerByteUtil.u16(bytes, 15))
        s.crcValid = ChargerCRC16.check(bytes)
        s.updatedAt = Date()
        return s
    }
}

// MARK: - 常规设置写入（FF02 / FF22，13 字节）

struct ChargerNormalSetting {
    var voltage: Double
    var current: Double
    var equalizationMode: Bool
    var forceActivation: Bool
    var balancedVoltage: Double
    var balancedCurrent: Double
    var stage: UInt8
    var batteryType: UInt8   // 0 铅酸 / 1 锂电

    func toFrame() -> Data {
        var b = [UInt8](repeating: 0, count: 13)
        ChargerByteUtil.setU16(&b, 0, UInt16(max(0, min(65535, Int((voltage * 100).rounded())))))
        ChargerByteUtil.setU16(&b, 2, UInt16(max(0, min(65535, Int((current * 100).rounded())))))
        var aux: UInt8 = 0
        if equalizationMode { aux |= 2 }
        if forceActivation { aux |= 1 }
        b[4] = aux
        ChargerByteUtil.setU16(&b, 5, UInt16(max(0, min(65535, Int((balancedVoltage * 100).rounded())))))
        ChargerByteUtil.setU16(&b, 7, UInt16(max(0, min(65535, Int((balancedCurrent * 100).rounded())))))
        b[9] = stage
        b[10] = batteryType
        let crc = ChargerCRC16.calculate(Array(b[0..<11]))
        b[11] = UInt8(crc >> 8)
        b[12] = UInt8(crc & 0xFF)
        return Data(b)
    }

    static func from(setting: ChargerSettingInfo, workMode: Int) -> ChargerNormalSetting {
        return ChargerNormalSetting(voltage: setting.targetVoltage,
                             current: setting.targetCurrent,
                             equalizationMode: setting.isEqualizationOn,
                             forceActivation: setting.isForceActivationOn,
                             balancedVoltage: setting.equalizationVoltage,
                             balancedCurrent: setting.equalizationCurrent,
                             stage: 1,
                             batteryType: workMode == 0 ? 1 : 0)
    }
}

// MARK: - 高级设置（FF01 / FF14，21 或 23 字节）

struct ChargerAdvancedSettings: Equatable {
    var fanSpeedPercentage: Int = 100      // 0...100
    var timerEnabled: Bool = false
    var timestamp: UInt32 = 0
    var startTimestamp: UInt32 = 0
    var stopTimestamp: UInt32 = 0
    var constantPowerEnabled: Bool = false
    var constantPowerValue: UInt16 = 0
    var constantPowerCurrent: Double = 0
    var maxVoltage: Double? = nil
    var crcValid: Bool = false
    var rawLength: Int = 0
    var updatedAt: Date = Date()

    static func parse(_ bytes: [UInt8]) -> ChargerAdvancedSettings? {
        guard bytes.count == 21 || bytes.count == 23 else { return nil }
        var s = ChargerAdvancedSettings()
        s.rawLength = bytes.count
        let raw = Int(bytes[0])
        s.fanSpeedPercentage = max(0, min(100, 100 - raw))
        s.timerEnabled = bytes[1] != 0
        s.timestamp = ChargerByteUtil.u32(bytes, 2)
        s.startTimestamp = ChargerByteUtil.u32(bytes, 6)
        s.stopTimestamp = ChargerByteUtil.u32(bytes, 10)
        s.constantPowerEnabled = bytes[14] != 0
        s.constantPowerValue = ChargerByteUtil.u16(bytes, 15)
        s.constantPowerCurrent = Double(ChargerByteUtil.u16(bytes, 17)) / 100.0
        if bytes.count == 23 {
            s.maxVoltage = Double(ChargerByteUtil.u16(bytes, 19)) / 100.0
        }
        s.crcValid = ChargerCRC16.check(bytes)
        s.updatedAt = Date()
        return s
    }

    func toFrame(protocolVersion: String) -> Data {
        let legacy = protocolVersion == "1.0"
        var b = [UInt8](repeating: 0, count: legacy ? 21 : 23)
        b[0] = UInt8(max(0, min(100, 100 - fanSpeedPercentage)))
        b[1] = timerEnabled ? 1 : 0
        ChargerByteUtil.setU32(&b, 2, timestamp)
        ChargerByteUtil.setU32(&b, 6, startTimestamp)
        ChargerByteUtil.setU32(&b, 10, stopTimestamp)
        b[14] = constantPowerEnabled ? 1 : 0
        ChargerByteUtil.setU16(&b, 15, constantPowerValue)
        ChargerByteUtil.setU16(&b, 17, UInt16(max(0, min(65535, Int((constantPowerCurrent * 100).rounded())))))
        if !legacy {
            ChargerByteUtil.setU16(&b, 19, UInt16(max(0, min(65535, Int(((maxVoltage ?? 0) * 100).rounded())))))
        }
        let crc = ChargerCRC16.calculate(Array(b[0..<(b.count - 2)]))
        b[b.count - 2] = UInt8(crc >> 8)
        b[b.count - 1] = UInt8(crc & 0xFF)
        return Data(b)
    }
}

// MARK: - 完整曲线配置（FF04 / FF40，234 字节）

/// 对应小程序 Bf0xFF40ConfigParamsRequest；以 JSON 方式编辑并写入
struct ChargerCurveConfig: Codable, Equatable {
    var workMode: Int = 0
    var chargeSegments: Int = 0
    var voltageSoftStartInit: Int = 0
    var currentSoftStartInit: Int = 0
    var chargeVoltage: [Int] = Array(repeating: 0, count: 8)
    var voltageThreshold: [Int] = Array(repeating: 0, count: 8)
    var chargeCurrent: [Int] = Array(repeating: 0, count: 8)
    var currentThreshold: [Int] = Array(repeating: 0, count: 8)
    var chargeTime: [Int] = Array(repeating: 0, count: 8)
    var timeUpMode: [Int] = Array(repeating: 0, count: 8)
    var voltageSoftStartUnit: Int = 0
    var currentSoftStartUnit: Int = 0
    var voltageNotRiseTime: Int = 0
    var voltageNotRiseMode: Int = 0
    var voltageNotRiseThreshold: Int = 0
    var inputUndervoltage: Int = 0
    var inputOvervoltage: Int = 0
    var leadAcidActivationVoltage: Int = 0
    var lithiumZeroVoltageUpper: Int = 0
    var lithiumZeroVoltageMiddle: Int = 0
    var lithiumZeroVoltageLower: Int = 0
    var ntc1CurrentReductionTemp: Int = 0
    var ntc1OvertempThreshold: Int = 0
    var ntc1RecoveryTemp: Int = 0
    var ntc1FanOnTemp: Int = 0
    var ntc1FanOffTemp: Int = 0
    var tempCompensationMode: Int = 0
    var fanSpeed172: Int = 0
    var ntc2CurrentReductionTemp: Int = 0
    var ntc2OvertempThreshold: Int = 0
    var ntc2RecoveryTemp: Int = 0
    var ntc2FanOnTemp: Int = 0
    var ntc2FanOffTemp: Int = 0
    var leadAcidSummerTemp: Int = 0
    var leadAcidWinterTemp: Int = 0
    var fanCurrentOnThreshold: Int = 0
    var fanCurrentOffThreshold: Int = 0
    var fanControlMode: Int = 0
    var indicatorType: Int = 0
    var batteryLevel25Threshold: Int = 0
    var batteryLevel50Threshold: Int = 0
    var batteryLevel75Threshold: Int = 0
    var chargeVoltageTempComp: Int = 0
    var auxFunctionSwitch: Int = 0
    var systemOptions: Int = 0
    var equalizationVoltage: Int = 0
    var equalizationCurrent: Int = 0

    static var template: ChargerCurveConfig {
        var c = ChargerCurveConfig()
        c.workMode = 1
        c.chargeSegments = 1
        c.chargeVoltage = [5800, 5800, 5800, 5800, 5700, 5650, 5600, 5500]
        c.voltageThreshold = [4200, 4100, 4000, 3900, 3800, 3700, 3600, 3500]
        c.chargeCurrent = [1000, 1000, 1000, 1000, 800, 600, 400, 200]
        c.currentThreshold = [200, 200, 200, 200, 200, 200, 200, 200]
        c.chargeTime = [60, 60, 60, 60, 60, 60, 60, 60]
        c.inputUndervoltage = 180
        c.inputOvervoltage = 260
        c.batteryLevel25Threshold = 3300
        c.batteryLevel50Threshold = 3500
        c.batteryLevel75Threshold = 3700
        return c
    }

    func toFrame() -> Data {
        var b = [UInt8](repeating: 0, count: 234)
        b[0] = UInt8(workMode & 0xFF)
        b[1] = UInt8(chargeSegments & 0xFF)
        ChargerByteUtil.setU16(&b, 2, u16(voltageSoftStartInit))
        ChargerByteUtil.setU16(&b, 4, u16(currentSoftStartInit))
        for i in 0..<8 {
            ChargerByteUtil.setU16(&b, 8 + 2 * i, u16(value(chargeVoltage, i)))
            ChargerByteUtil.setU16(&b, 24 + 2 * i, u16(value(voltageThreshold, i)))
            ChargerByteUtil.setU16(&b, 40 + 2 * i, u16(value(chargeCurrent, i)))
            ChargerByteUtil.setU16(&b, 56 + 2 * i, u16(value(currentThreshold, i)))
            ChargerByteUtil.setU16(&b, 72 + 2 * i, u16(value(chargeTime, i)))
            b[88 + i] = UInt8(value(timeUpMode, i) & 0xFF)
        }
        b[96] = UInt8(voltageSoftStartUnit & 0xFF)
        b[97] = UInt8(currentSoftStartUnit & 0xFF)
        b[98] = UInt8(voltageNotRiseTime & 0xFF)
        b[99] = UInt8(voltageNotRiseMode & 0xFF)
        b[100] = UInt8(voltageNotRiseThreshold & 0xFF)
        ChargerByteUtil.setU16(&b, 152, u16(inputUndervoltage))
        ChargerByteUtil.setU16(&b, 154, u16(inputOvervoltage))
        ChargerByteUtil.setU16(&b, 156, u16(leadAcidActivationVoltage))
        ChargerByteUtil.setU16(&b, 158, u16(lithiumZeroVoltageUpper))
        ChargerByteUtil.setU16(&b, 160, u16(lithiumZeroVoltageMiddle))
        ChargerByteUtil.setU16(&b, 162, u16(lithiumZeroVoltageLower))
        b[164] = byte(ntc1CurrentReductionTemp)
        b[165] = byte(ntc1OvertempThreshold)
        b[166] = byte(ntc1RecoveryTemp)
        b[167] = byte(ntc1FanOnTemp)
        b[168] = byte(ntc1FanOffTemp)
        b[169] = byte(tempCompensationMode)
        b[170] = byte(fanSpeed172)
        b[171] = byte(ntc2CurrentReductionTemp)
        b[172] = byte(ntc2OvertempThreshold)
        b[173] = byte(ntc2RecoveryTemp)
        b[174] = byte(ntc2FanOnTemp)
        b[175] = byte(ntc2FanOffTemp)
        b[176] = byte(leadAcidSummerTemp)
        b[177] = byte(leadAcidWinterTemp)
        ChargerByteUtil.setU16(&b, 178, u16(fanCurrentOnThreshold))
        ChargerByteUtil.setU16(&b, 180, u16(fanCurrentOffThreshold))
        b[182] = byte(fanControlMode)
        b[183] = byte(indicatorType)
        ChargerByteUtil.setU16(&b, 184, u16(batteryLevel25Threshold))
        ChargerByteUtil.setU16(&b, 186, u16(batteryLevel50Threshold))
        ChargerByteUtil.setU16(&b, 188, u16(batteryLevel75Threshold))
        ChargerByteUtil.setU16(&b, 190, u16(chargeVoltageTempComp))
        b[224] = byte(auxFunctionSwitch)
        b[225] = byte(systemOptions)
        ChargerByteUtil.setU16(&b, 226, u16(equalizationVoltage))
        ChargerByteUtil.setU16(&b, 228, u16(equalizationCurrent))
        let crc = ChargerCRC16.calculate(Array(b[0..<232]))
        b[232] = UInt8(crc >> 8)
        b[233] = UInt8(crc & 0xFF)
        return Data(b)
    }

    private func value(_ arr: [Int], _ i: Int) -> Int {
        return i < arr.count ? arr[i] : 0
    }

    private func u16(_ v: Int) -> UInt16 {
        return UInt16(max(0, min(65535, v)))
    }

    private func byte(_ v: Int) -> UInt8 {
        return UInt8(max(0, min(255, v)))
    }

    static func decoded(from data: Data) -> ChargerCurveConfig? {
        return try? JSONDecoder().decode(ChargerCurveConfig.self, from: data)
    }

    func jsonString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

// MARK: - 固件升级帧（FF03）

enum ChargerFirmwareStatus: UInt8 {
    case transmitting = 0
    case validating = 1
    case success = 2
    case failed = 255

    var text: String {
        switch self {
        case .transmitting: return "设备接收中"
        case .validating: return "校验固件中"
        case .success: return "升级成功"
        case .failed: return "升级失败"
        }
    }
}

enum ChargerFirmwareFrames {
    static let serviceUUID = "FF03"
    static let metadataUUID = "FF30"
    static let dataUUID = "FF31"
    static let statusUUID = "FF32"
    static let commandUUID = "FF33"

    static func metadata(fileSize: UInt32, fileName: String, sha256: [UInt8], packetCount: UInt16) -> Data {
        var b = [UInt8](repeating: 0, count: 72)
        ChargerByteUtil.setU32(&b, 0, fileSize)
        let nameBytes = Array(fileName.utf8.prefix(32))
        for (i, v) in nameBytes.enumerated() { b[4 + i] = v }
        for i in 0..<min(32, sha256.count) { b[36 + i] = sha256[i] }
        ChargerByteUtil.setU16(&b, 68, packetCount)
        let crc = ChargerCRC16.calculate(Array(b[0..<70]))
        b[70] = UInt8(crc >> 8)
        b[71] = UInt8(crc & 0xFF)
        return Data(b)
    }

    static func dataPacket(index: UInt16, payload: [UInt8]) -> Data {
        var b = [UInt8](repeating: 0x1A, count: 204)
        ChargerByteUtil.setU16(&b, 0, index)
        for i in 0..<200 {
            b[2 + i] = i < payload.count ? payload[i] : 0x1A
        }
        let crc = ChargerCRC16.calculate(Array(b[0..<202]))
        b[202] = UInt8(crc >> 8)
        b[203] = UInt8(crc & 0xFF)
        return Data(b)
    }

    static func command(_ value: UInt8) -> Data {
        var b = [UInt8](repeating: 0, count: 3)
        b[0] = value
        let crc = ChargerCRC16.calculate([value])
        b[1] = UInt8(crc >> 8)
        b[2] = UInt8(crc & 0xFF)
        return Data(b)
    }
}

// MARK: - 电压校准（FF01 / FF13）

enum ChargerCalibrationStatus: UInt8 {
    case success = 0
    case upperLimit = 1
    case lowerLimit = 2
    case timeout = 255

    var text: String {
        switch self {
        case .success: return "校准成功"
        case .upperLimit: return "已到上限"
        case .lowerLimit: return "已到下限"
        case .timeout: return "响应超时"
        }
    }
}

struct ChargerCalibrationResponse {
    var currentValue: UInt16
    var status: ChargerCalibrationStatus
    var crcValid: Bool

    static func parse(_ bytes: [UInt8]) -> ChargerCalibrationResponse? {
        guard bytes.count >= 7 else { return nil }
        let value = ChargerByteUtil.u16(bytes, 0)
        let status = ChargerCalibrationStatus(rawValue: bytes[2]) ?? .timeout
        return ChargerCalibrationResponse(currentValue: value, status: status, crcValid: ChargerCRC16.check(bytes))
    }
}

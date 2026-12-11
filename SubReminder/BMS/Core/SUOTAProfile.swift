import Foundation
import CoreBluetooth

/// DA14585 SDK 6.0.24 suotar 方言 —— 参数全部对齐本项目固件
/// （源头：tools/pc_suota.py 与 安卓APP/BmsScreenCtrl/BleController.java，两者已验证可用）。
struct SUOTAProfile {

    /// SUOTA 服务 FEF5（只用于日志展示，查找特征不依赖它）
    static let serviceUUID = CBUUID(string: "FEF5")

    // 特征 UUID
    var memDevUUID = CBUUID(string: "8082CAA8-41A6-4021-91C6-56F9B954CC34")
    var gpioMapUUID = CBUUID(string: "724249F0-5EC3-4B5F-8804-42345AF08651")
    var memInfoUUID = CBUUID(string: "6C53DB25-47A1-45FE-A022-7C92FB334FD4")
    var patchLenUUID = CBUUID(string: "9D84B9A3-000C-49D8-9183-855B673FDA31")
    var patchDataUUID = CBUUID(string: "457871E8-D516-4CA1-9116-57D0B17B9CB2")
    var statusUUID = CBUUID(string: "5F78DF94-798C-46F5-990A-B3EB6A065C88")

    /// 写 MEM_DEV = 0x13000000 开始把镜像写进 SPI flash bank 0
    var memImageSpiBank0: UInt32 = 0x13000000
    /// 写 MEM_DEV = 0xFE000000 结束：设备校验 CRC 并置有效标志
    var memImageEnd: UInt32 = 0xFE000000
    /// 写 MEM_DEV = 0xFFFFFFFF 退出 SUOTA 服务（失败收尾，把面板和 SPI 还给固件）
    var memServiceExit: UInt32 = 0xFFFFFFFF

    /// 本板 SPI 引脚映射：[miso_port|miso_pin][mosi|mosi_pin][cs|cs_pin][clk|clk_pin]
    /// 0x05060300 => clk P0_0, cs P0_3, mosi P0_6, miso P0_5
    var gpioMapValue: UInt32 = 0x05060300

    /// PATCH_DATA 单块上限，实际取 min(244, 系统协商的可写长度)
    var maxChunk = 244

    /// 设备进入接收状态后，等屏幕断电、SPI 总线交接完成的时间
    var settleSeconds: Double = 2.0
}

/// STATUS 特征回的错误码
enum SUOTAStatus {

    static let names: [UInt8: String] = [
        0x00: "OK",
        0x01: "SRV_STARTED",
        0x02: "CMP_OK",
        0x03: "SRV_EXIT",
        0x04: "CRC_ERR",
        0x05: "PATCH_LEN_ERR",
        0x06: "EXT_MEM_WRITE_ERR",
        0x07: "INT_MEM_ERR",
        0x08: "INVAL_MEM_TYPE",
        0x09: "INVAL_IMG_BANK",
        0x0A: "INVAL_IMG_HDR",
        0x10: "IMG_STARTED",
        0x13: "INVAL_IMG_SIZE",
        0x14: "INVAL_PRODUCT_HDR",
        0x15: "SAME_IMG_ERR",
        0x16: "EXT_MEM_READ_ERR"
    ]

    /// 收到就必须立刻中止的错误码
    static let fatal: Set<UInt8> = [0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x13, 0x14, 0x15, 0x16]

    static func name(_ code: UInt8) -> String {
        return names[code] ?? String(format: "0x%02X", code)
    }

    static func isFatal(_ code: UInt8) -> Bool {
        return fatal.contains(code)
    }
}

/// 屏上的八个 1 字节开关（都在 SUOTA 服务里），写入立即生效并落到 flash
struct ScreenSwitch: Identifiable {
    let id: UInt16
    let title: String
    let detail: String

    static let all: [ScreenSwitch] = [
        ScreenSwitch(id: 0xFE01, title: "白色主题", detail: "开 = 白底黑字，关 = 深色"),
        ScreenSwitch(id: 0xFE02, title: "反色", detail: "整屏颜色反相"),
        ScreenSwitch(id: 0xFE03, title: "水平镜像", detail: ""),
        ScreenSwitch(id: 0xFE04, title: "垂直镜像", detail: ""),
        ScreenSwitch(id: 0xFE05, title: "旋转 180°", detail: ""),
        ScreenSwitch(id: 0xFE08, title: "BGR 色序", detail: "红蓝互换"),
        ScreenSwitch(id: 0xFE09, title: "铁塔优先", detail: "关 = 极空优先"),
        ScreenSwitch(id: 0xFE0E, title: "数值 ×2", detail: "剩余Ah、电流、功率翻倍显示")
    ]
}

struct ScreenConfigProfile {
    static let diagRecordUUID = CBUUID(string: "FE06")   // 4 字节：设置记录
    static let diagOtaUUID = CBUUID(string: "FE07")      // 8 字节：OTA 诊断

    /// FE0B：校时，7 字节 年-2000 / 月 / 日 / 时 / 分 / 秒 / 星期
    static let timeUUID = CBUUID(string: "FE0B")

    /// FE0C：屏幕电源，1 = 开，0 = 关（仅本次运行，重启后自动亮）
    static let screenUUID = CBUUID(string: "FE0C")

    /// FE0D：背光亮度，0–255
    static let brightnessUUID = CBUUID(string: "FE0D")

    static func characteristic(_ id: UInt16) -> CBUUID {
        return CBUUID(string: String(format: "%04X", id))
    }
}

struct ProtocolItem: Identifiable {
    let name: String
    let uuid: String

    var id: String { return name }
}

import Foundation

struct MoInkDeviceInfo: Decodable {
    var ver: String?
    var fw: String?
    var api: Int?
    var panel: String?
    var gpio_preset: Int?
    var heap: Int?
    var bat_mv: Int?
    var sleep_s: Int?
    var wake_s: Int?
    var clients: Int?
    var ssid: String?
    var uptime: Int?
    var store_slots: Int?
    var store_count: Int?
    var store_cur: Int?
    var wake_reason: String?
    var wake_bits: Int?
    var net_on: Int?
    var napt: Bool?
    var sta_connected: Bool?
    var sta_ssid: String?
    var sta_ip: String?
    var sta_rssi: Int?
    var usb: Bool?
    var disp: Bool?
    var clearing: Bool?
    var setup_done: Int?
    var ble_token: String?
    var ble: Int?

    var versionText: String { ver ?? fw ?? "未知" }

    var batteryText: String {
        guard let mv = bat_mv, mv > 0 else { return "USB / 未接电池" }
        return String(format: "%.2f V", Double(mv) / 1000.0)
    }

    var networkText: String {
        if sta_connected == true {
            return "在线 " + (sta_ip ?? "")
        }
        return "离线"
    }

    var heapText: String {
        guard let h = heap else { return "--" }
        return String(format: "%.0f KB", Double(h) / 1024.0)
    }
}

struct MoInkCalendarState: Decodable {
    var mode: Int?
    var y: Int?
    var m: Int?
    var today_y: Int?
    var today_m: Int?
    var today_d: Int?
    var wday: Int?
    var epoch: Int?
    var valid: Int?
    var plan: String?
    var status: String?
    var wh: String?
    var wlat: Double?
    var wlon: Double?
    var wt: String?
    var wc: String?
    var wx: Int?
    var wxcfg: Int?
    var wxst: Int?

    var weatherText: String {
        guard wx == 1, let t = wt, let c = wc else { return "待更新" }
        return "\(t)°C  \(c)"
    }

    var updatedText: String {
        guard let ep = epoch, ep > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(ep))
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return "已更新 " + f.string(from: date)
    }

    var weatherStatusText: String {
        switch wxst ?? 0 {
        case 1: return "设备正在更新天气…"
        case 2: return wx == 1 ? "已同步" : "等待设备更新"
        case -1: return "未配置和风 Host / Key"
        case -2: return "设备未联网"
        case -3: return "和风返回错误：检查 Host / Key"
        case -4: return "设备 HTTPS 请求失败"
        case -5: return "和风数据解析失败"
        case -6: return "天气保存失败"
        default: return wxcfg == 1 ? "已配置，等待设备更新" : "未配置和风 Host / Key"
        }
    }
}

struct MoInkAPIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct MoInkWifiEntry: Decodable, Identifiable {
    var ssid: String
    var has_pass: Bool?
    var id: String { ssid }
}

struct MoInkNetState: Decodable {
    var on: Int?
    var napt_on: Int?
    var napt: Bool?
    var connected: Bool?
    var ssid: String?
    var ip: String?
    var rssi: Int?
    var trying: Int?
    var count: Int?
    var list: [MoInkWifiEntry]?

    var statusText: String {
        if connected == true {
            return "已连接 \(ssid ?? "")  \(ip ?? "")"
        }
        if let t = trying, t >= 0 {
            return "正在尝试第 \(t + 1) 个网络…"
        }
        return "未连接"
    }
}

struct MoInkScanEntry: Decodable, Identifiable {
    var ssid: String
    var rssi: Int?
    var lock: Int?
    var id: String { ssid }

    var isLocked: Bool { (lock ?? 0) != 0 }

    var signalText: String {
        guard let rssi = rssi else { return "" }
        if rssi >= -55 { return "强" }
        if rssi >= -70 { return "中" }
        return "弱"
    }
}

struct MoInkScanState: Decodable {
    var n: Int?
    var list: [MoInkScanEntry]?
}

struct MoInkCarouselItem: Decodable, Identifiable {
    var slot: Int
    var fmt: Int?
    var w: Int?
    var h: Int?
    var len: Int?
    var data: String?

    var id: Int { slot }
}

struct MoInkCarouselState: Decodable {
    var slots: Int?
    var count: Int?
    var cur: Int?
    var items: [MoInkCarouselItem]?
}


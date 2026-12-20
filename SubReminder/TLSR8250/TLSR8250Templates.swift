import UIKit

enum TLSROrientation: String {
    case portrait
    case landscape
}

struct TLSOption {
    let value: String
    let label: String
}

enum TLFieldKind {
    case text
    case textarea
    case date
    case select([TLSOption])
    case checkbox
    case range(min: Double, max: Double, step: Double)
    case weekdays
}

struct TLField {
    let key: String
    let label: String
    let kind: TLFieldKind
    var placeholder: String = ""
    var fmt: ((String) -> String)? = nil
}

struct TLPreset {
    let label: String
    var text: [String: String] = [:]
    var flags: [String: Bool] = [:]
}

struct TLSStroke: Equatable {
    var color: String
    var size: Double
    var points: [CGPoint]
}

struct TLSContext {
    let c: TLSCanvas
    let W: CGFloat
    let H: CGFloat
    let v: [String: String]
    let b: [String: Bool]
    let strokes: [TLSStroke]
    let photo: UIImage?
    let invert: Bool

    var isLand: Bool { W > H }

    func s(_ key: String, _ fallback: String = "") -> String {
        v[key] ?? fallback
    }

    func flag(_ key: String) -> Bool {
        b[key] ?? false
    }

    func num(_ key: String, _ fallback: Double = 0) -> Double {
        if let str = v[key], let val = Double(str) { return val }
        return fallback
    }
}

typealias TLRenderFn = (TLSContext) -> Void

struct TLTemplate: Identifiable {
    let id: String
    let category: String
    let icon: String
    let title: String
    let desc: String
    var badge: String? = nil
    var defaultOrientation: TLSROrientation = .landscape
    var isPhoto: Bool = false
    var isDraw: Bool = false
    var qrDecodeField: String? = nil
    var defaultText: [String: String] = [:]
    var defaultFlags: [String: Bool] = [:]
    var presets: [TLPreset] = []
    var fields: [TLField] = []
    let render: TLRenderFn
}

struct TLCategory {
    let id: String
    let title: String
    let desc: String
}

let TLSR8250Categories: [TLCategory] = [
    TLCategory(id: "life", title: "生活实用", desc: "挪车、Wi-Fi、门口、收纳与防丢"),
    TLCategory(id: "desk", title: "桌面效率", desc: "日历、倒数日、桌牌与打卡"),
    TLCategory(id: "create", title: "创意与工具", desc: "诗词、二维码、图片与涂鸦")
]

let TLSR8250Templates: [TLTemplate] = TLSR8250LifeTemplates + TLSR8250DeskTemplates + TLSR8250CreateTemplates

let TLSR8250AuthorGitHub = "https://github.com/hungtcs/aesl0213c-tlsr8250"
let TLSR8250AuthorBilibili = "https://space.bilibili.com/25043249"

// MARK: - 共享辅助（移植自 templates/shared.ts 与 lib/canvas.ts）

extension String {
    var tlTrim: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func tlOr(_ fallback: String) -> String {
        let t = tlTrim
        return t.isEmpty ? fallback : t
    }
}

func tlAccent(_ theme: String) -> UIColor {
    (theme == "black" || theme == "blackTop") ? .black : .tlRed
}

private let tlDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

func tlTodayStr() -> String {
    tlDateFormatter.string(from: Date())
}

func tlDateString(_ date: Date) -> String {
    tlDateFormatter.string(from: date)
}

func tlNextSaturdayStr() -> String {
    let cal = Calendar.current
    let today = Date()
    let weekday = cal.component(.weekday, from: today) // 1 = 周日 … 7 = 周六
    let jsDay = weekday - 1 // 0 = 周日 … 6 = 周六
    let raw = (6 - jsDay + 7) % 7
    let diff = raw == 0 ? 7 : raw
    let next = cal.date(byAdding: .day, value: diff, to: today) ?? today
    return tlDateFormatter.string(from: next)
}

func tlParseDate(_ str: String) -> Date? {
    tlDateFormatter.date(from: str)
}

func tlFormatPhoneDisplay(_ raw: String) -> String {
    let clean = raw.tlTrim
    let digits = clean.filter { $0.isNumber }
    let arr = Array(digits)
    if arr.count == 11 && arr[0] == "1" {
        return "\(String(arr[0..<3])) \(String(arr[3..<7])) \(String(arr[7..<11]))"
    }
    return clean.isEmpty ? "138 0013 8000" : clean
}

func tlSanitizePhoneDigits(_ raw: String) -> String {
    String(raw.filter { $0.isNumber || $0 == "+" })
}

func tlEscapeWifiField(_ str: String) -> String {
    var out = ""
    for ch in str {
        if "\\;,:\"".contains(ch) { out.append("\\") }
        out.append(ch)
    }
    return out
}

func tlBuildWifiPayload(ssid: String, password: String, encType: String) -> String {
    let t = encType.isEmpty ? "WPA" : encType
    let s = tlEscapeWifiField(ssid)
    let p = t == "nopass" ? "" : tlEscapeWifiField(password)
    return "WIFI:T:\(t);S:\(s);P:\(p);;"
}

/// 日期拆解（与 JS new Date(dateStr + "T00:00:00") 本地时区一致）
func tlDateParts(_ dateStr: String) -> (year: Int, month: Int, day: Int, weekday: Int) {
    let cal = Calendar.current
    let date = tlParseDate(dateStr) ?? Date()
    let comps = cal.dateComponents([.year, .month, .day, .weekday], from: date)
    let year = comps.year ?? 2026
    let month = comps.month ?? 1
    let day = comps.day ?? 1
    let weekday = (comps.weekday ?? 1) - 1 // 0 = 周日
    return (year, month, day, weekday)
}

func tlPad2(_ n: Int) -> String {
    n < 10 ? "0\(n)" : "\(n)"
}
import Foundation
import SwiftUI

// MARK: - 计费周期（字符串值与安卓版备份 JSON 完全一致）

enum BillingCycle: String, Codable, CaseIterable, Identifiable {
    case daily = "按天"
    case monthly = "每月"
    case yearly = "每年"

    var id: String { rawValue }

    var intervalTitle: String {
        switch self {
        case .daily: return "间隔天数"
        case .monthly: return "间隔月数"
        case .yearly: return "间隔年数"
        }
    }

    var intervalRange: ClosedRange<Int> {
        switch self {
        case .daily: return 1...365
        case .monthly: return 1...60
        case .yearly: return 1...20
        }
    }

    var defaultInterval: Int {
        self == .daily ? 7 : 1
    }

    static func parse(_ raw: String?) -> BillingCycle {
        guard let raw = raw else { return .monthly }
        return BillingCycle(rawValue: raw) ?? .monthly
    }
}

// MARK: - 订阅实体

struct Subscription: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var amount: Double
    var currencySymbol: String
    var cycle: BillingCycle
    var customDays: Int
    /// 下一个扣费日（自动续费会在启动时顺延到未来）
    var date: Date
    var isAutoRenew: Bool
    var remark: String

    init(id: UUID = UUID(),
         name: String,
         amount: Double = 0,
         currencySymbol: String = "¥",
         cycle: BillingCycle = .monthly,
         customDays: Int = 1,
         date: Date = Date(),
         isAutoRenew: Bool = false,
         remark: String = "") {
        self.id = id
        self.name = name
        self.amount = amount
        self.currencySymbol = currencySymbol
        self.cycle = cycle
        self.customDays = max(1, customDays)
        self.date = date
        self.isAutoRenew = isAutoRenew
        self.remark = remark
    }
}

// MARK: - 周期计算

enum CycleMath {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "zh_CN")
        c.timeZone = TimeZone.current
        c.firstWeekday = 1
        return c
    }()

    static func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    static func advance(_ date: Date, cycle: BillingCycle, interval: Int) -> Date {
        let step = max(1, interval)
        let unit: Calendar.Component
        switch cycle {
        case .daily: unit = .day
        case .monthly: unit = .month
        case .yearly: unit = .year
        }
        return calendar.date(byAdding: unit, value: step, to: date) ?? date
    }

    /// 从 `date` 起按周期顺延，直到不早于今天
    static func nextBillingDate(from date: Date, cycle: BillingCycle, interval: Int, today: Date = Date()) -> Date {
        let target = startOfDay(today)
        var current = startOfDay(date)
        var guardCount = 0
        while current < target && guardCount < 4000 {
            current = startOfDay(advance(current, cycle: cycle, interval: interval))
            guardCount += 1
        }
        return current
    }

    static func daysLeft(date: Date, cycle: BillingCycle, interval: Int, today: Date = Date()) -> Int {
        let target = startOfDay(today)
        let next = nextBillingDate(from: date, cycle: cycle, interval: interval, today: today)
        return calendar.dateComponents([.day], from: target, to: next).day ?? 0
    }

    static func firstDayOfMonth(_ date: Date) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps) ?? startOfDay(date)
    }
}

extension Subscription {
    var cycleDescription: String {
        switch cycle {
        case .daily: return customDays == 1 ? "每天" : "每\(customDays)天"
        case .monthly: return customDays == 1 ? "每月" : "每\(customDays)个月"
        case .yearly: return customDays == 1 ? "每年" : "每\(customDays)年"
        }
    }

    func daysLeft(today: Date = Date()) -> Int {
        CycleMath.daysLeft(date: date, cycle: cycle, interval: customDays, today: today)
    }

    var nextDate: Date {
        CycleMath.nextBillingDate(from: date, cycle: cycle, interval: customDays)
    }

    /// 折算成每月支出，用于汇总
    var monthlyCost: Double {
        let step = Double(max(1, customDays))
        switch cycle {
        case .daily: return amount * 30.44 / step
        case .monthly: return amount / step
        case .yearly: return amount / (12.0 * step)
        }
    }

    var dateText: String { DateFmt.short.string(from: date) }
}

// MARK: - 格式化

enum DateFmt {
    static let short: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let long: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy年M月d日"
        return f
    }()

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmm"
        return f
    }()
}

enum Money {
    static func text(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if abs(value) < 1e15 && abs(value.rounded() - value) < 0.005 {
            return String(Int(value.rounded()))
        }
        var s = String(format: "%.2f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}

// MARK: - 视觉

enum Theme {
    static let accent = Color(red: 0.36, green: 0.33, blue: 0.85)
    static let accentLight = Color(red: 0.55, green: 0.36, blue: 0.92)
    static let danger = Color(red: 0.86, green: 0.26, blue: 0.30)
    static let card = Color(UIColor.secondarySystemGroupedBackground)
    static let page = Color(UIColor.systemGroupedBackground)
    static let hairline = Color(UIColor.separator).opacity(0.5)
}

extension View {
    /// List 自带的白底会盖住页面底色，这里让它在 iOS 16+ 透明
    @ViewBuilder
    func clearListBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

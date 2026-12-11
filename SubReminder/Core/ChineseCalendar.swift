import Foundation

/// 日历单元格下方那行小字：农历 / 节气 / 节日
struct DayLabel {
    enum Kind {
        case lunar      // 普通农历（灰）
        case term       // 二十四节气（蓝）
        case festival   // 节日、节假日（红）
    }

    let text: String
    let kind: Kind
    let badge: String   // "" / "休" / "班"

    static let empty = DayLabel(text: "", kind: .lunar, badge: "")
}

enum ChineseCalendar {

    private static let lunarCalendar: Calendar = {
        var c = Calendar(identifier: .chinese)
        c.timeZone = TimeZone.current
        return c
    }()

    private static let solarCalendar = CycleMath.calendar

    // MARK: 入口

    static func label(for date: Date) -> DayLabel {
        let comps = solarCalendar.dateComponents([.year, .month, .day], from: date)
        guard let year = comps.year, let month = comps.month, let day = comps.day else {
            return .empty
        }

        // 1. 法定节假日 / 调休
        if let holiday = HolidayData.lookup(year: year, month: month, day: day) {
            return DayLabel(text: holiday.name, kind: .festival, badge: holiday.isWork ? "班" : "休")
        }

        // 2. 公历节日
        if let festival = solarFestivals[month * 100 + day] {
            return DayLabel(text: festival, kind: .festival, badge: "")
        }

        // 3. 二十四节气
        if let term = solarTerm(year: year, month: month, day: day) {
            return DayLabel(text: term, kind: .term, badge: "")
        }

        // 4. 农历节日 / 除夕
        let lunar = lunarCalendar.dateComponents([.month, .day], from: date)
        let lunarMonth = lunar.month ?? 1
        let lunarDay = lunar.day ?? 1

        if isNewYearsEve(date) {
            return DayLabel(text: "除夕", kind: .festival, badge: "")
        }
        if let festival = lunarFestivals[lunarMonth * 100 + lunarDay] {
            return DayLabel(text: festival, kind: .festival, badge: "")
        }

        // 5. 农历初一显示月份，其余显示农历日
        if lunarDay == 1 {
            return DayLabel(text: monthName(lunarMonth) + "月", kind: .lunar, badge: "")
        }
        return DayLabel(text: dayName(lunarDay), kind: .lunar, badge: "")
    }

    // MARK: 农历

    private static func isNewYearsEve(_ date: Date) -> Bool {
        guard let next = solarCalendar.date(byAdding: .day, value: 1, to: date) else { return false }
        let comps = lunarCalendar.dateComponents([.month, .day], from: next)
        return comps.month == 1 && comps.day == 1
    }

    private static func monthName(_ month: Int) -> String {
        let names = ["正", "二", "三", "四", "五", "六", "七", "八", "九", "十", "冬", "腊"]
        guard month >= 1 && month <= 12 else { return "" }
        return names[month - 1]
    }

    private static func dayName(_ day: Int) -> String {
        let ones = ["十", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        switch day {
        case 1...9:
            return "初" + ones[day]
        case 10:
            return "初十"
        case 11...19:
            return "十" + ones[day - 10]
        case 20:
            return "二十"
        case 21...29:
            return "廿" + ones[day - 20]
        case 30:
            return "三十"
        default:
            return ""
        }
    }

    private static let lunarFestivals: [Int: String] = [
        101: "春节",
        115: "元宵节",
        202: "龙头节",
        505: "端午节",
        707: "七夕",
        715: "中元节",
        815: "中秋节",
        909: "重阳节",
        1208: "腊八节",
        1223: "小年"
    ]

    private static let solarFestivals: [Int: String] = [
        101: "元旦",
        214: "情人节",
        308: "妇女节",
        312: "植树节",
        401: "愚人节",
        501: "劳动节",
        504: "青年节",
        601: "儿童节",
        701: "建党节",
        801: "建军节",
        910: "教师节",
        1001: "国庆节",
        1031: "万圣节",
        1111: "光棍节",
        1224: "平安夜",
        1225: "圣诞节"
    ]

    // MARK: 二十四节气

    private static let termNames = [
        "小寒", "大寒", "立春", "雨水", "惊蛰", "春分",
        "清明", "谷雨", "立夏", "小满", "芒种", "夏至",
        "小暑", "大暑", "立秋", "处暑", "白露", "秋分",
        "寒露", "霜降", "立冬", "小雪", "大雪", "冬至"
    ]

    /// 21 世纪（2000-2099）寿星公式常数
    private static let termConstants: [Double] = [
        5.4055, 20.12, 3.87, 18.73, 5.63, 20.646,
        4.81, 20.1, 5.52, 21.04, 5.678, 21.37,
        7.108, 22.83, 7.5, 23.13, 7.646, 23.042,
        8.318, 23.438, 7.438, 22.36, 7.18, 21.94
    ]

    private static func solarTerm(year: Int, month: Int, day: Int) -> String? {
        guard year >= 2000 && year <= 2099, month >= 1 && month <= 12 else { return nil }
        let base = (month - 1) * 2
        for offset in 0...1 {
            let index = base + offset
            guard index < termNames.count else { continue }
            if termDay(year: year, index: index) == day {
                return termNames[index]
            }
        }
        return nil
    }

    /// [Y×0.2422 + C] − L，Y 为年份后两位，L 为闰年数
    private static func termDay(year: Int, index: Int) -> Int {
        guard index < termConstants.count else { return -1 }
        let y = year % 100
        let raw = Double(y) * 0.2422 + termConstants[index]
        let leap = (y - 1) / 4
        return Int(floor(raw)) - leap
    }
}

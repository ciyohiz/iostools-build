import Foundation

/// 法定节假日与调休数据（来源：国务院办公厅通知）
/// 目前收录 2026、2027 两年，未收录的年份日历只显示节气与民俗节日，不显示「休 / 班」角标。
struct HolidayInfo {
    let name: String
    let isWork: Bool
}

enum HolidayData {

    private struct Span {
        let year: Int
        let name: String
        let fromMonth: Int
        let fromDay: Int
        let toMonth: Int
        let toDay: Int
    }

    private struct WorkDay {
        let year: Int
        let name: String
        let month: Int
        let day: Int
    }

    // 国办发明电〔2025〕7 号：2026 年部分节假日安排
    private static let spans: [Span] = [
        Span(year: 2026, name: "元旦", fromMonth: 1, fromDay: 1, toMonth: 1, toDay: 3),
        Span(year: 2026, name: "春节", fromMonth: 2, fromDay: 15, toMonth: 2, toDay: 23),
        Span(year: 2026, name: "清明节", fromMonth: 4, fromDay: 4, toMonth: 4, toDay: 6),
        Span(year: 2026, name: "劳动节", fromMonth: 5, fromDay: 1, toMonth: 5, toDay: 5),
        Span(year: 2026, name: "端午节", fromMonth: 6, fromDay: 19, toMonth: 6, toDay: 21),
        Span(year: 2026, name: "中秋节", fromMonth: 9, fromDay: 25, toMonth: 9, toDay: 27),
        Span(year: 2026, name: "国庆节", fromMonth: 10, fromDay: 1, toMonth: 10, toDay: 7),

        // 国办发明电〔2026〕10 号：2027 年部分节假日安排
        Span(year: 2027, name: "元旦", fromMonth: 1, fromDay: 1, toMonth: 1, toDay: 3),
        Span(year: 2027, name: "春节", fromMonth: 2, fromDay: 5, toMonth: 2, toDay: 13),
        Span(year: 2027, name: "清明节", fromMonth: 4, fromDay: 3, toMonth: 4, toDay: 5),
        Span(year: 2027, name: "劳动节", fromMonth: 5, fromDay: 1, toMonth: 5, toDay: 5),
        Span(year: 2027, name: "端午节", fromMonth: 6, fromDay: 9, toMonth: 6, toDay: 9),
        Span(year: 2027, name: "中秋节", fromMonth: 9, fromDay: 15, toMonth: 9, toDay: 15),
        Span(year: 2027, name: "国庆节", fromMonth: 10, fromDay: 1, toMonth: 10, toDay: 7)
    ]

    private static let workDays: [WorkDay] = [
        // 2026 调休上班
        WorkDay(year: 2026, name: "元旦", month: 1, day: 4),
        WorkDay(year: 2026, name: "春节", month: 2, day: 14),
        WorkDay(year: 2026, name: "春节", month: 2, day: 28),
        WorkDay(year: 2026, name: "劳动节", month: 5, day: 9),
        WorkDay(year: 2026, name: "国庆节", month: 9, day: 20),
        WorkDay(year: 2026, name: "国庆节", month: 10, day: 10),

        // 2027 调休上班
        WorkDay(year: 2027, name: "春节", month: 1, day: 31),
        WorkDay(year: 2027, name: "春节", month: 2, day: 14),
        WorkDay(year: 2027, name: "劳动节", month: 5, day: 8),
        WorkDay(year: 2027, name: "国庆节", month: 9, day: 26),
        WorkDay(year: 2027, name: "国庆节", month: 10, day: 9)
    ]

    static func lookup(year: Int, month: Int, day: Int) -> HolidayInfo? {
        for item in workDays where item.year == year && item.month == month && item.day == day {
            return HolidayInfo(name: item.name, isWork: true)
        }
        for span in spans where span.year == year {
            if isInside(month: month, day: day, span: span) {
                return HolidayInfo(name: span.name, isWork: false)
            }
        }
        return nil
    }

    private static func isInside(month: Int, day: Int, span: Span) -> Bool {
        let value = month * 100 + day
        return value >= span.fromMonth * 100 + span.fromDay && value <= span.toMonth * 100 + span.toDay
    }
}

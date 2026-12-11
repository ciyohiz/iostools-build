import SwiftUI

struct CalendarView: View {

    let items: [Subscription]
    var onEdit: (Subscription) -> Void = { _ in }
    var onDelete: (Subscription) -> Void = { _ in }
    var onRenew: (Subscription) -> Void = { _ in }

    @State private var monthAnchor: Date = CycleMath.firstDayOfMonth(Date())
    @State private var selectedDay: Date = CycleMath.startOfDay(Date())

    private let calendar = CycleMath.calendar
    private let weekdays = ["日", "一", "二", "三", "四", "五", "六"]

    var body: some View {
        List {
            Section {
                calendarBlock
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            Section {
                listHeader
                    .listRowInsets(EdgeInsets(top: 2, leading: 18, bottom: 2, trailing: 18))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                if items.isEmpty {
                    EmptyStateCard()
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 24, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(items) { item in
                        SubscriptionRow(item: item,
                                        onOpen: { onEdit(item) },
                                        onRenew: { onRenew(item) })
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    onDelete(item)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    onEdit(item)
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                .tint(Theme.accent)
                            }
                            .contextMenu {
                                Button {
                                    onEdit(item)
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                if !item.isAutoRenew {
                                    Button {
                                        onRenew(item)
                                    } label: {
                                        Label("续费一个周期", systemImage: "arrow.clockwise")
                                    }
                                }
                                Button(role: .destructive) {
                                    onDelete(item)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }
                }
            }

            Section {
                SummaryCard(items: items)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                Color.clear
                    .frame(height: 70)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .clearListBackground()
    }

    // MARK: 日历区

    private var calendarBlock: some View {
        VStack(spacing: 12) {
            monthBar
            weekdayRow
            grid
        }
    }

    private var listHeader: some View {
        HStack(spacing: 6) {
            Text("订阅列表")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.primary)
            Spacer()
            Text(items.isEmpty ? "还没有订阅" : "按到期日排序 · \(items.count) 项")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
        }
    }

    // MARK: 月份切换

    private var monthBar: some View {
        ZStack {
            Text(monthTitle)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundColor(.primary)

            HStack(spacing: 8) {
                navButton("chevron.left") { shiftMonth(-1) }

                Spacer(minLength: 0)

                Button {
                    goToday()
                } label: {
                    Text("今天")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.accent.opacity(0.10)))
                }
                .buttonStyle(.plain)

                navButton("chevron.right") { shiftMonth(1) }
            }
        }
        .padding(.top, 2)
    }

    private func navButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Theme.accent)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var weekdayRow: some View {
        HStack(spacing: 3) {
            ForEach(weekdays, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(symbol == "日" || symbol == "六" ? Theme.danger.opacity(0.8) : Color(UIColor.secondaryLabel))
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var grid: some View {
        VStack(spacing: 2) {
            ForEach(weekRows, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(row, id: \.self) { day in
                        CalendarDayCell(date: day,
                                        inMonth: isInDisplayedMonth(day),
                                        isSelected: calendar.isDate(day, inSameDayAs: selectedDay),
                                        isToday: calendar.isDateInToday(day),
                                        isWeekend: calendar.isDateInWeekend(day),
                                        hasSubscription: hasSubscription(on: day),
                                        label: ChineseCalendar.label(for: day)) {
                            select(day)
                        }
                    }
                }
            }
        }
    }

    /// 按周切行，避免 LazyVGrid 嵌在 List 行里高度塌陷
    private var weekRows: [[Date]] {
        let days = monthDays
        guard !days.isEmpty else { return [] }
        return stride(from: 0, to: days.count, by: 7).map { start in
            Array(days[start..<min(start + 7, days.count)])
        }
    }

    // MARK: 计算

    private var monthTitle: String {
        let comps = calendar.dateComponents([.year, .month], from: monthAnchor)
        return "\(comps.year ?? 0)年 \(comps.month ?? 0)月"
    }

    private var monthDays: [Date] {
        guard let interval = calendar.dateInterval(of: .month, for: monthAnchor) else { return [] }
        let first = calendar.startOfDay(for: interval.start)
        let leading = calendar.component(.weekday, from: first) - 1
        let total = calendar.range(of: .day, in: .month, for: first)?.count ?? 30

        var days: [Date] = []
        if leading > 0 {
            for offset in stride(from: leading, to: 0, by: -1) {
                if let value = calendar.date(byAdding: .day, value: -offset, to: first) {
                    days.append(value)
                }
            }
        }
        for offset in 0..<total {
            if let value = calendar.date(byAdding: .day, value: offset, to: first) {
                days.append(value)
            }
        }
        let remainder = days.count % 7
        if remainder != 0 {
            for offset in 1...(7 - remainder) {
                if let value = calendar.date(byAdding: .day, value: total + offset - 1, to: first) {
                    days.append(value)
                }
            }
        }
        return days
    }

    private func hasSubscription(on day: Date) -> Bool {
        items.contains { calendar.isDate($0.date, inSameDayAs: day) }
    }

    private func isInDisplayedMonth(_ day: Date) -> Bool {
        calendar.compare(day, to: monthAnchor, toGranularity: .month) == .orderedSame
    }

    private func select(_ day: Date) {
        selectedDay = day
        if !isInDisplayedMonth(day) {
            withAnimation(.easeInOut(duration: 0.15)) {
                monthAnchor = CycleMath.firstDayOfMonth(day)
            }
        }
    }

    private func shiftMonth(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: monthAnchor) {
            withAnimation(.easeInOut(duration: 0.15)) {
                monthAnchor = CycleMath.firstDayOfMonth(next)
            }
        }
    }

    private func goToday() {
        let today = Date()
        withAnimation(.easeInOut(duration: 0.15)) {
            monthAnchor = CycleMath.firstDayOfMonth(today)
            selectedDay = CycleMath.startOfDay(today)
        }
    }
}

// MARK: - 日期格

private struct CalendarDayCell: View {

    let date: Date
    let inMonth: Bool
    let isSelected: Bool
    let isToday: Bool
    let isWeekend: Bool
    let hasSubscription: Bool
    let label: DayLabel
    let onTap: () -> Void

    private let calendar = CycleMath.calendar

    private var dayNumber: String {
        String(calendar.component(.day, from: date))
    }

    private var dayColor: Color {
        if isSelected { return .white }
        if isToday { return Theme.accent }
        if !inMonth { return Color(UIColor.tertiaryLabel).opacity(0.55) }
        if isWeekend { return Color(red: 0.90, green: 0.28, blue: 0.36) }
        return .primary
    }

    private var labelColor: Color {
        if isSelected { return Color.white.opacity(0.92) }
        if isToday { return Theme.accent.opacity(0.9) }
        if !inMonth { return Color(UIColor.tertiaryLabel).opacity(0.5) }
        switch label.kind {
        case .festival: return Color(red: 0.82, green: 0.22, blue: 0.24)
        case .term: return Color(red: 0.10, green: 0.46, blue: 0.82)
        case .lunar: return Color(UIColor.secondaryLabel)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 1) {
                Text(dayNumber)
                    .font(.system(size: 18, weight: isSelected || isToday ? .bold : .semibold, design: .rounded))
                    .foregroundColor(dayColor)

                Circle()
                    .fill(hasSubscription ? (isSelected ? Color.white : Theme.danger) : Color.clear)
                    .frame(width: 4.5, height: 4.5)

                Text(label.text)
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundColor(labelColor)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Theme.accent : (isToday ? Theme.accent.opacity(0.10) : Color.clear))
            )
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            if !label.badge.isEmpty {
                Text(label.badge)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(label.badge == "休" ? Theme.danger : Color(UIColor.secondaryLabel))
                    .offset(x: 6, y: 4)
            }
        }
    }
}

import SwiftUI

// MARK: - 汇总卡片

struct SummaryCard: View {

    let items: [Subscription]

    private var groups: [(symbol: String, total: Double, count: Int)] {
        var map: [String: (Double, Int)] = [:]
        for item in items {
            let current = map[item.currencySymbol] ?? (0, 0)
            map[item.currencySymbol] = (current.0 + item.monthlyCost, current.1 + 1)
        }
        return map
            .map { (symbol: $0.key, total: $0.value.0, count: $0.value.1) }
            .sorted { $0.total > $1.total }
    }

    private var nearest: Int? {
        items.map { $0.daysLeft() }.min()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("月均支出")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(groups.first?.symbol ?? "¥")
                            .font(.system(size: 15, weight: .semibold))
                        Text(Money.text(groups.first?.total ?? 0))
                            .font(.system(size: 31, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(.primary)

                    if groups.count > 1 {
                        Text("另有 \(groups.count - 1) 种币种未计入")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 8) {
                    Text("\(items.count) 个订阅")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.accent.opacity(0.12)))

                    if let nearest = nearest {
                        Text(nearest == 0 ? "今天有扣费" : "最近 \(nearest) 天后扣费")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }
}

// MARK: - 空状态

struct EmptyStateCard: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 34, weight: .light))
                .foregroundColor(Theme.accent.opacity(0.6))
            Text("还没有订阅")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.secondary)
            Text("点右下角的 + 记录第一个订阅")
                .font(.system(size: 12.5))
                .foregroundColor(Color(UIColor.tertiaryLabel))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.accent.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }
}

// MARK: - 单条订阅

struct SubscriptionRow: View {

    let item: Subscription
    var onOpen: () -> Void
    var onRenew: () -> Void

    private var days: Int { item.daysLeft() }
    private var urgent: Bool { days <= 3 }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.name)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        Text("\(item.currencySymbol) \(Money.text(item.amount))")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Theme.accent)
                    }

                    HStack(spacing: 5) {
                        Text(item.cycleDescription)
                        Text("·")
                        Text(item.dateText)
                    }
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)

                    if !item.remark.isEmpty {
                        Text(item.remark)
                            .font(.system(size: 12))
                            .foregroundColor(Color(UIColor.tertiaryLabel))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(spacing: 7) {
                daysBadge
                if item.isAutoRenew {
                    autoBadge
                } else {
                    renewButton
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }

    private var badgeColor: Color { urgent ? Theme.danger : Theme.accent }

    private var daysBadge: some View {
        Group {
            if days == 0 {
                Text("今天")
                    .font(.system(size: 13, weight: .bold))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(days)")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                    Text("天")
                        .font(.system(size: 10, weight: .medium))
                }
            }
        }
        .foregroundColor(badgeColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(badgeColor.opacity(0.12))
        )
    }

    private var autoBadge: some View {
        Text("自动续费")
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(Theme.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(Theme.accent.opacity(0.10)))
    }

    private var renewButton: some View {
        Button(action: onRenew) {
            Text("续费")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Theme.accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Theme.accent.opacity(0.45), lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

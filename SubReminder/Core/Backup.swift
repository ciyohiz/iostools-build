import Foundation

/// 与安卓版导出格式一致的备份条目：
/// {"name":"Netflix","amount":99.0,"currencySymbol":"¥","cycle":"每月","customDays":1,"date":"2026-12-01","isAutoRenew":false,"remark":""}
struct BackupItem: Codable {
    var name: String?
    var amount: Double?
    var currencySymbol: String?
    var cycle: String?
    var customDays: Int?
    var date: String?
    var isAutoRenew: Bool?
    var remark: String?
}

enum BackupError: LocalizedError {
    case invalidFormat

    var errorDescription: String? {
        switch self {
        case .invalidFormat: return "备份文件格式不正确"
        }
    }
}

enum Backup {

    static func encode(_ items: [Subscription]) throws -> Data {
        let payload = items.map { item in
            BackupItem(name: item.name,
                       amount: item.amount,
                       currencySymbol: item.currencySymbol,
                       cycle: item.cycle.rawValue,
                       customDays: item.customDays,
                       date: DateFmt.short.string(from: item.date),
                       isAutoRenew: item.isAutoRenew,
                       remark: item.remark)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(payload)
    }

    static func decode(_ data: Data) throws -> [Subscription] {
        guard let payload = try? JSONDecoder().decode([BackupItem].self, from: data) else {
            throw BackupError.invalidFormat
        }
        return payload.map { raw in
            let trimmed = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = trimmed.isEmpty ? "未命名" : trimmed

            var date = Date()
            if let text = raw.date, let parsed = DateFmt.short.date(from: text) {
                date = parsed
            }

            var symbol = raw.currencySymbol?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if symbol.isEmpty { symbol = "¥" }

            return Subscription(name: name,
                                amount: raw.amount ?? 0,
                                currencySymbol: symbol,
                                cycle: BillingCycle.parse(raw.cycle),
                                customDays: max(1, raw.customDays ?? 1),
                                date: date,
                                isAutoRenew: raw.isAutoRenew ?? false,
                                remark: raw.remark ?? "")
        }
    }
}

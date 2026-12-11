import Foundation
import Combine

/// 订阅数据仓库：JSON 落盘在 Application Support，启动与回到前台时自动顺延自动续费项
final class SubscriptionStore: ObservableObject {

    @Published private(set) var items: [Subscription] = []

    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? SubscriptionStore.defaultFileURL()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        load()
    }

    // MARK: 增删改

    func add(_ item: Subscription) {
        items.append(item)
        items = sorted(items)
        persist()
    }

    func update(_ item: Subscription) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
        items = sorted(items)
        persist()
    }

    func delete(_ item: Subscription) {
        items.removeAll { $0.id == item.id }
        persist()
    }

    /// 续费一个周期：从今天起重新计算扣费日
    func renew(_ item: Subscription, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var target = items[index]
        let today = CycleMath.startOfDay(now)
        target.date = CycleMath.advance(today, cycle: target.cycle, interval: target.customDays)
        items[index] = target
        items = sorted(items)
        persist()
    }

    /// 导入合并：同名覆盖，不同名新增
    func merge(_ incoming: [Subscription]) -> (added: Int, updated: Int) {
        var added = 0
        var updated = 0
        for item in incoming {
            if let index = items.firstIndex(where: { $0.name == item.name }) {
                var merged = item
                merged.id = items[index].id
                items[index] = merged
                updated += 1
            } else {
                items.append(item)
                added += 1
            }
        }
        items = sorted(items)
        persist()
        return (added, updated)
    }

    // MARK: 自动续费

    func advanceAutoRenewals(now: Date = Date()) {
        guard !items.isEmpty else { return }
        var changed = false
        var list: [Subscription] = []
        list.reserveCapacity(items.count)

        for var item in items {
            if item.isAutoRenew {
                let next = CycleMath.nextBillingDate(from: item.date,
                                                     cycle: item.cycle,
                                                     interval: item.customDays,
                                                     today: now)
                if next != CycleMath.startOfDay(item.date) {
                    item.date = next
                    changed = true
                }
            }
            list.append(item)
        }

        items = sorted(list)
        if changed { persist() }
    }

    // MARK: 落盘

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([Subscription].self, from: data) else {
            items = []
            return
        }
        items = decoded
        advanceAutoRenewals()
    }

    private func persist() {
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func sorted(_ list: [Subscription]) -> [Subscription] {
        let today = Date()
        return list.sorted { lhs, rhs in
            let left = lhs.daysLeft(today: today)
            let right = rhs.daysLeft(today: today)
            if left != right { return left < right }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func defaultFileURL() -> URL {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        let directory = base.appendingPathComponent("SubReminder", isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        return directory.appendingPathComponent("subscriptions.json")
    }
}

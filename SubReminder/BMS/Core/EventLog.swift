import Foundation
import Combine

struct LogItem: Identifiable {
    let id = UUID()
    let time: Date
    let text: String
}

/// 全局操作日志，所有蓝牙 / OTA 事件都写到这里，方便现场排查。
final class EventLog: ObservableObject {
    @Published private(set) var items: [LogItem] = []

    func add(_ text: String) {
        let item = LogItem(time: Date(), text: text)
        items.append(item)
        if items.count > 600 {
            items.removeFirst(items.count - 600)
        }
        print("[BMS] \(text)")
    }

    func clear() {
        items.removeAll()
    }

    var plainText: String {
        items.map { "\(EventLog.timeString($0.time))  \($0.text)" }.joined(separator: "\n")
    }

    static func timeString(_ date: Date) -> String {
        return formatter.string(from: date)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}

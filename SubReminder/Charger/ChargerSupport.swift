import Foundation
import SwiftUI
import UIKit

// MARK: - 本地配置存储

struct ChargerSavedConfig: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var json: String
    var createdAt: Date
}

enum ChargerConfigStore {
    static let key = "bf_saved_configs"

    static func loadAll() -> [ChargerSavedConfig] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ChargerSavedConfig].self, from: data)) ?? []
    }

    static func saveAll(_ list: [ChargerSavedConfig]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    @discardableResult
    static func save(name: String, json: String) -> ChargerSavedConfig {
        var list = loadAll()
        let item = ChargerSavedConfig(id: UUID(), name: name, json: json, createdAt: Date())
        list.removeAll { $0.name == name }
        list.insert(item, at: 0)
        saveAll(list)
        return item
    }

    static func delete(_ id: UUID) {
        var list = loadAll()
        list.removeAll { $0.id == id }
        saveAll(list)
    }
}

// MARK: - 主题色

enum ChargerTheme {
    static let blue = Color(red: 0.07, green: 0.59, blue: 0.86)
    static let green = Color(red: 0.16, green: 0.68, blue: 0.40)
    static let orange = Color(red: 0.95, green: 0.55, blue: 0.13)
    static let red = Color(red: 0.86, green: 0.24, blue: 0.24)
    static let cardBackground = Color(UIColor.secondarySystemBackground)
}

// MARK: - 格式化

enum ChargerFormat {
    static func decimal(_ value: Double, _ digits: Int = 2) -> String {
        return String(format: "%.\(digits)f", value)
    }

    static func signed(_ value: Double, _ digits: Int = 1) -> String {
        return String(format: "%+.\(digits)f", value)
    }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    static func dateTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }

    static func bytes(_ count: Int) -> String {
        if count < 1024 { return "\(count) B" }
        if count < 1024 * 1024 { return String(format: "%.1f KB", Double(count) / 1024.0) }
        return String(format: "%.2f MB", Double(count) / 1024.0 / 1024.0)
    }
}

// MARK: - 应用版本

enum ChargerAppVersion {
    static var short: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}

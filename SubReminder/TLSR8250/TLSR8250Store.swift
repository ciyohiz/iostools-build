import Foundation
import Combine

struct TLStoredTemplateState: Codable {
    var text: [String: String]
    var flags: [String: Bool]
    var orientation: String?
    var invert: Bool?
}

struct TLSavedScheme: Codable, Identifiable {
    var id: String
    var name: String
    var templateId: String
    var text: [String: String]
    var flags: [String: Bool]
    var orientation: String
    var invert: Bool
}

/// 8250价签 本地持久化：每套模板的编辑状态、已保存方案与全局 180° 翻转开关。
final class TLSR8250Store: ObservableObject {

    @Published var flip180: Bool = false
    @Published var states: [String: TLStoredTemplateState] = [:]
    @Published var schemes: [TLSavedScheme] = []

    private let defaults = UserDefaults.standard

    init() {
        flip180 = defaults.bool(forKey: "tl8250.flip180")
        if let d = defaults.data(forKey: "tl8250.states"),
           let obj = try? JSONDecoder().decode([String: TLStoredTemplateState].self, from: d) {
            states = obj
        }
        if let d = defaults.data(forKey: "tl8250.schemes"),
           let arr = try? JSONDecoder().decode([TLSavedScheme].self, from: d) {
            schemes = arr
        }
    }

    func save() {
        if let d = try? JSONEncoder().encode(states) { defaults.set(d, forKey: "tl8250.states") }
        if let d = try? JSONEncoder().encode(schemes) { defaults.set(d, forKey: "tl8250.schemes") }
        defaults.set(flip180, forKey: "tl8250.flip180")
    }

    func updateState(templateId: String, text: [String: String], flags: [String: Bool], orientation: String, invert: Bool) {
        states[templateId] = TLStoredTemplateState(text: text, flags: flags, orientation: orientation, invert: invert)
        save()
    }

    func addScheme(templateId: String, name: String, text: [String: String], flags: [String: Bool], orientation: String, invert: Bool) {
        let id = "\(Int(Date().timeIntervalSince1970 * 1000))"
        let item = TLSavedScheme(id: id, name: name, templateId: templateId, text: text, flags: flags,
                                 orientation: orientation, invert: invert)
        schemes.insert(item, at: 0)
        save()
    }

    func deleteScheme(id: String) {
        schemes.removeAll { $0.id == id }
        save()
    }
}
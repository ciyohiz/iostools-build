import SwiftUI
import UIKit
import Combine
import UniformTypeIdentifiers

/// 系统分享面板，用于导出备份文件
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 系统文件选择器，用于导入备份 / 轨迹文件
struct DocumentPicker: UIViewControllerRepresentable {
    var contentTypes: [UTType] = [.json, .text, .data]
    var allowsMultipleSelection: Bool = true
    /// 原地打开（false）才能让系统文件面板真正启用多选；true 是复制模式
    var asCopy: Bool = true
    var onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        uiViewController.allowsMultipleSelection = allowsMultipleSelection
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            controller.dismiss(animated: true)
            onPick(urls)
        }
    }
}

/// 直接向最顶层视图控制器 present 文件选择器。
/// 放在 SwiftUI 的 sheet 里当根视图时，系统面板的「打开」按钮点下去不会回调，
/// 用它从顶层 present 可以绕开这个问题。
final class FilePickerHost: NSObject, ObservableObject, UIDocumentPickerDelegate {

    @Published var picked: [URL]?

    func presentFiles(multiple: Bool, asCopy: Bool = false) {
        present(types: [.item], multiple: multiple, asCopy: asCopy)
    }

    func presentFolder() {
        present(types: [.folder], multiple: false, asCopy: false)
    }

    private func present(types: [UTType], multiple: Bool, asCopy: Bool) {
        guard let host = FilePickerHost.topViewController() else { return }

        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: asCopy)
        picker.allowsMultipleSelection = multiple
        picker.delegate = self
        picker.shouldShowFileExtensions = true

        // 顶层已有时，先收掉避免 present 冲突
        if host.presentedViewController != nil {
            host.dismiss(animated: false) {
                FilePickerHost.topViewController()?.present(picker, animated: true)
            }
        } else {
            host.present(picker, animated: true)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        picked = urls
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first
        var controller = window?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}

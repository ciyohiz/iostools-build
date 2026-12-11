import SwiftUI
import UIKit

/// 只在记录仪全屏播放时放开横屏，其它页面（含工具箱自己的页签）一律竖屏
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Orientation.allowLandscape ? .allButUpsideDown : .portrait
    }
}

enum Orientation {
    static var allowLandscape = false

    /// 尽量让系统自己也转（转成功就不需要再旋转画面）
    static func request(_ mask: UIInterfaceOrientationMask) {
        allowLandscape = (mask != .portrait)
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        if #available(iOS 16.0, *) {
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
        }
    }

    static var isLandscapeNow: Bool {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return false }
        return scene.interfaceOrientation.isLandscape
    }
}

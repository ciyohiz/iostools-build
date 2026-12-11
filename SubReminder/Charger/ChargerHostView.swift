import SwiftUI

/// BMS 页第三段「充电器」：把 BFCharge 的设备扫描与控制台嵌进工具箱。
struct ChargerHostView: View {
    var body: some View {
        NavigationView {
            ChargerDeviceListView()
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

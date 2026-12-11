import SwiftUI

/// BMS 页第四段「记录仪」：把 LiteCam（70mai M310 Pro 2K 本地直连）嵌进工具箱。
/// 与「充电器」段一样，只在这一段被选中时才创建连接对象。
struct CamHostView: View {
    @StateObject private var device = DeviceModel()
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("记录仪页面", selection: $tab) {
                Text("实时").tag(0)
                Text("录像").tag(1)
            }
            .pickerStyle(SegmentedPickerStyle())
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 6)

            Group {
                if tab == 0 {
                    LiveView()
                } else {
                    GalleryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environmentObject(device)
    }
}

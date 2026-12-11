import SwiftUI
import CoreBluetooth

/// 第一次进入 BMS 页时才创建 BLECentral，避免 App 一启动就申请蓝牙权限；
/// 创建后挂在 RootView 上，切到别的工具再回来仍保持连接。
struct BMSHostView: View {
    @Binding var central: BLECentral?

    var body: some View {
        Group {
            if let central = central {
                BMSView(central: central)
            } else {
                Color.clear
                    .onAppear {
                        if central == nil {
                            central = BLECentral()
                        }
                    }
            }
        }
    }
}

/// 「iOS 工具箱」里的 BMS 页。
/// 把原 BMSScreen 的「设备 / 屏设置」收进一个页签，避免再套一层底部 TabBar。
struct BMSView: View {
    @ObservedObject var central: BLECentral
    @State private var page = 0
    @State private var autoScanPending = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("BMS 页面", selection: $page) {
                Text("设备").tag(0)
                Text("屏设置").tag(1)
                Text("充电器").tag(2)
                Text("记录仪").tag(3)
            }
            .pickerStyle(SegmentedPickerStyle())
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Group {
                switch page {
                case 0:
                    BMSDeviceView()
                case 1:
                    BMSConfigView(config: central.screenConfig)
                case 2:
                    ChargerHostView()
                default:
                    CamHostView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.page.ignoresSafeArea())
        .environmentObject(central)
        .onAppear {
            autoScanIfNeeded()
        }
        .onChange(of: page) { newPage in
            // 进入充电器 / 记录仪段时停止 BMS 屏幕扫描，避免多个 Central 争抢扫描
            if newPage >= 2 {
                if central.isScanning {
                    central.stopScan()
                }
            } else {
                autoScanIfNeeded()
            }
        }
        .onChange(of: central.state) { state in
            guard state == .poweredOn, autoScanPending else { return }
            autoScanPending = false
            autoScanIfNeeded()
        }
        .onChange(of: central.isScanning) { scanning in
            if scanning {
                autoScanPending = false
            }
        }
        .onDisappear {
            if central.isScanning {
                central.stopScan()
            }
        }
    }

    /// 进入 BMS 页时如果还没连接设备，就自动扫一次。
    /// 首次启动蓝牙可能还没进入 poweredOn，先记下意图，等状态就绪再扫。
    private func autoScanIfNeeded() {
        guard page < 2 else { return }
        guard !central.isConnected, !central.isScanning else { return }
        if central.state == .poweredOn {
            autoScanPending = false
            central.startScan()
        } else {
            autoScanPending = true
        }
    }
}

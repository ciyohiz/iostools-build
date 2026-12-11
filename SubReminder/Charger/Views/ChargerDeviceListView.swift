import SwiftUI
import CoreBluetooth

struct ChargerDeviceListView: View {
    @ObservedObject var ble = ChargerBLEManager.shared
    @State private var showCharger = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Circle()
                        .fill(ble.bluetoothState == .poweredOn ? ChargerTheme.green : ChargerTheme.red)
                        .frame(width: 8, height: 8)
                    Text(bluetoothText)
                        .font(.subheadline)
                    Spacer()
                    if ble.isConnecting {
                        ProgressView()
                    }
                }
                if ble.bluetoothState != .poweredOn {
                    Text("请先在系统设置中开启蓝牙权限")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if !ble.recentDevices.isEmpty {
                Section(header: Text("最近连接")) {
                    ForEach(ble.recentDevices) { device in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.name)
                                .font(.subheadline)
                            HStack(spacing: 8) {
                                if !device.eg1155Id.isEmpty {
                                    Text(device.eg1155Id)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Text(ChargerFormat.dateTime(device.lastConnected))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }

            Section(header:
                HStack {
                    Text("附近设备")
                    Spacer()
                    Text("\(ble.devices.count) 台")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            ) {
                if ble.devices.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ble.isScanning ? "正在扫描…" : "未发现设备")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Text("请确认充电器已通电，名称以 BF_Charger_ 开头")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                ForEach(ble.devices) { device in
                    ChargerDeviceRow(device: device)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            ble.connect(device)
                        }
                }
            }

            Section {
                NavigationLink(destination: ChargerConsoleView()) {
                    Text("进入充电器控制台")
                }
                .disabled(!ble.isConnected)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("充电器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(ble.isScanning ? "停止" : "扫描") {
                    if ble.isScanning {
                        ble.stopScan()
                    } else {
                        ble.startScan()
                    }
                }
            }
        }
        .onDisappear {
            if ble.isScanning {
                ble.stopScan()
            }
        }
        .background(
            NavigationLink(destination: ChargerConsoleView(),
                           isActive: $showCharger) {
                EmptyView()
            }
            .hidden()
        )
        .onChange(of: ble.isConnected) { connected in
            showCharger = connected
        }
        .onAppear {
            if ble.isConnected {
                showCharger = true
            }
        }
        .alert(isPresented: Binding(get: { ble.toast != nil },
                                    set: { if !$0 { ble.toast = nil } })) {
            Alert(title: Text("提示"),
                  message: Text(ble.toast ?? ""),
                  dismissButton: .default(Text("知道了")))
        }
    }

    private var bluetoothText: String {
        switch ble.bluetoothState {
        case .poweredOn: return "蓝牙已就绪"
        case .poweredOff: return "蓝牙未开启"
        case .unauthorized: return "蓝牙未授权"
        case .unsupported: return "此设备不支持蓝牙"
        case .resetting: return "蓝牙正在重置"
        default: return "正在初始化蓝牙…"
        }
    }
}

struct ChargerDeviceRow: View {
    let device: ChargerDiscoveredDevice

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(ChargerTheme.blue.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: "bolt.fill")
                    .foregroundColor(ChargerTheme.blue)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(device.name)
                        .font(.subheadline)
                        .lineLimit(1)
                    if let adv = device.advertisement {
                        Text(adv.deviceTypeText)
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(ChargerTheme.blue.opacity(0.1))
                            .foregroundColor(ChargerTheme.blue)
                            .cornerRadius(4)
                    }
                }
                if let adv = device.advertisement {
                    Text("协议 \(adv.protocolVersion) · 固件 \(adv.firmwareDateText)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text("ID \(adv.eg1155Id.suffix(8))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                } else {
                    Text("广播解析中…")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            VStack(spacing: 2) {
                Image(systemName: signalIcon)
                    .foregroundColor(signalColor)
                Text("\(device.rssi) dBm")
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var signalIcon: String {
        if device.rssi >= -70 { return "wifi" }
        if device.rssi >= -85 { return "wifi" }
        if device.rssi >= -100 { return "wifi" }
        return "wifi.exclamationmark"
    }

    private var signalColor: Color {
        if device.rssi >= -70 { return ChargerTheme.green }
        if device.rssi >= -85 { return ChargerTheme.blue }
        if device.rssi >= -100 { return ChargerTheme.orange }
        return ChargerTheme.red
    }
}

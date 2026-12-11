import SwiftUI

/// 扫描与连接：当前设备 + 附近设备。
/// 嵌在「BMS屏幕」Form 的顶部。
struct BMSDeviceScanSections: View {
    @EnvironmentObject private var central: BLECentral
    @State private var connectingID: UUID?
    @State private var errorText = ""
    @State private var onlyBMS = true
    @State private var autoConnectAttempted = false

    var body: some View {
        Group {
            Section(header: Text("当前设备")) {
                if central.isConnected {
                    connectedRow
                } else {
                    Text("未连接")
                        .foregroundColor(.secondary)
                    Text("屏幕平时负责扫电池，只在上电后的广播窗口里能被手机连；搜不到就给屏断电重上电。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section(header: HStack {
                Text("附近设备（\(filtered.count)）")
                Spacer()
                Button {
                    if central.isScanning {
                        central.stopScan()
                    } else {
                        central.startScan()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: central.isScanning ? "stop.fill" : "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                        Text(central.isScanning ? "停止" : "扫描")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 88, minHeight: 44)
                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(central.isScanning ? "停止扫描" : "扫描附近设备")
            }) {
                Toggle("只看 BMS-OTA", isOn: $onlyBMS)
                    .font(.footnote)
                if filtered.isEmpty {
                    Text(central.isScanning ? "扫描中…" : "还没有发现设备")
                        .foregroundColor(.secondary)
                }
                ForEach(filtered) { device in
                    row(for: device)
                }
            }

            if !errorText.isEmpty {
                Section(header: Text("错误")) {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundColor(.red)
                }
            }
        }
        .onAppear {
            autoConnectFirstIfNeeded()
        }
        .onChange(of: central.devices) { _ in
            autoConnectFirstIfNeeded()
        }
        .onChange(of: central.isScanning) { scanning in
            if scanning {
                autoConnectAttempted = false
            }
        }
    }

    private var filtered: [DiscoveredDevice] {
        let list = onlyBMS ? central.devices.filter { $0.hasSUOTA || $0.name.uppercased().contains("BMS") } : central.devices
        return list.sorted { a, b in
            if a.hasSUOTA != b.hasSUOTA { return a.hasSUOTA }
            return a.rssi > b.rssi
        }
    }

    /// 扫描到第一台设备后自动连上；每次重新扫描只尝试一次。
    private func autoConnectFirstIfNeeded() {
        guard central.isScanning,
              !autoConnectAttempted,
              !central.isConnected,
              connectingID == nil,
              let device = filtered.first else { return }
        autoConnectAttempted = true
        connect(device)
    }

    private var connectedRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                Text(central.connectedName.isEmpty ? "已连接" : central.connectedName)
                    .font(.headline)
            }
            Text("特征数 \(central.characteristicCount) · 单次可写 \(central.writeLimit) 字节")
                .font(.footnote)
                .foregroundColor(.secondary)
            Button("断开连接") {
                central.disconnect()
            }
            .font(.footnote)
        }
    }

    private func row(for device: DiscoveredDevice) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name)
                    if device.hasSUOTA {
                        Text("OTA")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.blue.opacity(0.15))
                            .foregroundColor(.blue)
                            .cornerRadius(3)
                    }
                }
                Text(device.id.uuidString)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text("\(device.rssi) dBm")
                .font(.caption)
                .foregroundColor(.secondary)
            if connectingID == device.id {
                ProgressView()
            } else {
                Button("连接") {
                    connect(device)
                }
                .buttonStyle(BorderlessButtonStyle())
            }
        }
    }

    private func connect(_ device: DiscoveredDevice) {
        errorText = ""
        connectingID = device.id
        central.connect(device) { result in
            connectingID = nil
            if case .failure(let error) = result {
                errorText = error.localizedDescription
            }
        }
    }
}

/// 设备信息 + 固件升级，放在「显示开关」下面。
struct BMSDeviceInfoSections: View {
    @EnvironmentObject private var central: BLECentral
    @StateObject private var deviceInfo = DeviceInfo()

    var body: some View {
        Group {
            if central.isConnected {
                Section(header: Text("设备信息"),
                        footer: Text("版本来自设备标准 DIS 服务（0x180A）。")) {
                    if central.ready {
                        infoRow("固件版本", deviceInfo.firmwareVersion,
                                monospaced: true, emphasized: true)
                        infoRow("型号", deviceInfo.modelNumber)
                        infoRow("制造商", deviceInfo.manufacturer)
                        if deviceInfo.serialNumber != "不支持" {
                            infoRow("序列号", deviceInfo.serialNumber, monospaced: true)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在读取设备信息…")
                                .foregroundColor(.secondary)
                        }
                    }
                }

                OTAView(updater: central.updater)
            }
        }
        .onAppear {
            if central.ready {
                deviceInfo.readAll(using: central)
            }
        }
        .onChange(of: central.ready) { ready in
            if ready {
                deviceInfo.readAll(using: central)
            } else {
                deviceInfo.reset()
            }
        }
        .onChange(of: central.isConnected) { connected in
            if !connected {
                deviceInfo.reset()
            }
        }
    }

    private func infoRow(_ title: String,
                         _ value: String,
                         monospaced: Bool = false,
                         emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced
                      ? Font.system(size: 13, weight: emphasized ? .semibold : .regular, design: .monospaced)
                      : Font.body)
                .foregroundColor(emphasized ? .primary : .secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

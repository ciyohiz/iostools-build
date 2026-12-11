import SwiftUI
import Foundation
import UniformTypeIdentifiers

struct MoInkSettingsView: View {
    @EnvironmentObject var store: MoInkStore
    @State private var hostDraft = ""
    @State private var showImporter = false
    @State private var showFactoryAlert = false

    var body: some View {
        Form {
            Section(header: Text("连接方式"),
                    footer: Text("WiFi 走 HTTP，适合传图、看图库和快速升级；蓝牙不依赖同一网络，适合现场调日历、配网和应急升级。")) {
                Picker("通道", selection: Binding(
                    get: { store.channel },
                    set: { store.setChannel($0) }
                )) {
                    ForEach(MoInkDeviceChannel.allCases) { channel in
                        Text(channel.title).tag(channel)
                    }
                }
                .pickerStyle(SegmentedPickerStyle())

                if store.channel == .wifi {
                    TextField("192.168.4.1", text: $hostDraft)
                        .keyboardType(.URL)
                    Button("保存地址并连接") {
                        store.saveHost(hostDraft)
                    }
                    .disabled(store.busy)
                } else {
                    HStack {
                        Text("蓝牙状态")
                        Spacer()
                        Text(bluetoothStatusText)
                            .foregroundColor(store.ble.isReady ? .green :
                                             (store.ble.lastError == nil ? MoInkTheme.muted : .red))
                            .multilineTextAlignment(.trailing)
                    }

                    HStack {
                        Button(store.ble.isScanning ? "正在扫描…" : "扫描附近设备") {
                            store.ble.startScan()
                        }
                        .disabled(store.ble.isScanning || store.busy)
                        Spacer()
                        if store.ble.isReady {
                            Button("断开") { store.disconnectBLE() }
                                .foregroundColor(.red)
                                .disabled(store.busy)
                        }
                    }

                    ForEach(store.ble.devices) { device in
                        Button {
                            store.connectBLE(device)
                        } label: {
                            HStack {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .foregroundColor(MoInkTheme.accent)
                                Text(device.name)
                                    .foregroundColor(MoInkTheme.ink)
                                Spacer()
                                Text("\(device.rssi) dBm")
                                    .font(.system(size: 12))
                                    .foregroundColor(MoInkTheme.muted)
                            }
                        }
                        .disabled(store.busy)
                    }

                    if store.ble.devices.isEmpty && !store.ble.isScanning && !store.ble.isReady {
                        Text("没有发现 MoInk 设备。确认设备已开机，且没有被别的手机连着。")
                            .font(.system(size: 12))
                            .foregroundColor(MoInkTheme.muted)
                    }
                }
            }

            Section(header: Text("网络"),
                    footer: Text("第一次用设备热点连上后，可以先在这里把家里 WiFi 存进去。")) {
                NavigationLink(destination: MoInkNetworkView().environmentObject(store)) {
                    HStack {
                        Text("WiFi 配网")
                        Spacer()
                        Text(store.net?.statusText ?? "")
                            .font(.system(size: 12))
                            .foregroundColor(MoInkTheme.muted)
                    }
                }
            }

            Section(header: Text("固件升级"),
                    footer: Text("只接受 .bin 固件。升级会重启设备，设置与图库保留；上传中断不要断电。蓝牙通道目前只做控制，固件升级请切到 WiFi（更快、更稳）。")) {
                if store.channel == .ble {
                    Button("切到 WiFi 升级固件") {
                        store.setChannel(.wifi)
                    }
                    .disabled(store.busy)
                } else {
                    Button {
                        showImporter = true
                    } label: {
                        HStack {
                            Text("选择 .bin 固件（WiFi）")
                            Spacer()
                            if store.busy { ProgressView() }
                        }
                    }
                    .disabled(store.busy)
                }
            }

            Section(header: Text("设备操作")) {
                Button("重启设备") { store.reboot() }
                    .disabled(store.busy)
                Button("恢复出厂") { showFactoryAlert = true }
                    .foregroundColor(.red)
                    .disabled(store.busy)
            }

            Section(header: Text("关于")) {
                HStack {
                    Text("App")
                    Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.2")
                        .foregroundColor(MoInkTheme.muted)
                }
                HStack {
                    Text("设备")
                    Spacer()
                    Text(store.info?.versionText ?? "未连接")
                        .foregroundColor(MoInkTheme.muted)
                }
                Text("墨印 MoInk · TrollStore 免签版")
                    .font(.system(size: 12))
                    .foregroundColor(MoInkTheme.muted)
                HStack {
                    Text("蓝牙直连")
                    Spacer()
                    Text(store.ble.isReady ? "已连接" : "已启用")
                        .foregroundColor(MoInkTheme.muted)
                }
            }

            if !store.message.isEmpty {
                Section(header: Text("消息")) {
                    Text(store.message)
                        .foregroundColor(store.lastError == nil ? MoInkTheme.muted : .red)
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            hostDraft = store.host
            if store.channel == .ble && !store.ble.isReady {
                store.ble.startScan()
            }
            if store.channel == .wifi {
                store.refreshNet()
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { store.uploadFirmware(url: url) }
            case .failure(let error):
                store.message = "选择文件失败：\(error.localizedDescription)"
            }
        }
        .alert(isPresented: $showFactoryAlert) {
            Alert(title: Text("恢复出厂？"),
                  message: Text("热点、WiFi、GPIO、日历与图库都会清空，设备会重新启动。"),
                  primaryButton: .destructive(Text("恢复")) { store.factoryReset() },
                  secondaryButton: .cancel())
        }
    }

    private var bluetoothStatusText: String {
        if store.ble.isReady {
            return "已连接 \(store.ble.connectedName ?? "MoInk")"
        }
        if let error = store.ble.lastError {
            return error
        }
        return store.ble.state.text
    }
}


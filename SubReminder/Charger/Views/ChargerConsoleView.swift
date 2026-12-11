import SwiftUI

struct ChargerConsoleView: View {
    @ObservedObject var ble = ChargerBLEManager.shared
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            if ble.isConnected {
                connectionBar
                Picker("", selection: $tab) {
                    Text("实时").tag(0)
                    Text("参数").tag(1)
                    Text("高级").tag(2)
                    Text("固件").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                switch tab {
                case 0:
                    ChargerRealtimeView()
                case 1:
                    ChargerSettingsView()
                case 2:
                    ChargerAdvancedView()
                case 3:
                    ChargerFirmwareView()
                default:
                    EmptyView()
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "bolt.slash")
                        .font(.system(size: 44))
                        .foregroundColor(.secondary)
                    Text("设备未连接")
                        .font(.headline)
                    Text("返回设备页扫描并连接充电器")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(ble.connectedDevice?.name ?? "充电器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if ble.isConnected {
                    Button("断开") {
                        ble.disconnect()
                    }
                }
            }
        }
        .onAppear {
            if ble.isConnected {
                ble.readBasicSettings()
                ble.readAdvancedSettings()
            }
        }
    }

    private var connectionBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(ChargerTheme.green)
                .frame(width: 7, height: 7)
            Text("已连接")
                .font(.caption)
                .foregroundColor(.secondary)
            if let adv = ble.connectedDevice?.advertisement {
                Text(adv.deviceTypeText)
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(ChargerTheme.blue.opacity(0.1))
                    .foregroundColor(ChargerTheme.blue)
                    .cornerRadius(4)
            }
            Spacer()
            if let r = ble.realtime {
                Text("更新 \(ChargerFormat.time(r.updatedAt))")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

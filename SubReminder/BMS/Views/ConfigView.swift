import SwiftUI
import Combine
import UIKit

struct BMSConfigView: View {
    @EnvironmentObject private var central: BLECentral
    @ObservedObject var config: ScreenConfig

    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    var body: some View {
        Form {
                Section(header: Text("连接状态")) {
                    HStack {
                        Text(central.isConnected ? "已连接 \(central.connectedName)" : "未连接，先去「设备」页连上")
                            .font(.footnote)
                            .foregroundColor(central.isConnected ? .primary : .secondary)
                        Spacer()
                        Button("读取") {
                            config.readAll()
                        }
                        .font(.footnote)
                    }
                }

                Section(header: Text("显示开关"),
                        footer: Text("都是 1 字节写入，改完立即生效并存到屏幕 flash（0x3F000），重启后保持。数值 ×2 需 V1.23 及以上固件。")) {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ], spacing: 8) {
                        ForEach(ScreenSwitch.all) { item in
                            HStack(spacing: 4) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    Text(String(format: "0x%04X", item.id))
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                Spacer(minLength: 2)
                                Toggle("", isOn: Binding(
                                    get: { config.values[item.id] ?? false },
                                    set: { config.set(item.id, on: $0) }
                                ))
                                .labelsHidden()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color(UIColor.secondarySystemGroupedBackground))
                            .cornerRadius(8)
                        }
                    }
                }

                Section(header: Text("屏幕与亮度"),
                        footer: Text("0 = 背光全关，255 = 全亮。亮度保存到屏幕 flash，重启后保持；关闭屏幕仅本次生效，重启会自动亮屏。需 V1.22 及以上固件。")) {
                    HStack {
                        Text("屏幕显示")
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { config.screenOn },
                            set: { config.setScreen(on: $0) }
                        ))
                        .labelsHidden()
                        .disabled(!central.isConnected || !config.screenSupported)
                    }

                    HStack(spacing: 10) {
                        Text("屏幕亮度")
                        Slider(value: Binding(
                            get: { Double(config.brightness) },
                            set: { config.previewBrightness(Int($0.rounded())) }
                        ), in: 0...255, step: 1, onEditingChanged: { editing in
                            if !editing { config.commitBrightness() }
                        })
                        .disabled(!central.isConnected || !config.brightnessSupported)
                        Text("\(config.brightness)")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(width: 32, alignment: .trailing)
                    }
                }

                Section(header: Text("屏幕时间"),
                        footer: Text(timeFooter)) {
                    HStack {
                        Text("手机时间")
                        Spacer()
                        Text(Self.clockFormatter.string(from: now))
                            .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    }

                    HStack {
                        Button(config.timeSyncInFlight ? "校时中…" : "同步时间") {
                            config.syncTime()
                        }
                        .disabled(!central.isConnected || !config.timeSupported || config.timeSyncInFlight)
                        Spacer()
                        Text(config.screenTimeText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("只读诊断")) {
                    HStack {
                        Text("FE06 设置记录")
                            .font(.footnote)
                        Spacer()
                        Text(config.recordHex.isEmpty ? "—" : config.recordHex)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("FE07 OTA 诊断")
                            .font(.footnote)
                        Spacer()
                        Text(config.otaDiagHex.isEmpty ? "—" : config.otaDiagHex)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }

                if !config.lastResult.isEmpty {
                    Section {
                        Text(config.lastResult)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("协议参考"),
                        footer: Text("SUOTA 服务 FEF5。App 按特征 UUID 全局查找，服务改了也不影响。")) {
                    ForEach(protocolItems) { item in
                        HStack {
                            Text(item.name)
                                .font(.caption)
                            Spacer()
                            Text(item.uuid)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .listStyle(GroupedListStyle())
            .onAppear {
                if central.isConnected && !config.synced {
                    config.readAll()
                }
            }
            .onReceive(ticker) { now = $0 }
    }

    private var timeFooter: String {
        if central.isConnected && !config.timeSupported {
            return "当前屏幕固件不支持校时，请先升级到 V1.21 及以上。"
        }
        return "屏幕顶部显示 HH:MM，时间来自手机。屏幕本身没有 RTC，每次连接 App 会自动按手机时间校时；时间不保存，断电后需重新连一次。"
    }

    private var protocolItems: [ProtocolItem] {
        let profile = SUOTAProfile()
        return [
            ProtocolItem(name: "MEM_DEV", uuid: profile.memDevUUID.uuidString),
            ProtocolItem(name: "GPIO_MAP", uuid: profile.gpioMapUUID.uuidString),
            ProtocolItem(name: "PATCH_LEN", uuid: profile.patchLenUUID.uuidString),
            ProtocolItem(name: "PATCH_DATA", uuid: profile.patchDataUUID.uuidString),
            ProtocolItem(name: "STATUS", uuid: profile.statusUUID.uuidString),
            ProtocolItem(name: "FE0B 校时", uuid: "0000FE0B-0000-1000-8000-00805F9B34FB"),
            ProtocolItem(name: "FE0C 屏幕电源", uuid: "0000FE0C-0000-1000-8000-00805F9B34FB"),
            ProtocolItem(name: "FE0D 亮度", uuid: "0000FE0D-0000-1000-8000-00805F9B34FB"),
            ProtocolItem(name: "FE0E 数值×2", uuid: "0000FE0E-0000-1000-8000-00805F9B34FB")
        ]
    }
}

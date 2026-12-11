import SwiftUI

struct ChargerSettingsView: View {
    @ObservedObject var ble = ChargerBLEManager.shared

    @State private var workMode = 0
    @State private var voltageText = ""
    @State private var currentText = ""
    @State private var balanceVoltageText = ""
    @State private var balanceCurrentText = ""
    @State private var equalizationEnabled = false
    @State private var forceActivation = false
    @State private var localAlert: String?

    var body: some View {
        Form {
            Section(header: Text("设备信息")) {
                if let adv = ble.connectedDevice?.advertisement {
                    row("设备 ID", adv.eg1155Id)
                    row("设备类型", adv.deviceTypeText)
                    row("协议版本", adv.protocolVersion)
                    row("固件版本", adv.firmwareVersion)
                } else {
                    Text("广播信息不可用")
                        .foregroundColor(.secondary)
                }
            }

            Section(header: Text("电池与输出"),
                    footer: Text("写入前会校验目标功率不超过设备允许的最大功率。")) {
                Picker("工作模式", selection: $workMode) {
                    Text("锂电模式").tag(0)
                    Text("铅酸模式").tag(1)
                }
                HStack {
                    Text("目标电压")
                    Spacer()
                    TextField("V", text: $voltageText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 100)
                    Text("V").foregroundColor(.secondary)
                }
                HStack {
                    Text("目标电流")
                    Spacer()
                    TextField("A", text: $currentText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 100)
                    Text("A").foregroundColor(.secondary)
                }
            }

            if let info = ble.basicSettings {
                Section(header: Text("设备允许上限")) {
                    row("最大电压", String(format: "%.2f V", info.maxVoltage))
                    row("最大电流", String(format: "%.2f A", info.maxCurrent))
                    row("最大功率", String(format: "%.0f W", info.maxPower))
                    row("电压校准值", "\(info.voltageCalib)")
                    HStack {
                        Text("CRC 校验")
                        Spacer()
                        Text(info.crcValid ? "正常" : "异常")
                            .foregroundColor(info.crcValid ? ChargerTheme.green : ChargerTheme.red)
                    }
                }
            }

            Section(header: Text("均衡与激活")) {
                Toggle("均衡功能", isOn: $equalizationEnabled)
                HStack {
                    Text("均衡电压")
                    Spacer()
                    TextField("V", text: $balanceVoltageText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 100)
                    Text("V").foregroundColor(.secondary)
                }
                HStack {
                    Text("均衡电流")
                    Spacer()
                    TextField("A", text: $balanceCurrentText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 100)
                    Text("A").foregroundColor(.secondary)
                }
                Toggle("三次强制激活", isOn: $forceActivation)
            }

            Section {
                Button {
                    ble.readBasicSettings()
                    fillFromSettings()
                } label: {
                    Label("从设备读取", systemImage: "arrow.down.circle")
                }
                Button {
                    writeSettings()
                } label: {
                    Label("写入设备（FF22）", systemImage: "arrow.up.circle")
                }
                .disabled(!ble.isConnected)
            }

            Section(header: Text("实时数据"), footer: Text("写入成功后设备会重新推送实时参数。")) {
                if let r = ble.realtime {
                    row("状态", r.workStatus)
                    row("实时电压", String(format: "%.2f V", r.realtimeVoltage))
                    row("实时电流", String(format: "%.2f A", r.realtimeCurrent))
                    row("输出功率", String(format: "%.0f W", r.power))
                } else {
                    Text("暂无实时数据")
                        .foregroundColor(.secondary)
                }
            }
        }
        .onAppear {
            if ble.basicSettings == nil {
                ble.readBasicSettings()
            }
            fillFromSettings()
        }
        .onReceive(ble.$basicSettings) { info in
            guard info != nil else { return }
            fillFromSettings()
        }
        .alert(isPresented: Binding(get: { localAlert != nil },
                                    set: { if !$0 { localAlert = nil } })) {
            Alert(title: Text("提示"),
                  message: Text(localAlert ?? ""),
                  dismissButton: .default(Text("知道了")))
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .font(.system(.body, design: .monospaced))
        }
    }

    private func fillFromSettings() {
        guard let info = ble.basicSettings else { return }
        voltageText = String(format: "%.2f", info.targetVoltage)
        currentText = String(format: "%.2f", info.targetCurrent)
        balanceVoltageText = String(format: "%.2f", info.equalizationVoltage)
        balanceCurrentText = String(format: "%.2f", info.equalizationCurrent)
        equalizationEnabled = info.isEqualizationOn
        forceActivation = info.isForceActivationOn
    }

    private func writeSettings() {
        guard ble.isConnected else {
            localAlert = "设备未连接"
            return
        }
        let voltage = Double(voltageText) ?? 0
        let current = Double(currentText) ?? 0
        guard voltage > 0, current > 0 else {
            localAlert = "请输入有效的电压和电流"
            return
        }
        if let info = ble.basicSettings, info.maxPower > 0, voltage * current > info.maxPower {
            localAlert = String(format: "目标功率 %.0f W 超过设备允许的 %.0f W", voltage * current, info.maxPower)
            return
        }
        let setting = ChargerNormalSetting(voltage: voltage,
                                    current: current,
                                    equalizationMode: equalizationEnabled,
                                    forceActivation: forceActivation,
                                    balancedVoltage: Double(balanceVoltageText) ?? 0,
                                    balancedCurrent: Double(balanceCurrentText) ?? 0,
                                    stage: 1,
                                    batteryType: workMode == 0 ? 1 : 0)
        ble.writeNormalSetting(setting)
    }
}

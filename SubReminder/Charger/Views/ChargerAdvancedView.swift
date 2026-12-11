import SwiftUI

struct ChargerAdvancedView: View {
    @ObservedObject var ble = ChargerBLEManager.shared

    @State private var fanSpeed: Double = 100
    @State private var timerEnabled = false
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var constantPowerEnabled = false
    @State private var constantPowerValueText = "0"
    @State private var constantPowerCurrentText = "0"
    @State private var maxVoltageText = "0"
    @State private var localAlert: String?
    @State private var calibrationMessage = ""
    @State private var calibrationBusy = false

    private var protocolVersion: String {
        return ble.connectedDevice?.advertisement?.protocolVersion ?? "1.0"
    }

    var body: some View {
        Form {
            Section(header: Text("风扇"),
                    footer: Text("协议中风扇值为 100 - 百分比，App 已自动换算。")) {
                HStack {
                    Text("转速")
                    Slider(value: $fanSpeed, in: 0...100, step: 1)
                    Text("\(Int(fanSpeed))%")
                        .frame(width: 44, alignment: .trailing)
                        .monospacedDigit()
                }
            }

            Section(header: Text("定时充电")) {
                Toggle("开启定时充电", isOn: $timerEnabled)
                DatePicker("开始时间", selection: $startDate, displayedComponents: .hourAndMinute)
                DatePicker("结束时间", selection: $endDate, displayedComponents: .hourAndMinute)
            }

            Section(header: Text("恒功率"),
                    footer: Text("协议 1.0 不支持恒功率，设备端会自动忽略。")) {
                Toggle("开启恒功率", isOn: $constantPowerEnabled)
                HStack {
                    Text("功率")
                    Spacer()
                    TextField("W", text: $constantPowerValueText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    Text("W").foregroundColor(.secondary)
                }
                HStack {
                    Text("限制电流")
                    Spacer()
                    TextField("A", text: $constantPowerCurrentText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    Text("A").foregroundColor(.secondary)
                }
            }

            if protocolVersion != "1.0" {
                Section(header: Text("最大电压"),
                        footer: Text("仅协议 1.1 及以上的 23 字节格式支持。")) {
                    HStack {
                        Text("最大电压")
                        Spacer()
                        TextField("V", text: $maxVoltageText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                        Text("V").foregroundColor(.secondary)
                    }
                }
            }

            Section {
                Button {
                    ble.readAdvancedSettings()
                } label: {
                    Label("从设备读取（FF14）", systemImage: "arrow.down.circle")
                }
                Button {
                    writeAdvanced()
                } label: {
                    Label("写入设备（FF14）", systemImage: "arrow.up.circle")
                }
                .disabled(!ble.isConnected)
            }

            Section(header: Text("电压校准"),
                    footer: Text("请使用小电流（约 3A）操作，避免大电流极化损伤。")) {
                HStack {
                    Text("当前校准值")
                    Spacer()
                    if let v = ble.calibrationValue {
                        Text("\(v)").font(.system(.body, design: .monospaced))
                    } else {
                        Text("--").foregroundColor(.secondary)
                    }
                }
                HStack(spacing: 12) {
                    Button {
                        calibrate(increase: true)
                    } label: {
                        Label("增加", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(calibrationBusy || !ble.isConnected)

                    Button {
                        calibrate(increase: false)
                    } label: {
                        Label("减小", systemImage: "minus.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(calibrationBusy || !ble.isConnected)
                }
                if !calibrationMessage.isEmpty {
                    Text(calibrationMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section(header: Text("设备锁"),
                    footer: Text("锁定后设备将停止输出，需解锁或联系厂家处理。")) {
                HStack {
                    Text("当前状态")
                    Spacer()
                    Text(ble.deviceLocked ? "已锁定" : "未锁定")
                        .foregroundColor(ble.deviceLocked ? ChargerTheme.red : ChargerTheme.green)
                }
                HStack(spacing: 12) {
                    Button {
                        ble.setDeviceLock(true)
                    } label: {
                        Label("锁定设备", systemImage: "lock.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!ble.isConnected)

                    Button {
                        ble.setDeviceLock(false)
                    } label: {
                        Label("解锁设备", systemImage: "lock.open.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!ble.isConnected)
                }
            }

            Section(header: Text("完整曲线配置"),
                    footer: Text("FF04 / FF40 的 234 字节完整配置，以 JSON 编辑并写入。")) {
                NavigationLink(destination: ChargerConfigEditorView()) {
                    Label("曲线配置编辑器", systemImage: "slider.horizontal.3")
                }
            }
        }
        .onAppear {
            if ble.advancedSettings == nil {
                ble.readAdvancedSettings()
            }
            fillFromAdvanced()
        }
        .onReceive(ble.$advancedSettings) { info in
            guard info != nil else { return }
            fillFromAdvanced()
        }
        .alert(isPresented: Binding(get: { localAlert != nil },
                                    set: { if !$0 { localAlert = nil } })) {
            Alert(title: Text("提示"),
                  message: Text(localAlert ?? ""),
                  dismissButton: .default(Text("知道了")))
        }
    }

    private func fillFromAdvanced() {
        guard let a = ble.advancedSettings else { return }
        fanSpeed = Double(a.fanSpeedPercentage)
        timerEnabled = a.timerEnabled
        if a.startTimestamp > 0 {
            startDate = Date(timeIntervalSince1970: TimeInterval(a.startTimestamp))
        }
        if a.stopTimestamp > 0 {
            endDate = Date(timeIntervalSince1970: TimeInterval(a.stopTimestamp))
        }
        constantPowerEnabled = a.constantPowerEnabled
        constantPowerValueText = "\(a.constantPowerValue)"
        constantPowerCurrentText = String(format: "%.2f", a.constantPowerCurrent)
        if let mv = a.maxVoltage {
            maxVoltageText = String(format: "%.2f", mv)
        }
    }

    private func writeAdvanced() {
        guard ble.isConnected else {
            localAlert = "设备未连接"
            return
        }
        let settings = ChargerAdvancedSettings(fanSpeedPercentage: Int(fanSpeed),
                                        timerEnabled: timerEnabled,
                                        timestamp: nowTimestamp(),
                                        startTimestamp: timestamp(from: startDate),
                                        stopTimestamp: timestamp(from: endDate),
                                        constantPowerEnabled: constantPowerEnabled,
                                        constantPowerValue: UInt16(max(0, min(65535, Int(constantPowerValueText) ?? 0))),
                                        constantPowerCurrent: Double(constantPowerCurrentText) ?? 0,
                                        maxVoltage: protocolVersion == "1.0" ? nil : (Double(maxVoltageText) ?? 0))
        ble.writeAdvanced(settings, protocolVersion: protocolVersion)
    }

    private func calibrate(increase: Bool) {
        calibrationBusy = true
        calibrationMessage = "等待设备响应…"
        ble.calibrate(increase: increase) { resp in
            DispatchQueue.main.async {
                calibrationBusy = false
                if resp.status == .timeout {
                    calibrationMessage = "设备未响应（超时）"
                } else {
                    calibrationMessage = "\(resp.status.text)，当前校准值 \(resp.currentValue)"
                }
            }
        }
    }

    private func nowTimestamp() -> UInt32 {
        return UInt32(max(0, Date().timeIntervalSince1970))
    }

    private func timestamp(from date: Date) -> UInt32 {
        var comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        comps.second = 0
        let d = Calendar.current.date(from: comps) ?? date
        return UInt32(max(0, d.timeIntervalSince1970))
    }
}

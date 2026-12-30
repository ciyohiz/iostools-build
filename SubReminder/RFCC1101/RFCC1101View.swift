import SwiftUI

struct RFCC1101View: View {
    @StateObject private var ble = RFBLEClient()

    private let bandNames = ["315", "433", "390", "418", "430", "310", "330"]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                connectionCard
                if ble.isConnected {
                    bandCard
                    receiveCard
                    saveCard
                    countsCard
                    logCard
                } else {
                    scanCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(Theme.page.ignoresSafeArea())
        .alert("BLE 提示",
               isPresented: Binding(get: { ble.notice != nil },
                                   set: { if !$0 { ble.notice = nil } })) {
            Button("知道了", role: .cancel) { ble.notice = nil }
        } message: {
            Text(ble.notice ?? "")
        }
    }

    // MARK: - 连接

    private var connectionCard: some View {
        card {
            HStack(spacing: 12) {
                Image(systemName: ble.isConnected ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(ble.isConnected ? Theme.accent : .secondary)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(Theme.accent.opacity(0.10)))

                VStack(alignment: .leading, spacing: 3) {
                    Text("RF·C3_CC1101")
                        .font(.system(size: 16, weight: .bold))
                    Text(connectionSubtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer()

                if ble.isConnected {
                    Button("断开") { ble.disconnect() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            if ble.isConnected {
                HStack(spacing: 8) {
                    Button {
                        Task { await ble.refresh() }
                    } label: {
                        Label("刷新状态", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if let version = ble.stringValue("version") {
                        Text("v\(version)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(.top, 10)
            }
        }
    }

    private var connectionSubtitle: String {
        if let name = ble.connectedName, ble.isConnected {
            return "\(name) · \(ble.connectionState.text)"
        }
        return ble.connectionState.text
    }

    private var scanCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("附近设备")
                        .font(.system(size: 14, weight: .bold))
                    Spacer()
                    if ble.connectionState == .scanning {
                        ProgressView().controlSize(.small)
                    }
                }

                if ble.devices.isEmpty {
                    Text(ble.connectionState == .scanning
                         ? "正在按 RF BLE 服务 UUID 过滤扫描，请确认设备已上电。"
                         : "点击扫描后连接 RF-C3 设备。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(ble.devices) { device in
                        Button {
                            ble.connect(device)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.primary)
                                    Text(device.id.uuidString)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text("\(device.rssi) dBm")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        Divider().opacity(0.4)
                    }
                }

                Button {
                    if ble.connectionState == .scanning {
                        ble.stopScan()
                    } else {
                        ble.startScan()
                    }
                } label: {
                    Label(ble.connectionState == .scanning ? "停止扫描" : "扫描设备",
                          systemImage: "dot.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            }
        }
    }

    // MARK: - 频段

    private var bandCard: some View {
        let mask = ble.listenMask
        let selected = (0..<bandNames.count).filter { mask & (1 << $0) != 0 }.count
        return card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("监听频段")
                        .font(.system(size: 14, weight: .bold))
                    Spacer()
                    Text(selected <= 1 ? "单选锁定" : "多选轮询 · \(selected)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.accent)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(0..<bandNames.count, id: \.self) { i in
                        Toggle(isOn: bandBinding(i)) {
                            Text("\(bandNames[i]) MHz")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .toggleStyle(.switch)
                        .tint(Theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.accent.opacity(0.055)))
                    }
                }

                Text("至少保留一个频段；只勾选一个时设备锁定该频点，勾选多个时按固件时序轮询。")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
    }

    private func bandBinding(_ index: Int) -> Binding<Bool> {
        Binding {
            ble.listenMask & (1 << index) != 0
        } set: { enabled in
            var mask = ble.listenMask
            if enabled {
                mask |= (1 << index)
            } else {
                mask &= ~(1 << index)
            }
            Task { await ble.setBandMask(mask) }
        }
    }

    // MARK: - 接收状态

    private var receiveCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(
                    get: { ble.listening },
                    set: { on in Task { await ble.setListening(on) } }
                )) {
                    Text("开启接收监听")
                        .font(.system(size: 14, weight: .bold))
                }
                .tint(Theme.accent)

                HStack(spacing: 10) {
                    statPill(title: "当前频点", value: currentBandText)
                    statPill(title: "边沿/s", value: "\(ble.intValue("edgeRate") ?? 0)")
                    statPill(title: "载波", value: (ble.boolValue("carrierSense") ?? false) ? "有" : "无")
                }

                if let heap = ble.intValue("heap") {
                    Text("空闲堆 \(heap / 1024) KB · 运行 \(formatUptime(ble.intValue("uptimeMs") ?? 0))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var currentBandText: String {
        if let name = ble.stringValue("rxBandName"), let khz = ble.intValue("rxFreqKhz"), khz > 0 {
            return "\(name) MHz"
        }
        return ble.listening ? "切换中" : "停止"
    }

    // MARK: - 入库配置

    private var saveCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("自动入库")
                    .font(.system(size: 14, weight: .bold))

                Toggle("解码后自动保存到临时库", isOn: Binding(
                    get: { ble.autoSave },
                    set: { on in Task { await ble.setAutoSave(on) } }
                ))
                .tint(Theme.accent)
                .font(.system(size: 13))

                HStack(spacing: 18) {
                    Toggle("24 bit", isOn: bitBinding(1))
                    Toggle("32 bit", isOn: bitBinding(2))
                }
                .tint(Theme.accent)
                .font(.system(size: 13))

                Stepper(value: Binding(
                    get: { ble.repeatCount },
                    set: { n in Task { await ble.setRepeatCount(n) } }
                ), in: 1...10) {
                    Text("重复判定次数：\(ble.repeatCount)")
                        .font(.system(size: 13))
                }
                .tint(Theme.accent)
            }
        }
    }

    private func bitBinding(_ bit: Int) -> Binding<Bool> {
        Binding {
            ble.bitMask & bit != 0
        } set: { enabled in
            var mask = ble.bitMask
            if enabled { mask |= bit } else { mask &= ~bit }
            Task { await ble.setBitMask(mask) }
        }
    }

    // MARK: - 计数与日志

    private var countsCard: some View {
        let counts = ble.status?["counts"] as? [String: Any]
        return card {
            HStack(spacing: 10) {
                countBox(title: "主库", value: int(in: counts, key: "main"))
                countBox(title: "临时库", value: int(in: counts, key: "temp"))
                countBox(title: "组库", value: int(in: counts, key: "group"))
            }
        }
    }

    private func logCard: some View {
        card {
            VStack(alignment: .leading, spacing: 8) {
                Text("BLE 日志")
                    .font(.system(size: 13, weight: .bold))
                if ble.logLines.isEmpty {
                    Text("暂无通信记录")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                } else {
                    ForEach(Array(ble.logLines.suffix(8).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func int(in dict: [String: Any]?, key: String) -> Int {
        if let v = dict?[key] as? Int { return v }
        if let n = dict?[key] as? NSNumber { return n.intValue }
        return 0
    }

    private func formatUptime(_ ms: Int) -> String {
        let s = max(0, ms / 1000)
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    private func statPill(title: String, value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
            Text(title)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.07)))
    }

    private func countBox(title: String, value: Int) -> some View {
        VStack(spacing: 4) {
            Text("\(value)")
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.07)))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(UIColor.secondarySystemBackground).opacity(0.82))
        )
    }
}

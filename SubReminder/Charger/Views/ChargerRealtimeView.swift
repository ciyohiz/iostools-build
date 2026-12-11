import SwiftUI

struct ChargerRealtimeView: View {
    @ObservedObject var ble = ChargerBLEManager.shared

    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                deviceCard
                if let info = ble.realtime {
                    statusCard(info)
                    LazyVGrid(columns: columns, spacing: 10) {
                        ChargerInfoCard(title: "实时电压", value: ChargerFormat.decimal(info.realtimeVoltage), unit: "V", color: ChargerTheme.blue)
                        ChargerInfoCard(title: "实时电流", value: ChargerFormat.decimal(info.realtimeCurrent), unit: "A", color: ChargerTheme.blue)
                        ChargerInfoCard(title: "输出功率", value: ChargerFormat.decimal(info.power, 0), unit: "W", color: ChargerTheme.green)
                        ChargerInfoCard(title: "母线电压", value: ChargerFormat.decimal(info.busVoltage), unit: "V", color: .primary)
                        ChargerInfoCard(title: "满充电压", value: ChargerFormat.decimal(info.fullVoltage), unit: "V", color: .primary)
                        ChargerInfoCard(title: "最大电流", value: ChargerFormat.decimal(info.maxCurrent), unit: "A", color: .primary)
                        ChargerInfoCard(title: "机箱温度", value: ChargerFormat.decimal(info.chassisTemp, 1), unit: "℃", color: tempColor(info.chassisTemp))
                        ChargerInfoCard(title: "散热器温度", value: ChargerFormat.decimal(info.heatsinkTemp, 1), unit: "℃", color: tempColor(info.heatsinkTemp))
                        ChargerInfoCard(title: "累计容量", value: ChargerFormat.decimal(info.totalCapacity, 2), unit: "kWh", color: .primary)
                        ChargerInfoCard(title: "电量等级", value: "Lv\(info.batteryLevel)", unit: "", color: ChargerTheme.orange)
                    }
                    faultCard(info)
                } else {
                    waitingCard
                }

                Button {
                    ble.readBasicSettings()
                    ble.readAdvancedSettings()
                } label: {
                    Label("读取设置", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let adv = ble.connectedDevice?.advertisement {
                HStack {
                    Text("设备信息")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Spacer()
                    Text(adv.crcValid ? "广播 CRC 正常" : "广播 CRC 异常")
                        .font(.caption2)
                        .foregroundColor(adv.crcValid ? ChargerTheme.green : ChargerTheme.red)
                }
                infoRow("设备 ID", adv.eg1155Id)
                infoRow("设备类型", adv.deviceTypeText)
                infoRow("协议版本", adv.protocolVersion)
                infoRow("固件版本", "\(adv.firmwareVersion) · \(adv.firmwareDateText)")
                if let lock = adv.lockStatus {
                    infoRow("广播锁定状态", lock == 161 ? "已锁定" : "未锁定")
                }
            } else {
                Text("等待广播信息…")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(ChargerTheme.cardBackground)
        .cornerRadius(12)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .monospaced))
        }
    }

    private func statusCard(_ info: ChargerRealtimeInfo) -> some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.workStatus)
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundColor(info.statusCode == 1 ? ChargerTheme.green : .primary)
                    Text("\(info.batteryTypeName) · 阶段 \(info.chargeSegments)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(info.currentChargePercent)%")
                        .font(.title)
                        .fontWeight(.bold)
                        .foregroundColor(ChargerTheme.blue)
                    Text("当前电量")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            ProgressView(value: Double(info.currentChargePercent), total: 100)
                .tint(ChargerTheme.blue)
            HStack {
                Text(info.isLocked ? "设备已锁定" : "设备未锁定")
                    .font(.caption2)
                    .foregroundColor(info.isLocked ? ChargerTheme.red : .secondary)
                Spacer()
                Text(info.crcValid ? "数据 CRC 正常" : "数据 CRC 异常")
                    .font(.caption2)
                    .foregroundColor(info.crcValid ? ChargerTheme.green : ChargerTheme.red)
            }
        }
        .padding(14)
        .background(ChargerTheme.cardBackground)
        .cornerRadius(12)
    }

    private func faultCard(_ info: ChargerRealtimeInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: info.faultBits == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(info.faultBits == 0 ? ChargerTheme.green : ChargerTheme.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("告警信息")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(info.faultText)
                    .font(.subheadline)
            }
            Spacer()
        }
        .padding(12)
        .background((info.faultBits == 0 ? ChargerTheme.green : ChargerTheme.red).opacity(0.08))
        .cornerRadius(10)
    }

    private var waitingCard: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("等待实时数据…")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Text("设备需支持 FF01 / FF11 实时参数特征")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(ChargerTheme.cardBackground)
        .cornerRadius(12)
    }

    private func tempColor(_ value: Double) -> Color {
        if value >= 70 { return ChargerTheme.red }
        if value >= 55 { return ChargerTheme.orange }
        return .primary
    }
}

struct ChargerInfoCard: View {
    let title: String
    let value: String
    let unit: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundColor(color)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(ChargerTheme.cardBackground)
        .cornerRadius(10)
    }
}

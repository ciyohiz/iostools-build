import SwiftUI
import UIKit

/// 墨屏时钟页：蓝牙连接 ESP32-C3 墨水屏，把手机时间写进去
struct EinkClockView: View {

    @ObservedObject var ble: EinkBLEManager

    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                statusCard
                clockCard
                actionCard
                helpCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 96)
        }
        .onAppear { ble.start() }
        .onDisappear { ble.stop() }
        .onReceive(ticker) { now = $0 }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("墨屏时钟")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(stateText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 0)

            if ble.isBusy {
                ProgressView()
                    .scaleEffect(0.8)
            }

            Button {
                ble.syncNow()
            } label: {
                Text("校时")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.accent.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 状态卡

    private var statusCard: some View {
        HStack(spacing: 13) {
            Image(systemName: stateIcon)
                .font(.system(size: 24))
                .foregroundColor(stateColor)
                .frame(width: 44, height: 44)
                .background(Circle().fill(stateColor.opacity(0.12)))

            VStack(alignment: .leading, spacing: 3) {
                Text(stateTitle)
                    .font(.system(size: 15, weight: .semibold))
                Text(stateDetail)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(3)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
    }

    // MARK: 时钟卡

    private var clockCard: some View {
        VStack(spacing: 6) {
            Text(clockText)
                .font(.system(size: 52, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.primary)

            Text(dateText)
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            Text("这是要写给屏幕的时间")
                .font(.system(size: 10.5))
                .foregroundColor(Color(UIColor.tertiaryLabel))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
        )
    }

    // MARK: 操作

    private var actionCard: some View {
        VStack(spacing: 10) {
            Button {
                ble.syncNow()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                    Text(ble.isConnected ? "立即校时" : "连接并校时")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Theme.accent)
                )
            }
            .buttonStyle(.plain)
            .disabled(ble.isBusy)

            Button {
                ble.start()
            } label: {
                Text("重新搜索设备")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Theme.accent.opacity(0.10))
                    )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 说明

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("怎么用")
                .font(.system(size: 13, weight: .semibold))
            tip("1", "给墨水屏断电再上电，进入「蓝牙校时窗口」——屏幕显示 --:-- 时就是在等手机，窗口 3 分钟。")
            tip("2", "保持这个页面打开，App 会自动连上并写入时间，屏幕随即刷成当前时间。")
            tip("3", "如果 WiFi 通了，设备会优先用 NTP；只有 WiFi 取不到时间时才开蓝牙窗口。")
            tip("4", "写完后设备自动回到每分钟刷新的省电节奏，蓝牙关闭。")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
    }

    private func tip(_ index: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(index)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(Theme.accent)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Theme.accent.opacity(0.14)))
            Text(text)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 文案

    private var stateText: String {
        switch ble.link {
        case .bluetoothOff: return "蓝牙未开启"
        case .unauthorized: return "没有蓝牙权限"
        case .idle: return "未连接"
        case .scanning: return "正在搜索 EPD-CLOCK"
        case .connecting(let name): return "正在连接 \(name)"
        case .connected(let name): return "已连接 \(name)"
        case .synced(let name, let date): return "已校时 · \(name) · \(timeText(date))"
        case .failed(let message): return message
        }
    }

    private var stateTitle: String {
        switch ble.link {
        case .bluetoothOff: return "请打开蓝牙"
        case .unauthorized: return "需要蓝牙权限"
        case .idle: return "等待连接"
        case .scanning: return "正在找设备…"
        case .connecting: return "正在连接…"
        case .connected: return "已连接，正在写入时间…"
        case .synced: return "校时成功"
        case .failed: return "没成功"
        }
    }

    private var stateDetail: String {
        switch ble.link {
        case .bluetoothOff:
            return "在系统的控制中心或设置里打开蓝牙，然后回到这个页面。"
        case .unauthorized:
            return "到「设置 → IOS工具箱」里允许使用蓝牙，再重新打开这个页面。"
        case .idle:
            return "点下方按钮搜索墨水屏；设备冷启动时才会开蓝牙窗口。"
        case .scanning:
            return "请确认屏幕在 --:-- 状态、离手机 3 米以内。"
        case .connecting(let name):
            return "正在和 \(name) 建立连接。"
        case .connected:
            return "连接建立，正在把时间特征写进设备。"
        case .synced(_, let date):
            return "已写入 \(timeText(date))，屏幕几秒内会刷新。"
        case .failed(let message):
            return message
        }
    }

    private var stateIcon: String {
        switch ble.link {
        case .bluetoothOff: return "bolt.horizontal.circle"
        case .unauthorized: return "hand.raised.slash"
        case .idle: return "wave.3.right.circle"
        case .scanning: return "dot.radiowaves.left.and.right"
        case .connecting: return "link.circle"
        case .connected: return "link.circle.fill"
        case .synced: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var stateColor: Color {
        switch ble.link {
        case .synced: return Color(red: 0.18, green: 0.62, blue: 0.35)
        case .failed, .bluetoothOff, .unauthorized: return Theme.danger
        default: return Theme.accent
        }
    }

    private var clockText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: now)
    }

    private var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月 d 日 EEEE"
        return formatter.string(from: now)
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}

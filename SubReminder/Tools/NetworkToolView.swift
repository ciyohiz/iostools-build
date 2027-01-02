import SwiftUI
import UIKit

struct NetworkToolView: View {

    private enum Mode: String, CaseIterable, Identifiable {
        case ping
        case scan

        var id: String { rawValue }

        var title: String {
            switch self {
            case .ping: return "Ping"
            case .scan: return "局域网扫描"
            }
        }
    }

    @StateObject private var pinger = PingEngine()
    @StateObject private var scanner = LanScanner()
    @State private var mode: Mode = .ping
    @State private var hostInput = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("网络工具", selection: $mode) {
                ForEach(Mode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(SegmentedPickerStyle())
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 14) {
                    if mode == .ping {
                        pingSection
                    } else {
                        scanSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.page.ignoresSafeArea())
        .navigationTitle("网络")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(false)
        .onDisappear {
            pinger.stop()
            scanner.stop()
        }
    }

    // MARK: - Ping

    private var pingSection: some View {
        VStack(spacing: 14) {
            pingInputCard
            if !pinger.results.isEmpty || pinger.summary != nil || pinger.isRunning {
                pingResultCard
            }
            Text("通过 ICMP Echo 请求检测主机连通性，共发送 4 个数据包，每个最长等待 1 秒。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private var pingInputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("目标地址")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)

            HStack(spacing: 8) {
                TextField("IP 或域名，如 192.168.10.1", text: $hostInput)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .disabled(pinger.isRunning)

                Button {
                    if pinger.isRunning {
                        pinger.stop()
                    } else {
                        dismissKeyboard()
                        pinger.start(host: hostInput)
                    }
                } label: {
                    Text(pinger.isRunning ? "停止" : "开始")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 58, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(pinger.isRunning ? Theme.danger : Theme.accent)
                        )
                }
                .buttonStyle(PlainButtonStyle())
            }

            if let ip = pinger.resolvedIP {
                Text("目标 IP：\(ip)")
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            if let error = pinger.errorText {
                Text(error)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Theme.danger)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }

    private var pingResultCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ping 结果")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if pinger.isRunning {
                    ProgressView()
                        .scaleEffect(0.8)
                }
            }

            ForEach(pinger.results) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("#\(item.sequence)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 24, alignment: .leading)
                    Text(item.message)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(item.rttMs == nil ? Color(UIColor.tertiaryLabel) : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }

            if let summary = pinger.summary {
                Divider().opacity(0.5)
                summaryView(summary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }

    private func summaryView(_ summary: PingSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("已发送 \(summary.sent) · 已接收 \(summary.received) · 丢包 \(String(format: "%.0f%%", summary.lossPercent))")
            if let minMs = summary.minMs, let avgMs = summary.avgMs, let maxMs = summary.maxMs {
                Text("最短 \(String(format: "%.1f", minMs)) ms · 平均 \(String(format: "%.1f", avgMs)) ms · 最长 \(String(format: "%.1f", maxMs)) ms")
            }
        }
        .font(.system(size: 12.5))
        .foregroundColor(.secondary)
    }

    // MARK: - 局域网扫描

    private var scanSection: some View {
        VStack(spacing: 14) {
            scanHeaderCard
            if !scanner.devices.isEmpty {
                deviceListCard
            } else if !scanner.isScanning && scanner.totalCount > 0 && scanner.scannedCount >= scanner.totalCount && scanner.errorText == nil {
                emptyDeviceCard
            }
            Text("通过 ICMP Ping 逐个探测同网段地址，并尝试反查主机名。不响应 Ping 的设备（如部分开启防火墙的终端）可能扫不到。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private var scanHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本机地址")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Text(scanner.localIP ?? "未获取")
                        .font(.system(size: 20, weight: .semibold, design: .monospaced))
                }
                Spacer()
                Button {
                    if scanner.isScanning {
                        scanner.stop()
                    } else {
                        scanner.start()
                    }
                } label: {
                    Text(scanner.isScanning ? "停止" : "开始扫描")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(scanner.isScanning ? Theme.danger : Theme.accent)
                        )
                }
                .buttonStyle(PlainButtonStyle())
            }

            if let subnet = scanner.subnetDescription {
                Text("扫描网段：\(subnet)")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }

            if scanner.isScanning || scanner.totalCount > 0 {
                ProgressView(value: progressValue, total: Double(max(scanner.totalCount, 1)))
                    .accentColor(Theme.accent)
                Text("已扫描 \(scanner.scannedCount) / \(scanner.totalCount) · 发现 \(scanner.devices.count) 台设备")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }

            if let error = scanner.errorText {
                Text(error)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Theme.danger)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }

    private var progressValue: Double {
        guard scanner.totalCount > 0 else { return 0 }
        return Double(scanner.scannedCount)
    }

    private var deviceListCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("发现的设备（\(scanner.devices.count)）")
                .font(.system(size: 14, weight: .semibold))
                .padding(.bottom, 4)

            ForEach(0..<scanner.devices.count, id: \.self) { index in
                if index > 0 {
                    Divider().opacity(0.5)
                }
                deviceRow(scanner.devices[index])
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }

    private func deviceRow(_ device: LanDevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(Theme.accent)
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(device.ip)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                if let host = device.hostname, !host.isEmpty {
                    Text(host)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 2) {
                Text(String(format: "%.1f ms", device.rttMs))
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)
                if let ttl = device.ttl {
                    Text("TTL \(ttl)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                }
            }
        }
        .padding(.vertical, 9)
    }

    private var emptyDeviceCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(Color(UIColor.tertiaryLabel))
            Text("没有发现设备")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.secondary)
            Text("确认手机与设备在同一个局域网，且设备没有禁 Ping。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }

    // MARK: - 辅助

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

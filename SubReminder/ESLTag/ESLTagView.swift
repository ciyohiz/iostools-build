import SwiftUI
import UniformTypeIdentifiers

/// DA14585-ESL213 价签工具：蓝牙扫描、TIME 校时、PANEL 分辨率切换、
/// DIS/SUOTA 版本查询和 SUOTA 整包升级。协议与 PC 端 GU440 工具一致。
struct ESLTagView: View {

    @ObservedObject var tag: ESLTagClient

    @State private var section = 0
    @State private var manualDate = Date()
    @State private var panelToken = "a41"
    @State private var showImporter = false
    @State private var firmware: ESLFirmwareImage?
    @State private var imageLoadError: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                deviceCard
                sectionPicker

                if section == 0 {
                    timeCard
                    panelCard
                } else {
                    firmwareCard
                    versionCard
                }

                statusCard
                logCard
                helpCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 96)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: firmwareTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFirmwarePick(result)
        }
        .alert("镜像打不开", isPresented: Binding(
            get: { imageLoadError != nil },
            set: { if !$0 { imageLoadError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(imageLoadError ?? "")
        }
        .onAppear {
            if !tag.central.isConnected {
                tag.startScan()
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("DA14585 价签")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(headerSubtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if tag.isBusy {
                ProgressView().scaleEffect(0.85)
            }
        }
    }

    private var headerSubtitle: String {
        if tag.central.isConnected {
            return "已连接 \(tag.central.connectedName)"
        }
        if tag.central.isScanning {
            return "正在扫描 Tag-* 价签"
        }
        return "蓝牙校时 · 面板选择 · 固件升级"
    }

    // MARK: - Device

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("价签")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    if tag.central.isScanning {
                        tag.stopScan()
                    } else {
                        tag.startScan()
                    }
                } label: {
                    Label(tag.central.isScanning ? "停止" : "扫描",
                          systemImage: tag.central.isScanning ? "stop.circle" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .disabled(tag.isBusy && !tag.central.isScanning)
            }

            if tag.tags.isEmpty {
                Text(tag.central.isScanning ? "正在搜索广播名以 Tag- 开头的设备…" : "没扫到设备时，点「扫描」重新搜索。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Picker("选择价签", selection: $tag.selectedID) {
                    ForEach(tag.tags) { device in
                        Text("\(device.name) · \(device.rssi)dBm")
                            .tag(Optional(device.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private var sectionPicker: some View {
        Picker("功能", selection: $section) {
            Text("校时 / 面板").tag(0)
            Text("固件升级").tag(1)
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Time

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("蓝牙校时")
                .font(.system(size: 14, weight: .semibold))

            Button {
                tag.syncCurrentTime()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("用手机当前时间校时")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 13).fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .disabled(!tag.canRun)

            Divider().opacity(0.45)

            Text("指定时间")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)

            DatePicker("指定时间", selection: $manualDate,
                       displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.compact)
                .labelsHidden()

            HStack(spacing: 10) {
                Button {
                    manualDate = Date()
                } label: {
                    Text("填入当前")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)

                Button {
                    tag.syncTime(manualDate)
                } label: {
                    Text("按所选时间校时")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!tag.canRun)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    // MARK: - Panel

    private var panelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("面板分辨率")
                .font(.system(size: 14, weight: .semibold))

            Picker("面板", selection: $panelToken) {
                Text("104×212（A41 小屏）").tag("a41")
                Text("122×250（A53 大屏）").tag("a53")
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Button {
                    tag.readPanel()
                } label: {
                    Text("读取当前")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .disabled(!tag.canRun)

                Button {
                    tag.setPanel(panelToken)
                } label: {
                    Text("下发面板")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!tag.canRun)
            }

            Text("设备回报：\(tag.panelText)")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    // MARK: - Firmware

    private var firmwareCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SUOTA 整包升级")
                .font(.system(size: 14, weight: .semibold))

            Button {
                showImporter = true
            } label: {
                HStack {
                    Image(systemName: "folder")
                    Text(firmware == nil ? "选择 fw_image .img 或整包 .bin" : "重新选择镜像")
                        .lineLimit(1)
                    Spacer()
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.10)))
            }
            .buttonStyle(.plain)

            if let firmware {
                Text(firmware.summary)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let progress = tag.progress {
                ProgressView(value: progress) {
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 11, weight: .semibold))
                }
            }

            HStack(spacing: 10) {
                Button {
                    if let firmware {
                        tag.startOTA(firmware)
                    }
                } label: {
                    Text("开始升级")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!tag.canRun || firmware == nil || tag.otaRunning)

                if tag.otaRunning {
                    Button {
                        tag.cancelOTA()
                    } label: {
                        Text("取消")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                }
            }

            Text("写非活动 bank，成功并收到 CMP_OK 后才通知重启；传输中保持价签供电和蓝牙距离。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private var versionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("固件版本")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    tag.readVersions()
                } label: {
                    Label("查询版本", systemImage: "info.circle")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .disabled(!tag.canRun)
            }

            if let info = tag.versionInfo {
                Text(info.displayLines.joined(separator: "\n"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("读取 DIS Software/Firmware Revision 与 SUOTA 版本特征。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    // MARK: - Status / log / help

    private var statusCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: tag.errorText == nil ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle.fill")
                .font(.system(size: 20))
                .foregroundColor(tag.errorText == nil ? Theme.accent : Theme.danger)
                .frame(width: 34, height: 34)
                .background(Circle().fill((tag.errorText == nil ? Theme.accent : Theme.danger).opacity(0.12)))

            Text(tag.statusText)
                .font(.system(size: 12.5))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private var logCard: some View {
        DisclosureGroup {
            ScrollView {
                Text(tag.logLines.suffix(120).joined(separator: "\n"))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 180)
            .padding(.top, 8)
        } label: {
            Text("通信日志")
                .font(.system(size: 13, weight: .semibold))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("说明")
                .font(.system(size: 13, weight: .semibold))
            Text("• 价签没有 RTC，写入的是按手机本地时间换算、距 2000-01-01 的秒数；写完会立即刷新，断开时存入 flash。")
            Text("• 面板尺寸没有电气识别线。换 A41/A53 玻璃后选择对应分辨率并下发；型号变化时设备会自动重启。")
            Text("• OTA 镜像可选择 pack_tmp 下的 fw_image_1.img，也可选择整片 multi-part .bin，App 会自动提取 0x7051 镜像段。")
        }
        .font(.system(size: 11.5))
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private var firmwareTypes: [UTType] {
        var types: [UTType] = [.data]
        if let img = UTType(filenameExtension: "img") { types.append(img) }
        if let bin = UTType(filenameExtension: "bin") { types.append(bin) }
        return types
    }

    private func handleFirmwarePick(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                firmware = try ESLFirmwareImage.load(url: url)
                imageLoadError = nil
            } catch {
                firmware = nil
                imageLoadError = error.localizedDescription
            }
        case .failure(let error):
            imageLoadError = error.localizedDescription
        }
    }
}

private extension ESLTagClient {
    var otaRunning: Bool { isBusy && progress != nil }
}

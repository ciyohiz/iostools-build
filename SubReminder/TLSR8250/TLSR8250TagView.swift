import SwiftUI
import UniformTypeIdentifiers

// MARK: - 连接卡片

struct TLSR8250ConnectionCard: View {
    @ObservedObject var client: TLSR8250Client

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(client.isConnected ? Color.green : (client.connecting ? Color.orange : Color.gray.opacity(0.6)))
                    .frame(width: 8, height: 8)
                Text(client.isConnected ? "已连接 · \(client.connectedName)" : client.statusText)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if client.hasInkCard {
                    Text("InkCard").font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        .foregroundColor(Theme.accent)
                }
                if client.hasOta {
                    Text("OTA").font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.green.opacity(0.16)))
                        .foregroundColor(.green)
                }
                Spacer(minLength: 0)
                if client.connecting { ProgressView().scaleEffect(0.8) }
            }

            if client.managerState != .poweredOn {
                Text(client.managerState == .unauthorized ? "未授权使用蓝牙，请在系统设置中允许「SubReminder」使用蓝牙。" : "蓝牙未开启，请打开蓝牙后重试。")
                    .font(.system(size: 12)).foregroundColor(Theme.danger)
            }

            if client.devices.isEmpty {
                Text("点「扫描」查找广播名为 EPD213_ 开头的价签（请先唤醒价签，靠近手机）。")
                    .font(.system(size: 11.5)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    Picker("设备", selection: $client.selectedID) {
                        ForEach(client.devices) { d in
                            Text("\(d.name)  \(d.rssi)dBm").tag(Optional(d.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.65)))
            }

            HStack(spacing: 10) {
                Button {
                    client.isScanning ? client.stopScan() : client.startScan()
                } label: {
                    Text(client.isScanning ? "停止扫描" : "扫描").font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .disabled(client.managerState != .poweredOn || client.connecting)

                Button {
                    if client.isConnected || client.connecting { client.disconnect() } else { client.connectSelected() }
                } label: {
                    Text(client.isConnected ? "断开" : (client.connecting ? "连接中…" : "连接")).font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(client.isConnected ? Theme.danger : Theme.accent)
                .disabled(!client.isConnected && !client.connecting && client.selectedDevice == nil)
            }

            if client.isScanning {
                ProgressView().progressViewStyle(.linear)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }
}

// MARK: - 8250价签 主页面

struct TLSR8250TagView: View {
    @StateObject private var client = TLSR8250Client()
    @StateObject private var store = TLSR8250Store()

    @State private var tab = 0
    @State private var activeTemplate: TLTemplate?
    @State private var showImporter = false
    @State private var otaImage: TLSROtaImage?
    @State private var otaError: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                TLSR8250ConnectionCard(client: client)
                Picker("功能", selection: $tab) {
                    Text("模板").tag(0)
                    Text("设备").tag(1)
                    Text("OTA 升级").tag(2)
                }
                .pickerStyle(.segmented)

                if tab == 0 {
                    templatesPanel
                } else if tab == 1 {
                    devicePanel
                } else {
                    otaPanel
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 100)
        }
        .background(Theme.page.ignoresSafeArea())
        .fullScreenCover(item: $activeTemplate) { tpl in
            TLSR8250EditorView(template: tpl, client: client, store: store)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            handleFirmwarePick(result)
        }
        .alert("固件打不开", isPresented: Binding(get: { otaError != nil }, set: { if !$0 { otaError = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(otaError ?? "")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("8250价签")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text("AESL0213C-TLSR8250 · 2.13 寸三色墨水屏 · 14 套模板 · BLE 推图 + OTA")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if client.isBusy {
                ProgressView().scaleEffect(0.9)
            }
        }
    }

    // MARK: 模板

    private var templatesPanel: some View {
        VStack(spacing: 16) {
            if !store.schemes.isEmpty {
                savedSchemesCard
            }
            ForEach(TLSR8250Categories, id: \.id) { cat in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(cat.title).font(.system(size: 15, weight: .bold))
                        Spacer()
                        Text(cat.desc).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(TLSR8250Templates.filter { $0.category == cat.id }) { tpl in
                            Button {
                                activeTemplate = tpl
                            } label: {
                                templateCard(tpl)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            aboutCard
        }
    }

    private var savedSchemesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("我的方案").font(.system(size: 14, weight: .bold))
            ForEach(store.schemes) { sc in
                HStack(spacing: 8) {
                    Button {
                        applyScheme(sc)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sc.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text("\(templateTitle(sc.templateId)) · \(sc.orientation == TLSROrientation.portrait.rawValue ? "竖屏" : "横屏")\(sc.invert ? " · 反色" : "")")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        store.deleteScheme(id: sc.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 3)
                if sc.id != store.schemes.last?.id {
                    Divider().opacity(0.4)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private func templateTitle(_ id: String) -> String {
        TLSR8250Templates.first(where: { $0.id == id })?.title ?? id
    }

    private func applyScheme(_ sc: TLSavedScheme) {
        guard let tpl = TLSR8250Templates.first(where: { $0.id == sc.templateId }) else { return }
        store.updateState(templateId: sc.templateId, text: sc.text, flags: sc.flags,
                         orientation: sc.orientation, invert: sc.invert)
        activeTemplate = tpl
    }

    private func catColor(_ category: String) -> Color {
        switch category {
        case "life": return Theme.danger
        case "desk": return Theme.accent
        default: return Color.orange
        }
    }

    private func templateCard(_ tpl: TLTemplate) -> some View {
        let tint = catColor(tpl.category)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: tpl.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.13)))
                Spacer(minLength: 0)
                if let badge = tpl.badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.danger))
                }
            }
            Text(tpl.title)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.primary)
                .lineLimit(1)
            Text(tpl.desc)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("关于 8250价签").font(.system(size: 14, weight: .bold))
            Text("适配阿里云价签改装 TLSR8250 后的自研 InkCard 固件 v1.0（广播名 EPD213_XXXX，屏幕 HINK-E0213A170 128×250 三色）。支持 14 套模板在线编辑、图片转黑白红三色、涂鸦、低电提示页预览与 Telink BLE OTA 无线升级。")
                .font(.system(size: 11.5)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("作者：\(TLSR8250AuthorGitHub) · \(TLSR8250AuthorBilibili)")
                .font(.system(size: 11.5)).foregroundColor(.secondary)
            Text("移植自原 webapp 控制台（InkCard 固件协议 FE01/FE02）。")
                .font(.system(size: 11.5)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    // MARK: 设备页

    private var devicePanel: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("设备与显示设置").font(.system(size: 14, weight: .bold))

                Toggle(isOn: $store.flip180) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("画面 180° 翻转").font(.system(size: 13, weight: .semibold))
                        Text("屏幕倒挂或支架方向相反时开启").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }
                .onChange(of: store.flip180) { _ in store.save() }

                HStack(spacing: 10) {
                    Button {
                        client.readDeviceInfo()
                    } label: {
                        Text("读取电量与信息").font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!client.isConnected || client.isBusy)

                    Button {
                        client.triggerLowBatteryScreen()
                    } label: {
                        Text("预览低电提示页").font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.danger)
                    .disabled(!client.isConnected || client.isBusy)
                }

                if let info = client.info {
                    Divider().opacity(0.4)
                    VStack(alignment: .leading, spacing: 4) {
                        row("固件版本", "\(info.versionText)（InkCard）")
                        row("设备状态", info.stateText)
                        row("屏幕分辨率", info.geometryText)
                        if info.mv > 0 {
                            let b = TLCodec.batteryInfo(mv: info.mv, lowFlag: info.low)
                            row("电池电压", String(format: "%.2f V（约 %d%%）%@", Double(info.mv) / 1000.0, b.pct, b.low ? " · 电量偏低" : ""))
                        }
                    }
                } else {
                    Text(client.isConnected ? "连接后会自动读取设备信息；也可以点「读取电量与信息」。" : "连接价签后可查看固件版本、电池电压与屏幕尺寸。")
                        .font(.system(size: 11.5)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let toast = client.toast {
                    Text(toast)
                        .font(.system(size: 12))
                        .foregroundColor(client.toastIsError ? Theme.danger : Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))

            logCard
            aboutCard
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 76, alignment: .leading)
            Text(value).font(.system(size: 12, weight: .medium)).foregroundColor(.primary)
            Spacer(minLength: 0)
        }
    }

    private var logCard: some View {
        DisclosureGroup {
            ScrollView {
                Text(client.logLines.isEmpty ? "（暂无日志）" : client.logLines.joined(separator: "\n"))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 200)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.7)))
        } label: {
            HStack {
                Label("通信日志", systemImage: "terminal").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("清空") { client.logLines.removeAll() }
                    .font(.system(size: 11.5))
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    // MARK: OTA 页

    private var otaPanel: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Telink BLE OTA 升级").font(.system(size: 14, weight: .bold))
                Text("无线向 TLSR8250 推送 .bin 固件（16 字节分块 + CRC16-Modbus 校验）。未连接时会自动连接已选的 EPD213_ 价签。")
                    .font(.system(size: 11.5)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    showImporter = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                        Text(otaImage == nil ? "选择 .bin 固件（如 epd_ble.bin）" : "重新选择 .bin 固件")
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .disabled(client.otaRunning)

                if let img = otaImage {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(img.fileName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text(img.summary).font(.system(size: 11.5)).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.65)))
                }

                if client.otaRunning || !client.otaStatus.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: min(1.0, max(0.0, client.otaProgress)))
                            .tint(Theme.accent)
                        Text(client.otaStatus)
                            .font(.system(size: 11.5))
                            .foregroundColor(client.otaStatus.contains("失败") ? Theme.danger : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        if let img = otaImage { client.startOTA(img) }
                    } label: {
                        Text(client.otaRunning ? "升级中…" : "开始升级")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.danger)
                    .disabled(otaImage == nil || client.otaRunning || client.uploading)

                    if client.otaRunning {
                        Button {
                            client.cancelOTA()
                        } label: {
                            Text("取消").font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity).padding(.vertical, 11)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    tip("升级前尽量保持价签电量充足，手机贴近价签，升级中不要锁屏或退出 App。")
                    tip("固件需为 Telink 格式（文件偏移 8..11 处含 KNLT 标记），不支持第三方 hex。")
                    tip("升级完成后设备自动重启并重新广播 EPD213_，等几秒重新扫描连接即可。")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))

            logCard
        }
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").font(.system(size: 11.5)).foregroundColor(.secondary)
            Text(text).font(.system(size: 11.5)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func handleFirmwarePick(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            otaError = "选择文件失败：\(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let img = try TLSROtaImage.load(url: url)
                otaImage = img
                client.otaProgress = 0
                client.otaStatus = ""
                client.setToast("已载入固件：\(img.fileName)（\(img.blockCount) 块）", false)
            } catch {
                otaError = error.localizedDescription
            }
        }
    }
}
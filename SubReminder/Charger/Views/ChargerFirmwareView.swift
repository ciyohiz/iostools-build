import SwiftUI
import UniformTypeIdentifiers

struct ChargerFirmwareView: View {
    @ObservedObject var ble = ChargerBLEManager.shared
    @State private var showPicker = false

    var body: some View {
        Form {
            Section(header: Text("固件文件"),
                    footer: Text("支持 BLE 升级的 .bin 固件。升级过程中请保持连接，不要退出 App 或给设备断电。")) {
                Button {
                    showPicker = true
                } label: {
                    Label("选择固件文件（.bin）", systemImage: "doc.badge.plus")
                }

                if !ble.firmwareFileName.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ble.firmwareFileName)
                            .font(.subheadline)
                        Text("大小：\(ChargerFormat.bytes(ble.firmwareFileSize))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text("SHA256：\(ble.firmwareSHA256)")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    Button(role: .destructive) {
                        ble.clearFirmware()
                    } label: {
                        Label("清除已选文件", systemImage: "trash")
                    }
                }
            }

            Section(header: Text("升级进度")) {
                HStack {
                    Text("阶段")
                    Spacer()
                    Text(ble.firmwarePhase.text)
                        .foregroundColor(phaseColor)
                }
                if ble.firmwarePhase != .idle {
                    ProgressView(value: ble.firmwareProgress, total: 1.0)
                        .tint(phaseColor)
                    Text("\(Int(ble.firmwareProgress * 100))%")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                if !ble.firmwareMessage.isEmpty {
                    Text(ble.firmwareMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Button {
                    ble.startFirmwareUpgrade()
                } label: {
                    Label("开始升级（FF03）", systemImage: "bolt.horizontal.circle")
                }
                .disabled(!ble.isConnected || ble.firmwareDataIsEmpty || ble.firmwarePhase.isRunning)
            }

            Section(header: Text("协议说明")) {
                Text("FF30 元数据（72 字节）：文件大小、文件名、SHA-256、分包数")
                    .font(.caption)
                Text("FF31 数据包（204 字节）：包序号 + 200 字节数据，不足补 0x1A")
                    .font(.caption)
                Text("FF33 命令：1 = 开始升级；FF32 状态：0 传输 / 1 校验 / 2 成功 / 255 失败")
                    .font(.caption)
            }

            Section(header: Text("最近日志")) {
                ForEach(ble.logs.prefix(12)) { entry in
                    HStack(alignment: .top, spacing: 6) {
                        Text(ChargerFormat.time(entry.time))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(width: 52, alignment: .leading)
                        Text(entry.text)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("固件升级")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showPicker,
                      allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    ble.loadFirmware(url: url)
                }
            case .failure(let error):
                ble.toast = "选择文件失败：\(error.localizedDescription)"
            }
        }
    }

    private var phaseColor: Color {
        switch ble.firmwarePhase {
        case .success: return ChargerTheme.green
        case .failed: return ChargerTheme.red
        case .validating: return ChargerTheme.orange
        case .sending, .preparing: return ChargerTheme.blue
        case .idle: return .secondary
        }
    }
}

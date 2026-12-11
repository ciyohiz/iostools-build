import SwiftUI
import UIKit

struct ChargerConfigEditorView: View {
    @ObservedObject var ble = ChargerBLEManager.shared

    @State private var jsonText = ChargerCurveConfig.template.jsonString()
    @State private var savedConfigs = ChargerConfigStore.loadAll()
    @State private var showSaveAlert = false
    @State private var saveName = ""
    @State private var message = ""
    @State private var isError = false

    var body: some View {
        Form {
            Section(header: Text("JSON 配置"),
                    footer: Text("字段需完整，建议从模板开始修改。写入前会校验 CRC 与 234 字节长度。")) {
                TextEditor(text: $jsonText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 320)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }

            Section {
                Button {
                    jsonText = ChargerCurveConfig.template.jsonString()
                    notify("已填入模板", error: false)
                } label: {
                    Label("填入模板", systemImage: "doc.text")
                }
                Button {
                    if let s = UIPasteboard.general.string {
                        jsonText = s
                        notify("已从剪贴板粘贴", error: false)
                    }
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                }
                Button {
                    UIPasteboard.general.string = jsonText
                    notify("已复制到剪贴板", error: false)
                } label: {
                    Label("复制 JSON", systemImage: "doc.on.doc")
                }
            }

            Section {
                Button {
                    writeConfig()
                } label: {
                    Label("写入设备（FF40）", systemImage: "arrow.up.circle")
                }
                .disabled(!ble.isConnected)
                Button {
                    saveName = "配置 \(savedConfigs.count + 1)"
                    showSaveAlert = true
                } label: {
                    Label("保存为本地配置", systemImage: "square.and.arrow.down")
                }
            }

            if !message.isEmpty {
                Section {
                    Text(message)
                        .font(.caption)
                        .foregroundColor(isError ? ChargerTheme.red : ChargerTheme.green)
                }
            }

            Section(header: Text("本地配置")) {
                if savedConfigs.isEmpty {
                    Text("暂无保存的配置")
                        .foregroundColor(.secondary)
                }
                ForEach(savedConfigs) { item in
                    Button {
                        jsonText = item.json
                        notify("已载入 \(item.name)", error: false)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .foregroundColor(.primary)
                                Text(ChargerFormat.dateTime(item.createdAt))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.doc")
                                .foregroundColor(ChargerTheme.blue)
                        }
                    }
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        ChargerConfigStore.delete(savedConfigs[index].id)
                    }
                    savedConfigs = ChargerConfigStore.loadAll()
                }
            }
        }
        .navigationTitle("曲线配置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSaveAlert) {
            NavigationView {
                Form {
                    Section(header: Text("配置名称")) {
                        TextField("名称", text: $saveName)
                    }
                    Section {
                        Button("保存到本机") {
                            let name = saveName.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty else { return }
                            ChargerConfigStore.save(name: name, json: jsonText)
                            savedConfigs = ChargerConfigStore.loadAll()
                            showSaveAlert = false
                            notify("已保存 \(name)", error: false)
                        }
                    }
                }
                .navigationTitle("保存配置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("取消") {
                            showSaveAlert = false
                        }
                    }
                }
            }
        }
    }

    private func writeConfig() {
        guard ble.isConnected else {
            notify("设备未连接", error: true)
            return
        }
        guard let data = jsonText.data(using: .utf8) else {
            notify("JSON 编码失败", error: true)
            return
        }
        do {
            let config = try JSONDecoder().decode(ChargerCurveConfig.self, from: data)
            let frame = config.toFrame()
            guard frame.count == 234 else {
                notify("生成帧长度异常：\(frame.count)", error: true)
                return
            }
            ble.writeConfig(config)
            notify("已发送 \(frame.count) 字节配置", error: false)
        } catch {
            notify("JSON 解析失败，请确认字段完整：\(error.localizedDescription)", error: true)
        }
    }

    private func notify(_ text: String, error: Bool) {
        message = text
        isError = error
    }
}

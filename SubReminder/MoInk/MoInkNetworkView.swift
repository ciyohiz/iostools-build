import SwiftUI

struct MoInkNetworkView: View {
    @EnvironmentObject var store: MoInkStore
    @State private var ssid = ""
    @State private var password = ""

    var body: some View {
        Form {
            Section(header: Text("上游 WiFi")) {
                if let net = store.net {
                    row("状态", net.statusText)
                    row("热点转发", net.napt == true ? "开" : "关")
                    if let count = net.count {
                        row("已保存", "\(count) 个")
                    }
                } else {
                    Text("正在读取…")
                        .foregroundColor(MoInkTheme.muted)
                }
            }

            Section(header: Text("扫描附近 WiFi"),
                    footer: Text("设备扫描会阻塞 1–2 秒；点一个名称填入下面。")) {
                Button {
                    store.scanWiFi()
                } label: {
                    HStack {
                        Text("扫描附近 WiFi")
                        Spacer()
                        if store.busy { ProgressView() }
                    }
                }
                .disabled(store.busy)

                ForEach(store.scanResults) { entry in
                    Button {
                        ssid = entry.ssid
                    } label: {
                        HStack {
                            Image(systemName: entry.isLocked ? "lock.fill" : "wifi")
                                .foregroundColor(MoInkTheme.accent)
                            Text(entry.ssid)
                                .foregroundColor(MoInkTheme.ink)
                            Spacer()
                            Text(entry.signalText)
                                .font(.system(size: 12))
                                .foregroundColor(MoInkTheme.muted)
                        }
                    }
                    .buttonStyle(BorderlessButtonStyle())
                }
            }

            Section(header: Text("添加 / 更新 WiFi"),
                    footer: Text("同名会更新密码并置顶。设备切换网络时可能短暂断开。")) {
                TextField("WiFi 名称", text: $ssid)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                SecureField("密码（开放网络留空）", text: $password)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Button("保存 WiFi") {
                    store.addWiFi(ssid: ssid, password: password)
                    password = ""
                }
                .disabled(store.busy || ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Section(header: Text("已保存的网络"),
                    footer: Text("顺序即尝试优先级；删除后设备会按剩下的顺序重连。")) {
                if let list = store.net?.list, !list.isEmpty {
                    ForEach(0..<list.count, id: \.self) { index in
                        HStack {
                            Image(systemName: "wifi")
                                .foregroundColor(MoInkTheme.muted)
                            Text(list[index].ssid)
                                .foregroundColor(MoInkTheme.ink)
                            if list[index].has_pass == true {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(MoInkTheme.muted)
                            }
                            Spacer()
                            Button {
                                store.deleteWiFi(at: index)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(BorderlessButtonStyle())
                            .disabled(store.busy)
                        }
                    }
                } else {
                    Text("还没有保存的网络")
                        .foregroundColor(MoInkTheme.muted)
                }
            }

            if !store.message.isEmpty {
                Section(header: Text("消息")) {
                    Text(store.message)
                        .foregroundColor(store.lastError == nil ? MoInkTheme.muted : .red)
                }
            }
        }
        .navigationTitle("WiFi 配网")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(false)
        .onAppear { store.refreshNet() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(MoInkTheme.muted)
                .multilineTextAlignment(.trailing)
        }
    }
}


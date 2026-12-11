import SwiftUI
import Foundation

struct MoInkCalendarView: View {
    @EnvironmentObject var store: MoInkStore
    @EnvironmentObject var location: MoInkLocationController

    @State private var plan = ""
    @State private var weatherHost = ""
    @State private var weatherKey = ""
    @State private var locMessage = ""
    @State private var weatherNotice = ""
    @State private var showClearAlert = false
    @State private var showManual = false
    @State private var now = Date()

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                timeCard
                displayCard
                planCard
                locationCard
                weatherConfigCard
                statusCard
            }
            .padding(14)
        }
        .background(MoInkTheme.paper.edgesIgnoringSafeArea(.all))
        .navigationTitle("日历")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            syncFields()
            store.syncTimeIfNeeded()
        }
        .onReceive(ticker) { now = $0 }
        .onChange(of: store.calendar?.plan) { value in
            if let value = value, plan.isEmpty { plan = value }
        }
        .onChange(of: store.calendar?.wh) { value in
            if let value = value, weatherHost.isEmpty { weatherHost = value }
        }
        .alert(isPresented: $showClearAlert) {
            Alert(title: Text("清除和风凭据？"),
                  message: Text("会同时清掉屏上的天气，Host / Key 需要重新填。"),
                  primaryButton: .destructive(Text("清除")) { store.clearWeather() },
                  secondaryButton: .cancel())
        }
        .sheet(isPresented: $showManual) {
            MoInkManualLocationView(lat: store.calendar?.wlat ?? 23.68,
                               lon: store.calendar?.wlon ?? 113.05) { lat, lon in
                store.setLocation(lat: lat, lon: lon)
            }
        }
    }

    private var timeCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("设备时间")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MoInkTheme.muted)
                Text(deviceTimeText)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(MoInkTheme.ink)
                Text("手机时间 \(phoneTimeText)")
                    .font(.system(size: 11))
                    .foregroundColor(MoInkTheme.muted)
            }

            Spacer(minLength: 8)

            Button {
                store.syncTimeNow()
            } label: {
                Label("校时", systemImage: "clock.arrow.circlepath")
                    .frame(minWidth: 64)
            }
            .buttonStyle(MoInkPrimaryButtonStyle())
            .disabled(store.busy)
        }
        .padding(14)
        .background(MoInkTheme.card)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MoInkTheme.line, lineWidth: 1))
    }

    private var displayCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("屏幕显示")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MoInkTheme.muted)
                Spacer()
                Text(store.channel == .ble ? "蓝牙通道" : "WiFi 通道")
                    .font(.system(size: 11))
                    .foregroundColor(store.channel == .ble ? .orange : MoInkTheme.muted)
            }
            HStack(spacing: 8) {
                Button {
                    store.showCalendar()
                } label: {
                    Label("显示日历", systemImage: "calendar")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkPrimaryButtonStyle())
                .disabled(store.busy)

                Button {
                    store.showPhoto()
                } label: {
                    Label("显示照片", systemImage: "photo")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkSecondaryButtonStyle())
                .disabled(store.busy)
            }
            Text(store.channel == .ble
                 ? "切换画面需要 WiFi；蓝牙只支持读取日历和改设置。"
                 : "会整屏刷新约 20 秒；设备上单击也可在照片/日历之间切换。")
                .font(.system(size: 11))
                .foregroundColor(MoInkTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(MoInkTheme.card)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MoInkTheme.line, lineWidth: 1))
    }

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("底部第一行")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(MoInkTheme.muted)
            HStack {
                TextField("今日计划  无", text: $plan)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Button("保存") { store.savePlan(plan) }
                    .buttonStyle(BorderlessButtonStyle())
                    .foregroundColor(MoInkTheme.accent)
                    .disabled(store.busy)
            }
        }
        .padding(14)
        .background(MoInkTheme.card)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MoInkTheme.line, lineWidth: 1))
    }

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("天气定位")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MoInkTheme.muted)
                Spacer()
                if let c = store.calendar, let lat = c.wlat, let lon = c.wlon {
                    Text(String(format: "当前 %.2f, %.2f", lat, lon))
                        .font(.system(size: 12))
                        .foregroundColor(MoInkTheme.muted)
                }
            }
            HStack(spacing: 10) {
                Button {
                    locMessage = ""
                    location.request { result in
                        DispatchQueue.main.async {
                            switch result {
                            case .success(let coord):
                                locMessage = "手机定位成功，正在写入设备…"
                                store.setLocation(lat: coord.latitude, lon: coord.longitude)
                            case .failure(let error):
                                locMessage = error.localizedDescription
                            }
                        }
                    }
                } label: {
                    HStack {
                        Image(systemName: "location.fill")
                        Text("获取手机定位")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkPrimaryButtonStyle())
                .disabled(store.busy)

                Button("手动") { showManual = true }
                    .buttonStyle(MoInkSecondaryButtonStyle())
                    .disabled(store.busy)
            }
            if !locMessage.isEmpty {
                Text(locMessage)
                    .font(.system(size: 12))
                    .foregroundColor(MoInkTheme.muted)
            }
        }
        .padding(14)
        .background(MoInkTheme.card)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MoInkTheme.line, lineWidth: 1))
    }

    private var weatherConfigCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("和风天气")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(MoInkTheme.muted)

            if let c = store.calendar {
                Text("设备 Host：\(c.wh?.isEmpty == false ? (c.wh ?? "") : "未设置")")
                    .font(.system(size: 11))
                    .foregroundColor(MoInkTheme.muted)
                Text(c.wxcfg == 1
                     ? "Key 已配置（出于安全不回显；留空保存表示保持原 Key）"
                     : "Key 未配置，请填写后保存")
                    .font(.system(size: 11))
                    .foregroundColor(c.wxcfg == 1 ? MoInkTheme.muted : .orange)
            }

            TextField("和风 API Host，如 xxxx.qweatherapi.com", text: $weatherHost)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .keyboardType(.URL)
            SecureField("API Key（留空 = 保持原 Key）", text: $weatherKey)
                .textFieldStyle(RoundedBorderTextFieldStyle())
            HStack(spacing: 8) {
                Button("保存并更新") {
                    weatherNotice = "正在保存…"
                    let typedHost = weatherHost
                    let typedKey = weatherKey
                    store.saveWeather(host: typedHost, key: typedKey) { result in
                        DispatchQueue.main.async {
                            switch result {
                            case .success:
                                weatherKey = ""
                                weatherNotice = "已保存，设备正在更新天气"
                            case .failure(let error):
                                // 失败时保留输入，方便改完重试。
                                weatherNotice = error.localizedDescription
                            }
                        }
                    }
                }
                .buttonStyle(MoInkPrimaryButtonStyle())
                .disabled(store.busy)

                Button("立即更新") { store.requestWeatherNow() }
                    .buttonStyle(MoInkSecondaryButtonStyle())
                    .disabled(store.busy)

                Button("清除") { showClearAlert = true }
                    .buttonStyle(MoInkSecondaryButtonStyle())
                    .disabled(store.busy)
            }
            if !weatherNotice.isEmpty {
                Text(weatherNotice)
                    .font(.system(size: 11))
                    .foregroundColor(store.lastError == nil ? MoInkTheme.muted : .red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Host 只接受 *.qweatherapi.com；Key 只写不读。只改 Key 时 Host 可留空，App 会沿用设备当前 Host。")
                .font(.system(size: 11))
                .foregroundColor(MoInkTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(MoInkTheme.card)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MoInkTheme.line, lineWidth: 1))
    }

    private var statusCard: some View {
        Group {
            if !store.message.isEmpty {
                Text(store.message)
                    .font(.system(size: 12))
                    .foregroundColor(store.lastError == nil ? MoInkTheme.muted : .red)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            }
        }
    }

    private var deviceTimeText: String {
        guard let epoch = store.calendar?.epoch, epoch > 0 else { return "--:--:--" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    private var phoneTimeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: now)
    }

    private func syncFields() {
        if plan.isEmpty { plan = store.calendar?.plan ?? "" }
        if weatherHost.isEmpty { weatherHost = store.calendar?.wh ?? "" }
    }
}

struct MoInkManualLocationView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var lat: String
    @State private var lon: String
    @State private var error = ""
    let onSave: (Double, Double) -> Void

    init(lat: Double, lon: Double, onSave: @escaping (Double, Double) -> Void) {
        _lat = State(initialValue: String(format: "%.4f", lat))
        _lon = State(initialValue: String(format: "%.4f", lon))
        self.onSave = onSave
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("十进制度，纬度在前")) {
                    TextField("纬度，例如 23.68", text: $lat)
                        .keyboardType(.numbersAndPunctuation)
                    TextField("经度，例如 113.05", text: $lon)
                        .keyboardType(.numbersAndPunctuation)
                }
                if !error.isEmpty {
                    Text(error).foregroundColor(.red)
                }
            }
            .navigationTitle("手动坐标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard let la = Double(lat), let lo = Double(lon),
                              la >= -90, la <= 90, lo >= -180, lo <= 180,
                              !(la == 0 && lo == 0) else {
                            error = "坐标不合法"
                            return
                        }
                        onSave(la, lo)
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
        }
    }
}

struct MoInkPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(configuration.isPressed ? MoInkTheme.accent.opacity(0.75) : MoInkTheme.accent)
            .cornerRadius(10)
    }
}

struct MoInkSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(MoInkTheme.ink)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(configuration.isPressed ? MoInkTheme.paper : MoInkTheme.card)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MoInkTheme.line, lineWidth: 1))
            .cornerRadius(10)
    }
}


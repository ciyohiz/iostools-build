import SwiftUI

enum AppTab: String {
    case calendar
    case weather
    case location
    case map
    case eink
    case bms
}

enum ActiveSheet: Identifiable {
    case editor(Subscription?)
    case share(URL)
    case importer

    var id: String {
        switch self {
        case .editor(let item): return "editor-\(item?.id.uuidString ?? "new")"
        case .share(let url): return "share-\(url.lastPathComponent)"
        case .importer: return "importer"
        }
    }
}

struct RootView: View {

    @EnvironmentObject private var store: SubscriptionStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: AppTab = .calendar
    @StateObject private var weather = WeatherStore()
    @StateObject private var gps = GPSStore()
    @StateObject private var tracks = TrackStore()
    @StateObject private var eink = EinkBLEManager()
    @State private var bms: BLECentral?
    @State private var activeSheet: ActiveSheet?
    @State private var pendingDelete: Subscription?
    @State private var pendingRenew: Subscription?
    @State private var toastText: String?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Theme.page.ignoresSafeArea()

            VStack(spacing: 0) {
                if tab == .calendar {
                    header
                }
                content
                tabBar
            }

            if tab == .calendar {
                addButton
            }

            if let toast = toastText {
                toastView(text: toast)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .editor(let original):
                SubscriptionEditor(original: original) { saved in
                    if original == nil {
                        store.add(saved)
                        showToast("已添加「\(saved.name)」")
                    } else {
                        store.update(saved)
                        showToast("已保存修改")
                    }
                }
            case .share(let url):
                ShareSheet(items: [url])
            case .importer:
                DocumentPicker(allowsMultipleSelection: false) { urls in
                    if let url = urls.first {
                        handleImport(url)
                    }
                }
            }
        }
        .confirmationDialog("删除订阅", isPresented: deleteBinding, titleVisibility: .visible) {
            Button("删除「\(pendingDelete?.name ?? "")」", role: .destructive) {
                if let item = pendingDelete {
                    store.delete(item)
                    showToast("已删除「\(item.name)」")
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) {
                pendingDelete = nil
            }
        } message: {
            Text("删除后不可恢复")
        }
        .alert("确认续费", isPresented: renewBinding) {
            Button("确认续费") {
                if let item = pendingRenew {
                    store.renew(item)
                    showToast("续费成功，已顺延一个周期")
                }
                pendingRenew = nil
            }
            Button("取消", role: .cancel) {
                pendingRenew = nil
            }
        } message: {
            Text("确定要为「\(pendingRenew?.name ?? "")」续费一个周期吗？扣费日期将从今天起重新计算。")
        }
        .onAppear {
            store.advanceAutoRenewals()
            ensureDocumentsFolder()
        }
        .onOpenURL { url in
            handleSharedTrack(url)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                store.advanceAutoRenewals()
            }
        }
    }

    /// 保证 Documents 目录存在并放一个说明文件，
    /// 这样「文件」App 的「我的 iPhone」里才会出现「IOS工具箱」文件夹
    private func ensureDocumentsFolder() {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }

        if !fm.fileExists(atPath: docs.path) {
            try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
        }

        let note = docs.appendingPathComponent("把 fit 或 gpx 文件放在这个文件夹.txt")
        guard !fm.fileExists(atPath: note.path) else { return }

        let text = """
        把佳明 / 码表导出的 .fit 或 .gpx 文件放进这个文件夹，
        然后打开「IOS工具箱」→ 地图页 → 历史记录 → 导入 →「从 App 文档目录导入」，
        会一次性把这里的轨迹文件全部导入。
        """
        try? text.data(using: .utf8)?.write(to: note, options: .atomic)
    }

    /// 从「文件」App 或别的 App 通过「共享 → IOS工具箱」打开的轨迹文件
    private func handleSharedTrack(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url) else {
            showToast("这个文件读不了")
            return
        }

        guard let (list, format) = try? TrackFileCodec.decodeFlexible(data, url: url),
              !list.isEmpty else {
            showToast("不是有效的 GPX / FIT / JSON 轨迹文件")
            return
        }

        let result = tracks.merge(list)
        tab = .map
        if result.added > 0 {
            showToast("已导入 \(result.added) 条\(format.title)轨迹")
        } else {
            showToast("这条轨迹已经存在")
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("订阅日历")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Menu {
                Button {
                    exportBackup()
                } label: {
                    Label("导出备份", systemImage: "square.and.arrow.up")
                }
                Button {
                    activeSheet = .importer
                } label: {
                    Label("导入备份", systemImage: "square.and.arrow.down")
                }
            } label: {
                Image(systemName: "ellipsis.circle.fill")
                    .font(.system(size: 25))
                    .foregroundColor(Theme.accent.opacity(0.9))
            }
            .accessibilityLabel("备份")
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var subtitle: String {
        switch tab {
        case .calendar:
            return store.items.isEmpty ? "农历 · 节气 · 放假调休" : "共 \(store.items.count) 项订阅 · 按到期日排序"
        case .weather:
            return "本地天气 · 24 小时与 7 天预报"
        case .location:
            return "经纬度 · 海拔 · 方位 · 精度"
        case .map:
            return "地图 · 实时位置 · 轨迹记录"
        case .eink:
            return "墨印相框 · 时钟校时"
        case .bms:
            return "BMS 屏幕 · 设置与固件升级"
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .calendar:
            CalendarView(items: store.items,
                         onEdit: { item in activeSheet = .editor(item) },
                         onDelete: { item in pendingDelete = item },
                         onRenew: { item in pendingRenew = item })
        case .weather:
            WeatherView(store: weather)
        case .location:
            LocationView(store: gps)
        case .map:
            MapPageView(store: tracks)
        case .eink:
            EinkHubView(clock: eink)
        case .bms:
            BMSHostView(central: $bms)
        }
    }

    // MARK: - 底栏

    private var tabBar: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.5)
            HStack(spacing: 0) {
                tabButton(target: .calendar, icon: "calendar", title: "日历")
                tabButton(target: .weather, icon: "cloud.sun", title: "天气")
                tabButton(target: .location, icon: "location.viewfinder", title: "定位")
                tabButton(target: .map, icon: "map", title: "地图")
                tabButton(target: .eink, icon: "display", title: "墨屏")
                tabButton(target: .bms, icon: "battery.100", title: "BMS")
            }
            .padding(.top, 6)
            .padding(.bottom, 2)
        }
        .background(Color(UIColor.systemBackground).ignoresSafeArea(edges: .bottom))
    }

    private func tabButton(target: AppTab, icon: String, title: String) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                tab = target
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundColor(tab == target ? Theme.accent : Color(UIColor.tertiaryLabel))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var addButton: some View {
        Button {
            activeSheet = .editor(nil)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 56, height: 56)
                .background(
                    Circle().fill(
                        LinearGradient(gradient: Gradient(colors: [Theme.accent, Theme.accentLight]),
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                    )
                )
                .shadow(color: Theme.accent.opacity(0.35), radius: 10, x: 0, y: 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加订阅")
        .padding(.trailing, 20)
        .padding(.bottom, 84)
    }

    private func toastView(text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.black.opacity(0.78)))
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.bottom, 96)
            .transition(.opacity)
            .allowsHitTesting(false)
    }

    // MARK: - 绑定

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { newValue in if !newValue { pendingDelete = nil } })
    }

    private var renewBinding: Binding<Bool> {
        Binding(get: { pendingRenew != nil }, set: { newValue in if !newValue { pendingRenew = nil } })
    }

    // MARK: - 导入导出

    private func exportBackup() {
        guard !store.items.isEmpty else {
            showToast("还没有订阅可以导出")
            return
        }
        do {
            let data = try Backup.encode(store.items)
            let name = "SubReminder-\(DateFmt.stamp.string(from: Date())).json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            activeSheet = .share(url)
        } catch {
            showToast("导出失败")
        }
    }

    private func handleImport(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let incoming = try Backup.decode(data)
            let result = store.merge(incoming)
            showToast("导入完成 · 新增 \(result.added) 项，覆盖 \(result.updated) 项")
        } catch {
            showToast("导入失败：文件格式不对")
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            toastText = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation(.easeIn(duration: 0.2)) {
                if toastText == text {
                    toastText = nil
                }
            }
        }
    }
}

import SwiftUI
import MapKit
import CoreLocation
import UIKit
import UniformTypeIdentifiers

// MARK: - 历史轨迹（按月连续卡片流）

struct TrackMonthGroup: Identifiable {
    let year: Int
    let month: Int
    let tracks: [TrackRecord]

    var id: String { "\(year)-\(month)" }

    var totalDistance: Double { tracks.reduce(0) { $0 + $1.distance } }
    var totalSeconds: Double { tracks.reduce(0) { $0 + $1.activeDuration } }
    var totalAscent: Double { tracks.reduce(0) { $0 + $1.totalAscent } }
}

struct TrackHistorySheet: View {

    @ObservedObject var store: TrackStore
    let onSelect: ([TrackRecord]) -> Void

    @Environment(\.presentationMode) private var presentationMode

    @State private var selectedYear: Int
    @State private var selectedMonth: Int
    @State private var editingID: UUID?
    @State private var editingText: String = ""
    @State private var historySheet: HistorySheet?
    @State private var notice: String?
    @State private var pendingExport: [TrackRecord] = []
    @State private var showFormatDialog = false
    @State private var selecting = false
    @State private var picked = Set<UUID>()
    @State private var pendingDelete: TrackRecord?
    @State private var pendingBatchCount = 0
    @State private var confirmingBatchDelete = false
    @State private var importing = false
    @State private var importToken = UUID()
    @StateObject private var pickerHost = FilePickerHost()

    init(store: TrackStore, onSelect: @escaping ([TrackRecord]) -> Void) {
        self.store = store
        self.onSelect = onSelect

        let calendar = Calendar.current
        let anchor = store.tracks.map { $0.startedAt }.max() ?? Date()
        let comps = calendar.dateComponents([.year, .month], from: anchor)
        _selectedYear = State(initialValue: comps.year ?? 2026)
        _selectedMonth = State(initialValue: comps.month ?? 1)
    }

    private enum HistorySheet: Identifiable {
        case share([URL])

        var id: String {
            switch self {
            case .share(let urls):
                return "share:\(urls.first?.lastPathComponent ?? UUID().uuidString)"
            }
        }
    }

    var body: some View {
        NavigationView {
            Group {
                if store.tracks.isEmpty {
                    emptyState
                } else {
                    historyList
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        presentationMode.wrappedValue.dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.primary)
                    }
                    .accessibilityLabel("关闭")
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if selecting {
                        Button(picked.count == store.tracks.count ? "取消全选" : "全选") {
                            if picked.count == store.tracks.count {
                                picked.removeAll()
                            } else {
                                picked = Set(store.tracks.map { $0.id })
                            }
                        }
                        .font(.system(size: 14, weight: .medium))
                        .disabled(store.tracks.isEmpty)

                        Button("完成") {
                            selecting = false
                            picked.removeAll()
                        }
                    } else {
                        Menu {
                            Button {
                                pickerHost.presentFiles(multiple: false, asCopy: true)
                            } label: {
                                Label("单文件导入", systemImage: "doc")
                            }
                            Button {
                                importFromPasteboard()
                            } label: {
                                Label("剪贴板导入", systemImage: "doc.on.clipboard")
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                        .accessibilityLabel("导入轨迹")

                        Button {
                            exportAll()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .disabled(store.tracks.isEmpty)
                        .accessibilityLabel("导出全部轨迹")

                        Button {
                            selecting = true
                        } label: {
                            Text("多选")
                                .font(.system(size: 14, weight: .medium))
                        }
                        .disabled(store.tracks.isEmpty)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    confirmBar
                }
            }
        }
        .sheet(item: $historySheet) { sheet in
            switch sheet {
            case .share(let urls):
                ShareSheet(items: urls)
            }
        }
        .onReceive(pickerHost.$picked) { urls in
            guard let urls = urls, !urls.isEmpty else { return }
            pickerHost.picked = nil
            consumeImport(urls)
        }
        .confirmationDialog("导出为哪种格式", isPresented: $showFormatDialog, titleVisibility: .visible) {
            Button("GPX · 通用轨迹格式") { runExport(.gpx) }
            Button("FIT · 码表 / 运动 App") { runExport(.fit) }
            Button("取消", role: .cancel) { pendingExport = [] }
        } message: {
            Text("GPX 各地图与路线工具都能读，FIT 适合 Garmin 等运动设备")
        }
        .alert(deleteAlertTitle, isPresented: deleteAlertBinding) {
            Button("删除", role: .destructive) { confirmDelete() }
            Button("取消", role: .cancel) {
                pendingDelete = nil
                confirmingBatchDelete = false
            }
        } message: {
            Text(deleteAlertMessage)
        }
        .alert("轨迹文件", isPresented: noticeBinding) {
            Button("好", role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
        .overlay(
            ZStack {
                if importing {
                    Color.black.opacity(0.14).ignoresSafeArea()
                        .onTapGesture { cancelImport() }
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在导入…")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                        Button("取消") { cancelImport() }
                            .font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 20)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(UIColor.secondarySystemBackground))
                    )
                }
            }
        )
    }

    private func cancelImport() {
        importToken = UUID()
        importing = false
    }

    // MARK: 列表

    private var historyList: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(monthGroups) { group in
                    Section {
                        monthSummary(group)
                            .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .id(group.id)

                        ForEach(group.tracks) { track in
                            trackRow(track)
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .top, spacing: 0) {
                topBar(proxy: proxy)
            }
        }
    }

    private func topBar(proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 2) {
            yearBar(proxy: proxy)
            monthTabs(proxy: proxy)
        }
        .padding(.bottom, 6)
        .background(
            Color(UIColor.systemBackground)
                .overlay(
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5),
                    alignment: .bottom
                )
        )
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "map")
                .font(.system(size: 30))
                .foregroundColor(Color(UIColor.tertiaryLabel))
            Text("还没有记录过轨迹")
                .font(.system(size: 13.5))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func yearBar(proxy: ScrollViewProxy) -> some View {
        HStack {
            Spacer()

            Menu {
                ForEach(availableYears, id: \.self) { year in
                    Button("\(year)年") {
                        selectedYear = year
                        guard let first = months(in: year).first else { return }
                        selectedMonth = first
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("\(year)-\(first)", anchor: .top)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("\(selectedYear)")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.primary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .frame(height: 40)
            }

            Spacer()
        }
        .padding(.horizontal, 14)
    }

    private func monthTabs(proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 26) {
                ForEach(months(in: selectedYear), id: \.self) { month in
                    Button {
                        selectedMonth = month
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("\(selectedYear)-\(month)", anchor: .top)
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Text("\(month)月")
                                .font(.system(size: 15, weight: selectedMonth == month ? .semibold : .regular))
                                .foregroundColor(selectedMonth == month ? .primary : .secondary)
                            Rectangle()
                                .fill(selectedMonth == month ? Theme.accent : Color.clear)
                                .frame(width: 24, height: 2.5)
                        }
                        .frame(minWidth: 34)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func monthSummary(_ group: TrackMonthGroup) -> some View {
        HStack(spacing: 0) {
            monthCell(group.month)
            summaryDivider
            summaryItem(value: "\(group.tracks.count)", caption: "次数")
            summaryDivider
            summaryItem(value: hmText(group.totalSeconds), caption: "运动时间 (h:m)")
            summaryDivider
            summaryItem(value: kmText(group.totalDistance), caption: "里程 (km)")
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 4)
        .background(cardBackground)
    }

    private func monthCell(_ month: Int) -> some View {
        VStack(spacing: 6) {
            Text("\(month)月")
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("月份")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func summaryItem(value: String, caption: String, highlight: Bool = false) -> some View {
        VStack(spacing: 6) {
            Text(value)
                .font(.system(size: 27, weight: .bold))
                .foregroundColor(highlight ? Theme.danger : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text(caption)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 34)
    }

    private var confirmBar: some View {
        HStack(spacing: 10) {
            Button {
                pendingBatchCount = picked.count
                confirmingBatchDelete = true
            } label: {
                Text(picked.isEmpty ? "删除" : "删除（\(picked.count)）")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        Capsule().fill(picked.isEmpty ? Color(UIColor.tertiaryLabel) : Theme.danger)
                    )
            }
            .buttonStyle(.plain)
            .disabled(picked.isEmpty)

            Button {
                let pickedTracks = store.tracks.filter { picked.contains($0.id) }
                guard !pickedTracks.isEmpty else { return }
                onSelect(pickedTracks)
                presentationMode.wrappedValue.dismiss()
            } label: {
                Text(picked.isEmpty ? "在地图上显示" : "地图显示（\(picked.count)）")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        Capsule().fill(picked.isEmpty ? Color(UIColor.tertiaryLabel) : Theme.accent)
                    )
            }
            .buttonStyle(.plain)
            .disabled(picked.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Rectangle()
                .fill(Color(UIColor.systemBackground))
                .overlay(Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1), alignment: .top)
                .ignoresSafeArea()
        )
    }

    private func confirmDelete() {
        if let track = pendingDelete {
            store.delete(track)
            pendingDelete = nil
        } else {
            deletePicked()
            confirmingBatchDelete = false
        }
    }

    private var deleteAlertTitle: String {
        if pendingDelete != nil { return "删除这条轨迹？" }
        return "删除这 \(pendingBatchCount) 条轨迹？"
    }

    private var deleteAlertMessage: String {
        if let track = pendingDelete {
            return "\(track.displayName)，共 \(kmText(track.distance)) km。删除后无法恢复。"
        }
        return "删除后无法恢复。"
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil || confirmingBatchDelete },
                set: { newValue in
                    if !newValue {
                        pendingDelete = nil
                        confirmingBatchDelete = false
                    }
                })
    }

    private func deletePicked() {
        let targets = store.tracks.filter { picked.contains($0.id) }
        guard !targets.isEmpty else { return }
        store.delete(targets)
        picked.removeAll()
        selecting = false
    }

    // MARK: 轨迹卡片

    @ViewBuilder
    private func trackRow(_ track: TrackRecord) -> some View {
        if selecting {
            cardBase(track)
        } else {
            cardBase(track)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDelete = track
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                .contextMenu {
                    Button {
                        startRename(track)
                    } label: {
                        Label("重命名", systemImage: "pencil")
                    }
                    Button {
                        exportSingle(track)
                    } label: {
                        Label("导出", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        pendingDelete = track
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
        }
    }

    private func cardBase(_ track: TrackRecord) -> some View {
        cardContent(track)
            .padding(12)
            .background(cardBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.accent.opacity(selecting && picked.contains(track.id) ? 0.55 : 0), lineWidth: 1.5)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if selecting {
                    togglePick(track)
                } else if editingID != track.id {
                    onSelect([track])
                    presentationMode.wrappedValue.dismiss()
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    private func cardContent(_ track: TrackRecord) -> some View {
        HStack(alignment: .top, spacing: 12) {
            TrackThumbnailView(track: track, size: 76)
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: picked.contains(track.id) ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19))
                            .foregroundColor(picked.contains(track.id) ? Theme.accent : .white)
                            .padding(4)
                            .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)
                    }
                }

            VStack(alignment: .leading, spacing: 9) {
                titleRow(track)

                if editingID != track.id {
                    if let name = track.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(name)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    metricsRow(track)
                }
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func titleRow(_ track: TrackRecord) -> some View {
        if editingID == track.id {
            HStack(spacing: 6) {
                TextField("轨迹名称", text: $editingText)
                    .font(.system(size: 14))
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit { commitRename(track) }

                Button {
                    commitRename(track)
                } label: {
                    Text("保存")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.accent)
                }
                .buttonStyle(.borderless)

                Button {
                    editingID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                }
                .buttonStyle(.borderless)
            }
        } else {
            HStack(spacing: 6) {
                Text(dateLine(track))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Text("轨迹")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.secondary)

                Spacer(minLength: 0)
            }
        }
    }

    private func metricsRow(_ track: TrackRecord) -> some View {
        HStack(spacing: 0) {
            metric("距离", kmText(track.distance))
            metric("爬升", "\(Int(track.totalAscent.rounded())) m")
            metric("均速", speedText(track.averageSpeed))
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 数据

    private var monthGroups: [TrackMonthGroup] {
        let calendar = Calendar.current
        var buckets: [String: (year: Int, month: Int, tracks: [TrackRecord])] = [:]

        for track in store.tracks {
            let comps = calendar.dateComponents([.year, .month], from: track.startedAt)
            let year = comps.year ?? 0
            let month = comps.month ?? 0
            let key = "\(year)-\(month)"
            var bucket = buckets[key] ?? (year, month, [])
            bucket.tracks.append(track)
            buckets[key] = bucket
        }

        return buckets.values
            .map { TrackMonthGroup(year: $0.year,
                                   month: $0.month,
                                   tracks: $0.tracks.sorted { $0.startedAt > $1.startedAt }) }
            .sorted { $0.year == $1.year ? $0.month > $1.month : $0.year > $1.year }
    }

    private var availableYears: [Int] {
        Array(Set(monthGroups.map { $0.year })).sorted(by: >)
    }

    private func months(in year: Int) -> [Int] {
        monthGroups.filter { $0.year == year }.map { $0.month }.sorted()
    }

    private func dateLine(_ track: TrackRecord) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: track.startedAt)

        let hour = Calendar.current.component(.hour, from: track.startedAt)
        let period: String
        switch hour {
        case 0..<6: period = "凌晨"
        case 6..<12: period = "上午"
        case 12..<18: period = "下午"
        default: period = "晚上"
        }
        return "\(day) \(period)"
    }

    private func kmText(_ meters: Double) -> String {
        String(format: "%.1f", meters / 1000)
    }

    private func hmText(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return String(format: "%d:%02d", hours, minutes)
    }

    private func speedText(_ metersPerSecond: Double) -> String {
        String(format: "%.1f km/h", metersPerSecond * 3.6)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color(UIColor.secondarySystemBackground).opacity(0.97))
    }

    // MARK: 交互

    private var noticeBinding: Binding<Bool> {
        Binding(get: { notice != nil },
                set: { if !$0 { notice = nil } })
    }

    private func togglePick(_ track: TrackRecord) {
        if picked.contains(track.id) {
            picked.remove(track.id)
        } else {
            picked.insert(track.id)
        }
    }

    private func startRename(_ track: TrackRecord) {
        editingText = track.name ?? ""
        editingID = track.id
    }

    private func commitRename(_ track: TrackRecord) {
        store.rename(track, to: editingText)
        editingID = nil
        editingText = ""
    }

    // MARK: 轨迹文件

    private func exportAll() {
        guard !store.tracks.isEmpty else {
            notice = "还没有轨迹可以导出"
            return
        }
        pendingExport = store.tracks
        showFormatDialog = true
    }

    private func exportSingle(_ track: TrackRecord) {
        pendingExport = [track]
        showFormatDialog = true
    }

    private func runExport(_ format: TrackFileFormat) {
        let list = pendingExport
        pendingExport = []
        guard !list.isEmpty else { return }

        do {
            let urls = try makeExportFiles(list, format: format)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                historySheet = .share(urls)
            }
        } catch {
            notice = "导出失败，请重试"
        }
    }

    private func makeExportFiles(_ list: [TrackRecord], format: TrackFileFormat) throws -> [URL] {
        let stampText = stamp()

        // FIT 一个文件只能装一条活动，多条就拆成多个文件
        if format == .fit && list.count > 1 {
            var urls: [URL] = []
            for (index, track) in list.enumerated() {
                let data = try TrackFileCodec.encode([track], format: .fit)
                let name = "IOS工具箱-轨迹-\(stampText)-\(index + 1).fit"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try data.write(to: url, options: .atomic)
                urls.append(url)
            }
            return urls
        }

        let data = try TrackFileCodec.encode(list, format: format)
        let baseName: String
        if list.count == 1 {
            baseName = "IOS工具箱-\(safeName(list[0].displayName))"
        } else {
            baseName = "IOS工具箱-轨迹"
        }
        let name = "\(baseName)-\(stampText).\(format.rawValue)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return [url]
    }

    private func safeName(_ text: String) -> String {
        text.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
    }

    private func consumeImport(_ urls: [URL]) {
        historySheet = nil
        guard !urls.isEmpty else { return }

        let token = UUID()
        importToken = token
        importing = true

        DispatchQueue.global(qos: .userInitiated).async {
            var allTracks: [TrackRecord] = []
            var formats: [String] = []
            var failed = 0
            var fileCount = 0

            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }

                // 选的是文件夹时，把里面的轨迹文件全部展开
                var targets: [URL] = []
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDirectory {
                    let items = (try? FileManager.default.contentsOfDirectory(at: url,
                                                                              includingPropertiesForKeys: nil,
                                                                              options: [.skipsHiddenFiles])) ?? []
                    targets = items.filter {
                        ["fit", "gpx", "json"].contains($0.pathExtension.lowercased())
                    }
                } else {
                    targets = [url]
                }
                fileCount += targets.count

                for file in targets {
                    guard let data = Self.readFileData(file) else {
                        failed += 1
                        continue
                    }

                    var format = TrackFileFormat.detect(file)
                    var incoming: [TrackRecord]? = try? TrackFileCodec.decode(data, format: format)

                    if incoming == nil {
                        // 扩展名不对时按内容再猜一次
                        if Self.sniffGPX(data) {
                            format = .gpx
                            incoming = try? TrackFileCodec.decode(data, format: .gpx)
                        } else if Self.sniffFIT(data) {
                            format = .fit
                            incoming = try? TrackFileCodec.decode(data, format: .fit)
                        }
                    }

                    guard let tracks = incoming, !tracks.isEmpty else {
                        failed += 1
                        continue
                    }

                    allTracks.append(contentsOf: tracks)
                    if !formats.contains(format.title) { formats.append(format.title) }
                }
            }

            DispatchQueue.main.async {
                guard importToken == token else { return }

                // 所有文件一次性合并，避免每导入一个文件就全量写一次磁盘
                let result = store.merge(allTracks)
                importing = false

                var parts: [String] = []
                if result.added > 0 { parts.append("新增 \(result.added) 条") }
                if result.skipped > 0 { parts.append("重复跳过 \(result.skipped) 条") }
                if failed > 0 { parts.append("失败 \(failed) 个文件") }

                if parts.isEmpty {
                    notice = "没有导入任何轨迹"
                } else {
                    let formatText = formats.isEmpty ? "" : "（\(formats.joined(separator: " / "))）"
                    notice = "导入完成\(formatText)：共 \(fileCount) 个文件，" + parts.joined(separator: "，")
                }
            }
        }
    }

    private func importFromPasteboard() {
        let providers = UIPasteboard.general.itemProviders
        guard !providers.isEmpty else {
            notice = "剪贴板是空的。\n在「文件」里长按或选中多个轨迹文件 →「拷贝」，再回这里导入。"
            return
        }

        let token = UUID()
        importToken = token
        importing = true

        DispatchQueue.global(qos: .userInitiated).async {
            var urls: [URL] = []
            for provider in providers {
                guard let url = Self.resolveFileURL(from: provider, timeout: 8) else { continue }
                if ["fit", "gpx", "json"].contains(url.pathExtension.lowercased()) {
                    urls.append(url)
                }
            }

            DispatchQueue.main.async {
                guard importToken == token else { return }
                importing = false
                if urls.isEmpty {
                    notice = "剪贴板里没有可导入的轨迹文件。\n只认 .fit / .gpx / .json，在「文件」里选中后点「拷贝」。"
                } else {
                    consumeImport(urls)
                }
            }
        }
    }

    /// 逐个解析剪贴板条目，带超时，避免某个 provider 不回调把整个流程挂死
    private static func resolveFileURL(from provider: NSItemProvider, timeout: TimeInterval) -> URL? {
        let candidates = [UTType.fileURL.identifier, "public.file-url", UTType.item.identifier]
        guard let type = candidates.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else {
            return nil
        }

        let semaphore = DispatchSemaphore(value: 0)
        let holder = URLHolder()
        provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
            if let value = item as? URL {
                holder.value = value
            } else if let value = item as? NSURL {
                holder.value = value as URL
            } else if let value = item as? Data {
                holder.value = URL(dataRepresentation: value, relativeTo: nil)
            }
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + timeout)
        return holder.value
    }

    private static func readFileData(_ url: URL) -> Data? {
        // 不用 NSFileCoordinator：在 File Provider 目录上它会长时间阻塞
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try? Data(contentsOf: url, options: [.mappedIfSafe])
    }

    private static func sniffGPX(_ data: Data) -> Bool {
        guard let text = String(data: data.prefix(512), encoding: .utf8) else { return false }
        return text.contains("<gpx")
    }

    private static func sniffFIT(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(14))
        guard bytes.count >= 12 else { return false }
        return bytes[8] == 0x2E && bytes[9] == 0x46 && bytes[10] == 0x49 && bytes[11] == 0x54
    }

    private func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        return f.string(from: Date())
    }
}

// MARK: - 剪贴板条目解析

private final class URLHolder {
    var value: URL?
}

// MARK: - 轨迹缩略图

final class TrackThumbnailCache {

    static let shared = TrackThumbnailCache()

    private var images: [String: UIImage] = [:]
    private var inFlight: Set<String> = []
    private let lock = NSLock()

    let queue = DispatchQueue(label: "com.ciyohiz.track.thumbnail", qos: .userInitiated)

    func cached(_ key: String) -> UIImage? {
        lock.lock(); defer { lock.unlock() }
        return images[key]
    }

    func store(_ image: UIImage, for key: String) {
        lock.lock(); defer { lock.unlock() }
        images[key] = image
        inFlight.remove(key)
    }

    func begin(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if images[key] != nil || inFlight.contains(key) { return false }
        inFlight.insert(key)
        return true
    }

    func fail(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        inFlight.remove(key)
    }
}

struct TrackThumbnailView: View {

    let track: TrackRecord
    let size: CGFloat

    @State private var image: UIImage?
    @State private var failed = false

    private var key: String {
        "\(track.id.uuidString)-\(Int(size))"
    }

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if failed {
                Image(systemName: "map")
                    .font(.system(size: 20))
                    .foregroundColor(Color(UIColor.tertiaryLabel))
            } else {
                ProgressView()
                    .scaleEffect(0.7)
            }
        }
        .frame(width: size, height: size)
        .background(Color(UIColor.systemGray5))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onAppear(perform: load)
    }

    private func load() {
        if let cached = TrackThumbnailCache.shared.cached(key) {
            image = cached
            return
        }
        guard TrackThumbnailCache.shared.begin(key) else { return }

        let points = track.points.map { $0.mapCoordinate }
        guard points.count >= 2 else {
            TrackThumbnailCache.shared.fail(key)
            failed = true
            return
        }

        let options = MKMapSnapshotter.Options()
        options.region = boundingRegion(points)
        options.size = CGSize(width: size * 2, height: size * 2)
        options.mapType = .standard
        options.showsBuildings = false
        options.pointOfInterestFilter = .excludingAll

        let snapshotter = MKMapSnapshotter(options: options)
        snapshotter.start(with: TrackThumbnailCache.shared.queue) { snapshot, _ in
            DispatchQueue.main.async {
                guard let snapshot = snapshot else {
                    TrackThumbnailCache.shared.fail(key)
                    failed = true
                    return
                }
                let drawn = renderTrack(on: snapshot, points: points)
                TrackThumbnailCache.shared.store(drawn, for: key)
                image = drawn
            }
        }
    }

    private func boundingRegion(_ points: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let latitudes = points.map { $0.latitude }
        let longitudes = points.map { $0.longitude }

        let minLat = latitudes.min() ?? 0
        let maxLat = latitudes.max() ?? 0
        let minLon = longitudes.min() ?? 0
        let maxLon = longitudes.max() ?? 0

        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.4, 0.002),
                                    longitudeDelta: max((maxLon - minLon) * 1.4, 0.002))
        return MKCoordinateRegion(center: center, span: span)
    }

    private func renderTrack(on snapshot: MKMapSnapshotter.Snapshot,
                             points: [CLLocationCoordinate2D]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = snapshot.image.scale
        let renderer = UIGraphicsImageRenderer(size: snapshot.image.size, format: format)

        return renderer.image { _ in
            snapshot.image.draw(at: .zero)

            let path = UIBezierPath()
            var started = false
            for coordinate in points {
                let point = snapshot.point(for: coordinate)
                if started {
                    path.addLine(to: point)
                } else {
                    path.move(to: point)
                    started = true
                }
            }
            path.lineWidth = 2.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            UIColor(red: 0.36, green: 0.33, blue: 0.85, alpha: 1).setStroke()
            path.stroke()
        }
    }
}

import SwiftUI
import MapKit
import CoreLocation
import UIKit
import UniformTypeIdentifiers

// MARK: - 轨迹数据

struct TrackPoint: Codable {
    var latitude: Double
    var longitude: Double
    var altitude: Double
    var timestamp: Date

    /// 原始 GPS 坐标（WGS-84），用于存储和距离计算
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// 喂给 MKMapView 的坐标（国内已纠偏为 GCJ-02）
    var mapCoordinate: CLLocationCoordinate2D {
        ChinaCoordinate.toMap(coordinate)
    }
}

struct TrackRecord: Codable, Identifiable {
    var id: UUID
    var startedAt: Date
    var endedAt: Date
    var points: [TrackPoint]
    var distance: Double
    /// 用户起的名字，旧数据没有这个字段
    var name: String?
    /// 记录过程中累计暂停的秒数，旧数据没有这个字段
    var paused: TimeInterval? = nil

    /// 实际运动时长（扣掉暂停）
    var activeDuration: TimeInterval {
        max(endedAt.timeIntervalSince(startedAt) - (paused ?? 0), 0)
    }
}

/// 轨迹导出文件的包装格式
struct TrackExport: Codable {
    var app: String
    var kind: String
    var version: Int
    var exportedAt: Date
    var tracks: [TrackRecord]
}

// MARK: - 轨迹统计（全部由采样点推导，旧记录同样有值）

extension TrackRecord {

    var displayName: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return "\(formatter.string(from: startedAt)) 的轨迹"
    }

    /// 逐段位移 / 时间差，取最大瞬时速度（m/s）
    var peakSpeed: Double {
        guard points.count >= 2 else { return 0 }
        var peak: Double = 0
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let gap = current.timestamp.timeIntervalSince(previous.timestamp)
            guard gap > 0, gap <= 30 else { continue }
            let from = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
            let to = CLLocation(latitude: current.latitude, longitude: current.longitude)
            let step = to.distance(from: from)
            let speed = step / gap
            if speed < 60 { peak = max(peak, speed) }
        }
        return peak
    }

    /// 累计上升：只累计大于 1 米的爬升，过滤海拔抖动
    var totalAscent: Double {
        guard points.count >= 2 else { return 0 }
        var ascent: Double = 0
        for index in 1..<points.count {
            let delta = points[index].altitude - points[index - 1].altitude
            if delta > 1 {
                ascent += delta
            }
        }
        return ascent
    }

    var altitudeLow: Double? {
        points.map { $0.altitude }.min()
    }

    var altitudeHigh: Double? {
        points.map { $0.altitude }.max()
    }

    var averageSpeed: Double {
        let seconds = activeDuration
        guard seconds > 1 else { return 0 }
        return distance / seconds
    }

    /// 判重：同一段跑步，开始时间接近且点数一致
    func isSameRun(as other: TrackRecord) -> Bool {
        abs(startedAt.timeIntervalSince(other.startedAt)) < 3
            && points.count == other.points.count
    }
}

// MARK: - 轨迹记录

struct TrackMonthSummary: Identifiable {
    let title: String
    let distance: Double
    let count: Int

    var id: String { title }
}

final class TrackStore: NSObject, ObservableObject {

    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var points: [TrackPoint] = []
    @Published private(set) var distance: Double = 0
    @Published private(set) var startedAt: Date?
    @Published private(set) var speed: Double = 0
    @Published private(set) var tracks: [TrackRecord] = []
    @Published private(set) var selectedTracks: [TrackRecord] = []
    @Published private(set) var revision = 0
    @Published private(set) var lastError: String?
    /// 骑行模式：GPS 速度超过 60 km/h 的点视为异常，不记录
    @Published var cyclingMode: Bool = UserDefaults.standard.bool(forKey: "track.cyclingMode") {
        didSet { UserDefaults.standard.set(cyclingMode, forKey: "track.cyclingMode") }
    }

    private let manager = CLLocationManager()
    private var lastAccepted: CLLocation?
    private var pendingStart = false
    private var didAskAlways = false
    /// 本次暂停开始的时刻，暂停中才有值
    private var pausedAt: Date?
    /// 本次记录已累计的暂停秒数
    private var pausedTotal: TimeInterval = 0

    /// 单条选中时用于详情卡
    var selectedTrack: TrackRecord? {
        selectedTracks.count == 1 ? selectedTracks[0] : nil
    }

    var displayedPoints: [TrackPoint] {
        if isRecording { return points }
        return selectedTracks.flatMap { $0.points }
    }

    var elapsed: TimeInterval {
        guard let start = startedAt else { return 0 }
        let now = Date()
        var paused = pausedTotal
        if let at = pausedAt { paused += now.timeIntervalSince(at) }
        return max(now.timeIntervalSince(start) - paused, 0)
    }

    var averageSpeed: Double {
        let seconds = elapsed
        guard seconds > 1 else { return 0 }
        return distance / seconds
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        loadTracks()
    }

    // MARK: 记录控制

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func startRecording() {
        let status = manager.authorizationStatus
        switch status {
        case .denied, .restricted:
            lastError = "定位权限未开启，无法记录轨迹"
            return
        case .notDetermined:
            pendingStart = true
            manager.requestWhenInUseAuthorization()
            return
        default:
            break
        }

        // 锁屏继续记录需要「始终允许」，只在第一次开始记录时问一次
        if status == .authorizedWhenInUse && !didAskAlways {
            didAskAlways = true
            manager.requestAlwaysAuthorization()
        }

        begin()
    }

    private func begin() {
        points = []
        distance = 0
        speed = 0
        lastAccepted = nil
        startedAt = Date()
        selectedTracks = []
        isRecording = true
        isPaused = false
        pausedAt = nil
        pausedTotal = 0
        lastError = nil
        revision += 1

        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
    }

    /// 暂停记录：停止取点、停止计时，已记录的轨迹保留
    func pauseRecording() {
        guard isRecording, !isPaused else { return }
        pausedAt = Date()
        isPaused = true
        speed = 0
        manager.stopUpdatingLocation()
        revision += 1
    }

    /// 继续记录：恢复取点和计时，从上一个有效点接着画
    func resumeRecording() {
        guard isRecording, isPaused else { return }
        if let at = pausedAt {
            pausedTotal += Date().timeIntervalSince(at)
        }
        pausedAt = nil
        isPaused = false
        // 暂停期间位置早就变了，别拿恢复后的第一个点和暂停前的点算距离
        lastAccepted = nil
        manager.startUpdatingLocation()
        revision += 1
    }

    func stopRecording() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        // 暂停中直接结束，把这一段暂停也算进暂停时长
        if let at = pausedAt {
            pausedTotal += Date().timeIntervalSince(at)
            pausedAt = nil
        }
        isPaused = false
        isRecording = false
        pendingStart = false

        guard let start = startedAt, points.count >= 2 else {
            points = []
            startedAt = nil
            pausedTotal = 0
            revision += 1
            return
        }

        let record = TrackRecord(id: UUID(),
                                 startedAt: start,
                                 endedAt: Date(),
                                 points: points,
                                 distance: distance,
                                 name: nil,
                                 paused: pausedTotal > 1 ? pausedTotal : nil)
        tracks.insert(record, at: 0)
        selectedTracks = [record]
        startedAt = nil
        pausedTotal = 0
        saveTracks()
        revision += 1
    }

    func select(_ track: TrackRecord?) {
        selectedTracks = track.map { [$0] } ?? []
        revision += 1
    }

    func selectMany(_ list: [TrackRecord]) {
        selectedTracks = list
        revision += 1
    }

    func clearSelection() {
        selectedTracks = []
        revision += 1
    }

    func rename(_ track: TrackRecord, to newName: String) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        tracks[index].name = trimmed.isEmpty ? nil : trimmed

        if let slot = selectedTracks.firstIndex(where: { $0.id == track.id }) {
            selectedTracks[slot].name = tracks[index].name
        }
        saveTracks()
        revision += 1
    }

    func delete(at offsets: IndexSet) {
        let removed = offsets.compactMap { index -> TrackRecord? in
            guard index < tracks.count else { return nil }
            return tracks[index]
        }
        tracks.remove(atOffsets: offsets)

        let removedIDs = Set(removed.map { $0.id })
        selectedTracks.removeAll { removedIDs.contains($0.id) }

        saveTracks()
        revision += 1
    }

    func delete(_ track: TrackRecord) {
        tracks.removeAll { $0.id == track.id }
        selectedTracks.removeAll { $0.id == track.id }
        saveTracks()
        revision += 1
    }

    /// 一次删多条，只写一次磁盘
    func delete(_ targets: [TrackRecord]) {
        guard !targets.isEmpty else { return }
        let ids = Set(targets.map { $0.id })
        tracks.removeAll { ids.contains($0.id) }
        selectedTracks.removeAll { ids.contains($0.id) }
        saveTracks()
        revision += 1
    }

    /// 按月汇总：月份倒序
    var monthlySummary: [TrackMonthSummary] {
        let calendar = Calendar.current
        var buckets: [Date: (Double, Int)] = [:]

        for track in tracks {
            var comps = calendar.dateComponents([.year, .month], from: track.startedAt)
            comps.day = 1
            guard let monthStart = calendar.date(from: comps) else { continue }
            var bucket = buckets[monthStart] ?? (0, 0)
            bucket.0 += track.distance
            bucket.1 += 1
            buckets[monthStart] = bucket
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月"

        return buckets
            .sorted { $0.key > $1.key }
            .map { TrackMonthSummary(title: formatter.string(from: $0.key),
                                     distance: $0.value.0,
                                     count: $0.value.1) }
    }

    // MARK: 导入导出

    /// 合并一批轨迹，按内部 ID 或（起始时间 + 点数）判重
    @discardableResult
    func merge(_ incoming: [TrackRecord]) -> (added: Int, skipped: Int) {
        var added = 0
        var skipped = 0
        for track in incoming {
            if tracks.contains(where: { $0.id == track.id || $0.isSameRun(as: track) }) {
                skipped += 1
            } else {
                tracks.append(track)
                added += 1
            }
        }

        if added > 0 {
            tracks.sort { $0.startedAt > $1.startedAt }
            saveTracks()
            revision += 1
        }
        return (added, skipped)
    }

    @discardableResult
    func importTracks(from data: Data) throws -> (added: Int, skipped: Int) {
        let incoming = try TrackFileCodec.decode(data, format: .json)
        return merge(incoming)
    }

    // MARK: 落盘

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SubReminder", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("tracks.json")
    }

    private func loadTracks() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let saved = try? decoder.decode([TrackRecord].self, from: data) {
            tracks = saved
        }
    }

    private let saveQueue = DispatchQueue(label: "com.ciyohiz.track.save", qos: .utility)

    private func saveTracks() {
        let snapshot = tracks
        let url = fileURL
        // 编码和写盘放到后台，几万点的轨迹不会卡住主线程
        saveQueue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}

extension TrackStore: CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard pendingStart else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            pendingStart = false
            begin()
        case .denied, .restricted:
            pendingStart = false
            lastError = "定位权限未开启，无法记录轨迹"
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isRecording, !isPaused else { return }
        // 骑行模式上限：60 km/h
        let speedLimit = 60.0 / 3.6

        for location in locations {
            guard location.horizontalAccuracy > 0, location.horizontalAccuracy <= 50 else { continue }
            // 丢弃冷启动带回来的缓存旧点，避免轨迹开头突然跳一下
            guard abs(location.timestamp.timeIntervalSinceNow) <= 10 else { continue }

            if cyclingMode {
                // GPS 自己报的速度超限，直接丢掉这个点
                if location.speed >= 0, location.speed > speedLimit { continue }
                // GPS 没给速度时，用和上一个有效点的位移推算
                if let last = lastAccepted {
                    let gap = location.timestamp.timeIntervalSince(last.timestamp)
                    if gap > 0, location.distance(from: last) / gap > speedLimit { continue }
                }
            }

            if let last = lastAccepted {
                let delta = location.distance(from: last)
                let gap = location.timestamp.timeIntervalSince(last.timestamp)
                if delta < 2 && gap < 3 { continue }
                // 位移速度超过 60 m/s 视为定位跳点，不采信
                if gap > 0, delta / gap > 60 { continue }
                distance += delta
            }

            lastAccepted = location
            points.append(TrackPoint(latitude: location.coordinate.latitude,
                                     longitude: location.coordinate.longitude,
                                     altitude: location.altitude,
                                     timestamp: location.timestamp))
            speed = max(location.speed, 0)
            revision += 1
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let clError = error as? CLError, clError.code == .denied {
            lastError = "定位权限未开启，无法记录轨迹"
            isRecording = false
            isPaused = false
            pausedAt = nil
            pausedTotal = 0
        }
    }
}

// MARK: - 地图控制器

final class MapController: ObservableObject {
    weak var map: MKMapView?

    func recenter() {
        guard let map = map else { return }
        map.setUserTrackingMode(.follow, animated: true)
    }

    func fit(_ points: [TrackPoint]) {
        guard let map = map, points.count > 1 else { return }

        var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0
        for point in points {
            let mapped = point.mapCoordinate
            minLat = min(minLat, mapped.latitude)
            maxLat = max(maxLat, mapped.latitude)
            minLon = min(minLon, mapped.longitude)
            maxLon = max(maxLon, mapped.longitude)
        }

        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                           longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.5, 0.0025),
                                    longitudeDelta: max((maxLon - minLon) * 1.5, 0.0025))

        map.setUserTrackingMode(.none, animated: false)
        map.setRegion(MKCoordinateRegion(center: center, span: span), animated: true)
    }
}

// MARK: - 地图页

struct MapPageView: View {

    private enum MapSheet: String, Identifiable {
        case history
        case location
        var id: String { rawValue }
    }

    @ObservedObject var store: TrackStore
    @ObservedObject var gps: GPSStore
    @StateObject private var controller = MapController()

    @State private var activeSheet: MapSheet?
    @State private var confirmingStart = false
    @State private var toastText: String?
    /// 系统指南针在屏幕上的顶边 y，用来让右侧按钮行与它严格顶部对齐
    @State private var compassTop: CGFloat?

    var body: some View {
        ZStack(alignment: .bottom) {
            TrackMapView(store: store, controller: controller) { y in
                DispatchQueue.main.async {
                    if compassTop != y { compassTop = y }
                }
            }

            TimelineView(.periodic(from: Date(), by: 1)) { _ in
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        topOverlay
                        Spacer(minLength: 0)
                        statsCard
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, topInset(overlayTop: geo.frame(in: .global).minY))
                    .padding(.bottom, 12)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                }
            }

            if let text = toastText {
                toastView(text)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .history:
                TrackHistorySheet(store: store) { picked in
                    store.selectMany(picked)
                    let allPoints = picked.flatMap { $0.points }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        controller.fit(allPoints)
                    }
                }
            case .location:
                LocationView(store: gps, onClose: { activeSheet = nil })
            }
        }
        .alert("开始记录轨迹？", isPresented: $confirmingStart) {
            Button("开始记录") {
                beginRecording()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将从当前位置开始记录骑行轨迹，使用 GPS 定位绘制路线。")
        }
    }

    // MARK: 顶部浮层

    /// 按钮行顶边相对浮层顶边要下压多少：直接取系统指南针的真实位置相减
    private func topInset(overlayTop: CGFloat) -> CGFloat {
        guard let compassTop = compassTop else { return 10 }
        return max(0, compassTop - overlayTop)
    }

    /// 右上角一排按钮，从右往左：系统指南针、定位、定位信息、历史轨迹、骑行记录
    private var topOverlay: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            circleButton(store.isRecording ? "stop.fill" : "record.circle",
                         tint: store.isRecording ? Theme.danger : Theme.accent) {
                handleRecordIconTap()
            }
            .accessibilityLabel(store.isRecording ? "结束并保存轨迹" : "开始记录轨迹")

            circleButton("clock.arrow.circlepath") { activeSheet = .history }
                .accessibilityLabel("历史轨迹")

            circleButton("exclamationmark.circle.fill") { activeSheet = .location }
                .accessibilityLabel("定位信息")

            circleButton("location.fill") { controller.recenter() }
                .accessibilityLabel("回到当前位置")

            // 给 MKMapView 自带的指南针留位置，它会随地图旋转显示当前朝向
            Color.clear
                .frame(width: 44, height: 46)
        }
    }

    private func circleButton(_ icon: String,
                              tint: Color = Theme.accent,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 46, height: 46)
                .background(
                    Circle()
                        .fill(Color(UIColor.secondarySystemBackground).opacity(0.97))
                        .shadow(color: .black.opacity(0.18), radius: 5, x: 0, y: 2)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: 底部数据卡

    @ViewBuilder
    private var statsCard: some View {
        if store.isRecording {
            recordingCard
        } else if store.selectedTracks.count == 1, let track = store.selectedTrack {
            detailCard(track)
        } else if store.selectedTracks.count > 1 {
            multiCard(store.selectedTracks)
        }
    }

    private var recordingCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "bicycle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(store.cyclingMode ? Theme.accent : Color(UIColor.tertiaryLabel))
                Text("骑行模式")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.primary)
                Text(store.cyclingMode ? "超 60 km/h 的点自动丢弃" : "不做速度过滤")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Toggle("", isOn: $store.cyclingMode)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                    .scaleEffect(0.82)
            }

            HStack(spacing: 0) {
                statItem("距离", distanceText(store.distance))
                statDivider
                statItem("时长", durationText(currentDuration))
                statDivider
                statItem("均速", speedText(currentAverageSpeed))
                statDivider
                statItem("点数", "\(store.points.count)")
            }

            HStack(spacing: 10) {
                if store.isRecording {
                    Button {
                        if store.isPaused {
                            store.resumeRecording()
                        } else {
                            store.pauseRecording()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: store.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 13, weight: .semibold))
                            Text(store.isPaused ? "继续记录" : "暂停")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundColor(store.isPaused ? .white : Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            Capsule()
                                .fill(store.isPaused ? Theme.accent : Theme.accent.opacity(0.12))
                        )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    handleRecordButton()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: store.isRecording ? "stop.fill" : "record.circle")
                            .font(.system(size: 14, weight: .semibold))
                        Text(store.isRecording ? "结束并保存" : "开始记录轨迹")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        Capsule().fill(store.isRecording ? Theme.danger : Theme.accent)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(15)
        .background(cardBackground)
    }

    private func multiCard(_ list: [TrackRecord]) -> some View {
        let totalDistance = list.reduce(0) { $0 + $1.distance }
        let totalDuration = list.reduce(0) { $0 + $1.activeDuration }
        let totalAscent = list.reduce(0) { $0 + $1.totalAscent }
        let totalPoints = list.reduce(0) { $0 + $1.points.count }

        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("已选 \(list.count) 条轨迹")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)

                Spacer(minLength: 0)

                Button {
                    store.clearSelection()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 0) {
                statItem("总距离", distanceText(totalDistance))
                statDivider
                statItem("总时长", durationText(totalDuration))
                statDivider
                statItem("累计上升", ascentText(totalAscent))
                statDivider
                statItem("点数", "\(totalPoints)")
            }

            Text(list.map { $0.displayName }.joined(separator: "、"))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(15)
        .background(cardBackground)
    }

    private func detailCard(_ track: TrackRecord) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(track.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 0)

                Button {
                    store.select(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 0) {
                statItem("距离", distanceText(track.distance))
                statDivider
                statItem("时长", durationText(track.activeDuration))
                statDivider
                statItem("均速", speedText(track.averageSpeed))
                statDivider
                statItem("最高", speedText(track.peakSpeed))
            }

            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)

            HStack(spacing: 0) {
                statItem("累计上升", ascentText(track.totalAscent))
                statDivider
                statItem("海拔", altitudeRangeText(track))
                statDivider
                statItem("点数", "\(track.points.count)")
            }

            Text(timeRangeText(track))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(15)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color(UIColor.secondarySystemBackground).opacity(0.97))
            .shadow(color: Color.black.opacity(0.12), radius: 12, x: 0, y: 4)
    }

    private func ascentText(_ meters: Double) -> String {
        if meters < 1 { return "0 m" }
        return String(format: "%.0f m", meters)
    }

    private func altitudeRangeText(_ track: TrackRecord) -> String {
        guard let low = track.altitudeLow, let high = track.altitudeHigh else { return "--" }
        // 全为 0 说明文件里没有海拔字段（FIT 缺失值 / GPX 无 <ele>），不要显示成 0–0 m
        if abs(low) < 0.5 && abs(high) < 0.5 { return "无海拔数据" }
        return String(format: "%.0f–%.0f m", low, high)
    }

    private func timeRangeText(_ track: TrackRecord) -> String {
        let start = DateFormatter()
        start.locale = Locale(identifier: "zh_CN")
        start.dateFormat = "M月d日 HH:mm:ss"

        let end = DateFormatter()
        end.locale = Locale(identifier: "zh_CN")
        end.dateFormat = Calendar.current.isDate(track.startedAt, inSameDayAs: track.endedAt)
            ? "HH:mm:ss"
            : "M月d日 HH:mm:ss"

        return "\(start.string(from: track.startedAt)) → \(end.string(from: track.endedAt))"
    }

    /// 顶部记录图标：没记录时先弹窗确认，记录中直接结束保存
    private func handleRecordIconTap() {
        if store.isRecording {
            handleRecordButton()
        } else {
            confirmingStart = true
        }
    }

    private func handleRecordButton() {
        if store.isRecording {
            store.stopRecording()
            let saved = store.displayedPoints
            if saved.count >= 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    controller.fit(saved)
                }
                showToast("已保存轨迹")
            } else {
                showToast("距离太短，未保存")
            }
        } else {
            beginRecording()
        }
    }

    private func beginRecording() {
        store.startRecording()
        controller.recenter()
        if let error = store.lastError {
            showToast(error)
        }
    }

    private var currentDuration: TimeInterval {
        if store.isRecording { return store.elapsed }
        guard let track = store.selectedTrack else { return 0 }
        return track.activeDuration
    }

    private var currentAverageSpeed: Double {
        if store.isRecording {
            return store.averageSpeed
        }
        guard let track = store.selectedTrack else { return 0 }
        return track.averageSpeed
    }

    private var currentPointCount: Int {
        store.isRecording ? store.points.count : (store.selectedTrack?.points.count ?? 0)
    }
    private func statItem(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(title)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 24)
    }

    // MARK: 格式化

    private func distanceText(_ meters: Double) -> String {
        if meters < 1000 {
            return String(format: "%.0f m", meters)
        }
        return String(format: "%.2f km", meters / 1000)
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private func speedText(_ metersPerSecond: Double) -> String {
        String(format: "%.1f km/h", metersPerSecond * 3.6)
    }

    // MARK: 提示

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            toastText = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.easeIn(duration: 0.2)) {
                if toastText == text {
                    toastText = nil
                }
            }
        }
    }

    private func toastView(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.black.opacity(0.78)))
            .padding(.bottom, 150)
            .transition(.opacity)
            .allowsHitTesting(false)
    }
}

// MARK: - MKMapView 包装

/// 每次布局结束都把系统指南针的顶边位置报出来，供 SwiftUI 精确对齐
final class CompassAwareMapView: MKMapView {

    var onCompassChange: ((CGFloat?) -> Void)?
    private var lastReported: CGFloat?

    override func layoutSubviews() {
        super.layoutSubviews()
        // 指南针的 frame 由地图自身在布局阶段设置，延后一拍再取更准
        DispatchQueue.main.async { [weak self] in
            self?.reportCompass()
        }
    }

    func reportCompass() {
        guard let compass = findCompass(in: self, depth: 0) else {
            deliver(nil)
            return
        }
        let rect = compass.convert(compass.bounds, to: nil)
        deliver(rect.minY)
    }

    private func deliver(_ y: CGFloat?) {
        if let a = y, let b = lastReported, abs(a - b) < 0.5 { return }
        if y == nil && lastReported == nil { return }
        lastReported = y
        onCompassChange?(y)
    }

    private func findCompass(in view: UIView, depth: Int) -> UIView? {
        guard depth <= 3 else { return nil }
        for sub in view.subviews {
            let name = String(describing: type(of: sub))
            if name.contains("Compass") && sub.bounds.width > 1 && sub.bounds.height > 1 {
                return sub
            }
            if let found = findCompass(in: sub, depth: depth + 1) {
                return found
            }
        }
        return nil
    }
}

struct TrackMapView: UIViewRepresentable {

    let store: TrackStore
    let controller: MapController
    /// 回调系统指南针（MKCompassView）的顶边 y（窗口坐标），nil 表示暂时没找到
    var onCompassTop: (CGFloat?) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = CompassAwareMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = true
        map.isRotateEnabled = true
        map.isPitchEnabled = false
        map.setUserTrackingMode(.follow, animated: false)
        map.onCompassChange = { [weak coordinator = context.coordinator] y in
            coordinator?.publishCompassTop(y)
        }
        context.coordinator.map = map
        controller.map = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onCompassTop = onCompassTop
        context.coordinator.sync(map: map,
                                 tracks: store.selectedTracks,
                                 livePoints: store.isRecording ? store.points : nil,
                                 revision: store.revision)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {

        weak var map: MKMapView?
        var onCompassTop: (CGFloat?) -> Void = { _ in }
        private var lastCompassTop: CGFloat?
        private var startPin: TrackPin?
        private var endPin: TrackPin?
        private var lastRevision = -1
        private var overlayColors: [ObjectIdentifier: UIColor] = [:]

        func publishCompassTop(_ y: CGFloat?) {
            if let a = y, let b = lastCompassTop, abs(a - b) < 0.5 { return }
            if y == nil && lastCompassTop == nil { return }
            lastCompassTop = y
            onCompassTop?(y)
        }

        /// 多条轨迹用不同颜色区分
        private let palette: [UIColor] = [
            UIColor(red: 0.36, green: 0.33, blue: 0.85, alpha: 0.95),
            UIColor(red: 0.94, green: 0.44, blue: 0.20, alpha: 0.95),
            UIColor(red: 0.15, green: 0.68, blue: 0.44, alpha: 0.95),
            UIColor(red: 0.55, green: 0.31, blue: 0.88, alpha: 0.95),
            UIColor(red: 0.08, green: 0.60, blue: 0.70, alpha: 0.95),
            UIColor(red: 0.88, green: 0.28, blue: 0.50, alpha: 0.95)
        ]

        func sync(map: MKMapView, tracks: [TrackRecord], livePoints: [TrackPoint]?, revision: Int) {
            guard revision != lastRevision else { return }
            lastRevision = revision

            clear(map)

            if let livePoints = livePoints {
                addLine(map, points: livePoints, color: palette[0])
                return
            }

            for (index, track) in tracks.enumerated() {
                addLine(map, points: track.points, color: palette[index % palette.count])
            }

            // 只有单条轨迹时才标起终点，多条会太乱
            if tracks.count == 1, let track = tracks.first,
               let first = track.points.first, let last = track.points.last,
               track.points.count >= 2 {
                let start = TrackPin(coordinate: first.mapCoordinate, title: "起点", isStart: true)
                let end = TrackPin(coordinate: last.mapCoordinate, title: "终点", isStart: false)
                map.addAnnotations([start, end])
                startPin = start
                endPin = end
            }
        }

        private func clear(_ map: MKMapView) {
            map.removeOverlays(map.overlays)
            if let startPin = startPin {
                map.removeAnnotation(startPin)
            }
            if let endPin = endPin {
                map.removeAnnotation(endPin)
            }
            startPin = nil
            endPin = nil
            overlayColors.removeAll()
        }

        private func addLine(_ map: MKMapView, points: [TrackPoint], color: UIColor) {
            guard points.count >= 2 else { return }
            var coordinates = points.map { $0.mapCoordinate }
            let line = MKPolyline(coordinates: &coordinates, count: coordinates.count)
            overlayColors[ObjectIdentifier(line)] = color
            map.addOverlay(line, level: .aboveRoads)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = overlayColors[ObjectIdentifier(line)]
                ?? UIColor(red: 0.36, green: 0.33, blue: 0.85, alpha: 0.95)
            renderer.lineWidth = 5
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? TrackPin else { return nil }

            let identifier = "trackPin"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: identifier)
            view.annotation = pin
            view.markerTintColor = pin.isStart ? UIColor.systemGreen : UIColor.systemRed
            view.glyphText = pin.isStart ? "起" : "终"
            view.displayPriority = .required
            view.animatesWhenAdded = false
            return view
        }
    }
}

final class TrackPin: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let isStart: Bool

    init(coordinate: CLLocationCoordinate2D, title: String, isStart: Bool) {
        self.coordinate = coordinate
        self.title = title
        self.isStart = isStart
    }
}


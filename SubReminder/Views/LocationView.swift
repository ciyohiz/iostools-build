import SwiftUI
import CoreLocation
import UIKit

// MARK: - 状态

enum GPSState: Equatable {
    case idle
    case requesting
    case active
    case denied
}

final class GPSStore: NSObject, ObservableObject {

    @Published private(set) var location: CLLocation?
    @Published private(set) var heading: CLHeading?
    @Published private(set) var state: GPSState = .idle
    @Published private(set) var updatedAt: Date?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.headingFilter = 1
    }

    func start() {
        guard state != .active else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .requesting
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            state = .denied
        default:
            begin()
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
        if state == .active {
            state = .idle
        }
    }

    private func begin() {
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
        state = .active
    }
}

extension GPSStore: CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            begin()
        case .denied, .restricted:
            state = .denied
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        location = last
        updatedAt = Date()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        heading = newHeading
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let clError = error as? CLError, clError.code == .denied {
            state = .denied
        }
    }
}

// MARK: - 定位页

struct LocationView: View {

    @ObservedObject var store: GPSStore
    /// 作为地图页 sheet 弹出时传入，显示右上角关闭按钮
    var onClose: (() -> Void)? = nil
    @Environment(\.scenePhase) private var scenePhase
    @State private var toastText: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 14) {
                    header

                    if store.state == .denied {
                        deniedCard
                    } else {
                        compassCard
                        infoGrid
                        footnote
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 96)
            }

            if let text = toastText {
                toastView(text)
            }
        }
        .onAppear { store.start() }
        .onDisappear { store.stop() }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                store.start()
            } else {
                store.stop()
            }
        }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("定位信息")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 0)

            circleButton("doc.on.doc") { copyCoordinate() }

            Button {
                if store.state == .active {
                    store.stop()
                } else {
                    store.start()
                }
            } label: {
                Text(store.state == .active ? "停止" : "开始")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.accent.opacity(0.12)))
            }
            .buttonStyle(.plain)

            if let onClose = onClose {
                circleButton("xmark") { onClose() }
            }
        }
    }

    private var statusText: String {
        switch store.state {
        case .idle:
            return "已停止更新"
        case .requesting:
            return "等待定位授权…"
        case .active:
            return store.location == nil ? "正在获取位置…" : "实时更新中"
        case .denied:
            return "定位权限未开启"
        }
    }

    private func circleButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Theme.accent)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.accent.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    // MARK: 罗盘

    private var compassCard: some View {
        VStack(spacing: 8) {
            ZStack {
                CompassDial(angle: displayAngle ?? 0)
                    .frame(width: 218, height: 218)

                VStack(spacing: 2) {
                    Text(angleText)
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                    Text(directionName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                    Text(angleSource)
                        .font(.system(size: 10))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
        )
    }

    private var displayAngle: Double? {
        if let heading = store.heading {
            return heading.trueHeading >= 0 ? heading.trueHeading : heading.magneticHeading
        }
        if let course = store.location?.course, course >= 0 {
            return course
        }
        return nil
    }

    private var angleText: String {
        guard let angle = displayAngle else { return "--°" }
        return "\(Int(angle.rounded()))°"
    }

    private var directionName: String {
        guard let angle = displayAngle else { return "等待方位" }
        let names = ["正北", "东北", "正东", "东南", "正南", "西南", "正西", "西北"]
        let normalized = (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return names[Int((normalized + 22.5) / 45) % 8]
    }

    private var angleSource: String {
        if let heading = store.heading {
            return heading.trueHeading >= 0 ? "真北" : "磁北"
        }
        if let course = store.location?.course, course >= 0 {
            return "移动方向"
        }
        return " "
    }

    // MARK: 数据格

    private var infoGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                  spacing: 12) {
            tile("纬度", value: latitudeText, hint: latitudeHint)
            tile("经度", value: longitudeText, hint: longitudeHint)
            tile("海拔", value: altitudeText, hint: altitudeHint)
            tile("水平精度", value: accuracyText, hint: "数值越小越准")
            tile("速度", value: speedText, hint: "对地速度")
            tile("定位质量", value: qualityText, hint: "按精度估算")
        }
    }

    private var latitudeText: String {
        guard let coordinate = store.location?.coordinate else { return "--" }
        return String(format: "%.6f°", abs(coordinate.latitude))
    }

    private var latitudeHint: String {
        guard let coordinate = store.location?.coordinate else { return "北纬 / 南纬" }
        return coordinate.latitude >= 0 ? "北纬 N" : "南纬 S"
    }

    private var longitudeText: String {
        guard let coordinate = store.location?.coordinate else { return "--" }
        return String(format: "%.6f°", abs(coordinate.longitude))
    }

    private var longitudeHint: String {
        guard let coordinate = store.location?.coordinate else { return "东经 / 西经" }
        return coordinate.longitude >= 0 ? "东经 E" : "西经 W"
    }

    private var altitudeText: String {
        guard let altitude = store.location?.altitude else { return "--" }
        return String(format: "%.1f m", altitude)
    }

    private var altitudeHint: String {
        guard let location = store.location, location.verticalAccuracy > 0 else { return "海拔高度" }
        return String(format: "垂直误差 ±%.0f m", location.verticalAccuracy)
    }

    private var accuracyText: String {
        guard let location = store.location, location.horizontalAccuracy > 0 else { return "--" }
        return String(format: "± %.0f m", location.horizontalAccuracy)
    }

    private var speedText: String {
        guard let speed = store.location?.speed, speed >= 0 else { return "--" }
        return String(format: "%.1f km/h", speed * 3.6)
    }

    private var qualityText: String {
        guard let location = store.location, location.horizontalAccuracy > 0 else { return "等待定位" }
        let accuracy = location.horizontalAccuracy
        if accuracy < 10 { return "优" }
        if accuracy < 30 { return "良" }
        if accuracy < 100 { return "一般" }
        return "较差"
    }

    private func tile(_ title: String, value: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(hint)
                .font(.system(size: 9.5))
                .foregroundColor(Color(UIColor.tertiaryLabel))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
    }

    // MARK: 说明

    private var footnote: some View {
        VStack(spacing: 3) {
            if let updatedAt = store.updatedAt {
                Text("更新于 \(timeText(updatedAt))")
            } else {
                Text("等待第一次定位结果")
            }
            Text("iOS 不向应用提供卫星数量，这里用水平精度反映定位质量")
        }
        .font(.system(size: 10.5))
        .foregroundColor(Color(UIColor.tertiaryLabel))
        .multilineTextAlignment(.center)
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private var deniedCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "location.slash.fill")
                .font(.system(size: 30))
                .foregroundColor(Color(UIColor.tertiaryLabel))
            Text("定位权限没有开启")
                .font(.system(size: 15, weight: .semibold))
            Text("在系统「设置 → 隐私与安全性 → 定位服务」里允许本应用使用定位，再回到这个页面。")
                .font(.system(size: 12.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("打开设置")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Theme.accent))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
        )
    }

    // MARK: 复制 / 提示

    private func copyCoordinate() {
        guard let coordinate = store.location?.coordinate else {
            showToast("还没有定位结果")
            return
        }
        let text = String(format: "%.6f, %.6f", coordinate.latitude, coordinate.longitude)
        UIPasteboard.general.string = text
        showToast("已复制 \(text)")
    }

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
            .padding(.bottom, 96)
            .transition(.opacity)
            .allowsHitTesting(false)
    }
}

// MARK: - 罗盘盘面

private struct CompassDial: View {

    let angle: Double

    private let cardinals = ["北", "东", "南", "西"]

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(0.03))
            Circle()
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)

            ticks

            ForEach(0..<4, id: \.self) { index in
                Text(cardinals[index])
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundColor(index == 0 ? Theme.danger : Color.primary.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 18)
                    .rotationEffect(.degrees(Double(index) * 90))
            }

            Image(systemName: "triangle.fill")
                .font(.system(size: 9))
                .foregroundColor(Theme.danger)
                .offset(y: -76)
        }
        .rotationEffect(.degrees(-angle))
        .animation(.easeOut(duration: 0.25), value: angle)
    }

    private var ticks: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 10

            for index in 0..<72 {
                let radians = Double(index) * 5 * Double.pi / 180
                let major = index % 18 == 0
                let medium = index % 9 == 0
                let length: CGFloat = major ? 13 : (medium ? 8 : 4)
                let outer = radius
                let inner = radius - length

                var path = Path()
                path.move(to: CGPoint(x: center.x + CGFloat(sin(radians)) * inner,
                                      y: center.y - CGFloat(cos(radians)) * inner))
                path.addLine(to: CGPoint(x: center.x + CGFloat(sin(radians)) * outer,
                                         y: center.y - CGFloat(cos(radians)) * outer))

                context.stroke(path,
                               with: .color(Color.primary.opacity(major ? 0.85 : (medium ? 0.55 : 0.28))),
                               lineWidth: major ? 2 : 1)
            }
        }
        .padding(8)
    }
}

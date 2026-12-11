import SwiftUI
import CoreLocation

// MARK: - 天气状态

final class WeatherStore: ObservableObject {

    @Published private(set) var city: WeatherCity
    @Published private(set) var snapshot: WeatherSnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var locating = false
    @Published private(set) var errorText: String?

    private var token = 0
    private var locateInFlight = false
    private var lastLocateAt = Date.distantPast
    private let cityKey = "weather.city.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: "weather.city.v1"),
           let saved = try? JSONDecoder().decode(WeatherCity.self, from: data) {
            city = saved
        } else {
            city = WeatherCities.fallback
        }
    }

    func select(_ newCity: WeatherCity) {
        city = newCity
        if let data = try? JSONEncoder().encode(newCity) {
            UserDefaults.standard.set(data, forKey: cityKey)
        }
        load()
    }

    func loadIfNeeded() {
        if isLoading { return }
        if let snap = snapshot, Date().timeIntervalSince(snap.fetchedAt) < 600 { return }
        load()
    }

    func load() {
        token += 1
        let current = token
        let target = city
        isLoading = true
        errorText = nil

        Task { [weak self] in
            do {
                let fresh = try await WeatherAPI.fetch(target)
                DispatchQueue.main.async {
                    guard let self = self, self.token == current else { return }
                    self.snapshot = fresh
                    self.isLoading = false
                    self.errorText = nil
                }
            } catch {
                let reason = WeatherStore.describe(error)
                DispatchQueue.main.async {
                    guard let self = self, self.token == current else { return }
                    self.isLoading = false
                    self.errorText = reason
                }
            }
        }
    }

    func locate(silent: Bool = false) {
        guard !locateInFlight else { return }
        locateInFlight = true
        locating = !silent
        lastLocateAt = Date()

        LocationProvider.shared.request { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let coordinate):
                LocationProvider.shared.resolve(coordinate) { info in
                    DispatchQueue.main.async {
                        self.locateInFlight = false
                        self.locating = false
                        let rawName = info?.city ?? "当前位置"
                        let resolved = WeatherCity(name: WeatherCity.trimCitySuffix(rawName),
                                                   latitude: coordinate.latitude,
                                                   longitude: coordinate.longitude,
                                                   district: info?.district,
                                                   street: info?.street,
                                                   isDeviceLocation: true)
                        if silent && self.isSamePlace(resolved) { return }
                        self.select(resolved)
                    }
                }
            case .failure:
                DispatchQueue.main.async {
                    self.locateInFlight = false
                    self.locating = false
                    if !silent {
                        self.errorText = "没拿到定位，检查系统定位权限，或手动选城市"
                    }
                }
            }
        }
    }

    /// 进页面时的初始化：首次自动定位一次，之后只在需要时静默刷新
    func bootstrap() {
        loadIfNeeded()
        let key = "weather.autolocate.done"
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            locate()
        } else {
            refreshLocationIfNeeded()
        }
    }

    /// 由定位得到的城市，回到前台或重新进页面时静默更新位置
    func refreshLocationIfNeeded() {
        guard city.isDeviceLocation == true, !locateInFlight else { return }
        guard Date().timeIntervalSince(lastLocateAt) > 120 else { return }
        locate(silent: true)
    }

    private func isSamePlace(_ other: WeatherCity) -> Bool {
        let here = CLLocation(latitude: city.latitude, longitude: city.longitude)
        let next = CLLocation(latitude: other.latitude, longitude: other.longitude)
        return here.distance(from: next) < 300
            && city.name == other.name
            && city.district == other.district
            && city.street == other.street
    }

    private static func describe(_ error: Error) -> String {
        if let weatherError = error as? WeatherError {
            return weatherError.message
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "网络没连上，检查一下再试"
            case .timedOut:
                return "请求超时，稍后重试"
            default:
                return "网络请求失败（\(urlError.code.rawValue)）"
            }
        }
        if error is DecodingError {
            return "天气数据解析失败"
        }
        return "获取天气失败，稍后重试"
    }
}

// MARK: - 定位

enum LocationError: Error {
    case denied
    case timeout
}

struct PlaceInfo {
    var city: String
    var district: String?
    var street: String?
}

final class LocationProvider: NSObject, CLLocationManagerDelegate {

    static let shared = LocationProvider()

    private let manager = CLLocationManager()
    private var completion: ((Result<CLLocationCoordinate2D, Error>) -> Void)?
    private var finished = true
    private var timeoutWork: DispatchWorkItem?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
    }

    func request(_ completion: @escaping (Result<CLLocationCoordinate2D, Error>) -> Void) {
        self.completion = completion
        finished = false

        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            finish(.failure(LocationError.denied))
        default:
            manager.requestLocation()
        }

        let work = DispatchWorkItem { [weak self] in
            self?.finish(.failure(LocationError.timeout))
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        guard !finished else { return }
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil
        let callback = completion
        completion = nil
        callback?(result)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard completion != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            finish(.failure(LocationError.denied))
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else {
            finish(.failure(LocationError.timeout))
            return
        }
        finish(.success(coordinate))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(error))
    }

    func resolve(_ coordinate: CLLocationCoordinate2D, completion: @escaping (PlaceInfo?) -> Void) {
        let geocoder = CLGeocoder()
        var delivered = false
        let deliver: (PlaceInfo?) -> Void = { info in
            guard !delivered else { return }
            delivered = true
            completion(info)
        }

        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_CN")) { places, _ in
            guard let place = places?.first else {
                deliver(nil)
                return
            }

            let city = place.locality
                ?? place.subAdministrativeArea
                ?? place.administrativeArea
                ?? place.name
                ?? "当前位置"

            var district = place.subLocality?.trimmingCharacters(in: .whitespaces)
            if district == city { district = nil }

            var street = ""
            if let road = place.thoroughfare {
                street = road
                if let number = place.subThoroughfare {
                    street += number
                }
            }
            if street.isEmpty, let poi = place.name, poi != city, poi != district {
                street = poi
            }

            deliver(PlaceInfo(city: city,
                              district: district?.isEmpty == true ? nil : district,
                              street: street.isEmpty ? nil : street))
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            if !delivered { geocoder.cancelGeocode() }
            deliver(nil)
        }
    }
}

// MARK: - 天气页

struct WeatherView: View {

    @ObservedObject var store: WeatherStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsCityPicker = false
    @State private var showsSource = false

    private let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE"
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                topBar

                if let message = store.errorText, store.snapshot != nil {
                    noticeBanner(message)
                }

                if let snapshot = store.snapshot {
                    heroCard(snapshot)
                    if !snapshot.hours.isEmpty {
                        hourlyCard(snapshot)
                    }
                    if !snapshot.days.isEmpty {
                        dailyCard(snapshot)
                    }
                    footnote(snapshot)
                } else if store.isLoading {
                    loadingCard
                } else {
                    errorCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 96)
        }
        .onAppear {
            store.bootstrap()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                store.refreshLocationIfNeeded()
            }
        }
        .sheet(isPresented: $showsCityPicker) {
            CityPickerSheet(current: store.city) { picked in
                store.select(picked)
            }
        }
        .sheet(isPresented: $showsSource) {
            WeatherSourceSheet(city: store.city) {
                store.load()
            }
        }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                showsCityPicker = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.accent)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.city.name)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        if let detail = store.city.detailText {
                            Text(detail)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)

            Spacer(minLength: 0)

            if store.locating {
                ProgressView()
                    .scaleEffect(0.8)
                    .frame(width: 34, height: 34)
            } else {
                circleButton("location") { store.locate() }
            }

            circleButton("arrow.clockwise") { store.load() }

            circleButton("gearshape") { showsSource = true }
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

    private func noticeBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12))
            Text(text)
                .font(.system(size: 12))
            Spacer(minLength: 0)
        }
        .foregroundColor(Color(red: 0.86, green: 0.45, blue: 0.20))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.86, green: 0.45, blue: 0.20).opacity(0.12))
        )
    }

    // MARK: 当前天气

    private func heroCard(_ snap: WeatherSnapshot) -> some View {
        let tint = WeatherCode.tint(snap.now.code)
        let today = snap.days.first

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(snap.now.temperature.rounded()))°")
                        .font(.system(size: 64, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                    Text(WeatherCode.text(snap.now.code))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.secondary)
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 8) {
                    Image(systemName: WeatherCode.symbol(snap.now.code, night: isNightNow(snap)))
                        .font(.system(size: 44))
                        .foregroundColor(tint)
                    if let day = today {
                        Text("\(Int(day.low.rounded()))° / \(Int(day.high.rounded()))°")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Divider().opacity(0.35)

            HStack(spacing: 0) {
                metric("体感", "\(Int(snap.now.feelsLike.rounded()))°")
                metricDivider
                metric("湿度", "\(snap.now.humidity)%")
                metricDivider
                metric("风力", WeatherCode.windText(speed: snap.now.windSpeed, degree: snap.now.windDegree))
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(gradient: Gradient(colors: [tint.opacity(0.24), tint.opacity(0.05)]),
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 24)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func isNightNow(_ snap: WeatherSnapshot) -> Bool {
        let hour = Int(snap.now.timeText.prefix(2)) ?? Calendar.current.component(.hour, from: Date())
        return WeatherCode.isNight(hour)
    }

    // MARK: 24 小时

    private func hourlyCard(_ snap: WeatherSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("未来 24 小时")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 15) {
                    ForEach(Array(snap.hours.enumerated()), id: \.offset) { _, hour in
                        VStack(spacing: 7) {
                            Text(hour.label)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Image(systemName: WeatherCode.symbol(hour.code, night: hour.night))
                                .font(.system(size: 16))
                                .foregroundColor(WeatherCode.tint(hour.code))
                            Text("\(Int(hour.temperature.rounded()))°")
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                .foregroundColor(.primary)
                        }
                        .frame(width: 32)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .background(cardShape)
    }

    // MARK: 7 天

    private func dailyCard(_ snap: WeatherSnapshot) -> some View {
        let span = weekSpan(snap.days)

        return VStack(alignment: .leading, spacing: 2) {
            sectionTitle("未来 7 天")
                .padding(.bottom, 4)

            ForEach(Array(snap.days.enumerated()), id: \.offset) { index, day in
                HStack(spacing: 8) {
                    Text(dayTitle(day.date, index: index))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary)
                        .frame(width: 44, alignment: .leading)

                    Image(systemName: WeatherCode.symbol(day.code))
                        .font(.system(size: 15))
                        .foregroundColor(WeatherCode.tint(day.code))
                        .frame(width: 20)

                    Text(WeatherCode.text(day.code))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .frame(width: 60, alignment: .leading)

                    Spacer(minLength: 0)

                    Text("\(Int(day.low.rounded()))°")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundColor(.secondary)
                        .frame(width: 30, alignment: .trailing)

                    temperatureBar(low: day.low, high: day.high, span: span)

                    Text("\(Int(day.high.rounded()))°")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                        .frame(width: 30, alignment: .trailing)
                }
                .padding(.vertical, 9)

                if index < snap.days.count - 1 {
                    Divider().opacity(0.25)
                }
            }
        }
        .padding(16)
        .background(cardShape)
    }

    private func dayTitle(_ date: Date, index: Int) -> String {
        if index == 0 { return "今天" }
        if index == 1 { return "明天" }
        return weekdayFormatter.string(from: date)
    }

    private func weekSpan(_ days: [WeatherSnapshot.Day]) -> (Double, Double) {
        let lows = days.map { $0.low }
        let highs = days.map { $0.high }
        return (lows.min() ?? 0, highs.max() ?? 1)
    }

    private func temperatureBar(low: Double, high: Double, span: (Double, Double)) -> some View {
        let range = max(span.1 - span.0, 1)
        let start = min(max((low - span.0) / range, 0), 1)
        let width = min(max((high - low) / range, 0.12), 1 - start)

        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(
                        LinearGradient(gradient: Gradient(colors: [Theme.accent, Color(red: 0.96, green: 0.62, blue: 0.34)]),
                                       startPoint: .leading,
                                       endPoint: .trailing)
                    )
                    .frame(width: max(geo.size.width * CGFloat(width), 6))
                    .offset(x: geo.size.width * CGFloat(start))
            }
        }
        .frame(width: 56, height: 5)
    }

    // MARK: 通用

    private var cardShape: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Theme.card)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(.secondary)
    }

    private func footnote(_ snap: WeatherSnapshot) -> some View {
        VStack(spacing: 3) {
            Text("数据来源 \(snap.sourceName) · 更新于 \(snap.now.timeText)")
            Text("预报仅供参考")
        }
        .font(.system(size: 10.5))
        .foregroundColor(Color(UIColor.tertiaryLabel))
        .padding(.top, 2)
        .onTapGesture { showsSource = true }
    }

    private var loadingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在获取天气…")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
        .background(cardShape)
    }

    private var errorCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 28))
                .foregroundColor(Color(UIColor.tertiaryLabel))
            Text(store.errorText ?? "获取天气失败")
                .font(.system(size: 13.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button {
                store.load()
            } label: {
                Text("重新获取")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Theme.accent))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
        .padding(.horizontal, 20)
        .background(cardShape)
    }
}

// MARK: - 城市选择

struct CityPickerSheet: View {

    let current: WeatherCity
    let onPick: (WeatherCity) -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var keyword = ""

    private var results: [WeatherCity] {
        WeatherCities.search(keyword)
    }

    var body: some View {
        NavigationView {
            List(results) { city in
                Button {
                    onPick(city)
                    presentationMode.wrappedValue.dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Text(city.name)
                            .font(.system(size: 15))
                            .foregroundColor(.primary)
                        Spacer(minLength: 0)
                        if city.name == current.name {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索城市")
            .navigationTitle("选择城市")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 天气数据源

struct WeatherSourceSheet: View {

    let city: WeatherCity
    let onSaved: () -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var host: String
    @State private var key: String
    @State private var testing = false
    @State private var testText: String?
    @State private var testOK = false

    init(city: WeatherCity, onSaved: @escaping () -> Void) {
        self.city = city
        self.onSaved = onSaved
        let settings = WeatherSettings.shared
        _host = State(initialValue: settings.host)
        _key = State(initialValue: settings.apiKey)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(!host.isEmpty && !key.isEmpty ? Color.green : Color(UIColor.tertiaryLabel))
                            .frame(width: 7, height: 7)
                        Text(!host.isEmpty && !key.isEmpty ? "和风天气（保存后生效）" : "Open-Meteo（无需 Key）")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }

                Section {
                    TextField("API Host", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("API Key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("和风天气")
                } footer: {
                    Text("在 console.qweather.com 注册后创建项目：控制台「设置」里能看到专属 API Host（形如 abc1234.xyz.qweatherapi.com），项目里创建 API Key。两项都填了才会启用和风；留空继续用 Open-Meteo。")
                }

                Section {
                    Button {
                        runTest()
                    } label: {
                        HStack(spacing: 8) {
                            Text("测试连接")
                            if testing {
                                Spacer(minLength: 0)
                                ProgressView().scaleEffect(0.8)
                            }
                        }
                    }
                    .disabled(testing || host.isEmpty || key.isEmpty)

                    if let text = testText {
                        Text(text)
                            .font(.system(size: 13))
                            .foregroundColor(testOK ? Color.green : Theme.danger)
                    }
                }

                Section {
                    Button("保存并刷新") {
                        save()
                    }
                    .disabled(host.isEmpty || key.isEmpty)

                    Button("清空，改用 Open-Meteo", role: .destructive) {
                        WeatherSettings.shared.clear()
                        host = ""
                        key = ""
                        testText = "已清空，将使用 Open-Meteo"
                        testOK = true
                        onSaved()
                    }
                }
            }
            .navigationTitle("天气数据源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
        }
    }

    private func save() {
        WeatherSettings.shared.host = host
        WeatherSettings.shared.apiKey = key
        testText = "已保存"
        testOK = true
        onSaved()
    }

    private func runTest() {
        testing = true
        testText = nil
        let targetCity = city
        let targetHost = host
        let targetKey = key

        Task {
            do {
                let text = try await QWeatherAPI.test(host: targetHost, key: targetKey, city: targetCity)
                await MainActor.run {
                    testing = false
                    testOK = true
                    testText = "连接成功：\(text)"
                }
            } catch {
                let message = (error as? WeatherError)?.message ?? error.localizedDescription
                await MainActor.run {
                    testing = false
                    testOK = false
                    testText = "连接失败：\(message)"
                }
            }
        }
    }
}

// MARK: - 天气配色

extension WeatherCode {

    static func tint(_ code: Int) -> Color {
        switch code {
        case 0, 1:
            return Color(red: 1.00, green: 0.70, blue: 0.24)
        case 2, 3:
            return Color(red: 0.58, green: 0.62, blue: 0.72)
        case 45, 48:
            return Color(red: 0.60, green: 0.64, blue: 0.70)
        case 56, 57, 61, 63, 65, 66, 67, 80, 81, 82:
            return Color(red: 0.30, green: 0.55, blue: 0.94)
        case 71, 73, 75, 77, 85, 86:
            return Color(red: 0.42, green: 0.76, blue: 0.93)
        case 95, 96, 99:
            return Color(red: 0.60, green: 0.44, blue: 0.94)
        default:
            return Theme.accent
        }
    }
}

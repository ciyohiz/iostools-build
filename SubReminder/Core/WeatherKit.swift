import Foundation
import CoreLocation

// MARK: - 城市

struct WeatherCity: Codable, Equatable, Identifiable {
    var name: String
    var latitude: Double
    var longitude: Double
    /// 区 / 县，仅定位结果有
    var district: String?
    /// 街道 / 道路 + 门牌，仅定位结果有
    var street: String?
    /// 是否来自设备定位（用于回到前台时自动更新）
    var isDeviceLocation: Bool?

    var id: String { "\(name)-\(latitude)-\(longitude)-\(district ?? "")-\(street ?? "")" }

    var detailText: String? {
        let parts = [district, street].compactMap { value -> String? in
            guard let text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
            return text
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func trimCitySuffix(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.count > 2, text.hasSuffix("市") {
            text = String(text.dropLast())
        }
        return text.isEmpty ? raw : text
    }
}

enum WeatherCities {
    /// 定位拿不到时的兜底城市
    static let fallback = WeatherCity(name: "清远", latitude: 23.6817, longitude: 113.0561)

    /// 内置城市表，离线可搜，不依赖网络
    static let preset: [WeatherCity] = [
        // 广东
        WeatherCity(name: "广州", latitude: 23.1291, longitude: 113.2644),
        WeatherCity(name: "深圳", latitude: 22.5431, longitude: 114.0579),
        WeatherCity(name: "珠海", latitude: 22.2707, longitude: 113.5767),
        WeatherCity(name: "汕头", latitude: 23.3535, longitude: 116.6820),
        WeatherCity(name: "佛山", latitude: 23.0218, longitude: 113.1219),
        WeatherCity(name: "韶关", latitude: 24.8100, longitude: 113.5972),
        WeatherCity(name: "湛江", latitude: 21.2707, longitude: 110.3594),
        WeatherCity(name: "肇庆", latitude: 23.0470, longitude: 112.4653),
        WeatherCity(name: "江门", latitude: 22.5789, longitude: 113.0819),
        WeatherCity(name: "茂名", latitude: 21.6633, longitude: 110.9255),
        WeatherCity(name: "惠州", latitude: 23.1115, longitude: 114.4162),
        WeatherCity(name: "梅州", latitude: 24.2886, longitude: 116.1225),
        WeatherCity(name: "汕尾", latitude: 22.7862, longitude: 115.3754),
        WeatherCity(name: "河源", latitude: 23.7437, longitude: 114.7000),
        WeatherCity(name: "阳江", latitude: 21.8591, longitude: 111.9822),
        WeatherCity(name: "清远", latitude: 23.6817, longitude: 113.0561),
        WeatherCity(name: "东莞", latitude: 23.0207, longitude: 113.7518),
        WeatherCity(name: "中山", latitude: 22.5176, longitude: 113.3928),
        WeatherCity(name: "潮州", latitude: 23.6567, longitude: 116.6226),
        WeatherCity(name: "揭阳", latitude: 23.5497, longitude: 116.3728),
        WeatherCity(name: "云浮", latitude: 22.9154, longitude: 112.0444),
        // 直辖市与省会
        WeatherCity(name: "北京", latitude: 39.9042, longitude: 116.4074),
        WeatherCity(name: "上海", latitude: 31.2304, longitude: 121.4737),
        WeatherCity(name: "天津", latitude: 39.3434, longitude: 117.3616),
        WeatherCity(name: "重庆", latitude: 29.5630, longitude: 106.5516),
        WeatherCity(name: "杭州", latitude: 30.2741, longitude: 120.1551),
        WeatherCity(name: "南京", latitude: 32.0603, longitude: 118.7969),
        WeatherCity(name: "合肥", latitude: 31.8206, longitude: 117.2272),
        WeatherCity(name: "福州", latitude: 26.0745, longitude: 119.2965),
        WeatherCity(name: "南昌", latitude: 28.6820, longitude: 115.8579),
        WeatherCity(name: "济南", latitude: 36.6512, longitude: 117.1201),
        WeatherCity(name: "郑州", latitude: 34.7466, longitude: 113.6254),
        WeatherCity(name: "武汉", latitude: 30.5928, longitude: 114.3055),
        WeatherCity(name: "长沙", latitude: 28.2282, longitude: 112.9388),
        WeatherCity(name: "南宁", latitude: 22.8170, longitude: 108.3665),
        WeatherCity(name: "海口", latitude: 20.0444, longitude: 110.1999),
        WeatherCity(name: "成都", latitude: 30.5728, longitude: 104.0668),
        WeatherCity(name: "贵阳", latitude: 26.6470, longitude: 106.6302),
        WeatherCity(name: "昆明", latitude: 25.0389, longitude: 102.7183),
        WeatherCity(name: "拉萨", latitude: 29.6520, longitude: 91.1721),
        WeatherCity(name: "西安", latitude: 34.3416, longitude: 108.9398),
        WeatherCity(name: "兰州", latitude: 36.0611, longitude: 103.8343),
        WeatherCity(name: "西宁", latitude: 36.6171, longitude: 101.7782),
        WeatherCity(name: "银川", latitude: 38.4872, longitude: 106.2309),
        WeatherCity(name: "乌鲁木齐", latitude: 43.8256, longitude: 87.6168),
        WeatherCity(name: "呼和浩特", latitude: 40.8424, longitude: 111.7490),
        WeatherCity(name: "太原", latitude: 37.8706, longitude: 112.5489),
        WeatherCity(name: "石家庄", latitude: 38.0428, longitude: 114.5149),
        WeatherCity(name: "沈阳", latitude: 41.8057, longitude: 123.4315),
        WeatherCity(name: "长春", latitude: 43.8171, longitude: 125.3235),
        WeatherCity(name: "哈尔滨", latitude: 45.8038, longitude: 126.5350),
        // 其他常见城市
        WeatherCity(name: "苏州", latitude: 31.2989, longitude: 120.5853),
        WeatherCity(name: "无锡", latitude: 31.4912, longitude: 120.3119),
        WeatherCity(name: "常州", latitude: 31.8107, longitude: 119.9741),
        WeatherCity(name: "徐州", latitude: 34.2618, longitude: 117.1848),
        WeatherCity(name: "宁波", latitude: 29.8683, longitude: 121.5440),
        WeatherCity(name: "温州", latitude: 27.9938, longitude: 120.6994),
        WeatherCity(name: "厦门", latitude: 24.4798, longitude: 118.0894),
        WeatherCity(name: "泉州", latitude: 24.8741, longitude: 118.6757),
        WeatherCity(name: "青岛", latitude: 36.0671, longitude: 120.3826),
        WeatherCity(name: "烟台", latitude: 37.4638, longitude: 121.4479),
        WeatherCity(name: "威海", latitude: 37.5128, longitude: 122.1204),
        WeatherCity(name: "大连", latitude: 38.9140, longitude: 121.6147),
        WeatherCity(name: "洛阳", latitude: 34.6197, longitude: 112.4540),
        WeatherCity(name: "襄阳", latitude: 32.0090, longitude: 112.1220),
        WeatherCity(name: "宜昌", latitude: 30.6919, longitude: 111.2865),
        WeatherCity(name: "赣州", latitude: 25.8310, longitude: 114.9350),
        WeatherCity(name: "桂林", latitude: 25.2736, longitude: 110.2900),
        WeatherCity(name: "柳州", latitude: 24.3146, longitude: 109.4281),
        WeatherCity(name: "三亚", latitude: 18.2528, longitude: 109.5119),
        WeatherCity(name: "绵阳", latitude: 31.4675, longitude: 104.6796),
        WeatherCity(name: "遵义", latitude: 27.7256, longitude: 106.9272),
        WeatherCity(name: "大理", latitude: 25.6065, longitude: 100.2676),
        WeatherCity(name: "丽江", latitude: 26.8550, longitude: 100.2277),
        WeatherCity(name: "香港", latitude: 22.3193, longitude: 114.1694),
        WeatherCity(name: "澳门", latitude: 22.1987, longitude: 113.5439),
        WeatherCity(name: "台北", latitude: 25.0330, longitude: 121.5654)
    ]

    /// 同名城市（如“朝阳”）不重复，内置表里本身就是唯一的
    static func search(_ keyword: String) -> [WeatherCity] {
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return preset }
        let hit = preset.filter { $0.name.contains(key) }
        return hit.isEmpty ? preset : hit
    }
}

// MARK: - 天气快照

struct WeatherSnapshot {
    struct Now {
        let temperature: Double
        let feelsLike: Double
        let humidity: Int
        let windSpeed: Double
        let windDegree: Double
        let code: Int
        let timeText: String
    }

    struct Hour {
        let label: String
        let temperature: Double
        let code: Int
        let night: Bool
    }

    struct Day {
        let date: Date
        let code: Int
        let low: Double
        let high: Double
    }

    let now: Now
    let hours: [Hour]
    let days: [Day]
    let fetchedAt: Date
    let timeZone: TimeZone
    /// 实际用的数据源，显示在底部
    var sourceName: String = "Open-Meteo"

    func withSource(_ name: String) -> WeatherSnapshot {
        var copy = self
        copy.sourceName = name
        return copy
    }
}

// MARK: - 错误

enum WeatherError: Error {
    case badResponse
    case server(Int)
    case qweather(String)

    var message: String {
        switch self {
        case .badResponse:
            return "天气数据格式异常"
        case .server(let code):
            return "天气服务返回 \(code)"
        case .qweather(let code):
            switch code {
            case "400": return "和风天气请求参数有误"
            case "401": return "和风天气 API Key 无效"
            case "402": return "和风天气超出每日调用额度"
            case "403": return "和风天气无权限访问该接口"
            case "404": return "和风天气查不到这个位置"
            case "429": return "和风天气请求过于频繁"
            case "500": return "和风天气服务异常"
            default: return "和风天气返回 \(code)"
            }
        }
    }
}

// MARK: - 数据源设置

final class WeatherSettings {

    static let shared = WeatherSettings()

    private let hostKey = "weather.qweather.host"
    private let keyKey = "weather.qweather.key"

    private init() {}

    var host: String {
        get { UserDefaults.standard.string(forKey: hostKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: hostKey) }
    }

    var apiKey: String {
        get { UserDefaults.standard.string(forKey: keyKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: keyKey) }
    }

    /// Host 和 Key 都填了才启用和风天气
    var isConfigured: Bool {
        !normalizedHost.isEmpty && !apiKey.isEmpty
    }

    var normalizedHost: String {
        var text = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("https://") { text = String(text.dropFirst(8)) }
        if text.hasPrefix("http://") { text = String(text.dropFirst(7)) }
        while text.hasSuffix("/") { text = String(text.dropLast()) }
        return text
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: hostKey)
        UserDefaults.standard.removeObject(forKey: keyKey)
    }
}

// MARK: - 接口

enum WeatherAPI {

    /// 配了和风天气就优先用和风，失败自动回落 Open-Meteo
    static func fetch(_ city: WeatherCity) async throws -> WeatherSnapshot {
        if WeatherSettings.shared.isConfigured {
            do {
                return try await QWeatherAPI.fetch(city)
            } catch {
                let fallback = try await OpenMeteoAPI.fetch(city)
                return fallback.withSource("Open-Meteo（和风失败）")
            }
        }
        return try await OpenMeteoAPI.fetch(city)
    }
}

enum OpenMeteoAPI {

    static func fetch(_ city: WeatherCity) async throws -> WeatherSnapshot {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", city.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", city.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "7")
        ]
        guard let url = comps.url else { throw WeatherError.badResponse }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WeatherError.badResponse }
        guard http.statusCode == 200 else { throw WeatherError.server(http.statusCode) }

        let payload = try JSONDecoder().decode(WeatherPayload.self, from: data)
        let zone = TimeZone(identifier: payload.timezone) ?? TimeZone.current

        let dayForm = formatter("yyyy-MM-dd", zone: zone)
        let nowIndex = payload.hourly.time.firstIndex { $0 >= payload.current.time } ?? 0
        let safeCount = min(payload.hourly.time.count,
                            min(payload.hourly.temperature.count, payload.hourly.code.count))
        let endIndex = min(nowIndex + 24, safeCount)

        var hours: [WeatherSnapshot.Hour] = []
        if nowIndex < endIndex {
            for index in nowIndex..<endIndex {
                let raw = payload.hourly.time[index]
                let hourPart = raw.split(separator: "T").last.map(String.init) ?? raw
                let hourValue = Int(hourPart.prefix(2)) ?? 0
                let label = index == nowIndex ? "现在" : "\(hourValue)时"
                hours.append(WeatherSnapshot.Hour(label: label,
                                                  temperature: payload.hourly.temperature[index],
                                                  code: payload.hourly.code[index],
                                                  night: WeatherCode.isNight(hourValue)))
            }
        }

        var days: [WeatherSnapshot.Day] = []
        for index in payload.daily.time.indices {
            guard index < payload.daily.code.count,
                  index < payload.daily.max.count,
                  index < payload.daily.min.count else { break }
            guard let date = dayForm.date(from: payload.daily.time[index]) else { continue }
            days.append(WeatherSnapshot.Day(date: date,
                                            code: payload.daily.code[index],
                                            low: payload.daily.min[index],
                                            high: payload.daily.max[index]))
        }

        let timeText: String = {
            let parts = payload.current.time.split(separator: "T")
            return parts.count > 1 ? String(parts[1]) : payload.current.time
        }()

        let now = WeatherSnapshot.Now(temperature: payload.current.temperature,
                                      feelsLike: payload.current.apparentTemperature,
                                      humidity: Int(payload.current.humidity.rounded()),
                                      windSpeed: payload.current.windSpeed,
                                      windDegree: payload.current.windDegree,
                                      code: payload.current.code,
                                      timeText: timeText)

        return WeatherSnapshot(now: now, hours: hours, days: days, fetchedAt: Date(), timeZone: zone)
    }

    private static func formatter(_ format: String, zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = format
        return f
    }
}

// MARK: - 和风天气

enum QWeatherAPI {

    static func fetch(_ city: WeatherCity) async throws -> WeatherSnapshot {
        let settings = WeatherSettings.shared
        let host = settings.normalizedHost
        let key = settings.apiKey
        guard !host.isEmpty, !key.isEmpty else { throw WeatherError.qweather("401") }

        let location = String(format: "%.2f,%.2f", city.longitude, city.latitude)

        async let nowTask = get(host: host, key: key, path: "/v7/weather/now", location: location)
        async let hourTask = get(host: host, key: key, path: "/v7/weather/24h", location: location)
        async let dayTask = get(host: host, key: key, path: "/v7/weather/7d", location: location)

        let nowData = try await nowTask
        let hourData = try await hourTask
        let dayData = try await dayTask

        let nowPayload = try JSONDecoder().decode(QWNowPayload.self, from: nowData)
        guard nowPayload.code == "200" else { throw WeatherError.qweather(nowPayload.code) }

        let hourPayload = try? JSONDecoder().decode(QWHourPayload.self, from: hourData)
        let dayPayload = try? JSONDecoder().decode(QWDayPayload.self, from: dayData)

        let zone = TimeZone.current

        let hours: [WeatherSnapshot.Hour] = (hourPayload?.hourly ?? []).enumerated().map { index, item in
            let hourValue = hourValue(from: item.fxTime)
            return WeatherSnapshot.Hour(label: index == 0 ? "现在" : "\(hourValue)时",
                                        temperature: Double(item.temp ?? "") ?? 0,
                                        code: QWeatherCode.wmo(Int(item.icon ?? "") ?? 999),
                                        night: WeatherCode.isNight(hourValue))
        }

        let dayForm = DateFormatter()
        dayForm.locale = Locale(identifier: "en_US_POSIX")
        dayForm.timeZone = zone
        dayForm.dateFormat = "yyyy-MM-dd"

        let days: [WeatherSnapshot.Day] = (dayPayload?.daily ?? []).compactMap { item in
            guard let date = dayForm.date(from: item.fxDate) else { return nil }
            return WeatherSnapshot.Day(date: date,
                                       code: QWeatherCode.wmo(Int(item.iconDay ?? "") ?? 999),
                                       low: Double(item.tempMin ?? "") ?? 0,
                                       high: Double(item.tempMax ?? "") ?? 0)
        }

        let now = WeatherSnapshot.Now(temperature: Double(nowPayload.now.temp ?? "") ?? 0,
                                      feelsLike: Double(nowPayload.now.feelsLike ?? "") ?? 0,
                                      humidity: Int(nowPayload.now.humidity ?? "") ?? 0,
                                      windSpeed: Double(nowPayload.now.windSpeed ?? "") ?? 0,
                                      windDegree: Double(nowPayload.now.wind360 ?? "") ?? 0,
                                      code: QWeatherCode.wmo(Int(nowPayload.now.icon ?? "") ?? 999),
                                      timeText: timeText(from: nowPayload.now.obsTime ?? ""))

        return WeatherSnapshot(now: now,
                               hours: hours,
                               days: days,
                               fetchedAt: Date(),
                               timeZone: zone,
                               sourceName: "和风天气")
    }

    /// 设置页用来验证 Host 和 Key 是否可用
    static func test(host rawHost: String, key: String, city: WeatherCity) async throws -> String {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasPrefix("https://") { host = String(host.dropFirst(8)) }
        if host.hasPrefix("http://") { host = String(host.dropFirst(7)) }
        while host.hasSuffix("/") { host = String(host.dropLast()) }

        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { throw WeatherError.qweather("401") }
        guard !trimmedKey.isEmpty else { throw WeatherError.qweather("401") }

        let location = String(format: "%.2f,%.2f", city.longitude, city.latitude)
        let data = try await get(host: host, key: trimmedKey, path: "/v7/weather/now", location: location)
        let payload = try JSONDecoder().decode(QWNowPayload.self, from: data)
        guard payload.code == "200" else { throw WeatherError.qweather(payload.code) }
        return "\(city.name) \(payload.now.text ?? "") \(payload.now.temp ?? "")°C"
    }

    private static func get(host: String, key: String, path: String, location: String) async throws -> Data {
        guard let url = URL(string: "https://\(host)\(path)?location=\(location)&lang=zh") else {
            throw WeatherError.badResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(key, forHTTPHeaderField: "X-QW-Api-Key")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WeatherError.badResponse }
        guard http.statusCode == 200 else { throw WeatherError.server(http.statusCode) }
        return data
    }

    private static func hourValue(from raw: String) -> Int {
        guard let tIndex = raw.firstIndex(of: "T") else { return 0 }
        let tail = raw[raw.index(after: tIndex)...]
        let part = tail.split(separator: "+").first.map(String.init) ?? String(tail)
        return Int(part.prefix(2)) ?? 0
    }

    private static func timeText(from raw: String) -> String {
        guard let tIndex = raw.firstIndex(of: "T") else { return raw }
        let tail = raw[raw.index(after: tIndex)...]
        let part = tail.split(separator: "+").first.map(String.init) ?? String(tail)
        return String(part.prefix(5))
    }
}

// MARK: - 和风天气代码

enum QWeatherCode {

    /// 和风 icon 映射到 WMO 代码，复用现有的文案与图标
    static func wmo(_ icon: Int) -> Int {
        switch icon {
        case 100, 150, 900, 901: return 0
        case 101, 103, 151, 153: return 2
        case 102, 152: return 1
        case 104, 154: return 3
        case 300, 350: return 80
        case 301: return 81
        case 302, 303: return 95
        case 304: return 96
        case 305, 314, 399: return 61
        case 306, 315: return 63
        case 307, 316: return 65
        case 308, 310, 311, 312, 317, 318: return 82
        case 309: return 51
        case 313, 404, 405, 406: return 66
        case 400, 408, 499: return 71
        case 401, 409: return 73
        case 402, 403, 410: return 75
        case 407, 457: return 85
        case 500, 501: return 45
        case 502, 503, 504, 507, 508, 511, 512, 513: return 45
        case 509, 510, 514, 515: return 48
        default: return 3
        }
    }
}

// MARK: - 和风天气解码

private struct QWNowPayload: Decodable {
    let code: String
    let now: Now

    struct Now: Decodable {
        let obsTime: String?
        let temp: String?
        let feelsLike: String?
        let icon: String?
        let text: String?
        let humidity: String?
        let windSpeed: String?
        let wind360: String?
    }
}

private struct QWHourPayload: Decodable {
    let code: String
    let hourly: [Hour]

    struct Hour: Decodable {
        let fxTime: String
        let temp: String?
        let icon: String?
    }
}

private struct QWDayPayload: Decodable {
    let code: String
    let daily: [Day]

    struct Day: Decodable {
        let fxDate: String
        let tempMax: String?
        let tempMin: String?
        let iconDay: String?
    }
}

// MARK: - 解码结构

private struct WeatherPayload: Decodable {
    let timezone: String
    let current: Current
    let hourly: Hourly
    let daily: Daily

    struct Current: Decodable {
        let time: String
        let temperature: Double
        let humidity: Double
        let apparentTemperature: Double
        let code: Int
        let windSpeed: Double
        let windDegree: Double

        enum CodingKeys: String, CodingKey {
            case time
            case temperature = "temperature_2m"
            case humidity = "relative_humidity_2m"
            case apparentTemperature = "apparent_temperature"
            case code = "weather_code"
            case windSpeed = "wind_speed_10m"
            case windDegree = "wind_direction_10m"
        }
    }

    struct Hourly: Decodable {
        let time: [String]
        let temperature: [Double]
        let code: [Int]

        enum CodingKeys: String, CodingKey {
            case time
            case temperature = "temperature_2m"
            case code = "weather_code"
        }
    }

    struct Daily: Decodable {
        let time: [String]
        let code: [Int]
        let max: [Double]
        let min: [Double]

        enum CodingKeys: String, CodingKey {
            case time
            case code = "weather_code"
            case max = "temperature_2m_max"
            case min = "temperature_2m_min"
        }
    }
}

// MARK: - WMO 天气代码

enum WeatherCode {

    static func text(_ code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1: return "晴间多云"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻毛毛雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 66, 67: return "冻雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "雪粒"
        case 80: return "阵雨"
        case 81: return "强阵雨"
        case 82: return "暴雨"
        case 85, 86: return "阵雪"
        case 95: return "雷阵雨"
        case 96, 99: return "雷雨冰雹"
        default: return "未知"
        }
    }

    static func symbol(_ code: Int, night: Bool = false) -> String {
        switch code {
        case 0: return night ? "moon.stars.fill" : "sun.max.fill"
        case 1: return night ? "cloud.moon.fill" : "cloud.sun.fill"
        case 2: return "cloud.fill"
        case 3: return "smoke.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63: return "cloud.rain.fill"
        case 65, 81, 82: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 80: return "cloud.sun.rain.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    /// km/h 转蒲福风级
    static func beaufort(_ speed: Double) -> Int {
        let steps: [Double] = [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103, 118]
        var level = 0
        for step in steps where speed >= step { level += 1 }
        return level
    }

    static func windDirection(_ degree: Double) -> String {
        let names = ["北风", "东北风", "东风", "东南风", "南风", "西南风", "西风", "西北风"]
        let normalized = (degree.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let index = Int((normalized + 22.5) / 45) % 8
        return names[index]
    }

    static func windText(speed: Double, degree: Double) -> String {
        let level = beaufort(speed)
        if level == 0 { return "无风" }
        return "\(windDirection(degree)) \(level)级"
    }

    static func isNight(_ hour: Int) -> Bool {
        hour < 6 || hour >= 19
    }
}

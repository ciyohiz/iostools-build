import Foundation

final class MoInkWiFiDeviceClient {
    private(set) var host: String

    init(host: String) {
        self.host = MoInkWiFiDeviceClient.normalize(host)
    }

    static func normalize(_ raw: String) -> String {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        return h
    }

    private var baseURL: URL? {
        guard !host.isEmpty else { return nil }
        return URL(string: "http://\(host)")
    }

    private func makeURL(path: String, query: [URLQueryItem]) -> URL? {
        guard let base = baseURL,
              var comp = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        comp.path = path
        comp.queryItems = query.isEmpty ? nil : query
        return comp.url
    }

    func get<T: Decodable>(_ path: String,
                          query: [URLQueryItem] = [],
                          completion: @escaping (Result<T, Error>) -> Void) {
        guard let url = makeURL(path: path, query: query) else {
            completion(.failure(MoInkAPIError(message: "设备地址不正确")))
            return
        }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 12
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error {
                completion(.failure(MoInkAPIError(message: "连接失败：\(error.localizedDescription)\n检查手机与设备是否同一网络，或本地网络权限。")))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(MoInkAPIError(message: "设备没有返回 HTTP 响应")))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                completion(.failure(MoInkAPIError(message: "设备返回 \(http.statusCode) \(body)")))
                return
            }
            do {
                let value = try JSONDecoder().decode(T.self, from: data ?? Data())
                completion(.success(value))
            } catch {
                completion(.failure(MoInkAPIError(message: "数据解析失败：\(error.localizedDescription)")))
            }
        }.resume()
    }

    func post(_ path: String,
              query: [URLQueryItem] = [],
              formBody: Bool = false,
              completion: @escaping (Result<String, Error>) -> Void) {
        guard let url = makeURL(path: path, query: formBody ? [] : query) else {
            completion(.failure(MoInkAPIError(message: "设备地址不正确")))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        if formBody {
            var comps = URLComponents()
            comps.queryItems = query
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = (comps.percentEncodedQuery ?? "").data(using: .utf8)
        }
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error {
                completion(.failure(MoInkAPIError(message: "请求失败：\(error.localizedDescription)")))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(MoInkAPIError(message: "设备没有返回 HTTP 响应")))
                return
            }
            let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            guard (200..<300).contains(http.statusCode) else {
                completion(.failure(MoInkAPIError(message: "设备返回 \(http.statusCode) \(body)")))
                return
            }
            completion(.success(body))
        }.resume()
    }

    /// 上传一帧 16 字节头 + 105,984 字节 2bpp 载荷。
    /// - save: true 时传 `save=1`；`show=false` 再带 `noshow=1`，只存图库不刷屏。
    /// - show: false 仅用于存图库；上屏时不带 save，固件只刷新不占槽。
    func uploadFrame(_ data: Data,
                     save: Bool,
                     show: Bool,
                     completion: @escaping (Result<String, Error>) -> Void) {
        var query: [URLQueryItem] = []
        if save {
            query.append(URLQueryItem(name: "save", value: "1"))
            if !show {
                query.append(URLQueryItem(name: "noshow", value: "1"))
            }
        }
        guard let url = makeURL(path: "/api/frame", query: query) else {
            completion(.failure(MoInkAPIError(message: "设备地址不正确")))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        URLSession.shared.dataTask(with: req) { body, response, error in
            if let error = error {
                completion(.failure(MoInkAPIError(message: "画面传输失败：\(error.localizedDescription)\n设备可能正忙，等 10 秒再试。")))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(MoInkAPIError(message: "设备没有返回 HTTP 响应")))
                return
            }
            let text = body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            guard (200..<300).contains(http.statusCode) else {
                completion(.failure(MoInkAPIError(message: "设备拒绝画面 \(http.statusCode)：\(text)")))
                return
            }
            completion(.success(text.isEmpty ? "OK" : text))
        }.resume()
    }

    func uploadFirmware(_ data: Data,
                        filename: String,
                        completion: @escaping (Result<String, Error>) -> Void) {
        guard let url = makeURL(path: "/api/upload", query: []) else {
            completion(.failure(MoInkAPIError(message: "设备地址不正确")))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 240
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue(filename, forHTTPHeaderField: "X-Filename")
        req.httpBody = data
        URLSession.shared.dataTask(with: req) { body, response, error in
            if let error = error {
                // OTA 成功后设备会立刻重启，连接被掐断是正常现象；
                // 这里仍然报错，让用户以设备重启后的版本号为准。
                completion(.failure(MoInkAPIError(message: "上传中断：\(error.localizedDescription)\n设备可能已重启，请回到设备页刷新版本。")))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(MoInkAPIError(message: "设备没有返回 HTTP 响应")))
                return
            }
            let text = body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            guard (200..<300).contains(http.statusCode) else {
                completion(.failure(MoInkAPIError(message: "升级失败 \(http.statusCode) \(text)")))
                return
            }
            completion(.success(text.isEmpty ? "已上传，设备正在重启" : text))
        }.resume()
    }
}


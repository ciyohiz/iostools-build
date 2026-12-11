import Foundation
import Combine

enum MoInkDeviceChannel: String, CaseIterable, Identifiable, Hashable {
    case wifi
    case ble

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wifi: return "WiFi"
        case .ble: return "蓝牙"
        }
    }
}

final class MoInkStore: ObservableObject {
    @Published var host: String
    @Published var channel: MoInkDeviceChannel
    @Published var info: MoInkDeviceInfo?
    @Published var calendar: MoInkCalendarState?
    @Published var net: MoInkNetState?
    @Published var scanResults: [MoInkScanEntry] = []
    @Published var carousel: MoInkCarouselState?
    @Published var message: String = ""
    @Published var busy: Bool = false
    @Published var lastError: String?

    let ble = MoInkBLEClient()
    private var client: MoInkWiFiDeviceClient
    private var cancellables = Set<AnyCancellable>()
    private var lastTimeSync = Date.distantPast

    init() {
        let saved = UserDefaults.standard.string(forKey: "moink.host") ?? "192.168.4.1"
        let savedChannel = UserDefaults.standard.string(forKey: "moink.channel") ?? MoInkDeviceChannel.wifi.rawValue
        self.host = saved
        self.channel = MoInkDeviceChannel(rawValue: savedChannel) ?? .wifi
        self.client = MoInkWiFiDeviceClient(host: saved)

        ble.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    var isReachable: Bool {
        if channel == .ble { return ble.isReady }
        return info != nil
    }

    var connectionText: String {
        if channel == .ble {
            return ble.isReady ? "蓝牙" : "蓝牙未连接"
        }
        return isReachable ? "WiFi" : "未连接"
    }

    func setChannel(_ value: MoInkDeviceChannel) {
        guard value != channel else { return }
        channel = value
        UserDefaults.standard.set(value.rawValue, forKey: "moink.channel")
        info = nil
        calendar = nil
        net = nil
        carousel = nil
        scanResults = []
        lastError = nil
        if value == .ble {
            setMessage("已切到蓝牙通道，正在扫描附近的墨印设备…")
            DispatchQueue.main.async { [weak self] in
                self?.ble.startScan()
            }
        } else {
            setMessage("已切到 WiFi 通道")
            refresh()
        }
    }

    func connectBLE(_ device: MoInkBLEDevice) {
        setMessage("正在连接 \(device.name)…")
        ble.connect(to: device) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success:
                    self.setMessage("蓝牙已连接，正在读取设备…")
                    self.refresh()
                case .failure(let error):
                    self.setMessage(error.localizedDescription, error: true)
                }
            }
        }
    }

    func disconnectBLE() {
        ble.disconnect()
        info = nil
        calendar = nil
        net = nil
        carousel = nil
        setMessage("蓝牙已断开")
    }

    func saveHost(_ raw: String) {
        let value = MoInkWiFiDeviceClient.normalize(raw)
        guard !value.isEmpty else {
            setMessage("设备地址不能为空", error: true)
            return
        }
        host = value
        client = MoInkWiFiDeviceClient(host: value)
        info = nil
        calendar = nil
        net = nil
        carousel = nil
        scanResults = []
        UserDefaults.standard.set(value, forKey: "moink.host")
        if channel != .wifi {
            channel = .wifi
            UserDefaults.standard.set(MoInkDeviceChannel.wifi.rawValue, forKey: "moink.channel")
        }
        setMessage("地址已保存，正在连接 \(value)…")
        refresh()
    }

    /// 把手机当前 UTC 时间写给设备：WiFi 走 `POST /api/calendar?action=time`，
    /// 蓝牙走 `{"cmd":"time","epoch":...}`。设备另有 SNTP；这里负责开机/进日历页时
    /// 即使设备没联网也能迅速校时。
    func syncTimeIfNeeded(force: Bool = false) {
        let now = Int(Date().timeIntervalSince1970)
        if !force, let ep = calendar?.epoch, ep > 0, abs(now - ep) <= 60 {
            return
        }
        if !force, Date().timeIntervalSince(lastTimeSync) < 120 {
            return
        }
        lastTimeSync = Date()

        if channel == .ble {
            guard ble.isReady else {
                lastTimeSync = .distantPast
                return
            }
            ble.send(["cmd": "time", "epoch": now], timeout: 12) { [weak self] result in
                if case .failure = result {
                    DispatchQueue.main.async { self?.lastTimeSync = .distantPast }
                }
            }
        } else {
            client.post("/api/calendar",
                        query: [URLQueryItem(name: "action", value: "time"),
                                URLQueryItem(name: "epoch", value: String(now))]) { [weak self] result in
                if case .failure = result {
                    DispatchQueue.main.async { self?.lastTimeSync = .distantPast }
                }
            }
        }
    }

    /// 手动「校时」：强制把手机时间写给设备，并给出明确结果。
    func syncTimeNow() {
        let now = Int(Date().timeIntervalSince1970)
        busy = true

        if channel == .ble {
            guard ble.isReady else {
                busy = false
                setMessage("蓝牙未连接，无法校时", error: true)
                return
            }
            setMessage("正在通过蓝牙校时…")
            ble.send(["cmd": "time", "epoch": now], timeout: 12) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.busy = false
                    switch result {
                    case .success:
                        self.lastTimeSync = Date()
                        self.setMessage("校时成功，已写入手机当前时间")
                        self.scheduleRefresh(delay: 1.2)
                    case .failure(let error):
                        self.setMessage("校时失败：\(error.localizedDescription)", error: true)
                    }
                }
            }
            return
        }

        setMessage("正在把手机时间写入设备…")
        client.post("/api/calendar",
                    query: [URLQueryItem(name: "action", value: "time"),
                            URLQueryItem(name: "epoch", value: String(now))]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                switch result {
                case .success:
                    self.lastTimeSync = Date()
                    self.setMessage("校时成功，已写入手机当前时间")
                    self.scheduleRefresh(delay: 1.2)
                case .failure(let error):
                    self.setMessage("校时失败：\(error.localizedDescription)", error: true)
                }
            }
        }
    }

    func refresh() {
        if channel == .ble {
            refreshBLE()
            return
        }

        busy = true
        lastError = nil
        let group = DispatchGroup()
        var firstError: Error?

        group.enter()
        client.get("/api/info") { [weak self] (result: Result<MoInkDeviceInfo, Error>) in
            DispatchQueue.main.async {
                switch result {
                case .success(let value):
                    self?.info = value
                case .failure(let error):
                    if firstError == nil { firstError = error }
                }
                group.leave()
            }
        }

        group.enter()
        client.get("/api/calendar") { [weak self] (result: Result<MoInkCalendarState, Error>) in
            DispatchQueue.main.async {
                switch result {
                case .success(let value):
                    self?.calendar = value
                case .failure(let error):
                    if firstError == nil { firstError = error }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.busy = false
            if let error = firstError {
                self.lastError = error.localizedDescription
                self.setMessage(error.localizedDescription, error: true)
            } else {
                self.lastError = nil
                self.setMessage("已连接 \(self.host)")
                self.syncTimeIfNeeded()
            }
        }
    }

    private func refreshBLE() {
        guard ble.isReady else {
            busy = false
            let text = "蓝牙未连接。到「设置」扫描并连接 MoInk 设备。"
            lastError = text
            message = text
            return
        }
        busy = true
        lastError = nil
        let group = DispatchGroup()
        var firstError: Error?

        group.enter()
        ble.send(["cmd": "info"]) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    if let self = self {
                        switch self.decode(MoInkDeviceInfo.self, from: data) {
                        case .success(let value): self.info = value
                        case .failure(let error): if firstError == nil { firstError = error }
                        }
                    }
                case .failure(let error):
                    if firstError == nil { firstError = error }
                }
                group.leave()
            }
        }

        group.enter()
        ble.send(["cmd": "calendar"]) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    if let self = self {
                        switch self.decode(MoInkCalendarState.self, from: data) {
                        case .success(let value): self.calendar = value
                        case .failure(let error): if firstError == nil { firstError = error }
                        }
                    }
                case .failure(let error):
                    if firstError == nil { firstError = error }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.busy = false
            if let error = firstError {
                self.lastError = error.localizedDescription
                self.setMessage(error.localizedDescription, error: true)
            } else {
                self.lastError = nil
                self.setMessage("蓝牙已连接 \(self.ble.connectedName ?? "")")
                self.syncTimeIfNeeded()
            }
        }
    }

    func refreshNet() {
        if channel == .ble {
            guard ble.isReady else { return }
            ble.send(["cmd": "net"]) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let data):
                        if let self = self, case .success(let value) = self.decode(MoInkNetState.self, from: data) {
                            self.net = value
                        }
                    case .failure(let error):
                        self?.setMessage(error.localizedDescription, error: true)
                    }
                }
            }
            return
        }

        client.get("/api/net") { [weak self] (result: Result<MoInkNetState, Error>) in
            DispatchQueue.main.async {
                switch result {
                case .success(let value):
                    self?.net = value
                case .failure(let error):
                    self?.setMessage(error.localizedDescription, error: true)
                }
            }
        }
    }

    func scanWiFi() {
        if channel == .ble {
            guard ble.isReady else {
                setMessage("蓝牙未连接", error: true)
                return
            }
            busy = true
            ble.send(["cmd": "scan"], timeout: 30) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success(let data):
                        if let self = self, case .success(let value) = self.decode(MoInkScanState.self, from: data) {
                            self.scanResults = value.list ?? []
                            self.setMessage("扫描到 \(value.list?.count ?? 0) 个 WiFi")
                        }
                    case .failure(let error):
                        self?.setMessage("扫描失败：\(error.localizedDescription)", error: true)
                    }
                }
            }
            return
        }

        busy = true
        client.get("/api/scan") { [weak self] (result: Result<MoInkScanState, Error>) in
            DispatchQueue.main.async {
                self?.busy = false
                switch result {
                case .success(let value):
                    self?.scanResults = value.list ?? []
                    self?.setMessage("扫描到 \(self?.scanResults.count ?? 0) 个 WiFi")
                case .failure(let error):
                    self?.setMessage("扫描失败：\(error.localizedDescription)", error: true)
                }
            }
        }
    }

    func addWiFi(ssid: String, password: String) {
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            setMessage("WiFi 名称不能为空", error: true)
            return
        }

        if channel == .ble {
            guard ble.isReady else {
                setMessage("蓝牙未连接", error: true)
                return
            }
            busy = true
            ble.send(["cmd": "wifi_add", "ssid": name, "pass": password], timeout: 25) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    switch result {
                    case .success:
                        self.setMessage("WiFi 已保存，正在开启联网…")
                        // 固件默认 net_on=0，只保存不会主动连路由器；
                        // 与网页「保存 WiFi」流程一致，保存后必须把联网开关打开。
                        self.ble.send(["cmd": "netcfg", "on": 1], timeout: 20) { [weak self] enableResult in
                            DispatchQueue.main.async {
                                guard let self = self else { return }
                                self.busy = false
                                switch enableResult {
                                case .success:
                                    self.setMessage("已保存并开启联网：\(name)，设备正在连接路由器…")
                                    self.refreshNet()
                                    self.scheduleRefresh(delay: 4)
                                case .failure(let error):
                                    self.setMessage("已保存 WiFi，但开启联网失败：\(error.localizedDescription)", error: true)
                                }
                            }
                        }
                    case .failure(let error):
                        self.busy = false
                        self.setMessage(error.localizedDescription, error: true)
                    }
                }
            }
            return
        }

        let query = [URLQueryItem(name: "action", value: "add"),
                     URLQueryItem(name: "ssid", value: name),
                     URLQueryItem(name: "pass", value: password)]
        postAddWiFi(query: query, name: name)
    }

    private func postAddWiFi(query: [URLQueryItem], name: String) {
        busy = true
        client.post("/api/net", query: query, formBody: true) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .failure(let error):
                    self.busy = false
                    self.setMessage(error.localizedDescription, error: true)
                case .success:
                    self.setMessage("WiFi 已保存，正在开启联网…")
                    self.client.post("/api/net", query: [URLQueryItem(name: "on", value: "1")], formBody: true) { [weak self] enableResult in
                        DispatchQueue.main.async {
                            guard let self = self else { return }
                            self.busy = false
                            switch enableResult {
                            case .success:
                                self.setMessage("已保存并开启联网：\(name)，设备正在连接路由器…")
                                self.refreshNet()
                                self.scheduleRefresh(delay: 4)
                            case .failure(let error):
                                self.setMessage("已保存 WiFi，但开启联网失败：\(error.localizedDescription)", error: true)
                            }
                        }
                    }
                }
            }
        }
    }

    func deleteWiFi(at index: Int) {
        if channel == .ble {
            guard ble.isReady else {
                setMessage("蓝牙未连接", error: true)
                return
            }
            busy = true
            ble.send(["cmd": "wifi_del", "idx": index], timeout: 20) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success:
                        self?.setMessage("已删除该 WiFi")
                        self?.refreshNet()
                        self?.scheduleRefresh()
                    case .failure(let error):
                        self?.setMessage(error.localizedDescription, error: true)
                    }
                }
            }
            return
        }

        postNet([URLQueryItem(name: "action", value: "del"),
                 URLQueryItem(name: "idx", value: String(index))],
                ok: "已删除该 WiFi")
    }

    private func postNet(_ query: [URLQueryItem], ok: String) {
        busy = true
        client.post("/api/net", query: query, formBody: true) { [weak self] result in
            DispatchQueue.main.async {
                self?.busy = false
                switch result {
                case .success:
                    self?.setMessage(ok)
                    self?.refreshNet()
                    self?.scheduleRefresh()
                case .failure(let error):
                    self?.setMessage(error.localizedDescription, error: true)
                }
            }
        }
    }

    func refreshGallery() {
        if channel == .ble {
            guard ble.isReady else { return }
            ble.send(["cmd": "carousel_list"], timeout: 20) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let data):
                        if let self = self, case .success(let value) = self.decode(MoInkCarouselState.self, from: data) {
                            self.carousel = value
                            if (value.items ?? []).isEmpty {
                                self.setMessage("图库是空的")
                            } else {
                                self.setMessage("蓝牙通道只读取槽位，缩略图请在 WiFi 通道查看")
                            }
                        }
                    case .failure(let error):
                        self?.setMessage(error.localizedDescription, error: true)
                    }
                }
            }
            return
        }

        client.get("/api/carousel/list",
                   query: [URLQueryItem(name: "_", value: String(Int(Date().timeIntervalSince1970)))]) { [weak self] (result: Result<MoInkCarouselState, Error>) in
            DispatchQueue.main.async {
                switch result {
                case .success(let value):
                    self?.carousel = value
                case .failure(let error):
                    self?.setMessage(error.localizedDescription, error: true)
                }
            }
        }
    }

    func deleteGallery(slot: Int) {
        if channel == .ble {
            guard ble.isReady else {
                setMessage("蓝牙未连接", error: true)
                return
            }
            busy = true
            ble.send(["cmd": "carousel_delete", "slot": slot], timeout: 20) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success:
                        self?.setMessage("已删除第 \(slot) 张")
                        self?.refreshGallery()
                    case .failure(let error):
                        self?.setMessage(error.localizedDescription, error: true)
                        self?.refreshGallery()
                    }
                }
            }
            return
        }

        busy = true
        client.post("/api/carousel/delete", query: [URLQueryItem(name: "slot", value: String(slot))]) { [weak self] result in
            DispatchQueue.main.async {
                self?.busy = false
                switch result {
                case .success:
                    self?.setMessage("已删除第 \(slot) 张")
                    self?.refreshGallery()
                case .failure(let error):
                    self?.setMessage(error.localizedDescription, error: true)
                    self?.refreshGallery()
                }
            }
        }
    }

    func showGallery(slot: Int) {
        if channel == .ble {
            guard ble.isReady else {
                setMessage("蓝牙未连接", error: true)
                return
            }
            busy = true
            ble.send(["cmd": "carousel_show", "slot": slot], timeout: 20) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success:
                        self?.setMessage("已切到第 \(slot) 张，屏幕正在刷新")
                        self?.refreshGallery()
                    case .failure(let error):
                        self?.setMessage(error.localizedDescription, error: true)
                    }
                }
            }
            return
        }

        busy = true
        client.post("/api/carousel/show", query: [URLQueryItem(name: "slot", value: String(slot))]) { [weak self] result in
            DispatchQueue.main.async {
                self?.busy = false
                switch result {
                case .success:
                    self?.setMessage("已切到第 \(slot) 张，屏幕正在刷新")
                    self?.refreshGallery()
                case .failure(let error):
                    self?.setMessage(error.localizedDescription, error: true)
                }
            }
        }
    }

    func uploadFrame(_ data: Data, save: Bool, show: Bool) {
        guard data.count >= 16 else {
            setMessage("画面数据不完整，请重新生成", error: true)
            return
        }
        if save && channel == .ble {
            setMessage("蓝牙通道只支持上屏；存图库请切到 WiFi", error: true)
            return
        }
        if channel == .ble {
            guard ble.isReady else {
                setMessage("蓝牙未连接", error: true)
                return
            }
            busy = true
            setMessage("正在通过蓝牙上传画面，约 20 秒…")
            ble.uploadFrame(data, save: false, show: show) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success:
                        self?.setMessage("画面已送达，设备正在刷新屏幕")
                        self?.scheduleRefresh(delay: 12)
                    case .failure(let error):
                        self?.setMessage("蓝牙上传失败：\(error.localizedDescription)", error: true)
                    }
                }
            }
            return
        }

        busy = true
        setMessage(save ? "正在存入图库…" : "正在上传画面…")
        client.uploadFrame(data, save: save, show: show) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                switch result {
                case .success:
                    if save {
                        self.setMessage("已存入图库；到编辑页下方「设备图库」点“显示”即可上屏")
                        self.refreshGallery()
                        self.refresh()
                    } else {
                        self.setMessage("画面已送达，屏幕刷新约 20 秒")
                        self.scheduleRefresh(delay: 12)
                    }
                case .failure(let error):
                    self.setMessage(error.localizedDescription, error: true)
                }
            }
        }
    }

    func savePlan(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        postCalendar([URLQueryItem(name: "action", value: "plan"),
                      URLQueryItem(name: "plan", value: value.isEmpty ? "~" : value)],
                     ok: "计划已保存")
    }

    func saveWeather(host: String, key: String,
                     completion: @escaping (Result<Void, Error>) -> Void) {
        let typedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentHost = calendar?.wh?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let h = typedHost.isEmpty ? currentHost : typedHost
        guard !h.isEmpty else {
            let error = MoInkAPIError(message: "先填和风 API Host")
            setMessage(error.localizedDescription, error: true)
            completion(.failure(error))
            return
        }

        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // 旧版固件只接受字母、数字、- 和 _；提前给出明确提示，不把 Key 清空。
        if !k.isEmpty {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            if k.rangeOfCharacter(from: allowed.inverted) != nil {
                let error = MoInkAPIError(message: "API Key 只能包含字母、数字、- 和 _")
                setMessage(error.localizedDescription, error: true)
                completion(.failure(error))
                return
            }
        }
        if k.isEmpty, let cfg = calendar?.wxcfg, cfg != 1 {
            let error = MoInkAPIError(message: "请填和风 API Key")
            setMessage(error.localizedDescription, error: true)
            completion(.failure(error))
            return
        }

        var query = [URLQueryItem(name: "action", value: "wxcfg"),
                     URLQueryItem(name: "host", value: h)]
        if !k.isEmpty { query.append(URLQueryItem(name: "key", value: k)) }
        postCalendar(query,
                     ok: "凭据已保存，设备正在更新天气",
                     completion: completion)
    }

    func requestWeatherNow() {
        postCalendar([URLQueryItem(name: "action", value: "wxnow")],
                     ok: "已请求设备立即更新")
    }

    /// 让设备切回日历画面。固件 action=view&on=1 会持久化 view_mode 并整屏刷新。
    func showCalendar() {
        guard channel != .ble else {
            setMessage("蓝牙通道暂不支持显示日历，请切到 WiFi 后重试", error: true)
            return
        }
        postCalendar([URLQueryItem(name: "action", value: "view"),
                      URLQueryItem(name: "on", value: "1")],
                     ok: "正在显示日历，整屏刷新约 20 秒")
    }

    /// 让设备从日历切回照片/图库画面。
    func showPhoto() {
        guard channel != .ble else {
            setMessage("蓝牙通道暂不支持显示照片，请切到 WiFi 后重试", error: true)
            return
        }
        postCalendar([URLQueryItem(name: "action", value: "photo")],
                     ok: "正在切换照片画面")
    }

    func clearWeather() {
        postCalendar([URLQueryItem(name: "action", value: "wxclear")],
                     ok: "已清除和风凭据与天气")
    }

    func setLocation(lat: Double, lon: Double) {
        let latText = String(format: "%.6f", lat)
        let lonText = String(format: "%.6f", lon)
        postCalendar([URLQueryItem(name: "action", value: "wxloc"),
                      URLQueryItem(name: "lat", value: latText),
                      URLQueryItem(name: "lon", value: lonText)],
                     ok: "定位已写入：\(String(format: "%.2f", lat)), \(String(format: "%.2f", lon))")
    }

    func reboot() {
        if channel == .ble {
            busy = true
            ble.send(["cmd": "reboot"], timeout: 8) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success:
                        self?.setMessage("已发送重启，等设备重新上线")
                    case .failure(let error):
                        self?.setMessage("重启请求：\(error.localizedDescription)")
                    }
                }
            }
            return
        }

        busy = true
        client.post("/api/reboot") { [weak self] result in
            DispatchQueue.main.async {
                self?.busy = false
                switch result {
                case .success:
                    self?.setMessage("已发送重启，等设备重新上线")
                case .failure(let error):
                    // 重启会掐断连接，超时也可能是成功。
                    self?.setMessage("重启请求：\(error.localizedDescription)", error: false)
                }
            }
        }
    }

    func factoryReset() {
        if channel == .ble {
            busy = true
            ble.send(["cmd": "factory"], timeout: 10) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success:
                        self?.setMessage("已恢复出厂，热点和蓝牙会重新出现")
                    case .failure(let error):
                        self?.setMessage("恢复出厂失败：\(error.localizedDescription)", error: true)
                    }
                }
            }
            return
        }

        busy = true
        client.post("/api/factory") { [weak self] result in
            DispatchQueue.main.async {
                self?.busy = false
                switch result {
                case .success:
                    self?.setMessage("已恢复出厂，热点会重新出现")
                case .failure(let error):
                    self?.setMessage("恢复出厂失败：\(error.localizedDescription)", error: true)
                }
            }
        }
    }

    func uploadFirmware(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard data.count > 1024 else {
                setMessage("文件太小，不像是固件", error: true)
                return
            }

            if channel == .ble {
                guard ble.isReady else {
                    setMessage("蓝牙未连接", error: true)
                    return
                }
                busy = true
                setMessage("正在通过蓝牙升级 \(data.count / 1024) KB 固件…")
                ble.uploadFirmware(data) { [weak self] result in
                    DispatchQueue.main.async {
                        self?.busy = false
                        switch result {
                        case .success:
                            self?.setMessage("升级已提交，设备正在重启。稍后重新连接蓝牙。")
                            self?.info = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                                if self?.channel == .ble {
                                    self?.ble.startScan()
                                }
                            }
                        case .failure(let error):
                            self?.setMessage("蓝牙升级失败：\(error.localizedDescription)\n可改用 WiFi 通道升级。", error: true)
                        }
                    }
                }
                return
            }

            busy = true
            setMessage("正在上传 \(data.count) KB 固件…")
            client.uploadFirmware(data, filename: url.lastPathComponent) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success(let text):
                        self?.setMessage("升级已提交：\(text)")
                        self?.scheduleRefresh(delay: 15)
                    case .failure(let error):
                        self?.setMessage(error.localizedDescription, error: true)
                    }
                }
            }
        } catch {
            setMessage("读不了这个文件：\(error.localizedDescription)", error: true)
        }
    }

    private func postCalendar(_ query: [URLQueryItem], ok: String,
                              completion: ((Result<Void, Error>) -> Void)? = nil) {
        if channel == .ble {
            guard ble.isReady else {
                let error = MoInkAPIError(message: "蓝牙未连接")
                setMessage(error.localizedDescription, error: true)
                completion?(.failure(error))
                return
            }
            guard let action = query.first(where: { $0.name == "action" })?.value else {
                let error = MoInkAPIError(message: "未知操作")
                setMessage(error.localizedDescription, error: true)
                completion?(.failure(error))
                return
            }
            func value(_ key: String) -> String? {
                query.first(where: { $0.name == key })?.value
            }

            var payload: [String: Any] = ["cmd": action]
            switch action {
            case "plan":
                let text = value("plan") ?? ""
                payload["text"] = text == "~" ? "" : text
            case "wxcfg":
                payload["host"] = value("host") ?? ""
                if let key = value("key"), !key.isEmpty { payload["key"] = key }
            case "wxloc":
                if let lat = value("lat").flatMap({ Double($0) }),
                   let lon = value("lon").flatMap({ Double($0) }) {
                    payload["lat"] = lat
                    payload["lon"] = lon
                } else {
                    let error = MoInkAPIError(message: "定位参数不正确")
                    setMessage(error.localizedDescription, error: true)
                    completion?(.failure(error))
                    return
                }
            case "wxnow", "wxclear":
                break
            default:
                let error = MoInkAPIError(message: "蓝牙通道暂不支持这个操作")
                setMessage(error.localizedDescription, error: true)
                completion?(.failure(error))
                return
            }

            busy = true
            ble.send(payload, timeout: 30) { [weak self] result in
                DispatchQueue.main.async {
                    self?.busy = false
                    switch result {
                    case .success:
                        self?.setMessage(ok)
                        self?.scheduleRefresh(delay: 2.0)
                        completion?(.success(()))
                    case .failure(let error):
                        self?.setMessage(error.localizedDescription, error: true)
                        completion?(.failure(error))
                    }
                }
            }
            return
        }

        busy = true
        client.post("/api/calendar", query: query) { [weak self] result in
            DispatchQueue.main.async {
                self?.busy = false
                switch result {
                case .success:
                    self?.setMessage(ok)
                    self?.scheduleRefresh(delay: 2.0)
                    completion?(.success(()))
                case .failure(let error):
                    self?.setMessage(error.localizedDescription, error: true)
                    completion?(.failure(error))
                }
            }
        }
    }

    private func scheduleRefresh(delay: TimeInterval = 1.5) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.refresh()
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) -> Result<T, Error> {
        do {
            return .success(try JSONDecoder().decode(type, from: data))
        } catch {
            return .failure(MoInkAPIError(message: "数据解析失败：\(error.localizedDescription)"))
        }
    }

    private func setMessage(_ text: String, error: Bool = false) {
        message = text
        lastError = error ? text : nil
    }
}


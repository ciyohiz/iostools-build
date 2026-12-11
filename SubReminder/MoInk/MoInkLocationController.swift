import Foundation
import CoreLocation

final class MoInkLocationController: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var status: String = ""
    private let manager = CLLocationManager()
    private var completion: ((Result<CLLocationCoordinate2D, Error>) -> Void)?
    private var finished = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func request(completion: @escaping (Result<CLLocationCoordinate2D, Error>) -> Void) {
        self.completion = completion
        self.finished = false
        status = "正在获取手机定位…"

        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            finish(.failure(MoInkAPIError(message: "定位权限被拒绝，请到系统设置里允许墨印定位")))
        default:
            finish(.failure(MoInkAPIError(message: "定位权限状态未知")))
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        guard !finished else { return }
        finished = true
        switch result {
        case .success:
            status = "定位成功"
        case .failure(let error):
            status = error.localizedDescription
        }
        completion?(result)
        completion = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if completion != nil && !finished {
                manager.requestLocation()
            }
        case .denied, .restricted:
            finish(.failure(MoInkAPIError(message: "定位权限被拒绝，请到系统设置里允许墨印定位")))
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else {
            finish(.failure(MoInkAPIError(message: "没有拿到定位结果")))
            return
        }
        finish(.success(location.coordinate))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(MoInkAPIError(message: "定位失败：\(error.localizedDescription)")))
    }
}


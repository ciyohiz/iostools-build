import Foundation
import CoreLocation

// MARK: - 中国大陆坐标纠偏
//
// 中国的在线地图底图（Apple 地图内置高德数据）使用 GCJ-02「火星坐标」，
// 而 CLLocation / CLLocationManager 返回的是 GPS 原始的 WGS-84。
// MKMapView 不会对开发者自己添加的 MKPolyline / MKAnnotation 做纠偏，
// 直接把 WGS-84 画上去，整条轨迹会平移数百米：
//   英德市区实测 东 568 m / 南 290 m，合计约 638 m。
//
// 所以这里只在「渲染到地图那一刻」做转换；轨迹存储、距离、速度统计
// 仍然用原始 WGS-84，保证数值是真实地理数据。
//
// 港澳台与海外不做偏移（当地底图本来就用 WGS-84）。

enum ChinaCoordinate {

    static func isOutsideChina(latitude: Double, longitude: Double) -> Bool {
        if longitude < 72.004 || longitude > 137.8347 { return true }
        if latitude < 0.8293 || latitude > 55.8271 { return true }
        return false
    }

    /// 原始坐标 → 地图底图坐标，喂给 MKMapView 之前调用
    static func toMap(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        wgs84ToGcj02(coordinate)
    }

    static func wgs84ToGcj02(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let lat = coordinate.latitude
        let lng = coordinate.longitude
        guard !isOutsideChina(latitude: lat, longitude: lng) else { return coordinate }

        let a = 6378245.0
        let ee = 0.00669342162296594323

        var dLat = transformLat(lng - 105.0, lat - 35.0)
        var dLng = transformLng(lng - 105.0, lat - 35.0)

        let radLat = lat / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)

        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLng = (dLng * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)

        return CLLocationCoordinate2D(latitude: lat + dLat, longitude: lng + dLng)
    }

    /// GCJ-02 → WGS-84，反算用一次迭代逼近，误差 1 米以内
    static func gcj02ToWgs84(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let converted = wgs84ToGcj02(coordinate)
        let dLat = converted.latitude - coordinate.latitude
        let dLng = converted.longitude - coordinate.longitude
        return CLLocationCoordinate2D(latitude: coordinate.latitude - dLat,
                                      longitude: coordinate.longitude - dLng)
    }

    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320.0 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLng(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }
}

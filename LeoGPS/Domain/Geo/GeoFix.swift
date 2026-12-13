import CoreLocation
// MARK: - 国内坐标系（GCJ-02 / WGS-84）
/// 高德、Apple 地图在国内用的是 GCJ-02（火星坐标）。尾插喂给 iOS 的坐标会被系统
/// 当成 WGS-84 再纠偏一次 → 地图上就偏几百米。这里做双向换算：
/// 选点(GCJ) → 下发前转 WGS-84；系统回传的 WGS-84 → 转回 GCJ 看"别人看到的位置"。
enum GeoFix {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323
    static func outOfChina(_ lat: Double, _ lon: Double) -> Bool {
        lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271
    }
    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320.0 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }
    private static func transformLon(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }
    static func wgs2gcj(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        if outOfChina(lat, lon) { return CLLocationCoordinate2D(latitude: lat, longitude: lon) }
        var dLat = transformLat(lon - 105.0, lat - 35.0)
        var dLon = transformLon(lon - 105.0, lat - 35.0)
        let radLat = lat / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)
        return CLLocationCoordinate2D(latitude: lat + dLat, longitude: lon + dLon)
    }
    static func wgs2gcj(_ coordinate: GeoCoordinate) -> GeoCoordinate {
        let result = wgs2gcj(coordinate.latitude, coordinate.longitude)
        return GeoCoordinate(result, datum: .gcj02)
    }
    /// 逆换算用迭代逼近（没有解析解），8 轮足够收敛到厘米级
    static func gcj2wgs(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        if outOfChina(lat, lon) { return CLLocationCoordinate2D(latitude: lat, longitude: lon) }
        var wLat = lat
        var wLon = lon
        for _ in 0..<8 {
            let g = wgs2gcj(wLat, wLon)
            let dLat = g.latitude - lat
            let dLon = g.longitude - lon
            if abs(dLat) < 1e-9 && abs(dLon) < 1e-9 { break }
            wLat -= dLat
            wLon -= dLon
        }
        return CLLocationCoordinate2D(latitude: wLat, longitude: wLon)
    }
    static func gcj2wgs(_ coordinate: GeoCoordinate) -> GeoCoordinate {
        let result = gcj2wgs(coordinate.latitude, coordinate.longitude)
        return GeoCoordinate(result, datum: .wgs84)
    }
}

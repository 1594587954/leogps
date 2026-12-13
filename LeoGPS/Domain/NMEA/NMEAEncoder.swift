import Foundation
import CoreLocation
// MARK: - NMEA 组帧
enum NMEA {
    static func frame(for location: CLLocation, at date: Date) -> Data {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute, .second, .day, .month, .year], from: date)
        let time = String(format: "%02d%02d%02d.0", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let dmy = String(format: "%02d%02d%02d", c.day ?? 1, c.month ?? 1, (c.year ?? 2000) % 100)
        let lat = coord(location.coordinate.latitude, digits: 2)
        let lon = coord(location.coordinate.longitude, digits: 3)
        let northSouth = location.coordinate.latitude < 0 ? "S" : "N"
        let eastWest = location.coordinate.longitude < 0 ? "W" : "E"
        let gga = "$GPGGA,\(time),\(lat),\(northSouth),\(lon),\(eastWest),1,09,0.6,100.0,M,0.0,M,,"
        let rmc = "$GPRMC,\(time),A,\(lat),\(northSouth),\(lon),\(eastWest),0.0,0.0,\(dmy),0.0,E,A"
        return Data((gga + rmc).utf8)
    }
    static func coord(_ value: Double, digits: Int) -> String {
        let a = abs(value)
        let deg = Int(a)
        var min = (a - Double(deg)) * 60.0
        if min >= 60.0 { min = 59.999999 }
        return String(format: "%0\(digits)d%09.6f", deg, min)
    }
    /// 校验和：`$` 与 `*` 之间所有字符逐字节异或，两位大写十六进制
    static func checksum(_ body: String) -> String {
        var x: UInt8 = 0
        for b in body.utf8 { x ^= b }
        return String(format: "%02X", x)
    }
    private static func line(_ body: String) -> Data {
        Data("$\(body)*\(checksum(body))\r\n".utf8)
    }
    static func validate(_ sentence: Data) -> Bool {
        let bytes = [UInt8](sentence)
        guard bytes.count > 6,
              bytes.first == 0x24,
              bytes[bytes.count - 2] == 0x0D,
              bytes[bytes.count - 1] == 0x0A,
              let star = bytes.lastIndex(of: 0x2A),
              star > 1,
              star + 3 <= bytes.count,
              let checksum = String(bytes: bytes[(star + 1)..<(star + 3)], encoding: .ascii) else {
            return false
        }
        var calculated: UInt8 = 0
        for byte in bytes[1..<star] { calculated ^= byte }
        return checksum.uppercased() == String(format: "%02X", calculated)
    }
    /// 标准 NMEA 0183 候选语句（GGA + RMC，各带校验和与 CRLF）。
    /// 这是针对旧 LBS 尾插的待验证写入格式；仅凭 GATT 写入成功，不能证明设备已接受坐标。
    static func standardSentences(for location: CLLocation, at date: Date) -> [Data] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute, .second, .day, .month, .year], from: date)
        let time = String(format: "%02d%02d%02d.0", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let dmy = String(format: "%02d%02d%02d", c.day ?? 1, c.month ?? 1, (c.year ?? 2000) % 100)
        let lat = coord(location.coordinate.latitude, digits: 2)
        let lon = coord(location.coordinate.longitude, digits: 3)
        let northSouth = location.coordinate.latitude < 0 ? "S" : "N"
        let eastWest = location.coordinate.longitude < 0 ? "W" : "E"
        let gga = "GPGGA,\(time),\(lat),\(northSouth),\(lon),\(eastWest),1,09,0.6,100.0,M,0.0,M,,"
        let rmc = "GPRMC,\(time),A,\(lat),\(northSouth),\(lon),\(eastWest),0.0,0.0,\(dmy),0.0,E,A"
        return [line(gga), line(rmc)]
    }
}

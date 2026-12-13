import CoreLocation
import Foundation
enum CoordinateInputParser {
    static func parse(_ input: String) -> CLLocationCoordinate2D? {
        let normalized = input
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: " ", with: ",")
            .replacingOccurrences(of: "；", with: ",")
        let parts = normalized.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        guard parts.count == 2,
              let latitude = Double(parts[0]),
              let longitude = Double(parts[1]),
              abs(latitude) <= 90,
              abs(longitude) <= 180 else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

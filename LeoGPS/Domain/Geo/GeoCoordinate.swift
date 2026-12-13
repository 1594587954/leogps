import CoreLocation
enum CoordinateDatum: Equatable {
    case wgs84
    case gcj02
}
/// A coordinate always carries the reference system it is expressed in.
struct GeoCoordinate: Equatable {
    let latitude: Double
    let longitude: Double
    let datum: CoordinateDatum
    init(_ coordinate: CLLocationCoordinate2D, datum: CoordinateDatum) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.datum = datum
    }
    init(latitude: Double, longitude: Double, datum: CoordinateDatum) {
        self.latitude = latitude
        self.longitude = longitude
        self.datum = datum
    }
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
    func converted(to target: CoordinateDatum) -> GeoCoordinate {
        guard target != datum else { return self }
        switch (datum, target) {
        case (.gcj02, .wgs84):
            return GeoFix.gcj2wgs(self)
        case (.wgs84, .gcj02):
            return GeoFix.wgs2gcj(self)
        default:
            return self
        }
    }
}

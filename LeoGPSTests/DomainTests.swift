import CoreLocation
import XCTest
@testable import LeoGPS

final class DomainTests: XCTestCase {
    func testCoordinateRoundTripInChina() {
        let map = GeoCoordinate(latitude: 23.112852, longitude: 113.262812, datum: .gcj02)
        let wgs = map.converted(to: .wgs84)
        let restored = wgs.converted(to: .gcj02)

        XCTAssertEqual(wgs.datum, .wgs84)
        XCTAssertEqual(restored.latitude, map.latitude, accuracy: 1e-7)
        XCTAssertEqual(restored.longitude, map.longitude, accuracy: 1e-7)
    }

    func testCoordinateOutsideChinaIsUnchanged() {
        let wgs = GeoCoordinate(latitude: 51.5, longitude: -0.12, datum: .wgs84)
        let map = wgs.converted(to: .gcj02)

        XCTAssertEqual(map.latitude, wgs.latitude, accuracy: 1e-12)
        XCTAssertEqual(map.longitude, wgs.longitude, accuracy: 1e-12)
    }

    func testCoordinateParserAcceptsSupportedSeparatorsAndRejectsInvalidRanges() {
        XCTAssertEqual(CoordinateInputParser.parse("23.1291,113.2644")?.latitude, 23.1291)
        XCTAssertEqual(CoordinateInputParser.parse("23.1291 113.2644")?.longitude, 113.2644)
        XCTAssertEqual(CoordinateInputParser.parse("23.1291，113.2644")?.latitude, 23.1291)
        XCTAssertNil(CoordinateInputParser.parse("广州塔"))
        XCTAssertNil(CoordinateInputParser.parse("91,113"))
        XCTAssertNil(CoordinateInputParser.parse("23,181"))
    }

    func testLeoFrameRetainsCapturedLengthAndNMEASentencesValidate() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let location = CLLocation(latitude: 23.113204, longitude: 113.263175)
        let frame = NMEA.frame(for: location, at: date)
        let sentences = NMEA.standardSentences(for: location, at: date)

        XCTAssertEqual(frame.count, 138)
        XCTAssertEqual(sentences.count, 2)
        XCTAssertTrue(sentences.allSatisfy(NMEA.validate))
        XCTAssertTrue(sentences.allSatisfy { $0.suffix(2) == Data([0x0D, 0x0A]) })
    }

    func testNMEAUsesCorrectHemisphereForNegativeCoordinates() {
        let location = CLLocation(latitude: -33.8688, longitude: -151.2093)
        let frame = String(data: NMEA.frame(for: location, at: Date(timeIntervalSince1970: 0)), encoding: .utf8)

        XCTAssertTrue(frame?.contains(",S,") == true)
        XCTAssertTrue(frame?.contains(",W,") == true)
    }

    func testLegacyCandidateSelectionAndWriteModes() {
        let channels = [
            LegacyChannel(uuid: "FF03", service: "FF00", canWrite: true, canNotify: false,
                          withResponse: false, withoutResponse: true),
            LegacyChannel(uuid: "FF01", service: "FF00", canWrite: true, canNotify: false,
                          withResponse: false, withoutResponse: true),
            LegacyChannel(uuid: "FF02", service: "FF00", canWrite: false, canNotify: true,
                          withResponse: false, withoutResponse: false)
        ]
        let picked = LegacyPick.pick(channels)
        XCTAssertEqual(picked.write?.uuid, "FF01")
        XCTAssertEqual(picked.notify?.uuid, "FF02")

        let dualWrite = LegacyChannel(uuid: "FF02", service: "FF00", canWrite: true, canNotify: false,
                                      withResponse: true, withoutResponse: true)
        XCTAssertEqual(LegacyPick.writeOptions(for: dualWrite).map(\.modeName), ["无响应", "有响应"])
    }

    func testTakeoverThresholdsAndStaleSampleHandling() {
        XCTAssertEqual(LocationTakeoverVerifier.evaluate(distanceMeters: 24, previous: .unknown, immediate: false), .effective)
        XCTAssertEqual(LocationTakeoverVerifier.evaluate(distanceMeters: 40, previous: .unknown, immediate: false), .checking)
        XCTAssertEqual(LocationTakeoverVerifier.evaluate(distanceMeters: 61, previous: .unknown, immediate: false), .notEffective)
        XCTAssertEqual(LocationTakeoverVerifier.evaluate(distanceMeters: 500, previous: .unknown, immediate: true), .checking)
        XCTAssertEqual(LocationTakeoverVerifier.evaluate(distanceMeters: nil, previous: .unknown, immediate: false), .unknown)
    }
}

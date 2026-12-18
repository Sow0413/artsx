import XCTest
@testable import SurveyCore

final class SitePlaneTextTests: XCTestCase {
    func testObservedPointIsShownInTheSelectedZone() {
        let latitude = 43.02
        let longitude = 141.02
        let zone7 = SitePlaneText.line(latitudeDegrees: latitude, longitudeDegrees: longitude, zone: 7)
        let zone9 = SitePlaneText.line(latitudeDegrees: latitude, longitudeDegrees: longitude, zone: 9)
        let plane7 = PlaneRectangular.forward(latitudeDegrees: latitude, longitudeDegrees: longitude, zone: 7)
        let plane9 = PlaneRectangular.forward(latitudeDegrees: latitude, longitudeDegrees: longitude, zone: 9)
        XCTAssertEqual(zone7, String(format: "7系　北 %.3f　東 %.3f", plane7?.northingMeters ?? 0, plane7?.eastingMeters ?? 0))
        XCTAssertEqual(zone9, String(format: "9系　北 %.3f　東 %.3f", plane9?.northingMeters ?? 0, plane9?.eastingMeters ?? 0))
        XCTAssertNotEqual(zone7, zone9)
    }
}

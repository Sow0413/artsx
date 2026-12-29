import XCTest
@testable import SurveyCore

final class LoginApproveCopyTests: XCTestCase {
    func testSurveyorFromModeOrIPadTarget() {
        XCTAssertTrue(LoginApproveCopy.isSurveyor(mode: "surveyor", target: "portal"))
        XCTAssertTrue(LoginApproveCopy.isSurveyor(mode: "admin", target: "ipad:dev-1"))
        XCTAssertFalse(LoginApproveCopy.isSurveyor(mode: "admin", target: "admin"))
        XCTAssertFalse(LoginApproveCopy.isSurveyor(mode: nil, target: "portal"))
        XCTAssertFalse(LoginApproveCopy.isSurveyor(mode: nil, target: nil))
    }

    func testPCCopyUnchanged() {
        XCTAssertEqual(LoginApproveCopy.title(surveyor: false), "PC のログインの承認")
        XCTAssertEqual(LoginApproveCopy.explain(surveyor: false), "PC の画面に出た QR です。自分が今ログインしようとしている時だけ承認してください。")
        XCTAssertEqual(LoginApproveCopy.approved(surveyor: false), "承認しました。PC の画面が進みます。")
        XCTAssertEqual(LoginApproveCopy.locationMismatch(surveyor: false), "PC とこの端末の場所が違います。同じ端末で開いたリンクだけ承認できます。")
        XCTAssertEqual(LoginApproveCopy.targetLine("admin"), "入る先: 管理コンソール")
        XCTAssertEqual(LoginApproveCopy.targetLine("portal"), "入る先: 会員ポータル")
        XCTAssertEqual(LoginApproveCopy.deviceLine(surveyor: false, ua: "Safari"), "ブラウザ: Safari")
    }

    func testSurveyorCopyTalksAboutIPadTower() {
        XCTAssertEqual(LoginApproveCopy.title(surveyor: true), "iPad 司令塔のログインの承認")
        XCTAssertTrue(LoginApproveCopy.explain(surveyor: true).contains("iPad"))
        XCTAssertFalse(LoginApproveCopy.explain(surveyor: true).contains("PC の画面"))
        XCTAssertEqual(LoginApproveCopy.approved(surveyor: true), "承認しました。iPad の画面が進みます。")
        XCTAssertEqual(LoginApproveCopy.targetLine("ipad:abc"), "入る先: iPad 司令塔")
        XCTAssertEqual(LoginApproveCopy.deviceLine(surveyor: true, ua: "iPad"), "端末: iPad")
        XCTAssertFalse(LoginApproveCopy.locationMismatch(surveyor: true).contains("PC"))
    }
}

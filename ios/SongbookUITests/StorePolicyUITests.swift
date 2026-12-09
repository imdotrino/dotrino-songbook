import XCTest

/// CONVENCIONES §16.5: in iOS nothing about paying or donating, anywhere the app draws. App Store
/// rejected 0.1.13 (2.5.19, 2026-12-09) for the Ko-fi coin of a web page.
final class StorePolicyUITests: XCTestCase {
    static let money = #"(?i)ko-?fi|paypal|patreon|don(ar|ate|ation|aci)|apoy|support the|suscr|subscri|premium|precio|price|\$\s?\d"#

    private func texts(_ app: XCUIApplication) -> [String] {
        (app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex + app.links.allElementsBoundByIndex)
            .filter { $0.exists }.map { $0.label }
    }

    func testNoMoneyOnScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-resetView", "-demoSong"]
        app.launch()
        XCTAssertTrue(app.buttons["song-new"].waitForExistence(timeout: 15))
        let re = try! NSRegularExpression(pattern: Self.money)
        func check(_ where_: String) {
            for t in texts(app) where re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil {
                XCTFail("«\(t)» on screen (\(where_))")
            }
        }
        check("library")
        // The bar's button opens «Share and feedback»: Discord, report a bug, share. No coin, no Donate.
        let feedback = app.buttons["support-coin"]
        XCTAssertTrue(feedback.waitForExistence(timeout: 5))
        feedback.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Comparte y opina' OR label == 'Share and feedback'")).firstMatch.waitForExistence(timeout: 5))
        check("share and feedback sheet")
        XCTAssertFalse(app.images["DotrinoCoin"].exists, "the coin image is not in iOS")
    }
}

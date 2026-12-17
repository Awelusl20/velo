import XCTest

/// Rides with the built-in test bike (the simulator has no Bluetooth), saves to Apple Health,
/// and keeps screenshots of each screen.
final class RideTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-fakeBike"]
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func text(_ value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", value)).firstMatch
    }

    func testRideAndSaveToHealth() throws {
        XCTAssert(text("Ready").waitForExistence(timeout: 20), "page did not load")
        shot("1-ready")

        app.buttons["Connect"].firstMatch.tap()
        let bike = app.buttons["Test bike"]
        XCTAssert(bike.waitForExistence(timeout: 10), "device list did not show the test bike")
        bike.tap()

        XCTAssert(text("Riding").waitForExistence(timeout: 20), "ride did not start by itself")
        sleep(25)
        shot("2-riding")

        app.buttons["Finish and save"].tap()

        // First ride: iOS asks which data Vélo may write to Apple Health. The sheet can take a while to
        // appear, so keep looking for it until the ride page says it is in Apple Health.
        let turnOnAll = app.staticTexts["Turn On All"]
        let saved = text("In Apple Health")
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline && !saved.exists {
            if turnOnAll.exists {
                shot("3-health-permission")
                turnOnAll.tap()
                let allow = app.buttons["Allow"].firstMatch
                if allow.waitForExistence(timeout: 10) { allow.tap() }
            }
            sleep(1)
        }
        XCTAssert(saved.waitForExistence(timeout: 5), "ride was not saved to Apple Health")
        sleep(2)
        shot("4-ride-summary")

        app.links["History"].tap()
        XCTAssert(text("Personal records").waitForExistence(timeout: 10))
        shot("5-history")

        app.links["Profile"].tap()
        XCTAssert(text("Save every ride to Apple Health").waitForExistence(timeout: 10))
        shot("6-profile")
    }
}

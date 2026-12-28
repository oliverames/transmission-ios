import XCTest

final class TransmissionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testMainNavigationAndInspectorFlow() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-demo"]
        app.launch()

        // Main Transfers screen
        XCTAssertTrue(app.navigationBars["Transfers"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Ubuntu 26.04.1 LTS Desktop (ARM64)"].waitForExistence(timeout: 5))

        // Open Add Magnet sheet
        app.buttons["Add Transfer"].tap()
        let openMagnetButton = app.buttons["Open Magnet Link…"]
        XCTAssertTrue(openMagnetButton.waitForExistence(timeout: 3))
        openMagnetButton.tap()
        XCTAssertTrue(app.navigationBars["Open Magnet Link"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()

        // Navigate into Torrent Inspector
        app.buttons["Ubuntu 26.04.1 LTS Desktop (ARM64)"].tap()
        XCTAssertTrue(app.buttons["Pieces Map"].waitForExistence(timeout: 5))

        // Every page of the inspector shows its own content
        for (page, content) in [
            ("Files", app.buttons["Check All"]),
            ("Peers", app.staticTexts["Peer Discovery Sources"]),
            ("Trackers", app.staticTexts["Tier 1"]),
            ("Options", app.switches["Stay within global bandwidth limits"])
        ] {
            app.buttons[page].firstMatch.tap()
            XCTAssertTrue(content.waitForExistence(timeout: 3), page)
        }

        // Back returns to the list and clears the open transfer
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Transfers"].waitForExistence(timeout: 3))

        // The bar at the bottom opens the speed limits, and its turtle turns Speed Limit on and off
        let quickLimits = app.buttons["Speed Limits"]
        if quickLimits.waitForExistence(timeout: 3) {
            quickLimits.tap()
            XCTAssertTrue(app.navigationBars["Speed Limits"].waitForExistence(timeout: 3))
            app.buttons["Done"].tap()
        }
        let turtle = app.descendants(matching: .any)["Speed Limit"].firstMatch
        XCTAssertTrue(turtle.waitForExistence(timeout: 3))
        XCTAssertEqual(turtle.value as? String, "Off")
        turtle.tap()
        XCTAssertEqual(turtle.value as? String, "On")
        turtle.tap()

        // Verify Activity, Log, and Settings tabs. A folded iPhone Duo shows them in a side column, not a tab bar.
        app.buttons["Activity"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 3))

        app.buttons["Log"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Message Log"].waitForExistence(timeout: 3))

        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))

        // Every category opens its page. Side by side there is no Back button. A folded iPhone Duo has it in the side column.
        for category in ["General", "Transfers", "Groups", "Bandwidth", "Peers", "Network", "Remote", "About"] {
            let row = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", category)).firstMatch
            if !row.waitForExistence(timeout: 2) { app.swipeUp() }
            row.tap()
            XCTAssertTrue(app.navigationBars[category].waitForExistence(timeout: 3), category)
            let back = app.buttons["BackButton"].firstMatch
            if back.exists {
                back.tap()
                XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
            }
        }
    }
}

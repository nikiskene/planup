import XCTest

final class RecorderUITests: XCTestCase {
    @MainActor func testRecordPauseFinishAndRecoverAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--meetings"]
        addUIInterruptionMonitor(withDescription: "Microphone permission") { alert in
            if alert.buttons["Allow"].firstMatch.exists { alert.buttons["Allow"].firstMatch.tap(); return true }
            if alert.buttons["OK"].firstMatch.exists { alert.buttons["OK"].firstMatch.tap(); return true }
            return false
        }
        app.launch()
        let title = "Recorder QA \(UUID().uuidString.prefix(6))"
        let field = app.textFields["meeting-title"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap(); field.typeText(title)
        app.buttons["record-meeting"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.alerts.firstMatch.waitForExistence(timeout: 3) {
            let alert = springboard.alerts.firstMatch
            if alert.buttons["Allow"].firstMatch.exists { alert.buttons["Allow"].firstMatch.tap() }
            else if alert.buttons["OK"].firstMatch.exists { alert.buttons["OK"].firstMatch.tap() }
        }
        XCTAssertTrue(app.buttons["finish-recording"].waitForExistence(timeout: 10))
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 3))
        app.buttons["Resume"].tap()
        app.buttons["finish-recording"].tap()
        XCTAssertTrue(app.buttons["transcribe-meeting"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Play audio"].exists)
        app.buttons["Play audio"].tap()
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "Saved meeting"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        app.staticTexts[title].tap()
        XCTAssertTrue(app.buttons["transcribe-meeting"].waitForExistence(timeout: 5))
    }
}

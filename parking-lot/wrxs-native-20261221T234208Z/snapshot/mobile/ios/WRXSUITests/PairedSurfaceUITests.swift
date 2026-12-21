import XCTest

final class PairedSurfaceUITests: XCTestCase {
    @MainActor func testKeepPassageAndReturnToItsSource() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--duo-fixture"]
        app.launch()
        let keep = app.buttons["keep-passage"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 15))
        keep.tap()
        app.buttons["Keep as action"].firstMatch.tap()
        let source = app.buttons["outcome-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        source.tap()
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        XCTAssertTrue(keep.isHittable)
    }

    @MainActor func testBothWorkingSurfacesAreVisibleOnWideDisplay() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--duo-fixture"]
        app.launch()
        let conversation = app.descendants(matching: .any).matching(identifier: "conversation-surface").firstMatch
        let outcomes = app.descendants(matching: .any).matching(identifier: "outcomes-surface").firstMatch
        XCTAssertTrue(conversation.waitForExistence(timeout: 15))
        guard app.windows.firstMatch.frame.width >= 640 else { throw XCTSkip("Wide-display check; run this on Duo inner display or iPad.") }
        XCTAssertTrue(outcomes.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(conversation.frame.width, 250)
        XCTAssertGreaterThan(outcomes.frame.width, 250)
        XCTAssertFalse(conversation.frame.intersects(outcomes.frame), "The two content surfaces must not overlap.")
        XCTAssertTrue(app.buttons["keep-passage"].firstMatch.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Conversation and outcomes"; attachment.lifetime = .keepAlways; add(attachment)
    }
}

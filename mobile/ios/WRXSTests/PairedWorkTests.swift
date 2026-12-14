import XCTest
@testable import WRXS

final class PairedWorkTests: XCTestCase {
    func testBookFoldLeavesBothWorkSurfacesOutsideReservedBand() {
        let fold = CGRect(x: 455, y: 0, width: 40, height: 669)
        let layout = WorkSurfaceFrames.resolve(size: CGSize(width: 951, height: 669), regular: true, division: fold)
        XCTAssertEqual(layout.axis, .horizontal)
        XCTAssertEqual(layout.primary.maxX, fold.minX)
        XCTAssertEqual(layout.secondary.minX, fold.maxX)
        XCTAssertFalse(layout.primary.intersects(fold))
        XCTAssertFalse(layout.secondary.intersects(fold))
        XCTAssertGreaterThan(layout.primary.width, 280)
        XCTAssertGreaterThan(layout.secondary.width, 280)
    }
    func testTabletopKeepsContentAboveAndBelowFold() {
        let layout = WorkSurfaceFrames.resolve(size: CGSize(width: 669, height: 951), regular: true,
                                              division: CGRect(x: 0, y: 460, width: 669, height: 30))
        XCTAssertEqual(layout.axis, .vertical)
        XCTAssertEqual(layout.primary.maxY, 460)
        XCTAssertEqual(layout.secondary.minY, 490)
    }
    func testNarrowWindowFallsBackToOneSurface() {
        XCTAssertFalse(WorkSurfaceFrames.resolve(size: CGSize(width: 466, height: 678), regular: false).paired)
        XCTAssertFalse(WorkSurfaceFrames.resolve(size: CGSize(width: 550, height: 900), regular: true).paired)
        XCTAssertTrue(WorkSurfaceFrames.resolve(size: CGSize(width: 669, height: 850), regular: true).paired)
        XCTAssertTrue(WorkSurfaceFrames.resolve(size: CGSize(width: 951, height: 300), regular: true).paired, "Opening the keyboard must not discard the second surface.")
    }
    @MainActor func testSourceCardsPersistDeduplicateAndKeepNotes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MeetingStore(directory: folder)
        let line = TranscriptLine(start: 12, end: 16, speaker: "a", text: "Send the proposal on Friday.")
        var meeting = Meeting(title: "Review", audioFilename: "sample.caf")
        meeting.lines = [line]; meeting.notes = "Keep this note."
        store.save(meeting)
        let id = try XCTUnwrap(store.keep(line, as: .action, in: meeting.id))
        XCTAssertEqual(store.keep(line, as: .action, in: meeting.id), id)
        var card = try XCTUnwrap(store.meeting(meeting.id)?.outcomes?.first)
        card.text = "Send revised proposal"; card.owner = "Kate"; card.completed = true
        store.updateOutcome(card, in: meeting.id)
        let copy = try XCTUnwrap(MeetingStore(directory: folder).meeting(meeting.id))
        XCTAssertEqual(copy.outcomes?.count, 1)
        XCTAssertEqual(copy.outcomes?.first?.sourceLineID, line.id)
        XCTAssertEqual(copy.outcomes?.first?.quote, line.text)
        XCTAssertEqual(copy.outcomes?.first?.sourceStart, 12)
        XCTAssertEqual(copy.outcomes?.first?.owner, "Kate")
        XCTAssertEqual(copy.notes, "Keep this note.")
        XCTAssertTrue(copy.exportText.contains("Send revised proposal"))
    }
    func testBuildTwoMetadataStillDecodesWithoutOutcomes() throws {
        let old = Meeting(title: "Existing recording", audioFilename: "existing.caf")
        let encoded = try JSONEncoder().encode(old)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "outcomes")
        let decoded = try JSONDecoder().decode(Meeting.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.title, old.title)
        XCTAssertNil(decoded.outcomes)
    }
}

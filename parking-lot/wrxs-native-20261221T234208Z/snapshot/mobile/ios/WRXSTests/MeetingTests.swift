import XCTest
import WRXSSpeech
@testable import WRXS

final class MeetingTests: XCTestCase {
    func testWordsKeepSpeakerIdentityAndUnlabelledGaps() {
        let words = [SpeechWord(text: "Hello", start: 0, end: 0.4), SpeechWord(text: "there.", start: 0.5, end: 0.9),
                     SpeechWord(text: "Guten", start: 1.2, end: 1.5), SpeechWord(text: "Tag.", start: 1.6, end: 2),
                     SpeechWord(text: "Unclear", start: 4, end: 4.5)]
        let turns = [SpeakerTurn(speaker: "a", start: 0, end: 1), SpeakerTurn(speaker: "b", start: 1.1, end: 2.1)]
        let lines = TranscriptAlignment.lines(words: words, turns: turns, fallback: "", duration: 5)
        XCTAssertEqual(lines.map(\.speaker), ["a", "b", "unknown"])
        XCTAssertEqual(lines.map(\.text), ["Hello there.", "Guten Tag.", "Unclear"])
        XCTAssertEqual(lines[1].start, 1.2)
    }

    func testOverlappingVoicesAreMarkedInsteadOfInventingIdentity() {
        let lines = TranscriptAlignment.lines(words: [SpeechWord(text: "Yes", start: 1, end: 2)],
            turns: [SpeakerTurn(speaker: "a", start: 0, end: 3), SpeakerTurn(speaker: "b", start: 0, end: 3)],
            fallback: "Yes", duration: 3)
        XCTAssertEqual(lines.first?.speaker, "overlap")
    }

    func testMissingTimingsPreserveTranscript() {
        let lines = TranscriptAlignment.lines(words: [], turns: [], fallback: "Hallo world", duration: 10)
        XCTAssertEqual(lines.first?.text, "Hallo world")
        XCTAssertEqual(lines.first?.speaker, "unknown")
        XCTAssertEqual(lines.first?.end, 10)
    }

    @MainActor func testInterruptedRecordingRecoversAndCorrectionsPersist() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MeetingStore(directory: folder)
        var item = Meeting(title: "Review", audioFilename: "test.caf", status: "recording")
        item.lines = [TranscriptLine(start: 0, end: 1, speaker: "a", text: "A corrected sentence.")]
        item.speakerNames = ["a": "Kate"]
        item.notes = "Call tomorrow."
        item.expectedSpeakers = 2
        store.save(item)
        XCTAssertNil(store.error)
        let recovered = MeetingStore(directory: folder)
        let copy = try XCTUnwrap(recovered.meeting(item.id))
        XCTAssertEqual(copy.status, "recorded")
        XCTAssertNotNil(copy.warning)
        XCTAssertEqual(copy.speakerNames["a"], "Kate")
        XCTAssertEqual(copy.notes, "Call tomorrow.")
        XCTAssertEqual(copy.expectedSpeakers, 2)
        XCTAssertTrue(copy.exportText.contains("Kate: A corrected sentence."))
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    @MainActor func testCorruptMetadataIsKeptAndDoesNotHideOtherMeetings() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MeetingStore(directory: folder)
        let item = Meeting(title: "Good record", audioFilename: "test.caf")
        store.save(item)
        let corrupt = folder.appendingPathComponent("broken.json")
        try Data("not json".utf8).write(to: corrupt)
        let reopened = MeetingStore(directory: folder)
        XCTAssertEqual(reopened.meetings.count, 1)
        XCTAssertNotNil(reopened.error)
        XCTAssertTrue(FileManager.default.fileExists(atPath: corrupt.path))
    }

    func testLongMeetingTimestamps() {
        XCTAssertEqual(timestamp(3661), "1:01:01")
        XCTAssertEqual(timestamp(-2), "00:00")
        XCTAssertEqual(timestamp(.nan), "00:00")
    }
}

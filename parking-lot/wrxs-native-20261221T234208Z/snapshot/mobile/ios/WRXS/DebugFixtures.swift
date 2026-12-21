#if DEBUG
import AVFoundation

enum DebugFixtures {
    static let meetingID = UUID(uuidString: "73D0E057-F562-4A84-B98B-EB52E480A025")!
    @MainActor static func seed(_ store: MeetingStore) {
        guard ProcessInfo.processInfo.arguments.contains("--duo-fixture"), store.meeting(meetingID) == nil else { return }
        var meeting = Meeting(id: meetingID, title: "Design review · sample", duration: 10, audioFilename: "duo-sample.caf", status: "transcribed")
        meeting.lines = [
            TranscriptLine(start: 1, end: 3, speaker: "a", text: "We will send the revised proposal on Friday. Kate will check the budget."),
            TranscriptLine(start: 3, end: 6, speaker: "b", text: "Die Entscheidung steht. Wir starten mit einer kleinen Pilotgruppe."),
            TranscriptLine(start: 6, end: 9, speaker: "a", text: "Which customer should we invite first? Let’s confirm that before we leave.")
        ]
        meeting.speakerNames = ["a": "Niki", "b": "Kate"]
        meeting.notes = "Pilot group: keep the first step small."
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
            let file = try AVAudioFile(forWriting: store.audioURL(meeting), settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160000)!
            buffer.frameLength = 160000
            memset(buffer.floatChannelData![0], 0, 160000 * MemoryLayout<Float>.size)
            try file.write(from: buffer)
            store.save(meeting)
        } catch { store.error = "Sample setup failed: \(error.localizedDescription)" }
    }
}
#endif
